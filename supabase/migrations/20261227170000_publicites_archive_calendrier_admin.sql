alter table public.publicites
  add column if not exists archive boolean not null default false;

create index if not exists publicites_groupe_archive_created_idx
  on public.publicites(groupe_id, archive, created_at desc);

create or replace function public.dashboard_ca_administrateur_groupe(
  p_groupe_id uuid, p_mois date
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_semaine date := date_trunc('week', now() at time zone 'Africa/Douala')::date;
  v_mois_courant date := date_trunc('month', now() at time zone 'Africa/Douala')::date;
  v_annee date := date_trunc('year', now() at time zone 'Africa/Douala')::date;
  v_mois date;
  v_resultat jsonb;
begin
  if auth.uid() is null or not exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid()
      and e.actif is true and e.role = 'ADMINISTRATEUR'
  ) then
    raise exception using errcode = '42501', message = 'Administrateur actif requis.';
  end if;
  if p_groupe_id is null or not exists (
    select 1 from public.groupes g where g.id = p_groupe_id
  ) or p_mois is null then
    raise exception using errcode = '22023', message = 'Groupe ou mois invalide.';
  end if;
  v_mois := date_trunc('month', p_mois::timestamp)::date;

  with mouvements as (
    select coalesce(m.date_comptable, c.cree_le, m.created_at at time zone 'UTC') as date_comptable,
      case when m.montant < 0 then null
        when m.type = 'VERSEMENT' then m.montant else -m.montant end::bigint as total
    from public.tresorerie_mouvements m
    left join public.commandes_vente c on c.id = m.commande_id
    where m.groupe_id = p_groupe_id and m.type in ('VERSEMENT', 'RETRAIT')
    union all
    select coalesce(c.cree_le, v.created_at),
      case when v.total < 0 then null else v.total::bigint end
    from public.ventes v
    join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where vg.groupe_id = p_groupe_id and v.annulee_le is null
      and (v.commande_vente_id is null or not exists (
        select 1 from public.tresorerie_mouvements m
        where m.commande_id = v.commande_vente_id and m.type = 'VERSEMENT'
      ))
  ), jours as (
    select (date_comptable at time zone 'Africa/Douala')::date as jour,
      sum(total)::bigint as total, bool_or(total is null) as invalide
    from mouvements
    where date_comptable >=
      (least(v_annee, v_semaine, v_mois)::timestamp at time zone 'Africa/Douala')
      and date_comptable <
      (greatest(v_annee + interval '1 year', v_semaine + interval '7 days',
        v_mois + interval '1 month') at time zone 'Africa/Douala')
    group by 1
  ), ventes_jour as (
    select (coalesce(c.cree_le, v.created_at) at time zone 'Africa/Douala')::date as jour,
      count(distinct v.commande_vente_id)::integer as commandes,
      coalesce(sum(v.qte), 0)::bigint as quantite
    from public.ventes v
    join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where vg.groupe_id = p_groupe_id and v.annulee_le is null
      and coalesce(c.cree_le, v.created_at) >=
        (v_mois::timestamp at time zone 'Africa/Douala')
      and coalesce(c.cree_le, v.created_at) <
        ((v_mois + interval '1 month')::timestamp at time zone 'Africa/Douala')
    group by 1
  )
  select jsonb_build_object(
    'montant_invalide', coalesce(bool_or(j.invalide), false),
    'ca_semaine', coalesce(sum(j.total) filter (
      where j.jour >= v_semaine and j.jour < v_semaine + 7), 0),
    'ca_mois', coalesce(sum(j.total) filter (
      where j.jour >= v_mois_courant and j.jour < v_mois_courant + interval '1 month'), 0),
    'ca_annee', coalesce(sum(j.total) filter (
      where j.jour >= v_annee and j.jour < v_annee + interval '1 year'), 0),
    'jours', coalesce(jsonb_agg(jsonb_build_object(
      'date', j.jour,
      'total', j.total,
      'commandes', coalesce(vj.commandes, 0),
      'quantite', coalesce(vj.quantite, 0)
    ) order by j.jour) filter (
      where j.jour >= v_mois and j.jour < v_mois + interval '1 month'), '[]'::jsonb)
  ) into v_resultat
  from jours j
  left join ventes_jour vj on vj.jour = j.jour;

  if (v_resultat ->> 'montant_invalide')::boolean then
    raise exception using errcode = '22023', message = 'Montant de chiffre d’affaires invalide.';
  end if;
  return v_resultat - 'montant_invalide';
end
$function$;

revoke all on function public.dashboard_ca_administrateur_groupe(uuid, date)
  from public, anon, authenticated;
grant execute on function public.dashboard_ca_administrateur_groupe(uuid, date)
  to authenticated;

-- L'administrateur peut lire les commandes de tous les groupes, y compris
-- leurs lignes et pièces jointes. Les écritures restent soumises aux règles
-- existantes réservées aux propriétaires et aux employés opérationnels.
drop policy if exists isolation_groupe on public.commandes_vente;
create policy isolation_groupe on public.commandes_vente
as restrictive for select to authenticated
using (
  public.current_employe_role() in ('ADMINISTRATEUR', 'LIVREUR')
  or app_private.groupe_visible(groupe_id)
);

drop policy if exists commandes_vente_administrateur_lecture
  on public.commandes_vente;
create policy commandes_vente_administrateur_lecture
  on public.commandes_vente for select to authenticated
  using (public.current_employe_role() = 'ADMINISTRATEUR');

create or replace function app_private.commande_vente_archive_visible(
  p_commande_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1 from public.commandes_vente c
    where c.id = p_commande_id
      and (
        public.current_employe_role() = 'ADMINISTRATEUR'
        or not app_private.commande_vente_est_archivee(
          c.archive_le, c.archive_restauree_le, c.cree_le
        )
        or app_private.est_intervenant_commande_vente(c.id)
      )
  )
$function$;
revoke all on function app_private.commande_vente_archive_visible(uuid)
  from public, anon, authenticated;
grant execute on function app_private.commande_vente_archive_visible(uuid)
  to authenticated;

create or replace function public.get_demande_contact_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_resultat jsonb;
  v_contact text;
  v_autorise boolean;
begin
  if auth.uid() is null or public.current_employe_id() is null
     or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé.';
  end if;
  select c.client_telephone, c.contact_gestionnaire_autorise
  into v_contact, v_autorise
  from public.commandes_vente c
  where c.id = p_commande_id
    and (v_role = 'ADMINISTRATEUR' or app_private.groupe_visible(c.groupe_id));
  if not found then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  select jsonb_build_object(
    'en_attente', true,
    'telephone', case when v_role = 'PROPRIETAIRE' then d.telephone else null end
  ) into v_resultat
  from app_private.demandes_contact_commande_vente d
  where d.commande_id = p_commande_id;
  return coalesce(v_resultat, jsonb_build_object('en_attente', false))
    || jsonb_build_object(
      'telephone_present', nullif(btrim(coalesce(v_contact, '')), '') is not null,
      'telephone_actuel', case
        when v_role = 'PROPRIETAIRE' or v_autorise or v_role = 'ADMINISTRATEUR'
        then v_contact end,
      'autorise', v_autorise
    );
end
$function$;
revoke all on function public.get_demande_contact_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.get_demande_contact_commande_vente(uuid)
  to authenticated;

create or replace function public.get_suivi_commandes_vente()
returns table (
  commande_id uuid,
  cree_par_nom text,
  suivi jsonb,
  livreur_id uuid,
  livreur_nom text,
  livreur_role text,
  livraison_statut text,
  acceptee_le timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null or v_employe_id is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR', 'ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
  select c.id,
    nullif(btrim(concat_ws(' ', createur.prenom, createur.nom)), ''),
    coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', e.id,
        'nom', nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
        'role', e.role
      ) order by e.prenom, e.nom)
      from public.commandes_vente_assignees a
      join public.employes e on e.id = a.employe_id
      where a.commande_id = c.id
    ), '[]'::jsonb),
    l.livreur_id,
    nullif(btrim(concat_ws(' ', liv.prenom, liv.nom)), ''),
    liv.role,
    l.statut,
    l.acceptee_le
  from public.commandes_vente c
  join public.employes createur on createur.id = c.cree_par
  left join public.livraisons_commandes_vente l on l.commande_id = c.id
  left join public.employes liv on liv.id = l.livreur_id
  where v_role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
    or c.cree_par = v_employe_id or c.assigne_a = v_employe_id
    or l.livreur_id = v_employe_id
    or exists (
      select 1 from public.commandes_vente_assignees a
      where a.commande_id = c.id and a.employe_id = v_employe_id
    );
end
$function$;
revoke all on function public.get_suivi_commandes_vente()
  from public, anon, authenticated;
grant execute on function public.get_suivi_commandes_vente() to authenticated;

create or replace function public.get_livraison_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in (
      'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR', 'ADMINISTRATEUR'
    ) then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select l.* into v_livraison
  from public.livraisons_commandes_vente l
  where l.commande_id = p_commande_id
    and (v_role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
      or l.livreur_id = public.current_employe_id()
      or exists (
        select 1 from public.commandes_vente_assignees a
        where a.commande_id = p_commande_id
          and a.employe_id = public.current_employe_id()
      ));
  if v_livraison.commande_id is null then return null; end if;
  return jsonb_build_object(
    'commande_id', v_livraison.commande_id,
    'livreur_id', v_livraison.livreur_id,
    'statut', v_livraison.statut,
    'affectee_le', v_livraison.affectee_le,
    'accepter_avant', v_livraison.accepter_avant,
    'acceptee_le', v_livraison.acceptee_le,
    'livrer_avant', v_livraison.livrer_avant,
    'terminee_le', v_livraison.terminee_le,
    'motif_non_livree', v_livraison.motif_non_livree,
    'reactivation_count', v_livraison.reactivation_count,
    'retrait_confirme_le', v_livraison.retrait_confirme_le
  );
end
$function$;
revoke all on function public.get_livraison_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.get_livraison_commande_vente(uuid)
  to authenticated;

create or replace function public.publicite_suppression_autorisee(
  p_publicite_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_publicite public.publicites%rowtype;
begin
  if auth.uid() is null or v_employe is null or not exists (
    select 1 from public.employes e
    where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif
  ) then
    raise exception using errcode = '42501', message = 'Employé actif requis.';
  end if;
  select * into v_publicite from public.publicites p
  where p.id = p_publicite_id
    and app_private.groupe_publicite_accessible(p.groupe_id);
  if not found or not (
    v_role in ('PROPRIETAIRE', 'ADMINISTRATEUR')
    or (v_role = 'GESTIONNAIRE' and v_publicite.cree_par = v_employe)
  ) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
  return v_publicite.archive is true and not exists (
    select 1 from public.commandes_vente c
    where (
      c.publicite_id = p_publicite_id
      or exists (
        select 1 from app_private.publicites_recus r
        where r.publicite_id = p_publicite_id and r.commande_id = c.id
      )
    )
      and (c.livree_le is not null or c.statut in (
        'LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'RETOURNEE'
      ))
  );
end
$function$;
revoke all on function public.publicite_suppression_autorisee(uuid)
  from public, anon, authenticated;
grant execute on function public.publicite_suppression_autorisee(uuid)
  to authenticated;

create or replace function public.supprimer_publicite_archivee(
  p_publicite_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not public.publicite_suppression_autorisee(p_publicite_id) then
    raise exception using errcode = '55000',
      message = 'Cette publicité doit être archivée et ne doit pas être liée à une commande payée et confirmée.';
  end if;
  delete from public.publicites where id = p_publicite_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Publicité introuvable.';
  end if;
end
$function$;
revoke all on function public.supprimer_publicite_archivee(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_publicite_archivee(uuid)
  to authenticated;

create or replace function app_private.proteger_suppression_publicite()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.archive is not true then
    raise exception using errcode = '55000',
      message = 'Archivez d’abord cette publicité avant de la supprimer.';
  end if;
  if exists (
    select 1 from public.commandes_vente c
    where (
      c.publicite_id = old.id
      or exists (
        select 1 from app_private.publicites_recus r
        where r.publicite_id = old.id and r.commande_id = c.id
      )
    )
      and (c.livree_le is not null or c.statut in (
        'LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'RETOURNEE'
      ))
  ) then
    raise exception using errcode = '55000',
      message = 'Cette publicité est liée à une commande payée et confirmée. Archivez-la sans la supprimer.';
  end if;
  delete from app_private.demandes_publicitaires_lignes l
  using app_private.demandes_publicitaires d,
        app_private.publicites_recus r
  where l.demande_id = d.id
    and d.publicite_id = r.publicite_id
    and r.publicite_id = old.id;
  delete from app_private.demandes_publicitaires d
  using app_private.publicites_recus r
  where d.publicite_id = r.publicite_id and r.publicite_id = old.id;
  delete from app_private.publicites_recus r
  where r.publicite_id = old.id;
  return old;
end
$function$;
revoke all on function app_private.proteger_suppression_publicite()
  from public, anon, authenticated;
drop trigger if exists proteger_suppression_publicite on public.publicites;
create trigger proteger_suppression_publicite
before delete on public.publicites
for each row execute function app_private.proteger_suppression_publicite();
