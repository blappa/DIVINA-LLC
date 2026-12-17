alter table public.publicites
  add column photos_client_associees jsonb not null default '[]'::jsonb;

create function app_private.verifier_photos_publicite()
returns trigger
language plpgsql
set search_path = ''
as $function$
declare
  v_photo jsonb;
  v_chemin text;
  v_chemins text[] := '{}'::text[];
begin
  if jsonb_typeof(new.photos_client_associees) is distinct from 'array'
    or jsonb_array_length(new.photos_client_associees) > 500
    or octet_length(new.photos_client_associees::text) > 262144 then
    raise exception using errcode = '22023', message = 'Photos de publicité invalides';
  end if;
  for v_photo in select value from jsonb_array_elements(new.photos_client_associees)
  loop
    v_chemin := v_photo ->> 'photo';
    if jsonb_typeof(v_photo) is distinct from 'object'
      or jsonb_typeof(v_photo -> 'code') is distinct from 'string'
      or length(btrim(v_photo ->> 'code')) = 0
      or jsonb_typeof(v_photo -> 'photo') is distinct from 'string'
      or not exists (
        select 1 from public.publicite_articles
        where publicite_id = new.id and article_code = v_photo ->> 'code'
      )
      or v_chemin !~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,120}[.]jpg$'
      or split_part(v_chemin, '/', 1) <> new.id::text
      or v_chemin = any(v_chemins)
      or not exists (
        select 1 from storage.objects
        where bucket_id = 'photos-publicites-import' and name = v_chemin
      ) then
      raise exception using errcode = '22023', message = 'Photo de publicité introuvable ou invalide';
    end if;
    v_chemins := array_append(v_chemins, v_chemin);
  end loop;
  return new;
end
$function$;
revoke all on function app_private.verifier_photos_publicite() from public, anon, authenticated;

create trigger verifier_photos_client_publicite
before insert or update of photos_client_associees on public.publicites
for each row execute function app_private.verifier_photos_publicite();

create function public.enregistrer_publicite(
  p_id uuid, p_nom text, p_codes text[], p_exportee boolean,
  p_nom_client text, p_elements_import_manquants jsonb, p_photos_client_associees jsonb
)
returns uuid language plpgsql security invoker set search_path = ''
as $function$
declare
  v_id uuid;
begin
  v_id := public.enregistrer_publicite(
    p_id, p_nom, p_codes, p_exportee, p_nom_client, p_elements_import_manquants
  );
  update public.publicites
  set photos_client_associees = p_photos_client_associees
  where id = v_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Publicité introuvable';
  end if;
  return v_id;
end
$function$;
revoke all on function public.enregistrer_publicite(uuid,text,text[],boolean,text,jsonb,jsonb)
  from public, anon, authenticated;
grant execute on function public.enregistrer_publicite(uuid,text,text[],boolean,text,jsonb,jsonb)
  to authenticated;

alter function app_private.verifier_photos_brouillon(uuid, jsonb)
  rename to verifier_photos_brouillon_compatibilite;

create function app_private.verifier_photos_brouillon(p_id uuid, p_donnees jsonb)
returns void
language plpgsql
set search_path = ''
as $function$
declare
  v_ligne jsonb;
  v_photo jsonb;
  v_source record;
  v_chemin text;
  v_chemins text[] := '{}'::text[];
begin
  perform app_private.verifier_photos_brouillon_compatibilite(p_id, p_donnees);
  for v_ligne in
    select value from jsonb_array_elements(p_donnees -> 'lignes')
    union all
    select value from jsonb_array_elements(coalesce(p_donnees -> 'elements_import_manquants', '[]'::jsonb))
  loop
    foreach v_chemin in array array[
      v_ligne ->> 'photo_proposition',
      v_ligne ->> 'photo_selection_client',
      v_ligne ->> 'photo'
    ]
    loop
      if v_chemin is not null then
        v_chemins := array_append(v_chemins, v_chemin);
      end if;
    end loop;
  end loop;
  for v_ligne in select value from jsonb_array_elements(p_donnees -> 'lignes')
  loop
    if not (v_ligne ? 'photos_selection_client_supplementaires') then continue; end if;
    if jsonb_typeof(v_ligne -> 'photos_selection_client_supplementaires') is distinct from 'array'
      or jsonb_array_length(v_ligne -> 'photos_selection_client_supplementaires') > 500
      or not (v_ligne ? 'photo_selection_client') then
      raise exception using errcode = '22023', message = 'Photos client supplémentaires invalides';
    end if;
    for v_photo in select value from jsonb_array_elements(v_ligne -> 'photos_selection_client_supplementaires')
    loop
      v_chemin := v_photo #>> '{}';
      if jsonb_typeof(v_photo) is distinct from 'string'
        or v_chemin !~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,100}[.]jpg$'
        or split_part(v_chemin, '/', 1) <> p_id::text
        or v_chemin = any(v_chemins)
        or not exists (
          select 1 from storage.objects
          where bucket_id = 'brouillons-vente' and name = v_chemin
        ) then
        raise exception using errcode = '22023', message = 'Photo client supplémentaire introuvable ou invalide';
      end if;
      v_chemins := array_append(v_chemins, v_chemin);
    end loop;
  end loop;
  if p_donnees ? 'photos_client_publicite_en_attente'
    and (jsonb_typeof(p_donnees -> 'photos_client_publicite_en_attente') is distinct from 'array'
      or jsonb_array_length(p_donnees -> 'photos_client_publicite_en_attente') > 500) then
    raise exception using errcode = '22023', message = 'Photos de publicité en attente invalides';
  end if;
  for v_source in
    select value as photo, false as est_rouge
    from jsonb_array_elements(coalesce(p_donnees -> 'photos_client_publicite_en_attente', '[]'::jsonb))
    union all
    select jsonb_build_object('photo', value -> 'photo_source_publicite'), true
    from jsonb_array_elements(coalesce(p_donnees -> 'elements_import_manquants', '[]'::jsonb))
    where value ? 'photo_source_publicite'
  loop
    v_photo := v_source.photo;
    v_chemin := v_photo ->> 'photo';
    if jsonb_typeof(v_photo) is distinct from 'object'
      or jsonb_typeof(v_photo -> 'photo') is distinct from 'string'
      or v_chemin !~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,120}[.]jpg$'
      or split_part(v_chemin, '/', 1) is distinct from p_donnees ->> 'publicite_id'
      or v_chemin = any(v_chemins)
      or not exists (
        select 1 from public.publicites as p
        where p.id::text = p_donnees ->> 'publicite_id'
          and (
            public.current_employe_role() = 'PROPRIETAIRE'
            or (public.current_employe_role() = 'GESTIONNAIRE'
              and public.current_employe_id() in (p.cree_par, p.assigned_to))
          )
      )
      or not exists (
        select 1 from storage.objects
        where bucket_id = 'photos-publicites-import' and name = v_chemin
      ) then
      raise exception using errcode = '22023', message = 'Photo de publicité source invalide ou inaccessible';
    end if;
    if not v_source.est_rouge and (
        jsonb_typeof(v_photo -> 'code') is distinct from 'string'
        or not exists (
          select 1 from jsonb_array_elements(p_donnees -> 'lignes') as ligne(value)
          where ligne.value ->> 'code' = v_photo ->> 'code'
        )
      ) then
      raise exception using errcode = '22023', message = 'Photo de publicité sans article';
    end if;
    v_chemins := array_append(v_chemins, v_chemin);
  end loop;
end
$function$;
revoke all on function app_private.verifier_photos_brouillon(uuid,jsonb)
  from public, anon, authenticated;

alter function public.soumettre_brouillon_vente(uuid, integer)
  set schema app_private;
revoke all on function app_private.soumettre_brouillon_vente(uuid, integer)
  from public, anon, authenticated;

create function public.soumettre_brouillon_vente(p_id uuid, p_version integer)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_donnees jsonb;
begin
  select donnees into v_donnees from public.brouillons_vente
  where id = p_id and cree_par = public.current_employe_id() for update;
  if v_donnees is null then
    raise exception using errcode = '42501', message = 'Brouillon inaccessible';
  end if;
  if jsonb_array_length(coalesce(v_donnees -> 'photos_client_publicite_en_attente', '[]'::jsonb)) > 0
    or exists (
      select 1 from jsonb_array_elements(coalesce(v_donnees -> 'elements_import_manquants', '[]'::jsonb))
      where value ? 'photo_source_publicite'
    ) then
    raise exception using errcode = '55000',
      message = 'Les photos de publicité doivent être copiées avant soumission';
  end if;
  return app_private.soumettre_brouillon_vente(p_id, p_version);
end
$function$;
revoke all on function public.soumettre_brouillon_vente(uuid, integer)
  from public, anon, authenticated;
grant execute on function public.soumettre_brouillon_vente(uuid, integer)
  to authenticated;

notify pgrst, 'reload schema';