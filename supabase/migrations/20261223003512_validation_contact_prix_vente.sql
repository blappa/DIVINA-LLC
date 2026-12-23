-- Le tarif de référence détermine le total jusqu'à la validation.
-- La proposition de l'auteur reste consultable après la décision.
alter table public.commandes_vente_lignes
  add column prix_propose integer check (prix_propose >= 0),
  add column prix_a_valider integer check (prix_a_valider >= 0);
alter table public.notifications_commandes_vente
  drop constraint if exists notifications_commandes_vente_type_check;
alter table public.notifications_commandes_vente
  add constraint notifications_commandes_vente_type_check check (
    type in ('COMMANDE_A_LIVRER', 'COMMANDE_A_VALIDER', 'RETOUR_A_VALIDER',
      'RETOUR_AUTORISE', 'RETOUR_REFUSE', 'RETOUR_TERMINE',
      'COMMANDE_ANNULEE', 'CONTACT_CLIENT_A_VALIDER', 'COMMANDE_VALIDEE')
  );
-- Un numéro en attente ne doit jamais être exposé dans la commande.
create or replace function app_private.proteger_contact_commande_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
begin
  if tg_op = 'INSERT' then
    if auth.uid() is not null and v_role is distinct from 'PROPRIETAIRE'
       and new.contact_gestionnaire_autorise then
      raise exception using errcode = '42501', message = 'Seul le propriétaire peut autoriser le contact.';
    end if;
    if auth.uid() is not null and v_role is distinct from 'PROPRIETAIRE'
       and nullif(btrim(coalesce(new.client_telephone, '')), '') is not null then
      raise exception using errcode = '42501', message = 'Le numéro doit être validé par le propriétaire.';
    end if;
    return new;
  end if;

  if new.client_telephone is distinct from old.client_telephone then
    if auth.uid() is not null and v_role is distinct from 'PROPRIETAIRE' then
      raise exception using errcode = '42501', message = 'Le numéro doit être validé par le propriétaire.';
    end if;
    new.contact_gestionnaire_autorise := false;
    delete from app_private.demandes_contact_commande_vente where commande_id = old.id;
    delete from public.notifications_commandes_vente
    where commande_vente_id = old.id and type = 'CONTACT_CLIENT_A_VALIDER';
  elsif auth.uid() is not null and v_role is distinct from 'PROPRIETAIRE'
        and new.contact_gestionnaire_autorise is distinct from old.contact_gestionnaire_autorise then
    raise exception using errcode = '42501', message = 'Seul le propriétaire peut autoriser le contact.';
  end if;
  if new.contact_gestionnaire_autorise
     and nullif(btrim(coalesce(new.client_telephone, '')), '') is null then
    raise exception using errcode = '22023', message = 'Le numéro du client est requis.';
  end if;
  return new;
end
$function$;
create or replace function app_private.definir_prix_recu_commande()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.prix_propose is not null then
    new.prix_recu_client := new.prix_propose;
  elsif new.prix_recu_client = 0 then
    new.prix_recu_client := new.prix_unitaire;
  end if;
  return new;
end
$function$;
-- Le numéro proposé ne devient un contact qu'après la décision du propriétaire.
create function app_private.proposer_contact_vente(
  p_commande uuid, p_telephone text, p_auteur uuid
)
returns void language plpgsql security invoker set search_path = ''
as $function$
begin
  insert into app_private.demandes_contact_commande_vente
    (commande_id, telephone, demandeur_id)
  values (p_commande, p_telephone, p_auteur)
  on conflict (commande_id) do update
    set telephone = excluded.telephone, demandeur_id = excluded.demandeur_id,
        created_at = now();
  delete from public.notifications_commandes_vente
  where commande_vente_id = p_commande and type = 'CONTACT_CLIENT_A_VALIDER';
  insert into public.notifications_commandes_vente
    (employe_id, commande_vente_id, type, message)
  select e.id, c.id, 'CONTACT_CLIENT_A_VALIDER',
    format('Un numéro de client attend votre validation pour la commande %s.', c.reference)
  from public.employes e cross join public.commandes_vente c
  where c.id = p_commande and e.role = 'PROPRIETAIRE' and e.actif is true;
end
$function$;
revoke all on function app_private.proposer_contact_vente(uuid, text, uuid)
  from public, anon, authenticated;
-- Code commun aux ventes avec ou sans photos et aux catalogues.
-- Inscrire la proposition à l'insertion, car plusieurs lignes peuvent
-- partager le même code article et avoir des prix différents.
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
  v_proposition integer;
  v_telephone text := nullif(btrim(p_client_telephone), '');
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
    v_reference, p_createur, btrim(p_client),
    case when v_role = 'PROPRIETAIRE' then v_telephone end,
    btrim(p_adresse_livraison), case when v_role = 'PROPRIETAIRE' then 'EN_ATTENTE' else 'A_VALIDER' end,
    case when v_role = 'PROPRIETAIRE' then p_assignees[1] else null end, 0, 0, p_frais_livraison
  ) returning * into v_commande;
  if v_role in ('VENDEUR', 'GESTIONNAIRE') and v_telephone is not null then
    perform app_private.proposer_contact_vente(v_commande.id, v_telephone, p_createur);
  end if;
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
    v_proposition := null;
    if v_role = 'PROPRIETAIRE' and nullif(v_ligne ->> 'prix_unitaire', '') is not null then
      v_prix := (v_ligne ->> 'prix_unitaire')::integer;
    elsif v_role in ('VENDEUR', 'GESTIONNAIRE') then
      v_proposition := nullif(v_ligne ->> 'prix_recu_client', '')::integer;
      -- Les anciennes versions envoient 0 pour un champ non renseigné.
      if v_proposition = 0 and v_ligne -> 'prix_saisi' is distinct from 'true'::jsonb then
        v_proposition := null;
      end if;
      if v_proposition < 0 then
        raise exception using errcode = '22023', message = 'Prix de vente invalide';
      end if;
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
      image_produit_url, archive_confirme, prix_propose
    ) values (
      v_commande.id, v_article.id, v_article.code, v_article.nom,
      v_quantite, v_prix, (v_prix::bigint * v_quantite)::integer,
      coalesce(v_ligne ->> 'photo_commande', v_article.image_url), not v_article.actif,
      v_proposition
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
create or replace function app_private.appliquer_remises_nouvelles_lignes(
  p_commande_id uuid, p_lignes_existantes uuid[]
)
returns void language plpgsql security invoker set search_path = ''
as $$
declare
  v_ligne public.commandes_vente_lignes%rowtype;
  v_remise numeric;
  v_prix integer;
  v_total bigint;
begin
  for v_ligne in
    select * from public.commandes_vente_lignes
    where commande_id = p_commande_id and not (id = any(p_lignes_existantes))
    for update
  loop
    v_remise := app_private.remise_article(v_ligne.article_id);
    if v_remise > 0 then
      v_prix := round(v_ligne.prix_unitaire::numeric * (100 - v_remise) / 100)::integer;
      update public.commandes_vente_lignes
      set prix_unitaire = v_prix, prix_recu_client = coalesce(v_ligne.prix_propose, v_prix),
          prix_a_valider = round(v_ligne.prix_a_valider::numeric * (100 - v_remise) / 100)::integer,
          total = (v_prix::bigint * quantite)::integer
      where id = v_ligne.id;
    end if;
  end loop;
  select coalesce(sum(total), 0) into v_total
  from public.commandes_vente_lignes where commande_id = p_commande_id;
  update public.commandes_vente
  set montant_marchandise = v_total::integer,
      total = (v_total + frais_livraison)::integer
  where id = p_commande_id;
end
$$;
-- Conserver la vente directe au tarif normal. Une dérogation de prix
-- attend la décision du propriétaire, même si la vente directe est active.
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
    and not exists (
      select 1 from public.commandes_vente_lignes l
      where l.commande_id = v_id and l.prix_unitaire <> l.prix_recu_client
    )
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
-- Le menu Modifier enregistre la correction du propriétaire à part.
-- Seule la validation peut remplacer le prix servant au total.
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
  v_prix_a_valider integer;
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

    v_prix_a_valider := v_existante.prix_a_valider;
    if v_existante.id is not null then
      if v_role = 'PROPRIETAIRE' and v_commande.statut = 'A_VALIDER' then
        v_prix_a_valider := v_prix;
        v_prix := v_existante.prix_unitaire;
      elsif v_prix <> v_existante.prix_unitaire then
        raise exception using errcode = '42501', message = 'Le prix ne peut être modifié que par le propriétaire avant validation';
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
      elsif v_prix <> v_article.prix_vente then
        raise exception using errcode = '42501', message = 'Le prix ne peut être modifié que par le propriétaire avant validation';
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
      set quantite = v_quantite, prix_a_valider = v_prix_a_valider,
          total = (v_prix::bigint * v_quantite)::integer, image_produit_url = v_photo
      where id = v_existante.id returning id into v_id;
    else
      insert into public.commandes_vente_lignes (
        commande_id, article_id, code, produit, quantite, prix_unitaire, total,
        image_produit_url, photo_proposition_url, photo_selection_client_url, prix_a_valider
      ) values (
        p_commande_id, v_article.id, v_article.code, v_article.nom, v_quantite,
        v_prix, (v_prix::bigint * v_quantite)::integer, v_photo,
        v_photos_client -> v_code ->> 'proposition', v_photos_client -> v_code ->> 'selection',
        v_prix_a_valider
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
-- Une édition avec un numéro masqué ne doit pas effacer le numéro validé.
create or replace function public.modifier_commande_vente_en_attente(
  p_commande_id uuid, p_version timestamptz, p_client text, p_telephone text,
  p_adresse text, p_frais integer, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_ids uuid[];
  v_telephone text;
begin
  select client_telephone into v_telephone from public.commandes_vente
  where id = p_commande_id for update;
  if public.current_employe_role() = 'PROPRIETAIRE' then
    v_telephone := coalesce(nullif(btrim(p_telephone), ''), v_telephone);
  end if;
  select coalesce(array_agg(id), array[]::uuid[]) into v_ids
  from public.commandes_vente_lignes where commande_id = p_commande_id;
  perform public.modifier_commande_vente_en_attente_sans_remise(
    p_commande_id, p_version, p_client, v_telephone, p_adresse, p_frais, p_lignes
  );
  perform app_private.appliquer_remises_nouvelles_lignes(p_commande_id, v_ids);
  if public.current_employe_role() in ('VENDEUR', 'GESTIONNAIRE')
    and nullif(btrim(p_telephone), '') is not null then
    perform app_private.proposer_contact_vente(
      p_commande_id, btrim(p_telephone), public.current_employe_id()
    );
  end if;
end
$function$;
-- Les boucles historiques par code écrasaient les prix de lignes distinctes.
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
  v_commande public.commandes_vente%rowtype;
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
  v_montant_reel bigint;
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
-- Ne jamais remplacer le prix d'origine par la correction du propriétaire.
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
$function$;
-- Le créateur reçoit une décision même si la livraison est confiée à
-- quelqu'un d'autre. Un créateur affecté reçoit une seule notification.
-- Le rejet est déjà notifié par rejeter_commande_vente_a_valider.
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

  select count(*) into v_nb_assignees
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
        when exists (
          select 1 from public.commandes_vente_lignes l
          where l.commande_id = p_commande_id and l.prix_propose <> l.prix_unitaire
        ) then 'Certains prix proposés ont été refusés et corrigés. '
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
notify pgrst, 'reload schema';
-- Horaires d’acceptation annoncés et appliqués en heure du Cameroun.
create or replace function app_private.horaire_acceptation_livreur(p_instant timestamptz)
returns boolean language sql stable set search_path = ''
as $function$
  select (p_instant at time zone 'Africa/Douala')::time >= time '06:00'
    and (p_instant at time zone 'Africa/Douala')::time < time '15:00'
$function$;
revoke all on function app_private.horaire_acceptation_livreur(timestamptz)
  from public, anon, authenticated;
create or replace function app_private.actualiser_message_offre_livraison()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_reference text;
begin
  if new.type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE') then
    select c.reference into strict v_reference
    from public.commandes_vente as c where c.id = new.commande_id;
    new.message := format(
      'Commande %s disponible pendant 1 heure. Après acceptation, le retrait doit être confirmé dans les 2 heures, puis la livraison effectuée en 4 heures. Les livreurs peuvent accepter de 6 h à 15 h, heure du Cameroun.',
      v_reference
    );
  end if;
  return new;
end
$function$;
update public.notifications_livraisons as n
set message = format(
  'Commande %s disponible pendant 1 heure. Après acceptation, le retrait doit être confirmé dans les 2 heures, puis la livraison effectuée en 4 heures. Les livreurs peuvent accepter de 6 h à 15 h, heure du Cameroun.',
  c.reference
)
from public.commandes_vente as c
where c.id = n.commande_id and n.notifie_le is null
  and n.type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE');
create or replace function app_private.preparer_retrait_livraison()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if old.statut = 'A_ACCEPTER' and new.statut = 'EN_COURS' then
    if exists (select 1 from public.employes as e
      where e.id = new.livreur_id and e.role = 'LIVREUR')
      and not app_private.horaire_acceptation_livreur(clock_timestamp()) then
      raise exception using errcode = '55000',
        message = 'Les livreurs peuvent accepter une commande de 6 h à 15 h, heure du Cameroun';
    end if;
    if new.livreur_id = old.livreur_retrait_expire_id then
      raise exception using errcode = '55000',
        message = 'Cette commande a été remise en attente pour un autre livreur après expiration du retrait';
    end if;
    new.livreur_retrait_expire_id := null;
    new.livrer_avant := null;
    new.retrait_confirme_le := null;
    new.retrait_confirme_par := null;
    delete from public.scans_retrait_livraison as s
    using public.commandes_vente_lignes as l
    where s.ligne_id = l.id and l.commande_id = new.commande_id;
  end if;
  if old.statut = 'EN_COURS' and old.retrait_confirme_le is null
    and new.retrait_confirme_le is not null
    and coalesce(old.acceptee_le, old.affectee_le) + interval '2 hours' <= clock_timestamp() then
    raise exception using errcode = '55000',
      message = 'Le délai de deux heures pour confirmer le retrait est dépassé';
  end if;
  if old.statut <> 'LIVREE' and new.statut = 'LIVREE'
    and old.retrait_confirme_le is null then
    raise exception using errcode = '55000',
      message = 'Scannez les articles et confirmez le retrait avant la livraison';
  end if;
  return new;
end
$function$;
notify pgrst, 'reload schema';
