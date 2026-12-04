create table public.parametres_ventes_directes (
  id boolean primary key default true check (id),
  autorisees boolean not null default false
);
insert into public.parametres_ventes_directes (id) values (true);

create table public.ventes_directes_exclusions (
  employe_id uuid primary key references public.employes(id) on delete cascade
);

alter table public.parametres_ventes_directes enable row level security;
alter table public.ventes_directes_exclusions enable row level security;
revoke all on public.parametres_ventes_directes, public.ventes_directes_exclusions
  from public, anon, authenticated;
grant select, update on public.parametres_ventes_directes to authenticated;
grant select, insert, delete on public.ventes_directes_exclusions to authenticated;

create policy ventes_directes_parametres_lecture
  on public.parametres_ventes_directes for select to authenticated
  using ((select public.current_employe_role()) = 'PROPRIETAIRE');
create policy ventes_directes_parametres_modification
  on public.parametres_ventes_directes for update to authenticated
  using ((select public.current_employe_role()) = 'PROPRIETAIRE')
  with check ((select public.current_employe_role()) = 'PROPRIETAIRE');
create policy ventes_directes_exclusions_lecture
  on public.ventes_directes_exclusions for select to authenticated
  using ((select public.current_employe_role()) = 'PROPRIETAIRE');
create policy ventes_directes_exclusions_ajout
  on public.ventes_directes_exclusions for insert to authenticated
  with check (
    (select public.current_employe_role()) = 'PROPRIETAIRE'
    and exists (
      select 1 from public.employes
      where id = ventes_directes_exclusions.employe_id
        and role in ('VENDEUR', 'GESTIONNAIRE')
    )
  );
create policy ventes_directes_exclusions_suppression
  on public.ventes_directes_exclusions for delete to authenticated
  using ((select public.current_employe_role()) = 'PROPRIETAIRE');

alter function app_private.creer_commande_vente_pour_employe(
  uuid, text, text, text, integer, jsonb, uuid[]
) rename to creer_commande_vente_pour_employe_base;

create function app_private.creer_commande_vente_pour_employe(
  p_createur uuid,
  p_client text,
  p_client_telephone text,
  p_adresse_livraison text,
  p_frais_livraison integer,
  p_lignes jsonb,
  p_assignees uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_commande jsonb;
  v_id uuid;
begin
  v_commande := app_private.creer_commande_vente_pour_employe_base(
    p_createur, p_client, p_client_telephone, p_adresse_livraison,
    p_frais_livraison, p_lignes, p_assignees
  );
  if v_commande ->> 'statut' = 'A_VALIDER'
    and exists (select 1 from public.parametres_ventes_directes where id and autorisees)
    and not exists (
      select 1 from public.ventes_directes_exclusions where employe_id = p_createur
    ) then
    v_id := (v_commande ->> 'id')::uuid;
    insert into public.commandes_vente_assignees (commande_id, employe_id)
    values (v_id, p_createur);
    delete from public.notifications_commandes_vente
    where commande_vente_id = v_id and type = 'COMMANDE_A_VALIDER';
    update public.commandes_vente
    set statut = 'EN_ATTENTE', assigne_a = p_createur, updated_at = now()
    where id = v_id;
    insert into public.notifications_commandes_vente (
      employe_id, commande_vente_id, type, message
    ) values (
      p_createur, v_id, 'COMMANDE_A_LIVRER',
      format('La commande %s est prête à être livrée.', v_commande ->> 'reference')
    );
    v_commande := jsonb_set(v_commande, '{statut}', '"EN_ATTENTE"'::jsonb);
  end if;
  return v_commande;
end
$function$;

revoke all on function app_private.creer_commande_vente_pour_employe(
  uuid, text, text, text, integer, jsonb, uuid[]
) from public, anon, authenticated;

create function public.peut_livrer_directement(p_commande_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select (select auth.uid()) is not null
    and (select public.current_employe_id()) is not null
    and exists (
      select 1
      from public.commandes_vente as c
      join public.livraisons_commandes_vente as l on l.commande_id = c.id
      where c.id = p_commande_id
        and c.statut = 'EN_ATTENTE'
        and l.statut in ('A_ACCEPTER', 'EXPIREE')
        and l.livreur_id is null
        and l.acceptee_le is null
        and (
          public.current_employe_role() = 'PROPRIETAIRE'
          or (
            public.current_employe_role() in ('VENDEUR', 'GESTIONNAIRE')
            and exists (select 1 from public.parametres_ventes_directes where id and autorisees)
            and not exists (
              select 1 from public.ventes_directes_exclusions
              where employe_id = public.current_employe_id()
            )
            and (
              c.cree_par = public.current_employe_id()
              or exists (
                select 1 from public.commandes_vente_assignees as a
                where a.commande_id = c.id and a.employe_id = public.current_employe_id()
              )
            )
          )
        )
    );
$function$;

create function public.confirmer_livraison_directe(p_commande_id uuid, p_paiement text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not public.peut_livrer_directement(p_commande_id) then
    raise exception using errcode = '42501',
      message = 'Livraison directe non autorisée ou commande déjà acceptée par un livreur';
  end if;
  delete from public.livraisons_commandes_vente
  where commande_id = p_commande_id
    and statut in ('A_ACCEPTER', 'EXPIREE')
    and livreur_id is null and acceptee_le is null;
  if not found then
    raise exception using errcode = '55000',
      message = 'La livraison a déjà été acceptée ou modifiée. Actualisez la commande.';
  end if;
  return public.confirmer_livraison_commande_vente(p_commande_id, p_paiement);
end
$function$;

revoke all on function public.peut_livrer_directement(uuid) from public, anon, authenticated;
revoke all on function public.confirmer_livraison_directe(uuid, text) from public, anon, authenticated;
grant execute on function public.peut_livrer_directement(uuid) to authenticated;
grant execute on function public.confirmer_livraison_directe(uuid, text) to authenticated;