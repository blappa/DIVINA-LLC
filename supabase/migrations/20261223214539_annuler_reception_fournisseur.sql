create function public.annuler_reception_ligne_fournisseur(
  p_commande_id uuid, p_ligne_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_stock integer;
begin
  if auth.uid() is null or v_employe_id is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs c
  where c.id = p_commande_id for update;
  if not found or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE')
    or v_commande.archive_le is not null or v_commande.supprime_le is not null
    or app_private.groupe_visible(v_commande.groupe_id) is not true then
    raise exception using errcode = 'P0002',
      message = 'Commande inaccessible ou réception terminée';
  end if;
  if app_private.bon_fournisseur_receptionnable(p_commande_id) is not true then
    raise exception using errcode = '42501',
      message = 'Le bon doit être payé et livré avant sa réception';
  end if;
  if v_role = 'GESTIONNAIRE'
    and v_commande.reception_gestionnaire_autorisee is not true then
    raise exception using errcode = '42501',
      message = 'Réception non autorisée par le propriétaire';
  end if;
  select l.* into v_ligne from public.commandes_fournisseurs_lignes l
  where l.id = p_ligne_id and l.commande_id = p_commande_id
    and app_private.ligne_fournisseur_receptionnable(l.id)
  for update;
  if not found or v_ligne.qte_recue <= 0 then
    raise exception using errcode = '22023',
      message = 'Aucune unité réceptionnée à annuler pour cette ligne.';
  end if;
  update public.commandes_fournisseurs_lignes
  set qte_recue = qte_recue - 1
  where id = v_ligne.id returning * into v_ligne;
  update public.articles
  set quantite = quantite - 1, updated_at = clock_timestamp()
  where id = v_ligne.article_id and quantite > 0
  returning quantite into v_stock;
  if not found then
    raise exception using errcode = '55000',
      message = 'Annulation impossible : stock insuffisant ou article introuvable.';
  end if;
  insert into public.mouvements_stock (
    article_id, employe_id, type, variation, reference_type, reference_id, motif
  ) values (
    v_ligne.article_id, v_employe_id, 'ANNULATION', -1,
    'COMMANDE_FOURNISSEUR', p_commande_id, 'Annulation d’une unité réceptionnée'
  );
  return jsonb_build_object(
    'ligne_id', v_ligne.id, 'code', v_ligne.code, 'produit', v_ligne.produit,
    'qte_recue', v_ligne.qte_recue, 'qte_commandee', v_ligne.qte_commandee,
    'stock', v_stock
  );
end
$function$;
revoke all on function public.annuler_reception_ligne_fournisseur(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.annuler_reception_ligne_fournisseur(uuid, uuid)
  to authenticated;

notify pgrst, 'reload schema';