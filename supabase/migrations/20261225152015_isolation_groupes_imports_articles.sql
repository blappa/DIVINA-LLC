alter table public.imports_articles
  add column groupe_id uuid references public.groupes(id) on delete restrict;

update public.imports_articles i
set groupe_id = e.groupe_id
from public.employes e
where e.id = i.employe_id;

do $block$
declare
  v_groupe_a uuid;
begin
  if exists (select 1 from public.imports_articles where groupe_id is null) then
    select id into strict v_groupe_a
    from public.groupes
    where lower(label) = 'a';
    update public.imports_articles
    set groupe_id = v_groupe_a
    where groupe_id is null;
  end if;
end
$block$;

create index imports_articles_groupe_idx on public.imports_articles(groupe_id);

create function app_private.affecter_groupe_import_articles()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
begin
  select e.groupe_id into v_groupe
  from public.employes e
  where e.id = new.employe_id and e.auth_user_id = auth.uid()
    and e.actif is true and e.role = 'PROPRIETAIRE'
  for share;
  if not found or v_groupe is null then
    raise exception using errcode = '42501',
      message = 'Un propriétaire actif rattaché à un groupe est requis.';
  end if;
  if new.groupe_id is not null and new.groupe_id is distinct from v_groupe then
    raise exception using errcode = '42501', message = 'Groupe non autorisé.';
  end if;
  perform app_private.verifier_groupe_nouvelle_operation(v_groupe);
  new.groupe_id := v_groupe;
  return new;
end
$function$;
revoke all on function app_private.affecter_groupe_import_articles()
  from public, anon, authenticated;
create trigger affecter_groupe_import_articles
before insert on public.imports_articles
for each row execute function app_private.affecter_groupe_import_articles();

create function app_private.import_articles_visible(p_groupe_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif is true
      and (
        e.role = 'ADMINISTRATEUR'
        or (e.role = 'PROPRIETAIRE' and e.groupe_id is not null
          and e.groupe_id = p_groupe_id)
      )
  )
$function$;
revoke all on function app_private.import_articles_visible(uuid)
  from public, anon, authenticated;
grant execute on function app_private.import_articles_visible(uuid)
  to authenticated;

drop policy imports_articles_proprietaire on public.imports_articles;
create policy imports_articles_par_groupe on public.imports_articles
for select to authenticated
using ((select app_private.import_articles_visible(groupe_id)));

drop policy import_articles_lignes_proprietaire on public.import_articles_lignes;
create policy import_articles_lignes_par_groupe on public.import_articles_lignes
for select to authenticated
using (
  exists (
    select 1 from public.imports_articles i
    where i.id = import_id
      and app_private.import_articles_visible(i.groupe_id)
  )
);

alter function public.traiter_ligne_import_article(uuid, text, text, jsonb, numeric)
  set schema app_private;
revoke all on function app_private.traiter_ligne_import_article(uuid, text, text, jsonb, numeric)
  from public, anon, authenticated;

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
  v_groupe uuid;
begin
  select e.groupe_id into v_groupe
  from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
    and e.role = 'PROPRIETAIRE'
  for share;
  if not found or v_groupe is null then
    raise exception using errcode = '42501',
      message = 'Un propriétaire actif rattaché à un groupe est requis.';
  end if;
  perform 1
  from public.import_articles_lignes l
  join public.imports_articles i on i.id = l.import_id
  where l.id = p_ligne_id and i.groupe_id = v_groupe
  for update of l;
  if not found then
    raise exception using errcode = 'P0002', message = 'Ligne d’import introuvable.';
  end if;
  return app_private.traiter_ligne_import_article(
    p_ligne_id, p_action, p_code, p_modifications, p_taux_attendu
  );
end
$function$;
revoke all on function public.traiter_ligne_import_article(uuid, text, text, jsonb, numeric)
  from public, anon, authenticated;
grant execute on function public.traiter_ligne_import_article(uuid, text, text, jsonb, numeric)
  to authenticated;

notify pgrst, 'reload schema';