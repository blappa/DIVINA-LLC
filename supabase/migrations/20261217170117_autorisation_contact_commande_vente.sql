alter table public.commandes_vente
  add column if not exists contact_gestionnaire_autorise boolean not null default false;

create or replace function app_private.proteger_contact_commande_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
begin
  if tg_op = 'INSERT' then
    if auth.uid() is not null and v_role <> 'PROPRIETAIRE'
       and new.contact_gestionnaire_autorise then
      raise exception using errcode = '42501', message = 'Seul le propriétaire peut autoriser le contact.';
    end if;
    if auth.uid() is not null and v_role in ('VENDEUR', 'GESTIONNAIRE')
       and nullif(btrim(coalesce(new.client_telephone, '')), '') is not null then
      raise exception using errcode = '42501', message = 'Le numéro doit être validé par le propriétaire.';
    end if;
    return new;
  end if;

  if new.client_telephone is distinct from old.client_telephone then
    if auth.uid() is not null and v_role is distinct from 'PROPRIETAIRE' then
      raise exception using errcode = '42501', message = 'Le numéro doit être validé par le propriétaire.';
    end if;
    new.contact_gestionnaire_autorise := false;
    delete from app_private.demandes_contact_commande_vente where commande_id = old.id;
    delete from public.notifications_commandes_vente
    where commande_vente_id = old.id and type = 'CONTACT_CLIENT_A_VALIDER';
  elsif auth.uid() is not null and v_role is distinct from 'PROPRIETAIRE'
        and new.contact_gestionnaire_autorise is distinct from old.contact_gestionnaire_autorise then
    raise exception using errcode = '42501', message = 'Seul le propriétaire peut autoriser le contact.';
  end if;
  if new.contact_gestionnaire_autorise
     and nullif(btrim(coalesce(new.client_telephone, '')), '') is null then
    raise exception using errcode = '22023', message = 'Le numéro du client est requis.';
  end if;
  return new;
end
$function$;

revoke all on function app_private.proteger_contact_commande_vente() from public, anon, authenticated;
drop trigger if exists proteger_contact_commande_vente on public.commandes_vente;
create trigger proteger_contact_commande_vente
before insert or update of client_telephone, contact_gestionnaire_autorise
on public.commandes_vente
for each row execute function app_private.proteger_contact_commande_vente();

create table if not exists app_private.demandes_contact_commande_vente (
  commande_id uuid primary key references public.commandes_vente(id) on delete cascade,
  telephone text not null,
  demandeur_id uuid not null references public.employes(id),
  created_at timestamptz not null default now()
);
revoke all on app_private.demandes_contact_commande_vente from public, anon, authenticated;

alter table public.notifications_commandes_vente
  drop constraint if exists notifications_commandes_vente_type_check;
alter table public.notifications_commandes_vente
  add constraint notifications_commandes_vente_type_check check (
    type in ('COMMANDE_A_LIVRER', 'COMMANDE_A_VALIDER', 'RETOUR_A_VALIDER',
      'RETOUR_AUTORISE', 'RETOUR_REFUSE', 'RETOUR_TERMINE',
      'COMMANDE_ANNULEE', 'CONTACT_CLIENT_A_VALIDER')
  );

create or replace function public.modifier_contact_commande_vente(
  p_commande_id uuid, p_telephone text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_telephone text := nullif(btrim(coalesce(p_telephone, '')), '');
  v_reference text;
  v_notifies integer;
begin
  if auth.uid() is null or public.current_employe_id() is null
     or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé.';
  end if;
  if v_telephone is null then
    raise exception using errcode = '22023', message = 'Le numéro du client est requis.';
  end if;
  select reference into v_reference from public.commandes_vente
  where id = p_commande_id and app_private.groupe_visible(groupe_id)
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  if v_role = 'PROPRIETAIRE' then
    update public.commandes_vente
    set client_telephone = v_telephone, updated_at = clock_timestamp()
    where id = p_commande_id;
    delete from app_private.demandes_contact_commande_vente
    where commande_id = p_commande_id;
    delete from public.notifications_commandes_vente
    where commande_vente_id = p_commande_id and type = 'CONTACT_CLIENT_A_VALIDER';
  else
    insert into app_private.demandes_contact_commande_vente
      (commande_id, telephone, demandeur_id, created_at)
    values (p_commande_id, v_telephone, public.current_employe_id(), now())
    on conflict (commande_id) do update
      set telephone = excluded.telephone, demandeur_id = excluded.demandeur_id,
          created_at = excluded.created_at;
    delete from public.notifications_commandes_vente
    where commande_vente_id = p_commande_id and type = 'CONTACT_CLIENT_A_VALIDER';
    insert into public.notifications_commandes_vente
      (employe_id, commande_vente_id, type, message)
    select e.id, p_commande_id, 'CONTACT_CLIENT_A_VALIDER',
      'Un numéro de client attend votre validation pour la commande ' || v_reference || '.'
    from public.employes e where e.role = 'PROPRIETAIRE' and e.actif is true;
    get diagnostics v_notifies = row_count;
    if v_notifies = 0 then
      raise exception using errcode = '55000', message = 'Aucun propriétaire actif à notifier.';
    end if;
  end if;
end
$function$;

create or replace function public.get_demande_contact_commande_vente(p_commande_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_resultat jsonb;
  v_contact text;
  v_autorise boolean;
begin
  if auth.uid() is null or public.current_employe_id() is null
     or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé.';
  end if;
  select c.client_telephone, c.contact_gestionnaire_autorise
  into v_contact, v_autorise
  from public.commandes_vente c
  where c.id = p_commande_id and app_private.groupe_visible(c.groupe_id);
  if not found then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  select jsonb_build_object(
    'en_attente', true,
    'telephone', case when v_role = 'PROPRIETAIRE' then d.telephone else null end
  ) into v_resultat
  from app_private.demandes_contact_commande_vente d
  where d.commande_id = p_commande_id;
  return coalesce(v_resultat, jsonb_build_object('en_attente', false))
    || jsonb_build_object(
      'telephone_present', nullif(btrim(coalesce(v_contact, '')), '') is not null,
      'telephone_actuel', case when v_role = 'PROPRIETAIRE' or v_autorise then v_contact end,
      'autorise', v_autorise
    );
end
$function$;

create or replace function public.traiter_demande_contact_commande_vente(
  p_commande_id uuid, p_accepter boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_telephone text;
begin
  if auth.uid() is null or public.current_employe_id() is null
     or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Seul le propriétaire peut valider le contact.';
  end if;
  if p_accepter is null then
    raise exception using errcode = '22023', message = 'Décision invalide.';
  end if;
  perform 1 from public.commandes_vente where id = p_commande_id for update;
  if not found then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  select telephone into v_telephone from app_private.demandes_contact_commande_vente
  where commande_id = p_commande_id for update;
  if not found then
    raise exception using errcode = '55000', message = 'Demande de contact introuvable.';
  end if;
  if p_accepter then
    update public.commandes_vente
    set client_telephone = v_telephone, updated_at = clock_timestamp()
    where id = p_commande_id;
  end if;
  delete from app_private.demandes_contact_commande_vente where commande_id = p_commande_id;
  delete from public.notifications_commandes_vente
  where commande_vente_id = p_commande_id and type = 'CONTACT_CLIENT_A_VALIDER';
end
$function$;

create or replace function public.autoriser_contact_commande_vente(
  p_commande_id uuid, p_autorise boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
     or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Seul le propriétaire peut autoriser le contact.';
  end if;
  if p_autorise is null then
    raise exception using errcode = '22023', message = 'Autorisation invalide.';
  end if;
  update public.commandes_vente
  set contact_gestionnaire_autorise = p_autorise, updated_at = clock_timestamp()
  where id = p_commande_id;
  if not found then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
end
$function$;

revoke all on function public.modifier_contact_commande_vente(uuid, text),
  public.autoriser_contact_commande_vente(uuid, boolean),
  public.get_demande_contact_commande_vente(uuid),
  public.traiter_demande_contact_commande_vente(uuid, boolean) from public, anon, authenticated;
grant execute on function public.modifier_contact_commande_vente(uuid, text),
  public.autoriser_contact_commande_vente(uuid, boolean),
  public.get_demande_contact_commande_vente(uuid),
  public.traiter_demande_contact_commande_vente(uuid, boolean) to authenticated;

revoke select on public.commandes_vente, public.ventes from public, anon, authenticated;
revoke select (client_telephone) on public.commandes_vente from public, anon, authenticated;
revoke select (client_telephone) on public.ventes from public, anon, authenticated;
do $grant$
declare
  v_table regclass;
  v_colonnes text;
begin
  foreach v_table in array array['public.commandes_vente'::regclass, 'public.ventes'::regclass] loop
    select string_agg(format('%I', attname), ', ' order by attnum) into v_colonnes
    from pg_catalog.pg_attribute
    where attrelid = v_table and attnum > 0 and not attisdropped
      and attname <> 'client_telephone';
    execute format('grant select (%s) on %s to authenticated', v_colonnes, v_table);
  end loop;
end
$grant$;

create or replace function public.modifier_commande_vente_en_attente(
  p_commande_id uuid, p_version timestamptz, p_client text, p_telephone text,
  p_adresse text, p_frais integer, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_ids uuid[];
  v_telephone text;
begin
  select client_telephone into v_telephone from public.commandes_vente
  where id = p_commande_id for update;
  select coalesce(array_agg(id), array[]::uuid[]) into v_ids
  from public.commandes_vente_lignes where commande_id = p_commande_id;
  perform public.modifier_commande_vente_en_attente_sans_remise(
    p_commande_id, p_version, p_client, v_telephone, p_adresse, p_frais, p_lignes
  );
  perform app_private.appliquer_remises_nouvelles_lignes(p_commande_id, v_ids);
end
$function$;

create or replace function public.get_facture_commande_vente(p_commande_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_facture jsonb;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select jsonb_build_object(
    'commande', jsonb_build_object(
      'reference', c.reference, 'client', c.client,
      'client_telephone', case
        when v_role = 'PROPRIETAIRE'
          or (v_role = 'GESTIONNAIRE' and c.contact_gestionnaire_autorise)
        then c.client_telephone end,
      'adresse_livraison', c.adresse_livraison, 'cree_le', c.cree_le,
      'paiement', c.paiement, 'montant_marchandise', c.montant_marchandise,
      'frais_livraison', c.frais_livraison, 'total', c.total
    ),
    'lignes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'produit', l.produit, 'code', l.code, 'quantite', l.quantite,
        'prix_unitaire', l.prix_unitaire, 'total', l.total,
        'image_produit_url', l.image_produit_url
      ) order by l.produit, l.id)
      from public.commandes_vente_lignes l where l.commande_id = c.id
    ), '[]'::jsonb)
  ) into v_facture
  from public.commandes_vente c
  where c.id = p_commande_id
    and c.statut in ('EN_ATTENTE', 'EN_LIVRAISON', 'LIVREE')
    and app_private.groupe_visible(c.groupe_id)
    and (v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
      or (v_role = 'VENDEUR' and (c.cree_par = v_employe or c.assigne_a = v_employe
        or exists (select 1 from public.commandes_vente_assignees a
          where a.commande_id = c.id and a.employe_id = v_employe))));
  if v_facture is null then
    raise exception using errcode = '42501', message = 'Commande inaccessible ou reçu indisponible';
  end if;
  return v_facture;
end
$function$;

alter function public.get_commandes_ventes_jour(timestamptz, timestamptz)
  set schema app_private;
revoke all on function app_private.get_commandes_ventes_jour(timestamptz, timestamptz)
  from public, anon, authenticated;
create function public.get_commandes_ventes_jour(p_debut timestamptz, p_fin timestamptz)
returns table(
  id uuid, reference text, cree_par uuid, client text, client_telephone text,
  adresse_livraison text, statut text, paiement text, paiement_confirme boolean,
  total integer, montant_marchandise integer, frais_livraison integer,
  motif_retour text, cree_le timestamptz, prise_en_charge_le timestamptz,
  livree_le timestamptz, annulee_le timestamptz, livreur_id uuid,
  livraison_statut text
)
language sql stable security definer set search_path = ''
as $function$
  select v.id, v.reference, v.cree_par, v.client,
    case when public.current_employe_role() in ('PROPRIETAIRE', 'LIVREUR')
      or (public.current_employe_role() = 'GESTIONNAIRE'
        and c.contact_gestionnaire_autorise) then v.client_telephone end,
    v.adresse_livraison, v.statut, v.paiement, v.paiement_confirme,
    v.total, v.montant_marchandise, v.frais_livraison, v.motif_retour,
    v.cree_le, v.prise_en_charge_le, v.livree_le, v.annulee_le,
    v.livreur_id, v.livraison_statut
  from app_private.get_commandes_ventes_jour(p_debut, p_fin) v
  join public.commandes_vente c on c.id = v.id
$function$;
revoke all on function public.get_commandes_ventes_jour(timestamptz, timestamptz)
  from public, anon, authenticated;
grant execute on function public.get_commandes_ventes_jour(timestamptz, timestamptz)
  to authenticated;