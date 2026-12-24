create or replace function public.importer_articles_par_code(
  p_articles jsonb,
  p_taux_attendu numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_import uuid;
  v_item jsonb;
  v_numero bigint;
  v_code text;
  v_id uuid;
  v_actif boolean;
  v_raison text;
  v_detail text;
  v_statut text;
  v_photo_chemin text;
  v_photo_correspondante text;
  v_crees integer := 0;
  v_modifies integer := 0;
  v_attente integer := 0;
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_articles) is distinct from 'array'
    or jsonb_array_length(p_articles) = 0 then
    raise exception using errcode = '22023', message = 'Liste d’articles invalide';
  end if;
  if exists (
    select 1 from pg_catalog.jsonb_array_elements(p_articles) item(value)
    where nullif(btrim(item.value ->> 'photo_chemin'), '') is not null
    group by btrim(item.value ->> 'photo_chemin') having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Photo téléversée réutilisée';
  end if;
  insert into public.imports_articles(employe_id)
  values (v_employe) returning id into v_import;
  for v_item, v_numero in
    select item.value, item.ordinality
    from pg_catalog.jsonb_array_elements(p_articles) with ordinality as item(value, ordinality)
  loop
    if jsonb_typeof(v_item) is distinct from 'object' then
      raise exception using errcode = '22023', message = 'Ligne d’import invalide';
    end if;
    v_item := v_item - 'image_url';
    v_photo_chemin := nullif(btrim(v_item ->> 'photo_chemin'), '');
    v_photo_correspondante := nullif(btrim(v_item ->> 'photo_correspondante'), '');
    if v_item ? 'photo_non_identifiee'
      or (v_photo_chemin is not null and v_photo_correspondante is not null)
      or (v_photo_chemin is null and v_item ? 'photo_identifiant')
      or (v_photo_chemin is not null and v_item ->> 'photo_identifiant' is distinct from v_photo_chemin) then
      raise exception using errcode = '22023',
        message = 'Import photo incompatible : actualisez l’application puis réessayez';
    end if;
    if v_photo_chemin is not null then
      if v_photo_chemin !~ '^articles/galerie/[a-zA-Z0-9_-]+[.]jpg$'
        or not exists (
          select 1 from storage.objects where bucket_id = 'divina-images'
            and name = v_photo_chemin and owner_id = auth.uid()::text
        ) then
        raise exception using errcode = '22023', message = 'Photo téléversée invalide';
      end if;
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('articles/import-photo:' || v_photo_chemin, 0)
      );
      if exists (select 1 from public.photos_articles where chemin = v_photo_chemin)
        or exists (
          select 1 from public.import_articles_lignes
          where donnees ->> 'photo_chemin' = v_photo_chemin
        ) then
        raise exception using errcode = '22023', message = 'Photo téléversée déjà utilisée';
      end if;
    end if;
    if v_photo_correspondante is not null then
      perform 1 from public.photos_articles
      where chemin = v_photo_correspondante limit 1 for key share;
      if not found then
        raise exception using errcode = '22023',
          message = 'La photo correspondante a été retirée de la galerie ; recommencez l’import';
      end if;
    end if;
    v_code := nullif(btrim(v_item ->> 'code'), '');
    v_raison := null;
    v_detail := null;
    v_statut := null;
    if v_code is null then
      v_code := 'IMP-' || gen_random_uuid()::text;
      begin
        perform app_private.appliquer_articles_import(
          jsonb_build_array(v_item || jsonb_build_object('code', v_code)), p_taux_attendu
        );
        if v_photo_chemin is not null then
          perform app_private.ajouter_photo_import(v_code, v_photo_chemin, v_photo_chemin);
        elsif v_photo_correspondante is not null then
          update public.articles set image_url = v_photo_correspondante, updated_at = now()
          where code = v_code;
        end if;
        v_crees := v_crees + 1;
        v_statut := 'CREE';
      exception when sqlstate '22023' or sqlstate '22003' then
        get stacked diagnostics v_detail = message_text;
        v_raison := 'DONNEES_INVALIDES';
      end;
    else
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('articles/import:' || v_code, 0)
      );
      select id, actif into v_id, v_actif
      from public.articles where code = v_code for update;
      if v_id is null then
        v_raison := 'CODE_INCONNU';
        v_detail := 'Code-barres introuvable dans le système.';
      elsif v_actif is not true then
        v_raison := 'ARCHIVE';
        v_detail := 'Article archivé : à examiner';
      elsif v_photo_chemin is not null then
        v_raison := 'PHOTO_DIFFERENTE';
        v_detail := 'Code-barres trouvé, mais la photo importée ne correspond à aucune photo de la galerie.';
      else
        begin
          perform app_private.appliquer_articles_import(jsonb_build_array(v_item), p_taux_attendu);
          if v_photo_correspondante is not null then
            update public.articles set image_url = v_photo_correspondante, updated_at = now()
            where id = v_id;
          end if;
          v_modifies := v_modifies + 1;
          v_statut := 'MIS_A_JOUR';
        exception when sqlstate '22023' or sqlstate '22003' then
          get stacked diagnostics v_detail = message_text;
          v_raison := 'DONNEES_INVALIDES';
        end;
      end if;
    end if;
    if v_raison is not null then
      insert into public.import_articles_lignes(import_id, numero, donnees, raison, detail)
      values (v_import, v_numero::integer, v_item, v_raison, v_detail);
      v_attente := v_attente + 1;
    else
      insert into public.import_articles_lignes(
        import_id, numero, donnees, raison, statut, code_resultat, traite_le, traite_par
      ) values (
        v_import, v_numero::integer, v_item, 'AUCUNE', v_statut, v_code, now(), v_employe
      );
    end if;
  end loop;
  return jsonb_build_object(
    'import_id', v_import, 'crees', v_crees, 'modifies', v_modifies,
    'en_attente', v_attente, 'photos_a_supprimer', '[]'::jsonb
  );
end
$function$;

create or replace function public.traiter_ligne_import_article(
  p_ligne_id uuid,
  p_action text,
  p_code text default null,
  p_modifications jsonb default '{}'::jsonb,
  p_taux_attendu numeric default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_ligne public.import_articles_lignes%rowtype;
  v_item jsonb;
  v_code text;
  v_article public.articles%rowtype;
  v_statut text;
  v_photo_chemin text;
  v_photo_correspondante text;
  v_photo_a_supprimer text;
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_ligne from public.import_articles_lignes
  where id = p_ligne_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Ligne d’import introuvable';
  end if;
  if v_ligne.statut <> 'EN_ATTENTE' then
    raise exception using errcode = '55000', message = 'Cette ligne a déjà été traitée';
  end if;
  v_photo_chemin := nullif(btrim(v_ligne.donnees ->> 'photo_chemin'), '');
  v_photo_correspondante := nullif(btrim(v_ligne.donnees ->> 'photo_correspondante'), '');
  if p_action = 'IGNORER' then
    update public.import_articles_lignes
    set statut = 'IGNORE', traite_le = now(), traite_par = v_employe
    where id = v_ligne.id;
    return jsonb_build_object('statut', 'IGNORE', 'photo_a_supprimer', v_photo_chemin);
  end if;
  if p_action is null or p_action not in ('CREER', 'METTRE_A_JOUR')
    or jsonb_typeof(p_modifications) is distinct from 'object' then
    raise exception using errcode = '22023', message = 'Action ou données invalides';
  end if;
  v_item := (
    v_ligne.donnees || (
      p_modifications - 'image_url' - 'photo_chemin'
        - 'photo_identifiant' - 'photo_non_identifiee' - 'photo_correspondante'
    )
  ) - 'image_url';
  v_code := coalesce(nullif(btrim(p_code), ''), nullif(btrim(v_item ->> 'code'), ''));
  if p_action = 'CREER' and v_code is null then
    v_code := 'IMP-' || gen_random_uuid()::text;
  elsif v_code is null then
    raise exception using errcode = '22023', message = 'Sélectionnez un article existant';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('articles/import:' || v_code, 0)
  );
  select * into v_article from public.articles where code = v_code for update;
  if p_action = 'CREER' and v_article.id is not null then
    raise exception using errcode = '23505', message = 'Ce code appartient déjà à un article';
  elsif p_action = 'METTRE_A_JOUR'
    and (v_article.id is null or v_article.actif is not true) then
    raise exception using errcode = '22023', message = 'Article actif introuvable';
  end if;
  if v_photo_correspondante is not null then
    perform 1 from public.photos_articles
    where chemin = v_photo_correspondante limit 1 for key share;
    if not found then
      raise exception using errcode = '22023',
        message = 'La photo correspondante a été retirée de la galerie';
    end if;
  end if;
  perform app_private.appliquer_articles_import(
    jsonb_build_array(v_item || jsonb_build_object('code', v_code)), p_taux_attendu
  );
  if v_photo_chemin is not null and not app_private.ajouter_photo_import(
    v_code, v_item ->> 'photo_identifiant', v_photo_chemin
  ) then
    v_photo_a_supprimer := v_photo_chemin;
  elsif v_photo_correspondante is not null then
    update public.articles set image_url = v_photo_correspondante, updated_at = now()
    where code = v_code;
  end if;
  v_statut := case when p_action = 'CREER' then 'CREE' else 'MIS_A_JOUR' end;
  update public.import_articles_lignes
  set statut = v_statut, code_resultat = v_code, traite_le = now(), traite_par = v_employe
  where id = v_ligne.id;
  return jsonb_build_object(
    'statut', v_statut, 'code', v_code, 'photo_a_supprimer', v_photo_a_supprimer
  );
end
$function$;

notify pgrst, 'reload schema';