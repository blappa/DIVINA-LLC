-- Commandes brouillons clientes (demandes publicitaires) : tailles, affectation,
-- publicités issues d'un reçu, alertes par publicité et vitrine publique.
-- Aucune de ces fonctions publiques ne crée de vente ni de mouvement.

alter table public.publicites
  add column origine_recu boolean not null default false;

update public.publicites p set origine_recu = true
where exists (
  select 1 from app_private.publicites_recus r
  where r.publicite_id = p.id and r.commande_id is not null
);

create function app_private.marquer_publicite_recu()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.commande_id is not null then
    update public.publicites set origine_recu = true
    where id = new.publicite_id;
  end if;
  return new;
end
$function$;
revoke all on function app_private.marquer_publicite_recu()
  from public, anon, authenticated;
create trigger marquer_publicite_recu
after insert on app_private.publicites_recus
for each row execute function app_private.marquer_publicite_recu();

alter table app_private.demandes_publicitaires
  add column assigne_a uuid references public.employes(id) on delete set null,
  alter column reference set default
    ('BRC-' || upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 12))),
  drop constraint demandes_publicitaires_statut_check,
  add constraint demandes_publicitaires_statut_check check (
    statut in ('NOUVELLE', 'EN_COURS', 'CONVERTIE', 'ANNULEE', 'REMPLACEE')
  );

create index demandes_publicitaires_assigne_idx
  on app_private.demandes_publicitaires(assigne_a)
  where assigne_a is not null;

alter table app_private.demandes_publicitaires_lignes
  add column taille text check (
    taille is null
    or taille in ('S', 'M', 'L', 'X', 'XL', '2XL', '3XL', '4XL', '5XL')
  );

alter table public.notifications_demandes_publicitaires
  add column type text not null default 'NOUVELLE'
    check (type in ('NOUVELLE', 'ASSIGNATION')),
  drop constraint notifications_demandes_publicitaires_demande_id_employe_id_key,
  add constraint notifications_demandes_publicitaires_destinataire_key
    unique (demande_id, employe_id, type);

-- Un administrateur sans groupe doit aussi recevoir le push d'une affectation.
alter function app_private.notification_cible_active(text, uuid)
  rename to notification_cible_active_socle;

create function app_private.notification_cible_active(
  p_type text, p_element_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if p_type = 'demande_publicite' then
    return exists (
      select 1 from public.notifications_demandes_publicitaires n
      join public.employes e on e.id = n.employe_id and e.actif is true
      where n.id = p_element_id
        and (e.role = 'ADMINISTRATEUR' or e.groupe_id = n.groupe_id)
    );
  end if;
  return app_private.notification_cible_active_socle(p_type, p_element_id);
end
$function$;
revoke all on function app_private.notification_cible_active(text, uuid)
  from public, anon, authenticated;

create or replace function app_private.demande_publicitaire_accessible(p_demande_id uuid)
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
            or e.id = d.assigne_a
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

create function app_private.publicite_brouillon_assigne(p_publicite_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from app_private.demandes_publicitaires d
    join public.employes e on e.id = d.assigne_a and e.actif is true
      and e.auth_user_id = auth.uid()
    where d.publicite_id = p_publicite_id
      and d.statut in ('NOUVELLE', 'EN_COURS')
  )
$function$;
revoke all on function app_private.publicite_brouillon_assigne(uuid)
  from public, anon, authenticated;
grant execute on function app_private.publicite_brouillon_assigne(uuid)
  to authenticated;

-- L'isolation de groupe restrictive reste appliquée en plus de ces lectures.
create policy publicites_brouillon_assigne on public.publicites
for select to authenticated
using (app_private.publicite_brouillon_assigne(id));

create policy publicite_articles_brouillon_assigne on public.publicite_articles
for select to authenticated
using (app_private.publicite_brouillon_assigne(publicite_id));

create function app_private.telephone_demande_visible(p_publicite_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select coalesce(public.current_employe_role(), '')
      in ('PROPRIETAIRE', 'ADMINISTRATEUR')
    or (public.current_employe_role() = 'GESTIONNAIRE' and exists (
      select 1 from app_private.publicites_recus r
      join public.commandes_vente c on c.id = r.commande_id
      where r.publicite_id = p_publicite_id
        and c.contact_gestionnaire_autorise is true
        and not exists (
          select 1 from app_private.demandes_contact_commande_vente dc
          where dc.commande_id = c.id
        )
    ))
$function$;
revoke all on function app_private.telephone_demande_visible(uuid)
  from public, anon, authenticated;

drop function public.lister_demandes_publicite(uuid);
create function public.lister_demandes_publicite(p_publicite_id uuid)
returns table (
  id uuid, reference text, cree_le timestamptz, statut text,
  total integer, nombre_articles bigint, commande_creee_id uuid,
  client text, assigne_a uuid, assigne_nom text, telephone text
)
language sql
stable
security definer
set search_path = ''
as $function$
  select d.id, d.reference, d.cree_le, d.statut, d.total,
    (select coalesce(sum(l.quantite), 0)
     from app_private.demandes_publicitaires_lignes l where l.demande_id = d.id),
    d.commande_creee_id, d.client, d.assigne_a,
    (select btrim(concat_ws(' ', e.prenom, e.nom))
     from public.employes e where e.id = d.assigne_a),
    case when app_private.telephone_demande_visible(d.publicite_id)
      then d.telephone end
  from app_private.demandes_publicitaires d
  where d.publicite_id = p_publicite_id
    and app_private.demande_publicitaire_accessible(d.id)
  order by d.cree_le desc, d.id
$function$;
revoke all on function public.lister_demandes_publicite(uuid)
  from public, anon, authenticated;
grant execute on function public.lister_demandes_publicite(uuid) to authenticated;

create or replace function public.get_demande_publicitaire(p_demande_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_demande app_private.demandes_publicitaires%rowtype;
  v_commande public.commandes_vente%rowtype;
  v_visible boolean;
begin
  if not app_private.demande_publicitaire_accessible(p_demande_id) then
    raise exception using errcode = '42501', message = 'Demande inaccessible.';
  end if;
  select * into v_demande from app_private.demandes_publicitaires
  where id = p_demande_id;
  select c.* into v_commande from public.commandes_vente c
  join app_private.publicites_recus r on r.commande_id = c.id
  where r.publicite_id = v_demande.publicite_id;
  v_visible := app_private.telephone_demande_visible(v_demande.publicite_id);
  return jsonb_build_object(
    'id', v_demande.id,
    'reference', v_demande.reference,
    'publicite_id', v_demande.publicite_id,
    'publicite_nom', (
      select p.nom from public.publicites p where p.id = v_demande.publicite_id
    ),
    'commande_origine_reference', v_commande.reference,
    'client', v_demande.client,
    'note', v_demande.note,
    'telephone', case when v_visible then v_demande.telephone end,
    'adresse_livraison', v_commande.adresse_livraison,
    'statut', v_demande.statut,
    'total', v_demande.total,
    'cree_le', v_demande.cree_le,
    'assigne_a', v_demande.assigne_a,
    'assigne_nom', (
      select btrim(concat_ws(' ', e.prenom, e.nom))
      from public.employes e where e.id = v_demande.assigne_a
    ),
    'commande_creee_id', v_demande.commande_creee_id,
    'commande_creee_reference', (
      select c.reference from public.commandes_vente c
      where c.id = v_demande.commande_creee_id
    ),
    'lignes', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'id', l.id, 'article_id', l.article_id, 'code', a.code,
        'nom', l.nom, 'photo_chemin', l.photo_chemin, 'quantite', l.quantite,
        'taille', l.taille,
        'prix_initial', l.prix_initial, 'remise_pourcentage', l.remise_pourcentage,
        'prix_unitaire', l.prix_unitaire, 'total', l.total,
        'stock_actuel', a.quantite, 'actif', a.actif,
        'prix_actuel', a.prix_vente,
        'remise_actuelle', app_private.remise_article(a.id)
      ) order by a.nom, l.id), '[]'::jsonb)
      from app_private.demandes_publicitaires_lignes l
      join public.articles a on a.id = l.article_id
      where l.demande_id = v_demande.id
    )
  );
end
$function$;

create function public.modifier_demande_publicitaire(
  p_demande_id uuid, p_client text, p_telephone text, p_lignes jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_demande app_private.demandes_publicitaires%rowtype;
  v_client text := nullif(btrim(p_client), '');
  v_telephone text := nullif(btrim(p_telephone), '');
  v_total bigint;
begin
  if auth.uid() is null
    or coalesce(public.current_employe_role(), '')
      not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR', 'VENDEUR')
    or not app_private.demande_publicitaire_accessible(p_demande_id) then
    raise exception using errcode = '42501', message = 'Demande inaccessible.';
  end if;
  select * into v_demande from app_private.demandes_publicitaires
  where id = p_demande_id for update;
  if not found or not app_private.demande_publicitaire_accessible(p_demande_id) then
    raise exception using errcode = '42501', message = 'Demande inaccessible.';
  end if;
  if v_demande.statut not in ('NOUVELLE', 'EN_COURS') then
    raise exception using errcode = '55000', message = 'Demande déjà traitée.';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array'
    or jsonb_array_length(p_lignes) not between 1 and 50
    or exists (
      select 1 from jsonb_array_elements(p_lignes) i(valeur)
      where jsonb_typeof(i.valeur) is distinct from 'object'
        or coalesce(i.valeur ->> 'id', '') !~
          '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
        or case
          when coalesce(i.valeur ->> 'quantite', '') ~ '^[0-9]{1,3}$'
            then (i.valeur ->> 'quantite')::integer > 100
          else true
        end
        or (i.valeur ->> 'taille') not in
          ('S', 'M', 'L', 'X', 'XL', '2XL', '3XL', '4XL', '5XL')
    ) then
    raise exception using errcode = '22023', message = 'Lignes invalides.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) i(valeur)
    left join app_private.demandes_publicitaires_lignes l
      on l.id = (i.valeur ->> 'id')::uuid and l.demande_id = v_demande.id
    where l.id is null
  ) then
    raise exception using errcode = '22023', message = 'Une ligne ne fait pas partie de cette demande.';
  end if;
  if v_client is not null and char_length(v_client) > 120 then
    raise exception using errcode = '22023', message = 'Nom du client trop long.';
  end if;
  if v_telephone is not null then
    if not app_private.telephone_demande_visible(v_demande.publicite_id) then
      raise exception using errcode = '42501', message = 'Contact client non autorisé.';
    end if;
    if char_length(v_telephone) > 30 or v_telephone !~ '^\+?[0-9 ()-]+$'
      or not app_private.telephone_recu_valide(v_telephone) then
      raise exception using errcode = '22023', message = 'Numéro de téléphone invalide.';
    end if;
  end if;

  delete from app_private.demandes_publicitaires_lignes l
  using jsonb_array_elements(p_lignes) i(valeur)
  where l.demande_id = v_demande.id and l.id = (i.valeur ->> 'id')::uuid
    and (i.valeur ->> 'quantite')::integer = 0;
  update app_private.demandes_publicitaires_lignes l
  set quantite = (i.valeur ->> 'quantite')::integer,
      taille = i.valeur ->> 'taille',
      total = l.prix_unitaire * (i.valeur ->> 'quantite')::integer
  from jsonb_array_elements(p_lignes) i(valeur)
  where l.demande_id = v_demande.id and l.id = (i.valeur ->> 'id')::uuid;
  select sum(l.total) into v_total
  from app_private.demandes_publicitaires_lignes l
  where l.demande_id = v_demande.id;
  if v_total is null then
    raise exception using errcode = '22023', message = 'Gardez au moins un article.';
  end if;
  if v_total > 2147483647 then
    raise exception using errcode = '22003', message = 'Montant de la sélection trop élevé.';
  end if;
  update app_private.demandes_publicitaires
  set client = coalesce(v_client, client),
      telephone = coalesce(v_telephone, telephone),
      total = v_total::integer
  where id = v_demande.id;
end
$function$;
revoke all on function public.modifier_demande_publicitaire(uuid, text, text, jsonb)
  from public, anon, authenticated;
grant execute on function public.modifier_demande_publicitaire(uuid, text, text, jsonb)
  to authenticated;

create function public.lister_employes_assignables_publicite(p_publicite_id uuid)
returns table (id uuid, nom text, prenom text, role text)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
begin
  select p.groupe_id into v_groupe
  from public.publicites p where p.id = p_publicite_id;
  if auth.uid() is null
    or coalesce(public.current_employe_role(), '')
      not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
    or v_groupe is null
    or not app_private.groupe_publicite_accessible(v_groupe) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
  return query
    select e.id, e.nom::text, e.prenom::text, e.role::text
    from public.employes e
    where e.actif is true
      and e.role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
      and (e.role = 'ADMINISTRATEUR' or e.groupe_id = v_groupe)
    order by e.nom, e.prenom;
end
$function$;
revoke all on function public.lister_employes_assignables_publicite(uuid)
  from public, anon, authenticated;
grant execute on function public.lister_employes_assignables_publicite(uuid)
  to authenticated;

create function public.assigner_demande_publicitaire(
  p_demande_id uuid, p_employe_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_demande app_private.demandes_publicitaires%rowtype;
  v_publicite public.publicites%rowtype;
begin
  if auth.uid() is null
    or coalesce(public.current_employe_role(), '')
      not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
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
  select * into v_publicite from public.publicites
  where id = v_demande.publicite_id;
  if p_employe_id is not null and not exists (
    select 1 from public.employes e
    where e.id = p_employe_id and e.actif is true
      and e.role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
      and (e.role = 'ADMINISTRATEUR' or e.groupe_id = v_publicite.groupe_id)
  ) then
    raise exception using errcode = '22023',
      message = 'Sélectionnez un gestionnaire, propriétaire ou administrateur actif.';
  end if;
  if v_demande.assigne_a is not distinct from p_employe_id then return; end if;
  if p_employe_id is not null then
    perform app_private.verifier_groupe_nouvelle_operation(v_publicite.groupe_id);
  end if;
  update app_private.demandes_publicitaires set assigne_a = p_employe_id
  where id = v_demande.id;
  delete from public.notifications_demandes_publicitaires n
  where n.demande_id = v_demande.id and n.type = 'ASSIGNATION';
  if p_employe_id is not null then
    insert into public.notifications_demandes_publicitaires(
      demande_id, employe_id, groupe_id, type, message
    ) values (
      v_demande.id, p_employe_id, v_publicite.groupe_id, 'ASSIGNATION',
      format('La commande brouillon %s vous est assignée.', v_demande.reference)
    );
  end if;
end
$function$;
revoke all on function public.assigner_demande_publicitaire(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.assigner_demande_publicitaire(uuid, uuid)
  to authenticated;

create function public.lister_notifications_demandes_publicitaires()
returns table (
  id uuid, demande_id uuid, publicite_id uuid, publicite_nom text,
  reference text, statut text, type text, message text,
  cree_le timestamptz, lue_le timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select n.id, n.demande_id, p.id, p.nom, d.reference, d.statut, n.type,
    n.message, n.cree_le, n.lue_le
  from public.notifications_demandes_publicitaires n
  join app_private.demandes_publicitaires d on d.id = n.demande_id
  join public.publicites p on p.id = d.publicite_id
  where n.employe_id = public.current_employe_id()
    and app_private.groupe_publicite_accessible(n.groupe_id)
    and app_private.demande_publicitaire_accessible(d.id)
  order by n.cree_le desc, n.id
  limit 200
$function$;
revoke all on function public.lister_notifications_demandes_publicitaires()
  from public, anon, authenticated;
grant execute on function public.lister_notifications_demandes_publicitaires()
  to authenticated;

create function public.resume_demandes_publicites()
returns table (
  publicite_id uuid, brouillons bigint, demandes bigint,
  non_lues bigint, telephone_client text
)
language sql
stable
security definer
set search_path = ''
as $function$
  select d.publicite_id,
    count(*) filter (where d.statut in ('NOUVELLE', 'EN_COURS')),
    count(*),
    (
      select count(*) from public.notifications_demandes_publicitaires n
      join app_private.demandes_publicitaires dn on dn.id = n.demande_id
      where dn.publicite_id = d.publicite_id
        and n.employe_id = public.current_employe_id()
        and n.lue_le is null
    ),
    case when p.origine_recu
        and app_private.telephone_demande_visible(d.publicite_id)
      then (array_agg(d.telephone order by d.cree_le desc))[1] end
  from app_private.demandes_publicitaires d
  join public.publicites p on p.id = d.publicite_id
  where app_private.demande_publicitaire_accessible(d.id)
  group by d.publicite_id, p.origine_recu
$function$;
revoke all on function public.resume_demandes_publicites()
  from public, anon, authenticated;
grant execute on function public.resume_demandes_publicites() to authenticated;

-- Les tailles restent visibles sur la vente créée à partir d'un brouillon.
create function app_private.reporter_tailles_demande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_tailles text;
begin
  select string_agg(format('%s (%s) x%s', l.nom, l.taille, l.quantite), ', '
      order by l.nom, l.id)
  into v_tailles
  from app_private.demandes_publicitaires_lignes l
  where l.demande_id = new.id and l.taille is not null;
  if v_tailles is not null then
    update public.commandes_vente
    set commentaire = left('Tailles : ' || v_tailles, 500)
    where id = new.commande_creee_id and commentaire is null;
  end if;
  return new;
end
$function$;
revoke all on function app_private.reporter_tailles_demande()
  from public, anon, authenticated;
create trigger reporter_tailles_demande
after update of statut on app_private.demandes_publicitaires
for each row when (new.statut = 'CONVERTIE' and new.commande_creee_id is not null)
execute function app_private.reporter_tailles_demande();

create or replace function public.get_donnees_recu_public(p_jeton text, p_page integer default 0)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_lien app_private.publicites_recus%rowtype;
  v_recu app_private.recus_publics_instantanes%rowtype;
  v_statut text;
  v_client jsonb;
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
    select c.statut, jsonb_build_object(
      'nom', nullif(btrim(coalesce(c.client, '')), ''),
      'telephone', nullif(btrim(coalesce(c.client_telephone, '')), '')
    ) into v_statut, v_client
    from public.commandes_vente c where c.id = v_lien.commande_id;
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
      order by (exists (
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
    'selection', pa.article_code is not null,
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
    'client', v_client,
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

create or replace function public.envoyer_demande_publicitaire(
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
  v_nom_client text;
  v_remplacees bigint;
  v_assigne uuid;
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
        or (e.ligne ->> 'taille') not in
          ('S', 'M', 'L', 'X', 'XL', '2XL', '3XL', '4XL', '5XL')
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
  where p.id = v_lien.publicite_id for update;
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
      prix_initial, remise_pourcentage, prix_unitaire, total, taille
    ) values (
      v_demande.id, v_article.id, v_article.chemin, v_article.nom, v_quantite,
      v_article.prix_vente, v_remise, v_prix, v_total_ligne::integer,
      v_ligne ->> 'taille'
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

  -- La nouvelle sélection du même client remplace son brouillon en attente et
  -- conserve son affectation. Un lien de reçu n'appartient qu'à un client.
  with remplacees as (
    update app_private.demandes_publicitaires d set statut = 'REMPLACEE'
    where d.publicite_id = v_lien.publicite_id and d.id <> v_demande.id
      and d.statut in ('NOUVELLE', 'EN_COURS')
      and (v_lien.commande_id is not null
        or regexp_replace(d.telephone, '\D', '', 'g')
          = regexp_replace(v_telephone, '\D', '', 'g'))
    returning d.assigne_a, d.cree_le
  )
  select count(*),
    (array_agg(assigne_a order by cree_le desc)
      filter (where assigne_a is not null))[1]
  into v_remplacees, v_assigne
  from remplacees;
  if v_assigne is not null then
    update app_private.demandes_publicitaires set assigne_a = v_assigne
    where id = v_demande.id;
    insert into public.notifications_demandes_publicitaires(
      demande_id, employe_id, groupe_id, type, message
    ) values (
      v_demande.id, v_assigne, v_publicite.groupe_id, 'ASSIGNATION',
      format('Le client a modifié la commande qui vous est assignée : %s.',
        v_demande.reference)
    );
  end if;

  -- Lien de reçu : la publicité du client suit sa dernière commande brouillon.
  if v_lien.commande_id is not null then
    v_nom_client := nullif(btrim(coalesce(v_client, '')), '');
    if lower(v_nom_client) = 'client' then v_nom_client := null; end if;
    if not exists (
      select 1 from app_private.demandes_publicitaires d
      where d.publicite_id = v_lien.publicite_id and d.id <> v_demande.id
    ) then
      update public.publicites
      set nom = 'Publicité ' || coalesce(v_nom_client, 'client'),
          nom_client = v_nom_client, updated_at = now()
      where id = v_lien.publicite_id;
    else
      update public.publicites set updated_at = now()
      where id = v_lien.publicite_id;
    end if;
    delete from public.publicite_articles
    where publicite_id = v_lien.publicite_id;
    insert into public.publicite_articles(
      publicite_id, article_code, position, selection_order, photo_publicite
    )
    select v_lien.publicite_id, s.code, s.rang, s.rang, s.photo
    from (
      select a.code,
        row_number() over (order by a.nom, a.code)::integer as rang,
        (array_agg(l.photo_chemin order by l.photo_chemin))[1] as photo
      from app_private.demandes_publicitaires_lignes l
      join public.articles a on a.id = l.article_id
      where l.demande_id = v_demande.id
      group by a.code, a.nom
    ) s;
  end if;

  insert into public.notifications_demandes_publicitaires(
    demande_id, employe_id, groupe_id, message
  )
  select v_demande.id, e.id, v_publicite.groupe_id,
    format('%s %s : %s article(s), total estimé %s FCFA.',
      case when v_remplacees > 0 then 'Commande client modifiée'
        else 'Nouvelle commande client' end,
      v_demande.reference,
      (select sum(l.quantite) from app_private.demandes_publicitaires_lignes l
       where l.demande_id = v_demande.id), v_total)
  from public.employes e
  where e.actif is true and (
    (e.role = 'ADMINISTRATEUR' and e.id = v_publicite.cree_par)
    or (e.groupe_id = v_publicite.groupe_id and (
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
    ))
  )
  on conflict (demande_id, employe_id, type) do nothing;
  return jsonb_build_object('reference', v_demande.reference, 'total', v_total);
end
$function$;

notify pgrst, 'reload schema';
