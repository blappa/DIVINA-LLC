drop policy if exists publicites_proprietaire_delete on public.publicites;

create policy publicites_proprietaire_delete on public.publicites
  for delete to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE');

create function public.get_noms_gestionnaires_publicites()
returns table (publicite_id uuid, nom text, prenom text, createur_nom text, createur_prenom text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
begin
  if auth.uid() is null or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  return query
    select p.id, e.nom, e.prenom, c.nom, c.prenom
    from public.publicites p
    left join public.employes e on e.id = p.assigned_to
    left join public.employes c on c.id = p.cree_par
    where v_role = 'PROPRIETAIRE'
       or (v_role = 'GESTIONNAIRE' and
           (p.cree_par = v_employe_id or p.assigned_to = v_employe_id));
end;
$$;

revoke all on function public.get_noms_gestionnaires_publicites() from public, anon;
grant execute on function public.get_noms_gestionnaires_publicites() to authenticated;