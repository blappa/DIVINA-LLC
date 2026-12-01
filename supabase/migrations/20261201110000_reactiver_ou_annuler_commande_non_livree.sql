alter table public.notifications_commandes_vente
  drop constraint if exists notifications_commandes_vente_type_check;
alter table public.notifications_commandes_vente
  add constraint notifications_commandes_vente_type_check check (
    type in (
      'COMMANDE_A_LIVRER',
      'COMMANDE_A_VALIDER',
      'RETOUR_A_VALIDER',
      'RETOUR_AUTORISE',
      'RETOUR_REFUSE',
      'RETOUR_TERMINE',
      'COMMANDE_ANNULEE'
    )
  );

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
      reactivation_count = reactivation_count + 1,
      updated_at = now()
  where l.commande_id = p_commande_id
    and l.statut in ('EXPIREE', 'NON_LIVREE')
    and l.reactivation_count = 0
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
    'accepter_avant', v_livraison.accepter_avant,
    'reactivations_restantes', 0
  );
end
$function$;

revoke all on function public.reactiver_livraison_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.reactiver_livraison_commande_vente(uuid)
  to authenticated;

-- Le stock n'est décrémenté qu'à la confirmation du paiement : une commande non
-- livrée n'a donc jamais sorti de stock et reste intégralement disponible.
create or replace function public.annuler_commande_vente_non_livree(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_commande public.commandes_vente%rowtype;
begin
  if public.current_employe_role() not in ('PROPRIETAIRE', 'GESTIONNAIRE')
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire ou au gestionnaire';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null
    or v_commande.statut not in ('EN_ATTENTE', 'EN_LIVRAISON')
    or not exists (
      select 1 from public.livraisons_commandes_vente as l
      where l.commande_id = p_commande_id
        and l.statut in ('EXPIREE', 'NON_LIVREE')
    ) then
    raise exception using errcode = '55000',
      message = 'Seule une commande non livrée ou expirée peut être annulée';
  end if;

  update public.commandes_vente
  set statut = 'ANNULEE',
      annulee_le = now(),
      livreur_id = null,
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select distinct e.id, v_commande.id, 'COMMANDE_ANNULEE',
    format('La commande %s non livrée a été annulée.', v_commande.reference)
  from public.employes as e
  where e.actif is true
    and (
      e.id = v_commande.cree_par
      or e.id in (
        select a.employe_id from public.commandes_vente_assignees as a
        where a.commande_id = p_commande_id
      )
    )
    and e.id <> public.current_employe_id();

  return jsonb_build_object(
    'id', v_commande.id,
    'reference', v_commande.reference,
    'statut', v_commande.statut
  );
end
$function$;

revoke all on function public.annuler_commande_vente_non_livree(uuid)
  from public, anon, authenticated;
grant execute on function public.annuler_commande_vente_non_livree(uuid)
  to authenticated;
