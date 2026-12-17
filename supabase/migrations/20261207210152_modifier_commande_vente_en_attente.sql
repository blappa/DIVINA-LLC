create function public.modifier_commande_vente_en_attente(
  p_commande_id uuid,
  p_version timestamptz,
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
  v_quantite integer;
  v_prix integer;
  v_marchandise bigint := 0;
  v_codes text[] := array[]::text[];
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
  if exists (
    select 1 from public.commandes_vente_lignes
    where commande_id = p_commande_id group by code having count(*) > 1
  ) then
    raise exception using errcode = '55000', message = 'La commande contient des articles en double.';
  end if;

  for v_ligne in select value from jsonb_array_elements(p_lignes) loop
    v_code := nullif(btrim(v_ligne ->> 'code'), '');
    v_quantite := (v_ligne ->> 'quantite')::integer;
    v_prix := (v_ligne ->> 'prix_unitaire')::integer;
    if v_code is null or v_code = any(v_codes) or v_quantite is null
      or v_quantite <= 0 or v_prix is null or v_prix < 0 then
      raise exception using errcode = '22023', message = 'Article, quantité ou prix invalide';
    end if;
    v_codes := array_append(v_codes, v_code);
    select * into v_existante from public.commandes_vente_lignes
    where commande_id = p_commande_id and code = v_code for update;
    if found then
      if v_role <> 'PROPRIETAIRE' and v_prix <> v_existante.prix_unitaire then
        raise exception using errcode = '42501', message = 'Seul le propriétaire peut modifier les prix';
      end if;
      if v_prix::bigint * v_quantite > 2147483647 then
        raise exception using errcode = '22003', message = 'Total de ligne trop élevé';
      end if;
      update public.commandes_vente_lignes
      set quantite = v_quantite, prix_unitaire = v_prix,
          total = (v_prix::bigint * v_quantite)::integer
      where id = v_existante.id;
    else
      select * into v_article from public.articles where code = v_code and actif is true;
      if not found then
        raise exception using errcode = 'P0002', message = format('Article %s introuvable', v_code);
      end if;
      if v_role <> 'PROPRIETAIRE' and v_prix <> v_article.prix_vente then
        raise exception using errcode = '42501', message = 'Seul le propriétaire peut modifier les prix';
      end if;
      if v_prix::bigint * v_quantite > 2147483647 then
        raise exception using errcode = '22003', message = 'Total de ligne trop élevé';
      end if;
      insert into public.commandes_vente_lignes (
        commande_id, article_id, code, produit, quantite, prix_unitaire, total, image_produit_url
      ) values (
        p_commande_id, v_article.id, v_article.code, v_article.nom, v_quantite,
        v_prix, (v_prix::bigint * v_quantite)::integer, v_article.image_url
      );
    end if;
    v_marchandise := v_marchandise + v_prix::bigint * v_quantite;
    if v_marchandise + p_frais::bigint > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de commande trop élevé';
    end if;
  end loop;
  delete from public.commandes_vente_lignes
  where commande_id = p_commande_id and not (code = any(v_codes));
  update public.commandes_vente
  set client = btrim(p_client), client_telephone = nullif(btrim(coalesce(p_telephone, '')), ''),
      adresse_livraison = btrim(p_adresse), frais_livraison = p_frais,
      montant_marchandise = v_marchandise::integer,
      total = (v_marchandise + p_frais)::integer, updated_at = clock_timestamp()
  where id = p_commande_id;
end
$function$;

revoke all on function public.modifier_commande_vente_en_attente(uuid, timestamptz, text, text, text, integer, jsonb)
  from public, anon, authenticated;
grant execute on function public.modifier_commande_vente_en_attente(uuid, timestamptz, text, text, text, integer, jsonb)
  to authenticated;

notify pgrst, 'reload schema';