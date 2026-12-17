alter table public.commandes_fournisseurs_lignes
  drop constraint commandes_fournisseurs_lignes_commande_id_article_id_key;

alter function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  set schema app_private;
alter function app_private.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  rename to creer_bon_fournisseur_une_ligne_par_article;
revoke all on function app_private.creer_bon_fournisseur_une_ligne_par_article(uuid, date, jsonb, numeric)
  from public, anon, authenticated;

create function public.creer_bon_fournisseur_devise(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb, p_taux_attendu numeric
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_resultat jsonb;
  v_agregees jsonb;
  v_article record;
  v_element jsonb;
  v_base public.commandes_fournisseurs_lignes%rowtype;
  v_premiere boolean;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' or not exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    group by btrim(i.value ->> 'code') having count(*) > 1
  ) then
    return app_private.creer_bon_fournisseur_une_ligne_par_article(
      p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
    );
  end if;

  for v_element in select value from jsonb_array_elements(p_lignes) loop
    if jsonb_typeof(v_element) is distinct from 'object'
      or nullif(btrim(v_element ->> 'code'), '') is null
      or coalesce(v_element ->> 'quantite', '') !~ '^[0-9]{1,10}$'
      or (v_element ->> 'quantite')::bigint not between 1 and 2147483647 then
      raise exception using errcode = '22023', message = 'Article ou quantité invalide';
    end if;
    if v_element ? 'photo_commande' then
      if jsonb_typeof(v_element -> 'photo_commande') is distinct from 'string' then
        raise exception using errcode = '22023', message = 'Photo de commande invalide';
      end if;
      perform app_private.verifier_photo_ligne_commande(
        v_element ->> 'photo_commande', btrim(v_element ->> 'code')
      );
    end if;
  end loop;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    group by btrim(i.value ->> 'code')
    having count(distinct i.value ->> 'prix_devise') <> 1
      or count(*) filter (where not (i.value ? 'prix_devise')) > 0
      or sum((i.value ->> 'quantite')::bigint) > 2147483647
  ) then
    raise exception using errcode = '22023',
      message = 'Prix ou quantité invalide pour les lignes d’un même article';
  end if;

  select jsonb_agg(
    jsonb_set(t.element - 'photo_commande', '{quantite}', to_jsonb(t.quantite))
    order by t.premier
  ) into v_agregees
  from (
    select (array_agg(i.value order by i.numero))[1] as element,
      sum((i.value ->> 'quantite')::bigint)::integer as quantite,
      min(i.numero) as premier
    from jsonb_array_elements(p_lignes) with ordinality as i(value, numero)
    group by btrim(i.value ->> 'code')
  ) t;

  v_resultat := app_private.creer_bon_fournisseur_une_ligne_par_article(
    p_fournisseur_id, p_date_prevue, v_agregees, p_taux_attendu
  );
  for v_article in
    select distinct btrim(value ->> 'code') as code
    from jsonb_array_elements(p_lignes)
  loop
    select * into strict v_base from public.commandes_fournisseurs_lignes
    where commande_id = (v_resultat ->> 'id')::uuid and code = v_article.code
    for update;
    v_premiere := true;
    for v_element in
      select i.value from jsonb_array_elements(p_lignes) with ordinality i(value, numero)
      where btrim(i.value ->> 'code') = v_article.code order by i.numero
    loop
      if v_premiere then
        update public.commandes_fournisseurs_lignes
        set qte_commandee = (v_element ->> 'quantite')::integer,
          photo_commande_url = v_element ->> 'photo_commande'
        where id = v_base.id;
        v_premiere := false;
      else
        insert into public.commandes_fournisseurs_lignes (
          commande_id, article_id, code, produit, qte_commandee,
          prix_achat, prix_devise, photo_commande_url
        ) values (
          v_base.commande_id, v_base.article_id, v_base.code, v_base.produit,
          (v_element ->> 'quantite')::integer, v_base.prix_achat,
          v_base.prix_devise, v_element ->> 'photo_commande'
        );
      end if;
    end loop;
  end loop;
  return v_resultat;
end
$function$;
revoke all on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  to authenticated;

create or replace function app_private.verifier_stock_modification_vente()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_statut text;
  v_article public.articles%rowtype;
  v_autres bigint;
  v_reduction boolean := false;
begin
  if public.current_employe_role() not in ('GESTIONNAIRE', 'VENDEUR') then
    return new;
  end if;
  select statut into v_statut from public.commandes_vente
  where id = new.commande_id for update;
  if v_statut = 'EN_ATTENTE' then
    select * into v_article from public.articles where id = new.article_id for update;
    if tg_op = 'UPDATE' then
      v_reduction := new.commande_id = old.commande_id
        and new.article_id = old.article_id and new.quantite < old.quantite;
    end if;
    select coalesce(sum(l.quantite::bigint), 0) into v_autres
    from public.commandes_vente_lignes l
    where l.commande_id = new.commande_id and l.article_id = new.article_id
      and l.id is distinct from new.id;
    if not found or v_article.id is null or not v_article.actif
      or (v_autres + new.quantite > v_article.quantite and not v_reduction) then
      raise exception using errcode = '55000',
        message = 'Stock insuffisant ou article archivé : créez une commande à soumettre au propriétaire.';
    end if;
  end if;
  return new;
end
$function$;
drop trigger verifier_stock_modification_vente on public.commandes_vente_lignes;
create trigger verifier_stock_modification_vente
  before insert or update of quantite, article_id, commande_id
  on public.commandes_vente_lignes
  for each row execute function app_private.verifier_stock_modification_vente();

create or replace function public.modifier_commande_vente_en_attente_sans_remise(
  p_commande_id uuid, p_version timestamptz, p_client text, p_telephone text,
  p_adresse text, p_frais integer, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid;
  v_role text;
  v_commande public.commandes_vente%rowtype;
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_ligne jsonb;
  v_existante public.commandes_vente_lignes%rowtype;
  v_article public.articles%rowtype;
  v_code text;
  v_id uuid;
  v_ids uuid[] := array[]::uuid[];
  v_quantite integer;
  v_prix integer;
  v_photo text;
  v_marchandise bigint := 0;
  v_avec_ids boolean;
  v_photos_client jsonb;
begin
  select e.id, e.role into v_employe, v_role
  from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
    and e.role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
  limit 1;
  if auth.uid() is null or v_employe is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_version is null or nullif(btrim(p_client), '') is null
    or nullif(btrim(p_adresse), '') is null or p_frais is null or p_frais < 0
    or jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Informations de commande invalides';
  end if;
  if jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'La commande doit contenir au moins un article';
  end if;

  select * into v_commande from public.commandes_vente
  where id = p_commande_id for update;
  if not found or v_commande.statut not in ('A_VALIDER', 'EN_ATTENTE') then
    raise exception using errcode = '55000', message = 'Commande inaccessible ou non modifiable';
  end if;
  if v_role <> 'PROPRIETAIRE' and v_commande.cree_par <> v_employe then
    raise exception using errcode = '42501', message = 'Vous ne pouvez modifier que vos commandes';
  end if;
  if v_role <> 'PROPRIETAIRE' and p_frais <> v_commande.frais_livraison then
    raise exception using errcode = '42501', message = 'Seul le propriétaire peut modifier les frais de livraison';
  end if;
  if v_commande.updated_at is distinct from p_version then
    raise exception using errcode = '40001', message = 'La commande a changé. Actualisez-la avant de modifier.';
  end if;
  select * into v_livraison from public.livraisons_commandes_vente
  where commande_id = p_commande_id for update;
  if found and (v_livraison.statut not in ('A_ACCEPTER', 'EXPIREE')
      or v_livraison.livreur_id is not null or v_livraison.retrait_confirme_le is not null) then
    raise exception using errcode = '55000', message = 'La commande a déjà été prise en charge.';
  end if;
  if v_role <> 'PROPRIETAIRE' and v_commande.statut = 'EN_ATTENTE' then
    perform a.id from public.articles a
    where a.code in (
      select btrim(i.value ->> 'code') from jsonb_array_elements(p_lignes) i(value)
    )
    order by a.id for update;
    if exists (
      select 1
      from jsonb_array_elements(p_lignes) i(value)
      join public.articles a on a.code = btrim(i.value ->> 'code')
      group by a.id, a.actif, a.quantite
      having not a.actif or sum((i.value ->> 'quantite')::bigint) > a.quantite
    ) then
      raise exception using errcode = '55000',
        message = 'Stock insuffisant ou article archivé : créez une commande à soumettre au propriétaire.';
    end if;
  end if;

  select exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    where nullif(i.value ->> 'id', '') is not null
      or i.value -> 'nouvelle_ligne' = 'true'::jsonb
  ) into v_avec_ids;
  if not v_avec_ids and (
    exists (
      select 1 from public.commandes_vente_lignes
      where commande_id = p_commande_id group by code having count(*) > 1
    ) or exists (
      select 1 from jsonb_array_elements(p_lignes) i(value)
      group by btrim(i.value ->> 'code') having count(*) > 1
    )
  ) then
    raise exception using errcode = '55000',
      message = 'Actualisez l’application pour modifier les lignes ayant plusieurs photos.';
  end if;

  if exists (
    select 1 from public.commandes_vente_lignes l
    where l.commande_id = p_commande_id and exists (
      select 1 from jsonb_array_elements(p_lignes) i(value)
      where nullif(i.value ->> 'id', '') is null
        and btrim(i.value ->> 'code') = l.code
    )
    group by l.code
    having count(distinct jsonb_build_array(
      l.photo_proposition_url, l.photo_selection_client_url
    )) > 1
  ) then
    raise exception using errcode = '22023',
      message = 'Les photos client de cet article diffèrent ; elles ne peuvent pas être recopiées automatiquement.';
  end if;
  select coalesce(jsonb_object_agg(t.code, jsonb_build_object(
    'proposition', t.proposition, 'selection', t.selection
  )), '{}'::jsonb) into v_photos_client
  from (
    select l.code, min(l.photo_proposition_url) as proposition,
      min(l.photo_selection_client_url) as selection
    from public.commandes_vente_lignes l
    where l.commande_id = p_commande_id group by l.code
  ) t;

  delete from public.commandes_vente_lignes l
  where l.commande_id = p_commande_id and not exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    where case when v_avec_ids then i.value ->> 'id' = l.id::text
      else btrim(i.value ->> 'code') = l.code end
  );
  for v_ligne in
    select i.value from jsonb_array_elements(p_lignes) with ordinality i(value, numero)
    left join public.commandes_vente_lignes l on l.commande_id = p_commande_id
      and case when v_avec_ids then i.value ->> 'id' = l.id::text
        else btrim(i.value ->> 'code') = l.code end
    order by case when l.id is null then 1 else 0 end,
      (l.quantite::bigint - (i.value ->> 'quantite')::bigint) desc, i.numero
  loop
    v_code := nullif(btrim(v_ligne ->> 'code'), '');
    v_quantite := (v_ligne ->> 'quantite')::integer;
    v_prix := (v_ligne ->> 'prix_unitaire')::integer;
    v_id := nullif(v_ligne ->> 'id', '')::uuid;
    v_existante := null;
    if v_code is null or v_quantite is null or v_quantite <= 0
      or v_prix is null or v_prix < 0 then
      raise exception using errcode = '22023', message = 'Article, quantité ou prix invalide';
    end if;
    if v_id is not null then
      if v_id = any(v_ids) then
        raise exception using errcode = '22023', message = 'Ligne de commande dupliquée';
      end if;
      select * into v_existante from public.commandes_vente_lignes
      where id = v_id and commande_id = p_commande_id for update;
      if not found or v_existante.code is distinct from v_code then
        raise exception using errcode = '22023', message = 'Ligne de commande invalide';
      end if;
    elsif not v_avec_ids then
      select * into v_existante from public.commandes_vente_lignes
      where commande_id = p_commande_id and code = v_code for update;
    end if;

    if v_existante.id is not null then
      if v_role <> 'PROPRIETAIRE' and v_prix <> v_existante.prix_unitaire then
        raise exception using errcode = '42501', message = 'Seul le propriétaire peut modifier les prix';
      end if;
      v_photo := coalesce(v_ligne ->> 'photo_commande', v_existante.image_produit_url);
      if v_photo is distinct from v_existante.image_produit_url then
        perform app_private.verifier_photo_ligne_commande(v_photo, v_code);
      end if;
    else
      select * into v_article from public.articles where code = v_code and actif is true;
      if not found then
        raise exception using errcode = 'P0002', message = format('Article %s introuvable', v_code);
      end if;
      if v_role <> 'PROPRIETAIRE' and v_prix <> v_article.prix_vente then
        raise exception using errcode = '42501', message = 'Seul le propriétaire peut modifier les prix';
      end if;
      v_photo := coalesce(v_ligne ->> 'photo_commande', v_article.image_url);
      if v_ligne ? 'photo_commande' then
        perform app_private.verifier_photo_ligne_commande(v_photo, v_code);
      end if;
    end if;
    if v_prix::bigint * v_quantite > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de ligne trop élevé';
    end if;
    if v_existante.id is not null then
      update public.commandes_vente_lignes
      set quantite = v_quantite, prix_unitaire = v_prix,
          total = (v_prix::bigint * v_quantite)::integer, image_produit_url = v_photo
      where id = v_existante.id returning id into v_id;
    else
      insert into public.commandes_vente_lignes (
        commande_id, article_id, code, produit, quantite, prix_unitaire, total,
        image_produit_url, photo_proposition_url, photo_selection_client_url
      ) values (
        p_commande_id, v_article.id, v_article.code, v_article.nom, v_quantite,
        v_prix, (v_prix::bigint * v_quantite)::integer, v_photo,
        v_photos_client -> v_code ->> 'proposition', v_photos_client -> v_code ->> 'selection'
      ) returning id into v_id;
    end if;
    v_ids := array_append(v_ids, v_id);
    v_marchandise := v_marchandise + v_prix::bigint * v_quantite;
    if v_marchandise + p_frais::bigint > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de commande trop élevé';
    end if;
  end loop;
  delete from public.commandes_vente_lignes
  where commande_id = p_commande_id and not (id = any(v_ids));
  update public.commandes_vente
  set client = btrim(p_client), client_telephone = nullif(btrim(coalesce(p_telephone, '')), ''),
      adresse_livraison = btrim(p_adresse), frais_livraison = p_frais,
      montant_marchandise = v_marchandise::integer,
      total = (v_marchandise + p_frais)::integer, updated_at = clock_timestamp()
  where id = p_commande_id;
end
$function$;

create or replace function public.valider_commande_avec_modifications_sans_remise(
  p_commande_id uuid, p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[]
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_article public.articles%rowtype;
  v_existante public.commandes_vente_lignes%rowtype;
  v_element jsonb;
  v_id uuid;
  v_ids uuid[] := '{}';
  v_prix integer;
  v_quantite integer;
  v_prix_validation jsonb := '[]'::jsonb;
  v_photo_proposition text;
  v_photo_selection text;
  v_avant jsonb;
  v_apres jsonb;
  v_resultat jsonb;
  v_acteur uuid := public.current_employe_id();
  v_acteur_nom text;
begin
  if v_acteur is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'La commande doit contenir au moins un article';
  end if;
  select * into v_commande from public.commandes_vente
  where id = p_commande_id for update;
  if v_commande.id is null or v_commande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000', message = 'Cette commande n’attend pas une validation';
  end if;
  select jsonb_build_object(
    'frais_livraison', v_commande.frais_livraison,
    'lignes', coalesce(jsonb_agg(
      jsonb_build_object('code', l.code, 'produit', l.produit,
        'quantite', l.quantite, 'prix_unitaire', l.prix_unitaire)
      order by l.code, l.id
    ) filter (where l.id is not null), '[]'::jsonb)
  ) into v_avant
  from public.commandes_vente_lignes l where l.commande_id = p_commande_id;

  for v_element in select value from jsonb_array_elements(p_lignes) loop
    v_prix := (v_element ->> 'prix_unitaire')::integer;
    v_quantite := (v_element ->> 'quantite')::integer;
    if v_prix is null or v_prix < 0 or v_quantite is null or v_quantite <= 0
      or v_prix::bigint * v_quantite > 2147483647 then
      raise exception using errcode = '22023', message = 'Prix ou quantité invalide';
    end if;
    if nullif(v_element ->> 'id', '') is not null then
      v_id := (v_element ->> 'id')::uuid;
      select * into v_existante from public.commandes_vente_lignes
      where id = v_id and commande_id = p_commande_id for update;
      if v_existante.id is null or v_existante.code is distinct from v_element ->> 'code'
        or v_existante.quantite is distinct from
          coalesce((v_element ->> 'quantite_initiale')::integer, v_quantite)
        or v_id = any(v_ids) then
        raise exception using errcode = '22023', message = 'Ligne de commande invalide';
      end if;
      update public.commandes_vente_lignes
      set quantite = v_quantite, total = (v_prix::bigint * v_quantite)::integer
      where id = v_id;
    else
      select * into v_article from public.articles
      where code = v_element ->> 'code' and actif is true;
      if v_article.id is null then
        raise exception using errcode = 'P0002', message = 'Article introuvable';
      end if;
      if v_element ? 'photo_commande' then
        perform app_private.verifier_photo_ligne_commande(
          v_element ->> 'photo_commande', v_article.code
        );
      end if;
      if exists (
        select 1 from public.commandes_vente_lignes l
        where l.commande_id = p_commande_id and l.code = v_article.code
        group by l.code
        having count(distinct jsonb_build_array(
          l.photo_proposition_url, l.photo_selection_client_url
        )) > 1
      ) then
        raise exception using errcode = '22023',
          message = 'Les photos client de cet article diffèrent ; elles ne peuvent pas être recopiées automatiquement.';
      end if;
      select min(l.photo_proposition_url), min(l.photo_selection_client_url)
      into v_photo_proposition, v_photo_selection
      from public.commandes_vente_lignes l
      where l.commande_id = p_commande_id and l.code = v_article.code;
      insert into public.commandes_vente_lignes (
        commande_id, article_id, code, produit, quantite, prix_unitaire, total,
        image_produit_url, photo_proposition_url, photo_selection_client_url
      ) values (
        p_commande_id, v_article.id, v_article.code, v_article.nom, v_quantite,
        v_prix, (v_prix::bigint * v_quantite)::integer,
        coalesce(v_element ->> 'photo_commande', v_article.image_url),
        v_photo_proposition, v_photo_selection
      ) returning id into v_id;
    end if;
    v_ids := array_append(v_ids, v_id);
    v_prix_validation := v_prix_validation || jsonb_build_array(
      jsonb_build_object('id', v_id, 'prix_unitaire', v_prix)
    );
  end loop;
  delete from public.commandes_vente_lignes
  where commande_id = p_commande_id and not (id = any(v_ids));
  v_resultat := public.valider_commande_vente(
    p_commande_id, p_frais_livraison, v_prix_validation, p_assignees
  );
  select jsonb_build_object(
    'frais_livraison', p_frais_livraison,
    'lignes', coalesce(jsonb_agg(
      jsonb_build_object('code', l.code, 'produit', l.produit,
        'quantite', l.quantite, 'prix_unitaire', l.prix_unitaire)
      order by l.code, l.id
    ), '[]'::jsonb)
  ) into v_apres
  from public.commandes_vente_lignes l where l.commande_id = p_commande_id;
  if v_avant is distinct from v_apres then
    select btrim(concat_ws(' ', prenom, nom)) into v_acteur_nom
    from public.employes where id = v_acteur;
    insert into public.commandes_vente_modifications (
      commande_id, createur_id, acteur_id, acteur_nom, avant, apres
    ) values (
      p_commande_id, v_commande.cree_par, v_acteur, v_acteur_nom, v_avant, v_apres
    );
  end if;
  return v_resultat;
end
$function$;

create or replace function app_private.verifier_photos_brouillon(p_id uuid, p_donnees jsonb)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_ligne jsonb;
  v_lignes_uniques jsonb;
begin
  if jsonb_typeof(p_donnees -> 'lignes') is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Articles du brouillon invalides';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_donnees -> 'lignes') i(value)
    where jsonb_typeof(i.value) is distinct from 'object'
      or jsonb_typeof(i.value -> 'code') is distinct from 'string'
      or nullif(btrim(i.value ->> 'code'), '') is null
  ) then
    raise exception using errcode = '22023', message = 'Article du brouillon invalide';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_donnees -> 'lignes') i(value)
    group by btrim(i.value ->> 'code')
    having count(distinct jsonb_build_array(
      i.value -> 'photo_proposition',
      i.value -> 'photo_selection_client',
      i.value -> 'photos_selection_client_supplementaires',
      i.value -> 'photo_catalogue_source'
    )) > 1
  ) then
    raise exception using errcode = '22023',
      message = 'Les photos client doivent être identiques pour un même article.';
  end if;
  select coalesce(jsonb_agg(t.value order by t.numero), '[]'::jsonb)
  into v_lignes_uniques
  from (
    select distinct on (btrim(i.value ->> 'code')) i.value, i.numero
    from jsonb_array_elements(p_donnees -> 'lignes') with ordinality i(value, numero)
    order by btrim(i.value ->> 'code'), i.numero
  ) t;
  perform app_private.verifier_photos_brouillon_avant_photo_ligne(
    p_id, jsonb_set(p_donnees, '{lignes}', v_lignes_uniques)
  );
  for v_ligne in select value from jsonb_array_elements(p_donnees -> 'lignes') loop
    if v_ligne ? 'photo_commande' then
      if jsonb_typeof(v_ligne -> 'photo_commande') is distinct from 'string' then
        raise exception using errcode = '22023', message = 'Photo de commande invalide';
      end if;
      perform app_private.verifier_photo_ligne_commande(
        v_ligne ->> 'photo_commande', v_ligne ->> 'code', p_id
      );
    end if;
  end loop;
end
$function$;

create or replace function app_private.modifier_bon_fournisseur_sans_recalcul(
  p_commande_id uuid, p_version timestamptz, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_ancienne public.commandes_fournisseurs_lignes%rowtype;
  v_article public.articles%rowtype;
  v_simulation public.simulations_objectif%rowtype;
  v_item jsonb;
  v_code text;
  v_id uuid;
  v_ids uuid[] := array[]::uuid[];
  v_codes_simules text[] := array[]::text[];
  v_avec_ids boolean;
  v_quantite integer;
  v_quantite_article bigint;
  v_prix numeric;
  v_prix_fcfa integer;
  v_prix_vente integer;
  v_prix_usd numeric;
  v_taux numeric;
  v_taux_ligne numeric;
  v_photo text;
  v_nom_fournisseur text;
  v_codes_anciens text[];
  v_total numeric := 0;
  v_total_fcfa bigint := 0;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Le bon doit contenir au moins un article';
  end if;
  for v_item in select value from jsonb_array_elements(p_lignes) loop
    if jsonb_typeof(v_item) is distinct from 'object'
      or nullif(btrim(v_item ->> 'code'), '') is null
      or coalesce(v_item ->> 'quantite', '') !~ '^[0-9]{1,10}$'
      or (v_item ->> 'quantite')::bigint not between 1 and 2147483647
      or coalesce(v_item ->> 'prix_devise', '') !~ '^[0-9]+(\.[0-9]{1,6})?$' then
      raise exception using errcode = '22023', message = 'Article, quantité ou prix invalide';
    end if;
    if v_item ? 'photo_commande'
      and jsonb_typeof(v_item -> 'photo_commande') is distinct from 'string' then
      raise exception using errcode = '22023', message = 'Photo de commande invalide';
    end if;
  end loop;
  select * into v_bon from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_bon.statut in ('ANNULEE', 'RECUE') then
    raise exception using errcode = '55000', message = 'Ce bon ne peut plus être modifié';
  end if;
  if p_version is null or p_version is distinct from v_bon.updated_at then
    raise exception using errcode = '55000', message = 'Le bon a changé. Actualisez-le avant de le modifier';
  end if;
  select exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    where nullif(i.value ->> 'id', '') is not null
      or i.value -> 'nouvelle_ligne' = 'true'::jsonb
  ) into v_avec_ids;
  if not v_avec_ids and (
    exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = p_commande_id group by code having count(*) > 1)
    or exists (select 1 from jsonb_array_elements(p_lignes) i(value)
      group by btrim(i.value ->> 'code') having count(*) > 1)
  ) then
    raise exception using errcode = '55000',
      message = 'Actualisez l’application pour modifier les lignes ayant plusieurs photos.';
  end if;
  if v_bon.simulation_id is not null then
    select * into v_simulation from public.simulations_objectif
    where id = v_bon.simulation_id for update;
    if not found or v_simulation.annulee_le is not null then
      raise exception using errcode = '55000', message = 'Simulation associée indisponible';
    end if;
    if exists (
      select 1 from jsonb_array_elements(p_lignes) i(value)
      group by btrim(i.value ->> 'code')
      having count(distinct (i.value ->> 'prix_devise')::numeric) > 1
        or sum((i.value ->> 'quantite')::bigint) > 2147483647
    ) then
      raise exception using errcode = '22023',
        message = 'Pour une simulation, utilisez un prix d’achat unique par article.';
    end if;
  end if;
  select array_agg(code) into v_codes_anciens
  from public.commandes_fournisseurs_lignes where commande_id = p_commande_id;
  if exists (
    select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_commande_id and l.qte_recue > 0
      and not exists (
        select 1 from jsonb_array_elements(p_lignes) i(value)
        where case when v_avec_ids then i.value ->> 'id' = l.id::text
          else btrim(i.value ->> 'code') = l.code end
      )
  ) then
    raise exception using errcode = '22023', message = 'Une ligne déjà réceptionnée ne peut pas être retirée';
  end if;
  select f.nom into v_nom_fournisseur from public.fournisseurs f where f.id = v_bon.fournisseur_id;
  select taux into v_taux from app_private.taux_change_usd where id;
  if v_bon.simulation_id is not null then
    perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
    update public.simulations_objectif_lignes l set a_commander = 0
    where l.simulation_id = v_bon.simulation_id
      and l.code = any(coalesce(v_codes_anciens, array[]::text[]))
      and not exists (select 1 from jsonb_array_elements(p_lignes) i(value)
        where btrim(i.value ->> 'code') = l.code);
  end if;
  for v_item in select value from jsonb_array_elements(p_lignes) loop
    v_code := btrim(v_item ->> 'code');
    v_quantite := (v_item ->> 'quantite')::integer;
    v_prix := (v_item ->> 'prix_devise')::numeric;
    v_id := nullif(v_item ->> 'id', '')::uuid;
    v_ancienne := null;
    if v_prix > 1000000000000 or (v_bon.devise = 'FCFA' and v_prix <> trunc(v_prix)) then
      raise exception using errcode = '22023', message = 'Prix invalide';
    end if;
    if v_id is not null then
      if v_id = any(v_ids) then
        raise exception using errcode = '22023', message = 'Ligne du bon dupliquée';
      end if;
      select * into v_ancienne from public.commandes_fournisseurs_lignes
      where id = v_id and commande_id = p_commande_id for update;
      if not found or v_ancienne.code is distinct from v_code then
        raise exception using errcode = '22023', message = 'Ligne du bon invalide';
      end if;
    elsif not v_avec_ids then
      select * into v_ancienne from public.commandes_fournisseurs_lignes
      where commande_id = p_commande_id and code = v_code for update;
    end if;
    if v_ancienne.id is not null then
      select * into v_article from public.articles where id = v_ancienne.article_id;
      if v_quantite < v_ancienne.qte_recue then
        raise exception using errcode = '22023',
          message = 'La quantité ne doit pas contredire les unités déjà réceptionnées';
      end if;
      v_photo := coalesce(v_item ->> 'photo_commande', v_ancienne.photo_commande_url);
      if v_photo is distinct from v_ancienne.photo_commande_url then
        perform app_private.verifier_photo_ligne_commande(v_photo, v_code);
      end if;
    else
      select * into v_article from public.articles
      where code = v_code and actif is true and fournisseur_id = v_bon.fournisseur_id for share;
      if not found then
        raise exception using errcode = '22023', message = 'Article inactif ou d’un autre fournisseur';
      end if;
      if v_bon.simulation_id is not null and v_article.prix_vente <= 0
        and not exists (select 1 from public.simulations_objectif_lignes
          where simulation_id = v_bon.simulation_id and code = v_code) then
        raise exception using errcode = '22023', message = 'Définissez un prix de vente pour le nouvel article';
      end if;
      v_photo := v_item ->> 'photo_commande';
      if v_photo is not null then
        perform app_private.verifier_photo_ligne_commande(v_photo, v_code);
      end if;
    end if;
    if v_bon.devise = 'FCFA' then
      if v_prix > 2147483647 then
        raise exception using errcode = '22003', message = 'Prix trop élevé';
      end if;
      v_prix_fcfa := v_prix::integer;
      v_prix_usd := null;
      v_taux_ligne := null;
    elsif v_ancienne.id is not null
      and v_prix = coalesce(v_ancienne.prix_devise, v_ancienne.prix_achat) then
      v_prix_fcfa := v_ancienne.prix_achat;
      v_prix_usd := v_ancienne.prix_devise;
      v_taux_ligne := null;
    elsif v_taux is null and v_prix = v_article.prix_achat_usd
      and (v_prix = 0 or v_article.prix_achat > 0) then
      v_prix_fcfa := v_article.prix_achat;
      v_prix_usd := v_prix;
      v_taux_ligne := null;
    else
      if v_taux is null or round(v_prix * v_taux) > 2147483647 then
        raise exception using errcode = '22023', message = 'Taux USD manquant ou prix converti trop élevé';
      end if;
      v_prix_fcfa := round(v_prix * v_taux)::integer;
      v_prix_usd := v_prix;
      v_taux_ligne := v_taux;
    end if;
    v_total := v_total + v_quantite::numeric * v_prix;
    v_total_fcfa := v_total_fcfa + v_quantite::bigint * v_prix_fcfa;
    if v_total_fcfa > 2147483647 then
      raise exception using errcode = '22003', message = 'Total du bon trop élevé';
    end if;
    if v_ancienne.id is not null then
      update public.commandes_fournisseurs_lignes
      set qte_commandee = v_quantite, prix_achat = v_prix_fcfa,
          prix_devise = case when v_bon.devise = 'USD' and v_prix_usd is null
            then null else v_prix end,
          photo_commande_url = v_photo
      where id = v_ancienne.id returning id into v_id;
    else
      insert into public.commandes_fournisseurs_lignes(
        commande_id, article_id, code, produit, qte_commandee, prix_achat, prix_devise, photo_commande_url
      ) values (
        p_commande_id, v_article.id, v_code, v_article.nom, v_quantite, v_prix_fcfa, v_prix, v_photo
      ) returning id into v_id;
    end if;
    v_ids := array_append(v_ids, v_id);
    if v_bon.simulation_id is not null and not (v_code = any(v_codes_simules)) then
      v_codes_simules := array_append(v_codes_simules, v_code);
      select sum((i.value ->> 'quantite')::bigint) into v_quantite_article
      from jsonb_array_elements(p_lignes) i(value)
      where btrim(i.value ->> 'code') = v_code;
      select l.prix_vente into v_prix_vente
      from public.simulations_objectif_lignes l
      where l.simulation_id = v_bon.simulation_id and l.code = v_code;
      v_prix_vente := coalesce(v_prix_vente, v_article.prix_vente);
      if v_prix_vente <= 0 then
        raise exception using errcode = '22023', message = 'Prix de vente manquant';
      end if;
      insert into public.simulations_objectif_lignes(
        simulation_id, article_id, code, produit, image_url, prix_achat, prix_vente,
        stock, part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu,
        fournisseur_id_snapshot, fournisseur_nom_snapshot, devise_achat_snapshot,
        prix_achat_usd_snapshot, taux_usd_snapshot
      ) values (
        v_bon.simulation_id, v_article.id, v_code, v_article.nom, v_article.image_url,
        v_prix_fcfa, v_prix_vente, v_article.quantite,
        0, 0, 0, v_quantite_article::integer, 0, 0,
        v_bon.fournisseur_id, v_nom_fournisseur, v_bon.devise, v_prix_usd, v_taux_ligne
      ) on conflict (simulation_id, code) do update set
        a_commander = excluded.a_commander, prix_achat = excluded.prix_achat,
        cout_total = excluded.prix_achat::bigint * simulations_objectif_lignes.quantite,
        fournisseur_id_snapshot = excluded.fournisseur_id_snapshot,
        fournisseur_nom_snapshot = excluded.fournisseur_nom_snapshot,
        devise_achat_snapshot = excluded.devise_achat_snapshot,
        prix_achat_usd_snapshot = excluded.prix_achat_usd_snapshot,
        taux_usd_snapshot = coalesce(excluded.taux_usd_snapshot, simulations_objectif_lignes.taux_usd_snapshot);
    end if;
  end loop;
  delete from public.commandes_fournisseurs_lignes
  where commande_id = p_commande_id and not (id = any(v_ids));
  update public.commandes_fournisseurs
  set total = v_total_fcfa::integer, total_devise = v_total, updated_at = clock_timestamp()
  where id = p_commande_id;
  if v_bon.simulation_id is not null then
    update public.simulations_objectif s
    set cout_achat_total = t.cout, revenu_prevu_total = t.revenu, quantite_totale = t.quantite
    from (select sum(cout_total)::bigint as cout, sum(revenu_prevu)::bigint as revenu,
      sum(quantite)::integer as quantite from public.simulations_objectif_lignes
      where simulation_id = v_bon.simulation_id) t
    where s.id = v_bon.simulation_id;
    perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
  end if;
end
$function$;

create or replace function public.modifier_bon_fournisseur(
  p_commande_id uuid, p_version timestamptz, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_statut text;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select statut into v_statut from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_statut = 'RECUE' then
    raise exception using errcode = '55000',
      message = 'Un bon entièrement reçu ne peut plus être modifié';
  end if;
  perform app_private.modifier_bon_fournisseur_avant_verrouillage_reception(
    p_commande_id, p_version, p_lignes
  );
end
$function$;

create or replace function app_private.creer_commande_vente_pour_employe_sans_remise(
  p_createur uuid, p_client text, p_client_telephone text, p_adresse_livraison text,
  p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[]
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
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
    or p_createur is null then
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
  if v_nb_codes = 0 or exists (
    select 1 from jsonb_array_elements(p_lignes) where nullif(btrim(value ->> 'code'), '') is null
  ) then
    raise exception using errcode = '22023', message = 'Code article invalide';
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
    v_reference, p_createur, btrim(p_client), nullif(btrim(coalesce(p_client_telephone, '')), ''),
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
      commande_id, article_id, code, produit, quantite, prix_unitaire, total,
      image_produit_url, archive_confirme
    ) values (
      v_commande.id, v_article.id, v_article.code, v_article.nom,
      v_quantite, v_prix, (v_prix::bigint * v_quantite)::integer,
      coalesce(v_ligne ->> 'photo_commande', v_article.image_url), not v_article.actif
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

create or replace function app_private.creer_commande_vente_avant_photo_ligne(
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
      where l.commande_id = v_id
      group by a.id, a.actif, a.quantite
      having not a.actif or sum(l.quantite::bigint) > a.quantite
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

create or replace function app_private.creer_commande_vente_pour_employe(
  p_createur uuid, p_client text, p_client_telephone text,
  p_adresse_livraison text, p_frais_livraison integer,
  p_lignes jsonb, p_assignees uuid[]
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_ligne jsonb;
begin
  for v_ligne in select value from jsonb_array_elements(p_lignes) loop
    if v_ligne ? 'photo_commande' then
      if jsonb_typeof(v_ligne -> 'photo_commande') is distinct from 'string' then
        raise exception using errcode = '22023', message = 'Photo de commande invalide';
      end if;
      perform app_private.verifier_photo_ligne_commande(
        v_ligne ->> 'photo_commande', btrim(v_ligne ->> 'code')
      );
    end if;
  end loop;
  return app_private.creer_commande_vente_avant_photo_ligne(
    p_createur, p_client, p_client_telephone, p_adresse_livraison,
    p_frais_livraison, p_lignes, p_assignees
  );
end
$function$;

create or replace function public.get_retrait_livraison(p_commande_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if auth.uid() is null or v_employe is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_livraison from public.livraisons_commandes_vente
  where commande_id = p_commande_id and statut = 'EN_COURS'
    and (livreur_id = v_employe or v_role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'));
  if v_livraison.commande_id is null then
    raise exception using errcode = '42501', message = 'Retrait inaccessible';
  end if;
  return (
    select jsonb_build_object(
      'reference', c.reference,
      'livreur', nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
      'confirme_le', v_livraison.retrait_confirme_le,
      'livrer_avant', v_livraison.livrer_avant,
      'peut_scanner', v_livraison.livreur_id = v_employe and v_livraison.retrait_confirme_le is null,
      'peut_confirmer', v_role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') and v_livraison.retrait_confirme_le is null,
      'lignes', coalesce((
        select jsonb_agg(jsonb_build_object(
          'id', cl.id, 'code', cl.code, 'produit', cl.produit,
          'quantite', cl.quantite, 'scannes', coalesce(sr.quantite, 0),
          'image_url', cl.image_produit_url
        ) order by cl.produit, cl.id)
        from public.commandes_vente_lignes as cl
        left join public.scans_retrait_livraison as sr on sr.ligne_id = cl.id
        where cl.commande_id = p_commande_id
      ), '[]'::jsonb)
    )
    from public.commandes_vente as c
    join public.employes as e on e.id = v_livraison.livreur_id
    where c.id = p_commande_id
  );
end
$function$;

create function public.scanner_retrait_livraison_ligne(
  p_commande_id uuid, p_code text, p_ligne_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_candidates integer;
  v_quantite integer;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '') not in
      ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_livraison from public.livraisons_commandes_vente
  where commande_id = p_commande_id and livreur_id = public.current_employe_id()
    and statut = 'EN_COURS' and retrait_confirme_le is null for update;
  if v_livraison.commande_id is null then
    raise exception using errcode = '42501', message = 'Retrait inaccessible ou déjà confirmé';
  end if;
  if nullif(btrim(p_code), '') is null then
    raise exception using errcode = '22023', message = 'Code-barres obligatoire';
  end if;
  select count(*) into v_candidates
  from public.commandes_vente_lignes as cl
  left join public.scans_retrait_livraison as sr on sr.ligne_id = cl.id
  where cl.commande_id = p_commande_id and cl.code = btrim(p_code)
    and coalesce(sr.quantite, 0) < cl.quantite
    and (p_ligne_id is null or cl.id = p_ligne_id);
  if v_candidates > 1 then
    raise exception using errcode = '22023',
      message = 'Plusieurs lignes correspondent : sélectionnez la photo de l’article.';
  end if;
  select cl.* into v_ligne from public.commandes_vente_lignes as cl
  left join public.scans_retrait_livraison as sr on sr.ligne_id = cl.id
  where cl.commande_id = p_commande_id and cl.code = btrim(p_code)
    and coalesce(sr.quantite, 0) < cl.quantite
    and (p_ligne_id is null or cl.id = p_ligne_id)
  limit 1;
  if v_ligne.id is null then
    if exists (select 1 from public.commandes_vente_lignes
      where commande_id = p_commande_id and code = btrim(p_code)) then
      raise exception using errcode = '22023',
        message = 'Ligne absente ou quantité déjà scannée.';
    end if;
    raise exception using errcode = '22023', message = 'Cet article ne figure pas dans la commande';
  end if;
  insert into public.scans_retrait_livraison as s (ligne_id, quantite)
  values (v_ligne.id, 1)
  on conflict (ligne_id) do update set quantite = s.quantite + 1
  returning quantite into v_quantite;
  return jsonb_build_object(
    'ligne_id', v_ligne.id, 'produit', v_ligne.produit,
    'scannes', v_quantite, 'attendus', v_ligne.quantite
  );
end
$function$;
revoke all on function public.scanner_retrait_livraison_ligne(uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.scanner_retrait_livraison_ligne(uuid, text, uuid)
  to authenticated;

create or replace function public.scanner_retrait_livraison(p_commande_id uuid, p_code text)
returns jsonb language sql security invoker set search_path = ''
as $function$
  select public.scanner_retrait_livraison_ligne(p_commande_id, p_code, null)
$function$;

create function public.receptionner_commande_fournisseur_ligne(
  p_commande_id uuid, p_code text, p_ligne_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_candidates integer;
  v_stock integer;
begin
  if auth.uid() is null or v_employe_id is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs as c
  where c.id = p_commande_id for update;
  if not found or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002',
      message = 'Commande introuvable ou réception terminée';
  end if;
  if v_commande.payee is not true then
    raise exception using errcode = '42501',
      message = 'Le bon doit être payé avant sa réception';
  end if;
  if v_role = 'GESTIONNAIRE'
    and v_commande.reception_gestionnaire_autorisee is not true then
    raise exception using errcode = '42501',
      message = 'Réception non autorisée par le propriétaire';
  end if;
  select count(*) into v_candidates
  from public.commandes_fournisseurs_lignes as l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
    and l.qte_recue < l.qte_commandee
    and (p_ligne_id is null or l.id = p_ligne_id);
  if v_candidates > 1 then
    raise exception using errcode = '22023',
      message = 'Plusieurs lignes correspondent : sélectionnez la photo de l’article.';
  end if;
  select l.* into v_ligne from public.commandes_fournisseurs_lignes as l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
    and l.qte_recue < l.qte_commandee
    and (p_ligne_id is null or l.id = p_ligne_id)
  limit 1 for update;
  if v_ligne.id is null then
    if exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = p_commande_id and code = btrim(p_code)) then
      raise exception using errcode = '22023',
        message = 'Ligne absente ou quantité déjà reçue.';
    end if;
    raise exception using errcode = 'P0002',
      message = 'Cet article ne figure pas sur la commande';
  end if;
  update public.commandes_fournisseurs_lignes
    set qte_recue = qte_recue + 1
    where id = v_ligne.id returning * into v_ligne;
  update public.articles
    set quantite = quantite + 1, updated_at = clock_timestamp()
    where id = v_ligne.article_id returning quantite into v_stock;
  if v_stock is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  insert into public.mouvements_stock (
    article_id, employe_id, type, variation, reference_type, reference_id, motif
  ) values (
    v_ligne.article_id, v_employe_id, 'RECEPTION', 1,
    'COMMANDE_FOURNISSEUR', p_commande_id, 'Réception par scan'
  );
  update public.commandes_fournisseurs
    set statut = 'PARTIELLE', updated_at = clock_timestamp()
    where id = p_commande_id;
  return jsonb_build_object(
    'ligne_id', v_ligne.id, 'code', v_ligne.code, 'produit', v_ligne.produit,
    'qte_recue', v_ligne.qte_recue, 'qte_commandee', v_ligne.qte_commandee,
    'stock', v_stock
  );
end
$function$;
revoke all on function public.receptionner_commande_fournisseur_ligne(uuid, text, uuid)
  from public, anon, authenticated;
grant execute on function public.receptionner_commande_fournisseur_ligne(uuid, text, uuid)
  to authenticated;

create or replace function public.receptionner_ligne_commande(p_commande_id uuid, p_code text)
returns jsonb language sql security invoker set search_path = ''
as $function$
  select public.receptionner_commande_fournisseur_ligne(p_commande_id, p_code, null)
$function$;

notify pgrst, 'reload schema';