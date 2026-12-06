-- ============================================================================
-- BUG 5: Return reverses financial transactions (soldes, ventes_du_jour)
-- 
-- Problem: When a sale is returned, the solde compte should be reversed
--          if payment was in ESPECE or MOMO, and ventes_du_jour should decrease
-- Solution: Add updates to tresorerie_comptes and ventes_du_jour in the
--          terminer_impression_retour_commande_vente function
-- ============================================================================

create or replace function public.terminer_impression_retour_commande_vente(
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
  v_ligne public.commandes_vente_lignes%rowtype;
  v_nombre integer;
  v_total_vente numeric;
  v_mode_paiement text;
  v_devise_paiement text := 'FCFA';
begin
  -- Allow PROPRIETAIRE, GESTIONNAIRE, or VENDEUR
  if public.current_employe_role() not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null
    or v_commande.statut <> 'IMPRESSION_CODE_BARRE'
    or (
      public.current_employe_role() not in ('PROPRIETAIRE', 'GESTIONNAIRE')
      and not exists (
        select 1 from public.commandes_vente_assignees as a
        where a.commande_id = p_commande_id
          and a.employe_id = v_employe_id
      )
    ) then
    raise exception using errcode = '42501',
      message = 'Cette commande ne vous est pas affectée pour impression';
  end if;
  if exists (
    select 1 from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
      and l.photo_retour_url is null
  ) then
    raise exception using errcode = '22023',
      message = 'Une étiquette ou une photo de retour est manquante';
  end if;

  perform a.id
  from public.articles as a
  join public.commandes_vente_lignes as l on l.article_id = a.id
  where l.commande_id = p_commande_id
  order by a.id
  for update of a;

  for v_ligne in
    select l.*
    from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
    order by l.article_id
  loop
    update public.articles
    set quantite = quantite + v_ligne.quantite,
        updated_at = now()
    where id = v_ligne.article_id;
    get diagnostics v_nombre = row_count;
    if v_nombre <> 1 then
      raise exception using errcode = 'P0002', message = 'Article introuvable';
    end if;

    insert into public.mouvements_stock (
      article_id, employe_id, type, variation, reference_type, reference_id, motif
    )
    values (
      v_ligne.article_id, v_employe_id, 'ANNULATION', v_ligne.quantite,
      'RETOUR_COMMANDE_VENTE', p_commande_id,
      format('Retour confirmé après impression des étiquettes : %s', v_commande.reference)
    );
  end loop;

  update public.ventes
  set annulee_le = now()
  where commande_vente_id = p_commande_id and annulee_le is null;

  -- Get payment method and total
  select mode_paiement, total into v_mode_paiement, v_total_vente
  from public.commandes_vente
  where id = p_commande_id;

  -- Normalize payment method (handle both ESPECES and ESPECE)
  if v_mode_paiement ilike 'ESPECES' or v_mode_paiement ilike 'ESPECE' then
    v_mode_paiement := 'ESPECE';
  end if;

  -- Reverse the payment: if money came in, now reverse it
  if v_mode_paiement in ('ESPECE', 'MOMO') and v_total_vente > 0 then
    -- Update solde to reverse the payment
    update public.tresorerie_comptes
    set montant = montant - v_total_vente,
        updated_at = now()
    where type_compte = v_mode_paiement;

    -- Record the reversal movement
    insert into public.tresorerie_mouvements (
      type_mouvement, type_compte, montant, description, 
      numero_commande, commande_id, reference_type
    )
    values (
      'RETRAIT',
      v_mode_paiement,
      v_total_vente,
      format('Remboursement retour commande %s', v_commande.reference),
      v_commande.reference,
      p_commande_id,
      'RETOUR_COMMANDE_VENTE'
    );
  end if;

  -- Decrease ventes_du_jour if it was created today or in this date
  update public.ventes_du_jour
  set quantite_vente = quantite_vente - (
      select count(*) from public.commandes_vente_lignes 
      where commande_id = p_commande_id
    ),
    montant_vente = montant_vente - v_total_vente,
    marge = marge - (
      select coalesce(sum(
        (l.prix_vente - coalesce(a.prix_achat, 0)) * l.quantite
      ), 0)
      from public.commandes_vente_lignes l
      join public.articles a on l.article_id = a.id
      where l.commande_id = p_commande_id
    ),
    profit = profit - (
      select coalesce(sum(
        (l.prix_vente - coalesce(a.prix_achat, 0)) * l.quantite
      ), 0)
      from public.commandes_vente_lignes l
      join public.articles a on l.article_id = a.id
      where l.commande_id = p_commande_id
    ),
    updated_at = now()
  where date_vente = current_date;

  update public.commandes_vente
  set statut = 'RETOURNEE',
      annulee_le = now(),
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select e.id, v_commande.id, 'RETOUR_TERMINE',
    format('La vente %s est retournée et le stock a été réintégré.', v_commande.reference)
  from public.employes as e
  where e.actif is true and e.role in ('PROPRIETAIRE', 'GESTIONNAIRE');

  return jsonb_build_object(
    'id', v_commande.id,
    'reference', v_commande.reference,
    'statut', v_commande.statut
  );
end
$function$;
