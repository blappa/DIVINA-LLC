alter table public.articles
  add column if not exists image_url text;

alter table public.commandes_vente
  drop constraint if exists commandes_vente_statut_check,
  add constraint commandes_vente_statut_check check (
    statut in (
      'A_VALIDER',
      'EN_ATTENTE',
      'EN_LIVRAISON',
      'LIVREE',
      'RETOUR_DEMANDE',
      'IMPRESSION_CODE_BARRE',
      'ANNULEE'
    )
  ),
  add column if not exists motif_retour text,
  add column if not exists annulee_le timestamptz;

alter table public.commandes_vente_lignes
  add column if not exists image_produit_url text,
  add column if not exists photo_retour_url text;

alter table public.ventes
  add column if not exists annulee_le timestamptz;

drop function if exists public.get_articles();
create function public.get_articles()
returns table (
  code text,
  nom text,
  prix_vente integer,
  quantite integer,
  categorie text,
  prix_achat integer,
  image_url text
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select
    a.code,
    a.nom,
    a.prix_vente,
    a.quantite,
    a.categorie,
    case
      when public.current_employe_role() = 'PROPRIETAIRE' then a.prix_achat
      else null
    end,
    a.image_url
  from public.articles as a
  where public.current_employe_role() is not null
    and a.actif is true
  order by a.code
$function$;
revoke all on function public.get_articles() from public, anon, authenticated;
grant execute on function public.get_articles() to authenticated;

create or replace function public.modifier_article(
  p_code text,
  p_nom text,
  p_prix_achat integer,
  p_prix_vente integer,
  p_image_url text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_article public.articles%rowtype;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if nullif(btrim(p_nom), '') is null
    or p_prix_achat is null or p_prix_achat < 0
    or p_prix_vente is null or p_prix_vente < 0 then
    raise exception using errcode = '22023', message = 'Informations article invalides';
  end if;

  update public.articles
  set nom = btrim(p_nom),
      prix_achat = p_prix_achat,
      prix_vente = p_prix_vente,
      image_url = nullif(btrim(coalesce(p_image_url, '')), ''),
      updated_at = now()
  where code = btrim(p_code) and actif is true
  returning * into v_article;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;

  return jsonb_build_object(
    'code', v_article.code,
    'nom', v_article.nom,
    'prix_vente', v_article.prix_vente,
    'quantite', v_article.quantite,
    'categorie', v_article.categorie,
    'prix_achat', v_article.prix_achat,
    'image_url', v_article.image_url
  );
end
$function$;
revoke all on function public.modifier_article(text, text, integer, integer, text)
  from public, anon, authenticated;
grant execute on function public.modifier_article(text, text, integer, integer, text)
  to authenticated;

create table if not exists public.notifications_commandes_vente (
  id uuid primary key default gen_random_uuid(),
  employe_id uuid not null references public.employes (id) on delete cascade,
  commande_vente_id uuid not null references public.commandes_vente (id)
    on delete cascade,
  type text not null,
  message text not null,
  created_at timestamptz not null default now(),
  notifie_le timestamptz,
  constraint notifications_commandes_vente_type_check check (
    type in (
      'COMMANDE_A_LIVRER',
      'COMMANDE_A_VALIDER',
      'RETOUR_A_VALIDER',
      'RETOUR_AUTORISE',
      'RETOUR_REFUSE',
      'RETOUR_TERMINE'
    )
  ),
  unique (employe_id, commande_vente_id, type)
);

create index if not exists notifications_commandes_vente_unread_idx
  on public.notifications_commandes_vente (employe_id, created_at desc)
  where notifie_le is null;

alter table public.notifications_commandes_vente enable row level security;
revoke all on public.notifications_commandes_vente from public, anon, authenticated;
grant select on public.notifications_commandes_vente to authenticated;

drop policy if exists notifications_commandes_vente_read_self
  on public.notifications_commandes_vente;
create policy notifications_commandes_vente_read_self
  on public.notifications_commandes_vente for select to authenticated
  using (employe_id = public.current_employe_id());

create or replace function public.creer_commande_vente(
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
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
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
  if v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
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

create or replace function public.valider_commande_vente(
  p_commande_id uuid,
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
  v_commande public.commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_prix integer;
  v_total bigint := 0;
  v_nb_assignees integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_frais_livraison is null or p_frais_livraison < 0
    or coalesce(array_length(p_assignees, 1), 0) = 0 then
    raise exception using errcode = '22023', message = 'Informations de validation invalides';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Liste des prix invalide';
  end if;
  if jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Liste des prix vide';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null or v_commande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000',
      message = 'Cette commande n’attend pas une validation';
  end if;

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

  if jsonb_array_length(p_lignes) <> (
    select count(*) from public.commandes_vente_lignes
    where commande_id = p_commande_id
  ) then
    raise exception using errcode = '22023',
      message = 'Les prix de toutes les lignes doivent être fournis';
  end if;

  for v_ligne in
    select l.* from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
    order by l.id
    for update
  loop
    select (j.value ->> 'prix_unitaire')::integer into v_prix
    from jsonb_array_elements(p_lignes) as j(value)
    where j.value ->> 'id' = v_ligne.id::text;
    if v_prix is null or v_prix < 0 then
      raise exception using errcode = '22023',
        message = format('Prix invalide pour %s', v_ligne.produit);
    end if;
    if v_prix::bigint * v_ligne.quantite > 2147483647 then
      raise exception using errcode = '22003',
        message = format('Total trop élevé pour %s', v_ligne.produit);
    end if;

    update public.commandes_vente_lignes
    set prix_unitaire = v_prix,
        total = (v_prix::bigint * quantite)::integer
    where id = v_ligne.id;
    v_total := v_total + v_prix::bigint * v_ligne.quantite;
  end loop;

  if v_total + p_frais_livraison::bigint > 2147483647 then
    raise exception using errcode = '22003', message = 'Total de commande trop élevé';
  end if;

  insert into public.commandes_vente_assignees (commande_id, employe_id)
  select p_commande_id, assigned.id
  from (
    select distinct unnest(p_assignees) as id
  ) as assigned
  on conflict do nothing;

  update public.commandes_vente
  set statut = 'EN_ATTENTE',
      assigne_a = p_assignees[1],
      montant_marchandise = v_total::integer,
      frais_livraison = p_frais_livraison,
      total = v_total::integer + p_frais_livraison,
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select e.id, v_commande.id, 'COMMANDE_A_LIVRER',
    format('La commande %s est approuvée et prête à être livrée.', v_commande.reference)
  from public.employes as e
  where e.actif is true
    and e.id in (
      select distinct assigned.id from unnest(p_assignees) as assigned(id)
    );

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

create or replace function public.demander_retour_commande_vente(
  p_commande_id uuid,
  p_motif text,
  p_photos jsonb
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_nombre integer;
  v_modifiees integer;
begin
  if v_role not in ('GESTIONNAIRE', 'VENDEUR')
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if nullif(btrim(p_motif), '') is null
    or jsonb_typeof(p_photos) is distinct from 'array' then
    raise exception using errcode = '22023',
      message = 'Motif et photos des articles obligatoires';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null or v_commande.statut <> 'LIVREE'
    or (
      v_role <> 'GESTIONNAIRE'
      and not exists (
        select 1 from public.commandes_vente_assignees as a
        where a.commande_id = p_commande_id
          and a.employe_id = v_employe_id
      )
    ) then
    raise exception using errcode = '42501',
      message = 'Seul un employé affecté peut demander le retour de cette vente livrée';
  end if;

  select count(*) into v_nombre
  from public.commandes_vente_lignes as l
  where l.commande_id = p_commande_id;
  if v_nombre = 0 or jsonb_array_length(p_photos) <> v_nombre then
    raise exception using errcode = '22023',
      message = 'Ajoutez une photo de retour pour chaque article';
  end if;

  update public.commandes_vente_lignes as l
  set photo_retour_url = p.photo
  from (
    select
      (value ->> 'ligne_id')::uuid as ligne_id,
      nullif(btrim(value ->> 'photo'), '') as photo
    from jsonb_array_elements(p_photos)
  ) as p
  where l.id = p.ligne_id
    and l.commande_id = p_commande_id
    and p.photo like format(
      'retours/%s/%s/%%',
      p_commande_id,
      l.id
    );
  get diagnostics v_modifiees = row_count;
  if v_modifiees <> v_nombre
    or exists (
      select 1 from public.commandes_vente_lignes as l
      where l.commande_id = p_commande_id and l.photo_retour_url is null
    ) then
    raise exception using errcode = '22023',
      message = 'Une ou plusieurs photos de retour sont invalides';
  end if;

  update public.commandes_vente
  set statut = 'RETOUR_DEMANDE',
      motif_retour = btrim(p_motif),
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select e.id, v_commande.id, 'RETOUR_A_VALIDER',
    format('La demande de retour %s attend votre validation.', v_commande.reference)
  from public.employes as e
  where e.actif is true and e.role = 'PROPRIETAIRE';
end
$function$;

create or replace function public.decider_retour_commande_vente(
  p_commande_id uuid,
  p_confirmer boolean,
  p_motif_refus text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_statut text;
  v_type text;
  v_message text;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_confirmer is false and nullif(btrim(p_motif_refus), '') is null then
    raise exception using errcode = '22023',
      message = 'Indiquez le motif du refus';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null or v_commande.statut <> 'RETOUR_DEMANDE' then
    raise exception using errcode = '55000',
      message = 'Cette commande n’attend pas une décision de retour';
  end if;

  if p_confirmer then
    v_statut := 'IMPRESSION_CODE_BARRE';
    v_type := 'RETOUR_AUTORISE';
    v_message := format(
      'Retour %s autorisé : imprimez une étiquette par article avant le retour en stock.',
      v_commande.reference
    );
  else
    v_statut := 'LIVREE';
    v_type := 'RETOUR_REFUSE';
    v_message := format(
      'Retour %s refusé : %s',
      v_commande.reference,
      btrim(p_motif_refus)
    );
  end if;

  update public.commandes_vente
  set statut = v_statut,
      motif_retour = case
        when p_confirmer then motif_retour
        else concat_ws(E'\n', motif_retour, 'Refus : ' || btrim(p_motif_refus))
      end,
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select a.employe_id, v_commande.id, v_type, v_message
  from public.commandes_vente_assignees as a
  where a.commande_id = p_commande_id;
  if p_confirmer then
    insert into public.notifications_commandes_vente (
      employe_id, commande_vente_id, type, message
    )
    select e.id, v_commande.id, v_type, v_message
    from public.employes as e
    where e.actif is true and e.role = 'GESTIONNAIRE'
    on conflict do nothing;
  end if;

  return jsonb_build_object(
    'id', v_commande.id,
    'reference', v_commande.reference,
    'statut', v_commande.statut
  );
end
$function$;

create or replace function public.terminer_impression_retour_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_nombre integer;
begin
  if public.current_employe_role() not in ('GESTIONNAIRE', 'VENDEUR')
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null
    or v_commande.statut <> 'IMPRESSION_CODE_BARRE'
    or (
      public.current_employe_role() <> 'GESTIONNAIRE'
      and not exists (
        select 1 from public.commandes_vente_assignees as a
        where a.commande_id = p_commande_id
          and a.employe_id = v_employe_id
      )
    ) then
    raise exception using errcode = '42501',
      message = 'Cette commande ne vous est pas affectée pour impression';
  end if;
  if exists (
    select 1 from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
      and l.photo_retour_url is null
  ) then
    raise exception using errcode = '22023',
      message = 'Une étiquette ou une photo de retour est manquante';
  end if;

  perform a.id
  from public.articles as a
  join public.commandes_vente_lignes as l on l.article_id = a.id
  where l.commande_id = p_commande_id
  order by a.id
  for update of a;

  for v_ligne in
    select l.*
    from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
    order by l.article_id
  loop
    update public.articles
    set quantite = quantite + v_ligne.quantite,
        updated_at = now()
    where id = v_ligne.article_id;
    get diagnostics v_nombre = row_count;
    if v_nombre <> 1 then
      raise exception using errcode = 'P0002', message = 'Article introuvable';
    end if;

    insert into public.mouvements_stock (
      article_id, employe_id, type, variation, reference_type, reference_id, motif
    )
    values (
      v_ligne.article_id, v_employe_id, 'ANNULATION', v_ligne.quantite,
      'RETOUR_COMMANDE_VENTE', p_commande_id,
      format('Retour confirmé après impression des étiquettes : %s', v_commande.reference)
    );
  end loop;

  update public.ventes
  set annulee_le = now()
  where commande_vente_id = p_commande_id and annulee_le is null;

  update public.commandes_vente
  set statut = 'ANNULEE',
      annulee_le = now(),
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select e.id, v_commande.id, 'RETOUR_TERMINE',
    format('La vente %s est annulée et le stock a été réintégré.', v_commande.reference)
  from public.employes as e
  where e.actif is true and e.role in ('PROPRIETAIRE', 'GESTIONNAIRE');

  return jsonb_build_object(
    'id', v_commande.id,
    'reference', v_commande.reference,
    'statut', v_commande.statut
  );
end
$function$;

create or replace function public.marquer_notification_commande_vente(
  p_notification_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  update public.notifications_commandes_vente
  set notifie_le = coalesce(notifie_le, now())
  where id = p_notification_id
    and employe_id = public.current_employe_id();
end
$function$;

revoke all on function public.valider_commande_vente(uuid, integer, jsonb, uuid[])
  from public, anon, authenticated;
revoke all on function public.demander_retour_commande_vente(uuid, text, jsonb)
  from public, anon, authenticated;
revoke all on function public.decider_retour_commande_vente(uuid, boolean, text)
  from public, anon, authenticated;
revoke all on function public.terminer_impression_retour_commande_vente(uuid)
  from public, anon, authenticated;
revoke all on function public.marquer_notification_commande_vente(uuid)
  from public, anon, authenticated;
revoke all on function public.creer_commande_vente(
  text, text, text, integer, jsonb, uuid[]
) from public, anon, authenticated;
grant execute on function public.valider_commande_vente(uuid, integer, jsonb, uuid[])
  to authenticated;
grant execute on function public.demander_retour_commande_vente(uuid, text, jsonb)
  to authenticated;
grant execute on function public.decider_retour_commande_vente(uuid, boolean, text)
  to authenticated;
grant execute on function public.terminer_impression_retour_commande_vente(uuid)
  to authenticated;
grant execute on function public.marquer_notification_commande_vente(uuid)
  to authenticated;
grant execute on function public.creer_commande_vente(
  text, text, text, integer, jsonb, uuid[]
) to authenticated;

drop policy if exists commandes_vente_read_owner_or_assigned
  on public.commandes_vente;
create policy commandes_vente_read_owner_or_assigned
  on public.commandes_vente for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or public.current_employe_role() = 'GESTIONNAIRE'
    or cree_par = public.current_employe_id()
    or assigne_a = public.current_employe_id()
    or exists (
      select 1
      from public.commandes_vente_assignees as a
      where a.commande_id = commandes_vente.id
        and a.employe_id = public.current_employe_id()
    )
  );

drop policy if exists commandes_vente_insert_owner
  on public.commandes_vente;
create policy commandes_vente_insert_owner
  on public.commandes_vente for insert to authenticated
  with check (
    public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    and cree_par = public.current_employe_id()
  );

drop policy if exists commandes_vente_lignes_read_owner_or_assigned
  on public.commandes_vente_lignes;
create policy commandes_vente_lignes_read_owner_or_assigned
  on public.commandes_vente_lignes for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or public.current_employe_role() = 'GESTIONNAIRE'
    or exists (
      select 1
      from public.commandes_vente as c
      where c.id = commandes_vente_lignes.commande_id
        and (
          c.cree_par = public.current_employe_id()
          or c.assigne_a = public.current_employe_id()
          or exists (
            select 1
            from public.commandes_vente_assignees as a
            where a.commande_id = c.id
              and a.employe_id = public.current_employe_id()
          )
        )
    )
  );

insert into storage.buckets (
  id, name, public, file_size_limit, allowed_mime_types
)
values (
  'divina-images',
  'divina-images',
  false,
  5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists divina_images_read_employee on storage.objects;
create policy divina_images_read_employee
  on storage.objects for select to authenticated
  using (
    bucket_id = 'divina-images'
    and public.current_employe_role() in (
      'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'
    )
    and (
      (storage.foldername(name))[1] = 'articles'
      or (
        (storage.foldername(name))[1] = 'retours'
        and exists (
          select 1 from public.commandes_vente as c
          where c.id::text = (storage.foldername(name))[2]
            and (
              public.current_employe_role() = 'PROPRIETAIRE'
              or public.current_employe_role() = 'GESTIONNAIRE'
              or c.cree_par = public.current_employe_id()
              or exists (
                select 1 from public.commandes_vente_assignees as a
                where a.commande_id = c.id
                  and a.employe_id = public.current_employe_id()
              )
            )
        )
      )
    )
  );

drop policy if exists divina_images_insert_employee on storage.objects;
create policy divina_images_insert_employee
  on storage.objects for insert to authenticated
  with check (
    bucket_id = 'divina-images'
    and (
      (
        (storage.foldername(name))[1] = 'articles'
        and public.current_employe_role() = 'PROPRIETAIRE'
      )
      or (
        (storage.foldername(name))[1] = 'retours'
        and public.current_employe_role() in ('GESTIONNAIRE', 'VENDEUR')
        and exists (
          select 1 from public.commandes_vente as c
          where c.id::text = (storage.foldername(name))[2]
            and c.statut = 'LIVREE'
            and (
              public.current_employe_role() = 'GESTIONNAIRE'
              or exists (
                select 1 from public.commandes_vente_assignees as a
                where a.commande_id = c.id
                  and a.employe_id = public.current_employe_id()
              )
            )
        )
      )
    )
  );

drop policy if exists divina_images_delete_employee_upload on storage.objects;
create policy divina_images_delete_employee_upload
  on storage.objects for delete to authenticated
  using (
    bucket_id = 'divina-images'
    and (
      public.current_employe_role() = 'PROPRIETAIRE'
      or (
        (storage.foldername(name))[1] = 'retours'
        and (
          public.current_employe_role() = 'GESTIONNAIRE'
          or exists (
            select 1 from public.commandes_vente as c
            where c.id::text = (storage.foldername(name))[2]
              and (
                c.cree_par = public.current_employe_id()
                or exists (
                  select 1 from public.commandes_vente_assignees as a
                  where a.commande_id = c.id
                    and a.employe_id = public.current_employe_id()
                )
              )
          )
        )
      )
    )
  );