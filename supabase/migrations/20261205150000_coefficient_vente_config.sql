-- Stocker le coefficient de vente pour configuration
alter table app_private.taux_change_usd add column if not exists coefficient numeric default 1;

-- Fonction pour obtenir et définir le coefficient
create or replace function public.get_coefficient_vente()
returns numeric
language sql
security definer
set search_path = public
as $$
  select coalesce(coefficient, 1) from app_private.taux_change_usd where id;
$$;

create or replace function public.definir_coefficient_vente(p_coefficient numeric)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if (select role from auth.users where id = auth.uid()) != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut modifier le coefficient';
  end if;
  if p_coefficient is null or p_coefficient <= 0 or p_coefficient > 1000000
    or p_coefficient <> round(p_coefficient, 6) then
    raise exception 'Coefficient invalide';
  end if;
  insert into app_private.taux_change_usd(id, coefficient) values (true, p_coefficient)
  on conflict (id) do update set coefficient = p_coefficient;
end;
$$;

revoke all on function public.get_coefficient_vente() from public, anon, authenticated;
revoke all on function public.definir_coefficient_vente(numeric) from public, anon, authenticated;
grant execute on function public.get_coefficient_vente() to authenticated;
grant execute on function public.definir_coefficient_vente(numeric) to authenticated;
