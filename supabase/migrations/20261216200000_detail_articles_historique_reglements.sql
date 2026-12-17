-- Ajoute, à chaque ligne de l'historique des règlements fournisseurs, le
-- détail des articles qui ont déclenché sa création (code, produit, photo,
-- quantité et montant par article), afin de pouvoir l'afficher au clic.
create or replace function app_private.get_reglements_fournisseur(p_bon_id uuid)
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if not exists (select 1 from public.commandes_fournisseurs where id = p_bon_id) then
    raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable';
  end if;
  return query
  select historique.valeur from (
    select p.created_at as date_reglement, p.id, jsonb_build_object(
      'id', p.id, 'bon_id', p.bon_id, 'reference', b.reference, 'type', p.type,
      'montant', p.montant, 'devise', b.devise, 'montant_fcfa', p.montant_fcfa,
      'origine', p.origine, 'compte', p.compte, 'mode', p.mode,
      'auteur', concat_ws(' ', e.prenom, e.nom), 'created_at', p.created_at,
      'mouvement_id', p.mouvement_id,
      'lignes', (
        select jsonb_agg(jsonb_build_object(
          'ligne_id', pl.ligne_id, 'code', pl.code, 'produit', l.produit,
          'quantite', pl.quantite, 'montant', pl.montant,
          'photo_commande_url', l.photo_commande_url
        ) order by pl.code)
        from app_private.paiements_fournisseurs_lignes pl
        left join public.commandes_fournisseurs_lignes l on l.id = pl.ligne_id
        where pl.paiement_id = p.id
      )
    ) as valeur
    from app_private.paiements_fournisseurs p
    join public.commandes_fournisseurs b on b.id = p.bon_id
    join public.employes e on e.id = p.employe_id
    where p.bon_id = p_bon_id or b.bon_principal_id = p_bon_id
    union all
    select null::timestamptz, b.id, jsonb_build_object(
      'bon_id', b.id, 'reference', b.reference, 'type', 'HISTORIQUE',
      'montant', b.montant_paye_historique, 'devise', b.devise,
      'lignes', (
        select jsonb_agg(jsonb_build_object(
          'ligne_id', h.ligne_id, 'code', l.code, 'produit', l.produit,
          'montant', h.montant, 'photo_commande_url', l.photo_commande_url
        ) order by l.code)
        from app_private.paiements_fournisseurs_historiques_lignes h
        join public.commandes_fournisseurs_lignes l on l.id = h.ligne_id
        where h.bon_id = b.id
      )
    )
    from public.commandes_fournisseurs b
    where (b.id = p_bon_id or b.bon_principal_id = p_bon_id)
      and b.montant_paye_historique > 0
  ) historique
  order by historique.date_reglement desc nulls last, historique.id;
end
$function$;
revoke all on function app_private.get_reglements_fournisseur(uuid) from public, anon, authenticated;
grant execute on function app_private.get_reglements_fournisseur(uuid) to authenticated;
