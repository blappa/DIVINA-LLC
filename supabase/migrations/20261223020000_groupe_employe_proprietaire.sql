create or replace function public.definir_groupe_employe(
  p_employe_id uuid,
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
  perform 1 from public.employes where id = p_employe_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Employé introuvable';
  end if;
  update public.employes
  set groupe_id = p_groupe_id
  where id = p_employe_id;
end
$function$;

revoke all on function public.definir_groupe_employe(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.definir_groupe_employe(uuid, uuid)
  to authenticated;

-- Un proprietaire sans groupe reste administrateur; un proprietaire rattache
-- a un groupe ne voit que les donnees de ce groupe.
alter table public.employes
  drop constraint if exists employes_proprietaire_sans_groupe;

create or replace function app_private.groupe_visible(p_groupe_id uuid)
returns boolean
language sql stable security definer set search_path = ''
as $function$
  select public.current_employe_id() is not null
    and (app_private.mon_groupe() is null or p_groupe_id = app_private.mon_groupe())
$function$;

drop policy if exists employes_read_self_or_owner on public.employes;
create policy employes_read_self_or_owner on public.employes
for select to authenticated
using (
  auth_user_id = (select auth.uid())
  or ((select public.current_employe_role()) = 'PROPRIETAIRE'
      and app_private.groupe_visible(groupe_id))
);

drop policy if exists employes_update_owner on public.employes;
create policy employes_update_owner on public.employes
for update to authenticated
using ((select public.current_employe_role()) = 'PROPRIETAIRE'
       and app_private.groupe_visible(groupe_id))
with check ((select public.current_employe_role()) = 'PROPRIETAIRE'
            and (app_private.groupe_visible(groupe_id)
                 or (id = public.current_employe_id() and groupe_id is null)));

drop policy if exists groupes_lecture on public.groupes;
create policy groupes_lecture on public.groupes
for select to authenticated
using ((select public.current_employe_role()) = 'PROPRIETAIRE'
       and (app_private.mon_groupe() is null or id = app_private.mon_groupe()));

drop policy if exists simulations_objectif_owner_access on public.simulations_objectif;
create policy simulations_objectif_owner_access on public.simulations_objectif
for select to authenticated
using ((select public.current_employe_role()) = 'PROPRIETAIRE'
       and app_private.groupe_visible(groupe_id));

drop policy if exists simulations_objectif_lignes_owner_access
  on public.simulations_objectif_lignes;
create policy simulations_objectif_lignes_owner_access
on public.simulations_objectif_lignes for select to authenticated
using ((select public.current_employe_role()) = 'PROPRIETAIRE'
       and exists (select 1 from public.simulations_objectif s
                   where s.id = simulation_id
                     and app_private.groupe_visible(s.groupe_id)));

-- Les soldes des comptes sont partages et n'ont pas de groupe. Seul un
-- proprietaire sans groupe peut consulter ces comptes.
drop policy if exists tresorerie_comptes_proprietaire on public.tresorerie_comptes;
drop policy if exists "tresorerie_comptes_proprietaire" on public.tresorerie_comptes;
create policy tresorerie_comptes_proprietaire on public.tresorerie_comptes
for all to authenticated
using ((select public.current_employe_role()) = 'PROPRIETAIRE'
       and app_private.mon_groupe() is null)
with check ((select public.current_employe_role()) = 'PROPRIETAIRE'
            and app_private.mon_groupe() is null);

drop policy if exists tresorerie_mouvements_proprietaire on public.tresorerie_mouvements;
drop policy if exists "tresorerie_mouvements_proprietaire" on public.tresorerie_mouvements;
create policy tresorerie_mouvements_proprietaire on public.tresorerie_mouvements
for all to authenticated
using ((select public.current_employe_role()) = 'PROPRIETAIRE'
       and app_private.groupe_visible(groupe_id))
with check ((select public.current_employe_role()) = 'PROPRIETAIRE'
            and app_private.groupe_visible(groupe_id));

drop policy if exists notifications_commandes_vente_read_self
  on public.notifications_commandes_vente;
create policy notifications_commandes_vente_read_self
on public.notifications_commandes_vente for select to authenticated
using (
  employe_id = public.current_employe_id()
  and exists (
    select 1 from public.commandes_vente c
    where c.id = commande_vente_id and c.archive_le is null
      and app_private.groupe_visible(c.groupe_id)
  )
);

drop policy if exists notifications_livraisons_read_self
  on public.notifications_livraisons;
create policy notifications_livraisons_read_self
on public.notifications_livraisons for select to authenticated
using (
  employe_id = public.current_employe_id()
  and exists (
    select 1 from public.commandes_vente c
    where c.id = commande_id and c.archive_le is null
      and app_private.groupe_visible(c.groupe_id)
  )
);

create or replace function public.definir_groupe_employe(
  p_employe_id uuid, p_groupe_id uuid
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner_id uuid := public.current_employe_id();
  v_owner_group uuid := app_private.mon_groupe();
  v_employee_group uuid;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  select groupe_id into v_employee_group from public.employes
  where id = p_employe_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Employee not found';
  end if;
  if p_groupe_id is not null and not exists (
    select 1 from public.groupes where id = p_groupe_id
  ) then
    raise exception using errcode = 'P0002', message = 'Group not found';
  end if;
  if v_owner_group is not null and (
    p_employe_id <> v_owner_id
    or v_employee_group is distinct from v_owner_group
    or (p_groupe_id is not null and p_groupe_id is distinct from v_owner_group)
  ) then
    raise exception using errcode = '42501',
      message = 'A group owner can only leave their own group';
  end if;
  update public.employes set groupe_id = p_groupe_id where id = p_employe_id;
end
$function$;
revoke all on function public.definir_groupe_employe(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.definir_groupe_employe(uuid, uuid) to authenticated;

create or replace function public.definir_groupe_simulation(
  p_simulation_id uuid, p_groupe_id uuid
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner_group uuid := app_private.mon_groupe();
  v_simulation_group uuid;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  select groupe_id into v_simulation_group from public.simulations_objectif
  where id = p_simulation_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation not found';
  end if;
  if v_owner_group is not null and (
    v_simulation_group is distinct from v_owner_group
    or p_groupe_id is distinct from v_owner_group
  ) then
    raise exception using errcode = '42501', message = 'Simulation is outside your group';
  end if;
  update public.simulations_objectif set groupe_id = p_groupe_id
  where id = p_simulation_id and groupe_id is distinct from p_groupe_id;
end
$function$;
revoke all on function public.definir_groupe_simulation(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.definir_groupe_simulation(uuid, uuid) to authenticated;

create or replace function public.definir_groupe_commande_fournisseur(
  p_commande_id uuid, p_groupe_id uuid
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner_group uuid := app_private.mon_groupe();
  v_simulation uuid;
  v_commande_group uuid;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  select simulation_id, groupe_id into v_simulation, v_commande_group
  from public.commandes_fournisseurs where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Supplier order not found';
  end if;
  if v_simulation is not null then
    raise exception using errcode = '55000',
      message = 'The group comes from the linked simulation';
  end if;
  if v_owner_group is not null and (
    v_commande_group is distinct from v_owner_group
    or p_groupe_id is distinct from v_owner_group
  ) then
    raise exception using errcode = '42501', message = 'Supplier order is outside your group';
  end if;
  update public.commandes_fournisseurs set groupe_id = p_groupe_id
  where id = p_commande_id;
end
$function$;
revoke all on function public.definir_groupe_commande_fournisseur(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.definir_groupe_commande_fournisseur(uuid, uuid)
  to authenticated;

create or replace function public.creer_groupe(p_label text, p_description text)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  v_label text := btrim(coalesce(p_label, ''));
  v_description text := nullif(btrim(coalesce(p_description, '')), '');
  v_id uuid;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or app_private.mon_groupe() is not null then
    raise exception using errcode = '42501', message = 'Group admin access required';
  end if;
  if char_length(v_label) not between 1 and 60
    or (v_description is not null and char_length(v_description) > 500) then
    raise exception using errcode = '22023', message = 'Invalid group label or description';
  end if;
  insert into public.groupes(label, description) values (v_label, v_description)
  returning id into v_id;
  return v_id;
exception when unique_violation then
  raise exception using errcode = '23505', message = 'Group already exists';
end
$function$;

create or replace function public.modifier_groupe(
  p_id uuid, p_label text, p_description text
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_label text := btrim(coalesce(p_label, ''));
  v_description text := nullif(btrim(coalesce(p_description, '')), '');
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or not app_private.groupe_visible(p_id) then
    raise exception using errcode = '42501', message = 'Group access denied';
  end if;
  if char_length(v_label) not between 1 and 60
    or (v_description is not null and char_length(v_description) > 500) then
    raise exception using errcode = '22023', message = 'Invalid group label or description';
  end if;
  update public.groupes set label = v_label, description = v_description,
    updated_at = now() where id = p_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Group not found';
  end if;
exception when unique_violation then
  raise exception using errcode = '23505', message = 'Group already exists';
end
$function$;

create or replace function public.supprimer_groupe(p_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or not app_private.groupe_visible(p_id) then
    raise exception using errcode = '42501', message = 'Group access denied';
  end if;
  delete from public.groupes where id = p_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Group not found';
  end if;
exception when foreign_key_violation then
  raise exception using errcode = '23503', message = 'Group is in use';
end
$function$;

create or replace function public.creer_bon_fournisseur_devise(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_groupe_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_result jsonb;
  v_context text := pg_catalog.current_setting('app.groupe_bon_fournisseur', true);
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  if p_groupe_id is null or not exists (
    select 1 from public.groupes where id = p_groupe_id
  ) then
    raise exception using errcode = 'P0002', message = 'Group not found';
  end if;
  if app_private.mon_groupe() is not null
    and p_groupe_id is distinct from app_private.mon_groupe() then
    raise exception using errcode = '42501', message = 'Group access denied';
  end if;
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', p_groupe_id::text, true);
  v_result := public.creer_bon_fournisseur_devise(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  update public.commandes_fournisseurs set groupe_id = p_groupe_id
  where id = (v_result ->> 'id')::uuid;
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', coalesce(v_context, ''), true);
  return v_result;
end
$function$;
revoke all on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric, uuid)
  from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric, uuid)
  to authenticated;

create or replace function public.creer_bon_fournisseur_simulation(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_simulation_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_locked boolean;
  v_group uuid;
  v_result jsonb;
  v_order_id uuid;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  select bon_commande_cree, groupe_id into v_locked, v_group
  from public.simulations_objectif where id = p_simulation_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation not found';
  end if;
  if app_private.mon_groupe() is not null
    and v_group is distinct from app_private.mon_groupe() then
    raise exception using errcode = '42501', message = 'Simulation is outside your group';
  end if;
  if v_locked then
    raise exception using errcode = '55000', message = 'A supplier order is already linked';
  end if;
  if v_group is null then
    raise exception using errcode = '23502', message = 'Assign a group to the simulation first';
  end if;
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', v_group::text, true);
  v_result := public.creer_bon_fournisseur_devise(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', '', true);
  v_order_id := (v_result ->> 'id')::uuid;
  update public.commandes_fournisseurs set simulation_id = p_simulation_id
  where id = v_order_id;
  perform public.marquer_simulation_bon_cree(p_simulation_id);
  return v_result;
end
$function$;

create or replace function public.obtenir_groupes_entites(
  p_entite text, p_ids uuid[] default null
)
returns table(id uuid, groupe_id uuid)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    return;
  end if;
  if p_entite = 'commandes_vente' then
    return query select t.id, t.groupe_id from public.commandes_vente t
      where t.groupe_id is not null and app_private.groupe_visible(t.groupe_id)
        and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'commandes_fournisseurs' then
    return query select t.id, t.groupe_id from public.commandes_fournisseurs t
      where t.groupe_id is not null and app_private.groupe_visible(t.groupe_id)
        and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'simulations_objectif' then
    return query select t.id, t.groupe_id from public.simulations_objectif t
      where t.groupe_id is not null and app_private.groupe_visible(t.groupe_id)
        and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'employes' then
    return query select t.id, t.groupe_id from public.employes t
      where t.groupe_id is not null and app_private.groupe_visible(t.groupe_id)
        and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'tresorerie_mouvements' then
    return query select t.id, t.groupe_id from public.tresorerie_mouvements t
      where t.groupe_id is not null and app_private.groupe_visible(t.groupe_id)
        and (p_ids is null or t.id = any(p_ids));
  else
    raise exception using errcode = '22023', message = 'Unknown entity';
  end if;
end
$function$;
revoke all on function public.obtenir_groupes_entites(text, uuid[])
  from public, anon, authenticated;
grant execute on function public.obtenir_groupes_entites(text, uuid[])
  to authenticated;

create or replace function public.obtenir_mouvements_ca()
returns table (id uuid, created_at timestamptz, total bigint)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  return query
  select m.id, coalesce(c.cree_le, m.created_at at time zone 'UTC'),
    case m.type when 'VERSEMENT' then m.montant else -m.montant end
  from public.tresorerie_mouvements m
  left join public.commandes_vente c on c.id = m.commande_id
  where m.type in ('VERSEMENT', 'RETRAIT')
    and app_private.groupe_visible(m.groupe_id)
  union all
  select v.id, coalesce(c.cree_le, v.created_at), v.total::bigint
  from public.ventes v
  left join public.commandes_vente c on c.id = v.commande_vente_id
  where v.annulee_le is null
    and app_private.groupe_visible(coalesce(
      c.groupe_id, app_private.groupe_employe(v.vendeuse_id)))
    and (v.commande_vente_id is null or not exists (
      select 1 from public.tresorerie_mouvements m
      where m.commande_id = v.commande_vente_id and m.type = 'VERSEMENT'));
end
$function$;

create or replace function public.obtenir_ventes_comptables()
returns table (
  id uuid, produit text, qte integer, total integer, cout integer, client text,
  created_at timestamptz, date_comptable timestamptz, commande_vente_id uuid,
  operation_id uuid, article_code text, image_produit_url text
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  return query
  select v.id, v.produit, v.qte, v.total, v.cout, v.client, v.created_at,
    coalesce(c.cree_le, v.created_at), v.commande_vente_id, v.operation_id,
    v.article_code, v.image_produit_url
  from public.ventes v
  left join public.commandes_vente c on c.id = v.commande_vente_id
  where v.annulee_le is null
    and app_private.groupe_visible(coalesce(
      c.groupe_id, app_private.groupe_employe(v.vendeuse_id)));
end
$function$;

create or replace function public.obtenir_historique_mouvements_comptable(
  p_limite integer default 50
)
returns table (
  id uuid, type text, montant bigint, compte_source_type text,
  compte_dest_type text, description text, created_at timestamp without time zone,
  numero_commande text, numero_depense text, date_comptable timestamptz
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  if p_limite is null or p_limite < 1 then
    raise exception using errcode = '22023', message = 'Invalid limit';
  end if;
  return query
  select m.id, m.type, m.montant, m.compte_source_type, m.compte_dest_type,
    m.description, m.created_at, m.numero_commande,
    coalesce(d.numero_depense, m.reference_transaction),
    coalesce(c.cree_le, m.created_at at time zone 'UTC')
  from public.tresorerie_mouvements m
  left join public.commandes_vente c on c.id = m.commande_id
  left join public.depenses d on d.id = m.depense_id
  where app_private.groupe_visible(m.groupe_id)
  order by coalesce(c.cree_le, m.created_at at time zone 'UTC') desc, m.id desc
  limit p_limite;
end
$function$;

create or replace function public.obtenir_historique_mouvements(
  p_limite integer default 50
)
returns table (
  id uuid, type text, montant bigint, compte_source_type text,
  compte_dest_type text, description text, created_at timestamp without time zone,
  numero_commande text, numero_depense text
)
language plpgsql security definer set search_path = ''
as $function$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  if p_limite is null or p_limite < 1 then
    raise exception using errcode = '22023', message = 'Invalid limit';
  end if;
  return query
  select m.id, m.type, m.montant, m.compte_source_type, m.compte_dest_type,
    m.description, m.created_at, m.numero_commande,
    coalesce(d.numero_depense, m.reference_transaction)
  from public.tresorerie_mouvements m
  left join public.depenses d on d.id = m.depense_id
  where app_private.groupe_visible(m.groupe_id)
  order by m.created_at desc, m.id desc
  limit p_limite;
end
$function$;

create or replace function public.obtenir_depenses_employes()
returns table (
  id uuid, numero_depense text, libelle text, montant integer,
  date_depense date, statut text, employe_id uuid, employe_nom text,
  groupe_id uuid, groupe_label text
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  return query
  select d.id, d.numero_depense, d.libelle, d.montant, d.date_depense,
    d.statut_validation, d.cree_par,
    nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''), e.groupe_id, g.label
  from public.depenses d
  left join public.employes e on e.id = d.cree_par
  left join public.groupes g on g.id = e.groupe_id
  where app_private.groupe_visible(e.groupe_id)
  order by d.date_depense desc, d.created_at desc;
end
$function$;

create or replace function public.obtenir_depenses_recompensees()
returns table (
  depense_id uuid, numero_depense text, libelle text, montant integer,
  date_depense date, employe_id uuid, employe_nom text,
  groupe_id uuid, groupe_label text, compte text, montant_recompense bigint
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  return query
  select d.depense_id, d.numero_depense, d.libelle, d.montant, d.date_depense,
    d.employe_id, d.employe_nom, d.groupe_id, d.groupe_label, d.compte,
    coalesce(sum(m.montant), 0)::bigint
  from app_private.depenses_recompensees d
  left join public.tresorerie_mouvements m
    on m.depense_reference = d.depense_id and m.recompense_depense
    and m.type = 'VERSEMENT' and app_private.groupe_visible(m.groupe_id)
  where app_private.groupe_visible(d.groupe_id)
  group by d.depense_id
  order by d.date_depense desc, d.depense_id;
end
$function$;

create or replace function public.obtenir_retraits_commandes_employes()
returns table (
  mouvement_id uuid, commande_id uuid, reference text, quantite bigint,
  total_vente bigint, date_commande timestamptz, date_retrait timestamptz,
  montant_retrait bigint, compte text, description text, statut text,
  employe_id uuid, employe_nom text, groupe_id uuid, groupe_label text
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  return query
  select r.mouvement_id, r.commande_id, r.reference, r.quantite, r.total_vente,
    r.date_commande, r.date_retrait, r.montant_retrait, r.compte, r.description,
    r.statut, c.cree_par, nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
    c.groupe_id, g.label
  from public.obtenir_retraits_commandes() r
  join public.commandes_vente c on c.id = r.commande_id
  left join public.employes e on e.id = c.cree_par
  left join public.groupes g on g.id = c.groupe_id
  where app_private.groupe_visible(c.groupe_id);
end
$function$;

create or replace function public.obtenir_soldes_comptes()
returns table (type text, solde bigint)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Owner access required';
  end if;
  if app_private.mon_groupe() is not null then
    return;
  end if;
  return query select c.type, c.solde from public.tresorerie_comptes c order by c.type;
end
$function$;

create or replace function public.get_simulations_objectif_statuts()
returns setof jsonb language sql stable security invoker set search_path = ''
as $function$
  select valeur
  from app_private.get_simulations_statuts_attribues() as statut(valeur)
  join public.simulations_objectif s on s.id = (valeur ->> 'id')::uuid
  where app_private.groupe_visible(s.groupe_id)
$function$;

notify pgrst, 'reload schema';
