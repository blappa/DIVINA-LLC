create table public.commandes_vente_modifications (
  id uuid primary key default gen_random_uuid(),
  commande_id uuid not null,
  createur_id uuid not null,
  acteur_id uuid not null,
  acteur_nom text not null,
  avant jsonb not null,
  apres jsonb not null,
  created_at timestamptz not null default now()
);

create index commandes_vente_modifications_commande_idx
  on public.commandes_vente_modifications (commande_id, created_at, id);

alter table public.commandes_vente_modifications enable row level security;
revoke all on public.commandes_vente_modifications from public, anon, authenticated;
grant select on public.commandes_vente_modifications to authenticated;

create policy commandes_vente_modifications_lecture
  on public.commandes_vente_modifications for select to authenticated
  using (
    (select public.current_employe_role()) = 'PROPRIETAIRE'
    or (
      (select public.current_employe_role()) = 'GESTIONNAIRE'
      and createur_id = (select public.current_employe_id())
    )
  );

create function public.valider_commande_avec_modifications(
  p_commande_id uuid,
  p_frais_livraison integer,
  p_lignes jsonb,
  p_assignees uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
  if (select count(distinct value ->> 'code') from jsonb_array_elements(p_lignes))
    <> jsonb_array_length(p_lignes) then
    raise exception using errcode = '22023', message = 'Les codes articles doivent être uniques';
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

  for v_element in select value from jsonb_array_elements(p_lignes)
  loop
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
        or v_existante.quantite <> v_quantite or v_id = any(v_ids) then
        raise exception using errcode = '22023', message = 'Ligne de commande invalide';
      end if;
    else
      select * into v_article from public.articles
      where code = v_element ->> 'code' and actif is true;
      if v_article.id is null then
        raise exception using errcode = 'P0002', message = 'Article introuvable';
      end if;
      insert into public.commandes_vente_lignes (
        commande_id, article_id, code, produit, quantite, prix_unitaire, total, image_produit_url
      ) values (
        p_commande_id, v_article.id, v_article.code, v_article.nom, v_quantite,
        v_prix, (v_prix::bigint * v_quantite)::integer, v_article.image_url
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
$$;

revoke all on function public.valider_commande_avec_modifications(uuid, integer, jsonb, uuid[])
  from public, anon, authenticated;
grant execute on function public.valider_commande_avec_modifications(uuid, integer, jsonb, uuid[])
  to authenticated;