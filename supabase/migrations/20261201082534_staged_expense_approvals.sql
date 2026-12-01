alter table public.depenses
  add column if not exists cree_par uuid
    references public.employes (id) on delete set null,
  add column if not exists statut_validation text not null default 'VALIDEE'
    check (
      statut_validation in (
        'EN_ATTENTE_GESTIONNAIRE',
        'EN_ATTENTE_PROPRIETAIRE',
        'VALIDEE',
        'REFUSEE'
      )
    ),
  add column if not exists validee_par_gestionnaire uuid
    references public.employes (id) on delete set null,
  add column if not exists validee_le_gestionnaire timestamptz,
  add column if not exists validee_par_proprietaire uuid
    references public.employes (id) on delete set null,
  add column if not exists validee_le_proprietaire timestamptz,
  add column if not exists refusee_par uuid
    references public.employes (id) on delete set null,
  add column if not exists refusee_le timestamptz,
  add column if not exists motif_refus text;

revoke all on public.depenses from public, anon, authenticated;
grant select, insert on public.depenses to authenticated;
grant update (
  statut_validation,
  validee_par_gestionnaire,
  validee_le_gestionnaire,
  validee_par_proprietaire,
  validee_le_proprietaire,
  refusee_par,
  refusee_le,
  motif_refus
) on public.depenses to authenticated;

drop policy if exists depenses_read_manager_or_owner on public.depenses;
create policy depenses_read_manager_or_owner
  on public.depenses for select to authenticated
  using (
    (select public.current_employe_role()) in (
      'PROPRIETAIRE', 'GESTIONNAIRE'
    )
    or cree_par = (select public.current_employe_id())
  );

drop policy if exists depenses_insert_manager_or_owner on public.depenses;
create policy depenses_insert_manager_or_owner
  on public.depenses for insert to authenticated
  with check (
    cree_par = (select public.current_employe_id())
    and refusee_par is null
    and refusee_le is null
    and motif_refus is null
    and (
      (
        (select public.current_employe_role()) = 'PROPRIETAIRE'
        and statut_validation = 'VALIDEE'
        and validee_par_proprietaire = (select public.current_employe_id())
        and validee_le_proprietaire is not null
        and validee_par_gestionnaire is null
        and validee_le_gestionnaire is null
      )
      or (
        (select public.current_employe_role()) = 'GESTIONNAIRE'
        and statut_validation = 'EN_ATTENTE_PROPRIETAIRE'
        and validee_par_gestionnaire is null
        and validee_le_gestionnaire is null
        and validee_par_proprietaire is null
        and validee_le_proprietaire is null
      )
      or (
        (select public.current_employe_role()) = 'VENDEUR'
        and statut_validation = 'EN_ATTENTE_GESTIONNAIRE'
        and validee_par_gestionnaire is null
        and validee_le_gestionnaire is null
        and validee_par_proprietaire is null
        and validee_le_proprietaire is null
      )
    )
  );

drop policy if exists depenses_validate_gestionnaire on public.depenses;
create policy depenses_validate_gestionnaire
  on public.depenses for update to authenticated
  using (
    (select public.current_employe_role()) = 'GESTIONNAIRE'
    and statut_validation = 'EN_ATTENTE_GESTIONNAIRE'
    and cree_par is distinct from (select public.current_employe_id())
  )
  with check (
    (select public.current_employe_role()) = 'GESTIONNAIRE'
    and statut_validation in ('EN_ATTENTE_PROPRIETAIRE', 'REFUSEE')
    and validee_par_gestionnaire = (select public.current_employe_id())
    and validee_le_gestionnaire is not null
    and validee_par_proprietaire is null
    and validee_le_proprietaire is null
    and (
      (
        statut_validation = 'EN_ATTENTE_PROPRIETAIRE'
        and refusee_par is null
        and refusee_le is null
        and motif_refus is null
      )
      or (
        statut_validation = 'REFUSEE'
        and refusee_par = (select public.current_employe_id())
        and refusee_le is not null
        and nullif(btrim(motif_refus), '') is not null
      )
    )
  );

drop policy if exists depenses_validate_proprietaire on public.depenses;
create policy depenses_validate_proprietaire
  on public.depenses for update to authenticated
  using (
    (select public.current_employe_role()) = 'PROPRIETAIRE'
    and statut_validation in (
      'EN_ATTENTE_GESTIONNAIRE',
      'EN_ATTENTE_PROPRIETAIRE'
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
        and nullif(btrim(motif_refus), '') is not null
        and validee_par_proprietaire is null
        and validee_le_proprietaire is null
      )
    )
  );

create table if not exists public.notifications_depenses (
  id uuid primary key default gen_random_uuid(),
  employe_id uuid not null references public.employes (id) on delete cascade,
  depense_id uuid not null references public.depenses (id) on delete cascade,
  type text not null,
  message text not null,
  created_at timestamptz not null default now(),
  notifie_le timestamptz,
  lue_le timestamptz
);

create index if not exists notifications_depenses_unread_idx
  on public.notifications_depenses (employe_id, created_at desc)
  where lue_le is null;

alter table public.notifications_depenses enable row level security;
revoke all on public.notifications_depenses from public, anon, authenticated;
grant select on public.notifications_depenses to authenticated;
grant update (notifie_le, lue_le)
  on public.notifications_depenses to authenticated;

drop policy if exists notifications_depenses_read_self
  on public.notifications_depenses;
create policy notifications_depenses_read_self
  on public.notifications_depenses for select to authenticated
  using (employe_id = (select public.current_employe_id()));

drop policy if exists notifications_depenses_update_self
  on public.notifications_depenses;
create policy notifications_depenses_update_self
  on public.notifications_depenses for update to authenticated
  using (employe_id = (select public.current_employe_id()))
  with check (employe_id = (select public.current_employe_id()));

create schema if not exists divina_internal;
revoke all on schema divina_internal from public, anon, authenticated;

create or replace function divina_internal.creer_notifications_depense()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, public, pg_temp
as $function$
declare
  v_type text;
  v_message text;
begin
  if tg_op = 'INSERT' then
    if new.statut_validation = 'EN_ATTENTE_GESTIONNAIRE' then
      v_type := 'DEPENSE_A_VALIDER_GESTIONNAIRE';
      v_message := format(
        'La dépense « %s » de %s FCFA attend votre validation.',
        coalesce(nullif(btrim(new.libelle), ''), 'Dépense'),
        coalesce(new.montant, 0)
      );
      insert into public.notifications_depenses (
        employe_id, depense_id, type, message
      )
      select e.id, new.id, v_type, v_message
      from public.employes as e
      where e.actif is true and e.role = 'GESTIONNAIRE';
      v_type := 'DEPENSE_A_VALIDER_PROPRIETAIRE';
      v_message := format(
        'La dépense « %s » de %s FCFA attend le gestionnaire. Vous pouvez la valider directement.',
        coalesce(nullif(btrim(new.libelle), ''), 'Dépense'),
        coalesce(new.montant, 0)
      );
      insert into public.notifications_depenses (
        employe_id, depense_id, type, message
      )
      select e.id, new.id, v_type, v_message
      from public.employes as e
      where e.actif is true and e.role = 'PROPRIETAIRE';
    elsif new.statut_validation = 'EN_ATTENTE_PROPRIETAIRE' then
      v_type := 'DEPENSE_A_VALIDER_PROPRIETAIRE';
      v_message := format(
        'La dépense « %s » de %s FCFA attend votre validation.',
        coalesce(nullif(btrim(new.libelle), ''), 'Dépense'),
        coalesce(new.montant, 0)
      );
      insert into public.notifications_depenses (
        employe_id, depense_id, type, message
      )
      select e.id, new.id, v_type, v_message
      from public.employes as e
      where e.actif is true and e.role = 'PROPRIETAIRE';
    end if;
  elsif new.statut_validation is distinct from old.statut_validation then
    if new.statut_validation = 'EN_ATTENTE_PROPRIETAIRE' then
      v_type := 'DEPENSE_A_VALIDER_PROPRIETAIRE';
      v_message := format(
        'La dépense « %s » de %s FCFA attend votre validation.',
        coalesce(nullif(btrim(new.libelle), ''), 'Dépense'),
        coalesce(new.montant, 0)
      );
      insert into public.notifications_depenses (
        employe_id, depense_id, type, message
      )
      select e.id, new.id, v_type, v_message
      from public.employes as e
      where e.actif is true and e.role = 'PROPRIETAIRE';
    elsif new.statut_validation in ('VALIDEE', 'REFUSEE') then
      v_type := case
        when new.statut_validation = 'VALIDEE' then 'DEPENSE_VALIDEE'
        else 'DEPENSE_REFUSEE'
      end;
      v_message := format(
        'La dépense « %s » de %s FCFA a été %s.',
        coalesce(nullif(btrim(new.libelle), ''), 'Dépense'),
        coalesce(new.montant, 0),
        case
          when new.statut_validation = 'VALIDEE' then 'validée'
          else 'refusée'
        end
      );
      insert into public.notifications_depenses (
        employe_id, depense_id, type, message
      )
      select distinct destinataires.employe_id, new.id, v_type, v_message
      from (
        select new.cree_par as employe_id
        union
        select old.validee_par_gestionnaire
        union
        select e.id
        from public.employes as e
        where old.statut_validation = 'EN_ATTENTE_GESTIONNAIRE'
          and e.actif is true
          and e.role = 'GESTIONNAIRE'
      ) as destinataires
      where destinataires.employe_id is not null;
    end if;
  end if;

  return new;
end
$function$;

revoke all on function divina_internal.creer_notifications_depense()
  from public, anon, authenticated;

drop trigger if exists depenses_creer_notifications
  on public.depenses;
create trigger depenses_creer_notifications
  after insert or update of statut_validation on public.depenses
  for each row execute function divina_internal.creer_notifications_depense();