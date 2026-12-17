create function public.obtenir_retraits_commandes_employes()
returns table (
  mouvement_id uuid, commande_id uuid, reference text, quantite bigint,
  total_vente bigint, date_commande timestamptz, date_retrait timestamptz,
  montant_retrait bigint, compte text, description text, statut text,
  employe_id uuid, employe_nom text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
    select r.mouvement_id, r.commande_id, r.reference, r.quantite,
      r.total_vente, r.date_commande, r.date_retrait, r.montant_retrait,
      r.compte, r.description, r.statut, c.cree_par,
      nullif(btrim(concat_ws(' ', e.prenom, e.nom)), '')
    from public.obtenir_retraits_commandes() r
    join public.commandes_vente c on c.id = r.commande_id
    left join public.employes e on e.id = c.cree_par;
end
$$;

revoke all on function public.obtenir_retraits_commandes_employes()
  from public, anon, authenticated;
grant execute on function public.obtenir_retraits_commandes_employes()
  to authenticated;

notify pgrst, 'reload schema';