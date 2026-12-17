alter table public.publicite_articles
  add column photo_publicite text;

create function app_private.verifier_photo_publicite_article()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.photo_publicite is not null and not exists (
    select 1
    from public.articles article
    join public.photos_articles photo on photo.article_id = article.id
    where article.code = new.article_code
      and article.actif is true
      and article.supprime_definitivement is false
      and photo.chemin = new.photo_publicite
  ) then
    raise exception using errcode = '22023',
      message = 'La photo choisie ne figure pas dans la galerie de cet article';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_photo_publicite_article()
  from public, anon, authenticated;

create trigger verifier_photo_publicite_article
before insert or update of article_code, photo_publicite
on public.publicite_articles
for each row
execute function app_private.verifier_photo_publicite_article();

create function public.enregistrer_publicite(
  p_id uuid,
  p_nom text,
  p_codes text[],
  p_exportee boolean,
  p_nom_client text,
  p_elements_import_manquants jsonb,
  p_photos_client_associees jsonb,
  p_photos_publicite jsonb
)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_id uuid;
  v_photo record;
  v_chemin text;
begin
  if jsonb_typeof(p_photos_publicite) is distinct from 'object' then
    raise exception using errcode = '22023',
      message = 'Sélection de photos publicitaires invalide';
  end if;

  v_id := public.enregistrer_publicite(
    p_id, p_nom, p_codes, p_exportee, p_nom_client,
    p_elements_import_manquants, p_photos_client_associees
  );
  update public.publicite_articles
  set photo_publicite = null
  where publicite_id = v_id;

  for v_photo in select key, value from jsonb_each(p_photos_publicite)
  loop
    v_chemin := v_photo.value #>> '{}';
    if jsonb_typeof(v_photo.value) is distinct from 'string'
      or not exists (
        select 1
        from public.publicite_articles publicite_article
        join public.articles article
          on article.code = publicite_article.article_code
        join public.photos_articles photo
          on photo.article_id = article.id
        where publicite_article.publicite_id = v_id
          and publicite_article.article_code = v_photo.key
          and photo.chemin = v_chemin
      ) then
      raise exception using errcode = '22023',
        message = 'La photo choisie ne figure pas dans la galerie de l’article sélectionné';
    end if;
    update public.publicite_articles
    set photo_publicite = v_chemin
    where publicite_id = v_id and article_code = v_photo.key;
  end loop;
  return v_id;
end
$function$;
revoke all on function public.enregistrer_publicite(
  uuid, text, text[], boolean, text, jsonb, jsonb, jsonb
) from public, anon, authenticated;
grant execute on function public.enregistrer_publicite(
  uuid, text, text[], boolean, text, jsonb, jsonb, jsonb
) to authenticated;

notify pgrst, 'reload schema';