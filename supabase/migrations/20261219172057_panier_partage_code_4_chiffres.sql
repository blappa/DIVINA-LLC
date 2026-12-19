create table app_private.tentatives_panier_partage (
  id bigint generated always as identity primary key,
  employe_id uuid not null references public.employes(id) on delete cascade,
  tente_le timestamptz not null default now()
);
create index tentatives_panier_partage_employe_tente_idx
  on app_private.tentatives_panier_partage (employe_id, tente_le);
alter table app_private.tentatives_panier_partage enable row level security;
revoke all on app_private.tentatives_panier_partage
  from public, anon, authenticated;

create or replace function public.creer_panier_partage()
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_code text;
  v_cle text := gen_random_uuid()::text;
  v_panier uuid;
  v_octets bytea;
  v_valeur bigint;
  v_tentative integer;
begin
  if auth.uid() is null or v_employe is null or not exists (
    select 1 from public.employes e
    where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif is true
  ) or
    coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  update app_private.paniers_partages
  set invitation_hash = sha256(convert_to('retired:' || id::text, 'UTF8'))
  where (expire_le <= now() or ferme)
    and invitation_hash <> sha256(convert_to('retired:' || id::text, 'UTF8'));

  for v_tentative in 1..100 loop
    v_octets := uuid_send(gen_random_uuid());
    v_valeur :=
      get_byte(v_octets, 0)::bigint * 16777216 +
      get_byte(v_octets, 1)::bigint * 65536 +
      get_byte(v_octets, 2)::bigint * 256 +
      get_byte(v_octets, 3)::bigint;
    v_code := lpad((v_valeur % 10000)::text, 4, '0');
    v_panier := null;

    insert into app_private.paniers_partages(
      createur, groupe_id, invitation_hash, fermeture_hash
    )
    values (
      v_employe, app_private.mon_groupe(),
      sha256(convert_to(v_code, 'UTF8')),
      sha256(convert_to(v_cle, 'UTF8'))
    )
    on conflict (invitation_hash) do nothing
    returning id into v_panier;

    exit when v_panier is not null;
  end loop;

  if v_panier is null then
    raise exception using
      errcode = '54000',
      message = 'Impossible de générer un code d’invitation unique';
  end if;

  insert into app_private.paniers_partages_membres values (v_panier, v_employe);
  insert into public.evenements_panier_partage(panier_id) values (v_panier);
  return jsonb_build_object('id', v_panier, 'invitation', v_code, 'cle_fermeture', v_cle);
end
$function$;

create or replace function public.rejoindre_panier_partage(p_invitation text)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_invitation text := trim(coalesce(p_invitation, ''));
  v_panier app_private.paniers_partages%rowtype;
  v_tentatives_jour integer;
  v_tentatives_courtes integer;
begin
  if auth.uid() is null or v_employe is null or not exists (
    select 1 from public.employes e
    where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif is true
  ) or
    coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  perform pg_advisory_xact_lock(
    hashtextextended('panier-partage:' || v_employe::text, 0)
  );
  delete from app_private.tentatives_panier_partage
  where employe_id = v_employe
    and tente_le <= statement_timestamp() - interval '24 hours';
  select count(*) into v_tentatives_jour
  from app_private.tentatives_panier_partage
  where employe_id = v_employe
    and tente_le > statement_timestamp() - interval '24 hours';
  select count(*) into v_tentatives_courtes
  from app_private.tentatives_panier_partage
  where employe_id = v_employe
    and tente_le > statement_timestamp() - interval '15 minutes';
  if v_tentatives_jour >= 10 or v_tentatives_courtes >= 5 then
    return null;
  end if;
  insert into app_private.tentatives_panier_partage(employe_id)
  values (v_employe);

  if v_invitation = '' or char_length(v_invitation) > 64 then
    return null;
  end if;
  select * into v_panier from app_private.paniers_partages
  where invitation_hash = sha256(convert_to(v_invitation, 'UTF8'))
    and expire_le > now() and not ferme for update;
  if not found or (v_panier.groupe_id is not null
    and public.current_employe_role() <> 'PROPRIETAIRE'
    and v_panier.groupe_id is distinct from app_private.mon_groupe()) then
    return null;
  end if;
  insert into app_private.paniers_partages_membres values (v_panier.id, v_employe)
  on conflict do nothing;
  return v_panier.id;
end
$function$;