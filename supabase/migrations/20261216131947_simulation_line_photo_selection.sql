create function public.modifier_photos_lignes_simulation(
  p_simulation_id uuid,
  p_photos jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
  v_bon public.commandes_fournisseurs%rowtype;
  v_item jsonb;
  v_code text;
  v_photo_url text;
  v_article_id uuid;
  v_synchro text := pg_catalog.current_setting(
    'app_private.synchro_bon_simulation', true
  );
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if pg_catalog.jsonb_typeof(p_photos) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Liste de photos invalide';
  end if;
  if pg_catalog.jsonb_array_length(p_photos) = 0 then
    raise exception using errcode = '22023', message = 'Liste de photos invalide';
  end if;
  if exists (
    select 1
    from pg_catalog.jsonb_array_elements(p_photos) as item(value)
    group by nullif(pg_catalog.btrim(item.value ->> 'code'), '')
    having nullif(pg_catalog.btrim(item.value ->> 'code'), '') is null
      or count(*) > 1
  ) then
    raise exception using errcode = '22023',
      message = 'Code d’article absent ou dupliqué';
  end if;

  select * into v_bon
  from public.commandes_fournisseurs
  where simulation_id = p_simulation_id
    and bon_principal_id is null
    and statut <> 'ANNULEE'
  for update;
  select * into v_simulation
  from public.simulations_objectif
  where id = p_simulation_id
  for update;
  if not found or v_simulation.annulee_le is not null then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  if v_simulation.bon_commande_cree and v_bon.id is null then
    raise exception using errcode = '55000',
      message = 'Le bon associé a changé. Actualisez la simulation';
  end if;
  if v_simulation.bon_commande_cree and v_bon.payee then
    raise exception using errcode = '55000',
      message = 'La simulation est verrouillée car le bon est intégralement payé';
  end if;

  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  for v_item in
    select value from pg_catalog.jsonb_array_elements(p_photos)
  loop
    v_code := pg_catalog.btrim(v_item ->> 'code');
    v_photo_url := nullif(pg_catalog.btrim(v_item ->> 'photo_url'), '');
    if v_photo_url is null then
      raise exception using errcode = '22023', message = 'Photo invalide';
    end if;

    select ligne.article_id into v_article_id
    from public.simulations_objectif_lignes as ligne
    where ligne.simulation_id = p_simulation_id and ligne.code = v_code
    for update;
    if not found then
      raise exception using errcode = 'P0002',
        message = 'Article introuvable dans la simulation';
    end if;
    if v_simulation.bon_commande_cree and exists (
      select 1
      from public.commandes_fournisseurs_lignes ligne
      join public.commandes_fournisseurs bon on bon.id = ligne.commande_id
      where (bon.id = v_bon.id or bon.bon_principal_id = v_bon.id)
        and bon.statut <> 'ANNULEE' and ligne.code = v_code
    ) then
      raise exception using errcode = '55000',
        message = 'Choisissez la ligne concernée dans le bon fournisseur';
    end if;
    if not exists (
      select 1 from public.photos_articles as photo
      where photo.article_id = v_article_id and photo.chemin = v_photo_url
    ) then
      raise exception using errcode = '22023',
        message = 'La photo choisie ne figure pas dans la galerie de cet article';
    end if;

    update public.simulations_objectif_lignes
    set image_url = v_photo_url
    where simulation_id = p_simulation_id and code = v_code;
  end loop;
  perform pg_catalog.set_config(
    'app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true
  );
end
$function$;
revoke all on function public.modifier_photos_lignes_simulation(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.modifier_photos_lignes_simulation(uuid, jsonb)
  to authenticated;

create function app_private.initialiser_photo_ligne_bon_simulation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_simulation_id uuid;
  v_photo_url text;
begin
  if new.photo_commande_url is not null then
    return new;
  end if;

  select coalesce(b.simulation_id, principal.simulation_id)
  into v_simulation_id
  from public.commandes_fournisseurs b
  left join public.commandes_fournisseurs principal
    on principal.id = b.bon_principal_id
  where b.id = new.commande_id;

  if v_simulation_id is not null then
    select ligne.image_url into v_photo_url
    from public.simulations_objectif_lignes ligne
    where ligne.simulation_id = v_simulation_id and ligne.code = new.code;
    new.photo_commande_url := v_photo_url;
  end if;
  return new;
end
$function$;
revoke all on function app_private.initialiser_photo_ligne_bon_simulation()
  from public, anon, authenticated;

create trigger initialiser_photo_ligne_bon_simulation
before insert on public.commandes_fournisseurs_lignes
for each row execute function app_private.initialiser_photo_ligne_bon_simulation();

create function public.modifier_photos_bon_fournisseur(
  p_bon_id uuid,
  p_version timestamptz,
  p_photos jsonb
)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_principal public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_item jsonb;
  v_ligne_id uuid;
  v_photo_url text;
  v_simulation_id uuid;
  v_version timestamptz;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if pg_catalog.jsonb_typeof(p_photos) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Liste de photos invalide';
  end if;
  if pg_catalog.jsonb_array_length(p_photos) = 0 then
    raise exception using errcode = '22023', message = 'Liste de photos invalide';
  end if;
  if exists (
    select 1
    from pg_catalog.jsonb_array_elements(p_photos) as item(value)
    group by nullif(pg_catalog.btrim(item.value ->> 'ligne_id'), '')
    having nullif(pg_catalog.btrim(item.value ->> 'ligne_id'), '') is null
      or count(*) > 1
  ) then
    raise exception using errcode = '22023',
      message = 'Ligne de bon absente ou dupliquée';
  end if;

  select * into v_bon
  from public.commandes_fournisseurs
  where id = p_bon_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable';
  end if;
  select * into v_principal
  from public.commandes_fournisseurs
  where id = coalesce(v_bon.bon_principal_id, v_bon.id)
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon principal introuvable';
  end if;
  select * into v_bon
  from public.commandes_fournisseurs
  where id = p_bon_id
  for update;
  if not found or coalesce(v_bon.bon_principal_id, v_bon.id) <> v_principal.id
    or v_bon.statut = 'ANNULEE'
    or v_principal.statut = 'ANNULEE' then
    raise exception using errcode = '55000', message = 'Ce bon ne peut pas être modifié';
  end if;
  if p_version is null or p_version is distinct from v_bon.updated_at then
    raise exception using errcode = '55000',
      message = 'Le bon a changé. Actualisez-le avant de modifier sa photo';
  end if;
  v_simulation_id := coalesce(v_bon.simulation_id, v_principal.simulation_id);
  if v_simulation_id is not null and v_principal.payee then
    raise exception using errcode = '55000',
      message = 'La simulation est verrouillée car le bon est intégralement payé';
  end if;
  if v_simulation_id is null and v_bon.payee then
    raise exception using errcode = '55000', message = 'Ce bon est déjà payé';
  end if;

  for v_item in
    select value from pg_catalog.jsonb_array_elements(p_photos)
  loop
    if pg_catalog.jsonb_typeof(v_item) is distinct from 'object'
      or coalesce(v_item ->> 'ligne_id', '') !~
        '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
      raise exception using errcode = '22023', message = 'Ligne de bon invalide';
    end if;
    v_ligne_id := (v_item ->> 'ligne_id')::uuid;
    v_photo_url := nullif(pg_catalog.btrim(v_item ->> 'photo_url'), '');
    if v_photo_url is null then
      raise exception using errcode = '22023', message = 'Photo invalide';
    end if;
    select * into v_ligne
    from public.commandes_fournisseurs_lignes
    where id = v_ligne_id and commande_id = p_bon_id
    for update;
    if not found then
      raise exception using errcode = 'P0002', message = 'Ligne de bon introuvable';
    end if;
    perform app_private.verifier_photo_ligne_commande(v_photo_url, v_ligne.code);
    update public.commandes_fournisseurs_lignes
    set photo_commande_url = v_photo_url
    where id = v_ligne.id;
  end loop;
  update public.commandes_fournisseurs
  set updated_at = clock_timestamp()
  where id = p_bon_id
  returning updated_at into v_version;
  return v_version;
end
$function$;

revoke all on function public.modifier_photos_bon_fournisseur(uuid, timestamptz, jsonb)
  from public, anon, authenticated;
grant execute on function public.modifier_photos_bon_fournisseur(uuid, timestamptz, jsonb)
  to authenticated;

notify pgrst, 'reload schema';