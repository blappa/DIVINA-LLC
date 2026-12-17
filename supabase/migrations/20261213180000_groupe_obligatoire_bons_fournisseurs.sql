-- Groupe obligatoire sur les bons fournisseurs et confidentialité des groupes.
--
-- 1. Un bon fournisseur ne peut plus être créé ni modifié sans groupe.
--    - Issu d'une simulation : il hérite du groupe de la simulation, qui ne
--      peut pas être contourné.
--    - Manuel : le groupe est exigé à la création (RPC atomique).
-- 2. Seul le propriétaire peut lire les groupes (table, colonnes, RPC).

-- ---------------------------------------------------------------------------
-- Données : rattachement des bons issus d'une simulation (idempotent).
-- Les bons sans simulation ni groupe ne sont pas devinés : ils sont signalés.
-- ---------------------------------------------------------------------------
update public.commandes_fournisseurs as c
set groupe_id = s.groupe_id
from public.simulations_objectif as s
where c.simulation_id = s.id
  and c.groupe_id is null
  and s.groupe_id is not null;

-- ---------------------------------------------------------------------------
-- Déclencheur : héritage et garde-fous du groupe.
-- ---------------------------------------------------------------------------
create or replace function app_private.synchroniser_groupe_bon_fournisseur()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_groupe_simulation uuid;
begin
  if tg_op = 'INSERT' and new.groupe_id is null then
    new.groupe_id := nullif(
      current_setting('app.groupe_bon_fournisseur', true), ''
    )::uuid;
  end if;

  if new.simulation_id is not null then
    select s.groupe_id into v_groupe_simulation
    from public.simulations_objectif as s
    where s.id = new.simulation_id;
    if not found then
      raise exception using errcode = 'P0002', message = 'Simulation introuvable';
    end if;
    if v_groupe_simulation is null then
      raise exception using errcode = '23502',
        message = 'La simulation n’a pas de groupe : attribuez-lui un groupe avant de générer le bon.';
    end if;
    if new.groupe_id is null
      or (tg_op = 'UPDATE' and new.simulation_id is distinct from old.simulation_id) then
      new.groupe_id := v_groupe_simulation;
    elsif new.groupe_id is distinct from v_groupe_simulation then
      raise exception using errcode = '55000',
        message = 'Le groupe d’un bon issu d’une simulation est celui de la simulation et ne peut pas être modifié.';
    end if;
  end if;

  if new.groupe_id is null
    and (tg_op = 'INSERT' or old.groupe_id is not null) then
    raise exception using errcode = '23502',
      message = 'Veuillez sélectionner un groupe pour cette commande.';
  end if;
  return new;
end
$function$;

-- Les bons antérieurs au 13/12/2026 dont l'origine est inconnue restent sans
-- groupe en attendant leur investigation ; plus aucun nouveau bon ne le peut.
alter table public.commandes_fournisseurs
  add constraint commandes_fournisseurs_groupe_obligatoire
  check (groupe_id is not null or created_at < timestamptz '2026-12-13 00:00:00+01');

-- ---------------------------------------------------------------------------
-- Création : groupe transmis atomiquement.
-- ---------------------------------------------------------------------------
create or replace function public.creer_bon_fournisseur_devise(
  p_fournisseur_id uuid,
  p_date_prevue date,
  p_lignes jsonb,
  p_taux_attendu numeric,
  p_groupe_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_result jsonb;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_groupe_id is null then
    raise exception using errcode = '23502',
      message = 'Veuillez sélectionner un groupe pour cette commande.';
  end if;
  if not exists (select 1 from public.groupes where id = p_groupe_id) then
    raise exception using errcode = 'P0002', message = 'Groupe introuvable';
  end if;
  perform set_config('app.groupe_bon_fournisseur', p_groupe_id::text, true);
  v_result := public.creer_bon_fournisseur_devise(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  perform set_config('app.groupe_bon_fournisseur', '', true);
  return v_result;
end
$function$;

create or replace function public.creer_bon_fournisseur_simulation(
  p_fournisseur_id uuid,
  p_date_prevue date,
  p_lignes jsonb,
  p_taux_attendu numeric,
  p_simulation_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_result jsonb;
  v_verrouille boolean;
  v_groupe uuid;
  v_id uuid;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select bon_commande_cree, groupe_id into v_verrouille, v_groupe
  from public.simulations_objectif where id = p_simulation_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  if v_verrouille then
    raise exception using errcode = '55000', message = 'Un bon est déjà associé à cette simulation';
  end if;
  if v_groupe is null then
    raise exception using errcode = '23502',
      message = 'La simulation n’a pas de groupe : attribuez-lui un groupe avant de générer le bon.';
  end if;
  perform set_config('app.groupe_bon_fournisseur', v_groupe::text, true);
  v_result := public.creer_bon_fournisseur_devise(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  perform set_config('app.groupe_bon_fournisseur', '', true);
  v_id := (v_result ->> 'id')::uuid;
  update public.commandes_fournisseurs set simulation_id = p_simulation_id
  where id = v_id;
  perform public.marquer_simulation_bon_cree(p_simulation_id);
  return v_result;
end
$function$;

create or replace function public.definir_groupe_commande_fournisseur(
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
  if p_groupe_id is null then
    raise exception using errcode = '23502',
      message = 'Veuillez sélectionner un groupe pour cette commande.';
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

revoke all on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric, uuid)
  from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric, uuid)
  to authenticated;

-- ---------------------------------------------------------------------------
-- Lecture : le groupe n'est renvoyé qu'au propriétaire.
-- ---------------------------------------------------------------------------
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
    || case when public.current_employe_role() = 'PROPRIETAIRE'
      then jsonb_build_object('groupe_id', c.groupe_id)
      else '{}'::jsonb end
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

create or replace function public.obtenir_groupes_entites(
  p_entite text,
  p_ids uuid[] default null
)
returns table(id uuid, groupe_id uuid)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    return;
  end if;
  if p_entite = 'commandes_vente' then
    return query select t.id, t.groupe_id from public.commandes_vente as t
      where t.groupe_id is not null and (p_ids is null or t.id = any (p_ids));
  elsif p_entite = 'commandes_fournisseurs' then
    return query select t.id, t.groupe_id from public.commandes_fournisseurs as t
      where t.groupe_id is not null and (p_ids is null or t.id = any (p_ids));
  elsif p_entite = 'simulations_objectif' then
    return query select t.id, t.groupe_id from public.simulations_objectif as t
      where t.groupe_id is not null and (p_ids is null or t.id = any (p_ids));
  elsif p_entite = 'employes' then
    return query select t.id, t.groupe_id from public.employes as t
      where t.groupe_id is not null and (p_ids is null or t.id = any (p_ids));
  elsif p_entite = 'tresorerie_mouvements' then
    return query select t.id, t.groupe_id from public.tresorerie_mouvements as t
      where t.groupe_id is not null and (p_ids is null or t.id = any (p_ids));
  else
    raise exception using errcode = '22023', message = 'Entité inconnue';
  end if;
end
$function$;

revoke all on function public.obtenir_groupes_entites(text, uuid[]) from public, anon, authenticated;
grant execute on function public.obtenir_groupes_entites(text, uuid[]) to authenticated;

-- ---------------------------------------------------------------------------
-- Confidentialité : ni table, ni colonnes de groupe pour les autres profils.
-- ---------------------------------------------------------------------------
drop policy groupes_lecture on public.groupes;
create policy groupes_lecture on public.groupes
  for select to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE');

-- La politique de ventes lisait commandes_vente.groupe_id avec les droits de
-- l'appelant : elle passe par une fonction dédiée.
create function app_private.groupe_commande_vente(p_commande_id uuid)
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select c.groupe_id from public.commandes_vente as c where c.id = p_commande_id
$$;
revoke all on function app_private.groupe_commande_vente(uuid) from public, anon;
grant execute on function app_private.groupe_commande_vente(uuid) to authenticated;

drop policy isolation_groupe on public.ventes;
create policy isolation_groupe on public.ventes
as restrictive for select to authenticated
using (
  public.current_employe_role() = 'LIVREUR'
  or app_private.groupe_visible(coalesce(
    app_private.groupe_commande_vente(commande_vente_id),
    app_private.groupe_employe(vendeuse_id)
  ))
);

revoke select (groupe_id) on public.employes from anon, authenticated;

-- Nouvelles colonnes de ces tables : accorder SELECT explicitement (sauf groupe_id).
do $do$
declare
  v_table text;
  v_role text;
  v_colonnes text;
begin
  foreach v_table in array array[
    'commandes_vente', 'simulations_objectif', 'tresorerie_mouvements'
  ] loop
    select string_agg(quote_ident(a.attname), ', ' order by a.attnum)
    into v_colonnes
    from pg_attribute as a
    where a.attrelid = ('public.' || quote_ident(v_table))::regclass
      and a.attnum > 0 and not a.attisdropped and a.attname <> 'groupe_id';
    foreach v_role in array array['anon', 'authenticated'] loop
      if has_table_privilege(v_role, 'public.' || quote_ident(v_table), 'select') then
        execute format('revoke select on public.%I from %I', v_table, v_role);
        execute format('grant select (%s) on public.%I to %I', v_colonnes, v_table, v_role);
      end if;
    end loop;
  end loop;
end
$do$;
