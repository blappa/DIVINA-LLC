-- Run only inside a transaction that will be rolled back.
insert into auth.users (id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec1201'),
  ('e53d63e1-1386-4593-bbf1-c9419bec1202');
insert into public.employes (id, prenom, nom, role, auth_user_id) values
  ('e53d63e1-1386-4593-bbf1-c9419bec1211', 'Test', 'Proprietaire', 'PROPRIETAIRE', 'e53d63e1-1386-4593-bbf1-c9419bec1201'),
  ('e53d63e1-1386-4593-bbf1-c9419bec1212', 'Test', 'Vendeur', 'VENDEUR', 'e53d63e1-1386-4593-bbf1-c9419bec1202');
insert into public.articles (id, code, nom, prix_vente, quantite)
values ('e53d63e1-1386-4593-bbf1-c9419bec1231', 'TEST-FRAIS-e53d63e1', 'Article test', 500, 10);
insert into public.commandes_vente
  (id, reference, cree_par, client, adresse_livraison, statut, montant_marchandise, frais_livraison, total)
values
  ('e53d63e1-1386-4593-bbf1-c9419bec1221', 'TEST-FRAIS-e53d63e1', 'e53d63e1-1386-4593-bbf1-c9419bec1211',
   'Test', 'Test', 'A_VALIDER', 500, 100, 600),
  ('e53d63e1-1386-4593-bbf1-c9419bec1222', 'TEST-FRAIS-e53d63e1-2', 'e53d63e1-1386-4593-bbf1-c9419bec1211',
   'Test', 'Test', 'EN_ATTENTE', 500, 100, 600);
insert into public.commandes_vente_lignes (commande_id, article_id, code, produit, quantite, prix_unitaire, total)
values ('e53d63e1-1386-4593-bbf1-c9419bec1222', 'e53d63e1-1386-4593-bbf1-c9419bec1231',
  'TEST-FRAIS-e53d63e1', 'Article test', 1, 500, 500);

do $test$
declare
  v_commande uuid := 'e53d63e1-1386-4593-bbf1-c9419bec1221';
  v_livree uuid := 'e53d63e1-1386-4593-bbf1-c9419bec1222';
  v_resultat jsonb;
begin
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1202', true);
  begin
    perform public.modifier_frais_livraison_commande_vente(v_commande, 200);
    raise exception 'Un vendeur a modifié les frais';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', 'e53d63e1-1386-4593-bbf1-c9419bec1201', true);
  v_resultat := public.modifier_frais_livraison_commande_vente(v_commande, 200);
  if (v_resultat ->> 'total')::integer <> 700
    or (v_resultat ->> 'frais_livraison')::integer <> 200 then
    raise exception 'Les frais ou le total sont incorrects';
  end if;
  perform public.modifier_frais_livraison_commande_vente(v_commande, 0);
  if not exists (select 1 from public.commandes_vente
    where id = v_commande and total = 500 and frais_livraison = 0) then
    raise exception 'Les frais nuls sont incorrects';
  end if;
  begin
    perform public.modifier_frais_livraison_commande_vente(v_commande, -1);
    raise exception 'Des frais négatifs ont été acceptés';
  exception when invalid_parameter_value then null;
  end;
  begin
    perform public.modifier_frais_livraison_commande_vente(v_commande, 2147483647);
    raise exception 'Un total excessif a été accepté';
  exception when numeric_value_out_of_range then null;
  end;
  update public.commandes_vente set statut = 'LIVREE' where id = v_commande;
  begin
    perform public.modifier_frais_livraison_commande_vente(v_commande, 300);
    raise exception 'Les frais ont changé après clôture';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform public.accepter_livraison_commande_vente(v_livree);
  perform public.scanner_retrait_livraison(v_livree, 'TEST-FRAIS-e53d63e1');
  perform public.confirmer_retrait_livraison(v_livree);
  perform public.terminer_livraison_commande_vente(v_livree, true);
  v_resultat := public.modifier_frais_livraison_commande_vente(v_livree, 250);
  if (v_resultat ->> 'total')::integer <> 750 then
    raise exception 'Modification refusée ou incorrecte après livraison, avant paiement';
  end if;
  perform public.confirmer_livraison_commande_vente(v_livree, 'ESPECES');
  begin
    perform public.modifier_frais_livraison_commande_vente(v_livree, 300);
    raise exception 'Modification acceptée après confirmation du paiement';
  exception when object_not_in_prerequisite_state then null;
  end;
end
$test$;
