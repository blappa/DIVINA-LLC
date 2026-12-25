create table app_private.publicite_articles_publics (
  id uuid primary key default gen_random_uuid(),
  publicite_id uuid not null
    references app_private.publicites_recus(publicite_id) on delete cascade,
  article_id uuid not null references public.articles(id) on delete cascade,
  unique (publicite_id, article_id)
);

create table app_private.publicite_photos_publiques (
  id uuid primary key default gen_random_uuid(),
  article_public_id uuid not null
    references app_private.publicite_articles_publics(id) on delete cascade,
  photo_id uuid not null references public.photos_articles(id) on delete cascade,
  unique (article_public_id, photo_id)
);

create table app_private.demandes_publicitaires (
  id uuid primary key default gen_random_uuid(),
  reference text not null unique default
    ('DPC-' || upper(replace(gen_random_uuid()::text, '-', ''))),
  publicite_id uuid not null
    references app_private.publicites_recus(publicite_id) on delete restrict,
  cle_soumission uuid not null,
  selection jsonb not null,
  client text not null,
  telephone text not null,
  note text,
  statut text not null default 'NOUVELLE'
    check (statut in ('NOUVELLE', 'EN_COURS', 'CONVERTIE', 'ANNULEE')),
  total integer not null check (total >= 0),
  cree_le timestamptz not null default now(),
  commande_creee_id uuid unique
    references public.commandes_vente(id) on delete restrict,
  unique (publicite_id, cle_soumission),
  check ((statut = 'CONVERTIE') = (commande_creee_id is not null))
);

create index demandes_publicitaires_publicite_date_idx
  on app_private.demandes_publicitaires(publicite_id, cree_le desc, id);

create table app_private.demandes_publicitaires_lignes (
  id uuid primary key default gen_random_uuid(),
  demande_id uuid not null
    references app_private.demandes_publicitaires(id) on delete restrict,
  article_id uuid not null references public.articles(id) on delete restrict,
  photo_chemin text not null,
  nom text not null,
  quantite integer not null check (quantite between 1 and 100),
  prix_initial integer not null check (prix_initial >= 0),
  remise_pourcentage numeric not null check (remise_pourcentage between 0 and 100),
  prix_unitaire integer not null check (prix_unitaire >= 0),
  total integer not null check (
    total::bigint = prix_unitaire::bigint * quantite
  )
);

create index demandes_publicitaires_lignes_demande_idx
  on app_private.demandes_publicitaires_lignes(demande_id, id);

create table public.notifications_demandes_publicitaires (
  id uuid primary key default gen_random_uuid(),
  demande_id uuid not null
    references app_private.demandes_publicitaires(id) on delete cascade,
  employe_id uuid not null references public.employes(id) on delete cascade,
  groupe_id uuid not null references public.groupes(id) on delete restrict,
  message text not null,
  cree_le timestamptz not null default now(),
  lue_le timestamptz,
  unique (demande_id, employe_id)
);

create index notifications_demandes_publicitaires_destinataire_idx
  on public.notifications_demandes_publicitaires(employe_id, cree_le desc);
alter table public.notifications_demandes_publicitaires enable row level security;
revoke all on public.notifications_demandes_publicitaires from public, anon, authenticated;
grant select on public.notifications_demandes_publicitaires to authenticated;
create policy notifications_demandes_publicitaires_lecture
  on public.notifications_demandes_publicitaires for select to authenticated
  using (
    employe_id = (select public.current_employe_id())
    and app_private.groupe_publicite_accessible(groupe_id)
  );

create or replace function app_private.notification_cible_active(
  p_type text, p_element_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  case p_type
    when 'commande', 'vente', 'livraison' then
      return exists (
        select 1 from public.commandes_vente c
        where c.id = p_element_id and c.archive_le is null
      );
    when 'achat', 'bon_commande', 'commande_fournisseur' then
      return exists (
        select 1 from public.commandes_fournisseurs c
        where c.id = p_element_id and c.archive_le is null
          and c.supprime_le is null and c.statut <> 'ANNULEE'
      );
    when 'simulation' then
      return exists (
        select 1 from public.simulations_objectif s
        where s.id = p_element_id and s.archive_le is null and s.supprime_le is null
      );
    when 'approvisionnement' then
      return exists (
        select 1 from public.demandes_approvisionnement d
        join public.articles a on a.id = d.article_id
        where d.id = p_element_id and d.archive_le is null and a.actif is true
      );
    when 'depense' then
      return exists (select 1 from public.depenses d where d.id = p_element_id);
    when 'code_barres' then
      return exists (
        select 1 from public.notifications_employes n
        join public.articles a on a.id = n.article_id
        where n.id = p_element_id and a.actif is true
      );
    when 'demande_code_barres' then
      return exists (
        select 1 from public.notifications_demandes_code_barres n
        where n.id = p_element_id
      );
    when 'demande_publicite' then
      return exists (
        select 1 from public.notifications_demandes_publicitaires n
        join public.employes e on e.id = n.employe_id and e.actif is true
        where n.id = p_element_id and e.groupe_id = n.groupe_id
      );
    when 'reimpression', 'impression' then
      return exists (
        select 1 from public.demandes_reimpression_etiquette r
        join public.articles a on a.id = r.article_id
        where r.id = p_element_id and r.statut = 'A_IMPRIMER'
          and a.actif is true
      );
    else
      return true;
  end case;
end
$function$;

create function app_private.notification_demande_publicitaire_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  perform app_private.mettre_push_en_file(
    new.employe_id, new.id, 'demande_publicite', new.id,
    interval '1 day', 'DEMANDE_PUBLICITAIRE'
  );
  return new;
end
$function$;
revoke all on function app_private.notification_demande_publicitaire_push()
  from public, anon, authenticated;
create trigger notification_demande_publicitaire_push
after insert on public.notifications_demandes_publicitaires
for each row execute function app_private.notification_demande_publicitaire_push();

alter table app_private.publicite_articles_publics enable row level security;
alter table app_private.publicite_photos_publiques enable row level security;
alter table app_private.demandes_publicitaires enable row level security;
alter table app_private.demandes_publicitaires_lignes enable row level security;
revoke all on app_private.publicite_articles_publics,
  app_private.publicite_photos_publiques,
  app_private.demandes_publicitaires,
  app_private.demandes_publicitaires_lignes
  from public, anon, authenticated;

create function public.get_donnees_recu_public(p_jeton text, p_page integer default 0)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_lien app_private.publicites_recus%rowtype;
  v_recu app_private.recus_publics_instantanes%rowtype;
  v_statut text;
  v_prix_reference numeric;
  v_categories text[];
  v_articles uuid[];
  v_resultat jsonb;
  v_plus boolean;
begin
  if p_jeton is null or p_jeton !~ '^[0-9a-f]{64}$'
    or p_page is null or p_page < 0 or p_page > 500 then
    raise exception using errcode = '22023', message = 'Lien invalide.';
  end if;
  select * into v_lien from app_private.publicites_recus p
  where p.jeton = p_jeton and p.revoque_le is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Lien indisponible.';
  end if;
  if v_lien.lectures_debut > now() - interval '1 minute'
    and v_lien.lectures_nombre >= 120 then
    raise exception using errcode = 'P0001', message = 'Veuillez patienter avant de réessayer.';
  end if;
  update app_private.publicites_recus
  set lectures_debut = case
        when lectures_debut <= now() - interval '1 minute' then now()
        else lectures_debut
      end,
      lectures_nombre = case
        when lectures_debut <= now() - interval '1 minute' then 1
        else lectures_nombre + 1
      end
  where publicite_id = v_lien.publicite_id;
  if v_lien.commande_id is not null then
    select * into v_recu from app_private.recus_publics_instantanes
    where commande_id = v_lien.commande_id;
    if not found then
      raise exception using errcode = 'P0002', message = 'Reçu indisponible.';
    end if;
    select c.statut into v_statut from public.commandes_vente c
    where c.id = v_lien.commande_id;
    select avg((ligne.value ->> 'prix_recu_client')::numeric)
    into v_prix_reference from jsonb_array_elements(v_recu.lignes) ligne(value);
    select array_agg(distinct a.categorie) into v_categories
    from public.commandes_vente_lignes l
    join public.articles a on a.id = l.article_id
    where l.commande_id = v_lien.commande_id;
  else
    select array_agg(distinct a.categorie), avg(a.prix_vente::numeric)
    into v_categories, v_prix_reference
    from public.publicite_articles pa
    join public.articles a on a.code = pa.article_code
    where pa.publicite_id = v_lien.publicite_id;
  end if;

  select array_agg(article.id order by article.rang) into v_articles
  from (
    select a.id, row_number() over (
      order by (v_lien.commande_id is null and exists (
          select 1 from public.publicite_articles pa
          where pa.publicite_id = v_lien.publicite_id and pa.article_code = a.code
        )) desc,
        (a.categorie = any(coalesce(v_categories, array[]::text[]))) desc nulls last,
        (app_private.remise_article(a.id) > 0) desc,
        abs(a.prix_vente::numeric - coalesce(v_prix_reference, a.prix_vente)),
        a.id
    ) as rang
    from public.articles a
    where a.actif is true and a.quantite > 0
      and exists (select 1 from public.photos_articles p where p.article_id = a.id)
      and not exists (
        select 1 from public.commandes_vente_lignes l
        where l.commande_id = v_lien.commande_id and l.article_id = a.id
      )
    order by rang
    limit 21 offset p_page * 20
  ) article;
  v_plus := coalesce(cardinality(v_articles), 0) > 20;
  v_articles := coalesce(v_articles[1:20], array[]::uuid[]);

  insert into app_private.publicite_articles_publics(publicite_id, article_id)
  select v_lien.publicite_id, id from unnest(v_articles) as articles(id)
  on conflict (publicite_id, article_id) do nothing;
  insert into app_private.publicite_photos_publiques(article_public_id, photo_id)
  select ap.id, photo.id
  from app_private.publicite_articles_publics ap
  join public.photos_articles photo on photo.article_id = ap.article_id
  where ap.publicite_id = v_lien.publicite_id and ap.article_id = any(v_articles)
  on conflict (article_public_id, photo_id) do nothing;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', ap.id,
    'nom', a.nom,
    'prix_initial', a.prix_vente,
    'remise_pourcentage', app_private.remise_article(a.id),
    'prix_vente', round(
      a.prix_vente::numeric * (100 - app_private.remise_article(a.id)) / 100
    )::integer,
    'photos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', pp.id, 'chemin', photo.chemin,
        'principale', photo.chemin = coalesce(pa.photo_publicite, a.image_url)
      ) order by (photo.chemin = coalesce(pa.photo_publicite, a.image_url)) desc nulls last,
        photo.created_at, photo.id)
      from public.photos_articles photo
      join app_private.publicite_photos_publiques pp
        on pp.photo_id = photo.id and pp.article_public_id = ap.id
      where photo.article_id = a.id
    ), '[]'::jsonb)
  ) order by liste.ordre), '[]'::jsonb)
  into v_resultat
  from unnest(v_articles) with ordinality as liste(article_id, ordre)
  join public.articles a on a.id = liste.article_id
  left join public.publicite_articles pa
    on pa.publicite_id = v_lien.publicite_id and pa.article_code = a.code
  join app_private.publicite_articles_publics ap
    on ap.article_id = a.id and ap.publicite_id = v_lien.publicite_id;

  return jsonb_build_object(
    'promotion_active', exists (
      select 1 from public.promotions p
      where p.actif is true
        and (p.debut is null or p.debut <= now())
        and (p.fin is null or p.fin > now())
    ),
    'recu', jsonb_build_object(
      'type', case when v_lien.commande_id is null then 'publicite' else 'recu' end,
      'reference', v_recu.reference,
      'cree_le', v_recu.cree_le,
      'statut', v_statut,
      'montant_reel_encaisse', v_recu.montant_reel_encaisse,
      'frais_livraison', v_recu.frais_livraison,
      'total_reel_encaisse', v_recu.total_reel_encaisse,
      'lignes', coalesce(v_recu.lignes, '[]'::jsonb)
    ),
    'articles', v_resultat,
    'page', p_page,
    'plus', v_plus
  );
end
$function$;
revoke all on function public.get_donnees_recu_public(text, integer)
  from public, anon, authenticated;
grant execute on function public.get_donnees_recu_public(text, integer)
  to service_role;

create function public.envoyer_demande_publicitaire(
  p_jeton text, p_cle_soumission uuid, p_lignes jsonb,
  p_client text default null, p_telephone text default null, p_note text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_lien app_private.publicites_recus%rowtype;
  v_commande public.commandes_vente%rowtype;
  v_publicite public.publicites%rowtype;
  v_demande app_private.demandes_publicitaires%rowtype;
  v_ligne jsonb;
  v_article record;
  v_quantite integer;
  v_remise numeric;
  v_prix integer;
  v_total bigint := 0;
  v_total_ligne bigint;
  v_client text;
  v_telephone text;
  v_note text;
begin
  if p_jeton is null or p_jeton !~ '^[0-9a-f]{64}$'
    or p_cle_soumission is null or jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Demande invalide.';
  end if;
  if jsonb_array_length(p_lignes) not between 1 and 50
    or exists (
      select 1 from jsonb_array_elements(p_lignes) e(ligne)
      where jsonb_typeof(e.ligne) is distinct from 'object'
        or coalesce(e.ligne ->> 'article_id', '') !~
          '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
        or coalesce(e.ligne ->> 'photo_id', '') !~
          '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
        or case
          when coalesce(e.ligne ->> 'quantite', '') ~ '^[0-9]{1,3}$'
            then (e.ligne ->> 'quantite')::integer not between 1 and 100
          else true
        end
    ) or exists (
      select 1 from jsonb_array_elements(p_lignes) e(ligne)
      group by lower(e.ligne ->> 'photo_id') having count(*) > 1
    ) then
    raise exception using errcode = '22023', message = 'Sélection invalide.';
  end if;
  select * into v_lien from app_private.publicites_recus p
  where p.jeton = p_jeton and p.revoque_le is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Lien indisponible.';
  end if;
  if v_lien.commande_id is null then
    v_client := coalesce(nullif(btrim(p_client), ''), 'Client');
    v_telephone := nullif(btrim(p_telephone), '');
    v_note := nullif(btrim(p_note), '');
    if char_length(v_client) > 120 or coalesce(char_length(v_note), 0) > 1000
      or v_telephone is null or char_length(v_telephone) > 30
      or v_telephone !~ '^\+?[0-9 ()-]+$'
      or not app_private.telephone_recu_valide(v_telephone) then
      raise exception using errcode = '22023', message = 'Coordonnées client invalides.';
    end if;
  end if;
  select * into v_demande from app_private.demandes_publicitaires d
  where d.publicite_id = v_lien.publicite_id and d.cle_soumission = p_cle_soumission;
  if found then
    if v_demande.selection is distinct from p_lignes
      or (v_lien.commande_id is null and (
        v_demande.client is distinct from v_client
        or v_demande.telephone is distinct from v_telephone
        or v_demande.note is distinct from v_note
      )) then
      raise exception using errcode = '22023', message = 'Clé de soumission déjà utilisée.';
    end if;
    return jsonb_build_object('reference', v_demande.reference, 'total', v_demande.total);
  end if;
  if exists (
    select 1 from app_private.demandes_publicitaires d
    where d.publicite_id = v_lien.publicite_id and d.cree_le > now() - interval '1 second'
  ) or (
    select count(*) from app_private.demandes_publicitaires d
    where d.publicite_id = v_lien.publicite_id and d.cree_le > now() - interval '1 hour'
  ) >= 120 then
    raise exception using errcode = 'P0001', message = 'Veuillez patienter avant un nouvel envoi.';
  end if;
  select * into v_commande from public.commandes_vente c
  where c.id = v_lien.commande_id for share;
  select * into v_publicite from public.publicites p
  where p.id = v_lien.publicite_id for share;
  if v_publicite.id is null or (v_lien.commande_id is not null and (
    v_commande.id is null
    or nullif(btrim(coalesce(v_commande.client_telephone, '')), '') is null
  )) then
    raise exception using errcode = '55000', message = 'Publicité indisponible.';
  end if;
  if v_lien.commande_id is not null then
    v_client := v_commande.client;
    v_telephone := v_commande.client_telephone;
    v_note := null;
  end if;
  perform app_private.verifier_groupe_nouvelle_operation(v_publicite.groupe_id);

  insert into app_private.demandes_publicitaires(
    publicite_id, cle_soumission, selection, client, telephone, note, total
  ) values (
    v_lien.publicite_id, p_cle_soumission, p_lignes,
    v_client, v_telephone, v_note, 0
  ) returning * into v_demande;

  for v_ligne in
    select e.ligne from jsonb_array_elements(p_lignes) e(ligne)
    order by e.ligne ->> 'article_id', e.ligne ->> 'photo_id'
  loop
    select a.id, a.nom, a.prix_vente, photo.chemin into v_article
    from app_private.publicite_articles_publics ap
    join app_private.publicite_photos_publiques pp on pp.article_public_id = ap.id
    join public.photos_articles photo on photo.id = pp.photo_id and photo.article_id = ap.article_id
    join public.articles a on a.id = ap.article_id
    where ap.publicite_id = v_lien.publicite_id
      and ap.id = (v_ligne ->> 'article_id')::uuid
      and pp.id = (v_ligne ->> 'photo_id')::uuid
      and a.actif is true and a.quantite > 0
    for share of a, photo;
    if not found then
      raise exception using errcode = 'P0002',
        message = 'Un article ou une photo n’est plus disponible. Actualisez la sélection.';
    end if;
    v_quantite := (v_ligne ->> 'quantite')::integer;
    v_remise := app_private.remise_article(v_article.id);
    v_prix := round(v_article.prix_vente::numeric * (100 - v_remise) / 100)::integer;
    v_total_ligne := v_prix::bigint * v_quantite;
    v_total := v_total + v_total_ligne;
    if v_total_ligne > 2147483647 or v_total > 2147483647 then
      raise exception using errcode = '22003', message = 'Montant de la sélection trop élevé.';
    end if;
    insert into app_private.demandes_publicitaires_lignes(
      demande_id, article_id, photo_chemin, nom, quantite,
      prix_initial, remise_pourcentage, prix_unitaire, total
    ) values (
      v_demande.id, v_article.id, v_article.chemin, v_article.nom, v_quantite,
      v_article.prix_vente, v_remise, v_prix, v_total_ligne::integer
    );
  end loop;
  if exists (
    select 1
    from app_private.demandes_publicitaires_lignes l
    join public.articles a on a.id = l.article_id
    where l.demande_id = v_demande.id
    group by l.article_id, a.quantite
    having sum(l.quantite) > a.quantite
  ) then
    raise exception using errcode = '55000',
      message = 'Une quantité dépasse le stock disponible. Actualisez la sélection.';
  end if;
  update app_private.demandes_publicitaires set total = v_total::integer
  where id = v_demande.id;
  insert into public.notifications_demandes_publicitaires(
    demande_id, employe_id, groupe_id, message
  )
  select v_demande.id, e.id, v_publicite.groupe_id,
    format('Nouvelle demande client : %s article(s), total estimé %s FCFA.',
      (select sum(l.quantite) from app_private.demandes_publicitaires_lignes l
       where l.demande_id = v_demande.id), v_total)
  from public.employes e
  where e.actif is true and e.groupe_id = v_publicite.groupe_id
    and (
      e.role = 'PROPRIETAIRE'
      or e.id = v_commande.cree_par
      or (e.role = 'GESTIONNAIRE' and (
        e.id = v_publicite.assigned_to
        or e.id = v_publicite.cree_par
        or exists (
          select 1 from public.commandes_vente_assignees a
          where a.commande_id = v_commande.id and a.employe_id = e.id
        )
      ))
    )
  on conflict (demande_id, employe_id) do nothing;
  return jsonb_build_object('reference', v_demande.reference, 'total', v_total);
end
$function$;
revoke all on function public.envoyer_demande_publicitaire(text, uuid, jsonb, text, text, text)
  from public, anon, authenticated;
grant execute on function public.envoyer_demande_publicitaire(text, uuid, jsonb, text, text, text)
  to service_role;

create function app_private.demande_publicitaire_accessible(p_demande_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1
    from app_private.demandes_publicitaires d
    join app_private.publicites_recus r on r.publicite_id = d.publicite_id
    join public.publicites p on p.id = d.publicite_id
    left join public.commandes_vente c on c.id = r.commande_id
    join public.employes e on e.auth_user_id = auth.uid() and e.actif is true
    where d.id = p_demande_id and (
      e.role = 'ADMINISTRATEUR'
      or (
        e.groupe_id is not null and e.groupe_id = p.groupe_id
        and (
          e.role = 'PROPRIETAIRE'
          or (e.role = 'GESTIONNAIRE' and (
            e.id = p.assigned_to or e.id = p.cree_par or e.id = c.cree_par
            or exists (
              select 1 from public.commandes_vente_assignees a
              where a.commande_id = c.id and a.employe_id = e.id
            )
          ))
          or (e.role = 'VENDEUR' and (
            e.id = c.cree_par
            or exists (
              select 1 from public.commandes_vente_assignees a
              where a.commande_id = c.id and a.employe_id = e.id
            )
          ))
        )
      )
    )
  )
$function$;
revoke all on function app_private.demande_publicitaire_accessible(uuid)
  from public, anon, authenticated;

create function public.lister_demandes_publicite(p_publicite_id uuid)
returns table (
  id uuid, reference text, cree_le timestamptz, statut text,
  total integer, nombre_articles bigint, commande_creee_id uuid
)
language sql
stable
security definer
set search_path = ''
as $function$
  select d.id, d.reference, d.cree_le, d.statut, d.total,
    (select coalesce(sum(l.quantite), 0)
     from app_private.demandes_publicitaires_lignes l where l.demande_id = d.id),
    d.commande_creee_id
  from app_private.demandes_publicitaires d
  where d.publicite_id = p_publicite_id
    and app_private.demande_publicitaire_accessible(d.id)
  order by d.cree_le desc, d.id
$function$;
revoke all on function public.lister_demandes_publicite(uuid)
  from public, anon, authenticated;
grant execute on function public.lister_demandes_publicite(uuid) to authenticated;

create function public.get_demande_publicitaire(p_demande_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_demande app_private.demandes_publicitaires%rowtype;
  v_commande public.commandes_vente%rowtype;
  v_role text := public.current_employe_role();
begin
  if not app_private.demande_publicitaire_accessible(p_demande_id) then
    raise exception using errcode = '42501', message = 'Demande inaccessible.';
  end if;
  select * into v_demande from app_private.demandes_publicitaires
  where id = p_demande_id;
  select c.* into v_commande from public.commandes_vente c
  join app_private.publicites_recus r on r.commande_id = c.id
  where r.publicite_id = v_demande.publicite_id;
  return jsonb_build_object(
    'id', v_demande.id,
    'reference', v_demande.reference,
    'publicite_id', v_demande.publicite_id,
    'commande_origine_reference', v_commande.reference,
    'client', v_demande.client,
    'note', v_demande.note,
    'telephone', case
      when v_role in ('PROPRIETAIRE', 'ADMINISTRATEUR')
        or (v_role = 'GESTIONNAIRE'
          and v_commande.contact_gestionnaire_autorise
          and not exists (
            select 1 from app_private.demandes_contact_commande_vente dc
            where dc.commande_id = v_commande.id
          )) then v_demande.telephone end,
    'adresse_livraison', v_commande.adresse_livraison,
    'statut', v_demande.statut,
    'total', v_demande.total,
    'cree_le', v_demande.cree_le,
    'commande_creee_id', v_demande.commande_creee_id,
    'commande_creee_reference', (
      select c.reference from public.commandes_vente c
      where c.id = v_demande.commande_creee_id
    ),
    'lignes', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', l.id, 'article_id', l.article_id, 'code', a.code,
        'nom', l.nom, 'photo_chemin', l.photo_chemin, 'quantite', l.quantite,
        'prix_initial', l.prix_initial, 'remise_pourcentage', l.remise_pourcentage,
        'prix_unitaire', l.prix_unitaire, 'total', l.total,
        'stock_actuel', a.quantite, 'actif', a.actif,
        'prix_actuel', a.prix_vente,
        'remise_actuelle', app_private.remise_article(a.id)
      ) order by l.id), '[]'::jsonb)
      from app_private.demandes_publicitaires_lignes l
      join public.articles a on a.id = l.article_id
      where l.demande_id = v_demande.id
    )
  );
end
$function$;
revoke all on function public.get_demande_publicitaire(uuid)
  from public, anon, authenticated;
grant execute on function public.get_demande_publicitaire(uuid) to authenticated;

create function public.modifier_statut_demande_publicitaire(
  p_demande_id uuid, p_statut text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_demande app_private.demandes_publicitaires%rowtype;
begin
  if p_statut not in ('EN_COURS', 'ANNULEE')
    or not app_private.demande_publicitaire_accessible(p_demande_id) then
    raise exception using errcode = '42501', message = 'Action non autorisée.';
  end if;
  select * into v_demande from app_private.demandes_publicitaires
  where id = p_demande_id for update;
  if not found or not app_private.demande_publicitaire_accessible(p_demande_id) then
    raise exception using errcode = '42501', message = 'Demande inaccessible.';
  end if;
  if v_demande.statut not in ('NOUVELLE', 'EN_COURS') then
    raise exception using errcode = '55000', message = 'Demande déjà traitée.';
  end if;
  update app_private.demandes_publicitaires set statut = p_statut
  where id = p_demande_id;
end
$function$;
revoke all on function public.modifier_statut_demande_publicitaire(uuid, text)
  from public, anon, authenticated;
grant execute on function public.modifier_statut_demande_publicitaire(uuid, text)
  to authenticated;

create function public.lire_notification_demande_publicitaire(p_notification_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  update public.notifications_demandes_publicitaires n
  set lue_le = coalesce(n.lue_le, now())
  where n.id = p_notification_id and n.employe_id = public.current_employe_id()
    and app_private.demande_publicitaire_accessible(n.demande_id);
  if not found then
    raise exception using errcode = '42501', message = 'Notification inaccessible.';
  end if;
end
$function$;
revoke all on function public.lire_notification_demande_publicitaire(uuid)
  from public, anon, authenticated;
grant execute on function public.lire_notification_demande_publicitaire(uuid)
  to authenticated;

create function public.convertir_demande_publicitaire(
  p_demande_id uuid, p_adresse text, p_frais integer, p_lignes jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_demande app_private.demandes_publicitaires%rowtype;
  v_commande public.commandes_vente%rowtype;
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_groupe uuid;
  v_ligne record;
  v_reference text;
  v_montant bigint := 0;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    or not app_private.demande_publicitaire_accessible(p_demande_id) then
    raise exception using errcode = '42501', message = 'Demande inaccessible.';
  end if;
  select * into v_demande from app_private.demandes_publicitaires
  where id = p_demande_id for update;
  if not found or not app_private.demande_publicitaire_accessible(p_demande_id) then
    raise exception using errcode = '42501', message = 'Demande inaccessible.';
  end if;
  if v_demande.statut = 'CONVERTIE' then
    select * into v_commande from public.commandes_vente
    where id = v_demande.commande_creee_id;
    return jsonb_build_object('id', v_commande.id, 'reference', v_commande.reference);
  end if;
  if v_demande.statut not in ('NOUVELLE', 'EN_COURS') then
    raise exception using errcode = '55000', message = 'Cette demande est déjà terminée.';
  end if;
  if nullif(btrim(coalesce(p_adresse, '')), '') is null
    or p_frais is null or p_frais < 0
    or jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Informations de commande invalides.';
  end if;
  if jsonb_array_length(p_lignes) not between 1 and 50
    or exists (
      select 1 from jsonb_array_elements(p_lignes) i(valeur)
      where jsonb_typeof(i.valeur) is distinct from 'object'
        or coalesce(i.valeur ->> 'id', '') !~
          '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
        or case
          when coalesce(i.valeur ->> 'quantite', '') ~ '^[0-9]{1,3}$'
            then (i.valeur ->> 'quantite')::integer not between 1 and 100
          else true
        end
        or case
          when coalesce(i.valeur ->> 'prix_attendu', '') ~ '^[0-9]{1,10}$'
            then (i.valeur ->> 'prix_attendu')::bigint > 2147483647
          else true
        end
    ) or exists (
      select 1 from jsonb_array_elements(p_lignes) i(valeur)
      group by lower(i.valeur ->> 'id') having count(*) > 1
    ) then
    raise exception using errcode = '22023', message = 'Sélection invalide.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) i(valeur)
    left join app_private.demandes_publicitaires_lignes l
      on l.id = (i.valeur ->> 'id')::uuid and l.demande_id = v_demande.id
    where l.id is null
  ) then
    raise exception using errcode = '22023', message = 'Une ligne ne fait pas partie de cette demande.';
  end if;
  select p.groupe_id into v_groupe
  from app_private.publicites_recus r
  join public.publicites p on p.id = r.publicite_id
  where r.publicite_id = v_demande.publicite_id;
  if v_groupe is null then
    raise exception using errcode = '55000', message = 'Groupe de publicité introuvable.';
  end if;
  perform app_private.verifier_groupe_nouvelle_operation(v_groupe);
  perform a.id from public.articles a
  where a.id in (
    select l.article_id from app_private.demandes_publicitaires_lignes l
    join jsonb_array_elements(p_lignes) i(valeur) on l.id = (i.valeur ->> 'id')::uuid
    where l.demande_id = v_demande.id
  ) order by a.id for update;
  if exists (
    select 1 from app_private.demandes_publicitaires_lignes l
    join jsonb_array_elements(p_lignes) i(valeur) on l.id = (i.valeur ->> 'id')::uuid
    join public.articles a on a.id = l.article_id
    where l.demande_id = v_demande.id
    group by a.id, a.actif, a.quantite
    having not a.actif or sum((i.valeur ->> 'quantite')::bigint) > a.quantite
  ) then
    raise exception using errcode = '55000',
      message = 'Stock insuffisant ou article indisponible : corrigez la sélection.';
  end if;
  if exists (
    select 1 from app_private.demandes_publicitaires_lignes l
    join jsonb_array_elements(p_lignes) i(valeur) on l.id = (i.valeur ->> 'id')::uuid
    join public.articles a on a.id = l.article_id
    where l.demande_id = v_demande.id
      and round(a.prix_vente::numeric * (100 - app_private.remise_article(a.id)) / 100)
        is distinct from (i.valeur ->> 'prix_attendu')::numeric
  ) then
    raise exception using errcode = '55000',
      message = 'Les prix ou promotions ont changé : actualisez la demande avant de confirmer.';
  end if;
  if exists (
    select 1 from app_private.demandes_publicitaires_lignes l
    join jsonb_array_elements(p_lignes) i(valeur) on l.id = (i.valeur ->> 'id')::uuid
    where l.demande_id = v_demande.id and not exists (
      select 1 from storage.objects o
      where o.bucket_id = 'divina-images' and o.name = l.photo_chemin
    )
  ) then
    raise exception using errcode = '55000', message = 'Une photo sélectionnée est indisponible.';
  end if;
  v_reference := app_private.prochaine_reference_commande_vente();
  insert into public.commandes_vente (
    reference, cree_par, client, client_telephone, adresse_livraison,
    statut, total, montant_marchandise, frais_livraison, groupe_id, publicite_id
  ) values (
    v_reference, v_employe, v_demande.client,
    case when v_role = 'PROPRIETAIRE' then v_demande.telephone end,
    btrim(p_adresse), 'A_VALIDER', 0, 0, p_frais, v_groupe, v_demande.publicite_id
  ) returning * into v_commande;
  if v_role <> 'PROPRIETAIRE' then
    insert into app_private.demandes_contact_commande_vente
      (commande_id, telephone, demandeur_id)
    values (v_commande.id, v_demande.telephone, v_employe);
    insert into public.notifications_commandes_vente
      (employe_id, commande_vente_id, type, message)
    select e.id, v_commande.id, 'CONTACT_CLIENT_A_VALIDER',
      format('Un numéro de client attend votre validation pour la commande %s.', v_reference)
    from public.employes e
    where e.actif is true and e.role = 'PROPRIETAIRE' and e.groupe_id = v_groupe;
  end if;
  for v_ligne in
    select l.photo_chemin, a.*, (i.valeur ->> 'quantite')::integer as qte
    from app_private.demandes_publicitaires_lignes l
    join jsonb_array_elements(p_lignes) i(valeur) on l.id = (i.valeur ->> 'id')::uuid
    join public.articles a on a.id = l.article_id
    where l.demande_id = v_demande.id
    order by l.id
  loop
    v_montant := v_montant + v_ligne.prix_vente::bigint * v_ligne.qte;
    if v_ligne.prix_vente is null or v_ligne.prix_vente < 0
      or v_montant + p_frais::bigint > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de commande invalide.';
    end if;
    insert into public.commandes_vente_lignes (
      commande_id, article_id, code, produit, quantite, prix_unitaire, total,
      image_produit_url, archive_confirme
    ) values (
      v_commande.id, v_ligne.id, v_ligne.code, v_ligne.nom, v_ligne.qte,
      v_ligne.prix_vente, (v_ligne.prix_vente::bigint * v_ligne.qte)::integer,
      v_ligne.photo_chemin, false
    );
  end loop;
  perform app_private.appliquer_remises_nouvelles_lignes(v_commande.id, array[]::uuid[]);
  if exists (
    select 1 from app_private.demandes_publicitaires_lignes l
    join jsonb_array_elements(p_lignes) i(valeur) on l.id = (i.valeur ->> 'id')::uuid
    join public.commandes_vente_lignes cl
      on cl.commande_id = v_commande.id and cl.article_id = l.article_id
      and cl.image_produit_url = l.photo_chemin
    where l.demande_id = v_demande.id
      and cl.prix_unitaire is distinct from (i.valeur ->> 'prix_attendu')::integer
  ) then
    raise exception using errcode = '55000',
      message = 'Les prix ou promotions ont changé : actualisez la demande avant de confirmer.';
  end if;
  insert into public.notifications_commandes_vente
    (employe_id, commande_vente_id, type, message)
  select e.id, v_commande.id, 'COMMANDE_A_VALIDER',
    format('La commande %s attend la validation du propriétaire.', v_reference)
  from public.employes e
  where e.actif is true and e.role = 'PROPRIETAIRE' and e.groupe_id = v_groupe;
  update app_private.demandes_publicitaires
  set statut = 'CONVERTIE', commande_creee_id = v_commande.id
  where id = v_demande.id;
  return jsonb_build_object('id', v_commande.id, 'reference', v_reference);
end
$function$;
revoke all on function public.convertir_demande_publicitaire(uuid, text, integer, jsonb)
  from public, anon, authenticated;
grant execute on function public.convertir_demande_publicitaire(uuid, text, integer, jsonb)
  to authenticated;