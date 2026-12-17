-- À exécuter après la migration 20261213180000, dans une transaction annulée.
begin;

do $test$
declare
  v_proprio uuid;
  v_gest uuid;
  v_sim uuid;
  v_groupe uuid;
  v_bon uuid;
  v_n int;
begin
  select auth_user_id into v_proprio from public.employes
   where role = 'PROPRIETAIRE' and auth_user_id is not null limit 1;
  select auth_user_id into v_gest from public.employes
   where role = 'GESTIONNAIRE' and auth_user_id is not null limit 1;
  select id, groupe_id into v_sim, v_groupe from public.simulations_objectif
   where groupe_id is not null limit 1;
  select id into v_bon from public.commandes_fournisseurs
   where simulation_id = v_sim limit 1;

  -- 1. Un bon sans groupe ne peut pas être inséré
  begin
    insert into public.commandes_fournisseurs (fournisseur_id, reference)
    select fournisseur_id, 'TEST-SANS-GROUPE' from public.commandes_fournisseurs limit 1;
    raise exception 'insertion sans groupe acceptée';
  exception when not_null_violation or check_violation or raise_exception then
    if sqlerrm = 'insertion sans groupe acceptée' then raise; end if;
  end;

  -- 2. Le groupe d'un bon issu d'une simulation ne peut pas être modifié
  if v_bon is not null then
    begin
      update public.commandes_fournisseurs
         set groupe_id = (select id from public.groupes where id <> v_groupe limit 1)
       where id = v_bon;
      raise exception 'modification du groupe hérité acceptée';
    exception when others then
      if sqlerrm = 'modification du groupe hérité acceptée' then raise; end if;
    end;
    select count(*) into v_n from public.commandes_fournisseurs
     where id = v_bon and groupe_id = v_groupe;
    if v_n <> 1 then raise exception 'groupe du bon issu de simulation incohérent'; end if;
  end if;

  -- 3. Le gestionnaire ne voit aucun groupe
  perform set_config('request.jwt.claim.sub', v_gest::text, true);
  set local role authenticated;
  select count(*) into v_n from public.groupes;
  if v_n <> 0 then raise exception 'gestionnaire voit des groupes'; end if;
  select count(*) into v_n from public.obtenir_groupes_entites('commandes_fournisseurs');
  if v_n <> 0 then raise exception 'gestionnaire obtient des groupes par RPC'; end if;
  begin
    perform groupe_id from public.commandes_vente limit 1;
    raise exception 'gestionnaire lit commandes_vente.groupe_id';
  exception when insufficient_privilege then null;
  end;
  if (select bool_or(to_jsonb(b) ? 'groupe_id') from public.get_bons_fournisseurs_devise() b) then
    raise exception 'groupe_id exposé au gestionnaire';
  end if;
  reset role;

  -- 4. Le propriétaire voit les groupes
  perform set_config('request.jwt.claim.sub', v_proprio::text, true);
  set local role authenticated;
  select count(*) into v_n from public.obtenir_groupes_entites('commandes_fournisseurs');
  if v_n = 0 then raise exception 'propriétaire ne voit aucun groupe'; end if;
  reset role;
end
$test$;

rollback;
