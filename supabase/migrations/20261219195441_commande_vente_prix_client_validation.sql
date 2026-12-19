alter table public.commandes_vente_lignes
  add column prix_recu_client integer not null default 0
  check (prix_recu_client >= 0);

update public.commandes_vente_lignes
set prix_recu_client = prix_unitaire
where prix_recu_client = 0;

create or replace function app_private.definir_prix_recu_commande()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.prix_recu_client = 0 then
    new.prix_recu_client := new.prix_unitaire;
  end if;
  return new;
end
$function$;

revoke all on function app_private.definir_prix_recu_commande()
  from public, anon, authenticated;

drop trigger if exists definir_prix_recu_commande
  on public.commandes_vente_lignes;
create trigger definir_prix_recu_commande
before insert on public.commandes_vente_lignes
for each row execute function app_private.definir_prix_recu_commande();

create or replace function public.creer_commande_avec_paiement(
  p_client text, p_client_telephone text, p_adresse_livraison text,
  p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[],
  p_paiement text, p_publicite_id uuid, p_photos jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_resultat jsonb;
  v_ligne jsonb;
  v_commande public.commandes_vente%rowtype;
  v_prix_recu integer;
  v_montant_reel bigint;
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
  if v_role not in ('GESTIONNAIRE', 'VENDEUR')
    and jsonb_typeof(p_lignes) = 'array'
    and exists (
      select 1
      from jsonb_array_elements(p_lignes) as element(value)
      where coalesce(nullif(element.value ->> 'prix_recu_client', ''), '0') <> '0'
    ) then
    raise exception using errcode = '42501', message = 'Prix de vente non autorisé';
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

  for v_ligne in select value from jsonb_array_elements(p_lignes)
  loop
    v_prix_recu := 0;
    if v_role in ('GESTIONNAIRE', 'VENDEUR') then
      v_prix_recu := coalesce(
        nullif(v_ligne ->> 'prix_recu_client', '')::integer,
        0
      );
    end if;
    if v_prix_recu < 0 then
      raise exception using errcode = '22023', message = 'Prix de vente invalide';
    end if;
    update public.commandes_vente_lignes as ligne
    set prix_recu_client = case
      when v_prix_recu = 0 then ligne.prix_unitaire
      else v_prix_recu
    end
    where ligne.commande_id = (v_resultat ->> 'id')::uuid
      and ligne.code = btrim(v_ligne ->> 'code');
    if not found then
      raise exception using errcode = '22023', message = 'Ligne de commande introuvable';
    end if;
  end loop;

  update public.commandes_vente
  set paiement = p_paiement, publicite_id = p_publicite_id
  where id = (v_resultat ->> 'id')::uuid;
  if v_role = 'GESTIONNAIRE' and p_publicite_id is not null then
    insert into public.commandes_vente_assignees (commande_id, employe_id)
    values ((v_resultat ->> 'id')::uuid, p_assignees[1]);
  end if;

  select coalesce(sum(ligne.prix_recu_client::bigint * ligne.quantite), 0)
  into v_montant_reel
  from public.commandes_vente_lignes as ligne
  where ligne.commande_id = (v_resultat ->> 'id')::uuid;
  select * into v_commande
  from public.commandes_vente
  where id = (v_resultat ->> 'id')::uuid;
  v_resultat := v_resultat || jsonb_build_object(
    'cree_par', v_commande.cree_par,
    'client', v_commande.client,
    'client_telephone', v_commande.client_telephone,
    'adresse_livraison', v_commande.adresse_livraison,
    'cree_le', v_commande.cree_le,
    'montant_reel_encaisse', v_montant_reel::integer,
    'total_reel_encaisse', (v_montant_reel + v_commande.frais_livraison)::integer
  );
  return v_resultat;
end
$function$;

create or replace function public.valider_commande_avec_paiement(
  p_commande_id uuid, p_frais_livraison integer, p_lignes jsonb,
  p_assignees uuid[], p_paiement text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_resultat jsonb;
  v_ligne jsonb;
  v_prix_recu integer;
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
  for v_ligne in select value from jsonb_array_elements(p_lignes)
  loop
    if v_ligne ? 'prix_recu_client' then
      v_prix_recu := coalesce(
        nullif(v_ligne ->> 'prix_recu_client', '')::integer,
        0
      );
      if v_prix_recu < 0 then
        raise exception using errcode = '22023', message = 'Prix de vente invalide';
      end if;
      update public.commandes_vente_lignes as ligne
      set prix_recu_client = case
        when v_prix_recu = 0 then ligne.prix_unitaire
        else v_prix_recu
      end
      where ligne.commande_id = p_commande_id
        and ligne.code = btrim(v_ligne ->> 'code');
      if not found then
        raise exception using errcode = '22023', message = 'Ligne de commande introuvable';
      end if;
    end if;
  end loop;
  update public.commandes_vente set paiement = p_paiement where id = p_commande_id;
  return v_resultat;
end
$function$;

create or replace function public.soumettre_brouillon_avec_paiement(
  p_id uuid, p_version integer, p_photos jsonb, p_paiement text, p_publicite_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_resultat jsonb;
  v_brouillon public.brouillons_vente%rowtype;
  v_commande public.commandes_vente%rowtype;
  v_assignees uuid[];
  v_ligne jsonb;
  v_prix_recu integer;
  v_montant_reel bigint;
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

  if jsonb_typeof(v_brouillon.donnees -> 'lignes') = 'array' then
    for v_ligne in
      select value from jsonb_array_elements(v_brouillon.donnees -> 'lignes')
    loop
      v_prix_recu := 0;
      if v_role in ('GESTIONNAIRE', 'VENDEUR') then
        v_prix_recu := coalesce(
          nullif(v_ligne ->> 'prix_recu_client', '')::integer,
          0
        );
      end if;
      if v_prix_recu < 0 then
        raise exception using errcode = '22023', message = 'Prix de vente invalide';
      end if;
      update public.commandes_vente_lignes as ligne
      set prix_recu_client = case
        when v_prix_recu = 0 then ligne.prix_unitaire
        else v_prix_recu
      end
      where ligne.commande_id = (v_resultat ->> 'id')::uuid
        and ligne.code = btrim(v_ligne ->> 'code');
    end loop;
  end if;

  update public.commandes_vente
  set paiement = p_paiement, publicite_id = p_publicite_id
  where id = (v_resultat ->> 'id')::uuid;
  if v_assignees is not null then
    update public.brouillons_vente set donnees = v_brouillon.donnees where id = p_id;
    insert into public.commandes_vente_assignees (commande_id, employe_id)
    values ((v_resultat ->> 'id')::uuid, v_assignees[1]);
  end if;

  select coalesce(sum(ligne.prix_recu_client::bigint * ligne.quantite), 0)
  into v_montant_reel
  from public.commandes_vente_lignes as ligne
  where ligne.commande_id = (v_resultat ->> 'id')::uuid;
  select * into v_commande
  from public.commandes_vente
  where id = (v_resultat ->> 'id')::uuid;
  v_resultat := v_resultat || jsonb_build_object(
    'cree_par', v_commande.cree_par,
    'client', v_commande.client,
    'client_telephone', v_commande.client_telephone,
    'adresse_livraison', v_commande.adresse_livraison,
    'cree_le', v_commande.cree_le,
    'montant_reel_encaisse', v_montant_reel::integer,
    'total_reel_encaisse', (v_montant_reel + v_commande.frais_livraison)::integer
  );
  return v_resultat;
end
$function$;

create or replace function public.get_facture_commande_vente(p_commande_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_facture jsonb;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select jsonb_build_object(
    'commande', jsonb_build_object(
      'id', c.id, 'cree_par', c.cree_par, 'statut', c.statut,
      'reference', c.reference, 'client', c.client,
      'client_telephone', case
        when v_role = 'PROPRIETAIRE'
          or (v_role = 'GESTIONNAIRE' and c.contact_gestionnaire_autorise)
        then c.client_telephone end,
      'adresse_livraison', c.adresse_livraison, 'cree_le', c.cree_le,
      'paiement', c.paiement, 'montant_marchandise', c.montant_marchandise,
      'montant_reel_encaisse', coalesce((
        select sum(l.prix_recu_client::bigint * l.quantite)::integer
        from public.commandes_vente_lignes as l
        where l.commande_id = c.id
      ), 0),
      'frais_livraison', c.frais_livraison, 'total', c.total,
      'total_reel_encaisse', coalesce((
        select sum(l.prix_recu_client::bigint * l.quantite)::integer
        from public.commandes_vente_lignes as l
        where l.commande_id = c.id
      ), 0) + c.frais_livraison
    ),
    'lignes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'produit', l.produit, 'code', l.code, 'quantite', l.quantite,
        'prix_unitaire', l.prix_unitaire, 'total', l.total,
        'prix_recu_client', l.prix_recu_client,
        'total_recu_client', l.prix_recu_client::bigint * l.quantite,
        'image_produit_url', l.image_produit_url
      ) order by l.produit, l.id)
      from public.commandes_vente_lignes as l where l.commande_id = c.id
    ), '[]'::jsonb)
  ) into v_facture
  from public.commandes_vente as c
  where c.id = p_commande_id
    and c.statut in ('A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON', 'LIVREE')
    and app_private.groupe_visible(c.groupe_id)
    and (v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
      or (v_role = 'VENDEUR' and (c.cree_par = v_employe or c.assigne_a = v_employe
        or exists (select 1 from public.commandes_vente_assignees as a
          where a.commande_id = c.id and a.employe_id = v_employe))));
  if v_facture is null then
    raise exception using errcode = '42501', message = 'Commande inaccessible ou reçu indisponible';
  end if;
  return v_facture;
end
$function$;

revoke all on function public.get_facture_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.get_facture_commande_vente(uuid)
  to authenticated;