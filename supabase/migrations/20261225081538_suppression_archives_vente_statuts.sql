create or replace function public.supprimer_commande_vente(p_commande_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_commande public.commandes_vente%rowtype;
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_archivee boolean;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'VENDEUR') then
    raise exception using errcode = '42501',
      message = 'Employé non autorisé à supprimer une commande';
  end if;

  select * into v_livraison from public.livraisons_commandes_vente
  where commande_id = p_commande_id for update;
  select * into v_commande from public.commandes_vente
  where id = p_commande_id for update;
  if v_commande.id is null then
    raise exception using errcode = '55000', message = 'Commande introuvable';
  end if;
  if app_private.groupe_vente_visible(p_commande_id, v_commande.cree_par) is not true then
    raise exception using errcode = '55000', message = 'Commande introuvable';
  end if;

  v_archivee := app_private.commande_vente_est_archivee(
    v_commande.archive_le, v_commande.archive_restauree_le, v_commande.cree_le
  );
  if v_archivee
    and app_private.est_intervenant_commande_vente(p_commande_id) is not true then
    raise exception using errcode = '42501',
      message = 'Seuls les intervenants peuvent supprimer cette archive';
  end if;
  if v_role = 'VENDEUR' then
    if not v_archivee or v_commande.statut not in ('A_VALIDER', 'ANNULEE') then
      raise exception using errcode = '42501',
        message = 'Suppression interdite : seuls les statuts À valider et Annulée archivés sont autorisés pour un vendeur';
    end if;
  end if;

  if not (v_archivee and v_commande.statut in ('A_VALIDER', 'ANNULEE'))
    and v_commande.cree_le > now() - interval '1 year' then
    raise exception using errcode = '55000',
      message = 'Une commande ne peut être supprimée qu''après 1 an';
  end if;

  if v_livraison.commande_id is null then
    select * into v_livraison from public.livraisons_commandes_vente
    where commande_id = p_commande_id for update;
  end if;
  if v_commande.statut = 'LIVREE' or v_commande.livree_le is not null
    or v_livraison.statut = 'LIVREE' then
    raise exception using errcode = '55000',
      message = 'Une commande livrée ne peut pas être supprimée';
  end if;
  if v_livraison.retrait_confirme_le is not null
    or exists (
      select 1 from public.commandes_vente_lignes
      where commande_id = p_commande_id and quantite_confirmee > 0
    ) then
    raise exception using errcode = '55000',
      message = 'Les articles retirés doivent être retournés avant suppression';
  end if;

  update public.brouillons_vente set commande_id = null
  where commande_id = p_commande_id;
  delete from public.commandes_vente where id = p_commande_id;
end
$function$;

revoke all on function public.supprimer_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_commande_vente(uuid) to authenticated;

notify pgrst, 'reload schema';
create table app_private.commandes_vente_intervenants (
  commande_id uuid not null references public.commandes_vente(id) on delete cascade,
  employe_id uuid not null,
  primary key (commande_id, employe_id)
);

alter table app_private.commandes_vente_intervenants enable row level security;
revoke all on app_private.commandes_vente_intervenants from public, anon, authenticated;

insert into app_private.commandes_vente_intervenants (commande_id, employe_id)
select c.id, intervenant.id
from public.commandes_vente c
cross join lateral unnest(array[c.cree_par, c.assigne_a]) intervenant(id)
where intervenant.id is not null
union
select a.commande_id, a.employe_id
from public.commandes_vente_assignees a
join public.commandes_vente c on c.id = a.commande_id
where a.employe_id is not null
union
select m.commande_id, m.acteur_id
from public.commandes_vente_modifications m
join public.commandes_vente c on c.id = m.commande_id
where m.acteur_id is not null
union
select l.commande_id, intervenant.id
from public.livraisons_commandes_vente l
join public.commandes_vente c on c.id = l.commande_id
cross join lateral unnest(array[l.affecte_par, l.retrait_confirme_par]) intervenant(id)
where intervenant.id is not null
on conflict do nothing;

create function app_private.enregistrer_intervenant_commande_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_commande uuid;
begin
  if tg_table_name = 'commandes_vente' then
    if tg_op = 'INSERT' and new.cree_par is not null then
      insert into app_private.commandes_vente_intervenants (commande_id, employe_id)
      values (new.id, new.cree_par)
      on conflict do nothing;
    end if;
  end if;
  if auth.uid() is null or v_employe is null then
    return null;
  end if;
  if tg_table_name = 'commandes_vente' then
    v_commande := case when tg_op = 'DELETE' then old.id else new.id end;
  else
    v_commande := case when tg_op = 'DELETE' then old.commande_id else new.commande_id end;
  end if;
  insert into app_private.commandes_vente_intervenants (commande_id, employe_id)
  select v_commande, v_employe
  where exists (select 1 from public.commandes_vente c where c.id = v_commande)
  on conflict do nothing;
  return null;
end
$function$;
revoke all on function app_private.enregistrer_intervenant_commande_vente()
  from public, anon, authenticated;

create trigger commandes_vente_intervenant
after insert or update on public.commandes_vente
for each row execute function app_private.enregistrer_intervenant_commande_vente();
create trigger commandes_vente_lignes_intervenant
after insert or update or delete on public.commandes_vente_lignes
for each row execute function app_private.enregistrer_intervenant_commande_vente();
create trigger commandes_vente_assignees_intervenant
after insert or update or delete on public.commandes_vente_assignees
for each row execute function app_private.enregistrer_intervenant_commande_vente();
create trigger livraisons_commandes_vente_intervenant
after insert or update or delete on public.livraisons_commandes_vente
for each row execute function app_private.enregistrer_intervenant_commande_vente();
create trigger demandes_contact_commande_vente_intervenant
after insert or update or delete on app_private.demandes_contact_commande_vente
for each row execute function app_private.enregistrer_intervenant_commande_vente();

create function app_private.enregistrer_intervenant_scan_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_ligne uuid := case when tg_op = 'DELETE' then old.ligne_id else new.ligne_id end;
begin
  if auth.uid() is not null and v_employe is not null then
    insert into app_private.commandes_vente_intervenants (commande_id, employe_id)
    select l.commande_id, v_employe
    from public.commandes_vente_lignes l where l.id = v_ligne
    on conflict do nothing;
  end if;
  return null;
end
$function$;
revoke all on function app_private.enregistrer_intervenant_scan_vente()
  from public, anon, authenticated;
create trigger scans_retrait_livraison_intervenant
after insert or update or delete on public.scans_retrait_livraison
for each row execute function app_private.enregistrer_intervenant_scan_vente();

create function app_private.enregistrer_intervenant_document_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is not null and v_employe is not null and (
    (tg_op <> 'INSERT' and old.bucket_id = 'preuves-paiement-commandes')
    or (tg_op <> 'DELETE' and new.bucket_id = 'preuves-paiement-commandes')
  ) then
    insert into app_private.commandes_vente_intervenants (commande_id, employe_id)
    select c.id, v_employe from public.commandes_vente c
    where c.id::text in (
      case when tg_op <> 'INSERT' and old.bucket_id = 'preuves-paiement-commandes'
        then split_part(old.name, '/', 1) end,
      case when tg_op <> 'DELETE' and new.bucket_id = 'preuves-paiement-commandes'
        then split_part(new.name, '/', 1) end
    )
    on conflict do nothing;
  end if;
  return null;
end
$function$;
revoke all on function app_private.enregistrer_intervenant_document_vente()
  from public, anon, authenticated;
create trigger documents_vente_intervenant
after insert or update or delete on storage.objects
for each row execute function app_private.enregistrer_intervenant_document_vente();

create function app_private.est_intervenant_commande_vente(p_commande_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1 from app_private.commandes_vente_intervenants i
    where i.commande_id = p_commande_id
      and i.employe_id = public.current_employe_id()
  )
$function$;
revoke all on function app_private.est_intervenant_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function app_private.est_intervenant_commande_vente(uuid)
  to authenticated;

create function app_private.commande_vente_archive_visible(p_commande_id uuid)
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
        not app_private.commande_vente_est_archivee(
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

create policy commandes_vente_archives_intervenants
on public.commandes_vente as restrictive for select to authenticated
using (app_private.commande_vente_archive_visible(id));

create or replace function public.archiver_commande_vente(p_commande_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  perform 1 from public.commandes_vente c
  where c.id = p_commande_id
    and app_private.groupe_vente_visible(c.id, c.cree_par)
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Commande introuvable';
  end if;
  if app_private.est_intervenant_commande_vente(p_commande_id) is not true then
    raise exception using errcode = '42501',
      message = 'Seuls les intervenants peuvent archiver cette commande';
  end if;
  update public.commandes_vente
  set archive_le = coalesce(archive_le, clock_timestamp())
  where id = p_commande_id;
end
$function$;
revoke all on function public.archiver_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.archiver_commande_vente(uuid) to authenticated;

create or replace function public.restaurer_commande_vente(p_commande_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_commande public.commandes_vente%rowtype;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_vente c
  where c.id = p_commande_id
    and app_private.groupe_vente_visible(c.id, c.cree_par)
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Commande introuvable';
  end if;
  if app_private.est_intervenant_commande_vente(p_commande_id) is not true then
    raise exception using errcode = '42501',
      message = 'Seuls les intervenants peuvent restaurer cette commande';
  end if;
  if not app_private.commande_vente_est_archivee(
    v_commande.archive_le, v_commande.archive_restauree_le, v_commande.cree_le
  ) then
    raise exception using errcode = '55000',
      message = 'Cette commande n’est pas archivée';
  end if;
  update public.commandes_vente
  set archive_le = null, archive_restauree_le = clock_timestamp()
  where id = p_commande_id;
end
$function$;
revoke all on function public.restaurer_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.restaurer_commande_vente(uuid) to authenticated;
