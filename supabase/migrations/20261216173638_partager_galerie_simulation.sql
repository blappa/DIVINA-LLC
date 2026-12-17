create or replace function public.modifier_photos_lignes_simulation(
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

    perform 1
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
    select article.id into v_article_id
    from public.articles as article
    where article.code = v_code
      and exists (
        select 1 from public.get_photos_article(v_code) as photo
        where photo.chemin = v_photo_url
      );
    if not found then
      raise exception using errcode = '22023',
        message = 'La photo choisie ne figure pas dans la galerie de cet article';
    end if;

    update public.simulations_objectif_lignes
    set image_url = v_photo_url, article_id = v_article_id
    where simulation_id = p_simulation_id and code = v_code;
  end loop;
  perform pg_catalog.set_config(
    'app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true
  );
end
$function$;