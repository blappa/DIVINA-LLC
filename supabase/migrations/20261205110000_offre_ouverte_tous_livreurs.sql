-- Rend une commande validée disponible pour tous les livreurs.
create or replace function public.proposer_commande_a_tous_livreurs(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_vente%rowtype;
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if v_employe_id is null
    or not app_private.peut_gerer_envoi_livreur(p_commande_id) then
    raise exception using errcode = '42501',
      message = 'Vous ne pouvez pas proposer cette commande aux livreurs';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null or v_commande.statut <> 'EN_ATTENTE' then
    raise exception using errcode = '55000',
      message = 'Seule une commande validée peut être proposée aux livreurs';
  end if;

  select l.* into v_livraison
  from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id
  for update;
  if v_livraison.commande_id is not null
    and v_livraison.statut not in ('A_ACCEPTER', 'EXPIREE', 'NON_LIVREE') then
    raise exception using errcode = '55000',
      message = 'Cette commande a déjà été acceptée par un livreur';
  end if;

  insert into public.livraisons_commandes_vente (
    commande_id, livreur_id, affecte_par, statut, affectee_le,
    accepter_avant, acceptee_le, livrer_avant, terminee_le,
    motif_non_livree, updated_at
  ) values (
    p_commande_id, null, v_employe_id, 'A_ACCEPTER', now(),
    now() + interval '1 hour', null, null, null, null, now()
  )
  on conflict (commande_id) do update
  set livreur_id = null,
      affecte_par = excluded.affecte_par,
      statut = 'A_ACCEPTER',
      affectee_le = now(),
      accepter_avant = now() + interval '1 hour',
      acceptee_le = null,
      livrer_avant = null,
      terminee_le = null,
      motif_non_livree = null,
      updated_at = now()
  returning * into v_livraison;

  update public.commandes_vente
  set livreur_id = null, updated_at = now()
  where id = p_commande_id;

  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  )
  select e.id, p_commande_id, 'A_ACCEPTER',
    format('La commande %s est disponible. Acceptez la livraison.',
      v_commande.reference)
  from public.employes as e
  where e.role = 'LIVREUR' and e.actif is true;

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'livreur_id', null,
    'statut', v_livraison.statut,
    'accepter_avant', v_livraison.accepter_avant
  );
end
$function$;

revoke all on function public.proposer_commande_a_tous_livreurs(uuid)
  from public, anon;
grant execute on function public.proposer_commande_a_tous_livreurs(uuid)
  to authenticated;
