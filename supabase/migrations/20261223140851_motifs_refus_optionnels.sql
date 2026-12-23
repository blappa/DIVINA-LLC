create or replace function public.decider_demande_approvisionnement(
  p_demande_id uuid,
  p_approuver boolean,
  p_fournisseur text default null,
  p_motif text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_demande public.demandes_approvisionnement%rowtype;
  v_article public.articles%rowtype;
  v_employe public.employes%rowtype;
  v_resultat jsonb;
  v_motif text := nullif(btrim(p_motif), '');
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  if p_approuver and nullif(btrim(p_fournisseur), '') is null then
    raise exception using errcode = '22023',
      message = 'Indiquez le fournisseur pour confirmer la réception';
  end if;

  select d.* into v_demande from public.demandes_approvisionnement d
  where d.id = p_demande_id
    and app_private.groupe_visible(
      app_private.groupe_employe(d.employe_id)
    )
  for update;
  if v_demande.id is null or v_demande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000',
      message = 'Demande introuvable, inaccessible ou déjà traitée';
  end if;
  select a.* into v_article from public.articles a
  where a.id = v_demande.article_id for update;
  select e.* into v_employe from public.employes e
  where e.id = v_demande.employe_id;
  if v_article.id is null or v_employe.id is null then
    raise exception using errcode = 'P0002',
      message = 'Article ou demandeur introuvable';
  end if;

  if p_approuver then
    if not v_article.actif then
      update public.articles
      set actif = true, supprime_definitivement = false, updated_at = now()
      where id = v_article.id;
    end if;
    v_resultat := public.enregistrer_approvisionnement(
      v_article.code, v_demande.quantite, btrim(p_fournisseur),
      to_char(current_date, 'DD/MM/YYYY'), null, null
    );
    update public.demandes_approvisionnement
    set statut = 'APPROUVEE', approuve_par = public.current_employe_id(),
        traitee_le = now()
    where id = v_demande.id;
  else
    update public.demandes_approvisionnement
    set statut = 'REFUSEE', motif = v_motif,
        approuve_par = public.current_employe_id(), traitee_le = now()
    where id = v_demande.id;
  end if;

  insert into public.notifications_approvisionnement(
    demande_id, employe_id, message
  ) values (
    v_demande.id,
    v_demande.employe_id,
    case when p_approuver then
      format('Demande %s approuvée : %s unités de %s sont en stock.',
        v_demande.reference, v_demande.quantite, v_article.nom)
    else
      format('Demande %s refusée%s', v_demande.reference,
        case when v_motif is null then '.' else format(' : %s', v_motif) end)
    end
  );

  return jsonb_build_object(
    'id', v_demande.id,
    'reference', v_demande.reference,
    'statut', case when p_approuver then 'APPROUVEE' else 'REFUSEE' end,
    'article', v_article.nom,
    'quantite', v_demande.quantite,
    'stock', case when p_approuver
      then (v_resultat ->> 'quantite')::integer else v_article.quantite end
  );
end
$function$;

alter function public.decider_demande_approvisionnement(
  uuid, boolean, text, text
) set timezone to 'Africa/Douala';

create or replace function public.traiter_depense_gestionnaire(
  p_depense_id uuid,
  p_approuver boolean,
  p_motif text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'GESTIONNAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au gestionnaire';
  end if;
  if p_approuver is null then
    raise exception using errcode = '22023', message = 'Décision invalide';
  end if;

  update public.depenses
  set statut_validation = case
        when p_approuver then 'EN_ATTENTE_PROPRIETAIRE' else 'REFUSEE' end,
      validee_par_gestionnaire = v_employe,
      validee_le_gestionnaire = now(),
      refusee_par = case when p_approuver then null else v_employe end,
      refusee_le = case when p_approuver then null else now() end,
      motif_refus = case when p_approuver then null
        else nullif(btrim(p_motif), '') end
  where id = p_depense_id
    and statut_validation = 'EN_ATTENTE_GESTIONNAIRE'
    and cree_par is distinct from v_employe;
  if not found then
    raise exception using errcode = '55000',
      message = 'Dépense déjà traitée ou inaccessible';
  end if;
end
$function$;

revoke all on function public.traiter_depense_gestionnaire(uuid, boolean, text)
  from public, anon, authenticated;
grant execute on function public.traiter_depense_gestionnaire(uuid, boolean, text)
  to authenticated;

drop policy if exists demandes_approvisionnement_read_owner_or_self
  on public.demandes_approvisionnement;
create policy demandes_approvisionnement_read_owner_or_self
on public.demandes_approvisionnement for select to authenticated
using (
  (
    (select public.current_employe_role()) = 'PROPRIETAIRE'
    and app_private.groupe_visible(
      app_private.groupe_employe(employe_id)
    )
  )
  or employe_id = (select public.current_employe_id())
);

drop policy if exists notifications_approvisionnement_read_owner_or_self
  on public.notifications_approvisionnement;
create policy notifications_approvisionnement_read_owner_or_self
on public.notifications_approvisionnement for select to authenticated
using (
  (
    (select public.current_employe_role()) = 'PROPRIETAIRE'
    and exists (
      select 1 from public.demandes_approvisionnement d
      where d.id = notifications_approvisionnement.demande_id
        and app_private.groupe_visible(
          app_private.groupe_employe(d.employe_id)
        )
    )
  )
  or employe_id = (select public.current_employe_id())
);

create or replace function public.get_demandes_approvisionnement()
returns table (
  id uuid,
  reference text,
  article_id uuid,
  code text,
  produit text,
  quantite integer,
  statut text,
  motif text,
  demandeur text,
  created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select d.id, d.reference, d.article_id, a.code, a.nom, d.quantite,
    d.statut, d.motif, e.prenom, d.created_at
  from public.demandes_approvisionnement d
  join public.articles a on a.id = d.article_id
  join public.employes e on e.id = d.employe_id
  where d.archive_le is null
    and (
      (
        public.current_employe_role() = 'PROPRIETAIRE'
        and app_private.groupe_visible(
          app_private.groupe_employe(d.employe_id)
        )
      )
      or d.employe_id = public.current_employe_id()
    )
  order by d.created_at desc
$function$;

create or replace function public.get_demandes_approvisionnement_archivees()
returns table (
  id uuid,
  reference text,
  article_id uuid,
  code text,
  produit text,
  quantite integer,
  statut text,
  motif text,
  demandeur text,
  created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select d.id, d.reference, d.article_id, a.code, a.nom, d.quantite,
    d.statut, d.motif, e.prenom, d.created_at
  from public.demandes_approvisionnement d
  join public.articles a on a.id = d.article_id
  join public.employes e on e.id = d.employe_id
  where d.archive_le is not null
    and (
      (
        public.current_employe_role() = 'PROPRIETAIRE'
        and app_private.groupe_visible(
          app_private.groupe_employe(d.employe_id)
        )
      )
      or d.employe_id = public.current_employe_id()
    )
  order by d.archive_le desc
$function$;

create or replace function public.get_notifications_approvisionnement()
returns table (
  id uuid,
  demande_id uuid,
  message text,
  notifie_le timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select n.id, n.demande_id, n.message, n.notifie_le
  from public.notifications_approvisionnement n
  join public.demandes_approvisionnement d on d.id = n.demande_id
  where n.employe_id = public.current_employe_id()
    and n.lue_le is null
    and d.archive_le is null
    and app_private.groupe_visible(
      app_private.groupe_employe(d.employe_id)
    )
  order by n.created_at
$function$;

create or replace function public.archiver_demande_approvisionnement(
  p_demande_id uuid
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_demande public.demandes_approvisionnement%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '')
      not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select d.* into v_demande
  from public.demandes_approvisionnement d
  where d.id = p_demande_id
    and (
      (
        public.current_employe_role() = 'PROPRIETAIRE'
        and app_private.groupe_visible(
          app_private.groupe_employe(d.employe_id)
        )
      )
      or d.employe_id = public.current_employe_id()
    )
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Demande introuvable';
  end if;
  if v_demande.statut <> 'REFUSEE' then
    raise exception using errcode = '55000',
      message = 'Seules les demandes refusées peuvent être archivées';
  end if;
  update public.demandes_approvisionnement
  set archive_le = coalesce(archive_le, clock_timestamp())
  where id = p_demande_id;
end
$function$;

create or replace function public.supprimer_demande_approvisionnement_archivee(
  p_demande_id uuid
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_demande public.demandes_approvisionnement%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '')
      not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select d.* into v_demande
  from public.demandes_approvisionnement d
  where d.id = p_demande_id
    and (
      (
        public.current_employe_role() = 'PROPRIETAIRE'
        and app_private.groupe_visible(
          app_private.groupe_employe(d.employe_id)
        )
      )
      or d.employe_id = public.current_employe_id()
    )
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Demande introuvable';
  end if;
  if v_demande.archive_le is null or v_demande.statut <> 'REFUSEE' then
    raise exception using errcode = '55000',
      message = 'La demande refusée doit d’abord être archivée';
  end if;
  delete from public.demandes_approvisionnement where id = p_demande_id;
end
$function$;

drop policy if exists depenses_validate_proprietaire on public.depenses;
create policy depenses_validate_proprietaire on public.depenses
for update to authenticated
using (
  (select public.current_employe_role()) = 'PROPRIETAIRE'
  and statut_validation in (
    'EN_ATTENTE_GESTIONNAIRE', 'EN_ATTENTE_PROPRIETAIRE'
  )
)
with check (
  (select public.current_employe_role()) = 'PROPRIETAIRE'
  and (
    (
      statut_validation = 'VALIDEE'
      and validee_par_proprietaire = (select public.current_employe_id())
      and validee_le_proprietaire is not null
      and refusee_par is null
      and refusee_le is null
      and motif_refus is null
    )
    or (
      statut_validation = 'REFUSEE'
      and refusee_par = (select public.current_employe_id())
      and refusee_le is not null
      and validee_par_proprietaire is null
      and validee_le_proprietaire is null
    )
  )
);

notify pgrst, 'reload schema';
