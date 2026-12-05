-- Publicités : sélection d'articles à exporter en photos avec code-barres.
create table public.publicites (
  id uuid primary key default gen_random_uuid(),
  nom text not null default '',
  cree_par uuid references public.employes (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  derniere_exportation timestamptz
);

create table public.publicite_articles (
  publicite_id uuid not null
    references public.publicites (id) on delete cascade,
  article_code text not null,
  position integer not null default 0,
  primary key (publicite_id, article_code)
);

alter table public.publicites enable row level security;
alter table public.publicite_articles enable row level security;

create policy publicites_gestion on public.publicites
  for all to authenticated
  using ((select public.current_employe_role())
    in ('PROPRIETAIRE', 'GESTIONNAIRE'))
  with check ((select public.current_employe_role())
    in ('PROPRIETAIRE', 'GESTIONNAIRE'));

create policy publicite_articles_gestion on public.publicite_articles
  for all to authenticated
  using ((select public.current_employe_role())
    in ('PROPRIETAIRE', 'GESTIONNAIRE'))
  with check ((select public.current_employe_role())
    in ('PROPRIETAIRE', 'GESTIONNAIRE'));

create or replace function public.enregistrer_publicite(
  p_id uuid,
  p_nom text,
  p_codes text[],
  p_exportee boolean default false
)
returns uuid
language plpgsql
security invoker
set search_path = public, pg_temp
as $function$
declare
  v_id uuid := p_id;
begin
  if coalesce(array_length(p_codes, 1), 0) = 0 then
    raise exception using errcode = '22023',
      message = 'Sélectionnez au moins un article';
  end if;

  if v_id is null then
    insert into public.publicites (nom, cree_par, derniere_exportation)
    values (
      coalesce(p_nom, ''),
      public.current_employe_id(),
      case when p_exportee then now() end
    )
    returning id into v_id;
  else
    update public.publicites
    set nom = coalesce(p_nom, ''),
        updated_at = now(),
        derniere_exportation = case
          when p_exportee then now() else derniere_exportation end
    where id = v_id;
    if not found then
      raise exception using errcode = 'P0002',
        message = 'Publicité introuvable';
    end if;
    delete from public.publicite_articles where publicite_id = v_id;
  end if;

  insert into public.publicite_articles (publicite_id, article_code, position)
  select v_id, code, min(ordre)
  from unnest(p_codes) with ordinality as t(code, ordre)
  group by code;

  return v_id;
end
$function$;

create or replace function public.marquer_publicite_exportee(p_id uuid)
returns void
language sql
security invoker
set search_path = public, pg_temp
as $function$
  update public.publicites
  set derniere_exportation = now()
  where id = p_id;
$function$;

revoke all on function public.enregistrer_publicite(uuid, text, text[], boolean)
  from public, anon;
revoke all on function public.marquer_publicite_exportee(uuid)
  from public, anon;
grant execute on function public.enregistrer_publicite(uuid, text, text[], boolean)
  to authenticated;
grant execute on function public.marquer_publicite_exportee(uuid)
  to authenticated;
