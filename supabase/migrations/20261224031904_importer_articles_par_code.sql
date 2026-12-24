create function app_private.appliquer_articles_import(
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
  v_item jsonb;
  v_article public.articles%rowtype;
  v_fournisseur public.fournisseurs%rowtype;
  v_ancienne_localisation text;
  v_code text;
  v_nom text;
  v_image text;
  v_quantite integer;
  v_vente integer;
  v_prix jsonb;
  v_nouveau boolean;
  v_crees integer := 0;
  v_modifies integer := 0;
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
    select 1 from pg_catalog.jsonb_array_elements(p_articles) as item(value)
    group by nullif(btrim(item.value ->> 'code'), '')
    having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Codes-barres en double dans le fichier';
  end if;

  for v_item in
    select value from pg_catalog.jsonb_array_elements(p_articles)
    order by btrim(value ->> 'code')
  loop
    v_code := nullif(btrim(v_item ->> 'code'), '');
    if v_code is null then
      raise exception using errcode = '22023', message = 'Code-barres obligatoire';
    end if;
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('articles/import:' || v_code, 0)
    );
    select * into v_article from public.articles where code = v_code for update;
    v_nouveau := not found;
    if not v_nouveau and v_article.actif is not true then
      raise exception using errcode = '55000',
        message = format('L’article %s est archivé : restaurez-le avant import.', v_code);
    end if;

    v_fournisseur := null;
    v_ancienne_localisation := null;
    if not v_nouveau and v_article.fournisseur_id is not null then
      select * into v_fournisseur from public.fournisseurs
      where id = v_article.fournisseur_id for share;
      v_ancienne_localisation := v_fournisseur.localisation;
    end if;
    if nullif(btrim(v_item ->> 'fournisseur'), '') is not null then
      if (select count(*) from public.fournisseurs
          where lower(btrim(nom)) = lower(btrim(v_item ->> 'fournisseur'))
            and actif is true) <> 1 then
        raise exception using errcode = '22023',
          message = format('Fournisseur introuvable ou ambigu pour %s.', v_code);
      end if;
      select * into v_fournisseur from public.fournisseurs
      where lower(btrim(nom)) = lower(btrim(v_item ->> 'fournisseur'))
        and actif is true for share;
    end if;

    v_nom := coalesce(nullif(btrim(v_item ->> 'nom'), ''), v_article.nom);
    if v_item ? 'quantite' then
      if coalesce(v_item ->> 'quantite', '') !~ '^[0-9]+$' then
        raise exception using errcode = '22023',
          message = format('Quantité invalide pour %s.', v_code);
      end if;
      if (v_item ->> 'quantite')::numeric > 2147483647 then
        raise exception using errcode = '22023',
          message = format('Quantité invalide pour %s.', v_code);
      end if;
      v_quantite := (v_item ->> 'quantite')::integer;
    else
      v_quantite := v_article.quantite;
    end if;
    v_prix := null;
    if v_item ? 'prix_montant' then
      if coalesce(v_item ->> 'prix_montant', '') !~ '^[0-9]+(\.[0-9]{1,6})?$'
        or v_fournisseur.id is null
        or v_fournisseur.localisation is null
        or v_fournisseur.localisation not in ('CAMEROUN', 'ETRANGER') then
        raise exception using errcode = '22023',
          message = format('Prix ou fournisseur invalide pour %s.', v_code);
      end if;
      if nullif(v_item ->> 'devise', '') is not null
        and (v_item ->> 'devise') is distinct from
          (case when v_fournisseur.localisation = 'ETRANGER' then 'USD' else 'FCFA' end) then
        raise exception using errcode = '22023',
          message = format('La devise ne correspond pas au fournisseur de %s.', v_code);
      end if;
      v_prix := app_private.calculer_prix_fournisseur(
        (v_item ->> 'prix_montant')::numeric, v_fournisseur.localisation, p_taux_attendu
      );
    elsif not v_nouveau and v_fournisseur.id is distinct from v_article.fournisseur_id
      and v_fournisseur.localisation is distinct from v_ancienne_localisation then
      raise exception using errcode = '22023',
        message = format('Le changement de devise de %s nécessite un prix d’achat.', v_code);
    end if;

    if v_item ? 'prix_vente' then
      if coalesce(v_item ->> 'prix_vente', '') !~ '^[0-9]+$' then
        raise exception using errcode = '22023',
          message = format('Prix de vente invalide pour %s.', v_code);
      end if;
      if (v_item ->> 'prix_vente')::numeric > 2147483647 then
        raise exception using errcode = '22023',
          message = format('Prix de vente invalide pour %s.', v_code);
      end if;
      v_vente := (v_item ->> 'prix_vente')::integer;
    else
      v_vente := v_article.prix_vente;
    end if;
    v_image := nullif(btrim(v_item ->> 'image_url'), '');
    if v_image is not null and (
      v_image not like 'articles/import/%'
      or not exists (
        select 1 from storage.objects where bucket_id = 'divina-images'
          and name = v_image and owner_id = auth.uid()::text
      )
    ) then
      raise exception using errcode = '22023',
        message = format('Photo importée invalide pour %s.', v_code);
    end if;

    if v_nouveau then
      if v_nom is null or v_quantite is null or v_prix is null
        or v_fournisseur.id is null then
        raise exception using errcode = '22023',
          message = format('Nouvel article %s incomplet : nom, quantité, fournisseur et prix d’achat requis.', v_code);
      end if;
      if v_vente is null then
        if (v_prix ->> 'fcfa')::numeric * 3 > 2147483647 then
          raise exception using errcode = '22003', message = 'Prix de vente trop élevé';
        end if;
        v_vente := (v_prix ->> 'fcfa')::integer * 3;
      end if;
      insert into public.articles (
        code, nom, categorie, quantite, prix_achat, prix_achat_usd,
        prix_vente, fournisseur_id, image_url, actif, updated_at
      ) values (
        v_code, v_nom, coalesce(nullif(btrim(v_item ->> 'categorie'), ''), 'Divers'),
        v_quantite, (v_prix ->> 'fcfa')::integer, (v_prix ->> 'usd')::numeric,
        v_vente, v_fournisseur.id, v_image, true, now()
      ) returning * into v_article;
      if v_quantite > 0 then
        insert into public.mouvements_stock (
          article_id, employe_id, type, variation, reference_type, motif
        ) values (
          v_article.id, v_employe, 'RECEPTION', v_quantite, 'IMPORT_ARTICLES',
          format('Stock initial importé pour %s', v_nom)
        );
      end if;
      v_crees := v_crees + 1;
    else
      if v_quantite is distinct from v_article.quantite then
        insert into public.mouvements_stock (
          article_id, employe_id, type, variation, reference_type, motif
        ) values (
          v_article.id, v_employe, 'AJUSTEMENT', v_quantite - v_article.quantite,
          'IMPORT_ARTICLES', 'Ajustement par import Excel'
        );
      end if;
      update public.articles set
        nom = v_nom,
        categorie = coalesce(nullif(btrim(v_item ->> 'categorie'), ''), categorie),
        quantite = v_quantite,
        prix_vente = v_vente,
        prix_achat = coalesce((v_prix ->> 'fcfa')::integer, prix_achat),
        prix_achat_usd = coalesce((v_prix ->> 'usd')::numeric, prix_achat_usd),
        fournisseur_id = v_fournisseur.id,
        updated_at = now()
      where id = v_article.id;
      v_modifies := v_modifies + 1;
    end if;
  end loop;
  return jsonb_build_object('crees', v_crees, 'modifies', v_modifies);
end
$function$;
revoke all on function app_private.appliquer_articles_import(jsonb, numeric)
  from public, anon, authenticated;

create table public.imports_articles (
  id uuid primary key default gen_random_uuid(),
  employe_id uuid not null references public.employes(id),
  created_at timestamptz not null default now()
);

create table public.import_articles_lignes (
  id uuid primary key default gen_random_uuid(),
  import_id uuid not null references public.imports_articles(id) on delete cascade,
  numero integer not null check (numero > 0),
  donnees jsonb not null check (jsonb_typeof(donnees) = 'object'),
  raison text not null,
  detail text,
  statut text not null default 'EN_ATTENTE'
    check (statut in ('EN_ATTENTE', 'CREE', 'MIS_A_JOUR', 'IGNORE')),
  code_resultat text,
  traite_le timestamptz,
  traite_par uuid references public.employes(id),
  unique (import_id, numero)
);

create index import_articles_lignes_attente_idx
  on public.import_articles_lignes (import_id, numero)
  where statut = 'EN_ATTENTE';
create unique index import_articles_lignes_photo_idx
  on public.import_articles_lignes ((donnees ->> 'photo_chemin'))
  where donnees ->> 'photo_chemin' is not null;

alter table public.imports_articles enable row level security;
alter table public.import_articles_lignes enable row level security;
revoke all on public.imports_articles, public.import_articles_lignes
  from public, anon, authenticated;
grant select on public.imports_articles, public.import_articles_lignes
  to authenticated;
create policy imports_articles_proprietaire on public.imports_articles
  for select to authenticated
  using (public.current_employe_id() is not null
    and public.current_employe_role() = 'PROPRIETAIRE');
create policy import_articles_lignes_proprietaire on public.import_articles_lignes
  for select to authenticated
  using (public.current_employe_id() is not null
    and public.current_employe_role() = 'PROPRIETAIRE');

create table app_private.import_photo_identifiants (
  photo_id uuid not null references public.photos_articles(id) on delete cascade,
  identifiant text not null,
  primary key (photo_id, identifiant)
);
revoke all on app_private.import_photo_identifiants from public, anon, authenticated;

create function app_private.ajouter_photo_import(
  p_code text, p_identifiant text, p_chemin text
)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
  v_photo uuid;
begin
  select * into v_article from public.articles where code = p_code for update;
  if v_article.id is null or v_article.actif is not true then
    raise exception using errcode = '22023', message = 'Article actif introuvable';
  end if;
  if p_identifiant !~ '^articles/(galerie|import)/[a-zA-Z0-9_-]+[.](jpg|jpeg|png|webp)$'
    or p_chemin !~ '^articles/galerie/[a-zA-Z0-9_-]+[.]jpg$' then
    raise exception using errcode = '22023', message = 'Identifiant de photo invalide';
  end if;
  if exists (
    select 1 from public.photos_articles p
    where p.article_id = v_article.id
      and (p.chemin = p_identifiant or exists (
        select 1 from app_private.import_photo_identifiants i
        where i.photo_id = p.id and i.identifiant = p_identifiant
      ))
  ) then
    return false;
  end if;
  if not exists (
    select 1 from storage.objects where bucket_id = 'divina-images' and name = p_chemin
  ) then
    raise exception using errcode = '22023', message = 'Photo importée introuvable';
  end if;
  insert into public.photos_articles(article_id, chemin)
  values (v_article.id, p_chemin) returning id into v_photo;
  insert into app_private.import_photo_identifiants(photo_id, identifiant)
  values (v_photo, p_identifiant);
  if v_article.image_url is null or btrim(v_article.image_url) = '' then
    update public.articles set image_url = p_chemin, updated_at = now()
    where id = v_article.id;
  end if;
  return true;
end
$function$;
revoke all on function app_private.ajouter_photo_import(text, text, text)
  from public, anon, authenticated;

create function public.importer_articles_par_code(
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
  v_nom text;
  v_id uuid;
  v_actif boolean;
  v_raison text;
  v_detail text;
  v_statut text;
  v_photo_identifiant text;
  v_photo_chemin text;
  v_photos_a_supprimer jsonb := '[]'::jsonb;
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
    v_photo_identifiant := nullif(btrim(v_item ->> 'photo_identifiant'), '');
    v_photo_chemin := nullif(btrim(v_item ->> 'photo_chemin'), '');
    if (v_photo_identifiant is null) <> (v_photo_chemin is null)
      or (v_item ? 'photo_non_identifiee'
        and jsonb_typeof(v_item -> 'photo_non_identifiee') <> 'boolean') then
      raise exception using errcode = '22023', message = 'Données photo invalides';
    end if;
    if v_photo_chemin is not null and (
      v_photo_identifiant !~ '^articles/(galerie|import)/[a-zA-Z0-9_-]+[.](jpg|jpeg|png|webp)$'
      or v_photo_chemin !~ '^articles/galerie/[a-zA-Z0-9_-]+[.]jpg$'
      or not exists (
        select 1 from storage.objects where bucket_id = 'divina-images'
          and name = v_photo_chemin and owner_id = auth.uid()::text
      )
    ) then
      raise exception using errcode = '22023', message = 'Photo téléversée invalide';
    end if;
    if v_photo_chemin is not null then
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
    v_code := nullif(btrim(v_item ->> 'code'), '');
    v_nom := nullif(btrim(v_item ->> 'nom'), '');
    v_raison := null;
    v_detail := null;
    v_statut := null;
    if v_code is null then
      if v_nom is not null then
        perform pg_catalog.pg_advisory_xact_lock(
          pg_catalog.hashtextextended('articles/import-nom:' || v_nom, 0)
        );
        if exists (select 1 from public.articles where btrim(nom) = v_nom) then
          v_raison := 'SIMILAIRE';
          v_detail := 'Article similaire déjà existant';
        end if;
      end if;
      if v_raison is null then
        v_code := 'IMP-' || gen_random_uuid()::text;
        begin
          perform app_private.appliquer_articles_import(
            jsonb_build_array(v_item || jsonb_build_object('code', v_code)), p_taux_attendu
          );
          if v_photo_chemin is not null and not app_private.ajouter_photo_import(
            v_code, v_photo_identifiant, v_photo_chemin
          ) then
            v_photos_a_supprimer := v_photos_a_supprimer || jsonb_build_array(v_photo_chemin);
          end if;
          v_crees := v_crees + 1;
          v_statut := 'CREE';
        exception when sqlstate '22023' or sqlstate '22003' then
          get stacked diagnostics v_detail = message_text;
          v_raison := 'DONNEES_INVALIDES';
        end;
      end if;
    else
      perform pg_catalog.pg_advisory_xact_lock(
        pg_catalog.hashtextextended('articles/import:' || v_code, 0)
      );
      select id, actif into v_id, v_actif
      from public.articles where code = v_code for update;
      if v_id is null then
        v_raison := 'CODE_INCONNU';
        v_detail := 'Code-barres inconnu';
      elsif v_actif is not true then
        v_raison := 'ARCHIVE';
        v_detail := 'Article archivé : à examiner';
      else
        begin
          perform app_private.appliquer_articles_import(
            jsonb_build_array(v_item), p_taux_attendu
          );
          if v_photo_chemin is not null and not app_private.ajouter_photo_import(
            v_code, v_photo_identifiant, v_photo_chemin
          ) then
            v_photos_a_supprimer := v_photos_a_supprimer || jsonb_build_array(v_photo_chemin);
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
    'import_id', v_import, 'crees', v_crees,
    'modifies', v_modifies, 'en_attente', v_attente,
    'photos_a_supprimer', v_photos_a_supprimer
  );
end
$function$;
revoke all on function public.importer_articles_par_code(jsonb, numeric)
  from public, anon, authenticated;
grant execute on function public.importer_articles_par_code(jsonb, numeric)
  to authenticated;

create function public.traiter_ligne_import_article(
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
        - 'photo_identifiant' - 'photo_non_identifiee'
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
  perform app_private.appliquer_articles_import(
    jsonb_build_array(v_item || jsonb_build_object('code', v_code)), p_taux_attendu
  );
  if v_photo_chemin is not null and not app_private.ajouter_photo_import(
    v_code, v_item ->> 'photo_identifiant', v_photo_chemin
  ) then
    v_photo_a_supprimer := v_photo_chemin;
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
revoke all on function public.traiter_ligne_import_article(uuid, text, text, jsonb, numeric)
  from public, anon, authenticated;
grant execute on function public.traiter_ligne_import_article(uuid, text, text, jsonb, numeric)
  to authenticated;