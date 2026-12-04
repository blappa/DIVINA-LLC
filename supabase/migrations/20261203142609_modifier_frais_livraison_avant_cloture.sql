create function public.modifier_frais_livraison_commande_vente(
  p_commande_id uuid, p_frais integer
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_livreur uuid;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_frais is null or p_frais < 0 then
    raise exception using errcode = '22023', message = 'Le coût de livraison doit être positif ou nul';
  end if;
  select c.* into v_commande from public.commandes_vente as c
  where c.id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Commande introuvable';
  end if;
  if v_commande.statut not in ('A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000',
      message = 'Le coût ne peut plus être modifié après la clôture ou l’annulation de la commande';
  end if;
  if v_commande.montant_marchandise::bigint + p_frais::bigint > 2147483647 then
    raise exception using errcode = '22003', message = 'Le total de la commande est trop élevé';
  end if;
  if v_commande.frais_livraison is distinct from p_frais then
    update public.commandes_vente
    set frais_livraison = p_frais, total = montant_marchandise + p_frais,
        updated_at = clock_timestamp()
    where id = p_commande_id returning * into v_commande;

    select l.livreur_id into v_livreur
    from public.livraisons_commandes_vente as l where l.commande_id = p_commande_id;
    insert into public.notifications_livraisons (employe_id, commande_id, type, message)
    select e.id, p_commande_id, 'LIVRAISON_DEMARREE',
      format('Le coût de livraison de la commande %s a été modifié : %s FCFA.',
        v_commande.reference, p_frais)
    from public.employes as e
    where e.actif is true and e.id <> public.current_employe_id()
      and (e.id = v_livreur or e.id = v_commande.cree_par
        or e.role = 'GESTIONNAIRE'
        or exists (select 1 from public.commandes_vente_assignees as a
          where a.commande_id = p_commande_id and a.employe_id = e.id));
  end if;
  return jsonb_build_object('frais_livraison', v_commande.frais_livraison, 'total', v_commande.total);
end
$function$;
revoke all on function public.modifier_frais_livraison_commande_vente(uuid, integer)
  from public, anon, authenticated;
grant execute on function public.modifier_frais_livraison_commande_vente(uuid, integer) to authenticated;