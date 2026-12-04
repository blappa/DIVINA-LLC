create or replace function public.get_commandes_ventes_jour(
  p_debut timestamptz,
  p_fin timestamptz
)
returns table (
  id uuid,
  reference text,
  cree_par uuid,
  client text,
  client_telephone text,
  adresse_livraison text,
  statut text,
  paiement text,
  paiement_confirme boolean,
  total integer,
  montant_marchandise integer,
  frais_livraison integer,
  motif_retour text,
  cree_le timestamptz,
  prise_en_charge_le timestamptz,
  livree_le timestamptz,
  annulee_le timestamptz,
  livreur_id uuid,
  livraison_statut text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null or v_employe_id is null
    or coalesce(v_role, '') not in (
      'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR'
    ) then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_debut is null or p_fin is null or p_fin <= p_debut
    or p_fin - p_debut > interval '26 hours' then
    raise exception using errcode = '22023', message = 'Période invalide';
  end if;

  return query
  select c.id, c.reference, c.cree_par, c.client, c.client_telephone,
    c.adresse_livraison, c.statut,
    case when v_role = 'LIVREUR' then null else c.paiement end,
    c.paiement is not null, c.total,
    c.montant_marchandise, c.frais_livraison,
    case when v_role = 'LIVREUR' then null else c.motif_retour end,
    c.cree_le, c.prise_en_charge_le, c.livree_le, c.annulee_le,
    coalesce(l.livreur_id, c.livreur_id), l.statut
  from public.commandes_vente as c
  left join public.livraisons_commandes_vente as l on l.commande_id = c.id
  where (
      v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
      or (v_role = 'VENDEUR' and c.cree_par = v_employe_id)
      or (
        v_role = 'LIVREUR'
        and (
          l.livreur_id = v_employe_id
          or (l.commande_id is null and c.livreur_id = v_employe_id)
        )
      )
    )
    and (
      (c.cree_le >= p_debut and c.cree_le < p_fin)
      or (c.livree_le >= p_debut and c.livree_le < p_fin)
      or c.statut not in ('LIVREE', 'ANNULEE')
    )
  order by c.cree_le desc, c.id desc;
end
$function$;

revoke all on function public.get_commandes_ventes_jour(timestamptz, timestamptz)
  from public, anon, authenticated;
grant execute on function public.get_commandes_ventes_jour(timestamptz, timestamptz)
  to authenticated;