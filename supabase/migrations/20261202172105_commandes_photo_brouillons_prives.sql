drop policy brouillons_vente_lecture on public.brouillons_vente;
create policy brouillons_vente_lecture on public.brouillons_vente
  for select to authenticated
  using (
    (select public.current_employe_role()) in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    and cree_par = (select public.current_employe_id())
  );

create or replace function public.peut_televerser_photo_brouillon(p_dossier text)
returns boolean
language sql
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from public.brouillons_vente as b
    where b.id::text = p_dossier
      and b.cree_par = (select public.current_employe_id())
      and (select public.current_employe_role()) in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
      and b.commande_id is null
      and not b.suppression_en_cours
    for share
  )
$function$;

drop policy brouillons_vente_photos_suppression on storage.objects;
create policy brouillons_vente_photos_suppression on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'brouillons-vente'
    and exists (
      select 1 from public.brouillons_vente as b
      where b.id::text = (storage.foldername(storage.objects.name))[1]
        and b.cree_par = (select public.current_employe_id())
        and b.commande_id is null and b.suppression_en_cours
    )
  );

alter function public.sauver_brouillon_vente(uuid, integer, jsonb)
  set schema app_private;
revoke all on function app_private.sauver_brouillon_vente(uuid, integer, jsonb)
  from public, anon, authenticated;
create function public.sauver_brouillon_vente(p_id uuid, p_version integer, p_donnees jsonb)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_resultat jsonb;
  v_ligne jsonb;
  v_chemin text;
begin
  if p_id is not null and not exists (
    select 1 from public.brouillons_vente
    where id = p_id and cree_par = public.current_employe_id()
  ) then
    raise exception using errcode = '42501', message = 'Brouillon inaccessible';
  end if;
  v_resultat := app_private.sauver_brouillon_vente(p_id, p_version, p_donnees);
  for v_ligne in select value from pg_catalog.jsonb_array_elements(p_donnees -> 'lignes')
  loop
    if not (v_ligne ? 'photo_catalogue_source') then continue; end if;
    v_chemin := v_ligne ->> 'photo_catalogue_source';
    if jsonb_typeof(v_ligne -> 'photo_catalogue_source') is distinct from 'string'
      or v_chemin !~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,100}[.]jpg$'
      or split_part(v_chemin, '/', 1) <> v_resultat ->> 'id'
      or not exists (select 1 from storage.objects
        where bucket_id = 'brouillons-vente' and name = v_chemin) then
      raise exception using errcode = '22023', message = 'Photo originale du brouillon invalide';
    end if;
  end loop;
  return v_resultat;
end
$function$;
revoke all on function public.sauver_brouillon_vente(uuid, integer, jsonb)
  from public, anon, authenticated;
grant execute on function public.sauver_brouillon_vente(uuid, integer, jsonb) to authenticated;

create or replace function public.supprimer_brouillon_vente(p_id uuid, p_version integer, p_finaliser boolean)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_brouillon public.brouillons_vente%rowtype;
begin
  if public.current_employe_role() is null
    or public.current_employe_role() not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_brouillon from public.brouillons_vente
  where id = p_id and cree_par = public.current_employe_id() for update;
  if v_brouillon.id is null then
    raise exception using errcode = '42501', message = 'Brouillon inaccessible';
  end if;
  if v_brouillon.commande_id is not null then
    raise exception using errcode = '55000', message = 'Ce brouillon a déjà été soumis';
  end if;
  if p_version is distinct from v_brouillon.version then
    raise exception using errcode = '40001', message = 'Le brouillon a été modifié. Actualisez-le avant de le supprimer';
  end if;
  if p_finaliser is null then
    raise exception using errcode = '22023', message = 'Étape de suppression invalide';
  end if;
  if not p_finaliser then
    if not v_brouillon.suppression_en_cours then
      update public.brouillons_vente set suppression_en_cours = true where id = p_id;
    end if;
  else
    if not v_brouillon.suppression_en_cours then
      raise exception using errcode = '55000', message = 'Suppression non démarrée';
    end if;
    if exists (
      select 1 from storage.objects
      where bucket_id = 'brouillons-vente' and split_part(name, '/', 1) = p_id::text
    ) then
      raise exception using errcode = '55000', message = 'Les photos du brouillon doivent être supprimées avant de terminer';
    end if;
    delete from public.brouillons_vente where id = p_id;
  end if;
end
$function$;
revoke all on function public.supprimer_brouillon_vente(uuid, integer, boolean)
  from public, anon, authenticated;
grant execute on function public.supprimer_brouillon_vente(uuid, integer, boolean) to authenticated;

create or replace function public.soumettre_brouillon_vente(p_id uuid, p_version integer)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_brouillon public.brouillons_vente%rowtype;
  v_role_createur text;
  v_commande jsonb;
  v_assignees uuid[];
begin
  if v_employe is null or v_role is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_brouillon from public.brouillons_vente
  where id = p_id and cree_par = v_employe for update;
  if v_brouillon.id is null then
    raise exception using errcode = '42501', message = 'Brouillon inaccessible';
  end if;
  if v_brouillon.commande_id is not null then
    raise exception using errcode = '55000', message = 'Ce brouillon a déjà été soumis';
  end if;
  if p_version is distinct from v_brouillon.version then
    raise exception using errcode = '40001', message = 'Le brouillon a été modifié. Actualisez-le avant de continuer';
  end if;
  select role into v_role_createur from public.employes
  where id = v_brouillon.cree_par and actif is true;
  if v_role_createur is distinct from v_brouillon.role_creation then
    raise exception using errcode = '55000', message = 'Le créateur est inactif ou son rôle a changé';
  end if;
  perform app_private.verifier_photos_brouillon(v_brouillon.id, v_brouillon.donnees);
  select coalesce(array_agg(value::uuid), '{}'::uuid[]) into v_assignees
  from pg_catalog.jsonb_array_elements_text(coalesce(v_brouillon.donnees -> 'assignees', '[]'::jsonb));
  v_commande := app_private.creer_commande_vente_pour_employe(
    v_employe, v_brouillon.donnees ->> 'client', v_brouillon.donnees ->> 'telephone',
    v_brouillon.donnees ->> 'adresse', (v_brouillon.donnees ->> 'frais_livraison')::integer,
    v_brouillon.donnees -> 'lignes', v_assignees
  );
  update public.commandes_vente_lignes as l
  set photo_proposition_url = line.value ->> 'photo_proposition',
      photo_selection_client_url = line.value ->> 'photo_selection_client'
  from pg_catalog.jsonb_array_elements(v_brouillon.donnees -> 'lignes') as line(value)
  where l.commande_id = (v_commande ->> 'id')::uuid and l.code = btrim(line.value ->> 'code');
  update public.brouillons_vente
  set commande_id = (v_commande ->> 'id')::uuid, version = version + 1, modifie_le = now()
  where id = p_id;
  return v_commande;
end
$function$;

create policy photos_commandes_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'divina-images'
    and name ~ '^articles/commandes/[0-9a-f-]{36}/[0-9a-f]{32}[.]jpg$'
    and split_part(name, '/', 3) = (select auth.uid())::text
    and (select public.current_employe_role()) in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
  );

alter table public.photos_articles add column empreinte_commande text;
create unique index photos_articles_empreinte_commande_unique
  on public.photos_articles(article_id, empreinte_commande)
  where empreinte_commande is not null;

create function app_private.ajouter_photos_commande(p_commande uuid, p_photos jsonb)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_photo jsonb;
  v_article public.articles%rowtype;
  v_chemin text;
  v_empreinte text;
  v_inseree text;
begin
  if jsonb_typeof(p_photos) is distinct from 'array' or jsonb_array_length(p_photos) > 500 then
    raise exception using errcode = '22023', message = 'Liste de photos invalide';
  end if;
  for v_photo in select value from pg_catalog.jsonb_array_elements(p_photos)
  loop
    v_chemin := v_photo ->> 'chemin';
    v_empreinte := v_photo ->> 'empreinte';
    if v_chemin is null
      or v_empreinte is null or v_empreinte !~ '^[0-9a-f]{64}$'
      or v_chemin !~ '^articles/commandes/[0-9a-f-]{36}/[0-9a-f]{32}[.]jpg$'
      or split_part(v_chemin, '/', 3) <> (select auth.uid())::text
      or not exists (
        select 1 from storage.objects where bucket_id = 'divina-images'
          and name = v_chemin and owner_id = (select auth.uid())::text
      ) then
      raise exception using errcode = '22023', message = 'Photo de commande introuvable';
    end if;
    select a.* into v_article from public.articles as a
    where a.code = v_photo ->> 'code' and a.actif is true
      and exists (select 1 from public.commandes_vente_lignes as l
        where l.commande_id = p_commande and l.code = a.code)
    for update;
    if v_article.id is null then
      raise exception using errcode = '22023', message = 'Photo sans article dans la commande';
    end if;
    insert into public.photos_articles(article_id, chemin, empreinte_commande)
    values (v_article.id, v_chemin, v_empreinte) on conflict do nothing
    returning chemin into v_inseree;
    if v_inseree is not null and v_article.image_url is null then
      update public.articles set image_url = v_chemin, updated_at = now()
      where id = v_article.id;
    end if;
  end loop;
end
$function$;
revoke all on function app_private.ajouter_photos_commande(uuid, jsonb) from public, anon, authenticated;

create function public.creer_commande_vente_avec_photos(
  p_client text, p_client_telephone text, p_adresse_livraison text,
  p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[], p_photos jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande jsonb;
begin
  v_commande := app_private.creer_commande_vente_pour_employe(
    public.current_employe_id(), p_client, p_client_telephone, p_adresse_livraison,
    p_frais_livraison, p_lignes, p_assignees
  );
  perform app_private.ajouter_photos_commande((v_commande ->> 'id')::uuid, p_photos);
  return v_commande;
end
$function$;
revoke all on function public.creer_commande_vente_avec_photos(text, text, text, integer, jsonb, uuid[], jsonb)
  from public, anon, authenticated;
grant execute on function public.creer_commande_vente_avec_photos(text, text, text, integer, jsonb, uuid[], jsonb)
  to authenticated;

create function public.soumettre_brouillon_avec_photos(p_id uuid, p_version integer, p_photos jsonb)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande jsonb;
begin
  v_commande := public.soumettre_brouillon_vente(p_id, p_version);
  perform app_private.ajouter_photos_commande((v_commande ->> 'id')::uuid, p_photos);
  return v_commande;
end
$function$;
revoke all on function public.soumettre_brouillon_avec_photos(uuid, integer, jsonb)
  from public, anon, authenticated;
grant execute on function public.soumettre_brouillon_avec_photos(uuid, integer, jsonb) to authenticated;