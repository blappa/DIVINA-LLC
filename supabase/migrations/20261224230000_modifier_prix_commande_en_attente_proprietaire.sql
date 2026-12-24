-- Permet au propriétaire de modifier les prix de vente lors de l'édition
-- d'une commande de vente au statut EN_ATTENTE.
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
    if v_prix::bigint * v_quantite > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de ligne trop élevé';
    end if;
    if v_existante.id is not null then
      update public.commandes_vente_lignes
      set quantite = v_quantite,
          prix_unitaire = v_prix,
          prix_a_valider = v_prix_a_valider,
          total = (v_prix::bigint * v_quantite)::integer,
          image_produit_url = v_photo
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
