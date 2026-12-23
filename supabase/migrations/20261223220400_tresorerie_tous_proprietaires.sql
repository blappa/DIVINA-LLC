create or replace function public.obtenir_soldes_comptes()
returns table (type text, solde bigint)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  return query
    select c.type, c.solde from public.tresorerie_comptes c order by c.type;
end
$function$;

revoke all on function public.obtenir_soldes_comptes()
  from public, anon, authenticated;
grant execute on function public.obtenir_soldes_comptes() to authenticated;

notify pgrst, 'reload schema';