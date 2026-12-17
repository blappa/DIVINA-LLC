-- À exécuter avec la migration dans une transaction qui sera annulée.
do $test$
declare
  v_owner_user uuid;
  v_manager_user uuid;
begin
  select auth_user_id into strict v_owner_user
  from public.employes
  where actif and role = 'PROPRIETAIRE' and auth_user_id is not null
  limit 1;
  select auth_user_id into strict v_manager_user
  from public.employes
  where actif and role = 'GESTIONNAIRE' and auth_user_id is not null
  limit 1;
  perform set_config('request.jwt.claim.sub', v_owner_user::text, true);
  if (select count(*) from public.obtenir_retraits_commandes_employes())
      <> (select count(*) from public.obtenir_retraits_commandes()) then
    raise exception 'Le rapport enrichi modifie le nombre de retraits';
  end if;
  if exists (
    select 1
    from public.obtenir_retraits_commandes_employes() r
    join public.commandes_vente c on c.id = r.commande_id
    left join public.employes e on e.id = c.cree_par
    where r.employe_id is distinct from c.cree_par
      or r.employe_nom is distinct from
        nullif(btrim(concat_ws(' ', e.prenom, e.nom)), '')
  ) then
    raise exception 'Le créateur de la commande est incorrect';
  end if;
  perform set_config('request.jwt.claim.sub', v_manager_user::text, true);
  begin
    perform public.obtenir_retraits_commandes_employes();
    raise exception 'Rapport accessible à un gestionnaire';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', '', true);
  begin
    perform public.obtenir_retraits_commandes_employes();
    raise exception 'Rapport accessible sans session';
  exception when insufficient_privilege then null;
  end;
end
$test$;
