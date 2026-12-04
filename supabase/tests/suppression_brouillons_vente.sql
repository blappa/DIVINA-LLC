-- Run only in an isolated test database: these fixtures insert Storage metadata.
insert into auth.users (id) values
  ('00000000-0000-4000-8000-000000000111'),
  ('00000000-0000-4000-8000-000000000112'),
  ('00000000-0000-4000-8000-000000000113'),
  ('00000000-0000-4000-8000-000000000114');

insert into public.employes (id, prenom, nom, role, auth_user_id) values
  ('00000000-0000-4000-8000-000000000211', 'Test', 'Vendeur', 'VENDEUR', '00000000-0000-4000-8000-000000000111'),
  ('00000000-0000-4000-8000-000000000212', 'Test', 'Autre', 'VENDEUR', '00000000-0000-4000-8000-000000000112'),
  ('00000000-0000-4000-8000-000000000213', 'Test', 'Gestionnaire', 'GESTIONNAIRE', '00000000-0000-4000-8000-000000000113'),
  ('00000000-0000-4000-8000-000000000214', 'Test', 'Proprietaire', 'PROPRIETAIRE', '00000000-0000-4000-8000-000000000114');

set local role authenticated;
do $test$
declare
  v_vendeur jsonb;
  v_autre jsonb;
  v_proprietaire jsonb;
  v_gestionnaire jsonb;
  v_soumis public.brouillons_vente%rowtype;
  v_donnees jsonb := '{"lignes":[]}'::jsonb;
begin
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000111', true);
  v_vendeur := public.sauver_brouillon_vente(null, null, v_donnees);
  insert into storage.objects (bucket_id, name) values
    ('brouillons-vente', (v_vendeur ->> 'id') || '/offre.jpg');

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000112', true);
  v_autre := public.sauver_brouillon_vente(null, null, v_donnees);
  insert into storage.objects (bucket_id, name) values
    ('brouillons-vente', (v_autre ->> 'id') || '/autre.jpg');
  if exists (select 1 from public.brouillons_vente where id = (v_vendeur ->> 'id')::uuid) then
    raise exception 'Un autre vendeur voit le brouillon';
  end if;
  begin
    perform public.supprimer_brouillon_vente((v_vendeur ->> 'id')::uuid, 1, false);
    raise exception 'Un autre vendeur peut supprimer le brouillon';
  exception when insufficient_privilege then null;
  end;
  begin
    delete from public.brouillons_vente where id = (v_autre ->> 'id')::uuid;
    raise exception 'Suppression directe autorisée';
  exception when insufficient_privilege then null;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000114', true);
  v_proprietaire := public.sauver_brouillon_vente(null, null, v_donnees);
  select * into v_soumis from public.brouillons_vente
    where commande_id is not null limit 1;
  begin
    perform public.supprimer_brouillon_vente(v_soumis.id, v_soumis.version, false);
    raise exception 'Suppression d’un brouillon soumis autorisée';
  exception when object_not_in_prerequisite_state then null;
  end;

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000113', true);
  v_gestionnaire := public.sauver_brouillon_vente(null, null, v_donnees);
  if not exists (select 1 from public.brouillons_vente where id = (v_vendeur ->> 'id')::uuid)
    or not exists (select 1 from public.brouillons_vente where id = (v_proprietaire ->> 'id')::uuid) then
    raise exception 'Le gestionnaire ne voit pas tous les brouillons';
  end if;
  begin
    perform public.supprimer_brouillon_vente((v_proprietaire ->> 'id')::uuid, 1, false);
    raise exception 'Le gestionnaire peut supprimer le brouillon du propriétaire';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.supprimer_brouillon_vente((v_vendeur ->> 'id')::uuid, 2, false);
    raise exception 'Version périmée acceptée';
  exception when serialization_failure then null;
  end;
  perform public.supprimer_brouillon_vente((v_vendeur ->> 'id')::uuid, 1, false);
  perform public.supprimer_brouillon_vente((v_vendeur ->> 'id')::uuid, 1, false);
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000112', true);
  delete from storage.objects where bucket_id = 'brouillons-vente'
    and name = (v_vendeur ->> 'id') || '/offre.jpg';
  if found then raise exception 'Un autre vendeur peut supprimer la photo'; end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000113', true);
  begin
    perform public.sauver_brouillon_vente((v_vendeur ->> 'id')::uuid, 1, v_donnees);
    raise exception 'Modification pendant la suppression autorisée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    insert into storage.objects (bucket_id, name)
    values ('brouillons-vente', (v_vendeur ->> 'id') || '/tardive.jpg');
    raise exception 'Téléversement pendant la suppression autorisé';
  exception when insufficient_privilege then null;
  end;
  begin
    perform public.supprimer_brouillon_vente((v_vendeur ->> 'id')::uuid, 1, true);
    raise exception 'Suppression finale acceptée avec des photos';
  exception when object_not_in_prerequisite_state then null;
  end;
  delete from storage.objects where bucket_id = 'brouillons-vente'
    and name = (v_vendeur ->> 'id') || '/offre.jpg';
  if found is false then raise exception 'Suppression de photo refusée'; end if;
  perform public.supprimer_brouillon_vente((v_vendeur ->> 'id')::uuid, 1, true);
  perform public.supprimer_brouillon_vente((v_gestionnaire ->> 'id')::uuid, 1, false);
  perform public.supprimer_brouillon_vente((v_gestionnaire ->> 'id')::uuid, 1, true);

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000112', true);
  perform public.supprimer_brouillon_vente((v_autre ->> 'id')::uuid, 1, false);
  delete from storage.objects where bucket_id = 'brouillons-vente'
    and name = (v_autre ->> 'id') || '/autre.jpg';
  if found is false then raise exception 'Le vendeur ne peut pas supprimer sa photo'; end if;
  perform public.supprimer_brouillon_vente((v_autre ->> 'id')::uuid, 1, true);

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000114', true);
  perform public.supprimer_brouillon_vente((v_proprietaire ->> 'id')::uuid, 1, false);
  perform public.supprimer_brouillon_vente((v_proprietaire ->> 'id')::uuid, 1, true);
end
$test$;
reset role;
