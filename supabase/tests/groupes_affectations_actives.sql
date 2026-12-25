begin;

do $test$
declare
  v_actif uuid := gen_random_uuid();
  v_inactif uuid := gen_random_uuid();
  v_employe uuid := gen_random_uuid();
begin
  insert into public.groupes (id, label, actif)
  values
    (v_actif, 'Affectations actif ' || v_actif::text, true),
    (v_inactif, 'Affectations inactif ' || v_inactif::text, false);

  insert into public.employes (id, prenom, nom, role, actif, groupe_id)
  values (v_employe, 'Test', 'Affectation', 'VENDEUR', true, v_actif);

  begin
    insert into public.employes (id, prenom, nom, role, actif, groupe_id)
    values (gen_random_uuid(), 'Test', 'Refus', 'VENDEUR', true, v_inactif);
    raise exception 'La création dans un groupe désactivé doit échouer';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    update public.employes set groupe_id = v_inactif where id = v_employe;
    raise exception 'Le transfert vers un groupe désactivé doit échouer';
  exception when object_not_in_prerequisite_state then null;
  end;

  update public.groupes set actif = false where id = v_actif;
  update public.employes set prenom = 'Conservé', groupe_id = v_actif
  where id = v_employe;
  if not exists (
    select 1 from public.employes
    where id = v_employe and groupe_id = v_actif and prenom = 'Conservé'
  ) then
    raise exception 'Un employé existant doit conserver son groupe';
  end if;

  update public.groupes set actif = true where id = v_inactif;
  update public.employes set groupe_id = v_inactif where id = v_employe;
  if not exists (
    select 1 from public.employes where id = v_employe and groupe_id = v_inactif
  ) then
    raise exception 'Un transfert vers un groupe réactivé doit être autorisé';
  end if;
end
$test$;

rollback;
