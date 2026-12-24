create or replace function public.receptionner_commande_fournisseur_ligne(
  p_commande_id uuid, p_code text, p_ligne_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_candidates integer;
  v_stock integer;
  v_statut text := 'PARTIELLE';
begin
  if auth.uid() is null or v_employe_id is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs c
  where c.id = p_commande_id for update;
  if not found or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002', message = 'Commande introuvable ou réception terminée';
  end if;
  if app_private.bon_fournisseur_receptionnable(p_commande_id) is not true then
    raise exception using errcode = '42501', message = 'Le bon doit être payé et livré avant sa réception';
  end if;
  if v_role = 'GESTIONNAIRE' and v_commande.reception_gestionnaire_autorisee is not true then
    raise exception using errcode = '42501', message = 'Réception non autorisée par le propriétaire';
  end if;
  select count(*) into v_candidates from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
    and l.qte_recue < l.qte_commandee and app_private.ligne_fournisseur_receptionnable(l.id)
    and (p_ligne_id is null or l.id = p_ligne_id);
  if v_candidates > 1 then
    raise exception using errcode = '22023',
      message = 'Plusieurs lignes correspondent : sélectionnez la photo de l’article.';
  end if;
  select l.* into v_ligne from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
    and l.qte_recue < l.qte_commandee and app_private.ligne_fournisseur_receptionnable(l.id)
    and (p_ligne_id is null or l.id = p_ligne_id)
  limit 1 for update;
  if v_ligne.id is null then
    if exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = p_commande_id and code = btrim(p_code)) then
      raise exception using errcode = '22023', message = 'Ligne absente ou quantité déjà reçue.';
    end if;
    raise exception using errcode = 'P0002', message = 'Cet article ne figure pas sur la commande';
  end if;
  update public.commandes_fournisseurs_lignes set qte_recue = qte_recue + 1
  where id = v_ligne.id returning * into v_ligne;
  update public.articles set quantite = quantite + 1, updated_at = clock_timestamp()
  where id = v_ligne.article_id returning quantite into v_stock;
  if v_stock is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  insert into public.mouvements_stock (
    article_id, employe_id, type, variation, reference_type, reference_id, motif
  ) values (
    v_ligne.article_id, v_employe_id, 'RECEPTION', 1,
    'COMMANDE_FOURNISSEUR', p_commande_id, 'Réception par scan'
  );
  update public.commandes_fournisseurs set statut = 'PARTIELLE', updated_at = clock_timestamp()
  where id = p_commande_id;
  if not exists (
    select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_commande_id
      and (l.qte_recue < l.qte_commandee
        or app_private.ligne_fournisseur_receptionnable(l.id) is distinct from true)
  ) then
    perform public.terminer_reception_commande(p_commande_id, false);
    v_statut := 'RECUE';
  end if;
  return jsonb_build_object(
    'ligne_id', v_ligne.id, 'code', v_ligne.code, 'produit', v_ligne.produit,
    'qte_recue', v_ligne.qte_recue, 'qte_commandee', v_ligne.qte_commandee,
    'stock', v_stock, 'statut', v_statut
  );
end
$function$;