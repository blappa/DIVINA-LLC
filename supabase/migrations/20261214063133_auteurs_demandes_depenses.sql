create function app_private.obtenir_auteurs_demandes_depenses()
returns table (employe_id uuid, prenom text, nom text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null
    or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'GESTIONNAIRE'
    or not exists (
      select 1 from public.employes e
      where e.id = public.current_employe_id() and e.actif is true
    ) then
    raise exception using errcode = '42501', message = 'Reserve au gestionnaire';
  end if;

  return query
    select distinct e.id, e.prenom, e.nom
    from public.depenses d
    join public.employes e on e.id = d.cree_par
    where d.statut_validation = 'EN_ATTENTE_GESTIONNAIRE'
      and d.cree_par is distinct from public.current_employe_id()
      and app_private.groupe_visible(app_private.groupe_employe(d.cree_par));
end
$$;

revoke all on function app_private.obtenir_auteurs_demandes_depenses()
  from public, anon, authenticated;
grant execute on function app_private.obtenir_auteurs_demandes_depenses()
  to authenticated;

create function public.obtenir_auteurs_demandes_depenses()
returns table (employe_id uuid, prenom text, nom text)
language sql
stable
security invoker
set search_path = ''
as $$
  select * from app_private.obtenir_auteurs_demandes_depenses()
$$;

revoke all on function public.obtenir_auteurs_demandes_depenses()
  from public, anon, authenticated;
grant execute on function public.obtenir_auteurs_demandes_depenses()
  to authenticated;

notify pgrst, 'reload schema';