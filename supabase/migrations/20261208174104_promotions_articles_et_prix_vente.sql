create table public.promotion_articles (
  promotion_id uuid not null references public.promotions(id) on delete cascade,
  article_id uuid not null references public.articles(id) on delete cascade,
  primary key (promotion_id, article_id)
);

create index promotion_articles_article_idx
  on public.promotion_articles (article_id, promotion_id);

alter table public.promotion_articles enable row level security;
revoke all on public.promotion_articles from public, anon, authenticated;
grant select, insert, update, delete on public.promotion_articles to authenticated;

create policy promotion_articles_lecture on public.promotion_articles
  for select to authenticated
  using ((select public.current_employe_role()) in ('PROPRIETAIRE', 'GESTIONNAIRE'));
create policy promotion_articles_gestion on public.promotion_articles
  for all to authenticated
  using ((select public.current_employe_role()) = 'PROPRIETAIRE')
  with check ((select public.current_employe_role()) = 'PROPRIETAIRE');

insert into public.promotion_articles(promotion_id, article_id)
select id, article_id from public.promotions where article_id is not null;

create function app_private.synchroniser_article_promotion()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if tg_op = 'INSERT' or new.article_id is distinct from old.article_id then
    delete from public.promotion_articles where promotion_id = new.id;
    if new.article_id is not null then
      insert into public.promotion_articles(promotion_id, article_id)
      values (new.id, new.article_id);
    end if;
  end if;
  return new;
end
$$;
create trigger synchroniser_article_promotion
  after insert or update of article_id on public.promotions
  for each row execute function app_private.synchroniser_article_promotion();

create function app_private.preserver_promotion_groupee()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_promotion uuid;
  v_articles uuid[];
begin
  for v_promotion in
    select id from public.promotions where article_id = old.id for update
  loop
    select array_agg(article_id order by article_id) into v_articles
    from public.promotion_articles
    where promotion_id = v_promotion and article_id <> old.id;
    if cardinality(v_articles) > 0 then
      update public.promotions set article_id = v_articles[1] where id = v_promotion;
      insert into public.promotion_articles(promotion_id, article_id)
      select v_promotion, id from unnest(v_articles) as articles(id)
      on conflict do nothing;
    end if;
  end loop;
  return old;
end
$$;

revoke all on function app_private.preserver_promotion_groupee() from public, anon, authenticated;
create trigger preserver_promotion_groupee
  before delete on public.articles
  for each row execute function app_private.preserver_promotion_groupee();

create function public.enregistrer_promotion_articles(
  p_id uuid, p_article_ids uuid[], p_titre text, p_description text,
  p_remise numeric, p_debut timestamptz, p_fin timestamptz, p_actif boolean
)
returns uuid language plpgsql security invoker set search_path = ''
as $$
declare
  v_id uuid;
  v_article_id uuid;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if nullif(btrim(p_titre), '') is null or p_remise is null
    or p_remise <= 0 or p_remise > 100 or p_actif is null then
    raise exception using errcode = '22023', message = 'Promotion invalide';
  end if;
  if coalesce(cardinality(p_article_ids), 0) > 0 then
    if array_position(p_article_ids, null) is not null
      or (select count(distinct id) from unnest(p_article_ids) as u(id)) <> cardinality(p_article_ids)
      or (select count(*) from public.articles where id = any(p_article_ids)) <> cardinality(p_article_ids) then
      raise exception using errcode = '22023', message = 'Sélection d’articles invalide';
    end if;
    v_article_id := p_article_ids[1];
  end if;

  if p_id is null then
    insert into public.promotions(article_id, titre, description, remise_pourcentage,
      debut, fin, actif, cree_par)
    values (v_article_id, btrim(p_titre), nullif(btrim(p_description), ''),
      p_remise, p_debut, p_fin, p_actif, public.current_employe_id())
    returning id into v_id;
  else
    update public.promotions set article_id = v_article_id, titre = btrim(p_titre),
      description = nullif(btrim(p_description), ''), remise_pourcentage = p_remise,
      debut = p_debut, fin = p_fin, actif = p_actif
    where id = p_id returning id into v_id;
    if v_id is null then
      raise exception using errcode = 'P0002', message = 'Promotion introuvable';
    end if;
  end if;
  delete from public.promotion_articles where promotion_id = v_id;
  insert into public.promotion_articles(promotion_id, article_id)
  select v_id, id from unnest(coalesce(p_article_ids, array[]::uuid[])) as u(id);
  return v_id;
end
$$;
revoke all on function public.enregistrer_promotion_articles(uuid, uuid[], text, text, numeric, timestamptz, timestamptz, boolean)
  from public, anon;
grant execute on function public.enregistrer_promotion_articles(uuid, uuid[], text, text, numeric, timestamptz, timestamptz, boolean)
  to authenticated;

create function app_private.remise_article(p_article_id uuid)
returns numeric language sql stable security invoker set search_path = ''
as $$
  select coalesce(max(p.remise_pourcentage), 0)
  from public.promotions p
  where p.actif is true
    and (p.debut is null or p.debut <= now())
    and (p.fin is null or p.fin > now())
    and (p.article_id is null or p.article_id = p_article_id or exists (
      select 1 from public.promotion_articles pa
      where pa.promotion_id = p.id and pa.article_id = p_article_id
    ));
$$;
revoke all on function app_private.remise_article(uuid) from public, anon, authenticated;

create function public.get_remises_articles()
returns table (code text, remise numeric)
language plpgsql stable security definer set search_path = ''
as $$
begin
  if auth.uid() is null or coalesce(public.current_employe_role(), '')
      not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
    with actives as (
      select p.id, p.article_id, p.remise_pourcentage
      from public.promotions p
      where p.actif is true
        and (p.debut is null or p.debut <= now())
        and (p.fin is null or p.fin > now())
    ), remises as (
      select a.id as article_id, p.remise_pourcentage
      from public.articles a cross join actives p
      where a.actif is true and p.article_id is null
      union all
      select p.article_id, p.remise_pourcentage
      from actives p where p.article_id is not null
      union all
      select pa.article_id, p.remise_pourcentage
      from actives p join public.promotion_articles pa on pa.promotion_id = p.id
    )
    select a.code, max(r.remise_pourcentage)
    from remises r join public.articles a on a.id = r.article_id
    where a.actif is true
    group by a.code
    having max(r.remise_pourcentage) > 0;
end
$$;
revoke all on function public.get_remises_articles() from public, anon;
grant execute on function public.get_remises_articles() to authenticated;

create function app_private.appliquer_remises_nouvelles_lignes(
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
      set prix_unitaire = v_prix, total = (v_prix::bigint * quantite)::integer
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
revoke all on function app_private.appliquer_remises_nouvelles_lignes(uuid, uuid[])
  from public, anon, authenticated;

alter function app_private.creer_commande_vente_pour_employe_base(uuid, text, text, text, integer, jsonb, uuid[])
  rename to creer_commande_vente_pour_employe_sans_remise;

create function app_private.creer_commande_vente_pour_employe_base(
  p_createur uuid, p_client text, p_client_telephone text, p_adresse_livraison text,
  p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[]
)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  v_resultat jsonb;
  v_commande public.commandes_vente%rowtype;
begin
  v_resultat := app_private.creer_commande_vente_pour_employe_sans_remise(
    p_createur, p_client, p_client_telephone, p_adresse_livraison,
    p_frais_livraison, p_lignes, p_assignees
  );
  perform app_private.appliquer_remises_nouvelles_lignes(
    (v_resultat ->> 'id')::uuid, array[]::uuid[]
  );
  select * into v_commande from public.commandes_vente
  where id = (v_resultat ->> 'id')::uuid;
  return v_resultat || jsonb_build_object(
    'montant_marchandise', v_commande.montant_marchandise,
    'total', v_commande.total
  );
end
$$;
revoke all on function app_private.creer_commande_vente_pour_employe_base(uuid, text, text, text, integer, jsonb, uuid[])
  from public, anon, authenticated;

alter function public.modifier_commande_vente_en_attente(uuid, timestamptz, text, text, text, integer, jsonb)
  rename to modifier_commande_vente_en_attente_sans_remise;
revoke all on function public.modifier_commande_vente_en_attente_sans_remise(uuid, timestamptz, text, text, text, integer, jsonb)
  from public, anon, authenticated;

create function public.modifier_commande_vente_en_attente(
  p_commande_id uuid, p_version timestamptz, p_client text, p_telephone text,
  p_adresse text, p_frais integer, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  v_ids uuid[];
begin
  select coalesce(array_agg(id), array[]::uuid[]) into v_ids
  from public.commandes_vente_lignes where commande_id = p_commande_id;
  perform public.modifier_commande_vente_en_attente_sans_remise(
    p_commande_id, p_version, p_client, p_telephone, p_adresse, p_frais, p_lignes
  );
  perform app_private.appliquer_remises_nouvelles_lignes(p_commande_id, v_ids);
end
$$;
revoke all on function public.modifier_commande_vente_en_attente(uuid, timestamptz, text, text, text, integer, jsonb)
  from public, anon;
grant execute on function public.modifier_commande_vente_en_attente(uuid, timestamptz, text, text, text, integer, jsonb)
  to authenticated;

alter function public.valider_commande_avec_modifications(uuid, integer, jsonb, uuid[])
  rename to valider_commande_avec_modifications_sans_remise;
revoke all on function public.valider_commande_avec_modifications_sans_remise(uuid, integer, jsonb, uuid[])
  from public, anon, authenticated;

create function public.valider_commande_avec_modifications(
  p_commande_id uuid, p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[]
)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  v_element jsonb;
  v_lignes jsonb := '[]'::jsonb;
  v_remise numeric;
  v_prix integer;
begin
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    return public.valider_commande_avec_modifications_sans_remise(
      p_commande_id, p_frais_livraison, p_lignes, p_assignees
    );
  end if;
  for v_element in select value from jsonb_array_elements(p_lignes) loop
    if nullif(v_element ->> 'id', '') is null then
      select app_private.remise_article(id) into v_remise
      from public.articles where code = v_element ->> 'code' and actif is true;
      v_prix := (v_element ->> 'prix_unitaire')::integer;
      if coalesce(v_remise, 0) > 0 and v_prix is not null and v_prix >= 0 then
        v_element := jsonb_set(v_element, '{prix_unitaire}',
          to_jsonb(round(v_prix::numeric * (100 - v_remise) / 100)::integer));
      end if;
    end if;
    v_lignes := v_lignes || jsonb_build_array(v_element);
  end loop;
  return public.valider_commande_avec_modifications_sans_remise(
    p_commande_id, p_frais_livraison, v_lignes, p_assignees
  );
end
$$;
revoke all on function public.valider_commande_avec_modifications(uuid, integer, jsonb, uuid[])
  from public, anon;
grant execute on function public.valider_commande_avec_modifications(uuid, integer, jsonb, uuid[])
  to authenticated;

create or replace function public.enregistrer_vente(
  p_code text, p_qte integer, p_client text default 'Client'
)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  v_employe public.employes%rowtype;
  v_article public.articles%rowtype;
  v_vente public.ventes%rowtype;
  v_prix integer;
begin
  select * into v_employe from public.employes
  where auth_user_id = auth.uid() and actif is true limit 1;
  if v_employe.id is null or v_employe.role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_qte is null or p_qte <= 0 then
    raise exception using errcode = '22023', message = 'La quantité doit être positive';
  end if;
  select * into v_article from public.articles where code = p_code for update;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if v_article.quantite < p_qte then
    raise exception using errcode = '23514', message = 'Stock insuffisant';
  end if;
  v_prix := round(v_article.prix_vente::numeric *
    (100 - app_private.remise_article(v_article.id)) / 100)::integer;
  update public.articles set quantite = quantite - p_qte where id = v_article.id;
  insert into public.ventes (
    vendeuse_id, vendeuse, produit, qte, total, client, cout, article_code, image_produit_url
  ) values (
    v_employe.id, v_employe.prenom, v_article.nom, p_qte, v_prix * p_qte,
    coalesce(nullif(btrim(p_client), ''), 'Client'),
    v_article.prix_achat * p_qte, v_article.code, v_article.image_url
  ) returning * into v_vente;
  return to_jsonb(v_vente);
end
$$;

notify pgrst, 'reload schema';