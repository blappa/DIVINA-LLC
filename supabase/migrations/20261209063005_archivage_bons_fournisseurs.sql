alter table public.commandes_fournisseurs
  add column archive_le timestamptz,
  add column supprime_le timestamptz,
  add column statut_avant_annulation text,
  add column objectif_statut_avant_annulation text,
  add column simulation_avant_annulation uuid,
  add column simulation_snapshot_avant_annulation jsonb;

-- L'annulation existante n'accepte que les bons en attente.
update public.commandes_fournisseurs
set statut_avant_annulation = 'EN_ATTENTE', simulation_avant_annulation = simulation_id
where statut = 'ANNULEE';

create or replace function public.get_commandes_fournisseurs()
returns table (
  id uuid, reference text, fournisseur_id uuid, statut text,
  date_commande date, date_prevue date, total integer, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select c.id, c.reference, c.fournisseur_id, c.statut, c.date_commande,
    c.date_prevue,
    case when public.current_employe_role() = 'PROPRIETAIRE' then c.total end,
    c.created_at
  from public.commandes_fournisseurs c
  where public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
    and c.supprime_le is null
  order by c.created_at desc
$function$;

create or replace function public.get_bons_fournisseurs_devise()
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(b) || jsonb_build_object(
    'devise', c.devise,
    'taux_usd', case when public.current_employe_role() = 'PROPRIETAIRE' then c.taux_usd end,
    'total_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then coalesce(c.total_devise, c.total) end,
    'payee', case when public.current_employe_role() = 'PROPRIETAIRE' then c.payee end,
    'updated_at', c.updated_at,
    'simulation_id', case when public.current_employe_role() = 'PROPRIETAIRE' then c.simulation_id end,
    'simulation_numero', s.numero,
    'issue_de_simulation', c.simulation_id is not null,
    'reception_gestionnaire_autorisee', c.reception_gestionnaire_autorisee,
    'archive', c.archive_le is not null or c.statut = 'ANNULEE')
  from public.get_commandes_fournisseurs() b
  join public.commandes_fournisseurs c on c.id = b.id
  left join public.simulations_objectif s on s.id = c.simulation_id
  order by c.created_at desc
$function$;

create function public.archiver_bon_fournisseur(p_commande_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare v_bon public.commandes_fournisseurs%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_bon from public.commandes_fournisseurs
    where id = p_commande_id and supprime_le is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_bon.statut not in ('RECUE', 'ANNULEE') then
    raise exception using errcode = '55000',
      message = 'Seuls les bons reçus ou annulés peuvent être archivés';
  end if;
  update public.commandes_fournisseurs set archive_le = coalesce(archive_le, now())
    where id = p_commande_id;
end
$function$;
revoke all on function public.archiver_bon_fournisseur(uuid) from public, anon, authenticated;
grant execute on function public.archiver_bon_fournisseur(uuid) to authenticated;

create function public.supprimer_bon_fournisseur_archive(p_commande_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare v_bon public.commandes_fournisseurs%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_bon from public.commandes_fournisseurs
    where id = p_commande_id and supprime_le is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_bon.archive_le is null and v_bon.statut <> 'ANNULEE' then
    raise exception using errcode = '55000', message = 'Le bon doit être archivé';
  end if;
  update public.commandes_fournisseurs set supprime_le = now()
    where id = p_commande_id;
end
$function$;
revoke all on function public.supprimer_bon_fournisseur_archive(uuid) from public, anon, authenticated;
grant execute on function public.supprimer_bon_fournisseur_archive(uuid) to authenticated;

create function app_private.proteger_bon_fournisseur_archive()
returns trigger language plpgsql set search_path = ''
as $function$
begin
  if new.statut = 'ANNULEE' and old.statut <> 'ANNULEE' then
    new.statut_avant_annulation := old.statut;
    new.simulation_avant_annulation := old.simulation_id;
    select o.statut into new.objectif_statut_avant_annulation
    from public.simulations_objectif s
    join public.objectifs_ca o on o.id = s.objectif_id
    where s.id = old.simulation_id;
    select jsonb_build_object(
      'simulation', to_jsonb(s) - array['annulee_le', 'bon_commande_cree'],
      'lignes', coalesce((select jsonb_agg(to_jsonb(l) order by l.id)
        from public.simulations_objectif_lignes l where l.simulation_id = s.id), '[]'::jsonb)
    ) into new.simulation_snapshot_avant_annulation
    from public.simulations_objectif s where s.id = old.simulation_id for update of s;
  end if;
  if pg_catalog.current_setting('app_private.restauration_bon_fournisseur', true) = 'on' then
    return new;
  end if;
  if old.archive_le is not null or old.statut = 'ANNULEE' or old.supprime_le is not null then
    if (to_jsonb(new) - array['archive_le', 'supprime_le', 'simulation_id'])
        is distinct from (to_jsonb(old) - array['archive_le', 'supprime_le', 'simulation_id'])
      or (new.simulation_id is distinct from old.simulation_id and new.simulation_id is not null)
      or (old.archive_le is not null and new.archive_le is distinct from old.archive_le)
      or (old.supprime_le is not null and new.supprime_le is distinct from old.supprime_le) then
      raise exception using errcode = '55000', message = 'Bon archivé en lecture seule';
    end if;
  end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_bon_fournisseur_archive() from public, anon, authenticated;
create trigger proteger_bon_fournisseur_archive
  before update on public.commandes_fournisseurs
  for each row execute function app_private.proteger_bon_fournisseur_archive();

create function public.restaurer_bon_fournisseur(p_commande_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_simulation public.simulations_objectif%rowtype;
  v_statut_objectif text;
  v_ancien_reglage text := pg_catalog.current_setting('app_private.restauration_bon_fournisseur', true);
  v_ancienne_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_bon from public.commandes_fournisseurs
    where id = p_commande_id and supprime_le is null for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_bon.archive_le is null and v_bon.statut <> 'ANNULEE' then
    raise exception using errcode = '55000', message = 'Le bon n’est pas archivé';
  end if;
  if v_bon.statut = 'ANNULEE' then
    if v_bon.statut_avant_annulation is null
      or v_bon.simulation_avant_annulation is distinct from v_bon.simulation_id then
      raise exception using errcode = '55000',
        message = 'Restauration impossible : les informations ou la simulation d’origine ne sont plus disponibles';
    end if;
    if v_bon.simulation_id is not null then
      select * into v_simulation from public.simulations_objectif
        where id = v_bon.simulation_id for update;
      if not found or v_simulation.annulee_le is null or v_simulation.bon_commande_cree
        or exists (select 1 from public.commandes_fournisseurs c
          where c.simulation_id = v_bon.simulation_id
            and c.id <> v_bon.id and c.statut <> 'ANNULEE') then
        raise exception using errcode = '55000',
          message = 'Restauration impossible : la simulation a été réactivée ou possède déjà un autre bon';
      end if;
      if v_bon.simulation_snapshot_avant_annulation is null or
        v_bon.simulation_snapshot_avant_annulation is distinct from jsonb_build_object(
          'simulation', to_jsonb(v_simulation) - array['annulee_le', 'bon_commande_cree'],
          'lignes', coalesce((select jsonb_agg(to_jsonb(l) order by l.id)
            from public.simulations_objectif_lignes l where l.simulation_id = v_simulation.id), '[]'::jsonb)
        ) then
        raise exception using errcode = '55000',
          message = 'Restauration impossible : la simulation d’origine est inconnue ou a été modifiée';
      end if;
      if v_simulation.objectif_id is not null and v_bon.objectif_statut_avant_annulation is null then
        raise exception using errcode = '55000',
          message = 'Restauration impossible : l’état initial de l’objectif est inconnu';
      end if;
      if v_simulation.objectif_id is not null then
        select statut into v_statut_objectif from public.objectifs_ca
          where id = v_simulation.objectif_id for update;
        if not found or v_statut_objectif is distinct from 'ANNULE' then
          raise exception using errcode = '55000',
            message = 'Restauration impossible : l’objectif associé a été modifié';
        end if;
      end if;
      perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
      update public.simulations_objectif set annulee_le = null, bon_commande_cree = true
        where id = v_bon.simulation_id;
      update public.objectifs_ca set statut = v_bon.objectif_statut_avant_annulation
        where id = v_simulation.objectif_id;
      perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_ancienne_synchro, ''), true);
    end if;
  end if;
  perform pg_catalog.set_config('app_private.restauration_bon_fournisseur', 'on', true);
  update public.commandes_fournisseurs
    set statut = case when statut = 'ANNULEE' then statut_avant_annulation else statut end,
        archive_le = null, updated_at = clock_timestamp()
    where id = p_commande_id;
  perform pg_catalog.set_config('app_private.restauration_bon_fournisseur', coalesce(v_ancien_reglage, ''), true);
end
$function$;
revoke all on function public.restaurer_bon_fournisseur(uuid) from public, anon, authenticated;
grant execute on function public.restaurer_bon_fournisseur(uuid) to authenticated;

create function app_private.proteger_lignes_bon_fournisseur_archive()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande uuid;
  v_archive boolean;
begin
  v_commande := case when tg_op = 'DELETE' then old.commande_id else new.commande_id end;
  select c.archive_le is not null or c.statut = 'ANNULEE' or c.supprime_le is not null
    into v_archive from public.commandes_fournisseurs c
    where c.id = v_commande for update;
  if v_archive then
    raise exception using errcode = '55000', message = 'Bon archivé en lecture seule';
  end if;
  if tg_op = 'UPDATE' and old.commande_id is distinct from new.commande_id then
    select c.archive_le is not null or c.statut = 'ANNULEE' or c.supprime_le is not null
      into v_archive from public.commandes_fournisseurs c
      where c.id = old.commande_id for update;
    if v_archive then
      raise exception using errcode = '55000', message = 'Bon archivé en lecture seule';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_lignes_bon_fournisseur_archive() from public, anon, authenticated;
create trigger proteger_lignes_bon_fournisseur_archive
  before insert or update or delete on public.commandes_fournisseurs_lignes
  for each row execute function app_private.proteger_lignes_bon_fournisseur_archive();

notify pgrst, 'reload schema';