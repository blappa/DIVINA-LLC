alter table public.commandes_fournisseurs
  add column reception_terminee_le timestamptz;

do $backfill$
declare
  v_restauration text := pg_catalog.current_setting(
    'app_private.restauration_bon_fournisseur', true
  );
begin
  perform pg_catalog.set_config('app_private.restauration_bon_fournisseur', 'on', true);
  update public.commandes_fournisseurs
  set reception_terminee_le = updated_at
  where statut = 'RECUE';
  perform pg_catalog.set_config(
    'app_private.restauration_bon_fournisseur', coalesce(v_restauration, ''), true
  );
end
$backfill$;

create function app_private.dater_reception_bon_fournisseur()
returns trigger language plpgsql set search_path = ''
as $function$
begin
  if new.statut = 'RECUE' then
    if tg_op = 'INSERT' or old.statut is distinct from 'RECUE' then
      new.reception_terminee_le := clock_timestamp();
    end if;
  elsif tg_op = 'UPDATE' and old.statut = 'RECUE' then
    new.reception_terminee_le := null;
  end if;
  return new;
end
$function$;
revoke all on function app_private.dater_reception_bon_fournisseur()
  from public, anon, authenticated;
create trigger dater_reception_bon_fournisseur
  before insert or update of statut on public.commandes_fournisseurs
  for each row execute function app_private.dater_reception_bon_fournisseur();

create index commandes_fournisseurs_archivage_automatique_idx
  on public.commandes_fournisseurs (reception_terminee_le)
  where statut = 'RECUE' and archive_le is null and supprime_le is null;

create trigger signaler_archivage_reception_fournisseur
  after update of archive_le, supprime_le on public.commandes_fournisseurs
  for each row when (
    new.archive_le is distinct from old.archive_le
    or new.supprime_le is distinct from old.supprime_le
  )
  execute function app_private.signaler_statut_reception_fournisseur();

create or replace function public.archiver_bon_fournisseur(p_commande_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  update public.commandes_fournisseurs
  set archive_le = coalesce(archive_le, clock_timestamp())
  where id = p_commande_id and supprime_le is null;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
end
$function$;

create function app_private.archiver_anciens_bons_fournisseurs()
returns void language sql set search_path = ''
as $function$
  update public.commandes_fournisseurs
  set archive_le = clock_timestamp()
  where statut = 'RECUE'
    and archive_le is null
    and supprime_le is null
    and reception_terminee_le < now() - interval '1 month'
$function$;
revoke all on function app_private.archiver_anciens_bons_fournisseurs()
  from public, anon, authenticated;

select cron.schedule(
  'divina-archiver-anciens-bons-fournisseurs',
  '0 1 * * *',
  'select app_private.archiver_anciens_bons_fournisseurs()'
);

notify pgrst, 'reload schema';