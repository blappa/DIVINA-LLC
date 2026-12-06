-- ============================================================================
-- Migration: Corriger le nom de la table dans supprimer_commande_vente
-- Date: 2026-12-05
-- Description: 
--  La migration 20261205207000 utilisait 'lignes_commande_vente' 
--  Mais la vraie table s'appelle 'commandes_vente_lignes'
--  Cela empêchait la suppression de commandes
-- ============================================================================

create or replace function public.supprimer_commande_vente(
  p_commande_id uuid
)
returns void
language plpgsql
security definer
set search_path = 'public'
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_vente%rowtype;
begin
  -- Vérifier l'authentification
  if v_employe_id is null or v_role is null then
    raise exception using errcode = '42501',
      message = 'Employé non autorisé';
  end if;

  -- Récupérer la commande avec verrou
  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;

  if v_commande.id is null then
    raise exception using errcode = '55000',
      message = 'Commande introuvable';
  end if;

  -- Vérifier que la commande est en EN_ATTENTE
  if v_commande.statut != 'EN_ATTENTE' then
    raise exception using errcode = '55000',
      message = 'Seule une commande EN_ATTENTE peut être supprimée';
  end if;

  -- Vérifier les permissions selon le rôle
  if v_role = 'PROPRIETAIRE' then
    -- Le propriétaire peut supprimer ses propres commandes EN_ATTENTE
    if v_commande.cree_par != v_employe_id then
      raise exception using errcode = '42501',
        message = 'Le propriétaire ne peut supprimer que ses propres commandes';
    end if;
  elsif v_role = 'GESTIONNAIRE' then
    -- Le gestionnaire ne peut supprimer que les commandes créées par le propriétaire EN_ATTENTE
    -- (pas les siennes propres)
    if v_commande.cree_par = v_employe_id then
      raise exception using errcode = '42501',
        message = 'Le gestionnaire ne peut pas supprimer ses propres commandes';
    end if;
  else
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire ou le gestionnaire peut supprimer une commande';
  end if;

  -- Supprimer les articles de la commande (TABLE CORRECTE)
  delete from public.commandes_vente_lignes
  where commande_vente_id = p_commande_id;

  -- Supprimer les assignements
  delete from public.commandes_vente_assignees
  where commande_id = p_commande_id;

  -- Supprimer les suivis de livraison
  delete from public.suivi_commandes_vente
  where commande_id = p_commande_id;

  -- Supprimer la livraison associée
  delete from public.livraisons_commandes_vente
  where commande_id = p_commande_id;

  -- Supprimer la commande elle-même
  delete from public.commandes_vente
  where id = p_commande_id;
end
$function$;

revoke all on function public.supprimer_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_commande_vente(uuid)
  to authenticated;
