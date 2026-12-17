-- À exécuter dans une transaction qui sera annulée.
do $test$
declare
  v_owner uuid;
  v_manager uuid;
  v_vendeur uuid;
  v_depart_espece bigint;
  v_depart_momo bigint;
  v_cle uuid;
  v_id uuid;
  v_compte text;
  v_role uuid;
begin
  if has_table_privilege('authenticated', 'public.tresorerie_mouvements', 'insert')
    or has_table_privilege('authenticated', 'public.tresorerie_comptes', 'update')
    or has_function_privilege('anon', 'public.recalculer_tous_soldes()', 'execute')
    or has_function_privilege('authenticated',
      'public.enregistrer_mouvement_tresorerie(text,bigint,text,text,text)', 'execute') then
    raise exception 'Un accès direct ou historique reste autorisé';
  end if;
  select auth_user_id into strict v_owner from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select auth_user_id into strict v_manager from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  select auth_user_id into strict v_vendeur from public.employes
  where actif and role = 'VENDEUR' and auth_user_id is not null limit 1;
  select solde into strict v_depart_espece from public.tresorerie_comptes where type = 'ESPECE';
  select solde into strict v_depart_momo from public.tresorerie_comptes where type = 'MOMO';

  foreach v_role in array array[v_manager, v_vendeur] loop
    perform set_config('request.jwt.claim.sub', v_role::text, true);
    begin
      perform public.enregistrer_mouvement_tresorerie_idempotent(
        gen_random_uuid(), 'VERSEMENT', 1, null, 'ESPECE', 'Test'
      );
      raise exception 'Un employé non autorisé a enregistré un mouvement';
    exception when insufficient_privilege then null;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.enregistrer_mouvement_tresorerie_idempotent(
      gen_random_uuid(), 'VERSEMENT', 1, null, 'ESPECE', 'Test'
    );
    raise exception 'Un utilisateur non authentifié a enregistré un mouvement';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', v_owner::text, true);

  foreach v_compte in array array['ESPECE', 'MOMO'] loop
    v_cle := gen_random_uuid();
    v_id := public.enregistrer_mouvement_tresorerie_idempotent(
      v_cle, 'VERSEMENT', 2, null, v_compte, 'Dépôt test'
    );
    if v_id <> public.enregistrer_mouvement_tresorerie_idempotent(
      v_cle, 'VERSEMENT', 2, null, v_compte, 'Dépôt test'
    ) or (select count(*) from public.tresorerie_mouvements where cle_operation = v_cle) <> 1
      or (select solde from public.tresorerie_comptes where type = v_compte)
        <> (case when v_compte = 'ESPECE' then v_depart_espece else v_depart_momo end) + 2 then
      raise exception 'Dépôt ou idempotence incorrect pour %', v_compte;
    end if;
    if not exists (
      select 1 from public.obtenir_historique_mouvements(100) h
      where h.id = v_id and h.type = 'VERSEMENT' and h.montant = 2
        and h.compte_dest_type = v_compte
    ) then
      raise exception 'Le dépôt manque dans l’historique';
    end if;
    perform public.enregistrer_mouvement_tresorerie_idempotent(
      gen_random_uuid(), 'RETRAIT', 2, v_compte, null, 'Retrait test'
    );
    if (select solde from public.tresorerie_comptes where type = v_compte)
      <> (case when v_compte = 'ESPECE' then v_depart_espece else v_depart_momo end) then
      raise exception 'Retrait incorrect pour %', v_compte;
    end if;
  end loop;

  perform public.enregistrer_mouvement_tresorerie_idempotent(
    gen_random_uuid(), 'TRANSFERT', 3, 'ESPECE', 'MOMO', 'Transfert test'
  );
  if (select solde from public.tresorerie_comptes where type = 'ESPECE') <> v_depart_espece - 3
    or (select solde from public.tresorerie_comptes where type = 'MOMO') <> v_depart_momo + 3 then
    raise exception 'Transfert espèces vers MoMo incorrect';
  end if;
  perform public.enregistrer_mouvement_tresorerie_idempotent(
    gen_random_uuid(), 'TRANSFERT', 3, 'MOMO', 'ESPECE', 'Transfert test'
  );
  if (select solde from public.tresorerie_comptes where type = 'ESPECE') <> v_depart_espece
    or (select solde from public.tresorerie_comptes where type = 'MOMO') <> v_depart_momo then
    raise exception 'Transfert MoMo vers espèces incorrect';
  end if;

  begin
    perform public.enregistrer_mouvement_tresorerie_idempotent(
      v_cle, 'VERSEMENT', 9, null, v_compte, 'Dépôt test'
    );
    raise exception 'Une clé réutilisée avec un autre montant a été acceptée';
  exception when invalid_parameter_value then null;
  end;
  v_cle := gen_random_uuid();
  begin
    perform public.enregistrer_mouvement_tresorerie_idempotent(
      v_cle, 'TRANSFERT', 1, 'ESPECE', 'INCONNU', 'Test invalide'
    );
    raise exception 'Un compte invalide a été accepté';
  exception when invalid_parameter_value then null;
  end;
  if exists (select 1 from public.tresorerie_mouvements where cle_operation = v_cle)
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> v_depart_espece
    or (select solde from public.tresorerie_comptes where type = 'MOMO') <> v_depart_momo then
    raise exception 'Un échec a modifié les soldes ou créé un mouvement';
  end if;
  update public.tresorerie_comptes set solde = 9223372036854775807 where type = 'MOMO';
  v_cle := gen_random_uuid();
  begin
    perform public.enregistrer_mouvement_tresorerie_idempotent(
      v_cle, 'TRANSFERT', 1, 'ESPECE', 'MOMO', 'Test de rollback'
    );
    raise exception 'Le transfert débordant a été accepté';
  exception when numeric_value_out_of_range then null;
  end;
  if exists (select 1 from public.tresorerie_mouvements where cle_operation = v_cle)
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> v_depart_espece
    or (select solde from public.tresorerie_comptes where type = 'MOMO') <> 9223372036854775807 then
    raise exception 'Le débit n’a pas été annulé après échec du crédit';
  end if;
  update public.tresorerie_comptes set solde = v_depart_momo where type = 'MOMO';
end
$test$;
