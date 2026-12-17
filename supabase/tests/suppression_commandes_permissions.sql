begin;

insert into auth.users(id) values
  ('00000000-0000-4000-8000-000000000311'),
  ('00000000-0000-4000-8000-000000000312'),
  ('00000000-0000-4000-8000-000000000313');
insert into public.employes(id, prenom, nom, role, auth_user_id) values
  ('00000000-0000-4000-8000-000000000321', 'Test', 'Proprietaire', 'PROPRIETAIRE', '00000000-0000-4000-8000-000000000311'),
  ('00000000-0000-4000-8000-000000000322', 'Test', 'Gestionnaire', 'GESTIONNAIRE', '00000000-0000-4000-8000-000000000312'),
  ('00000000-0000-4000-8000-000000000323', 'Test', 'Vendeur', 'VENDEUR', '00000000-0000-4000-8000-000000000313');
select set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000311', true);
insert into public.commandes_vente(id, reference, cree_par, client, adresse_livraison, statut, livree_le) values
  ('00000000-0000-4000-8000-000000000331', 'TEST-SUPPR-1', '00000000-0000-4000-8000-000000000322', 'Client', 'Adresse', 'EN_ATTENTE', null),
  ('00000000-0000-4000-8000-000000000332', 'TEST-SUPPR-2', '00000000-0000-4000-8000-000000000322', 'Client', 'Adresse', 'LIVREE', now()),
  ('00000000-0000-4000-8000-000000000333', 'TEST-SUPPR-3', '00000000-0000-4000-8000-000000000322', 'Client', 'Adresse', 'ANNULEE', now()),
  ('00000000-0000-4000-8000-000000000334', 'TEST-SUPPR-4', '00000000-0000-4000-8000-000000000322', 'Client', 'Adresse', 'EN_ATTENTE', null);
insert into public.brouillons_vente(reference, cree_par, role_creation, donnees, commande_id)
values (
  'TEST-SUPPR-BROUILLON', '00000000-0000-4000-8000-000000000322',
  'GESTIONNAIRE', '{"client":"Client"}', '00000000-0000-4000-8000-000000000331'
);

set local role authenticated;
do $test$
declare
  v_user uuid;
begin
  foreach v_user in array array[
    '00000000-0000-4000-8000-000000000312'::uuid,
    '00000000-0000-4000-8000-000000000313'::uuid
  ] loop
    perform set_config('request.jwt.claim.sub', v_user::text, true);
    begin
      perform public.supprimer_commande_vente('00000000-0000-4000-8000-000000000331');
      raise exception 'Un profil non propriétaire a supprimé la commande';
    exception when insufficient_privilege then null;
    end;
    begin
      delete from public.commandes_vente where id = '00000000-0000-4000-8000-000000000331';
      raise exception 'Suppression directe autorisée';
    exception when insufficient_privilege then null;
    end;
  end loop;

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000312', true);
  if public.annuler_commande_avec_motif(
    '00000000-0000-4000-8000-000000000334', 'Test'
  ) ->> 'statut' <> 'ANNULEE' then
    raise exception 'Le gestionnaire ne peut pas annuler';
  end if;

  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000311', true);
  begin
    perform public.supprimer_commande_vente('00000000-0000-4000-8000-000000000332');
    raise exception 'Une commande livrée a été supprimée';
  exception when object_not_in_prerequisite_state then null;
  end;
  begin
    perform public.supprimer_commande_vente('00000000-0000-4000-8000-000000000333');
    raise exception 'Une commande déjà livrée a été supprimée';
  exception when object_not_in_prerequisite_state then null;
  end;
  perform public.supprimer_commande_vente('00000000-0000-4000-8000-000000000331');
  if exists (select 1 from public.commandes_vente where id = '00000000-0000-4000-8000-000000000331') then
    raise exception 'La commande validée existe toujours';
  end if;
  perform set_config('request.jwt.claim.sub', '00000000-0000-4000-8000-000000000312', true);
  if not exists (
    select 1 from public.brouillons_vente
    where reference = 'TEST-SUPPR-BROUILLON' and commande_id is null
      and donnees ->> 'client' = 'Client'
  ) then
    raise exception 'Le catalogue associé n’a pas été conservé';
  end if;
end
$test$;
rollback;
