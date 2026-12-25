-- Les vendeurs et gestionnaires peuvent modifier leur proposition avant validation.
create or replace function public.modifier_commande_vente_en_attente_sans_remise(
  p_commande_id uuid,
  p_version timestamp with time zone,
  p_client text,
  p_telephone text,
  p_adresse text,
  p_frais integer,
  p_lignes jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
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
  v_prix_a_valider integer;
  v_prix_propose integer;
  v_prix_recu_client integer;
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

  select c.* into v_commande from public.commandes_vente c
  where c.id = p_commande_id
    and app_private.groupe_vente_visible(c.id, c.cree_par)
  for update;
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

    v_prix_a_valider := v_existante.prix_a_valider;
    v_prix_propose := v_existante.prix_propose;
    v_prix_recu_client := v_existante.prix_recu_client;
    if v_existante.id is not null then
      if v_role = 'PROPRIETAIRE' and v_commande.statut = 'A_VALIDER' then
        v_prix_a_valider := v_prix;
        v_prix := v_existante.prix_unitaire;
      elsif v_role <> 'PROPRIETAIRE' and v_prix <> v_existante.prix_unitaire then
        raise exception using errcode = '42501', message = 'Le prix ne peut être modifié que par le propriétaire';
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
      if v_role = 'PROPRIETAIRE' and v_commande.statut = 'A_VALIDER' then
        v_prix_a_valider := v_prix;
        v_prix := v_article.prix_vente;
      elsif v_role <> 'PROPRIETAIRE' and v_prix <> v_article.prix_vente then
        raise exception using errcode = '42501', message = 'Le prix ne peut être modifié que par le propriétaire';
      end if;
      v_photo := coalesce(v_ligne ->> 'photo_commande', v_article.image_url);
      if v_ligne ? 'photo_commande' then
        perform app_private.verifier_photo_ligne_commande(v_photo, v_code);
      end if;
    end if;
    if v_role in ('VENDEUR', 'GESTIONNAIRE')
      and v_commande.statut <> 'A_VALIDER'
      and v_ligne ? 'prix_recu_client' then
      raise exception using errcode = '42501',
        message = 'Le prix ne peut plus être proposé après validation';
    end if;
    if v_role in ('VENDEUR', 'GESTIONNAIRE')
      and v_commande.statut = 'A_VALIDER'
      and v_ligne ? 'prix_recu_client' then
      v_prix_propose := nullif(v_ligne ->> 'prix_recu_client', '')::integer;
      if v_prix_propose < 0 then
        raise exception using errcode = '22023', message = 'Prix de vente invalide';
      end if;
      if v_existante.id is null then
        v_prix_recu_client := coalesce(v_prix_propose, v_prix);
      elsif v_prix_propose is distinct from v_existante.prix_propose then
        v_prix_a_valider := null;
        v_prix_recu_client := case
          when v_prix_propose is null then v_existante.prix_unitaire
          else round(v_prix_propose::numeric *
            (100 - app_private.remise_article(v_existante.article_id)) / 100)::integer
        end;
      end if;
    end if;
    if v_prix::bigint * v_quantite > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de ligne trop élevé';
    end if;
    if v_existante.id is not null then
      update public.commandes_vente_lignes
      set quantite = v_quantite,
          prix_unitaire = v_prix,
          prix_a_valider = v_prix_a_valider,
          prix_propose = v_prix_propose,
          prix_recu_client = v_prix_recu_client,
          total = (v_prix::bigint * v_quantite)::integer,
          image_produit_url = v_photo
      where id = v_existante.id returning id into v_id;
    else
      insert into public.commandes_vente_lignes (
        commande_id, article_id, code, produit, quantite, prix_unitaire, total,
        image_produit_url, photo_proposition_url, photo_selection_client_url, prix_a_valider,
        prix_propose, prix_recu_client
      ) values (
        p_commande_id, v_article.id, v_article.code, v_article.nom, v_quantite,
        v_prix, (v_prix::bigint * v_quantite)::integer, v_photo,
        v_photos_client -> v_code ->> 'proposition', v_photos_client -> v_code ->> 'selection',
        v_prix_a_valider, v_prix_propose, coalesce(v_prix_recu_client, v_prix)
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

create or replace function public.valider_commande_vente(
  p_commande_id uuid,
  p_frais_livraison integer,
  p_lignes jsonb,
  p_assignees uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_prix integer;
  v_total bigint := 0;
  v_nb_assignees integer;
  v_prix_corriges boolean := false;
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
    and app_private.groupe_vente_visible(c.id, c.cree_par)
  for update;
  if v_commande.id is null or v_commande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000',
      message = 'Cette commande n’attend pas une validation';
  end if;

  select count(*) into v_nb_assignees
  from (
    select distinct assigned.id
    from unnest(p_assignees) as assigned(id)
    join public.employes as e on e.id = assigned.id
    where e.actif is true and e.role in ('GESTIONNAIRE', 'VENDEUR')
      and e.groupe_id is not distinct from coalesce(
        v_commande.groupe_id,
        (select createur.groupe_id from public.employes createur
         where createur.id = v_commande.cree_par)
      )
  ) as valid_assignees;
  if v_nb_assignees <> (
    select count(distinct assigned.id)
    from unnest(p_assignees) as assigned(id)
  ) then
    raise exception using errcode = '22023',
      message = 'Affectez uniquement des gestionnaires ou vendeurs actifs du groupe de la commande';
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
    v_prix_corriges := v_prix_corriges
      or v_prix is distinct from v_ligne.prix_recu_client;
    update public.commandes_vente_lignes
    set prix_propose = coalesce(prix_propose, prix_recu_client),
        prix_a_valider = null,
        prix_unitaire = v_prix, prix_recu_client = v_prix,
        total = (v_prix::bigint * quantite)::integer
    where id = v_ligne.id;
    v_total := v_total + v_prix::bigint * v_ligne.quantite;
  end loop;

  if v_total + p_frais_livraison::bigint > 2147483647 then
    raise exception using errcode = '22003', message = 'Total de commande trop élevé';
  end if;
  insert into public.commandes_vente_assignees (commande_id, employe_id)
  select p_commande_id, assigned.id
  from (select distinct unnest(p_assignees) as id) as assigned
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

  insert into public.notifications_commandes_vente
    (employe_id, commande_vente_id, type, message)
  select e.id, v_commande.id,
    case when e.id = any(p_assignees) then 'COMMANDE_A_LIVRER' else 'COMMANDE_VALIDEE' end,
    format('Commande %s validée. %sTotal : %s FCFA.%s',
      v_commande.reference,
      case
        when e.id <> v_commande.cree_par then ''
        when v_prix_corriges then 'Certains prix proposés ont été refusés et corrigés. '
        else 'Prix proposés acceptés. '
      end,
      v_commande.total,
      case when e.id = any(p_assignees) then ' En attente d’envoi en livraison.' else '' end)
  from public.employes as e
  where e.actif is true and (e.id = any(p_assignees) or e.id = v_commande.cree_par);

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
  select c.* into v_commande from public.commandes_vente c
  where c.id = p_commande_id
    and app_private.groupe_vente_visible(c.id, c.cree_par)
  for update;
  if v_commande.id is null or v_commande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000', message = 'Cette commande n’attend pas une validation';
  end if;
  select jsonb_build_object(
    'frais_livraison', v_commande.frais_livraison,
    'lignes', coalesce(jsonb_agg(
      jsonb_build_object('code', l.code, 'produit', l.produit,
        'quantite', l.quantite, 'prix_unitaire', l.prix_unitaire) ||
      case when l.prix_propose is not null then
        jsonb_build_object('prix_propose', l.prix_propose,
          'prix_propose_net', l.prix_recu_client)
      else '{}'::jsonb end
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
