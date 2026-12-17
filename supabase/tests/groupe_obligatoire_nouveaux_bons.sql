-- À exécuter dans une transaction qui sera annulée.
do $test$
declare
  v_auth uuid;
  v_fournisseur uuid := gen_random_uuid();
  v_groupe uuid := gen_random_uuid();
  v_code text := 'TEST-GROUPE-' || gen_random_uuid()::text;
  v_lignes jsonb;
  v_bon jsonb;
  v_refuse boolean := false;
begin
  select auth_user_id into v_auth from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_auth is null then raise exception 'Propriétaire indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values (v_groupe, v_code);
  insert into public.fournisseurs(id, nom, localisation)
  values (v_fournisseur, v_code, 'CAMEROUN');
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite, fournisseur_id)
  values (v_code, v_code, 100, 40, 0, v_fournisseur);
  perform set_config('test.nouveau_bon_fournisseur', v_fournisseur::text, true);
  perform set_config('test.nouveau_bon_groupe', v_groupe::text, true);
  perform set_config('test.nouveau_bon_code', v_code, true);
  v_lignes := jsonb_build_array(
    jsonb_build_object('code', v_code, 'quantite', 1, 'prix_devise', 40)
  );
  begin
    perform public.creer_bon_fournisseur_devise(
      v_fournisseur, current_date, v_lignes, null
    );
  exception when not_null_violation then
    if sqlerrm <> 'Veuillez sélectionner un groupe pour cette commande.' then
      raise;
    end if;
    v_refuse := true;
  end;
  if not v_refuse then raise exception 'Ancienne création sans groupe acceptée'; end if;

  v_bon := public.creer_bon_fournisseur_devise(
    v_fournisseur, current_date, v_lignes, null, v_groupe
  );
  if not exists (
    select 1 from public.commandes_fournisseurs
    where id = (v_bon ->> 'id')::uuid and groupe_id = v_groupe
  ) then raise exception 'Création manuelle avec groupe échouée'; end if;

  v_refuse := false;
  begin
    update public.commandes_fournisseurs set groupe_id = null
    where id = (v_bon ->> 'id')::uuid;
  exception when not_null_violation then
    v_refuse := true;
  end;
  if not v_refuse then raise exception 'Suppression du groupe acceptée'; end if;
end
$test$;

set local role authenticated;
do $api$
declare
  v_fournisseur uuid := current_setting('test.nouveau_bon_fournisseur')::uuid;
  v_groupe uuid := current_setting('test.nouveau_bon_groupe')::uuid;
  v_lignes jsonb := jsonb_build_array(jsonb_build_object(
    'code', current_setting('test.nouveau_bon_code'),
    'quantite', 1,
    'prix_devise', 40
  ));
  v_bon jsonb;
  v_refuse boolean := false;
begin
  begin
    perform public.creer_bon_fournisseur_devise(
      v_fournisseur, current_date, v_lignes, null
    );
  exception when not_null_violation then
    v_refuse := true;
  end;
  if not v_refuse then raise exception 'API sans groupe acceptée'; end if;
  v_bon := public.creer_bon_fournisseur_devise(
    v_fournisseur, current_date, v_lignes, null, v_groupe
  );
  if not exists (
    select 1 from public.obtenir_groupes_entites(
      'commandes_fournisseurs', array[(v_bon ->> 'id')::uuid]
    ) g where g.groupe_id = v_groupe
  ) then raise exception 'Groupe non renvoyé au propriétaire'; end if;
end
$api$;
reset role;
