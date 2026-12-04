set local role authenticated;
do $test$
declare
  v_commande uuid := '00000000-0000-4000-8000-000000000301';
  v_seconde uuid := '00000000-0000-4000-8000-000000000302';
  v_resultat jsonb;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  perform public.accepter_livraison_commande_vente(v_commande);
  perform public.expirer_livraisons_commandes();
  if (select statut from public.livraisons_commandes_vente
      where commande_id = '00000000-0000-4000-8000-000000000303') <> 'EN_COURS' then
    raise exception 'Une livraison existante en attente de retrait a expiré';
  end if;
  if (public.get_retrait_livraison(v_commande) ->> 'reference') <> 'CMD-1'
    or (public.get_retrait_livraison('00000000-0000-4000-8000-000000000303') ->> 'reference') <> 'CMD-OLD' then
    raise exception 'Les retraits du même livreur ne sont pas accessibles séparément';
  end if;
  if (select livrer_avant from public.livraisons_commandes_vente where commande_id = v_commande) is not null then
    raise exception 'Le délai démarre avant le retrait';
  end if;
  begin
    perform public.terminer_livraison_commande_vente(v_commande, true);
    raise exception 'Livraison autorisée avant retrait';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.scanner_retrait_livraison(v_commande, 'INCONNU');
    raise exception 'Code inconnu accepté';
  exception when invalid_parameter_value then null;
  end;
  perform public.scanner_retrait_livraison(v_commande, 'A');
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', true);
  begin
    perform public.scanner_retrait_livraison(v_commande, 'A');
    raise exception 'Scan par un autre livreur autorisé';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.get_retrait_livraison(v_commande);
    raise exception 'Retrait visible par un autre livreur';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000103', true);
  begin
    perform public.confirmer_retrait_livraison(v_commande);
    raise exception 'Confirmation de retrait incomplet autorisée';
  exception when object_not_in_prerequisite_state then null;
  end;
  v_resultat := public.get_retrait_livraison(v_commande);
  if v_resultat -> 'lignes' -> 0 ->> 'scannes' <> '1' then
    raise exception 'Progression non conservée';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  perform public.scanner_retrait_livraison(v_commande, 'A');
  begin
    perform public.scanner_retrait_livraison(v_commande, 'A');
    raise exception 'Excédent accepté';
  exception when invalid_parameter_value then null;
  end;
  perform public.scanner_retrait_livraison(v_commande, 'B');
  if (select livrer_avant from public.livraisons_commandes_vente where commande_id = v_commande) is not null then
    raise exception 'Le scan seul a démarré le délai';
  end if;
  begin
    perform public.confirmer_retrait_livraison(v_commande);
    raise exception 'Livreur autorisé à confirmer comme boutique';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000103', true);
  perform public.confirmer_retrait_livraison(v_commande);
  if not exists (
    select 1 from public.livraisons_commandes_vente
    where commande_id = v_commande and retrait_confirme_par = public.current_employe_id()
      and livrer_avant = retrait_confirme_le + interval '4 hours'
  ) then
    raise exception 'Confirmation ou délai incorrect';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000101', true);
  perform public.terminer_livraison_commande_vente(v_commande, true);
  update public.livraisons_commandes_vente set statut = 'A_ACCEPTER',
    livreur_id = null, accepter_avant = now() + interval '10 minutes'
  where commande_id = v_commande;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000102', true);
  perform public.accepter_livraison_commande_vente(v_commande);
  v_resultat := public.get_retrait_livraison(v_commande);
  if v_resultat -> 'lignes' -> 0 ->> 'scannes' <> '0' then
    raise exception 'Les scans précédents ont survécu à la réaffectation';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000104', true);
  perform public.accepter_livraison_commande_vente(v_seconde);
  perform public.scanner_retrait_livraison(v_seconde, 'C');
  perform public.confirmer_retrait_livraison(v_seconde);
  if not exists (
    select 1 from public.livraisons_commandes_vente
    where commande_id = v_seconde and retrait_confirme_par = livreur_id
  ) then
    raise exception 'Auto-confirmation du vendeur refusée';
  end if;
  update public.livraisons_commandes_vente set statut = 'A_ACCEPTER', livreur_id = null,
    accepter_avant = now() + interval '10 minutes' where commande_id = v_seconde;
  perform public.accepter_livraison_commande_vente(v_seconde);
  perform public.terminer_livraison_commande_vente(v_seconde, false, 'Article manquant');
  if not exists (
    select 1 from public.livraisons_commandes_vente
    where commande_id = v_seconde and statut = 'NON_LIVREE' and livrer_avant is null
  ) then
    raise exception 'Non-livraison avant retrait non signalée';
  end if;
end
$test$;
reset role;
