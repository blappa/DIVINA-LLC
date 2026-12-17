begin;

do $test$
declare
  v_owner uuid;
  v_manager uuid;
  v_vendeur uuid;
  v_code text;
  v_achat integer;
  v_usd numeric;
begin
  select auth_user_id into v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  select auth_user_id into v_manager from public.employes
  where role = 'GESTIONNAIRE' and actif and auth_user_id is not null limit 1;
  select auth_user_id into v_vendeur from public.employes
  where role = 'VENDEUR' and actif and auth_user_id is not null limit 1;
  select code, prix_achat, prix_achat_usd into v_code, v_achat, v_usd
  from public.articles where actif and prix_achat is not null limit 1;
  if v_owner is null or v_manager is null or v_vendeur is null or v_code is null then
    raise exception 'Données de test des rôles et du catalogue indisponibles';
  end if;

  perform set_config('request.jwt.claim.sub', v_owner::text, true);
  if not exists (
    select 1 from public.get_articles_localisation()
    where code = v_code and prix_achat is not distinct from v_achat
      and prix_achat_usd is not distinct from v_usd
  ) then
    raise exception 'Le propriétaire ne voit plus les prix d’achat';
  end if;

  perform set_config('request.jwt.claim.sub', v_manager::text, true);
  if not exists (
    select 1 from public.get_articles_localisation()
    where code = v_code and prix_achat is null and prix_achat_usd is null
  ) then
    raise exception 'Les prix d’achat sont exposés au gestionnaire';
  end if;

  perform set_config('request.jwt.claim.sub', v_vendeur::text, true);
  if not exists (
    select 1 from public.get_articles_localisation()
    where code = v_code and prix_achat is null and prix_achat_usd is null
  ) then
    raise exception 'Les prix d’achat sont exposés au vendeur';
  end if;

  perform set_config('request.jwt.claim.sub', '', true);
  if exists (select 1 from public.get_articles_localisation()) then
    raise exception 'Le catalogue est accessible sans utilisateur';
  end if;

  perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000000', true);
  if exists (select 1 from public.get_articles_localisation()) then
    raise exception 'Le catalogue est accessible sans rôle';
  end if;
end
$test$;

rollback;
