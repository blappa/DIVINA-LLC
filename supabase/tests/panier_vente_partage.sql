-- À exécuter dans une transaction qui sera annulée.
do $prepare$
declare
  v_a uuid := gen_random_uuid();
  v_b uuid := gen_random_uuid();
  v_intrus uuid := gen_random_uuid();
  v_sans_employe uuid := gen_random_uuid();
  v_inactif uuid := gen_random_uuid();
  v_limite uuid := gen_random_uuid();
  v_groupe uuid := gen_random_uuid();
  v_autre uuid := gen_random_uuid();
  v_code text := 'TEST-PANIER-' || gen_random_uuid();
begin
  insert into auth.users(id)
  values (v_a), (v_b), (v_intrus), (v_sans_employe), (v_inactif), (v_limite);
  insert into public.groupes(id, label) values
    (v_groupe, 'TEST-' || v_groupe), (v_autre, 'TEST-' || v_autre);
  insert into public.employes(prenom, nom, role, auth_user_id, groupe_id) values
    ('Test', 'A', 'VENDEUR', v_a, v_groupe),
    ('Test', 'B', 'VENDEUR', v_b, v_groupe),
    ('Test', 'Limite', 'VENDEUR', v_limite, v_groupe),
    ('Test', 'Autre', 'VENDEUR', v_intrus, v_autre);
  insert into public.employes(prenom, nom, role, auth_user_id, groupe_id, actif)
  values ('Test', 'Inactif', 'VENDEUR', v_inactif, v_groupe, false);
  insert into public.articles(code, nom, prix_vente, prix_achat, quantite)
  values (v_code, 'Test panier', 100, 50, 20);
  perform set_config('test.panier_a', v_a::text, true);
  perform set_config('test.panier_b', v_b::text, true);
  perform set_config('test.panier_intrus', v_intrus::text, true);
  perform set_config('test.panier_sans_employe', v_sans_employe::text, true);
  perform set_config('test.panier_inactif', v_inactif::text, true);
  perform set_config('test.panier_limite', v_limite::text, true);
  perform set_config('test.panier_code', v_code, true);
end
$prepare$;

set local role authenticated;
do $test$
declare
  v_panier uuid;
  v_invitation text;
  v_cle text;
  v_invitation_active text;
  v_operation uuid := gen_random_uuid();
  v_resultat jsonb;
  v_code_faux text;
  v_tentative integer;
begin
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_a'), true);
  v_resultat := public.creer_panier_partage();
  v_panier := (v_resultat ->> 'id')::uuid;
  v_invitation := v_resultat ->> 'invitation';
  v_cle := v_resultat ->> 'cle_fermeture';
  if v_invitation !~ '^[0-9]{4}$' then
    raise exception 'Le code d’invitation n’a pas quatre chiffres';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_inactif'), true);
  begin
    perform public.rejoindre_panier_partage(v_invitation);
    raise exception 'Un employé inactif peut rejoindre le panier';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.creer_panier_partage();
    raise exception 'Un employé inactif peut créer un panier';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_sans_employe'), true);
  begin
    perform public.lire_panier_partage(v_panier);
    raise exception 'Un compte sans employé peut lire le panier';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.modifier_panier_partage(v_panier, gen_random_uuid(), current_setting('test.panier_code'), 'AJOUTER');
    raise exception 'Un compte sans employé peut modifier le panier';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_intrus'), true);
  if public.rejoindre_panier_partage(v_invitation) is not null then
    raise exception 'Un autre groupe peut rejoindre le panier';
  end if;
  begin
    perform public.lire_panier_partage(v_panier);
    raise exception 'Un non-membre peut lire le panier';
  exception when insufficient_privilege then null;
  end;
  if exists (select 1 from public.evenements_panier_partage where panier_id = v_panier) then
    raise exception 'Un non-membre peut lire les événements';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_b'), true);
  if public.rejoindre_panier_partage(v_invitation) <> v_panier then
    raise exception 'Invitation incorrecte';
  end if;
  perform public.modifier_panier_partage(v_panier, v_operation, current_setting('test.panier_code'), 'AJOUTER');
  perform public.modifier_panier_partage(v_panier, v_operation, current_setting('test.panier_code'), 'AJOUTER');
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_a'), true);
  v_resultat := public.lire_panier_partage(v_panier);
  if (v_resultat -> 'lignes' -> 0 ->> 'quantite')::int <> 1 then
    raise exception 'Un événement rejoué a été comptabilisé deux fois';
  end if;
  perform public.modifier_panier_partage(v_panier, gen_random_uuid(), current_setting('test.panier_code'), 'AJOUTER');
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_b'), true);
  v_resultat := public.lire_panier_partage(v_panier);
  if (v_resultat -> 'lignes' -> 0 ->> 'quantite')::int <> 2 then
    raise exception 'Les ajouts des deux membres ne sont pas cumulés';
  end if;
  begin
    perform public.fermer_panier_partage(v_panier, v_cle);
    raise exception 'Un participant peut fermer le panier du créateur';
  exception when insufficient_privilege then null;
  end;
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_a'), true);
  begin
    perform public.fermer_panier_partage(v_panier, 'cle-fausse');
    raise exception 'Le panier peut être fermé sans clé';
  exception when insufficient_privilege then null;
  end;
  v_resultat := public.fermer_panier_partage(v_panier, v_cle);
  if not (v_resultat ->> 'ferme')::boolean then
    raise exception 'Panier non fermé';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_b'), true);
  v_resultat := public.modifier_panier_partage(
    v_panier, v_operation, current_setting('test.panier_code'), 'AJOUTER'
  );
  if (v_resultat -> 'lignes' -> 0 ->> 'quantite')::int <> 2 then
    raise exception 'La reprise après fermeture a modifié la quantité';
  end if;
  begin
    perform public.modifier_panier_partage(v_panier, gen_random_uuid(), current_setting('test.panier_code'), 'AJOUTER');
    raise exception 'Un panier fermé peut être modifié';
  exception when object_not_in_prerequisite_state then null;
  end;

  perform set_config('request.jwt.claim.sub', current_setting('test.panier_a'), true);
  v_resultat := public.creer_panier_partage();
  v_invitation_active := v_resultat ->> 'invitation';
  if v_invitation_active !~ '^[0-9]{4}$' then
    raise exception 'Le code d’invitation actif n’a pas quatre chiffres';
  end if;
  perform set_config('request.jwt.claim.sub', current_setting('test.panier_limite'), true);
  v_code_faux := 'INVALID-' || gen_random_uuid()::text;
  for v_tentative in 1..5 loop
    if public.rejoindre_panier_partage(v_code_faux) is not null then
      raise exception 'Un code invalide a rejoint un panier';
    end if;
  end loop;
  if public.rejoindre_panier_partage(v_invitation_active) is not null then
    raise exception 'La limite de tentatives ne bloque pas la devinette';
  end if;
end
$test$;
reset role;
