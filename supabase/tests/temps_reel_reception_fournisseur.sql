-- À exécuter après autorisation_reception_fournisseur.sql, dans la même transaction.
do $prepare$
declare
  v_vendeur uuid := gen_random_uuid();
begin
  insert into auth.users(id) values (v_vendeur);
  insert into public.employes(prenom, nom, role, auth_user_id)
  values ('Test', 'Vendeur', 'VENDEUR', v_vendeur);
  perform set_config('test.reception_vendeur', v_vendeur::text, true);
end
$prepare$;
set local role authenticated;
do $test$
declare
  v_bon uuid := current_setting('test.reception_bon')::uuid;
  v_revision bigint;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_owner'), true);
  select revision into v_revision from public.evenements_reception_fournisseur
  where commande_id = v_bon;
  if v_revision is null or v_revision < 3 then
    raise exception 'Les réceptions ne signalent pas leurs modifications';
  end if;
  begin
    update public.evenements_reception_fournisseur set revision = 0 where commande_id = v_bon;
    raise exception 'Modification directe des notifications acceptée';
  exception when insufficient_privilege then null;
  end;
  perform public.definir_acces_reception_fournisseur(v_bon, true);
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_manager'), true);
  if not exists (select 1 from public.evenements_reception_fournisseur where commande_id = v_bon) then
    raise exception 'Un gestionnaire autorisé ne voit pas les événements';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_owner'), true);
  perform public.definir_acces_reception_fournisseur(v_bon, false);
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_manager'), true);
  if exists (select 1 from public.evenements_reception_fournisseur where commande_id = v_bon) then
    raise exception 'Un gestionnaire révoqué peut voir les événements';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_vendeur'), true);
  if exists (select 1 from public.evenements_reception_fournisseur where commande_id = v_bon) then
    raise exception 'Un vendeur peut voir les événements de réception';
  end if;
end
$test$;
reset role;

do $suppression$
declare
  v_fournisseur uuid := gen_random_uuid();
  v_bon uuid := gen_random_uuid();
  v_evenement uuid := gen_random_uuid();
begin
  insert into public.fournisseurs(id, nom, localisation)
  values (v_fournisseur, 'Test événement ' || v_fournisseur::text, 'CAMEROUN');
  insert into public.commandes_fournisseurs(id, reference, fournisseur_id)
  values (v_bon, 'TEST-EVENT-' || v_bon::text, v_fournisseur);
  insert into public.evenements_reception_fournisseur(id, commande_id)
  values (v_evenement, v_bon);
  delete from public.commandes_fournisseurs where id = v_bon;
  if not exists (
    select 1 from public.evenements_reception_fournisseur
    where id = v_evenement and commande_id is null
  ) then raise exception 'La suppression du bon ne doit pas produire de DELETE Realtime'; end if;
end
$suppression$;
