-- Retirer = annuler l'offre tant qu'aucun livreur n'a accepté (offre ciblée ou
-- ouverte). La commande n'a plus de livraison et peut être renvoyée.
create or replace function public.retirer_livreur_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_reference text;
begin
  if public.current_employe_id() is null
    or not app_private.peut_gerer_envoi_livreur(p_commande_id) then
    raise exception using errcode = '42501',
      message = 'Vous ne pouvez pas retirer cette commande aux livreurs';
  end if;

  select l.* into v_livraison
  from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id
  for update;
  if v_livraison.commande_id is null
    or v_livraison.statut <> 'A_ACCEPTER' then
    raise exception using errcode = '55000',
      message = 'Aucune offre en attente d’acceptation pour cette commande';
  end if;

  delete from public.livraisons_commandes_vente
  where commande_id = p_commande_id;
  update public.commandes_vente
  set livreur_id = null, updated_at = now()
  where id = p_commande_id
  returning reference into v_reference;

  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  )
  select e.id, p_commande_id, 'A_ACCEPTER',
    format('La commande %s a été retirée.', v_reference)
  from public.employes as e
  where e.role = 'LIVREUR' and e.actif is true
    and (v_livraison.livreur_id is null or e.id = v_livraison.livreur_id);

  return jsonb_build_object('commande_id', p_commande_id, 'livreur_id', null);
end
$function$;
