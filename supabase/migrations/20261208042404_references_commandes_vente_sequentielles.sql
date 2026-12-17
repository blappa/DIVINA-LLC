begin;

lock table public.commandes_vente in share row exclusive mode;

create table app_private.compteur_commandes_vente (
  id boolean primary key default true check (id),
  dernier_numero bigint not null check (dernier_numero between 0 and 9999999999999)
);

revoke all on app_private.compteur_commandes_vente from public, anon, authenticated;

insert into app_private.compteur_commandes_vente (id, dernier_numero)
select true, coalesce(max(
  substring(reference from 4 for 6)::bigint * 10000000
    + substring(reference from 11 for 7)::bigint
), 0)
from public.commandes_vente
where reference ~ '^CV-[0-9]{6}-[0-9]{7}$';

create function app_private.prochaine_reference_commande_vente()
returns text
language plpgsql
set search_path = ''
as $function$
declare
  v_numero bigint;
begin
  update app_private.compteur_commandes_vente
  set dernier_numero = dernier_numero + 1
  where id and dernier_numero < 9999999999999
  returning dernier_numero into v_numero;

  if v_numero is null then
    raise exception using errcode = '22003',
      message = 'Compteur de commandes indisponible ou épuisé';
  end if;

  return 'CV-' || lpad((v_numero / 10000000)::text, 6, '0')
    || '-' || lpad((v_numero % 10000000)::text, 7, '0');
end
$function$;

revoke all on function app_private.prochaine_reference_commande_vente()
  from public, anon, authenticated;

create or replace function app_private.creer_commande_vente_pour_employe_base(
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

  v_reference := app_private.prochaine_reference_commande_vente();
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

commit;

