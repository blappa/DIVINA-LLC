alter table public.commandes_vente_lignes
  add column archive_confirme boolean not null default false;

create function public.rechercher_article_scan_vente(p_code text)
returns table (code text, nom text, prix_vente integer, quantite integer,
  categorie text, image_url text, actif boolean, supprime_definitivement boolean)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query select a.code, a.nom, a.prix_vente, a.quantite, a.categorie,
    a.image_url, a.actif, a.supprime_definitivement
  from public.articles a where a.code = btrim(p_code);
end
$function$;

create or replace function app_private.creer_commande_vente_pour_employe(
  p_createur uuid, p_client text, p_client_telephone text, p_adresse_livraison text,
  p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[]
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande jsonb;
  v_id uuid;
begin
  v_commande := app_private.creer_commande_vente_pour_employe_base(
    p_createur, p_client, p_client_telephone, p_adresse_livraison,
    p_frais_livraison, p_lignes, p_assignees
  );
  v_id := (v_commande ->> 'id')::uuid;
  if v_commande ->> 'statut' = 'A_VALIDER'
    and exists (select 1 from public.parametres_ventes_directes where id and autorisees)
    and not exists (select 1 from public.ventes_directes_exclusions where employe_id = p_createur)
    and not exists (
      select 1 from public.commandes_vente_lignes l
      join public.articles a on a.id = l.article_id
      where l.commande_id = v_id and (not a.actif or a.quantite < l.quantite)
    ) then
    insert into public.commandes_vente_assignees (commande_id, employe_id)
    values (v_id, p_createur);
    delete from public.notifications_commandes_vente
    where commande_vente_id = v_id and type = 'COMMANDE_A_VALIDER';
    update public.commandes_vente set statut = 'EN_ATTENTE', assigne_a = p_createur, updated_at = now()
    where id = v_id;
    insert into public.notifications_commandes_vente (employe_id, commande_vente_id, type, message)
    values (p_createur, v_id, 'COMMANDE_A_LIVRER',
      format('La commande %s est prête à être livrée.', v_commande ->> 'reference'));
    v_commande := jsonb_set(v_commande, '{statut}', '"EN_ATTENTE"'::jsonb);
  end if;
  return v_commande;
end
$function$;
revoke all on function public.rechercher_article_scan_vente(text) from public, anon, authenticated;
grant execute on function public.rechercher_article_scan_vente(text) to authenticated;

create function public.get_statuts_articles_commande_vente(p_commande_id uuid)
returns table (code text, quantite integer, actif boolean, supprime_definitivement boolean)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query select a.code, a.quantite, a.actif, a.supprime_definitivement
    from public.commandes_vente_lignes l
    join public.articles a on a.id = l.article_id
    where l.commande_id = p_commande_id;
end
$function$;
revoke all on function public.get_statuts_articles_commande_vente(uuid) from public, anon, authenticated;
grant execute on function public.get_statuts_articles_commande_vente(uuid) to authenticated;

create or replace function app_private.verifier_article_commande_actif()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_actif boolean;
begin
  select a.actif into v_actif from public.articles a where a.id = new.article_id for update;
  if not found then
    raise exception using errcode = '55000', message = 'Cet article est introuvable.';
  end if;
  if not v_actif then
    if tg_table_name = 'commandes_vente_lignes' then
      if new.archive_confirme is true then return new; end if;
    end if;
    raise exception using errcode = '55000',
      message = 'Cet article est archivé ou introuvable. Actualisez la commande.';
  end if;
  return new;
end
$function$;

create function app_private.verifier_stock_modification_vente()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_statut text;
  v_article public.articles%rowtype;
begin
  if public.current_employe_role() not in ('GESTIONNAIRE', 'VENDEUR') then
    return new;
  end if;
  select statut into v_statut from public.commandes_vente
    where id = new.commande_id for update;
  if v_statut = 'EN_ATTENTE' then
    select * into v_article from public.articles where id = new.article_id for update;
    if not found or not v_article.actif or v_article.quantite < new.quantite then
      raise exception using errcode = '55000',
        message = 'Stock insuffisant ou article archivé : créez une commande à soumettre au propriétaire.';
    end if;
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_stock_modification_vente() from public, anon, authenticated;
create trigger verifier_stock_modification_vente
  before insert or update of quantite on public.commandes_vente_lignes
  for each row execute function app_private.verifier_stock_modification_vente();

create or replace function app_private.creer_commande_vente_pour_employe_sans_remise(
  p_createur uuid, p_client text, p_client_telephone text, p_adresse_livraison text,
  p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[]
)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := p_createur;
  v_role text := (select e.role from public.employes e where e.id = p_createur and e.actif is true);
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
  if nullif(btrim(p_client), '') is null or nullif(btrim(p_adresse_livraison), '') is null
    or p_frais_livraison is null or p_frais_livraison < 0 then
    raise exception using errcode = '22023', message = 'Informations de commande invalides';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'La liste des articles est invalide';
  end if;
  if jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'La commande doit contenir au moins un article';
  end if;
  if v_role = 'PROPRIETAIRE' then
    if coalesce(array_length(p_assignees, 1), 0) = 0 then
      raise exception using errcode = '22023', message = 'Affectez la livraison à un gestionnaire ou vendeur';
    end if;
  elsif coalesce(array_length(p_assignees, 1), 0) <> 0 then
    raise exception using errcode = '42501', message = 'Seul le propriétaire peut affecter une livraison';
  end if;
  select count(distinct btrim(value ->> 'code')) into v_nb_codes from jsonb_array_elements(p_lignes);
  if v_nb_codes <> jsonb_array_length(p_lignes) then
    raise exception using errcode = '22023', message = 'Un article ne peut apparaître qu’une fois dans la commande';
  end if;
  if v_role = 'PROPRIETAIRE' then
    select count(*) into v_nb_assignees from (
      select distinct assigned.id from unnest(p_assignees) as assigned(id)
      join public.employes e on e.id = assigned.id
      where e.actif is true and e.role in ('GESTIONNAIRE', 'VENDEUR')
    ) valid_assignees;
    if v_nb_assignees <> (select count(distinct assigned.id) from unnest(p_assignees) as assigned(id)) then
      raise exception using errcode = '22023', message = 'Affectez uniquement des gestionnaires ou vendeurs actifs';
    end if;
  end if;
  select count(*) into v_nb_articles from public.articles a
  where a.code in (select btrim(value ->> 'code') from jsonb_array_elements(p_lignes));
  if v_nb_articles <> v_nb_codes then
    raise exception using errcode = 'P0002', message = 'Un ou plusieurs articles sont introuvables';
  end if;
  perform a.id from public.articles a
  where a.code in (select btrim(value ->> 'code') from jsonb_array_elements(p_lignes))
  order by a.id for update of a;

  v_reference := app_private.prochaine_reference_commande_vente();
  insert into public.commandes_vente (
    reference, cree_par, client, client_telephone, adresse_livraison,
    statut, assigne_a, total, montant_marchandise, frais_livraison
  ) values (
    v_reference, v_employe_id, btrim(p_client), nullif(btrim(coalesce(p_client_telephone, '')), ''),
    btrim(p_adresse_livraison), case when v_role = 'PROPRIETAIRE' then 'EN_ATTENTE' else 'A_VALIDER' end,
    case when v_role = 'PROPRIETAIRE' then p_assignees[1] else null end, 0, 0, p_frais_livraison
  ) returning * into v_commande;
  if v_role = 'PROPRIETAIRE' then
    insert into public.commandes_vente_assignees (commande_id, employe_id)
    select v_commande.id, assigned.id from (select distinct unnest(p_assignees) as id) assigned;
  end if;
  for v_ligne in select value from jsonb_array_elements(p_lignes) loop
    v_code := btrim(v_ligne ->> 'code');
    v_quantite := (v_ligne ->> 'quantite')::integer;
    if v_quantite is null or v_quantite <= 0 then
      raise exception using errcode = '22023', message = 'Quantité invalide';
    end if;
    select a.* into v_article from public.articles a where a.code = v_code;
    if v_article.id is null then
      raise exception using errcode = 'P0002', message = 'Article introuvable';
    end if;
    if not v_article.actif and v_ligne -> 'archive_confirme' is distinct from 'true'::jsonb then
      raise exception using errcode = '55000', message = 'Confirmez l’ajout de l’article archivé';
    end if;
    v_prix := v_article.prix_vente;
    if v_role = 'PROPRIETAIRE' and nullif(v_ligne ->> 'prix_unitaire', '') is not null then
      v_prix := (v_ligne ->> 'prix_unitaire')::integer;
    end if;
    if v_prix is null or v_prix < 0 then
      raise exception using errcode = '22023', message = 'Prix de vente invalide';
    end if;
    if v_prix::bigint * v_quantite > 2147483647 then
      raise exception using errcode = '22003', message = format('Total trop élevé pour %s', v_article.nom);
    end if;
    v_marchandise := v_marchandise + v_prix::bigint * v_quantite;
    if v_marchandise > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de commande trop élevé';
    end if;
    insert into public.commandes_vente_lignes (
      commande_id, article_id, code, produit, quantite, prix_unitaire, total, image_produit_url, archive_confirme
    ) values (
      v_commande.id, v_article.id, v_article.code, v_article.nom,
      v_quantite, v_prix, (v_prix::bigint * v_quantite)::integer, v_article.image_url, not v_article.actif
    );
  end loop;
  if v_marchandise + p_frais_livraison::bigint > 2147483647 then
    raise exception using errcode = '22003', message = 'Total de commande trop élevé';
  end if;
  update public.commandes_vente set montant_marchandise = v_marchandise::integer,
    total = v_marchandise::integer + p_frais_livraison, updated_at = now()
  where id = v_commande.id returning * into v_commande;
  if v_role = 'PROPRIETAIRE' then
    insert into public.notifications_commandes_vente (employe_id, commande_vente_id, type, message)
    select e.id, v_commande.id, 'COMMANDE_A_LIVRER',
      format('La commande %s est prête à être livrée.', v_commande.reference)
    from public.employes e where e.actif is true and e.id in (
      select distinct assigned.id from unnest(p_assignees) as assigned(id));
  else
    insert into public.notifications_commandes_vente (employe_id, commande_vente_id, type, message)
    select e.id, v_commande.id, 'COMMANDE_A_VALIDER',
      format('La commande %s attend la validation du propriétaire.', v_commande.reference)
    from public.employes e where e.actif is true and e.role = 'PROPRIETAIRE';
  end if;
  return jsonb_build_object('id', v_commande.id, 'reference', v_commande.reference,
    'statut', v_commande.statut, 'montant_marchandise', v_commande.montant_marchandise,
    'frais_livraison', v_commande.frais_livraison, 'total', v_commande.total);
end
$function$;

notify pgrst, 'reload schema';