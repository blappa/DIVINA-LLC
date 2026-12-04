-- Run only inside a transaction that will be rolled back.
insert into auth.users (id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec1101'),
  ('e53d63e1-1386-4593-bbf1-c9419bec1102');
insert into public.employes (id, prenom, nom, role, auth_user_id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec1111', 'Test', 'Vendeur', 'VENDEUR', 'e53d63e1-1386-4593-bbf1-c9419bec1101'),
  ('e53d63e1-1386-4593-bbf1-c9419bec1112', 'Test', 'Proprietaire', 'PROPRIETAIRE', 'e53d63e1-1386-4593-bbf1-c9419bec1102');
insert into public.articles (id, code, nom, prix_vente, quantite)
values ('e53d63e1-1386-4593-bbf1-c9419bec1121', 'TEST-REJET-e53d63e1', 'Article test', 100, 10);

do $test$
declare
  v_commande uuid;
  v_ref text;
  v_resultat jsonb;
  v_vendeur uuid := 'e53d63e1-1386-4593-bbf1-c9419bec1111';
  v_proprietaire uuid := 'e53d63e1-1386-4593-bbf1-c9419bec1112';
begin
  for i in 1..13 loop
    v_commande := gen_random_uuid();
    v_ref := 'TEST-REJET-' || v_commande::text;
    insert into public.commandes_vente (id, reference, cree_par, client, adresse_livraison)
    values (v_commande, v_ref, v_proprietaire, 'Test', 'Test');
    insert into public.commandes_vente_assignees (commande_id, employe_id)
    values (v_commande, v_vendeur);
    insert into public.commandes_vente_lignes (commande_id, article_id, code, produit, quantite, prix_unitaire, total)
    values (v_commande, 'e53d63e1-1386-4593-bbf1-c9419bec1121',
      'TEST-REJET-e53d63e1', 'Article test', 1, 100, 100);
    perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1101', true);

    if i = 12 then
      begin
        perform public.accepter_livraison_commande_vente(v_commande);
        raise exception 'Un employé suspendu a accepté une livraison';
      exception when object_not_in_prerequisite_state then null;
      end;
      begin
        perform public.reactiver_qualification_livraison(v_vendeur);
        raise exception 'Un vendeur a réactivé sa qualification';
      exception when insufficient_privilege then null;
      end;
      perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1102', true);
      v_resultat := public.get_qualification_livraison(v_vendeur);
      if (v_resultat ->> 'rejets')::integer <> 11 or (v_resultat ->> 'suspendu')::boolean is not true then
        raise exception 'La suspension au 11e rejet est incorrecte';
      end if;
      perform public.reactiver_qualification_livraison(v_vendeur);
      v_resultat := public.get_qualification_livraison(v_vendeur);
      if (v_resultat ->> 'rejets')::integer <> 0 or (v_resultat ->> 'suspendu')::boolean is not false then
        raise exception 'La réactivation ne réinitialise pas le compteur';
      end if;
      perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1101', true);
      perform public.accepter_livraison_commande_vente(v_commande);
    elsif i = 13 then
      perform public.accepter_livraison_commande_vente(v_commande);
      perform public.scanner_retrait_livraison(v_commande, 'TEST-REJET-e53d63e1');
      perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1102', true);
      perform public.confirmer_retrait_livraison(v_commande);
      perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1101', true);
      v_resultat := public.rejeter_livraison_commande_vente(v_commande);
      if (v_resultat ->> 'retour_a_confirmer')::boolean is not true
        or not exists (select 1 from public.livraisons_commandes_vente
          where commande_id = v_commande and statut = 'RETOUR_A_CONFIRMER') then
        raise exception 'La commande est disponible avant retour des articles';
      end if;
      begin
        perform public.confirmer_retour_livraison(v_commande);
        raise exception 'Le vendeur a confirmé le retour';
      exception when insufficient_privilege then null;
      end;
      perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1102', true);
      if not exists (select 1 from jsonb_array_elements(public.get_retraits_livraison()) as r
        where r ->> 'commande_id' = v_commande::text and r ->> 'type' = 'RETOUR') then
        raise exception 'Retour absent de la liste du propriétaire';
      end if;
      perform public.confirmer_retour_livraison(v_commande);
      if not exists (select 1 from public.livraisons_commandes_vente
        where commande_id = v_commande and statut = 'A_ACCEPTER' and livreur_id is null
          and retrait_confirme_le is null)
        or exists (select 1 from public.scans_retrait_livraison as s
          join public.commandes_vente_lignes as cl on cl.id = s.ligne_id
          where cl.commande_id = v_commande) then
        raise exception 'Retour confirmé mais commande ou scans non réinitialisés';
      end if;
    else
      perform public.accepter_livraison_commande_vente(v_commande);
      v_resultat := public.rejeter_livraison_commande_vente(v_commande);
      if (v_resultat ->> 'rejets')::integer <> i
        or (v_resultat ->> 'suspendu')::boolean is distinct from (i > 10)
        or (v_resultat ->> 'retour_a_confirmer')::boolean is not false
        or not exists (select 1 from public.livraisons_commandes_vente
          where commande_id = v_commande and statut = 'A_ACCEPTER' and livreur_id is null) then
        raise exception 'Rejet % incorrect', i;
      end if;
    end if;
  end loop;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1102', true);
  for i in 1..11 loop
    v_commande := gen_random_uuid();
    insert into public.commandes_vente (id, reference, cree_par, client, adresse_livraison)
    values (v_commande, 'TEST-REJET-PROP-' || v_commande::text, v_proprietaire, 'Test', 'Test');
    perform public.accepter_livraison_commande_vente(v_commande);
    v_resultat := public.rejeter_livraison_commande_vente(v_commande);
    if (v_resultat ->> 'suspendu')::boolean is not false then
      raise exception 'Le propriétaire ne doit pas être suspendu';
    end if;
  end loop;
end
$test$;
