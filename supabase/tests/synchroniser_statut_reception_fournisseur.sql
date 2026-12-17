-- À exécuter après autorisation_reception_fournisseur.sql, dans la même transaction.
do $test$
declare
  v_bon uuid := current_setting('test.reception_bon')::uuid;
  v_revision bigint;
  v_nouvelle_revision bigint;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.reception_owner'), true);
  select revision into strict v_revision
  from public.evenements_reception_fournisseur where commande_id = v_bon;
  update public.commandes_fournisseurs set statut = statut where id = v_bon;
  select revision into strict v_nouvelle_revision
  from public.evenements_reception_fournisseur where commande_id = v_bon;
  if v_revision <> v_nouvelle_revision then
    raise exception 'Un statut inchangé a émis un événement';
  end if;
  update public.commandes_fournisseurs set statut = 'PARTIELLE' where id = v_bon;
  select revision into strict v_nouvelle_revision
  from public.evenements_reception_fournisseur where commande_id = v_bon;
  if v_nouvelle_revision <> v_revision + 1 then
    raise exception 'Le changement de statut ne produit pas un événement';
  end if;
  v_revision := v_nouvelle_revision;
  update public.commandes_fournisseurs
  set reception_gestionnaire_autorisee = not reception_gestionnaire_autorisee
  where id = v_bon;
  select revision into strict v_nouvelle_revision
  from public.evenements_reception_fournisseur where commande_id = v_bon;
  if v_nouvelle_revision <> v_revision + 1 then
    raise exception 'Le changement d’autorisation ne produit pas un événement';
  end if;
end
$test$;
