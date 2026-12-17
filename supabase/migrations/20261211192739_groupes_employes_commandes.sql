create table public.groupes (
  id uuid primary key default gen_random_uuid(),
  label text not null
    constraint groupes_label_longueur check (char_length(label) between 1 and 60),
  description text
    constraint groupes_description_longueur
      check (description is null or char_length(description) between 1 and 500),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index groupes_label_unique on public.groupes (lower(label));

alter table public.groupes enable row level security;
revoke all on public.groupes from public, anon, authenticated;
grant select on public.groupes to authenticated;

create policy groupes_lecture on public.groupes
  for select to authenticated
  using ((select public.current_employe_id()) is not null);

create function public.creer_groupe(p_label text, p_description text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_label text := btrim(coalesce(p_label, ''));
  v_description text := nullif(btrim(coalesce(p_description, '')), '');
  v_id uuid;
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if char_length(v_label) not between 1 and 60
    or (v_description is not null and char_length(v_description) > 500) then
    raise exception using errcode = '22023', message = 'Label ou description invalide';
  end if;
  insert into public.groupes (label, description)
  values (v_label, v_description)
  returning id into v_id;
  return v_id;
exception when unique_violation then
  raise exception using errcode = '23505', message = 'Ce groupe existe déjà';
end
$function$;

create function public.modifier_groupe(
  p_id uuid,
  p_label text,
  p_description text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_label text := btrim(coalesce(p_label, ''));
  v_description text := nullif(btrim(coalesce(p_description, '')), '');
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if char_length(v_label) not between 1 and 60
    or (v_description is not null and char_length(v_description) > 500) then
    raise exception using errcode = '22023', message = 'Label ou description invalide';
  end if;
  update public.groupes
  set label = v_label, description = v_description, updated_at = now()
  where id = p_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Groupe introuvable';
  end if;
exception when unique_violation then
  raise exception using errcode = '23505', message = 'Ce groupe existe déjà';
end
$function$;

create function public.supprimer_groupe(p_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  delete from public.groupes where id = p_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Groupe introuvable';
  end if;
exception when foreign_key_violation then
  raise exception using errcode = '23503',
    message = 'Ce groupe est utilisé par des employés ou des commandes et ne peut pas être supprimé';
end
$function$;

alter table public.employes
  add column groupe_id uuid references public.groupes (id) on delete restrict,
  add constraint employes_proprietaire_sans_groupe
    check (role <> 'PROPRIETAIRE' or groupe_id is null);
alter table public.commandes_vente
  add column groupe_id uuid references public.groupes (id) on delete restrict;
alter table public.commandes_fournisseurs
  add column groupe_id uuid references public.groupes (id) on delete restrict;
alter table public.simulations_objectif
  add column groupe_id uuid references public.groupes (id) on delete restrict;

create index employes_groupe_id_idx on public.employes (groupe_id);
create index commandes_vente_groupe_id_idx on public.commandes_vente (groupe_id);
create index commandes_fournisseurs_groupe_id_idx
  on public.commandes_fournisseurs (groupe_id);
create index simulations_objectif_groupe_id_idx
  on public.simulations_objectif (groupe_id);

create function public.definir_groupe_employe(p_employe_id uuid, p_groupe_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text;
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select role into v_role from public.employes where id = p_employe_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Employé introuvable';
  end if;
  if v_role = 'PROPRIETAIRE' and p_groupe_id is not null then
    raise exception using errcode = '22023',
      message = 'Le propriétaire n’appartient à aucun groupe';
  end if;
  update public.employes set groupe_id = p_groupe_id where id = p_employe_id;
end
$function$;

-- Commande de vente : groupe du créateur, ou du vendeur/gestionnaire attribué
-- lorsque le propriétaire la crée.
create function app_private.affecter_groupe_commande_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text;
  v_groupe uuid;
begin
  if tg_op = 'UPDATE' and (
    new.groupe_id is not null or new.assigne_a is not distinct from old.assigne_a
  ) then
    return new;
  end if;
  if new.groupe_id is not null then
    return new;
  end if;
  select e.role, e.groupe_id into v_role, v_groupe
  from public.employes as e where e.id = new.cree_par;
  if v_role is distinct from 'PROPRIETAIRE' then
    new.groupe_id := v_groupe;
  elsif new.assigne_a is not null then
    select e.groupe_id into new.groupe_id
    from public.employes as e where e.id = new.assigne_a;
  end if;
  return new;
end
$function$;

create trigger affecter_groupe_commande_vente
  before insert or update of assigne_a on public.commandes_vente
  for each row execute function app_private.affecter_groupe_commande_vente();

create function app_private.affecter_groupe_commande_vente_assignee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  update public.commandes_vente as c
  set groupe_id = e.groupe_id
  from public.employes as e, public.employes as createur
  where c.id = new.commande_id
    and c.groupe_id is null
    and e.id = new.employe_id
    and e.groupe_id is not null
    and createur.id = c.cree_par
    and createur.role = 'PROPRIETAIRE';
  return null;
end
$function$;

create trigger affecter_groupe_commande_vente_assignee
  after insert or update on public.commandes_vente_assignees
  for each row execute function app_private.affecter_groupe_commande_vente_assignee();

-- Bon fournisseur : le groupe d'une simulation liée prévaut et n'est plus modifiable.
create function app_private.synchroniser_groupe_bon_fournisseur()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
begin
  if new.simulation_id is not null then
    select s.groupe_id into v_groupe
    from public.simulations_objectif as s where s.id = new.simulation_id;
    if v_groupe is not null then
      new.groupe_id := v_groupe;
    end if;
  end if;
  return new;
end
$function$;

create trigger synchroniser_groupe_bon_fournisseur
  before insert or update of simulation_id, groupe_id on public.commandes_fournisseurs
  for each row execute function app_private.synchroniser_groupe_bon_fournisseur();

create function app_private.propager_groupe_simulation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  update public.commandes_fournisseurs
  set groupe_id = new.groupe_id
  where simulation_id = new.id
    and groupe_id is distinct from new.groupe_id
    and archive_le is null
    and supprime_le is null
    and statut <> 'ANNULEE';
  return null;
end
$function$;

create trigger propager_groupe_simulation
  after update of groupe_id on public.simulations_objectif
  for each row when (new.groupe_id is not null)
  execute function app_private.propager_groupe_simulation();

create function public.definir_groupe_simulation(
  p_simulation_id uuid,
  p_groupe_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  update public.simulations_objectif
  set groupe_id = p_groupe_id
  where id = p_simulation_id and groupe_id is distinct from p_groupe_id;
  if not found and not exists (
    select 1 from public.simulations_objectif where id = p_simulation_id
  ) then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
end
$function$;

create function public.definir_groupe_commande_fournisseur(
  p_commande_id uuid,
  p_groupe_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_simulation uuid;
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select simulation_id into v_simulation
  from public.commandes_fournisseurs where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon introuvable';
  end if;
  if v_simulation is not null then
    raise exception using errcode = '55000',
      message = 'Le groupe de ce bon provient de sa simulation et ne peut pas être modifié ici';
  end if;
  update public.commandes_fournisseurs
  set groupe_id = p_groupe_id
  where id = p_commande_id;
end
$function$;

drop function public.obtenir_retraits_commandes_employes();

create function public.obtenir_retraits_commandes_employes()
returns table(
  mouvement_id uuid,
  commande_id uuid,
  reference text,
  quantite bigint,
  total_vente bigint,
  date_commande timestamptz,
  date_retrait timestamptz,
  montant_retrait bigint,
  compte text,
  description text,
  statut text,
  employe_id uuid,
  employe_nom text,
  groupe_id uuid,
  groupe_label text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
    select r.mouvement_id, r.commande_id, r.reference, r.quantite,
      r.total_vente, r.date_commande, r.date_retrait, r.montant_retrait,
      r.compte, r.description, r.statut, c.cree_par,
      nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
      c.groupe_id, g.label
    from public.obtenir_retraits_commandes() r
    join public.commandes_vente c on c.id = r.commande_id
    left join public.employes e on e.id = c.cree_par
    left join public.groupes g on g.id = c.groupe_id;
end
$function$;

revoke all on function public.creer_groupe(text, text) from public, anon, authenticated;
revoke all on function public.modifier_groupe(uuid, text, text) from public, anon, authenticated;
revoke all on function public.supprimer_groupe(uuid) from public, anon, authenticated;
revoke all on function public.definir_groupe_employe(uuid, uuid) from public, anon, authenticated;
revoke all on function public.definir_groupe_simulation(uuid, uuid) from public, anon, authenticated;
revoke all on function public.definir_groupe_commande_fournisseur(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.obtenir_retraits_commandes_employes()
  from public, anon, authenticated;
revoke all on function app_private.affecter_groupe_commande_vente() from public, anon, authenticated;
revoke all on function app_private.affecter_groupe_commande_vente_assignee()
  from public, anon, authenticated;
revoke all on function app_private.synchroniser_groupe_bon_fournisseur()
  from public, anon, authenticated;
revoke all on function app_private.propager_groupe_simulation() from public, anon, authenticated;

grant execute on function public.creer_groupe(text, text) to authenticated;
grant execute on function public.modifier_groupe(uuid, text, text) to authenticated;
grant execute on function public.supprimer_groupe(uuid) to authenticated;
grant execute on function public.definir_groupe_employe(uuid, uuid) to authenticated;
grant execute on function public.definir_groupe_simulation(uuid, uuid) to authenticated;
grant execute on function public.definir_groupe_commande_fournisseur(uuid, uuid) to authenticated;
grant execute on function public.obtenir_retraits_commandes_employes() to authenticated;

grant select (groupe_id) on public.employes to authenticated;
