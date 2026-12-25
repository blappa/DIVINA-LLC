create policy fournisseurs_lecture_administrateur on public.fournisseurs
  for select to authenticated
  using (actif is true and (select app_private.est_administrateur_actif()));

create function app_private.creer_article_interne(
  p_code text, p_description text, p_prix_achat integer, p_fournisseur text
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
  v_fournisseur public.fournisseurs%rowtype;
  v_chiffres text;
  v_code text;
  v_somme integer;
  v_index integer;
  v_tentative integer;
  v_reussi boolean := false;
begin
  if nullif(btrim(p_description), '') is null
    or nullif(btrim(p_fournisseur), '') is null then
    raise exception using errcode = '22023',
      message = 'Description et fournisseur obligatoires';
  end if;
  if p_prix_achat is null or p_prix_achat < 0 then
    raise exception using errcode = '22023', message = 'Prix d’achat invalide';
  end if;
  select f.* into v_fournisseur from public.fournisseurs f
  where f.nom = btrim(p_fournisseur) and f.actif is true for update;
  if v_fournisseur.id is null then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;
  if nullif(btrim(p_code), '') is not null then
    insert into public.articles (
      code, nom, categorie, prix_achat, prix_vente, quantite, actif, updated_at
    ) values (
      btrim(p_code), btrim(p_description), 'Divers', p_prix_achat, 0, 0, true, now()
    ) returning * into v_article;
  else
    for v_tentative in 1..20 loop
      v_chiffres := lpad(floor(random() * 1000000000000)::bigint::text, 12, '0');
      v_somme := 0;
      for v_index in 1..12 loop
        v_somme := v_somme + substring(v_chiffres from v_index for 1)::integer
          * case when v_index % 2 = 0 then 3 else 1 end;
      end loop;
      v_code := v_chiffres || ((10 - v_somme % 10) % 10)::text;
      begin
        insert into public.articles (
          code, nom, categorie, prix_achat, prix_vente, quantite, actif, updated_at
        ) values (
          v_code, btrim(p_description), 'Divers', p_prix_achat, 0, 0, true, now()
        ) returning * into v_article;
        v_reussi := true;
        exit;
      exception when unique_violation then
        null;
      end;
    end loop;
    if not v_reussi then
      raise exception using errcode = '23505',
        message = 'Impossible de générer un code-barres unique';
    end if;
  end if;
  update public.fournisseurs
  set produits = array_append(produits, v_article.nom)
  where id = v_fournisseur.id and not (v_article.nom = any(produits));
  return jsonb_build_object(
    'code', v_article.code, 'nom', v_article.nom, 'categorie', v_article.categorie,
    'prix_achat', v_article.prix_achat, 'prix_vente', v_article.prix_vente,
    'quantite', v_article.quantite
  );
end
$function$;
revoke all on function app_private.creer_article_interne(text, text, integer, text)
  from public, anon, authenticated;

create or replace function public.creer_article(
  p_code text, p_description text, p_prix_achat integer, p_fournisseur text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not (select app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur';
  end if;
  return app_private.creer_article_interne(p_code, p_description, p_prix_achat, p_fournisseur);
end
$function$;

create or replace function public.creer_article_photo_bon_fournisseur(
  p_fournisseur_id uuid, p_nom text, p_prix_usd numeric, p_prix_vente integer,
  p_taux_attendu numeric, p_photo text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_fournisseur public.fournisseurs%rowtype;
  v_taux numeric;
  v_achat numeric;
  v_article jsonb;
  v_resultat public.articles%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if nullif(btrim(p_nom), '') is null or p_prix_usd is null or p_prix_usd < 0
    or p_prix_usd >= 1000000000000 or p_prix_usd <> round(p_prix_usd, 6)
    or p_prix_vente is null or p_prix_vente < 0 then
    raise exception using errcode = '22023', message = 'Informations article invalides';
  end if;
  if p_photo is null or p_photo !~ '^articles/galerie/[a-zA-Z0-9_-]+[.]jpg$'
    or not exists (
      select 1 from storage.objects where bucket_id = 'divina-images'
        and name = p_photo and owner_id = (select auth.uid())::text
    ) then
    raise exception using errcode = '22023', message = 'Photo téléversée introuvable';
  end if;
  select * into v_fournisseur from public.fournisseurs
  where id = p_fournisseur_id and actif is true for update;
  if v_fournisseur.id is null then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;
  select taux into v_taux from app_private.taux_change_usd where id for share;
  if v_taux is null or v_taux is distinct from p_taux_attendu then
    raise exception using errcode = '55000',
      message = 'Le taux global est absent ou a changé. Vérifiez le taux avant de continuer';
  end if;
  v_achat := round(p_prix_usd * v_taux);
  if v_achat > 2147483647 then
    raise exception using errcode = '22003', message = 'Prix converti trop élevé';
  end if;
  v_article := app_private.creer_article_interne('', btrim(p_nom), v_achat::integer, v_fournisseur.nom);
  update public.articles set fournisseur_id = p_fournisseur_id,
    prix_achat_usd = p_prix_usd, prix_vente = p_prix_vente,
    image_url = p_photo, updated_at = now()
  where code = v_article ->> 'code' returning * into v_resultat;
  return jsonb_build_object(
    'code', v_resultat.code, 'nom', v_resultat.nom,
    'prix_vente', v_resultat.prix_vente, 'quantite', v_resultat.quantite,
    'categorie', v_resultat.categorie, 'prix_achat', v_resultat.prix_achat,
    'prix_achat_usd', v_resultat.prix_achat_usd, 'image_url', v_resultat.image_url
  );
end
$function$;

create or replace function public.creer_article_devise(
  p_code text, p_description text, p_fournisseur_id uuid,
  p_montant numeric, p_taux_attendu numeric, p_localisation_attendue text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_fournisseur public.fournisseurs%rowtype;
  v_prix jsonb;
  v_article jsonb;
begin
  if not (select app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur';
  end if;
  select * into v_fournisseur from public.fournisseurs
  where id = p_fournisseur_id and actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;
  if v_fournisseur.localisation is distinct from p_localisation_attendue then
    raise exception using errcode = '55000', message = 'Localisation modifiée, actualisez le fournisseur';
  end if;
  if exists (select 1 from public.fournisseurs
    where nom = v_fournisseur.nom and actif is true and id <> v_fournisseur.id) then
    raise exception using errcode = '22023', message = 'Plusieurs fournisseurs portent ce nom ; renommez-les avant de créer un article';
  end if;
  v_prix := app_private.calculer_prix_fournisseur(
    p_montant, v_fournisseur.localisation, p_taux_attendu
  );
  v_article := app_private.creer_article_interne(
    p_code, p_description, (v_prix ->> 'fcfa')::integer, v_fournisseur.nom
  );
  update public.articles set fournisseur_id = v_fournisseur.id,
    prix_achat_usd = (v_prix ->> 'usd')::numeric
  where code = v_article ->> 'code';
  return v_article || jsonb_build_object(
    'prix_achat_usd', (v_prix ->> 'usd')::numeric,
    'fournisseur_localisation', v_fournisseur.localisation
  );
end
$function$;

create or replace function public.fournisseurs_articles_simulation_devise()
returns table (code text, fournisseur_id uuid, fournisseur_nom text, localisation text)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not (select app_private.est_administrateur_actif())
    and (public.current_employe_role() is distinct from 'PROPRIETAIRE'
      or public.current_employe_id() is null) then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
    select a.code, f.id, f.nom, f.localisation
    from public.articles as a
    left join public.fournisseurs as f on f.id = a.fournisseur_id
    where a.actif is true;
end
$function$;

create or replace function public.modifier_details_article(
  p_code text, p_nom text, p_prix_achat integer, p_prix_vente integer,
  p_prix_achat_usd numeric
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
begin
  if not (select app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur';
  end if;
  if nullif(btrim(p_nom), '') is null or p_prix_achat is null
    or p_prix_achat < 0 or p_prix_vente is null or p_prix_vente < 0
    or (p_prix_achat_usd is not null and
      (p_prix_achat_usd < 0 or p_prix_achat_usd <> round(p_prix_achat_usd, 6)
        or p_prix_achat_usd >= 1000000000000)) then
    raise exception using errcode = '22023', message = 'Informations article invalides';
  end if;
  update public.articles set nom = btrim(p_nom), prix_achat = p_prix_achat,
    prix_vente = p_prix_vente, prix_achat_usd = p_prix_achat_usd, updated_at = now()
  where code = btrim(p_code) and actif is true returning * into v_article;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  return jsonb_build_object(
    'code', v_article.code, 'nom', v_article.nom, 'prix_vente', v_article.prix_vente,
    'quantite', v_article.quantite, 'categorie', v_article.categorie,
    'prix_achat', v_article.prix_achat, 'image_url', v_article.image_url,
    'prix_achat_usd', v_article.prix_achat_usd
  );
end
$function$;

create or replace function public.modifier_article_fournisseur(
  p_code text, p_nom text, p_montant numeric, p_prix_vente integer,
  p_fournisseur_id uuid, p_fournisseur_id_attendu uuid,
  p_taux_attendu numeric, p_localisation_attendue text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
  v_fournisseur public.fournisseurs%rowtype;
  v_prix jsonb;
  v_resultat jsonb;
begin
  if not (select app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur';
  end if;
  select * into v_article from public.articles
  where code = btrim(p_code) and actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if v_article.fournisseur_id is distinct from p_fournisseur_id_attendu then
    raise exception using errcode = '55000',
      message = 'Le fournisseur a changé. Actualisez l’article.';
  end if;
  if p_fournisseur_id is not null then
    select * into v_fournisseur from public.fournisseurs
    where id = p_fournisseur_id and actif is true for share;
    if not found then
      raise exception using errcode = 'P0002', message = 'Fournisseur introuvable ou inactif';
    end if;
  end if;
  if v_fournisseur.localisation is distinct from p_localisation_attendue then
    raise exception using errcode = '55000',
      message = 'La localisation du fournisseur a changé. Actualisez la liste.';
  end if;
  v_prix := app_private.calculer_prix_fournisseur(
    p_montant, v_fournisseur.localisation, p_taux_attendu
  );
  v_resultat := public.modifier_details_article(
    p_code, p_nom, (v_prix ->> 'fcfa')::integer,
    p_prix_vente, (v_prix ->> 'usd')::numeric
  );
  update public.articles set fournisseur_id = p_fournisseur_id
  where id = v_article.id;
  return v_resultat || jsonb_build_object(
    'fournisseur_nom', v_fournisseur.nom,
    'fournisseur_localisation', v_fournisseur.localisation
  );
end
$function$;

create or replace function public.modifier_details_article_devise(
  p_code text, p_nom text, p_montant numeric, p_prix_vente integer,
  p_taux_attendu numeric, p_localisation_attendue text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_localisation text;
  v_fournisseur_id uuid;
  v_prix jsonb;
  v_resultat jsonb;
begin
  if not (select app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur';
  end if;
  select a.fournisseur_id into v_fournisseur_id from public.articles as a
  where a.code = btrim(p_code) and a.actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if v_fournisseur_id is not null then
    select localisation into v_localisation
    from public.fournisseurs where id = v_fournisseur_id for share;
  end if;
  if v_localisation is distinct from p_localisation_attendue then
    raise exception using errcode = '55000', message = 'Localisation modifiée, actualisez l’article';
  end if;
  v_prix := app_private.calculer_prix_fournisseur(
    p_montant, v_localisation, p_taux_attendu
  );
  v_resultat := public.modifier_details_article(
    p_code, p_nom, (v_prix ->> 'fcfa')::integer,
    p_prix_vente, (v_prix ->> 'usd')::numeric
  );
  return v_resultat || jsonb_build_object('fournisseur_localisation', v_localisation);
end
$function$;