alter table public.demandes_approvisionnement
  add column archive_le timestamptz;

create index demandes_approvisionnement_archives_idx
  on public.demandes_approvisionnement (employe_id, archive_le desc)
  where archive_le is not null;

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
language sql
stable
security definer
set search_path = ''
as $function$
  select d.id, d.reference, d.article_id, a.code, a.nom, d.quantite,
    d.statut, d.motif, e.prenom, d.created_at
  from public.demandes_approvisionnement as d
  join public.articles as a on a.id = d.article_id
  join public.employes as e on e.id = d.employe_id
  where d.archive_le is null
    and (
      public.current_employe_role() = 'PROPRIETAIRE'
      or d.employe_id = public.current_employe_id()
    )
  order by d.created_at desc
$function$;

create function public.get_demandes_approvisionnement_archivees()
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
language sql
stable
security definer
set search_path = ''
as $function$
  select d.id, d.reference, d.article_id, a.code, a.nom, d.quantite,
    d.statut, d.motif, e.prenom, d.created_at
  from public.demandes_approvisionnement as d
  join public.articles as a on a.id = d.article_id
  join public.employes as e on e.id = d.employe_id
  where d.archive_le is not null
    and (
      public.current_employe_role() = 'PROPRIETAIRE'
      or d.employe_id = public.current_employe_id()
    )
  order by d.archive_le desc
$function$;

create function public.archiver_demande_approvisionnement(p_demande_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_demande public.demandes_approvisionnement%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select d.* into v_demande
  from public.demandes_approvisionnement as d
  where d.id = p_demande_id
    and (
      public.current_employe_role() = 'PROPRIETAIRE'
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

create function public.supprimer_demande_approvisionnement_archivee(
  p_demande_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_demande public.demandes_approvisionnement%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select d.* into v_demande
  from public.demandes_approvisionnement as d
  where d.id = p_demande_id
    and (
      public.current_employe_role() = 'PROPRIETAIRE'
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

revoke all on function public.get_demandes_approvisionnement_archivees()
  from public, anon, authenticated;
grant execute on function public.get_demandes_approvisionnement_archivees()
  to authenticated;
revoke all on function public.archiver_demande_approvisionnement(uuid)
  from public, anon, authenticated;
grant execute on function public.archiver_demande_approvisionnement(uuid)
  to authenticated;
revoke all on function public.supprimer_demande_approvisionnement_archivee(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_demande_approvisionnement_archivee(uuid)
  to authenticated;

create or replace function public.get_bons_fournisseurs_devise()
returns setof jsonb
language sql
stable
security definer
set search_path = ''
as $function$
  select to_jsonb(b) || jsonb_build_object(
    'devise', c.devise,
    'taux_usd', case when public.current_employe_role() = 'PROPRIETAIRE' then c.taux_usd end,
    'total_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then coalesce(c.total_devise, c.total) end,
    'payee', c.payee,
    'updated_at', c.updated_at,
    'simulation_id', case when public.current_employe_role() = 'PROPRIETAIRE' then c.simulation_id end,
    'simulation_numero', s.numero,
    'issue_de_simulation', c.simulation_id is not null,
    'reception_gestionnaire_autorisee', c.reception_gestionnaire_autorisee,
    'archive', c.archive_le is not null or c.statut = 'ANNULEE')
  from public.get_commandes_fournisseurs() as b
  join public.commandes_fournisseurs as c on c.id = b.id
  left join public.simulations_objectif as s on s.id = c.simulation_id
  where public.current_employe_role() = 'PROPRIETAIRE'
    or (
      public.current_employe_role() = 'GESTIONNAIRE'
      and c.reception_gestionnaire_autorisee is true
    )
  order by c.created_at desc
$function$;

create or replace function public.get_lignes_commande_fournisseur(
  p_commande_id uuid
)
returns table (
  id uuid,
  commande_id uuid,
  article_id uuid,
  code text,
  produit text,
  qte_commandee integer,
  qte_recue integer,
  prix_achat integer
)
language sql
stable
security definer
set search_path = ''
as $function$
  select l.id, l.commande_id, l.article_id, l.code, l.produit,
    l.qte_commandee, l.qte_recue,
    case when public.current_employe_role() = 'PROPRIETAIRE'
      then l.prix_achat end
  from public.commandes_fournisseurs_lignes as l
  join public.commandes_fournisseurs as c on c.id = l.commande_id
  where l.commande_id = p_commande_id
    and (
      public.current_employe_role() = 'PROPRIETAIRE'
      or (
        public.current_employe_role() = 'GESTIONNAIRE'
        and c.payee is true
        and c.reception_gestionnaire_autorisee is true
      )
    )
  order by l.produit
$function$;
revoke all on function public.get_lignes_commande_fournisseur(uuid)
  from public, anon, authenticated;
grant execute on function public.get_lignes_commande_fournisseur(uuid)
  to authenticated;

create or replace function public.verifier_acces_reception_fournisseur(
  p_commande_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_commande public.commandes_fournisseurs%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande
  from public.commandes_fournisseurs as c
  where c.id = p_commande_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  return v_commande.payee is true
    and (
      v_role = 'PROPRIETAIRE'
      or (
        v_role = 'GESTIONNAIRE'
        and v_commande.reception_gestionnaire_autorisee is true
      )
    );
end
$function$;
revoke all on function public.verifier_acces_reception_fournisseur(uuid)
  from public, anon, authenticated;
grant execute on function public.verifier_acces_reception_fournisseur(uuid)
  to authenticated;

create or replace function app_private.proteger_reception_gestionnaire()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_autorise boolean;
  v_payee boolean;
  v_commande uuid;
begin
  if public.current_employe_role() is distinct from 'GESTIONNAIRE' then
    return new;
  end if;
  if tg_table_name = 'commandes_fournisseurs' then
    v_commande := new.id;
  else
    v_commande := new.commande_id;
  end if;
  select c.reception_gestionnaire_autorisee, c.payee
    into v_autorise, v_payee
  from public.commandes_fournisseurs as c
  where c.id = v_commande
  for update;
  if v_payee is distinct from true then
    raise exception using errcode = '42501',
      message = 'Le bon doit être payé avant sa réception';
  end if;
  if v_autorise is distinct from true then
    raise exception using errcode = '42501',
      message = 'Réception non autorisée par le propriétaire';
  end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_reception_gestionnaire()
  from public, anon, authenticated;

create or replace function public.receptionner_ligne_commande(
  p_commande_id uuid,
  p_code text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_stock integer;
begin
  if auth.uid() is null or v_employe_id is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande
  from public.commandes_fournisseurs as c
  where c.id = p_commande_id
  for update;
  if not found or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002',
      message = 'Commande introuvable ou réception terminée';
  end if;
  if v_commande.payee is not true then
    raise exception using errcode = '42501',
      message = 'Le bon doit être payé avant sa réception';
  end if;
  if v_role = 'GESTIONNAIRE'
    and v_commande.reception_gestionnaire_autorisee is not true then
    raise exception using errcode = '42501',
      message = 'Réception non autorisée par le propriétaire';
  end if;

  select l.* into v_ligne
  from public.commandes_fournisseurs_lignes as l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
  for update;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Cet article ne figure pas sur la commande';
  end if;
  if v_ligne.qte_recue >= v_ligne.qte_commandee then
    raise exception using errcode = '22023',
      message = 'La quantité commandée pour cet article est déjà reçue';
  end if;
  update public.commandes_fournisseurs_lignes
    set qte_recue = qte_recue + 1
    where id = v_ligne.id
    returning * into v_ligne;
  update public.articles
    set quantite = quantite + 1, updated_at = clock_timestamp()
    where id = v_ligne.article_id
    returning quantite into v_stock;
  if v_stock is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  insert into public.mouvements_stock (
    article_id, employe_id, type, variation, reference_type, reference_id, motif
  ) values (
    v_ligne.article_id, v_employe_id, 'RECEPTION', 1,
    'COMMANDE_FOURNISSEUR', p_commande_id, 'Réception par scan'
  );
  update public.commandes_fournisseurs
    set statut = 'PARTIELLE', updated_at = clock_timestamp()
    where id = p_commande_id;
  return jsonb_build_object(
    'code', v_ligne.code,
    'produit', v_ligne.produit,
    'qte_recue', v_ligne.qte_recue,
    'qte_commandee', v_ligne.qte_commandee,
    'stock', v_stock
  );
end
$function$;
revoke all on function public.receptionner_ligne_commande(uuid, text)
  from public, anon, authenticated;
grant execute on function public.receptionner_ligne_commande(uuid, text)
  to authenticated;

create or replace function public.terminer_reception_commande(
  p_commande_id uuid,
  p_accepter_ecart boolean
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ecarts integer;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande
  from public.commandes_fournisseurs as c
  where c.id = p_commande_id
  for update;
  if not found or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002',
      message = 'Commande introuvable ou réception déjà terminée';
  end if;
  if v_commande.payee is not true then
    raise exception using errcode = '42501',
      message = 'Le bon doit être payé avant sa réception';
  end if;
  if v_role = 'GESTIONNAIRE'
    and v_commande.reception_gestionnaire_autorisee is not true then
    raise exception using errcode = '42501',
      message = 'Réception non autorisée par le propriétaire';
  end if;

  select count(*) into v_ecarts
  from public.commandes_fournisseurs_lignes as l
  where l.commande_id = p_commande_id
    and l.qte_recue < l.qte_commandee;
  if v_ecarts > 0 and p_accepter_ecart is not true then
    raise exception using errcode = '22023',
      message = 'Des quantités restent à recevoir';
  end if;
  if not exists (
    select 1
    from public.commandes_fournisseurs_lignes as l
    where l.commande_id = p_commande_id and l.qte_recue > 0
  ) then
    raise exception using errcode = '22023',
      message = 'Aucun article n’a été réceptionné';
  end if;

  update public.commandes_fournisseurs
    set statut = 'RECUE', updated_at = clock_timestamp()
    where id = p_commande_id;
  return jsonb_build_object(
    'id', p_commande_id,
    'statut', 'RECUE',
    'ecarts', v_ecarts
  );
end
$function$;
revoke all on function public.terminer_reception_commande(uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.terminer_reception_commande(uuid, boolean)
  to authenticated;

insert into storage.buckets (
  id, name, public, file_size_limit, allowed_mime_types
)
values (
  'photos-publicites-import',
  'photos-publicites-import',
  false,
  5242880,
  array['image/jpeg']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists photos_publicites_import_lecture on storage.objects;
create policy photos_publicites_import_lecture on storage.objects
  for select to authenticated
  using (
    bucket_id = 'photos-publicites-import'
    and exists (
      select 1
      from public.publicites as p
      where p.id::text = (storage.foldername(storage.objects.name))[1]
        and (
          public.current_employe_role() = 'PROPRIETAIRE'
          or (
            public.current_employe_role() = 'GESTIONNAIRE'
            and (
              p.cree_par = public.current_employe_id()
              or p.assigned_to = public.current_employe_id()
            )
          )
        )
    )
  );

drop policy if exists photos_publicites_import_ajout on storage.objects;
create policy photos_publicites_import_ajout on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'photos-publicites-import'
    and name ~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,120}[.]jpg$'
    and exists (
      select 1
      from public.publicites as p
      where p.id::text = (storage.foldername(storage.objects.name))[1]
        and (
          public.current_employe_role() = 'PROPRIETAIRE'
          or (
            public.current_employe_role() = 'GESTIONNAIRE'
            and p.cree_par = public.current_employe_id()
          )
        )
    )
  );

drop policy if exists photos_publicites_import_suppression on storage.objects;
create policy photos_publicites_import_suppression on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'photos-publicites-import'
    and exists (
      select 1
      from public.publicites as p
      where p.id::text = (storage.foldername(storage.objects.name))[1]
        and (
          public.current_employe_role() = 'PROPRIETAIRE'
          or (
            public.current_employe_role() = 'GESTIONNAIRE'
            and p.cree_par = public.current_employe_id()
          )
        )
    )
  );

notify pgrst, 'reload schema';