-- ============================================================================
-- Migration: Corriger les permissions de suppression de commandes
-- Date: 2026-12-05
-- Description: Mettre à jour la fonction supprimer_commande_vente
--              pour permettre au gestionnaire de supprimer les commandes
--              EN_ATTENTE créées par le propriétaire
-- ============================================================================

create or replace function public.supprimer_commande_vente(
  p_commande_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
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

  -- Supprimer les articles de la commande
  delete from public.lignes_commande_vente
  where commande_id = p_commande_id;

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

REVOKE ALL ON FUNCTION public.supprimer_commande_vente(uuid)
  FROM public, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.supprimer_commande_vente(uuid)
  TO authenticated;
