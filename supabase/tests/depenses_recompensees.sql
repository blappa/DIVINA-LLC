-- À exécuter uniquement sur une base de test, dans une transaction annulée.
do $test$
declare
  v_owner public.employes%rowtype;
  v_depense uuid;
  v_reference text;
  v_mode text;
  v_initial bigint;
  v_ca_initial bigint;
  v_rapport record;
begin
  select * into strict v_owner from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  perform set_config('request.jwt.claim.sub', v_owner.auth_user_id::text, true);

  foreach v_mode in array array['ESPECE', 'MOMO'] loop
    select solde into strict v_initial from public.tresorerie_comptes where type = v_mode;
    select coalesce(sum(total), 0) into v_ca_initial from public.obtenir_mouvements_ca();
    insert into public.depenses (
      libelle, montant, cree_par, statut_validation, mode_retrait, recompensee
    ) values ('Test récompense', 1500, v_owner.id, 'VALIDEE', v_mode, true)
    returning id, numero_depense into v_depense, v_reference;

    if (select solde from public.tresorerie_comptes where type = v_mode) <> v_initial
      or (select coalesce(sum(total), 0) from public.obtenir_mouvements_ca()) <> v_ca_initial then
      raise exception 'La dépense récompensée a modifié le solde ou le CA : %', v_mode;
    end if;
    if (select count(*) from public.tresorerie_mouvements
      where depense_reference = v_depense and reference_transaction = v_reference
        and ((type = 'RETRAIT' and not recompense_depense and compte_source_type = v_mode)
          or (type = 'VERSEMENT' and recompense_depense and compte_dest_type = v_mode))) <> 2 then
      raise exception 'Les deux mouvements liés sont absents ou incorrects';
    end if;
    update public.depenses set statut_validation = 'VALIDEE' where id = v_depense;
    if (select count(*) from public.tresorerie_mouvements
        where depense_reference = v_depense) <> 2 then
      raise exception 'Une deuxième validation a dupliqué les mouvements';
    end if;
    begin
      insert into public.tresorerie_mouvements (
        type, montant, compte_dest_type, description, cree_par,
        depense_reference, reference_transaction, recompense_depense
      ) values ('VERSEMENT', 1500, v_mode, 'Doublon', v_owner.auth_user_id,
        v_depense, v_reference, true);
      raise exception 'Une récompense en double a été acceptée';
    exception when unique_violation then null;
    end;
    update public.tresorerie_mouvements set montant = 1200
    where depense_reference = v_depense and recompense_depense;
    select * into strict v_rapport from public.obtenir_depenses_recompensees()
    where depense_id = v_depense;
    if v_rapport.montant - v_rapport.montant_recompense <> 300 then
      raise exception 'Le déficit de récompense est incorrect';
    end if;
    update public.tresorerie_mouvements set montant = 1700
    where depense_reference = v_depense and recompense_depense;
    select * into strict v_rapport from public.obtenir_depenses_recompensees()
    where depense_id = v_depense;
    if v_rapport.montant - v_rapport.montant_recompense <> -200 then
      raise exception 'L’excédent de récompense est incorrect';
    end if;
    update public.tresorerie_mouvements set montant = 1500
    where depense_reference = v_depense and recompense_depense;
    delete from public.depenses where id = v_depense;
    if not exists (select 1 from public.obtenir_depenses_recompensees()
      where depense_id = v_depense and montant_recompense = 1500) then
      raise exception 'La suppression a perdu la trace de récompense';
    end if;
  end loop;
end
$test$;

create function pg_temp.refuser_recompense_test()
returns trigger language plpgsql as $function$
begin
  raise exception using errcode = 'P0001', message = 'Échec de compensation simulé';
end
$function$;
create trigger refuser_recompense_test
before insert on public.tresorerie_mouvements
for each row when (new.recompense_depense)
execute function pg_temp.refuser_recompense_test();

do $test_atomique$
declare
  v_owner public.employes%rowtype;
  v_initial bigint;
  v_libelle text := 'ECHEC-RECOMPENSE-' || gen_random_uuid()::text;
begin
  select * into strict v_owner from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  perform set_config('request.jwt.claim.sub', v_owner.auth_user_id::text, true);
  select solde into strict v_initial from public.tresorerie_comptes where type = 'ESPECE';
  begin
    insert into public.depenses (
      libelle, montant, cree_par, statut_validation, mode_retrait, recompensee
    ) values (v_libelle, 100, v_owner.id, 'VALIDEE', 'ESPECE', true);
    raise exception 'Une compensation en échec a été acceptée';
  exception when raise_exception then
    if sqlerrm <> 'Échec de compensation simulé' then raise; end if;
  end;
  if exists (select 1 from public.depenses where libelle = v_libelle)
    or (select solde from public.tresorerie_comptes where type = 'ESPECE') <> v_initial then
    raise exception 'Échec de compensation non atomique';
  end if;
end
$test_atomique$;
drop trigger refuser_recompense_test on public.tresorerie_mouvements;
