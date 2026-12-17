create or replace function public.obtenir_depenses_employes()
returns table (
  id uuid, numero_depense text, libelle text, montant integer,
  date_depense date, statut text, employe_id uuid, employe_nom text,
  groupe_id uuid, groupe_label text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Reserve au proprietaire';
  end if;
  return query
    select d.id, d.numero_depense, d.libelle, d.montant, d.date_depense,
      d.statut_validation, d.cree_par,
      nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
      e.groupe_id, g.label
    from public.depenses d
    left join public.employes e on e.id = d.cree_par
    left join public.groupes g on g.id = e.groupe_id
    order by d.date_depense desc, d.created_at desc;
end
$$;

revoke all on function public.obtenir_depenses_employes()
  from public, anon, authenticated;
grant execute on function public.obtenir_depenses_employes() to authenticated;

notify pgrst, 'reload schema';
