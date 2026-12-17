-- Isolation par groupe : un employé sans groupe voit tout ; un employé dans un
-- groupe ne voit que les activités de son groupe. Les livreurs gardent l'accès
-- aux livraisons de tous les groupes (via leurs RPC de livraison).

create or replace function app_private.mon_groupe()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select e.groupe_id from public.employes as e
  where e.id = public.current_employe_id()
$$;

create or replace function app_private.groupe_employe(p_employe_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select e.groupe_id from public.employes as e where e.id = p_employe_id
$$;

create or replace function app_private.groupe_visible(p_groupe_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select public.current_employe_role() = 'PROPRIETAIRE'
    or app_private.mon_groupe() is null
    or p_groupe_id = app_private.mon_groupe()
$$;

revoke all on function app_private.mon_groupe(), app_private.groupe_employe(uuid),
  app_private.groupe_visible(uuid) from public, anon;
grant usage on schema app_private to authenticated;
grant execute on function app_private.mon_groupe(), app_private.groupe_employe(uuid),
  app_private.groupe_visible(uuid) to authenticated;

-- Groupe des mouvements de trésorerie : celui de la commande, sinon de l'auteur.
alter table public.tresorerie_mouvements
  add column if not exists groupe_id uuid references public.groupes(id) on delete restrict;
create index if not exists tresorerie_mouvements_groupe_id_idx
  on public.tresorerie_mouvements(groupe_id);

create or replace function app_private.affecter_groupe_mouvement()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.groupe_id is null then
    new.groupe_id := coalesce(
      (select c.groupe_id from public.commandes_vente as c where c.id = new.commande_id),
      (select e.groupe_id from public.employes as e where e.auth_user_id = new.cree_par)
    );
  end if;
  return new;
end
$$;
revoke all on function app_private.affecter_groupe_mouvement() from public, anon, authenticated;

drop trigger if exists affecter_groupe_mouvement on public.tresorerie_mouvements;
create trigger affecter_groupe_mouvement
before insert on public.tresorerie_mouvements
for each row execute function app_private.affecter_groupe_mouvement();

-- Groupe A et affectation des employés actuels (sauf Saustel et Vanessa).
insert into public.groupes (label, description)
select 'A', 'Ce sont les employee de Nina'
where not exists (select 1 from public.groupes where lower(label) = 'a');

update public.employes e
set groupe_id = (select g.id from public.groupes g where lower(g.label) = 'a')
where e.role <> 'PROPRIETAIRE'
  and e.groupe_id is null
  and concat_ws(' ', e.prenom, e.nom) !~* '(saustel|vanessa)';

-- Rattachement des données existantes.
update public.commandes_vente c
set groupe_id = coalesce(
  app_private.groupe_employe(c.cree_par),
  app_private.groupe_employe(c.assigne_a),
  (select app_private.groupe_employe(a.employe_id)
   from public.commandes_vente_assignees a where a.commande_id = c.id limit 1)
)
where c.groupe_id is null;

update public.tresorerie_mouvements m
set groupe_id = coalesce(
  (select c.groupe_id from public.commandes_vente c where c.id = m.commande_id),
  (select e.groupe_id from public.employes e where e.auth_user_id = m.cree_par)
)
where m.groupe_id is null;

-- Politiques restrictives (s'ajoutent aux politiques existantes).
drop policy if exists isolation_groupe on public.commandes_vente;
create policy isolation_groupe on public.commandes_vente
as restrictive for select to authenticated
using (
  public.current_employe_role() = 'LIVREUR'
  or app_private.groupe_visible(groupe_id)
);

drop policy if exists isolation_groupe on public.commandes_vente_lignes;
create policy isolation_groupe on public.commandes_vente_lignes
as restrictive for select to authenticated
using (
  public.current_employe_role() = 'LIVREUR'
  or exists (select 1 from public.commandes_vente c where c.id = commande_id)
);

drop policy if exists isolation_groupe on public.ventes;
create policy isolation_groupe on public.ventes
as restrictive for select to authenticated
using (
  public.current_employe_role() = 'LIVREUR'
  or app_private.groupe_visible(coalesce(
    (select c.groupe_id from public.commandes_vente c where c.id = commande_vente_id),
    app_private.groupe_employe(vendeuse_id)
  ))
);

drop policy if exists isolation_groupe on public.depenses;
create policy isolation_groupe on public.depenses
as restrictive for select to authenticated
using (app_private.groupe_visible(app_private.groupe_employe(cree_par)));

drop policy if exists isolation_groupe on public.commandes_fournisseurs;
create policy isolation_groupe on public.commandes_fournisseurs
as restrictive for select to authenticated
using (app_private.groupe_visible(groupe_id));

-- RPC en security definer qui contournent la RLS.
create or replace function public.get_commandes_fournisseurs()
returns table(id uuid, reference text, fournisseur_id uuid, statut text,
  date_commande date, date_prevue date, total integer, created_at timestamp with time zone)
language sql
stable
security definer
set search_path = ''
as $$
  select c.id, c.reference, c.fournisseur_id, c.statut, c.date_commande,
    c.date_prevue,
    case when public.current_employe_role() = 'PROPRIETAIRE' then c.total end,
    c.created_at
  from public.commandes_fournisseurs c
  where public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
    and c.supprime_le is null
    and app_private.groupe_visible(c.groupe_id)
  order by c.created_at desc
$$;

create or replace function public.get_commandes_ventes_jour(
  p_debut timestamp with time zone, p_fin timestamp with time zone)
returns table(id uuid, reference text, cree_par uuid, client text,
  client_telephone text, adresse_livraison text, statut text, paiement text,
  paiement_confirme boolean, total integer, montant_marchandise integer,
  frais_livraison integer, motif_retour text, cree_le timestamp with time zone,
  prise_en_charge_le timestamp with time zone, livree_le timestamp with time zone,
  annulee_le timestamp with time zone, livreur_id uuid, livraison_statut text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null or v_employe_id is null
    or coalesce(v_role, '') not in (
      'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR'
    ) then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_debut is null or p_fin is null or p_fin <= p_debut
    or p_fin - p_debut > interval '26 hours' then
    raise exception using errcode = '22023', message = 'Période invalide';
  end if;

  return query
  select c.id, c.reference, c.cree_par, c.client, c.client_telephone,
    c.adresse_livraison, c.statut,
    case when v_role = 'LIVREUR' then null else c.paiement end,
    c.paiement is not null, c.total,
    c.montant_marchandise, c.frais_livraison,
    case when v_role = 'LIVREUR' then null else c.motif_retour end,
    c.cree_le, c.prise_en_charge_le, c.livree_le, c.annulee_le,
    coalesce(l.livreur_id, c.livreur_id), l.statut
  from public.commandes_vente as c
  left join public.livraisons_commandes_vente as l on l.commande_id = c.id
  where (
      (v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
        and app_private.groupe_visible(c.groupe_id))
      or (v_role = 'VENDEUR' and c.cree_par = v_employe_id)
      or (
        v_role = 'LIVREUR'
        and (
          l.livreur_id = v_employe_id
          or (l.commande_id is null and c.livreur_id = v_employe_id)
        )
      )
    )
    and (
      (c.cree_le >= p_debut and c.cree_le < p_fin)
      or (c.livree_le >= p_debut and c.livree_le < p_fin)
      or c.statut not in ('LIVREE', 'ANNULEE')
    )
  order by c.cree_le desc, c.id desc;
end
$$;

create or replace function public.get_frais_livraison_ventes_jour(
  p_debut timestamp with time zone, p_fin timestamp with time zone)
returns bigint
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_employe_id uuid;
  v_role text;
begin
  v_employe_id := public.current_employe_id();
  v_role := public.current_employe_role();

  if v_employe_id is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception 'Accès refusé au total des frais de livraison.'
      using errcode = '42501';
  end if;

  if p_debut is null
    or p_fin is null
    or p_fin <= p_debut
    or p_fin - p_debut > interval '26 hours' then
    raise exception 'La période demandée est invalide.'
      using errcode = '22023';
  end if;

  return (
    select coalesce(sum(c.frais_livraison), 0)::bigint
    from public.commandes_vente as c
    where c.statut = 'LIVREE'
      and c.livree_le >= p_debut
      and c.livree_le < p_fin
      and (
        (v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
          and app_private.groupe_visible(c.groupe_id))
        or (
          v_role = 'VENDEUR'
          and (
            c.cree_par = v_employe_id
            or c.assigne_a = v_employe_id
            or exists (
              select 1
              from public.commandes_vente_assignees as a
              where a.commande_id = c.id
                and a.employe_id = v_employe_id
            )
          )
        )
      )
  );
end;
$$;
