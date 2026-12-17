-- À exécuter après la migration et son test préalable, dans la même transaction.
set local role authenticated;
do $test$
declare
  v_role text;
  v_auth text;
  v_commandes text;
  v_ventes text;
  v_lignes text;
  v_refuse boolean;
begin
  foreach v_role in array array[
    'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR',
    'GESTIONNAIRE_TEST', 'VENDEUR_TEST'
  ] loop
    v_auth := current_setting('test.vente_auth_' || lower(v_role), true);
    if v_auth is null or v_auth = '' then continue; end if;
    perform set_config('request.jwt.claim.sub', v_auth, true);
    select coalesce(md5(string_agg(id::text, ',' order by id)), 'vide')
      into v_commandes from public.commandes_vente;
    select coalesce(md5(string_agg(id::text, ',' order by id)), 'vide')
      into v_ventes from public.ventes;
    select coalesce(md5(string_agg(id::text, ',' order by id)), 'vide')
      into v_lignes from public.commandes_vente_lignes;
    if v_commandes <> current_setting('test.vente_commandes_' || lower(v_role))
      or v_ventes <> current_setting('test.vente_ventes_' || lower(v_role))
      or v_lignes <> current_setting('test.vente_lignes_' || lower(v_role)) then
      raise exception 'Visibilité des ventes modifiée pour %', v_role;
    end if;
    perform c.id, c.reference, c.cree_par, c.client, c.client_telephone,
      c.adresse_livraison, c.statut, c.paiement, c.total, c.montant_marchandise,
      c.frais_livraison, c.motif_retour, c.cree_le, c.prise_en_charge_le,
      c.livree_le, c.annulee_le, c.livreur_id, c.updated_at, c.commentaire
    from public.commandes_vente c limit 1;
    v_refuse := false;
    begin
      perform c.groupe_id from public.commandes_vente c limit 1;
    exception when insufficient_privilege then
      v_refuse := true;
    end;
    if not v_refuse then raise exception 'Colonne groupe visible pour %', v_role; end if;
    if v_role <> 'PROPRIETAIRE'
      and exists (select 1 from public.obtenir_groupes_entites('commandes_vente')) then
      raise exception 'RPC des groupes visible pour %', v_role;
    end if;
  end loop;
end
$test$;
reset role;
