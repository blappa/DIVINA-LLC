-- Central source-of-truth for whether an entity-bound notification may still
-- be queued, delivered, resolved, or displayed.
create or replace function app_private.notification_cible_active(
  p_type text,
  p_element_id uuid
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
        select 1
        from public.commandes_vente as c
        where c.id = p_element_id
          and c.archive_le is null
      );
    when 'achat', 'bon_commande', 'commande_fournisseur' then
      return exists (
        select 1
        from public.commandes_fournisseurs as c
        where c.id = p_element_id
          and c.archive_le is null
          and c.supprime_le is null
          and c.statut <> 'ANNULEE'
      );
    when 'simulation' then
      return exists (
        select 1
        from public.simulations_objectif as s
        where s.id = p_element_id
          and s.archive_le is null
          and s.supprime_le is null
      );
    when 'approvisionnement' then
      return exists (
        select 1
        from public.demandes_approvisionnement as d
        join public.articles as a on a.id = d.article_id
        where d.id = p_element_id
          and d.archive_le is null
          and a.actif is true
      );
    when 'depense' then
      return exists (
        select 1 from public.depenses as d where d.id = p_element_id
      );
    when 'code_barres' then
      return exists (
        select 1
        from public.notifications_employes as n
        join public.articles as a on a.id = n.article_id
        where n.id = p_element_id and a.actif is true
      );
    when 'reimpression', 'impression' then
      return exists (
        select 1
        from public.demandes_reimpression_etiquette as r
        join public.articles as a on a.id = r.article_id
        where r.id = p_element_id
          and r.statut = 'A_IMPRIMER'
          and a.actif is true
      );
    else
      return true;
  end case;
end
$function$;
revoke all on function app_private.notification_cible_active(text, uuid)
  from public, anon, authenticated;
-- Purge stale rows that predate these guards, including push queue entries.
delete from public.notifications_commandes_vente as n
using public.commandes_vente as c
where c.id = n.commande_vente_id and c.archive_le is not null;
delete from public.notifications_livraisons as n
using public.commandes_vente as c
where c.id = n.commande_id and c.archive_le is not null;
delete from public.notifications_employes as n
using public.articles as a
where a.id = n.article_id and a.actif is false;
delete from public.notifications_approvisionnement as n
using public.demandes_approvisionnement as d
where d.id = n.demande_id and d.archive_le is not null;
update public.demandes_reimpression_etiquette as r
set statut = 'TERMINEE',
    terminee_le = coalesce(r.terminee_le, clock_timestamp())
from public.articles as a
where a.id = r.article_id and a.actif is false and r.statut = 'A_IMPRIMER';
delete from app_private.envois_push as p
where not app_private.notification_cible_active(p.type, p.element_id);
-- Do not persist a notification if its target has already gone away or has
-- been archived. These checks cover the application tables that create rows.
create or replace function app_private.garder_notification_cible_active()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_active boolean := false;
begin
  if tg_table_name = 'notifications_commandes_vente' then
    v_active := app_private.notification_cible_active(
      'commande', new.commande_vente_id
    );
  elsif tg_table_name = 'notifications_livraisons' then
    v_active := app_private.notification_cible_active('livraison', new.commande_id);
  elsif tg_table_name = 'notifications_depenses' then
    v_active := app_private.notification_cible_active('depense', new.depense_id);
  elsif tg_table_name = 'notifications_approvisionnement' then
    v_active := app_private.notification_cible_active(
      'approvisionnement', new.demande_id
    );
  elsif tg_table_name = 'notifications_employes' then
    v_active := exists (
      select 1 from public.articles as a
      where a.id = new.article_id and a.actif is true
    );
  end if;
  if not v_active then return null; end if;
  return new;
end
$function$;
revoke all on function app_private.garder_notification_cible_active()
  from public, anon, authenticated;
drop trigger if exists garder_notification_cible_active
  on public.notifications_commandes_vente;
create trigger garder_notification_cible_active
before insert on public.notifications_commandes_vente
for each row execute function app_private.garder_notification_cible_active();
drop trigger if exists garder_notification_cible_active
  on public.notifications_livraisons;
create trigger garder_notification_cible_active
before insert on public.notifications_livraisons
for each row execute function app_private.garder_notification_cible_active();
drop trigger if exists garder_notification_cible_active
  on public.notifications_depenses;
create trigger garder_notification_cible_active
before insert on public.notifications_depenses
for each row execute function app_private.garder_notification_cible_active();
drop trigger if exists garder_notification_cible_active
  on public.notifications_approvisionnement;
create trigger garder_notification_cible_active
before insert on public.notifications_approvisionnement
for each row execute function app_private.garder_notification_cible_active();
drop trigger if exists garder_notification_cible_active
  on public.notifications_employes;
create trigger garder_notification_cible_active
before insert on public.notifications_employes
for each row execute function app_private.garder_notification_cible_active();
-- The push queue is checked both when enqueued and immediately before the
-- worker reserves an item, so stale rows cannot be sent after an archive.
create or replace function app_private.mettre_push_en_file(
  p_employe uuid,
  p_evenement uuid,
  p_type text,
  p_element uuid,
  p_duree interval default interval '1 day',
  p_alerte text default null
)
returns void
language sql
security definer
set search_path = ''
as $function$
  insert into app_private.envois_push (
    appareil_id, evenement_id, type, element_id, expiration_le, alerte
  )
  select a.id, p_evenement, p_type, p_element, now() + p_duree, p_alerte
  from app_private.appareils_push as a
  join public.employes as e on e.id = a.employe_id
  where a.employe_id = p_employe
    and e.actif
    and e.auth_user_id = a.auth_user_id
    and app_private.notification_cible_active(p_type, p_element)
  on conflict (appareil_id, type, evenement_id) do nothing
$function$;
revoke all on function app_private.mettre_push_en_file(
  uuid, uuid, text, uuid, interval, text
) from public, anon, authenticated;
create or replace function public.reserver_envois_push(p_limite integer default 50)
returns table (
  id uuid,
  verrou uuid,
  jeton text,
  type text,
  element_id uuid,
  evenement_id uuid,
  alerte text,
  ttl integer
)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if p_limite is null or p_limite not between 1 and 100 then
    raise exception using errcode = '22023', message = 'Limite invalide';
  end if;
  delete from app_private.envois_push as q
  where q.id in (
    select ancien.id
    from app_private.envois_push as ancien
    where ancien.envoye_le is null
      and (
        ancien.expiration_le < now() - interval '1 day'
        or not app_private.notification_cible_active(
          ancien.type, ancien.element_id
        )
      )
    order by ancien.disponible_le
    limit 500
  );
  return query
  with candidats as (
    select q.id
    from app_private.envois_push as q
    join app_private.appareils_push as a on a.id = q.appareil_id
    join public.employes as e on e.id = a.employe_id
    where q.envoye_le is null
      and q.disponible_le <= now()
      and q.expiration_le > now()
      and q.tentative < 12
      and e.actif
      and e.auth_user_id = a.auth_user_id
      and app_private.notification_cible_active(q.type, q.element_id)
    order by q.disponible_le, q.id
    for update of q skip locked
    limit p_limite
  ), reserves as (
    update app_private.envois_push as q
    set verrou = gen_random_uuid(),
        disponible_le = now() + interval '2 minutes',
        tentative = q.tentative + 1
    from candidats as c
    where q.id = c.id
    returning q.id, q.verrou, q.appareil_id, q.type, q.element_id,
      q.evenement_id, q.alerte, q.expiration_le
  )
  select r.id, r.verrou, a.jeton, r.type, r.element_id, r.evenement_id,
    r.alerte,
    greatest(
      0,
      least(3600, extract(epoch from (r.expiration_le - now()))::integer)
    )
  from reserves as r
  join app_private.appareils_push as a on a.id = r.appareil_id;
end
$function$;
revoke all on function public.reserver_envois_push(integer)
  from public, anon, authenticated;
create or replace function public.resoudre_notification_push(p_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_resultat jsonb;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select jsonb_build_object('type', q.type, 'id', q.element_id)
  into v_resultat
  from app_private.envois_push as q
  join app_private.appareils_push as a on a.id = q.appareil_id
  join public.employes as e on e.id = a.employe_id
  where q.id = p_id
    and a.auth_user_id = auth.uid()
    and e.actif
    and e.auth_user_id = auth.uid()
    and app_private.notification_cible_active(q.type, q.element_id);
  if v_resultat is null then
    raise exception using
      errcode = 'P0002', message = 'Notification introuvable ou inaccessible';
  end if;
  return v_resultat;
end
$function$;
revoke all on function public.resoudre_notification_push(uuid)
  from public, anon, authenticated;
grant execute on function public.resoudre_notification_push(uuid)
  to authenticated;
-- Hide already stored notifications after a sale or its entity is archived.
drop policy if exists notifications_commandes_vente_read_self
  on public.notifications_commandes_vente;
create policy notifications_commandes_vente_read_self
  on public.notifications_commandes_vente for select to authenticated
  using (
    employe_id = public.current_employe_id()
    and exists (
      select 1
      from public.commandes_vente as c
      where c.id = commande_vente_id and c.archive_le is null
    )
  );
drop policy if exists notifications_livraisons_read_self
  on public.notifications_livraisons;
create policy notifications_livraisons_read_self
  on public.notifications_livraisons for select to authenticated
  using (
    employe_id = public.current_employe_id()
    and exists (
      select 1
      from public.commandes_vente as c
      where c.id = commande_id and c.archive_le is null
    )
  );
drop policy if exists notifications_employes_read_self
  on public.notifications_employes;
create policy notifications_employes_read_self
  on public.notifications_employes for select to authenticated
  using (
    employe_id = public.current_employe_id()
    and exists (
      select 1
      from public.articles as a
      where a.id = article_id and a.actif is true
    )
  );
create or replace function public.get_notifications_livraisons()
returns table (
  id uuid,
  commande_id uuid,
  type text,
  message text,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select n.id, n.commande_id, n.type, n.message, n.created_at
  from public.notifications_livraisons as n
  join public.commandes_vente as c on c.id = n.commande_id
  where n.employe_id = public.current_employe_id()
    and n.notifie_le is null
    and c.archive_le is null
    and (
      n.type not in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE')
      or exists (
        select 1
        from public.livraisons_commandes_vente as l
        where l.commande_id = n.commande_id
          and l.statut = 'A_ACCEPTER'
          and l.accepter_avant > now()
          and (l.livreur_id is null or l.livreur_id = public.current_employe_id())
          and l.livreur_retrait_expire_id is distinct from public.current_employe_id()
      )
    )
  order by n.created_at
$function$;
revoke all on function public.get_notifications_livraisons()
  from public, anon, authenticated;
grant execute on function public.get_notifications_livraisons()
  to authenticated;
create or replace function public.get_notifications_employe()
returns table (
  id uuid,
  article_id uuid,
  produit text,
  ancien_code text,
  nouveau_code text,
  message text,
  created_at timestamptz,
  notifie_le timestamptz,
  lue_le timestamptz,
  imprime_le timestamptz,
  imprime_par uuid
)
language sql
stable
security definer
set search_path = ''
as $function$
  select n.id, n.article_id, n.produit, n.ancien_code, n.nouveau_code,
    n.message, n.created_at, n.notifie_le, n.lue_le,
    n.imprime_le, n.imprime_par
  from public.notifications_employes as n
  join public.articles as a on a.id = n.article_id
  where a.actif is true
    and (
      public.current_employe_role() = 'PROPRIETAIRE'
      or n.employe_id = public.current_employe_id()
    )
  order by n.created_at desc
$function$;
revoke all on function public.get_notifications_employe()
  from public, anon, authenticated;
grant execute on function public.get_notifications_employe()
  to authenticated;
create or replace function public.get_demandes_reimpression_etiquette()
returns table (
  id uuid,
  article_id uuid,
  demandeur_id uuid,
  destinataire_id uuid,
  code text,
  produit text,
  image_url text,
  statut text,
  created_at timestamptz,
  notifie_le timestamptz,
  demandeur_nom text,
  destinataire_nom text
)
language sql
stable
security definer
set search_path = ''
as $function$
  select r.id, r.article_id, r.demandeur_id, r.destinataire_id,
    r.code, r.produit, r.image_url, r.statut, r.created_at, r.notifie_le,
    btrim(coalesce(dm.prenom, '') || ' ' || coalesce(dm.nom, '')),
    btrim(coalesce(ds.prenom, '') || ' ' || coalesce(ds.nom, ''))
  from public.demandes_reimpression_etiquette as r
  join public.articles as a on a.id = r.article_id
  left join public.employes as dm on dm.id = r.demandeur_id
  left join public.employes as ds on ds.id = r.destinataire_id
  where a.actif is true
    and (
      public.current_employe_role() = 'PROPRIETAIRE'
      or r.destinataire_id = public.current_employe_id()
      or r.demandeur_id = public.current_employe_id()
    )
  order by r.created_at desc
$function$;
revoke all on function public.get_demandes_reimpression_etiquette()
  from public, anon, authenticated;
grant execute on function public.get_demandes_reimpression_etiquette()
  to authenticated;
-- Remove queued and displayed notifications immediately when an entity is
-- archived/deleted. Their detail rows are also removed by normal FK cascades.
create or replace function app_private.purger_notifications_entite_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'DELETE' or
    (old.archive_le is null and new.archive_le is not null) then
    delete from app_private.envois_push as p
    where p.type in ('commande', 'vente', 'livraison')
      and p.element_id = old.id;
    delete from public.notifications_commandes_vente
    where commande_vente_id = old.id;
    delete from public.notifications_livraisons
    where commande_id = old.id;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;
revoke all on function app_private.purger_notifications_entite_vente()
  from public, anon, authenticated;
drop trigger if exists purger_notifications_entite_vente
  on public.commandes_vente;
create trigger purger_notifications_entite_vente
after update of archive_le or delete on public.commandes_vente
for each row execute function app_private.purger_notifications_entite_vente();
create or replace function app_private.purger_notifications_entite_commande_fournisseur()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'DELETE' or
    (old.archive_le is null and new.archive_le is not null) or
    (old.supprime_le is null and new.supprime_le is not null) or
    (old.statut <> 'ANNULEE' and new.statut = 'ANNULEE') then
    delete from app_private.envois_push as p
    where p.type in ('achat', 'bon_commande', 'commande_fournisseur')
      and p.element_id = old.id;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;
revoke all on function app_private.purger_notifications_entite_commande_fournisseur()
  from public, anon, authenticated;
drop trigger if exists purger_notifications_entite_commande_fournisseur
  on public.commandes_fournisseurs;
create trigger purger_notifications_entite_commande_fournisseur
after update of archive_le, supprime_le, statut or delete
on public.commandes_fournisseurs
for each row execute function app_private.purger_notifications_entite_commande_fournisseur();
create or replace function app_private.purger_notifications_entite_simulation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'DELETE' or
    (old.archive_le is null and new.archive_le is not null) or
    (old.supprime_le is null and new.supprime_le is not null) then
    delete from app_private.envois_push as p
    where p.type = 'simulation' and p.element_id = old.id;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;
revoke all on function app_private.purger_notifications_entite_simulation()
  from public, anon, authenticated;
drop trigger if exists purger_notifications_entite_simulation
  on public.simulations_objectif;
create trigger purger_notifications_entite_simulation
after update of archive_le, supprime_le or delete
on public.simulations_objectif
for each row execute function app_private.purger_notifications_entite_simulation();
create or replace function app_private.purger_notifications_entite_depense()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  delete from app_private.envois_push as p
  where p.type = 'depense' and p.element_id = old.id;
  delete from public.notifications_depenses
  where depense_id = old.id;
  return old;
end
$function$;
revoke all on function app_private.purger_notifications_entite_depense()
  from public, anon, authenticated;
drop trigger if exists purger_notifications_entite_depense
  on public.depenses;
create trigger purger_notifications_entite_depense
before delete on public.depenses
for each row execute function app_private.purger_notifications_entite_depense();
create or replace function app_private.purger_notifications_entite_article()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'DELETE' or (old.actif is true and new.actif is false) then
    delete from app_private.envois_push as p
    where p.type in ('code_barres', 'reimpression', 'impression')
      and p.element_id in (
        select n.id
        from public.notifications_employes as n
        where n.article_id = old.id
      );
    delete from app_private.envois_push as p
    where p.type in ('reimpression', 'impression')
      and p.element_id in (
        select r.id
        from public.demandes_reimpression_etiquette as r
        where r.article_id = old.id
      );
    delete from public.notifications_employes
    where article_id = old.id;
    update public.demandes_reimpression_etiquette
    set statut = 'TERMINEE', terminee_le = coalesce(terminee_le, clock_timestamp())
    where article_id = old.id and statut = 'A_IMPRIMER';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;
revoke all on function app_private.purger_notifications_entite_article()
  from public, anon, authenticated;
drop trigger if exists purger_notifications_entite_article
  on public.articles;
create trigger purger_notifications_entite_article
after update of actif or delete on public.articles
for each row execute function app_private.purger_notifications_entite_article();
notify pgrst, 'reload schema';
