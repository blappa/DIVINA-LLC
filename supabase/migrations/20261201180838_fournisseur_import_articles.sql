alter table public.articles
  add column fournisseur_id uuid references public.fournisseurs(id) on delete restrict;

create index articles_fournisseur_id_idx on public.articles (fournisseur_id);

alter function public.importer_articles(jsonb)
  rename to importer_articles_sans_fournisseur;
revoke all on function public.importer_articles_sans_fournisseur(jsonb)
  from public, anon, authenticated;

create function public.importer_articles(p_articles jsonb, p_fournisseur_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_count integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;

  perform 1 from public.fournisseurs as f
  where f.id = p_fournisseur_id and f.actif is true
  for update;
  if not found then
    raise exception using errcode = '22023',
      message = 'Sélectionnez un fournisseur actif.';
  end if;

  v_count := public.importer_articles_sans_fournisseur(p_articles);

  update public.articles as a
  set fournisseur_id = p_fournisseur_id
  where a.code in (
    select btrim(item.value ->> 'code')
    from pg_catalog.jsonb_array_elements(p_articles) as item(value)
  );

  update public.fournisseurs as f
  set produits = f.produits || array(
    select distinct btrim(item.value ->> 'nom')
    from pg_catalog.jsonb_array_elements(p_articles) as item(value)
    where not (btrim(item.value ->> 'nom') = any(f.produits))
    order by btrim(item.value ->> 'nom')
  )
  where f.id = p_fournisseur_id;

  return v_count;
end
$function$;

revoke all on function public.importer_articles(jsonb, uuid)
  from public, anon, authenticated;
grant execute on function public.importer_articles(jsonb, uuid) to authenticated;