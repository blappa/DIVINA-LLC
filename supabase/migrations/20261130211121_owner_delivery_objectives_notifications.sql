create unique index if not exists articles_code_unique_idx
  on public.articles (code);

create or replace function public.creer_article(
  p_code text,
  p_description text,
  p_prix_achat integer,
  p_fournisseur text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_article public.articles%rowtype;
  v_fournisseur public.fournisseurs%rowtype;
  v_chiffres text;
  v_code text;
  v_somme integer;
  v_index integer;
  v_tentative integer;
  v_reussi boolean := false;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if nullif(btrim(p_description), '') is null
    or nullif(btrim(p_fournisseur), '') is null then
    raise exception using errcode = '22023',
      message = 'Description et fournisseur obligatoires';
  end if;
  if p_prix_achat is null or p_prix_achat < 0 then
    raise exception using errcode = '22023', message = 'Prix d’achat invalide';
  end if;

  select f.* into v_fournisseur
  from public.fournisseurs as f
  where f.nom = btrim(p_fournisseur) and f.actif is true
  for update;
  if v_fournisseur.id is null then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;

  if nullif(btrim(p_code), '') is not null then
    insert into public.articles (
      code, nom, categorie, prix_achat, prix_vente, quantite, actif, updated_at
    )
    values (
      btrim(p_code), btrim(p_description), 'Divers', p_prix_achat, 0, 0, true, now()
    )
    returning * into v_article;
  else
    for v_tentative in 1..20 loop
      v_chiffres := lpad(
        floor(random() * 1000000000000)::bigint::text,
        12,
        '0'
      );
      v_somme := 0;
      for v_index in 1..12 loop
        v_somme := v_somme
          + substring(v_chiffres from v_index for 1)::integer
            * case when v_index % 2 = 0 then 3 else 1 end;
      end loop;
      v_code := v_chiffres || ((10 - v_somme % 10) % 10)::text;

      begin
        insert into public.articles (
          code, nom, categorie, prix_achat, prix_vente, quantite, actif, updated_at
        )
        values (
          v_code, btrim(p_description), 'Divers', p_prix_achat, 0, 0, true, now()
        )
        returning * into v_article;
        v_reussi := true;
        exit;
      exception when unique_violation then
        null;
      end;
    end loop;

    if not v_reussi then
      raise exception using errcode = '23505',
        message = 'Impossible de générer un code-barres unique';
    end if;
  end if;

  update public.fournisseurs
  set produits = array_append(produits, v_article.nom)
  where id = v_fournisseur.id
    and not (v_article.nom = any(produits));

  return jsonb_build_object(
    'code', v_article.code,
    'nom', v_article.nom,
    'categorie', v_article.categorie,
    'prix_achat', v_article.prix_achat,
    'prix_vente', v_article.prix_vente,
    'quantite', v_article.quantite
  );
end
$function$;

revoke all on function public.creer_article(text, text, integer, text)
  from public, anon, authenticated;
grant execute on function public.creer_article(text, text, integer, text)
  to authenticated;

alter table public.commandes_vente
  add column if not exists montant_marchandise integer not null default 0
    check (montant_marchandise >= 0),
  add column if not exists frais_livraison integer not null default 0
    check (frais_livraison >= 0),
  add column if not exists livreur_id uuid references public.employes (id)
    on delete set null;

alter table public.commandes_vente_lignes
  add column if not exists quantite_confirmee integer not null default 0
    check (quantite_confirmee >= 0);

alter table public.ventes
  add column if not exists commande_vente_id uuid
    references public.commandes_vente (id) on delete set null;

create index if not exists commandes_vente_livreur_date_idx
  on public.commandes_vente (livreur_id, livree_le desc)
  where statut = 'LIVREE';

create index if not exists ventes_commande_vente_idx
  on public.ventes (commande_vente_id)
  where commande_vente_id is not null;

alter table public.notifications_objectif
  add column if not exists periode date not null default current_date;

create unique index if not exists notifications_objectif_periode_unique_idx
  on public.notifications_objectif (objectif_id, type, periode);

create table if not exists public.notifications_employes (
  id uuid primary key default gen_random_uuid(),
  employe_id uuid not null references public.employes (id) on delete cascade,
  article_id uuid not null references public.articles (id) on delete cascade,
  produit text not null,
  ancien_code text not null,
  nouveau_code text not null,
  message text not null,
  created_at timestamptz not null default now(),
  notifie_le timestamptz,
  lue_le timestamptz
);

create index if not exists notifications_employes_unread_idx
  on public.notifications_employes (employe_id, created_at desc)
  where lue_le is null;

alter table public.notifications_employes enable row level security;
revoke all on public.notifications_employes from public, anon, authenticated;
grant select on public.notifications_employes to authenticated;

drop policy if exists notifications_employes_read_self
  on public.notifications_employes;
create policy notifications_employes_read_self
  on public.notifications_employes for select to authenticated
  using (employe_id = public.current_employe_id());

create or replace function public.regenerer_code_barres_article(
  p_code_actuel text
)
returns text
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_article public.articles%rowtype;
  v_chiffres text;
  v_code text;
  v_somme integer;
  v_reussi boolean := false;
  v_tentative integer;
  v_index integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;

  select a.* into v_article
  from public.articles as a
  where a.code = btrim(p_code_actuel) and a.actif is true
  for update;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;

  for v_tentative in 1..10 loop
    v_chiffres := lpad(
      floor(random() * 1000000000000)::bigint::text,
      12,
      '0'
    );
    v_somme := 0;
    for v_index in 1..12 loop
      v_somme := v_somme
        + substring(v_chiffres from v_index for 1)::integer
          * case when v_index % 2 = 0 then 3 else 1 end;
    end loop;
    v_code := v_chiffres || ((10 - v_somme % 10) % 10)::text;
    if v_code = v_article.code then
      continue;
    end if;

    begin
      update public.articles
      set code = v_code, updated_at = now()
      where id = v_article.id;
      v_reussi := true;
      exit;
    exception when unique_violation then
      null;
    end;
  end loop;

  if not v_reussi then
    raise exception using errcode = '23505',
      message = 'Impossible de générer un code-barres unique';
  end if;

  update public.commandes_fournisseurs_lignes as l
  set code = v_code
  from public.commandes_fournisseurs as c
  where l.commande_id = c.id
    and l.article_id = v_article.id
    and c.statut in ('EN_ATTENTE', 'PARTIELLE');

  insert into public.notifications_employes (
    employe_id, article_id, produit, ancien_code, nouveau_code, message
  )
  select
    e.id,
    v_article.id,
    v_article.nom,
    v_article.code,
    v_code,
    format(
      'Le code-barres de %s a changé. Imprimez et collez l’étiquette %s.',
      v_article.nom,
      v_code
    )
  from public.employes as e
  where e.actif is true and e.role in ('GESTIONNAIRE', 'VENDEUR');

  return v_code;
end
$function$;

create or replace function public.marquer_notification_employe(
  p_notification_id uuid,
  p_lue boolean default false
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_id() is null
    or public.current_employe_role() not in ('GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  update public.notifications_employes
  set notifie_le = case when p_lue then notifie_le else now() end,
      lue_le = case when p_lue then now() else lue_le end
  where id = p_notification_id
    and employe_id = public.current_employe_id();
end
$function$;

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
  v_commande public.commandes_vente%rowtype;
  v_article public.articles%rowtype;
  v_ligne jsonb;
  v_code text;
  v_quantite integer;
  v_marchandise bigint := 0;
  v_nb_codes integer;
  v_nb_articles integer;
  v_nb_assignees integer;
  v_reference text;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if nullif(btrim(p_client), '') is null
    or nullif(btrim(p_adresse_livraison), '') is null
    or p_frais_livraison is null
    or p_frais_livraison < 0
    or coalesce(array_length(p_assignees, 1), 0) = 0 then
    raise exception using errcode = '22023', message = 'Informations de commande invalides';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'La liste des articles est invalide';
  end if;
  if jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'La commande doit contenir un article';
  end if;

  select count(distinct btrim(value ->> 'code'))
  into v_nb_codes
  from jsonb_array_elements(p_lignes);
  if v_nb_codes <> jsonb_array_length(p_lignes) then
    raise exception using errcode = '22023',
      message = 'Un article ne peut apparaître qu’une fois dans la commande';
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
    btrim(p_adresse_livraison), 'EN_ATTENTE', p_assignees[1], 0, 0,
    p_frais_livraison
  )
  returning * into v_commande;

  insert into public.commandes_vente_assignees (commande_id, employe_id)
  select v_commande.id, assigned.id
  from (
    select distinct unnest(p_assignees) as id
  ) as assigned;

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

    v_marchandise := v_marchandise + v_article.prix_vente::bigint * v_quantite;
    if v_marchandise > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de commande trop élevé';
    end if;

    insert into public.commandes_vente_lignes (
      commande_id, article_id, code, produit, quantite, prix_unitaire, total
    )
    values (
      v_commande.id, v_article.id, v_article.code, v_article.nom,
      v_quantite, v_article.prix_vente,
      (v_article.prix_vente::bigint * v_quantite)::integer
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

  return jsonb_build_object(
    'id', v_commande.id,
    'reference', v_commande.reference,
    'montant_marchandise', v_commande.montant_marchandise,
    'frais_livraison', v_commande.frais_livraison,
    'total', v_commande.total
  );
end
$function$;

create or replace function public.scanner_commande_vente(
  p_commande_id uuid,
  p_code text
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
  v_article public.articles%rowtype;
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
    or not exists (
      select 1
      from public.commandes_vente_assignees as a
      where a.commande_id = p_commande_id
        and a.employe_id = v_employe_id
    ) then
    raise exception using errcode = '42501', message = 'Commande non affectée';
  end if;
  if v_commande.statut not in ('EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000', message = 'Commande déjà clôturée';
  end if;

  select a.* into v_article
  from public.articles as a
  where a.code = btrim(p_code) and a.actif is true;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Code-barres introuvable';
  end if;

  select l.* into v_ligne
  from public.commandes_vente_lignes as l
  where l.commande_id = p_commande_id
    and l.article_id = v_article.id
    and l.quantite_confirmee < l.quantite
  for update;
  if v_ligne.id is null then
    raise exception using errcode = '22023',
      message = 'Article absent de la commande ou quantité déjà atteinte';
  end if;

  update public.commandes_vente_lignes
  set quantite_confirmee = quantite_confirmee + 1
  where id = v_ligne.id
  returning * into v_ligne;

  update public.commandes_vente
  set statut = 'EN_LIVRAISON',
      prise_en_charge_le = coalesce(prise_en_charge_le, now()),
      updated_at = now()
  where id = p_commande_id;

  return jsonb_build_object(
    'produit', v_ligne.produit,
    'quantite_confirmee', v_ligne.quantite_confirmee,
    'quantite', v_ligne.quantite
  );
end
$function$;

create or replace function public.confirmer_livraison_commande_vente(
  p_commande_id uuid,
  p_paiement text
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
  v_article public.articles%rowtype;
  v_client_marqueur text;
  v_nb_ventes integer;
begin
  if public.current_employe_role() not in ('GESTIONNAIRE', 'VENDEUR')
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_paiement not in ('ESPECES', 'MOMO', 'ORANGE_MONEY') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null
    or not exists (
      select 1
      from public.commandes_vente_assignees as a
      where a.commande_id = p_commande_id
        and a.employe_id = v_employe_id
    ) then
    raise exception using errcode = '42501', message = 'Commande non affectée';
  end if;
  if v_commande.statut not in ('EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000', message = 'Commande déjà clôturée';
  end if;
  if not exists (
    select 1 from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
  ) or exists (
    select 1 from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
      and l.quantite_confirmee <> l.quantite
  ) then
    raise exception using errcode = '22023',
      message = 'Scannez tous les articles avant de confirmer la livraison';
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
    select a.* into v_article
    from public.articles as a
    where a.id = v_ligne.article_id and a.actif is true;
    if v_article.id is null or v_article.quantite < v_ligne.quantite then
      raise exception using errcode = '22023',
        message = format('Stock insuffisant pour %s', v_ligne.produit);
    end if;

    v_client_marqueur := format(
      '__commande_vente_%s_%s__',
      v_commande.id,
      v_ligne.id
    );
    perform public.enregistrer_vente(
      v_article.code,
      v_ligne.quantite,
      v_client_marqueur
    );

    update public.ventes
    set client = v_commande.client,
        client_telephone = v_commande.client_telephone,
        mode_paiement = p_paiement,
        total = v_ligne.total,
        commande_vente_id = v_commande.id
    where vendeuse_id = v_employe_id
      and client = v_client_marqueur;
    get diagnostics v_nb_ventes = row_count;
    if v_nb_ventes <> 1 then
      raise exception using errcode = 'P0001',
        message = 'Impossible de relier la vente à la commande';
    end if;
  end loop;

  update public.commandes_vente
  set statut = 'LIVREE',
      paiement = p_paiement,
      livreur_id = v_employe_id,
      livree_le = now(),
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  return jsonb_build_object(
    'id', v_commande.id,
    'reference', v_commande.reference,
    'statut', v_commande.statut,
    'total', v_commande.total,
    'livreur_id', v_employe_id
  );
end
$function$;

create or replace function public.creer_objectif_ca(
  p_montant_cible integer,
  p_debut date,
  p_fin date,
  p_frequence text,
  p_suivre boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_objectif public.objectifs_ca%rowtype;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_montant_cible is null or p_montant_cible <= 0
    or p_debut is null or p_fin is null or p_fin < p_debut
    or p_frequence not in ('QUOTIDIENNE', 'HEBDOMADAIRE') then
    raise exception using errcode = '22023', message = 'Objectif invalide';
  end if;

  update public.objectifs_ca
  set statut = 'ANNULE'
  where statut = 'ACTIF';

  insert into public.objectifs_ca (
    cree_par, montant_cible, debut, fin, frequence_notification, suivre
  )
  values (
    public.current_employe_id(), p_montant_cible, p_debut, p_fin,
    p_frequence, coalesce(p_suivre, true)
  )
  returning * into v_objectif;

  return to_jsonb(v_objectif);
end
$function$;

create or replace function public.enregistrer_notification_objectif(
  p_objectif_id uuid,
  p_type text,
  p_message text,
  p_periode date
)
returns boolean
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_objectif public.objectifs_ca%rowtype;
  v_inseree integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_type not in ('RETARD', 'BON_RYTHME', '90_POURCENT', 'ATTEINT', 'BILAN')
    or nullif(btrim(p_message), '') is null
    or p_periode is null then
    raise exception using errcode = '22023', message = 'Notification invalide';
  end if;

  select o.* into v_objectif
  from public.objectifs_ca as o
  where o.id = p_objectif_id
  for update;
  if v_objectif.id is null then
    raise exception using errcode = 'P0002', message = 'Objectif introuvable';
  end if;

  insert into public.notifications_objectif (
    objectif_id, type, message, periode
  )
  values (p_objectif_id, p_type, btrim(p_message), p_periode)
  on conflict (objectif_id, type, periode) do nothing;
  get diagnostics v_inseree = row_count;

  if p_type = 'BILAN' and current_date >= v_objectif.fin then
    update public.objectifs_ca
    set statut = 'TERMINE'
    where id = p_objectif_id and statut = 'ACTIF';
  end if;
  return v_inseree = 1;
end
$function$;

revoke all on function public.regenerer_code_barres_article(text)
  from public, anon;
revoke all on function public.marquer_notification_employe(uuid, boolean)
  from public, anon;
revoke all on function public.creer_commande_vente(
  text, text, text, integer, jsonb, uuid[]
) from public, anon;
revoke all on function public.scanner_commande_vente(uuid, text)
  from public, anon;
revoke all on function public.confirmer_livraison_commande_vente(uuid, text)
  from public, anon;
revoke all on function public.creer_objectif_ca(
  integer, date, date, text, boolean
) from public, anon;
revoke all on function public.enregistrer_notification_objectif(
  uuid, text, text, date
) from public, anon;

grant execute on function public.regenerer_code_barres_article(text)
  to authenticated;
grant execute on function public.marquer_notification_employe(uuid, boolean)
  to authenticated;
grant execute on function public.creer_commande_vente(
  text, text, text, integer, jsonb, uuid[]
) to authenticated;
grant execute on function public.scanner_commande_vente(uuid, text)
  to authenticated;
grant execute on function public.confirmer_livraison_commande_vente(uuid, text)
  to authenticated;
grant execute on function public.creer_objectif_ca(
  integer, date, date, text, boolean
) to authenticated;
grant execute on function public.enregistrer_notification_objectif(
  uuid, text, text, date
) to authenticated;