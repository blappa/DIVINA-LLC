-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_vendeur uuid;
  v_code text := 'TEST-' || gen_random_uuid()::text;
begin
  select auth_user_id into strict v_vendeur
  from public.employes
  where actif and role = 'VENDEUR' and auth_user_id is not null
  limit 1;
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Article test référence', 100, 50, 10);
  update app_private.compteur_commandes_vente set dernier_numero = 0 where id;
  perform set_config('test.reference_vendeur', v_vendeur::text, true);
  perform set_config('test.reference_code', v_code, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_code text := current_setting('test.reference_code');
  v_lignes jsonb := jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 1));
  v_commande jsonb;
  v_reference text;
  v_numero integer;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.reference_vendeur'), true);

  for v_numero in 1..3 loop
    if v_numero = 2 then
      begin
        perform public.creer_commande_vente(
          'Test', '', 'Adresse', 0,
          jsonb_build_array(jsonb_build_object('code', v_code, 'quantite', 0)),
          '{}'::uuid[]
        );
        raise exception 'Une commande invalide a été acceptée';
      exception when invalid_parameter_value then null;
      end;
    end if;
    v_commande := public.creer_commande_vente(
      'Test', '', 'Adresse', 0, v_lignes, '{}'::uuid[]
    );
    v_reference := 'CV-000000-' || lpad(v_numero::text, 7, '0');
    if v_commande ->> 'reference' is distinct from v_reference
      or not exists (
        select 1 from public.commandes_vente
        where id = (v_commande ->> 'id')::uuid and reference = v_reference
      ) then
      raise exception 'Référence incorrecte : %', v_commande ->> 'reference';
    end if;
  end loop;
end
$test$;
reset role;

do $limits$
begin
  update app_private.compteur_commandes_vente set dernier_numero = 9999998 where id;
  if app_private.prochaine_reference_commande_vente() <> 'CV-000000-9999999'
    or app_private.prochaine_reference_commande_vente() <> 'CV-000001-0000000' then
    raise exception 'Changement de groupe incorrect';
  end if;
  update app_private.compteur_commandes_vente set dernier_numero = 9999999999999 where id;
  begin
    perform app_private.prochaine_reference_commande_vente();
    raise exception 'Le compteur épuisé a été accepté';
  exception when numeric_value_out_of_range then null;
  end;
end
$limits$;
