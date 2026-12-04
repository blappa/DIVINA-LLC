create schema if not exists app_private;
revoke all on schema app_private from public, anon, authenticated;

create or replace function app_private.creer_commande_vente_pour_employe(
  p_createur uuid,
  p_client text,
  p_client_telephone text,
  p_adresse_livraison text,
  p_frais_livraison integer,
  p_lignes jsonb,
  p_assignees uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := p_createur;
  v_role text := (select e.role from public.employes as e where e.id = p_createur and e.actif is true);
  v_commande public.commandes_vente%rowtype;
  v_article public.articles%rowtype;
  v_ligne jsonb;
  v_code text;
  v_quantite integer;
  v_prix integer;
  v_marchandise bigint := 0;
  v_nb_codes integer;
  v_nb_articles integer;
  v_nb_assignees integer;
  v_reference text;
begin
  if v_role is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if nullif(btrim(p_client), '') is null
    or nullif(btrim(p_adresse_livraison), '') is null
    or p_frais_livraison is null or p_frais_livraison < 0 then
    raise exception using errcode = '22023', message = 'Informations de commande invalides';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023',
      message = 'La liste des articles est invalide';
  end if;
  if jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023',
      message = 'La commande doit contenir au moins un article';
  end if;
  if v_role = 'PROPRIETAIRE' then
    if coalesce(array_length(p_assignees, 1), 0) = 0 then
      raise exception using errcode = '22023',
        message = 'Affectez la livraison à un gestionnaire ou vendeur';
    end if;
  elsif coalesce(array_length(p_assignees, 1), 0) <> 0 then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut affecter une livraison';
  end if;

  select count(distinct btrim(value ->> 'code'))
  into v_nb_codes
  from jsonb_array_elements(p_lignes);
  if v_nb_codes <> jsonb_array_length(p_lignes) then
    raise exception using errcode = '22023',
      message = 'Un article ne peut apparaître qu’une fois dans la commande';
  end if;

  if v_role = 'PROPRIETAIRE' then
    select count(*)
    into v_nb_assignees
    from (
      select distinct assigned.id
      from unnest(p_assignees) as assigned(id)
      join public.employes as e on e.id = assigned.id
      where e.actif is true and e.role in ('GESTIONNAIRE', 'VENDEUR')
    ) as valid_assignees;
    if v_nb_assignees <> (
      select count(distinct assigned.id)
      from unnest(p_assignees) as assigned(id)
    ) then
      raise exception using errcode = '22023',
        message = 'Affectez uniquement des gestionnaires ou vendeurs actifs';
    end if;
  end if;

  select count(*)
  into v_nb_articles
  from public.articles as a
  where a.actif is true
    and a.code in (
      select btrim(value ->> 'code')
      from jsonb_array_elements(p_lignes)
    );
  if v_nb_articles <> v_nb_codes then
    raise exception using errcode = 'P0002',
      message = 'Un ou plusieurs articles sont introuvables';
  end if;

  perform a.id
  from public.articles as a
  where a.actif is true
    and a.code in (
      select btrim(value ->> 'code')
      from jsonb_array_elements(p_lignes)
    )
  order by a.id
  for update of a;

  v_reference := 'CV-' || to_char(now(), 'YYMMDD') || '-'
    || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));
  insert into public.commandes_vente (
    reference, cree_par, client, client_telephone, adresse_livraison,
    statut, assigne_a, total, montant_marchandise, frais_livraison
  )
  values (
    v_reference, v_employe_id, btrim(p_client),
    nullif(btrim(coalesce(p_client_telephone, '')), ''),
    btrim(p_adresse_livraison),
    case when v_role = 'PROPRIETAIRE' then 'EN_ATTENTE' else 'A_VALIDER' end,
    case when v_role = 'PROPRIETAIRE' then p_assignees[1] else null end,
    0, 0, p_frais_livraison
  )
  returning * into v_commande;

  if v_role = 'PROPRIETAIRE' then
    insert into public.commandes_vente_assignees (commande_id, employe_id)
    select v_commande.id, assigned.id
    from (
      select distinct unnest(p_assignees) as id
    ) as assigned;
  end if;

  for v_ligne in select value from jsonb_array_elements(p_lignes)
  loop
    v_code := btrim(v_ligne ->> 'code');
    v_quantite := (v_ligne ->> 'quantite')::integer;
    if v_quantite is null or v_quantite <= 0 then
      raise exception using errcode = '22023', message = 'Quantité invalide';
    end if;

    select a.* into v_article
    from public.articles as a
    where a.code = v_code and a.actif is true;
    if v_article.id is null then
      raise exception using errcode = 'P0002', message = 'Article introuvable';
    end if;

    v_prix := v_article.prix_vente;
    if v_role = 'PROPRIETAIRE'
      and nullif(v_ligne ->> 'prix_unitaire', '') is not null then
      v_prix := (v_ligne ->> 'prix_unitaire')::integer;
    end if;
    if v_prix is null or v_prix < 0 then
      raise exception using errcode = '22023', message = 'Prix de vente invalide';
    end if;
    if v_prix::bigint * v_quantite > 2147483647 then
      raise exception using errcode = '22003',
        message = format('Total trop élevé pour %s', v_article.nom);
    end if;

    v_marchandise := v_marchandise + v_prix::bigint * v_quantite;
    if v_marchandise > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de commande trop élevé';
    end if;

    insert into public.commandes_vente_lignes (
      commande_id, article_id, code, produit, quantite, prix_unitaire, total,
      image_produit_url
    )
    values (
      v_commande.id, v_article.id, v_article.code, v_article.nom,
      v_quantite, v_prix, (v_prix::bigint * v_quantite)::integer,
      v_article.image_url
    );
  end loop;

  if v_marchandise + p_frais_livraison::bigint > 2147483647 then
    raise exception using errcode = '22003', message = 'Total de commande trop élevé';
  end if;

  update public.commandes_vente
  set montant_marchandise = v_marchandise::integer,
      total = v_marchandise::integer + p_frais_livraison,
      updated_at = now()
  where id = v_commande.id
  returning * into v_commande;

  if v_role = 'PROPRIETAIRE' then
    insert into public.notifications_commandes_vente (
      employe_id, commande_vente_id, type, message
    )
    select e.id, v_commande.id, 'COMMANDE_A_LIVRER',
      format('La commande %s est prête à être livrée.', v_commande.reference)
    from public.employes as e
    where e.actif is true
      and e.id in (
        select distinct assigned.id from unnest(p_assignees) as assigned(id)
      );
  else
    insert into public.notifications_commandes_vente (
      employe_id, commande_vente_id, type, message
    )
    select e.id, v_commande.id, 'COMMANDE_A_VALIDER',
      format('La commande %s attend la validation du propriétaire.', v_commande.reference)
    from public.employes as e
    where e.actif is true and e.role = 'PROPRIETAIRE';
  end if;

  return jsonb_build_object(
    'id', v_commande.id,
    'reference', v_commande.reference,
    'statut', v_commande.statut,
    'montant_marchandise', v_commande.montant_marchandise,
    'frais_livraison', v_commande.frais_livraison,
    'total', v_commande.total
  );
end
$function$;

revoke all on function app_private.creer_commande_vente_pour_employe(
  uuid, text, text, text, integer, jsonb, uuid[]
) from public, anon, authenticated;

create or replace function public.creer_commande_vente(
  p_client text,
  p_client_telephone text,
  p_adresse_livraison text,
  p_frais_livraison integer,
  p_lignes jsonb,
  p_assignees uuid[]
)
returns jsonb
language sql
security definer
set search_path = public, pg_temp
as $function$
  select app_private.creer_commande_vente_pour_employe(
    public.current_employe_id(), p_client, p_client_telephone,
    p_adresse_livraison, p_frais_livraison, p_lignes, p_assignees
  )
$function$;

create table public.brouillons_vente (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique,
  cree_par uuid not null references public.employes(id),
  role_creation text not null check (
    role_creation in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
  ),
  donnees jsonb not null default '{}'::jsonb,
  version integer not null default 1,
  commande_id uuid unique references public.commandes_vente(id),
  cree_le timestamptz not null default now(),
  modifie_le timestamptz not null default now()
);

create index brouillons_vente_createur_idx
  on public.brouillons_vente (cree_par, modifie_le desc)
  where commande_id is null;

alter table public.brouillons_vente enable row level security;
revoke all on public.brouillons_vente from public, anon, authenticated;
grant select on public.brouillons_vente to authenticated;

create policy brouillons_vente_lecture on public.brouillons_vente
  for select to authenticated
  using (
    (select public.current_employe_role()) in ('PROPRIETAIRE', 'GESTIONNAIRE')
    or (
      (select public.current_employe_role()) = 'VENDEUR'
      and cree_par = (select public.current_employe_id())
    )
  );

alter table public.commandes_vente_lignes
  add column if not exists photo_proposition_url text,
  add column if not exists photo_selection_client_url text;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'brouillons-vente', 'brouillons-vente', false, 5242880, array['image/jpeg']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

create policy brouillons_vente_photos_lecture on storage.objects
  for select to authenticated
  using (
    bucket_id = 'brouillons-vente'
    and (
      exists (
        select 1 from public.brouillons_vente as b
        where b.id::text = (storage.foldername(storage.objects.name))[1]
      )
      or exists (
        select 1 from public.commandes_vente_lignes as l
        where l.photo_proposition_url = storage.objects.name
          or l.photo_selection_client_url = storage.objects.name
      )
    )
  );

create policy brouillons_vente_photos_ajout on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'brouillons-vente'
    and name ~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,100}[.]jpg$'
    and exists (
      select 1 from public.brouillons_vente as b
      where b.id::text = (storage.foldername(storage.objects.name))[1]
        and b.commande_id is null
    )
  );

create function app_private.verifier_photos_brouillon(p_id uuid, p_donnees jsonb)
returns void
language plpgsql
set search_path = ''
as $function$
declare
  v_ligne jsonb;
  v_cle text;
  v_chemin text;
  v_chemins text[] := '{}'::text[];
  v_selection_confirmee boolean;
begin
  if p_donnees ? 'selection_client_confirmee'
    and jsonb_typeof(p_donnees -> 'selection_client_confirmee') <> 'boolean' then
    raise exception using errcode = '22023', message = 'Confirmation invalide';
  end if;
  v_selection_confirmee := coalesce(
    (p_donnees ->> 'selection_client_confirmee')::boolean, false
  );
  if v_selection_confirmee and jsonb_array_length(p_donnees -> 'lignes') = 0 then
    raise exception using errcode = '22023', message = 'La sélection est vide';
  end if;
  for v_ligne in select value from jsonb_array_elements(p_donnees -> 'lignes')
  loop
    if jsonb_typeof(v_ligne) is distinct from 'object' then
      raise exception using errcode = '22023', message = 'Article invalide';
    end if;
    foreach v_cle in array array['photo_proposition', 'photo_selection_client']
    loop
      if v_ligne ? v_cle and jsonb_typeof(v_ligne -> v_cle) <> 'string' then
        raise exception using errcode = '22023', message = 'Photo invalide';
      end if;
      v_chemin := v_ligne ->> v_cle;
      if v_chemin is null then
        if v_selection_confirmee then
          raise exception using errcode = '22023',
            message = 'Chaque article confirmé doit avoir ses deux photos';
        end if;
        continue;
      end if;
      if v_chemin !~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,100}[.]jpg$'
        or split_part(v_chemin, '/', 1) <> p_id::text
        or v_chemin = any(v_chemins)
        or not exists (
          select 1 from storage.objects as o
          where o.bucket_id = 'brouillons-vente' and o.name = v_chemin
        ) then
        raise exception using errcode = '22023',
          message = 'Photo du brouillon introuvable ou invalide';
      end if;
      v_chemins := array_append(v_chemins, v_chemin);
    end loop;
  end loop;
end
$function$;

revoke all on function app_private.verifier_photos_brouillon(uuid, jsonb)
  from public, anon, authenticated;

create function public.sauver_brouillon_vente(
  p_id uuid,
  p_version integer,
  p_donnees jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_brouillon public.brouillons_vente%rowtype;
  v_ligne jsonb;
  v_ancienne_ligne jsonb;
  v_prix integer;
begin
  if v_employe is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if jsonb_typeof(p_donnees) is distinct from 'object'
    or jsonb_typeof(p_donnees -> 'lignes') is distinct from 'array'
    or jsonb_array_length(p_donnees -> 'lignes') > 500
    or octet_length(p_donnees::text) > 262144 then
    raise exception using errcode = '22023', message = 'Brouillon invalide';
  end if;

  if p_id is null then
    insert into public.brouillons_vente (
      reference, cree_par, role_creation, donnees
    )
    values (
      'BR-' || to_char(now(), 'YYMMDD') || '-'
        || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 8)),
      v_employe, v_role, p_donnees
    )
    returning * into v_brouillon;
  else
    select * into v_brouillon
    from public.brouillons_vente
    where id = p_id
    for update;
    if v_brouillon.id is null
      or (v_role = 'VENDEUR' and v_brouillon.cree_par <> v_employe) then
      raise exception using errcode = '42501', message = 'Brouillon inaccessible';
    end if;
    if v_brouillon.commande_id is not null then
      raise exception using errcode = '55000', message = 'Ce brouillon a déjà été soumis';
    end if;
    if p_version is distinct from v_brouillon.version then
      raise exception using errcode = '40001',
        message = 'Le brouillon a été modifié. Actualisez-le avant de continuer';
    end if;
    if v_role <> 'PROPRIETAIRE' and v_brouillon.role_creation = 'PROPRIETAIRE' then
      if p_donnees -> 'assignees' is distinct from v_brouillon.donnees -> 'assignees' then
        raise exception using errcode = '42501',
          message = 'Seul le propriétaire peut modifier les affectations';
      end if;
      for v_ligne in select value from jsonb_array_elements(p_donnees -> 'lignes')
      loop
        select value into v_ancienne_ligne
        from jsonb_array_elements(v_brouillon.donnees -> 'lignes')
        where value ->> 'code' = v_ligne ->> 'code'
        limit 1;
        if v_ancienne_ligne is null then
          select prix_vente into v_prix from public.articles
          where code = v_ligne ->> 'code' and actif is true;
        else
          v_prix := (v_ancienne_ligne ->> 'prix_unitaire')::integer;
        end if;
        if v_prix is null
          or (v_ligne ->> 'prix_unitaire')::integer is distinct from v_prix then
          raise exception using errcode = '42501',
            message = 'Seul le propriétaire peut modifier les prix';
        end if;
      end loop;
    end if;
    update public.brouillons_vente
    set donnees = p_donnees, version = version + 1, modifie_le = now()
    where id = p_id
    returning * into v_brouillon;
  end if;
  perform app_private.verifier_photos_brouillon(v_brouillon.id, p_donnees);
  return to_jsonb(v_brouillon);
end
$function$;

create function public.soumettre_brouillon_vente(p_id uuid, p_version integer)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_brouillon public.brouillons_vente%rowtype;
  v_role_createur text;
  v_commande jsonb;
  v_assignees uuid[];
begin
  if v_employe is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_brouillon
  from public.brouillons_vente
  where id = p_id
  for update;
  if v_brouillon.id is null
    or (v_role = 'VENDEUR' and v_brouillon.cree_par <> v_employe) then
    raise exception using errcode = '42501', message = 'Brouillon inaccessible';
  end if;
  if v_brouillon.commande_id is not null then
    raise exception using errcode = '55000', message = 'Ce brouillon a déjà été soumis';
  end if;
  if p_version is distinct from v_brouillon.version then
    raise exception using errcode = '40001',
      message = 'Le brouillon a été modifié. Actualisez-le avant de continuer';
  end if;
  select role into v_role_createur from public.employes
  where id = v_brouillon.cree_par and actif is true;
  if v_role_createur is distinct from v_brouillon.role_creation then
    raise exception using errcode = '55000',
      message = 'Le créateur est inactif ou son rôle a changé';
  end if;
  if v_brouillon.donnees ->> 'selection_client_confirmee' is distinct from 'true' then
    raise exception using errcode = '22023',
      message = 'Importez et confirmez la sélection du client avant de soumettre';
  end if;
  perform app_private.verifier_photos_brouillon(v_brouillon.id, v_brouillon.donnees);
  select coalesce(array_agg(value::uuid), '{}'::uuid[]) into v_assignees
  from jsonb_array_elements_text(coalesce(v_brouillon.donnees -> 'assignees', '[]'::jsonb));
  v_commande := app_private.creer_commande_vente_pour_employe(
    v_brouillon.cree_par,
    v_brouillon.donnees ->> 'client',
    v_brouillon.donnees ->> 'telephone',
    v_brouillon.donnees ->> 'adresse',
    (v_brouillon.donnees ->> 'frais_livraison')::integer,
    v_brouillon.donnees -> 'lignes',
    v_assignees
  );
  update public.commandes_vente_lignes as l
  set photo_proposition_url = line.value ->> 'photo_proposition',
      photo_selection_client_url = line.value ->> 'photo_selection_client'
  from jsonb_array_elements(v_brouillon.donnees -> 'lignes') as line(value)
  where l.commande_id = (v_commande ->> 'id')::uuid
    and l.code = btrim(line.value ->> 'code');
  update public.brouillons_vente
  set commande_id = (v_commande ->> 'id')::uuid,
      version = version + 1,
      modifie_le = now()
  where id = p_id;
  return v_commande;
end
$function$;

revoke all on function public.sauver_brouillon_vente(uuid, integer, jsonb)
  from public, anon, authenticated;
revoke all on function public.soumettre_brouillon_vente(uuid, integer)
  from public, anon, authenticated;
grant execute on function public.sauver_brouillon_vente(uuid, integer, jsonb)
  to authenticated;
grant execute on function public.soumettre_brouillon_vente(uuid, integer)
  to authenticated;
