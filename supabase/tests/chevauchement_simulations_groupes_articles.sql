-- À exécuter avec la migration dans une transaction annulée.
do $test$
declare
  v_owner uuid;
  v_groupe_a uuid := gen_random_uuid();
  v_groupe_b uuid := gen_random_uuid();
  v_a uuid := gen_random_uuid();
  v_b uuid := gen_random_uuid();
  v_c uuid := gen_random_uuid();
  v_d uuid := gen_random_uuid();
  v_e uuid := gen_random_uuid();
  v_code_a text := 'TEST-CHEVAUCHEMENT-A-' || gen_random_uuid()::text;
  v_code_b text := 'TEST-CHEVAUCHEMENT-B-' || gen_random_uuid()::text;
  v_debut date := (now() at time zone 'Africa/Douala')::date + 30;
  v_bloque boolean;
begin
  select id into v_owner from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_owner is null then raise exception 'Propriétaire de test indisponible'; end if;
  insert into public.groupes(id, label) values
    (v_groupe_a, 'TEST-' || v_groupe_a::text),
    (v_groupe_b, 'TEST-' || v_groupe_b::text);
  insert into public.simulations_objectif(
    id, numero, cree_par, groupe_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale
  ) overriding system value values
    (v_a, -9223372036854775791, v_owner, v_groupe_a, 100, v_debut, v_debut + 9, 0, 100, 1),
    (v_b, -9223372036854775792, v_owner, v_groupe_b, 100, v_debut, v_debut + 9, 0, 100, 1),
    (v_c, -9223372036854775793, v_owner, v_groupe_a, 100, v_debut, v_debut + 9, 0, 100, 1),
    (v_d, -9223372036854775794, v_owner, v_groupe_a, 100, v_debut + 10, v_debut + 19, 0, 100, 1),
    (v_e, -9223372036854775795, v_owner, v_groupe_a, 100, v_debut, v_debut + 9, 0, 100, 1);
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values
    (v_a, v_code_a, 'Test', 0, 100, 0, 100, 1, 1, 1, 0, 100),
    (v_b, v_code_a, 'Test', 0, 100, 0, 100, 1, 1, 1, 0, 100),
    (v_c, v_code_b, 'Test', 0, 100, 0, 100, 1, 1, 1, 0, 100),
    (v_d, v_code_a, 'Test', 0, 100, 0, 100, 1, 1, 1, 0, 100);

  v_bloque := false;
  begin
    insert into public.simulations_objectif_lignes(
      simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
      quantite, par_semaine, a_commander, cout_total, revenu_prevu
    ) values (v_e, v_code_a, 'Test', 0, 100, 0, 100, 1, 1, 1, 0, 100);
  exception when exclusion_violation then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Création avec article commun acceptée'; end if;

  v_bloque := false;
  begin
    update public.simulations_objectif_lignes set code = v_code_a
    where simulation_id = v_c and code = v_code_b;
  exception when exclusion_violation then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Article commun accepté dans le même groupe'; end if;

  v_bloque := false;
  begin
    update public.simulations_objectif set debut = v_debut + 9 where id = v_d;
  exception when exclusion_violation then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Chevauchement des dates accepté'; end if;

  v_bloque := false;
  begin
    update public.simulations_objectif set groupe_id = v_groupe_a where id = v_b;
  exception when exclusion_violation then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Changement de groupe conflictuel accepté'; end if;

  update public.simulations_objectif set annulee_le = now() where id = v_a;
  update public.simulations_objectif set debut = v_debut + 9 where id = v_d;
  v_bloque := false;
  begin
    update public.simulations_objectif set annulee_le = null where id = v_a;
  exception when exclusion_violation then v_bloque := true;
  end;
  if not v_bloque then raise exception 'Réactivation conflictuelle acceptée'; end if;
end
$test$;

-- Évite d'avancer la séquence de production pendant le test du wrapper.
create or replace function public.enregistrer_simulation_objectif(
  p_objectif_id uuid, p_montant_cible integer, p_debut date, p_fin date,
  p_cout_achat_total bigint, p_revenu_prevu_total bigint,
  p_quantite_totale integer, p_lignes jsonb
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  v_id uuid := gen_random_uuid();
  v_ligne jsonb := p_lignes -> 0;
begin
  insert into public.simulations_objectif(
    id, numero, cree_par, objectif_id, montant_cible, debut, fin,
    cout_achat_total, revenu_prevu_total, quantite_totale
  ) overriding system value values (
    v_id, -9223372036854775700 + p_montant_cible, public.current_employe_id(),
    p_objectif_id, p_montant_cible, p_debut, p_fin, p_cout_achat_total,
    p_revenu_prevu_total, p_quantite_totale
  );
  insert into public.simulations_objectif_lignes(
    simulation_id, code, produit, prix_achat, prix_vente, stock, part_cible,
    quantite, par_semaine, a_commander, cout_total, revenu_prevu
  ) values (v_id, v_ligne ->> 'code', 'Test', 0, 100, 0, 100, 1, 1, 1, 0, 100);
  return v_id;
end
$function$;

do $test$
declare
  v_auth uuid;
  v_groupe uuid := gen_random_uuid();
  v_code text := 'TEST-CHEVAUCHEMENT-RPC-' || gen_random_uuid()::text;
  v_debut date := (now() at time zone 'Africa/Douala')::date + 30;
  v_premiere uuid;
  v_bloque boolean := false;
  v_nombre_objectifs bigint;
begin
  select auth_user_id into v_auth from public.employes
  where role = 'PROPRIETAIRE' and actif and auth_user_id is not null limit 1;
  if v_auth is null then raise exception 'Propriétaire de test indisponible'; end if;
  perform set_config('request.jwt.claim.sub', v_auth::text, true);
  insert into public.groupes(id, label) values (v_groupe, 'TEST-' || v_groupe::text);
  v_premiere := public.enregistrer_simulation_avec_groupe(
    null, 100, v_debut, v_debut + 9, 0, 100, 1,
    jsonb_build_array(jsonb_build_object('code', v_code)), null, v_groupe,
    'QUOTIDIENNE', true
  );
  if not exists (
    select 1 from public.simulations_objectif where id = v_premiere and groupe_id = v_groupe
  ) then raise exception 'Groupe non enregistré avec la simulation'; end if;
  select count(*) into v_nombre_objectifs from public.objectifs_ca;
  begin
    perform public.enregistrer_simulation_avec_groupe(
      null, 101, v_debut, v_debut + 9, 0, 100, 1,
      jsonb_build_array(jsonb_build_object('code', v_code)), null, v_groupe,
      'QUOTIDIENNE', true
    );
  exception when exclusion_violation then v_bloque := true;
  end;
  if not v_bloque or (
    select count(*) from public.simulations_objectif_lignes where code = v_code
  ) <> 1 or (select count(*) from public.objectifs_ca) <> v_nombre_objectifs then
    raise exception 'La création conflictuelle a laissé une simulation ou un objectif';
  end if;
end
$test$;
