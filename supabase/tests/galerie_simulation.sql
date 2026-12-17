begin;

do $test$
declare
  v_auth uuid;
  v_owner uuid;
  v_groupe uuid := gen_random_uuid();
  v_article uuid := gen_random_uuid();
  v_autre_article uuid := gen_random_uuid();
  v_simulation uuid := gen_random_uuid();
  v_code text := 'TEST-GALERIE-' || gen_random_uuid()::text;
  v_autre_code text := 'TEST-GALERIE-' || gen_random_uuid()::text;
  v_bloque boolean := false;
  v_jour date := (now() at time zone 'Africa/Douala')::date;
begin
  select auth_user_id, id into v_auth, v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_owner is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values (v_groupe, 'TEST-' || v_groupe::text);
  insert into public.articles(id, code, nom, prix_vente, prix_achat, quantite)
  values (v_article, v_code, 'Test galerie', 200, 100, 0),
         (v_autre_article, v_autre_code, 'Autre galerie', 200, 100, 0);
  insert into public.photos_articles(article_id, chemin)
  values (v_article, 'test-galerie-a.jpg'), (v_article, 'test-galerie-b.jpg'),
         (v_autre_article, 'test-autre-galerie.jpg');
  insert into public.simulations_objectif(
    id, numero, cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale, bon_commande_cree
  ) overriding system value values (
    v_simulation, -9223372036854775701, v_owner, v_groupe, 400, v_jour - 1,
    v_jour + 9, 200, 400, 2, false
  );
  insert into public.simulations_objectif_lignes(
    simulation_id, article_id, code, produit, image_url, prix_achat, prix_vente,
    stock, part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values
    (v_simulation, null, v_code, 'Test galerie', 'test-galerie-a.jpg',
      100, 200, 0, 200, 1, 1, 1, 100, 200),
    (v_simulation, v_autre_article, v_autre_code, 'Autre galerie', 'test-autre-galerie.jpg',
      100, 200, 0, 200, 1, 1, 1, 100, 200);

  execute 'set local role authenticated';
  perform public.modifier_photos_lignes_simulation(v_simulation,
    jsonb_build_array(jsonb_build_object('code', v_code, 'photo_url', 'test-galerie-b.jpg')));
  begin
    perform public.modifier_photos_lignes_simulation(v_simulation,
      jsonb_build_array(jsonb_build_object('code', v_code, 'photo_url', 'test-autre-galerie.jpg')));
  exception when invalid_parameter_value then
    v_bloque := true;
  end;
  execute 'reset role';

  if not v_bloque
    or (select image_url from public.simulations_objectif_lignes
        where simulation_id = v_simulation and code = v_code) is distinct from 'test-galerie-b.jpg'
    or (select article_id from public.simulations_objectif_lignes
        where simulation_id = v_simulation and code = v_code) is distinct from v_article
    or (select image_url from public.simulations_objectif_lignes
        where simulation_id = v_simulation and code = v_autre_code) is distinct from 'test-autre-galerie.jpg' then
    raise exception 'Galerie partagée ou isolation des photos incorrecte';
  end if;
end
$test$;

rollback;
