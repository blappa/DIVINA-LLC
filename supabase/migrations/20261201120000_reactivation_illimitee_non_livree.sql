create or replace function public.reactiver_livraison_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_commande public.commandes_vente%rowtype;
begin
  if v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE')
    or v_employe_id is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire ou au gestionnaire';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null
    or v_commande.statut not in ('EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000',
      message = 'Cette commande ne peut pas être réactivée';
  end if;

  -- Une livraison expirée ne se réactive qu'une fois ; une commande non
  -- livrée peut être réactivée autant de fois que nécessaire.
  update public.livraisons_commandes_vente as l
  set livreur_id = null,
      statut = 'A_ACCEPTER',
      affecte_par = v_employe_id,
      affectee_le = now(),
      accepter_avant = now() + interval '10 minutes',
      acceptee_le = null,
      livrer_avant = null,
      terminee_le = null,
      motif_non_livree = null,
      reactivation_count = case
        when l.statut = 'EXPIREE' then l.reactivation_count + 1
        else l.reactivation_count
      end,
      updated_at = now()
  where l.commande_id = p_commande_id
    and (
      l.statut = 'NON_LIVREE'
      or (l.statut = 'EXPIREE' and l.reactivation_count = 0)
    )
  returning l.* into v_livraison;
  if v_livraison.commande_id is null then
    raise exception using errcode = '55000',
      message = 'Cette livraison a déjà été réactivée une fois ou n’est ni expirée ni non livrée';
  end if;

  update public.notifications_livraisons
  set notifie_le = coalesce(notifie_le, now())
  where commande_id = p_commande_id
    and type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE')
    and notifie_le is null;

  update public.commandes_vente
  set livreur_id = null,
      updated_at = now()
  where id = p_commande_id and livreur_id is not null;

  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  )
  select e.id, p_commande_id, 'LIVRAISON_REACTIVEE',
    format(
      'La commande %s est de nouveau disponible pour la livraison. Acceptez-la dans les 10 minutes.',
      v_commande.reference
    )
  from public.employes as e
  where e.actif is true
    and e.role in ('LIVREUR', 'VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE')
    and e.id <> v_employe_id;

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'statut', v_livraison.statut,
    'accepter_avant', v_livraison.accepter_avant
  );
end
$function$;

revoke all on function public.reactiver_livraison_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.reactiver_livraison_commande_vente(uuid)
  to authenticated;
