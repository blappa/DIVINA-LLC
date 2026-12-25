create function app_private.contact_commande_accessible(p_commande_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1
    from public.employes e
    join public.commandes_vente c on c.id = p_commande_id
    left join public.employes createur on createur.id = c.cree_par
    where e.auth_user_id = auth.uid() and e.actif is true
      and (
        e.role = 'ADMINISTRATEUR'
        or (e.role in ('PROPRIETAIRE', 'GESTIONNAIRE')
          and e.groupe_id is not null
          and e.groupe_id = coalesce(c.groupe_id, createur.groupe_id))
      )
  )
$function$;
revoke all on function app_private.contact_commande_accessible(uuid)
  from public, anon, authenticated;

create function app_private.contact_archive_modifiable(p_commande_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select app_private.contact_commande_accessible(p_commande_id)
    and exists (
      select 1
      from public.commandes_vente c
      join public.employes e on e.auth_user_id = auth.uid()
      where c.id = p_commande_id and e.actif is true
        and e.role in ('PROPRIETAIRE', 'ADMINISTRATEUR')
        and (c.livree_le is not null or c.statut in (
          'LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'RETOURNEE'
        ))
    )
$function$;
revoke all on function app_private.contact_archive_modifiable(uuid)
  from public, anon, authenticated;

create or replace function app_private.verrouiller_commande_vente_archivee()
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
    if app_private.contact_archive_modifiable(old.id)
      and new.client_telephone is distinct from old.client_telephone
      and new.contact_gestionnaire_autorise is false
      and (to_jsonb(new) - array['client_telephone', 'contact_gestionnaire_autorise', 'updated_at'])
        = (to_jsonb(old) - array['client_telephone', 'contact_gestionnaire_autorise', 'updated_at']) then
      return new;
    end if;
    raise exception using errcode = '55000',
      message = 'Commande archivée : restaurez-la avant de la modifier';
  end if;
  return new;
end
$function$;

create or replace function app_private.verrouiller_element_commande_vente_archivee()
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
      -- Le changement de contact nettoie sa demande en attente par un déclencheur imbriqué.
      if tg_table_schema = 'app_private'
        and tg_table_name = 'demandes_contact_commande_vente'
        and tg_op = 'DELETE' and pg_trigger_depth() > 1
        and app_private.contact_archive_modifiable(v_id) then
        continue;
      end if;
      raise exception using errcode = '55000',
        message = 'Commande archivée : restaurez-la avant de la modifier';
    end if;
  end loop;
  return case when tg_op = 'DELETE' then old else new end;
end
$function$;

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
    if auth.uid() is not null
      and coalesce(v_role, '') not in ('PROPRIETAIRE', 'ADMINISTRATEUR')
      and new.contact_gestionnaire_autorise then
      raise exception using errcode = '42501', message = 'Seul le propriétaire peut autoriser le contact.';
    end if;
    if auth.uid() is not null
      and coalesce(v_role, '') not in ('PROPRIETAIRE', 'ADMINISTRATEUR')
      and nullif(btrim(coalesce(new.client_telephone, '')), '') is not null then
      raise exception using errcode = '42501', message = 'Le numéro doit être validé par le propriétaire.';
    end if;
    return new;
  end if;

  if new.client_telephone is distinct from old.client_telephone then
    if auth.uid() is not null
      and coalesce(v_role, '') not in ('PROPRIETAIRE', 'ADMINISTRATEUR') then
      raise exception using errcode = '42501', message = 'Le numéro doit être validé par le propriétaire.';
    end if;
    new.contact_gestionnaire_autorise := false;
    delete from app_private.demandes_contact_commande_vente where commande_id = old.id;
    delete from public.notifications_commandes_vente
    where commande_vente_id = old.id and type = 'CONTACT_CLIENT_A_VALIDER';
  elsif auth.uid() is not null
    and coalesce(v_role, '') not in ('PROPRIETAIRE', 'ADMINISTRATEUR')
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

create or replace function public.modifier_contact_commande_vente(
  p_commande_id uuid, p_telephone text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text;
  v_telephone text := nullif(btrim(coalesce(p_telephone, '')), '');
  v_chiffres text;
  v_commande public.commandes_vente%rowtype;
  v_groupe uuid;
  v_notifies integer;
begin
  select e.role into v_role
  from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
  for share;
  if not found or not app_private.contact_commande_accessible(p_commande_id) then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  if v_telephone is null then
    raise exception using errcode = '22023', message = 'Le numéro du client est requis.';
  end if;
  v_chiffres := regexp_replace(v_telephone, '[^0-9+]', '', 'g');
  if left(v_chiffres, 1) = '+' then
    v_chiffres := substr(v_chiffres, 2);
  elsif left(v_chiffres, 2) = '00' then
    v_chiffres := substr(v_chiffres, 3);
  elsif length(v_chiffres) = 9 then
    v_chiffres := '237' || v_chiffres;
  end if;
  v_chiffres := replace(v_chiffres, '+', '');
  if length(v_chiffres) not between 8 and 15 then
    raise exception using errcode = '22023', message = 'Le numéro du client est invalide.';
  end if;
  select c.* into v_commande
  from public.commandes_vente c where c.id = p_commande_id for update;
  if not found or not app_private.contact_commande_accessible(p_commande_id) then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  if v_role = 'GESTIONNAIRE' and (
    v_commande.livree_le is not null or
    v_commande.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'RETOURNEE')
  ) then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire ou l’administrateur peut modifier le contact d’une commande payée.';
  end if;
  if v_role in ('PROPRIETAIRE', 'ADMINISTRATEUR') then
    if app_private.commande_vente_est_archivee(
        v_commande.archive_le, v_commande.archive_restauree_le, v_commande.cree_le
      ) and v_commande.client_telephone is not distinct from v_telephone then
      return;
    end if;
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
    select e.groupe_id into v_groupe
    from public.employes e where e.id = public.current_employe_id();
    insert into public.notifications_commandes_vente
      (employe_id, commande_vente_id, type, message)
    select e.id, p_commande_id, 'CONTACT_CLIENT_A_VALIDER',
      'Un numéro de client attend votre validation pour la commande ' || v_commande.reference || '.'
    from public.employes e
    where e.role = 'PROPRIETAIRE' and e.actif is true and e.groupe_id = v_groupe;
    get diagnostics v_notifies = row_count;
    if v_notifies = 0 then
      raise exception using errcode = '55000', message = 'Aucun propriétaire actif à notifier dans ce groupe.';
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
  if not app_private.contact_commande_accessible(p_commande_id) then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  select c.client_telephone, c.contact_gestionnaire_autorise
  into v_contact, v_autorise
  from public.commandes_vente c where c.id = p_commande_id;
  select jsonb_build_object(
    'en_attente', true,
    'telephone', case when v_role in ('PROPRIETAIRE', 'ADMINISTRATEUR') then d.telephone else null end
  ) into v_resultat
  from app_private.demandes_contact_commande_vente d
  where d.commande_id = p_commande_id;
  return coalesce(v_resultat, jsonb_build_object('en_attente', false))
    || jsonb_build_object(
      'telephone_present', nullif(btrim(coalesce(v_contact, '')), '') is not null,
      'telephone_actuel', case when v_role in ('PROPRIETAIRE', 'ADMINISTRATEUR') or v_autorise then v_contact end,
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
  perform 1 from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
    and e.role in ('PROPRIETAIRE', 'ADMINISTRATEUR')
  for share;
  if not found or not app_private.contact_commande_accessible(p_commande_id) then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  if p_accepter is null then
    raise exception using errcode = '22023', message = 'Décision invalide.';
  end if;
  perform 1 from public.commandes_vente where id = p_commande_id for update;
  if not found or not app_private.contact_commande_accessible(p_commande_id) then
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
  perform 1 from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
    and e.role in ('PROPRIETAIRE', 'ADMINISTRATEUR')
  for share;
  if not found or not app_private.contact_commande_accessible(p_commande_id) then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  if p_autorise is null then
    raise exception using errcode = '22023', message = 'Autorisation invalide.';
  end if;
  perform 1 from public.commandes_vente where id = p_commande_id for update;
  if not found or not app_private.contact_commande_accessible(p_commande_id) then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  update public.commandes_vente
  set contact_gestionnaire_autorise = p_autorise, updated_at = clock_timestamp()
  where id = p_commande_id;
end
$function$;

create or replace function app_private.proposer_contact_vente(
  p_commande uuid, p_telephone text, p_auteur uuid
)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  insert into app_private.demandes_contact_commande_vente
    (commande_id, telephone, demandeur_id)
  values (p_commande, p_telephone, p_auteur)
  on conflict (commande_id) do update
    set telephone = excluded.telephone, demandeur_id = excluded.demandeur_id,
        created_at = now();
  delete from public.notifications_commandes_vente
  where commande_vente_id = p_commande and type = 'CONTACT_CLIENT_A_VALIDER';
  insert into public.notifications_commandes_vente
    (employe_id, commande_vente_id, type, message)
  select e.id, c.id, 'CONTACT_CLIENT_A_VALIDER',
    format('Un numéro de client attend votre validation pour la commande %s.', c.reference)
  from public.commandes_vente c
  join public.employes createur on createur.id = c.cree_par
  join public.employes e
    on e.groupe_id = coalesce(c.groupe_id, createur.groupe_id)
  where c.id = p_commande and e.role = 'PROPRIETAIRE' and e.actif is true;
end
$function$;