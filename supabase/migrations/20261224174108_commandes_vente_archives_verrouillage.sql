alter table public.commandes_vente
  add column archive_restauree_le timestamptz;

grant select (archive_restauree_le) on public.commandes_vente to authenticated;

create function app_private.commande_vente_est_archivee(
  p_archive_le timestamptz, p_restauree_le timestamptz, p_cree_le timestamptz
)
returns boolean
language sql
stable
set search_path = ''
as $function$
  select p_archive_le is not null or
    (p_restauree_le is null and p_cree_le < now() - interval '1 month')
$function$;
revoke all on function app_private.commande_vente_est_archivee(timestamptz, timestamptz, timestamptz)
  from public, anon, authenticated;

create function app_private.verrouiller_commande_vente_archivee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if app_private.commande_vente_est_archivee(
      old.archive_le, old.archive_restauree_le, old.cree_le
    )
    and (to_jsonb(new) - array['archive_le', 'archive_restauree_le', 'updated_at'])
      is distinct from
      (to_jsonb(old) - array['archive_le', 'archive_restauree_le', 'updated_at']) then
    raise exception using errcode = '55000',
      message = 'Commande archivée : restaurez-la avant de la modifier';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verrouiller_commande_vente_archivee()
  from public, anon, authenticated;
create trigger verrouiller_commande_vente_archivee
  before update on public.commandes_vente
  for each row execute function app_private.verrouiller_commande_vente_archivee();

create function app_private.verrouiller_element_commande_vente_archivee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_id uuid;
  v_commande public.commandes_vente%rowtype;
begin
  for v_id in
    select distinct id from unnest(array[
      case when tg_op <> 'INSERT' then old.commande_id end,
      case when tg_op <> 'DELETE' then new.commande_id end
    ]) as ids(id) where id is not null order by id
  loop
    select * into v_commande from public.commandes_vente
    where id = v_id for update;
    if found and app_private.commande_vente_est_archivee(
      v_commande.archive_le, v_commande.archive_restauree_le, v_commande.cree_le
    ) then
      raise exception using errcode = '55000',
        message = 'Commande archivée : restaurez-la avant de la modifier';
    end if;
  end loop;
  return case when tg_op = 'DELETE' then old else new end;
end
$function$;
revoke all on function app_private.verrouiller_element_commande_vente_archivee()
  from public, anon, authenticated;
create trigger verrouiller_lignes_commande_vente_archivee
  before insert or update or delete on public.commandes_vente_lignes
  for each row execute function app_private.verrouiller_element_commande_vente_archivee();
create trigger verrouiller_assignations_commande_vente_archivee
  before insert or update or delete on public.commandes_vente_assignees
  for each row execute function app_private.verrouiller_element_commande_vente_archivee();
create trigger verrouiller_livraison_commande_vente_archivee
  before insert or update or delete on public.livraisons_commandes_vente
  for each row execute function app_private.verrouiller_element_commande_vente_archivee();
create trigger verrouiller_contact_commande_vente_archivee
  before insert or update or delete on app_private.demandes_contact_commande_vente
  for each row execute function app_private.verrouiller_element_commande_vente_archivee();

create function app_private.verrouiller_document_commande_vente_archivee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_dossier text;
  v_commande public.commandes_vente%rowtype;
begin
  for v_dossier in
    select distinct dossier from unnest(array[
      case when tg_op = 'INSERT' then null
        when old.bucket_id = 'preuves-paiement-commandes'
        then split_part(old.name, '/', 1) end,
      case when tg_op = 'DELETE' then null
        when new.bucket_id = 'preuves-paiement-commandes'
        then split_part(new.name, '/', 1) end
    ]) as dossiers(dossier) where dossier is not null order by dossier
  loop
    select * into v_commande from public.commandes_vente
    where id::text = v_dossier for update;
    if found and app_private.commande_vente_est_archivee(
      v_commande.archive_le, v_commande.archive_restauree_le, v_commande.cree_le
    ) then
      raise exception using errcode = '55000',
        message = 'Commande archivée : restaurez-la avant de modifier ses documents';
    end if;
  end loop;
  return case when tg_op = 'DELETE' then old else new end;
end
$function$;
revoke all on function app_private.verrouiller_document_commande_vente_archivee()
  from public, anon, authenticated;
create trigger verrouiller_document_commande_vente_archivee
  before insert or update or delete on storage.objects
  for each row execute function app_private.verrouiller_document_commande_vente_archivee();

create function app_private.verrouiller_scan_commande_vente_archivee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_id uuid;
  v_commande public.commandes_vente%rowtype;
begin
  for v_id in
    select distinct l.commande_id
    from public.commandes_vente_lignes l
    where l.id = any(array[
      case when tg_op <> 'INSERT' then old.ligne_id end,
      case when tg_op <> 'DELETE' then new.ligne_id end
    ]) order by l.commande_id
  loop
    select * into v_commande from public.commandes_vente
    where id = v_id for update;
    if found and app_private.commande_vente_est_archivee(
      v_commande.archive_le, v_commande.archive_restauree_le, v_commande.cree_le
    ) then
      raise exception using errcode = '55000',
        message = 'Commande archivée : restaurez-la avant de la modifier';
    end if;
  end loop;
  return case when tg_op = 'DELETE' then old else new end;
end
$function$;
revoke all on function app_private.verrouiller_scan_commande_vente_archivee()
  from public, anon, authenticated;
create trigger verrouiller_scans_commande_vente_archivee
  before insert or update or delete on public.scans_retrait_livraison
  for each row execute function app_private.verrouiller_scan_commande_vente_archivee();

create or replace function public.expirer_livraisons_commandes()
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_count integer := 0;
  v_expirees integer;
  v_maintenant timestamptz;
begin
  for v_livraison in
    select l.* from public.livraisons_commandes_vente l
    join public.commandes_vente c on c.id = l.commande_id
    where l.statut = 'EN_COURS' and l.retrait_confirme_le is null
      and coalesce(l.acceptee_le, l.affectee_le) <= clock_timestamp() - interval '2 hours'
      and not app_private.commande_vente_est_archivee(
        c.archive_le, c.archive_restauree_le, c.cree_le
      )
    order by coalesce(l.acceptee_le, l.affectee_le), l.commande_id
    for update of l, c skip locked
  loop
    v_maintenant := clock_timestamp();
    update public.livraisons_commandes_vente
    set statut = 'A_ACCEPTER', livreur_id = null,
        livreur_retrait_expire_id = v_livraison.livreur_id,
        affectee_le = v_maintenant,
        accepter_avant = v_maintenant + interval '1 hour',
        acceptee_le = null, livrer_avant = null, terminee_le = null,
        motif_non_livree = null, retrait_confirme_par = null,
        updated_at = v_maintenant
    where commande_id = v_livraison.commande_id;
    delete from public.scans_retrait_livraison s
    using public.commandes_vente_lignes cl
    where s.ligne_id = cl.id and cl.commande_id = v_livraison.commande_id;
    update public.notifications_livraisons
    set notifie_le = coalesce(notifie_le, v_maintenant)
    where commande_id = v_livraison.commande_id
      and type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE') and notifie_le is null;
    insert into public.notifications_livraisons (employe_id, commande_id, type, message)
    select e.id, c.id, 'LIVRAISON_EXPIREE',
      format('Le délai de retrait de la commande %s a expiré. Elle est proposée à un autre livreur.', c.reference)
    from public.commandes_vente c
    join public.employes e on e.actif is true
      and (e.id = v_livraison.livreur_id or e.role in ('PROPRIETAIRE', 'GESTIONNAIRE'))
    where c.id = v_livraison.commande_id;
    insert into public.notifications_livraisons (employe_id, commande_id, type, message)
    select e.id, c.id, 'LIVRAISON_REACTIVEE',
      format('La commande %s est de nouveau disponible.', c.reference)
    from public.commandes_vente c
    join public.employes e on e.actif is true
      and e.role in ('LIVREUR', 'VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE')
      and e.id is distinct from v_livraison.livreur_id
    where c.id = v_livraison.commande_id;
    v_count := v_count + 1;
  end loop;
  with commandes_disponibles as materialized (
    select c.id from public.commandes_vente c
    join public.livraisons_commandes_vente l on l.commande_id = c.id
    where not app_private.commande_vente_est_archivee(
        c.archive_le, c.archive_restauree_le, c.cree_le
      )
      and ((l.statut = 'A_ACCEPTER' and l.accepter_avant <= clock_timestamp())
        or (l.statut = 'EN_COURS' and l.livrer_avant <= clock_timestamp()))
    for update of c skip locked
  ), expirees as (
    update public.livraisons_commandes_vente l
    set statut = 'EXPIREE', updated_at = clock_timestamp()
    from commandes_disponibles c
    where c.id = l.commande_id
      and ((l.statut = 'A_ACCEPTER' and l.accepter_avant <= clock_timestamp())
        or (l.statut = 'EN_COURS' and l.livrer_avant <= clock_timestamp()))
    returning l.commande_id, l.livreur_id
  ), avis as (
    insert into public.notifications_livraisons (employe_id, commande_id, type, message)
    select e.id, expirees.commande_id, 'LIVRAISON_EXPIREE',
      format('La livraison de la commande %s a expiré. Un propriétaire ou gestionnaire peut la réactiver.', c.reference)
    from expirees
    join public.commandes_vente c on c.id = expirees.commande_id
    join public.employes e on e.actif is true
      and (e.id = expirees.livreur_id or e.role in ('PROPRIETAIRE', 'GESTIONNAIRE'))
    returning id
  )
  select count(*) into v_expirees from expirees;
  return v_count + v_expirees;
end
$function$;

create function public.restaurer_commande_vente(p_commande_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_commande public.commandes_vente%rowtype;
begin
  if auth.uid() is null or v_employe is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select c.* into v_commande
  from public.commandes_vente c
  where c.id = p_commande_id
    and app_private.groupe_vente_visible(c.id, v_employe)
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Commande introuvable';
  end if;
  if v_role = 'VENDEUR' and not coalesce(
    v_commande.cree_par = v_employe or v_commande.assigne_a = v_employe
    or exists (
      select 1 from public.commandes_vente_assignees a
      where a.commande_id = p_commande_id and a.employe_id = v_employe
    ), false
  ) then
    raise exception using errcode = '42501',
      message = 'Cette commande ne vous est pas attribuée';
  end if;
  if v_commande.archive_le is null and (
    v_commande.archive_restauree_le is not null
    or v_commande.cree_le >= now() - interval '1 month'
  ) then
    raise exception using errcode = '55000',
      message = 'Cette commande n’est pas archivée';
  end if;

  update public.commandes_vente
  set archive_le = null, archive_restauree_le = clock_timestamp()
  where id = p_commande_id;
end
$function$;
revoke all on function public.restaurer_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.restaurer_commande_vente(uuid) to authenticated;

notify pgrst, 'reload schema';