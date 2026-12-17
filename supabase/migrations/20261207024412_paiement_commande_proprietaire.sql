create function public.proteger_paiement_commande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if ((tg_op = 'INSERT' and new.paiement is not null)
      or (tg_op = 'UPDATE' and new.paiement is distinct from old.paiement))
    and (auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE') then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut choisir ou modifier le mode de paiement';
  end if;
  return new;
end
$$;
revoke all on function public.proteger_paiement_commande() from public, anon, authenticated;
create trigger proteger_paiement_commande
before insert or update of paiement on public.commandes_vente
for each row execute function public.proteger_paiement_commande();

create function public.modifier_paiement_commande(
  p_commande_id uuid,
  p_paiement text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_paiement is null or p_paiement not in ('ESPECES', 'MOMO', 'ORANGE_MONEY') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide';
  end if;
  update public.commandes_vente
  set paiement = p_paiement
  where id = p_commande_id and statut in ('EN_ATTENTE', 'EN_LIVRAISON');
  if not found then
    raise exception using errcode = '55000', message = 'Cette commande ne permet pas de modifier le paiement';
  end if;
end
$$;
revoke all on function public.modifier_paiement_commande(uuid, text) from public, anon, authenticated;
grant execute on function public.modifier_paiement_commande(uuid, text) to authenticated;

create function app_private.verifier_publicite_commande(p_publicite_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
begin
  if p_publicite_id is null then return; end if;
  if v_employe is null or not exists (
    select 1 from public.publicites p
    where p.id = p_publicite_id and (
      v_role = 'PROPRIETAIRE'
      or (v_role = 'GESTIONNAIRE' and (p.cree_par = v_employe or p.assigned_to = v_employe))
    )
  ) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible';
  end if;
end
$$;
revoke all on function app_private.verifier_publicite_commande(uuid) from public, anon, authenticated;

create function public.get_gestionnaires_pour_commande()
returns table (id uuid, prenom text, nom text)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query select e.id, e.prenom, e.nom from public.employes e
  where e.actif is true and e.role = 'GESTIONNAIRE'
  order by e.prenom, e.nom, e.id;
end
$$;
revoke all on function public.get_gestionnaires_pour_commande() from public, anon, authenticated;
grant execute on function public.get_gestionnaires_pour_commande() to authenticated;

create function public.creer_commande_avec_paiement(
  p_client text, p_client_telephone text, p_adresse_livraison text,
  p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[],
  p_paiement text, p_publicite_id uuid, p_photos jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := public.current_employe_role();
  v_resultat jsonb;
begin
  if public.current_employe_id() is null or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if v_role <> 'PROPRIETAIRE' and p_paiement is not null then
    raise exception using errcode = '42501', message = 'Seul le propriétaire choisit le paiement';
  end if;
  if v_role = 'PROPRIETAIRE' and (p_paiement is null or p_paiement not in ('ESPECES', 'MOMO', 'ORANGE_MONEY')) then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide';
  end if;
  if jsonb_typeof(p_photos) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Photos invalides';
  end if;
  perform app_private.verifier_publicite_commande(p_publicite_id);
  if v_role = 'GESTIONNAIRE' and p_publicite_id is not null then
    if coalesce(array_length(p_assignees, 1), 0) <> 1
      or not exists (
        select 1 from public.employes
        where id = p_assignees[1] and actif is true and role = 'GESTIONNAIRE'
      ) then
      raise exception using errcode = '22023', message = 'Choisissez un gestionnaire actif';
    end if;
  elsif v_role <> 'PROPRIETAIRE' and coalesce(array_length(p_assignees, 1), 0) <> 0 then
    raise exception using errcode = '42501', message = 'Affectation non autorisée';
  end if;
  if jsonb_array_length(p_photos) = 0 then
    v_resultat := public.creer_commande_vente(
      p_client, p_client_telephone, p_adresse_livraison, p_frais_livraison, p_lignes,
      case when v_role = 'PROPRIETAIRE' then p_assignees else array[]::uuid[] end
    );
  else
    v_resultat := public.creer_commande_vente_avec_photos(
      p_client, p_client_telephone, p_adresse_livraison, p_frais_livraison, p_lignes,
      case when v_role = 'PROPRIETAIRE' then p_assignees else array[]::uuid[] end, p_photos
    );
  end if;
  update public.commandes_vente
  set paiement = p_paiement, publicite_id = p_publicite_id
  where id = (v_resultat ->> 'id')::uuid;
  if v_role = 'GESTIONNAIRE' and p_publicite_id is not null then
    insert into public.commandes_vente_assignees (commande_id, employe_id)
    values ((v_resultat ->> 'id')::uuid, p_assignees[1]);
  end if;
  return v_resultat;
end
$$;

create function public.valider_commande_avec_paiement(
  p_commande_id uuid, p_frais_livraison integer, p_lignes jsonb,
  p_assignees uuid[], p_paiement text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_resultat jsonb;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_paiement is null or p_paiement not in ('ESPECES', 'MOMO', 'ORANGE_MONEY') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide';
  end if;
  perform 1 from public.commandes_vente
  where id = p_commande_id and statut = 'A_VALIDER' for update;
  if not found then
    raise exception using errcode = '55000', message = 'Cette commande n’attend pas une validation';
  end if;
  delete from public.commandes_vente_assignees where commande_id = p_commande_id;
  v_resultat := public.valider_commande_avec_modifications(
    p_commande_id, p_frais_livraison, p_lignes, p_assignees
  );
  update public.commandes_vente set paiement = p_paiement where id = p_commande_id;
  return v_resultat;
end
$$;

create function public.soumettre_brouillon_avec_paiement(
  p_id uuid, p_version integer, p_photos jsonb, p_paiement text, p_publicite_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_role text := public.current_employe_role();
  v_resultat jsonb;
  v_brouillon public.brouillons_vente%rowtype;
  v_assignees uuid[];
begin
  if public.current_employe_id() is null or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if v_role <> 'PROPRIETAIRE' and p_paiement is not null then
    raise exception using errcode = '42501', message = 'Seul le propriétaire choisit le paiement';
  end if;
  if v_role = 'PROPRIETAIRE' and (p_paiement is null or p_paiement not in ('ESPECES', 'MOMO', 'ORANGE_MONEY')) then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide';
  end if;
  if jsonb_typeof(p_photos) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Photos invalides';
  end if;
  perform app_private.verifier_publicite_commande(p_publicite_id);
  select * into v_brouillon from public.brouillons_vente where id = p_id for update;
  if v_brouillon.role_creation = 'GESTIONNAIRE' and p_publicite_id is not null then
    if jsonb_typeof(v_brouillon.donnees -> 'assignees') is distinct from 'array' then
      raise exception using errcode = '22023', message = 'Affectations invalides';
    end if;
    select array_agg(value::uuid) into v_assignees
    from jsonb_array_elements_text(v_brouillon.donnees -> 'assignees');
    if coalesce(array_length(v_assignees, 1), 0) <> 1
      or not exists (
        select 1 from public.employes
        where id = v_assignees[1] and actif is true and role = 'GESTIONNAIRE'
      ) then
      raise exception using errcode = '22023', message = 'Choisissez un gestionnaire actif';
    end if;
    update public.brouillons_vente
    set donnees = jsonb_set(donnees, '{assignees}', '[]'::jsonb)
    where id = p_id;
  end if;
  if jsonb_array_length(p_photos) = 0 then
    v_resultat := public.soumettre_brouillon_vente(p_id, p_version);
  else
    v_resultat := public.soumettre_brouillon_avec_photos(p_id, p_version, p_photos);
  end if;
  update public.commandes_vente
  set paiement = p_paiement, publicite_id = p_publicite_id
  where id = (v_resultat ->> 'id')::uuid;
  if v_assignees is not null then
    update public.brouillons_vente set donnees = v_brouillon.donnees where id = p_id;
    insert into public.commandes_vente_assignees (commande_id, employe_id)
    values ((v_resultat ->> 'id')::uuid, v_assignees[1]);
  end if;
  return v_resultat;
end
$$;

revoke all on function public.creer_commande_avec_paiement(text, text, text, integer, jsonb, uuid[], text, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.creer_commande_avec_paiement(text, text, text, integer, jsonb, uuid[], text, uuid, jsonb)
  to authenticated;
revoke all on function public.valider_commande_avec_paiement(uuid, integer, jsonb, uuid[], text)
  from public, anon, authenticated;
grant execute on function public.valider_commande_avec_paiement(uuid, integer, jsonb, uuid[], text)
  to authenticated;
revoke all on function public.soumettre_brouillon_avec_paiement(uuid, integer, jsonb, text, uuid)
  from public, anon, authenticated;
grant execute on function public.soumettre_brouillon_avec_paiement(uuid, integer, jsonb, text, uuid)
  to authenticated;