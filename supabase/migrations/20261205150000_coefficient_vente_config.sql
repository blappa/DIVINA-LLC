-- Stocker le coefficient de vente pour configuration
-- La colonne coefficient est ajoutée a la table taux_change_usd
alter table app_private.taux_change_usd add column if not exists coefficient numeric(16, 6) default 1 check (coefficient > 0 and coefficient <= 1000000);

-- Fonction pour obtenir le coefficient
create or replace function public.get_coefficient_vente()
returns numeric
language plpgsql
security definer
set search_path = public
as $$
declare
  v_coefficient numeric;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select coefficient into v_coefficient from app_private.taux_change_usd where id = true;
  return coalesce(v_coefficient, 1);
end;
$$;

-- Fonction pour définir le coefficient
create or replace function public.definir_coefficient_vente(p_coefficient numeric)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_coefficient is null or p_coefficient <= 0 or p_coefficient > 1000000
    or p_coefficient <> round(p_coefficient, 6) then
    raise exception using errcode = '22023', message = 'Coefficient invalide';
  end if;
  update app_private.taux_change_usd set coefficient = p_coefficient where id = true;
  if not found then
    insert into app_private.taux_change_usd(id, coefficient) values (true, p_coefficient);
  end if;
end;
$$;

revoke all on function public.get_coefficient_vente() from public, anon, authenticated;
revoke all on function public.definir_coefficient_vente(numeric) from public, anon, authenticated;
grant execute on function public.get_coefficient_vente() to authenticated;
grant execute on function public.definir_coefficient_vente(numeric) to authenticated;
