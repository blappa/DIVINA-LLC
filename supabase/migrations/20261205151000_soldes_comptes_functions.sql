-- Fonctions pour gérer les soldes de trésorerie

create or replace function public.get_soldes_comptes()
returns table ("type" text, solde bigint)
language sql
security definer
set search_path = public
as $$
  select types."type", coalesce(tc.solde, 0)::bigint
  from (
    values ('ESPECE'), ('MOMO')
  ) as types("type")
  left join tresorerie_comptes tc on types."type" = tc."type";
$$;

create or replace function public.initialiser_comptes_tresorerie()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if (select role from auth.users where id = auth.uid()) != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut initialiser';
  end if;
  insert into tresorerie_comptes (type, solde) values ('ESPECE', 0), ('MOMO', 0)
  on conflict (type) do nothing;
end;
$$;

revoke all on function public.get_soldes_comptes() from public, anon, authenticated;
revoke all on function public.initialiser_comptes_tresorerie() from public, anon, authenticated;
grant execute on function public.get_soldes_comptes() to authenticated;
grant execute on function public.initialiser_comptes_tresorerie() to authenticated;
