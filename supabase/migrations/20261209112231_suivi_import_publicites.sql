alter table public.publicites
  add column elements_import_manquants jsonb not null default '[]'::jsonb
  check (
    jsonb_typeof(elements_import_manquants) = 'array'
    and jsonb_array_length(elements_import_manquants) <= 500
    and octet_length(elements_import_manquants::text) <= 262144
  );

create function public.enregistrer_publicite(
  p_id uuid, p_nom text, p_codes text[], p_exportee boolean,
  p_nom_client text, p_elements_import_manquants jsonb
)
returns uuid language plpgsql security invoker set search_path = ''
as $$
declare
  v_id uuid;
begin
  v_id := public.enregistrer_publicite(
    p_id, p_nom, p_codes, p_exportee, p_nom_client
  );
  update public.publicites
  set elements_import_manquants = p_elements_import_manquants
  where id = v_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Publicité introuvable';
  end if;
  return v_id;
end
$$;

create function public.marquer_publicite_exportee(
  p_id uuid, p_elements_import_manquants jsonb
)
returns void language plpgsql security invoker set search_path = ''
as $$
begin
  update public.publicites
  set derniere_exportation = now(),
      elements_import_manquants = p_elements_import_manquants
  where id = p_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Publicité introuvable ou inaccessible';
  end if;
end
$$;

revoke all on function public.enregistrer_publicite(uuid,text,text[],boolean,text,jsonb),
  public.marquer_publicite_exportee(uuid,jsonb) from public, anon, authenticated;
grant execute on function public.enregistrer_publicite(uuid,text,text[],boolean,text,jsonb),
  public.marquer_publicite_exportee(uuid,jsonb) to authenticated;