create or replace function public.get_facture_commande_vente(p_commande_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_facture jsonb;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select jsonb_build_object(
    'commande', jsonb_build_object(
      'reference', c.reference,
      'client', c.client,
      'client_telephone', c.client_telephone,
      'adresse_livraison', c.adresse_livraison,
      'cree_le', c.cree_le,
      'paiement', c.paiement,
      'montant_marchandise', c.montant_marchandise,
      'frais_livraison', c.frais_livraison,
      'total', c.total
    ),
    'lignes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'produit', l.produit,
        'code', l.code,
        'quantite', l.quantite,
        'prix_unitaire', l.prix_unitaire,
        'total', l.total,
        'image_produit_url', l.image_produit_url
      ) order by l.produit, l.id)
      from public.commandes_vente_lignes as l
      where l.commande_id = c.id
    ), '[]'::jsonb)
  ) into v_facture
  from public.commandes_vente as c
  where c.id = p_commande_id
    and c.statut in ('EN_ATTENTE', 'EN_LIVRAISON', 'LIVREE')
    and (
      v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
      or (
        v_role = 'VENDEUR' and (
          c.cree_par = v_employe or c.assigne_a = v_employe
          or exists (
            select 1 from public.commandes_vente_assignees as a
            where a.commande_id = c.id and a.employe_id = v_employe
          )
        )
      )
    );
  if v_facture is null then
    raise exception using errcode = '42501',
      message = 'Commande inaccessible ou reçu indisponible';
  end if;
  return v_facture;
end
$function$;

revoke all on function public.get_facture_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.get_facture_commande_vente(uuid)
  to authenticated;