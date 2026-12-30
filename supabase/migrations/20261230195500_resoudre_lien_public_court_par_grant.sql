create or replace function public.resoudre_lien_public_court(
  p_type_lien text,
  p_code text
)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_cible text;
begin
  if p_type_lien not in (
      'recu', 'affiliation', 'commission', 'boutique-affilie', 'catalogue-edit'
    ) or p_code is null then
    raise exception using errcode = '22023', message = 'Lien public invalide.';
  end if;
  if (p_type_lien in ('recu', 'affiliation', 'commission', 'boutique-affilie')
      and p_code ~ '^[0-9a-f]{64}$')
    or (p_type_lien = 'catalogue-edit' and p_code ~
      '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') then
    return p_code;
  end if;
  if p_code !~ '^[A-Za-z0-9]{8}$' then
    raise exception using errcode = '22023', message = 'Lien public invalide.';
  end if;
  select l.cible into v_cible
  from app_private.liens_publics_courts l
  where l.type_lien = p_type_lien and l.code = p_code;
  if v_cible is null then
    raise exception using errcode = 'P0002', message = 'Lien public indisponible.';
  end if;
  return v_cible;
end
$function$;
revoke all on function public.resoudre_lien_public_court(text, text)
  from public, anon, authenticated;
grant execute on function public.resoudre_lien_public_court(text, text)
  to service_role;
