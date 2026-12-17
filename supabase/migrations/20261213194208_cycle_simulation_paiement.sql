-- Compatibilité des clients actualisés sans retirer les accès des anciennes
-- versions installées avant leur migration vers les nouvelles RPC.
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
      where t.groupe_id is not null and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'commandes_fournisseurs' then
    return query select t.id, t.groupe_id from public.commandes_fournisseurs t
      where t.groupe_id is not null and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'simulations_objectif' then
    return query select t.id, t.groupe_id from public.simulations_objectif t
      where t.groupe_id is not null and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'employes' then
    return query select t.id, t.groupe_id from public.employes t
      where t.groupe_id is not null and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'tresorerie_mouvements' then
    return query select t.id, t.groupe_id from public.tresorerie_mouvements t
      where t.groupe_id is not null and (p_ids is null or t.id = any(p_ids));
  else
    raise exception using errcode = '22023', message = 'Entité inconnue';
  end if;
end
$function$;
revoke all on function public.obtenir_groupes_entites(text, uuid[]) from public, anon, authenticated;
grant execute on function public.obtenir_groupes_entites(text, uuid[]) to authenticated;

create or replace function public.creer_bon_fournisseur_devise(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_groupe_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_result jsonb;
  v_contexte text := pg_catalog.current_setting('app.groupe_bon_fournisseur', true);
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
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', p_groupe_id::text, true);
  v_result := public.creer_bon_fournisseur_devise(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  update public.commandes_fournisseurs set groupe_id = p_groupe_id
  where id = (v_result ->> 'id')::uuid;
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', coalesce(v_contexte, ''), true);
  return v_result;
end
$function$;
revoke all on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric, uuid)
  from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric, uuid)
  to authenticated;

create or replace function app_private.synchroniser_groupe_bon_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_groupe uuid;
begin
  if tg_op = 'INSERT' and new.groupe_id is null then
    new.groupe_id := nullif(pg_catalog.current_setting('app.groupe_bon_fournisseur', true), '')::uuid;
  end if;
  if new.simulation_id is not null then
    select s.groupe_id into v_groupe from public.simulations_objectif s
    where s.id = new.simulation_id;
    if not found or v_groupe is null then
      raise exception using errcode = '23502', message = 'La simulation doit avoir un groupe';
    end if;
    if new.groupe_id is null or
      (tg_op = 'UPDATE' and new.simulation_id is distinct from old.simulation_id) then
      new.groupe_id := v_groupe;
    elsif new.groupe_id is distinct from v_groupe then
      raise exception using errcode = '55000',
        message = 'Le groupe de ce bon est hérité de la simulation';
    end if;
  end if;
  return new;
end
$function$;

-- Le début du suivi est conservateur pour les anciens paiements dont la date
-- exacte n'a pas été enregistrée : il commence à l'application de la migration.
alter table public.commandes_fournisseurs
  add column suivi_simulation_autorise_le timestamptz;

update public.commandes_fournisseurs
set suivi_simulation_autorise_le = clock_timestamp()
where payee and simulation_id is not null;

create function app_private.dater_paiement_bon_simulation()
returns trigger language plpgsql set search_path = ''
as $function$
begin
  if new.payee and (tg_op = 'INSERT' or not old.payee) then
    new.suivi_simulation_autorise_le := clock_timestamp();
  elsif not new.payee then
    new.suivi_simulation_autorise_le := null;
  end if;
  return new;
end
$function$;
revoke all on function app_private.dater_paiement_bon_simulation()
  from public, anon, authenticated;
create trigger dater_paiement_bon_simulation
before insert or update of payee on public.commandes_fournisseurs
for each row execute function app_private.dater_paiement_bon_simulation();

-- Les ventes conservent leur groupe au moment de leur enregistrement, même
-- si l'employé change de groupe par la suite.
create table app_private.ventes_groupes_simulation (
  vente_id uuid primary key references public.ventes(id) on delete cascade,
  groupe_id uuid references public.groupes(id) on delete restrict
);
revoke all on app_private.ventes_groupes_simulation from public, anon, authenticated;
insert into app_private.ventes_groupes_simulation(vente_id, groupe_id)
select v.id, coalesce(c.groupe_id, e.groupe_id)
from public.ventes v
left join public.commandes_vente c on c.id = v.commande_vente_id
left join public.employes e on e.id = v.vendeuse_id;
create index ventes_groupes_simulation_groupe_idx
  on app_private.ventes_groupes_simulation (groupe_id, vente_id);

create function app_private.enregistrer_groupe_vente_simulation()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  insert into app_private.ventes_groupes_simulation(vente_id, groupe_id)
  select new.id, coalesce(
    (select c.groupe_id from public.commandes_vente c where c.id = new.commande_vente_id),
    (select e.groupe_id from public.employes e where e.id = new.vendeuse_id)
  )
  on conflict (vente_id) do update set groupe_id = excluded.groupe_id;
  return new;
end
$function$;
revoke all on function app_private.enregistrer_groupe_vente_simulation()
  from public, anon, authenticated;
create trigger enregistrer_groupe_vente_simulation
after insert or update of vendeuse_id, commande_vente_id on public.ventes
for each row execute function app_private.enregistrer_groupe_vente_simulation();

-- La création du bon ne doit pas recalculer la simulation enregistrée.
create or replace function public.creer_bon_fournisseur_simulation(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_simulation_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_result jsonb;
  v_verrouille boolean;
  v_groupe uuid;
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
    raise exception using errcode = '23502', message = 'La simulation doit avoir un groupe';
  end if;
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', v_groupe::text, true);
  v_result := public.creer_bon_fournisseur_devise(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  perform pg_catalog.set_config('app.groupe_bon_fournisseur', '', true);
  update public.commandes_fournisseurs set simulation_id = p_simulation_id
  where id = (v_result ->> 'id')::uuid;
  perform public.marquer_simulation_bon_cree(p_simulation_id);
  return v_result;
end
$function$;

-- Une modification du bon peut recalculer son rapport, mais jamais la cible.
create or replace function public.modifier_bon_fournisseur(
  p_commande_id uuid, p_version timestamptz, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_simulation public.simulations_objectif%rowtype;
  v_codes_anciens text[];
  v_cout bigint;
  v_revenu numeric;
  v_quantite numeric;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_bon from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  select array_agg(code) into v_codes_anciens
  from public.commandes_fournisseurs_lignes where commande_id = p_commande_id;
  perform app_private.modifier_bon_fournisseur_sans_recalcul(
    p_commande_id, p_version, p_lignes
  );
  if v_bon.simulation_id is null then return; end if;
  select * into v_simulation from public.simulations_objectif
  where id = v_bon.simulation_id;
  if exists (
    select 1 from public.simulations_objectif_lignes l
    where l.simulation_id = v_simulation.id
      and (l.code = any(coalesce(v_codes_anciens, array[]::text[]))
        or exists (select 1 from jsonb_array_elements(p_lignes) i(value)
          where btrim(i.value ->> 'code') = l.code))
      and l.stock::bigint + l.a_commander > 2147483647
  ) then
    raise exception using errcode = '22003', message = 'Quantité à vendre trop élevée';
  end if;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  update public.simulations_objectif_lignes l
  set quantite = l.stock + l.a_commander,
      par_semaine = (l.stock::numeric + l.a_commander) * 7
        / (v_simulation.fin - v_simulation.debut + 1),
      cout_total = l.prix_achat::bigint * (l.stock::bigint + l.a_commander),
      revenu_prevu = l.prix_vente::bigint * (l.stock::bigint + l.a_commander)
  where l.simulation_id = v_simulation.id
    and (l.code = any(coalesce(v_codes_anciens, array[]::text[]))
      or exists (select 1 from jsonb_array_elements(p_lignes) i(value)
        where btrim(i.value ->> 'code') = l.code));
  select sum(cout_total), sum(revenu_prevu), sum(quantite)
  into v_cout, v_revenu, v_quantite
  from public.simulations_objectif_lignes where simulation_id = v_simulation.id;
  if v_revenu is null or v_revenu <= 0 or v_revenu > 2147483647
    or v_quantite > 2147483647 then
    raise exception using errcode = '22003', message = 'Revenu prévu ou quantité totale trop élevé pour la simulation';
  end if;
  update public.simulations_objectif
  set cout_achat_total = v_cout, revenu_prevu_total = v_revenu::bigint,
      quantite_totale = v_quantite::integer
  where id = v_simulation.id;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
end
$function$;

alter function public.modifier_formulaire_simulation(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) set schema app_private;
revoke all on function app_private.modifier_formulaire_simulation(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) from public, anon, authenticated;

create function public.modifier_formulaire_simulation(
  p_simulation_id uuid, p_version text, p_bon_id uuid, p_bon_version timestamptz,
  p_montant_cible integer, p_debut date, p_fin date, p_frequence text,
  p_suivre boolean, p_criteres jsonb, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_bon_id is not null then
    raise exception using errcode = '55000',
      message = 'Cette simulation est verrouillée car son bon fournisseur est déjà créé';
  end if;
  perform app_private.modifier_formulaire_simulation(
    p_simulation_id, p_version, p_bon_id, p_bon_version, p_montant_cible,
    p_debut, p_fin, p_frequence, p_suivre, p_criteres, p_lignes
  );
end
$function$;
revoke all on function public.modifier_formulaire_simulation(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) from public, anon, authenticated;
grant execute on function public.modifier_formulaire_simulation(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) to authenticated;

create or replace function public.get_simulations_objectif_statuts()
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
  select to_jsonb(s) || jsonb_build_object(
    'ca_realise', ca.total,
    'cout_achat_total', achat.total_fcfa,
    'cout_achat_usd', achat.usd,
    'cout_achat_fcfa', achat.fcfa,
    'cout_achat_incomplet', achat.incomplet,
    'verrouillee', s.bon_commande_cree,
    'statut_calcul', case
      when s.annulee_le is not null then 'ANNULEE'
      when (now() at time zone 'Africa/Douala')::date < s.debut then 'A_VENIR'
      when paiement.autorise_le is null then 'EN_RETARD'
      when ca.dans_delai >= s.montant_cible then 'REUSSIE'
      when ca.total >= s.montant_cible then 'REUSSIE_EN_RETARD'
      when (now() at time zone 'Africa/Douala')::date > s.fin then 'ECHOUEE'
      else 'EN_COURS'
    end
  )
  from public.simulations_objectif s
  cross join lateral (
    select min(c.suivi_simulation_autorise_le) as autorise_le
    from public.commandes_fournisseurs c
    where c.simulation_id = s.id and c.statut <> 'ANNULEE' and c.payee
  ) paiement
  cross join lateral (
    select coalesce(sum(v.total), 0) as total,
      coalesce(sum(v.total) filter (
        where v.created_at < ((s.fin_initiale + 1)::timestamp at time zone 'Africa/Douala')
      ), 0) as dans_delai
    from public.ventes v
    join app_private.ventes_groupes_simulation vg on vg.vente_id = v.id
    where s.annulee_le is null and paiement.autorise_le is not null
      and (now() at time zone 'Africa/Douala')::date >= s.debut
      and vg.groupe_id = s.groupe_id
      and v.annulee_le is null
      and v.created_at >= greatest(
        s.debut::timestamp at time zone 'Africa/Douala', paiement.autorise_le)
      and v.created_at <= now()
  ) ca
  cross join lateral (
    select coalesce(sum(l.a_commander::bigint * l.prix_achat), 0) as total_fcfa,
      coalesce(sum(l.a_commander * l.prix_achat_usd_snapshot) filter (
        where l.devise_achat_snapshot = 'USD' and l.prix_achat_usd_snapshot is not null
      ), 0) as usd,
      coalesce(sum(l.a_commander::bigint * l.prix_achat) filter (
        where l.devise_achat_snapshot = 'FCFA'
      ), 0) as fcfa,
      coalesce(bool_or(l.a_commander > 0 and
        (l.devise_achat_snapshot is null or l.devise_achat_snapshot not in ('FCFA', 'USD')
          or (l.devise_achat_snapshot = 'USD' and l.prix_achat_usd_snapshot is null))), false) as incomplet
    from public.simulations_objectif_lignes l where l.simulation_id = s.id
  ) achat
  order by s.created_at desc;
end
$function$;

notify pgrst, 'reload schema';