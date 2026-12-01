drop policy if exists articles_manage_owner on public.articles;
drop policy if exists articles_manage_owner_or_manager on public.articles;
create policy articles_manage_owner
  on public.articles for all to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE')
  with check (public.current_employe_role() = 'PROPRIETAIRE');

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
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if nullif(btrim(p_code), '') is null
    or nullif(btrim(p_description), '') is null
    or nullif(btrim(p_fournisseur), '') is null then
    raise exception using errcode = '22023',
      message = 'Code-barres, description et fournisseur obligatoires';
  end if;
  if p_prix_achat is null or p_prix_achat < 0 then
    raise exception using errcode = '22023', message = 'Prix d’achat invalide';
  end if;
  if exists (
    select 1
    from public.articles as a
    where a.code = btrim(p_code)
  ) then
    raise exception using errcode = '23505', message = 'Ce code-barres existe déjà';
  end if;

  select f.* into v_fournisseur
  from public.fournisseurs as f
  where f.nom = btrim(p_fournisseur) and f.actif is true
  for update;
  if v_fournisseur.id is null then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;

  insert into public.articles (
    code, nom, categorie, prix_achat, prix_vente, quantite, actif, updated_at
  )
  values (
    btrim(p_code), btrim(p_description), 'Divers', p_prix_achat, 0, 0, true, now()
  )
  returning * into v_article;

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

create or replace function public.creer_commande_fournisseur(
  p_fournisseur_id uuid,
  p_date_prevue date,
  p_lignes jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_commande_id uuid;
  v_reference text;
  v_total bigint;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if not exists (
    select 1
    from public.fournisseurs as f
    where f.id = p_fournisseur_id and f.actif is true
  ) then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;
  if p_lignes is null or jsonb_typeof(p_lignes) <> 'array' then
    raise exception using errcode = '22023', message = 'Lignes de commande invalides';
  end if;
  if jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Le bon doit contenir un article';
  end if;
  if exists (
    select 1
    from jsonb_to_recordset(p_lignes) as l(
      code text, quantite integer, prix_achat integer
    )
    where nullif(btrim(l.code), '') is null
      or l.quantite is null or l.quantite <= 0
      or l.prix_achat is null or l.prix_achat < 0
  ) then
    raise exception using errcode = '22023', message = 'Ligne de commande invalide';
  end if;
  if exists (
    select btrim(l.code)
    from jsonb_to_recordset(p_lignes) as l(
      code text, quantite integer, prix_achat integer
    )
    group by btrim(l.code)
    having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Un article est répété';
  end if;
  if exists (
    select 1
    from jsonb_to_recordset(p_lignes) as l(
      code text, quantite integer, prix_achat integer
    )
    left join public.articles as a
      on a.code = btrim(l.code) and a.actif is true
    where a.id is null
  ) then
    raise exception using errcode = 'P0002', message = 'Un article est introuvable';
  end if;

  select sum(l.quantite::bigint * l.prix_achat::bigint)
  into v_total
  from jsonb_to_recordset(p_lignes) as l(
    code text, quantite integer, prix_achat integer
  );
  if v_total > 2147483647 then
    raise exception using errcode = '22003', message = 'Total de commande trop élevé';
  end if;

  v_reference := 'CMD-' || to_char(current_date, 'YYMMDD') || '-'
    || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 6));
  insert into public.commandes_fournisseurs (
    reference, fournisseur_id, cree_par, date_prevue, total
  )
  values (
    v_reference, p_fournisseur_id, public.current_employe_id(), p_date_prevue,
    v_total::integer
  )
  returning id into v_commande_id;

  insert into public.commandes_fournisseurs_lignes (
    commande_id, article_id, code, produit, qte_commandee, prix_achat
  )
  select
    v_commande_id, a.id, a.code, a.nom, l.quantite, l.prix_achat
  from jsonb_to_recordset(p_lignes) as l(
    code text, quantite integer, prix_achat integer
  )
  join public.articles as a on a.code = btrim(l.code);

  return jsonb_build_object(
    'id', v_commande_id,
    'reference', v_reference,
    'statut', 'EN_ATTENTE',
    'total', v_total
  );
end
$function$;

create or replace function public.receptionner_ligne_commande(
  p_commande_id uuid,
  p_code text
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_stock integer;
begin
  if v_role is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select c.* into v_commande
  from public.commandes_fournisseurs as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null
    or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002',
      message = 'Commande introuvable ou réception terminée';
  end if;

  select l.* into v_ligne
  from public.commandes_fournisseurs_lignes as l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
  for update;
  if v_ligne.id is null then
    raise exception using errcode = 'P0002',
      message = 'Cet article ne figure pas sur la commande';
  end if;
  if v_ligne.qte_recue >= v_ligne.qte_commandee then
    raise exception using errcode = '22023',
      message = 'La quantité commandée pour cet article est déjà reçue';
  end if;

  update public.commandes_fournisseurs_lignes
  set qte_recue = qte_recue + 1
  where id = v_ligne.id
  returning * into v_ligne;

  update public.articles
  set quantite = quantite + 1, updated_at = now()
  where id = v_ligne.article_id and actif is true
  returning quantite into v_stock;
  if v_stock is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;

  insert into public.mouvements_stock (
    article_id, employe_id, type, variation, reference_type, reference_id, motif
  )
  values (
    v_ligne.article_id, v_employe_id, 'RECEPTION', 1,
    'COMMANDE_FOURNISSEUR', p_commande_id, 'Réception par scan'
  );

  update public.commandes_fournisseurs
  set statut = 'PARTIELLE', updated_at = now()
  where id = p_commande_id;

  return jsonb_build_object(
    'code', v_ligne.code,
    'produit', v_ligne.produit,
    'qte_recue', v_ligne.qte_recue,
    'qte_commandee', v_ligne.qte_commandee,
    'stock', v_stock
  );
end
$function$;

create or replace function public.terminer_reception_commande(
  p_commande_id uuid,
  p_accepter_ecart boolean
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_role text := public.current_employe_role();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ecarts integer;
begin
  if v_role is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select c.* into v_commande
  from public.commandes_fournisseurs as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null
    or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002',
      message = 'Commande introuvable ou réception déjà terminée';
  end if;

  select count(*) into v_ecarts
  from public.commandes_fournisseurs_lignes as l
  where l.commande_id = p_commande_id
    and l.qte_recue < l.qte_commandee;
  if v_ecarts > 0 and p_accepter_ecart is not true then
    raise exception using errcode = '22023',
      message = 'Des quantités restent à recevoir';
  end if;
  if not exists (
    select 1
    from public.commandes_fournisseurs_lignes as l
    where l.commande_id = p_commande_id and l.qte_recue > 0
  ) then
    raise exception using errcode = '22023',
      message = 'Aucun article n’a été réceptionné';
  end if;

  update public.commandes_fournisseurs
  set statut = 'RECUE', updated_at = now()
  where id = p_commande_id;

  return jsonb_build_object(
    'id', p_commande_id,
    'statut', 'RECUE',
    'ecarts', v_ecarts
  );
end
$function$;

revoke all on function public.creer_commande_fournisseur(uuid, date, jsonb)
  from public, anon, authenticated;
revoke all on function public.receptionner_ligne_commande(uuid, text)
  from public, anon, authenticated;
revoke all on function public.terminer_reception_commande(uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.creer_commande_fournisseur(uuid, date, jsonb)
  to authenticated;
grant execute on function public.receptionner_ligne_commande(uuid, text)
  to authenticated;
grant execute on function public.terminer_reception_commande(uuid, boolean)
  to authenticated;

revoke select on public.commandes_fournisseurs from authenticated;
grant select (
  id, reference, fournisseur_id, cree_par, statut, date_commande, date_prevue,
  notes, created_at, updated_at
) on public.commandes_fournisseurs to authenticated;

create or replace function public.get_commandes_fournisseurs()
returns table (
  id uuid,
  reference text,
  fournisseur_id uuid,
  statut text,
  date_commande date,
  date_prevue date,
  total integer,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select
    c.id,
    c.reference,
    c.fournisseur_id,
    c.statut,
    c.date_commande,
    c.date_prevue,
    case
      when public.current_employe_role() = 'PROPRIETAIRE' then c.total
      else null
    end,
    c.created_at
  from public.commandes_fournisseurs as c
  where public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
  order by c.created_at desc
$function$;
revoke all on function public.get_commandes_fournisseurs()
  from public, anon, authenticated;
grant execute on function public.get_commandes_fournisseurs()
  to authenticated;