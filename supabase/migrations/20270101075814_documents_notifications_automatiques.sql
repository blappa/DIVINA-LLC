begin;

create table app_private.documents_notifications_automatiques (
  source text not null,
  notification_id uuid not null,
  titre text not null,
  description text not null,
  date_notification timestamptz not null,
  capture_origine boolean not null,
  primary key (source, notification_id)
);

alter table app_private.documents_notifications_automatiques enable row level security;
revoke all on app_private.documents_notifications_automatiques
  from public, anon, authenticated;

-- Les anciens documents reprennent les informations encore disponibles.
insert into app_private.documents_notifications_automatiques
  (source, notification_id, titre, description, date_notification, capture_origine)
select f.source, f.id, coalesce(f.libelle, ''), coalesce(f.description, ''), f.created_at, false
from app_private.communication_flux f
where f.categorie = 'NOTIFICATION' and f.source <> 'COMMUNICATION'
on conflict (source, notification_id) do nothing;

create function app_private.conserver_document_notification_automatique()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_source text := tg_argv[0];
  v_donnees jsonb := case when tg_op = 'DELETE' then to_jsonb(old) else to_jsonb(new) end;
  v_id uuid := (v_donnees ->> tg_argv[1])::uuid;
  v_titre text;
  v_description text;
  v_date timestamptz;
begin
  if tg_op = 'DELETE' then
    if v_source = 'IMMOBILIER_RECU' and exists (
      select 1 from app_private.immobilier_alertes_recus where recu_id = v_id
    ) then
      return old;
    end if;
    delete from app_private.documents_notifications_automatiques
    where source = v_source and notification_id = v_id;
    return old;
  end if;

  select f.libelle, f.description, f.created_at
  into v_titre, v_description, v_date
  from app_private.communication_flux f
  where f.source = v_source and f.id = v_id
  limit 1;

  if v_titre is null then
    v_titre := coalesce(v_donnees ->> 'titre', case v_source
      when 'COMMERCE_ARTICLE' then 'Mise à jour d’un article'
      when 'COMMERCE_APPROVISIONNEMENT' then 'Approvisionnement'
      when 'COMMERCE_COMMANDE' then 'Commande de vente · ' || (v_donnees ->> 'type')
      when 'COMMERCE_DEPENSE' then 'Dépense · ' || (v_donnees ->> 'type')
      when 'COMMERCE_LIVRAISON' then 'Livraison · ' || (v_donnees ->> 'type')
      when 'COMMERCE_PUBLICITE' then 'Publicité · ' || (v_donnees ->> 'type')
      when 'COMMERCE_CODE_BARRES' then 'Demande de code-barres'
      when 'COMMERCE_OBJECTIF' then 'Objectif · ' || (v_donnees ->> 'type')
      when 'IMMOBILIER_RECU' then 'Reçu en attente de validation'
      else 'Notification immobilière'
    end, 'Notification automatique');
    v_description := coalesce(v_donnees ->> 'message',
      case when v_source = 'COMMERCE_CODE_BARRES'
        then 'Une demande de code-barres est disponible.' end, '');
    if v_source = 'IMMOBILIER_RECU' then
      select r.description, r.created_at into v_description, v_date
      from public.immobilier_recus r where r.id = v_id;
    end if;
    v_date := coalesce(v_date,
      (v_donnees ->> 'created_at')::timestamptz,
      (v_donnees ->> 'cree_le')::timestamptz,
      (v_donnees ->> 'envoyee_le')::timestamptz, now());
  end if;

  insert into app_private.documents_notifications_automatiques
    (source, notification_id, titre, description, date_notification, capture_origine)
  values (v_source, v_id, v_titre, coalesce(v_description, ''), v_date, true)
  on conflict (source, notification_id) do nothing;
  return new;
end
$function$;
revoke all on function app_private.conserver_document_notification_automatique()
  from public, anon, authenticated;

do $migration$
declare
  v_source record;
begin
  for v_source in select * from (values
    ('app_private', 'immobilier_alertes_retards', 'IMMOBILIER_RETARD', 'id'),
    ('public', 'immobilier_notifications', 'IMMOBILIER_NOTIFICATION', 'id'),
    ('app_private', 'immobilier_alertes_recus', 'IMMOBILIER_RECU', 'recu_id'),
    ('public', 'notifications_employes', 'COMMERCE_ARTICLE', 'id'),
    ('public', 'notifications_approvisionnement', 'COMMERCE_APPROVISIONNEMENT', 'id'),
    ('public', 'notifications_commandes_vente', 'COMMERCE_COMMANDE', 'id'),
    ('public', 'notifications_depenses', 'COMMERCE_DEPENSE', 'id'),
    ('public', 'notifications_livraisons', 'COMMERCE_LIVRAISON', 'id'),
    ('public', 'notifications_demandes_publicitaires', 'COMMERCE_PUBLICITE', 'id'),
    ('public', 'notifications_demandes_code_barres', 'COMMERCE_CODE_BARRES', 'id'),
    ('public', 'notifications_objectif', 'COMMERCE_OBJECTIF', 'id')
  ) as sources(schema_name, table_name, source, id_field)
  loop
    execute format(
      'create trigger document_notification_automatique after insert or delete on %I.%I for each row execute function app_private.conserver_document_notification_automatique(%L, %L)',
      v_source.schema_name, v_source.table_name, v_source.source, v_source.id_field
    );
  end loop;
end
$migration$;

create function app_private.document_notification_automatique(
  p_source text, p_id uuid
)
returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  v_document jsonb;
begin
  if auth.uid() is null or p_id is null or p_source is null
      or p_source = 'COMMUNICATION' then
    raise exception using errcode = '42501', message = 'Notification inaccessible.';
  end if;
  if not exists (
    select 1 from public.lister_communications('NOTIFICATION', null, null) c
    where c.source = p_source and c.id = p_id
  ) then
    raise exception using errcode = '42501', message = 'Notification inaccessible.';
  end if;

  -- Cas historiques qui n'étaient pas visibles lors de la migration.
  insert into app_private.documents_notifications_automatiques
    (source, notification_id, titre, description, date_notification, capture_origine)
  select f.source, f.id, coalesce(f.libelle, ''), coalesce(f.description, ''), f.created_at, false
  from app_private.communication_flux f where f.source = p_source and f.id = p_id
  on conflict (source, notification_id) do nothing;

  select jsonb_build_object(
    'source', d.source, 'titre', d.titre,
    'description', d.description, 'date_notification', d.date_notification,
    'capture_origine', d.capture_origine
  ) into v_document
  from app_private.documents_notifications_automatiques d
  where d.source = p_source and d.notification_id = p_id;
  if v_document is null then
    raise exception using errcode = 'P0002', message = 'Document automatique introuvable.';
  end if;
  return v_document;
end
$function$;
revoke all on function app_private.document_notification_automatique(text, uuid)
  from public, anon;
grant execute on function app_private.document_notification_automatique(text, uuid)
  to authenticated;

create function public.document_notification_automatique(p_source text, p_id uuid)
returns jsonb language sql security invoker set search_path = ''
as $function$
  select app_private.document_notification_automatique(p_source, p_id);
$function$;
revoke all on function public.document_notification_automatique(text, uuid)
  from public, anon;
grant execute on function public.document_notification_automatique(text, uuid)
  to authenticated;

commit;