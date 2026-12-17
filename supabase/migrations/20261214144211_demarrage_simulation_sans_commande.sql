create function app_private.simulation_sans_commande(p_id uuid)
returns boolean language sql stable set search_path = ''
as $function$
  select exists (
    select 1 from public.simulations_objectif s
    where s.id = p_id and not s.bon_commande_cree
      and exists (select 1 from public.simulations_objectif_lignes l
                  where l.simulation_id = s.id)
      and not exists (select 1 from public.simulations_objectif_lignes l
                      where l.simulation_id = s.id and l.a_commander > 0)
  )
$function$;
revoke all on function app_private.simulation_sans_commande(uuid)
  from public, anon, authenticated;

create function app_private.verifier_demarrage_sans_commande(p_id uuid)
returns void language plpgsql set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_simulation from public.simulations_objectif
  where id = p_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  if v_simulation.annulee_le is null
    and v_simulation.debut <= (now() at time zone 'Africa/Douala')::date
    and app_private.simulation_sans_commande(p_id) then
    raise exception using errcode = '55000',
      message = 'Cette simulation sans commande a démarré et est verrouillée';
  end if;
end
$function$;
revoke all on function app_private.verifier_demarrage_sans_commande(uuid)
  from public, anon, authenticated;

create or replace function public.verifier_simulation_non_verrouillee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
  v_id uuid;
begin
  if pg_catalog.current_setting('app_private.synchro_bon_simulation', true) = 'on' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  if tg_table_name = 'simulations_objectif' then
    v_simulation := old;
    if tg_op = 'UPDATE' and
      (to_jsonb(new) - array['fin', 'fin_initiale', 'objectif_id']) =
      (to_jsonb(old) - array['fin', 'fin_initiale', 'objectif_id']) then
      return new;
    end if;
    if tg_op = 'UPDATE' and not old.bon_commande_cree
      and app_private.simulation_sans_commande(old.id)
      and old.groupe_id is null and new.groupe_id is not null
      and (to_jsonb(new) - 'groupe_id') = (to_jsonb(old) - 'groupe_id') then
      return new;
    end if;
  else
    if tg_op = 'INSERT' then v_id := new.simulation_id;
    else v_id := old.simulation_id; end if;
    select * into v_simulation from public.simulations_objectif where id = v_id;
    if tg_op = 'UPDATE' and
      (to_jsonb(new) - 'par_semaine') = (to_jsonb(old) - 'par_semaine') then
      return new;
    end if;
  end if;
  if v_simulation.bon_commande_cree then
    raise exception using errcode = '55000',
      message = 'Cette simulation est verrouillée car son bon fournisseur est déjà créé';
  end if;
  if v_simulation.annulee_le is null
    and v_simulation.created_at < transaction_timestamp()
    and v_simulation.debut <= (now() at time zone 'Africa/Douala')::date
    and app_private.simulation_sans_commande(v_simulation.id) then
    raise exception using errcode = '55000',
      message = 'Cette simulation sans commande a démarré et est verrouillée';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;

create trigger verifier_simulation_insertion_ligne_non_verrouillee
before insert on public.simulations_objectif_lignes
for each row execute function public.verifier_simulation_non_verrouillee();

alter function public.mettre_a_jour_simulation_objectif(uuid, jsonb)
  rename to mettre_a_jour_simulation_avant_demarrage;
alter function public.mettre_a_jour_simulation_avant_demarrage(uuid, jsonb)
  set schema app_private;
revoke all on function app_private.mettre_a_jour_simulation_avant_demarrage(uuid, jsonb)
  from public, anon, authenticated;

create function app_private.mettre_a_jour_simulation_controlee(p_simulation_id uuid, p_lignes jsonb)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_result jsonb;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  perform app_private.verifier_demarrage_sans_commande(p_simulation_id);
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  v_result := app_private.mettre_a_jour_simulation_avant_demarrage(p_simulation_id, p_lignes);
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
  return v_result;
end
$function$;
revoke all on function app_private.mettre_a_jour_simulation_controlee(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function app_private.mettre_a_jour_simulation_controlee(uuid, jsonb) to authenticated;
create function public.mettre_a_jour_simulation_objectif(p_simulation_id uuid, p_lignes jsonb)
returns jsonb language sql security invoker set search_path = ''
as $function$
  select app_private.mettre_a_jour_simulation_controlee(p_simulation_id, p_lignes)
$function$;
revoke all on function public.mettre_a_jour_simulation_objectif(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.mettre_a_jour_simulation_objectif(uuid, jsonb) to authenticated;

alter function public.modifier_ligne_simulation_objectif(uuid, text, integer, integer)
  rename to modifier_ligne_simulation_avant_demarrage;
alter function public.modifier_ligne_simulation_avant_demarrage(uuid, text, integer, integer)
  set schema app_private;
revoke all on function app_private.modifier_ligne_simulation_avant_demarrage(uuid, text, integer, integer)
  from public, anon, authenticated;
create function app_private.modifier_ligne_simulation_controlee(
  p_simulation_id uuid, p_code text, p_prix_achat integer, p_prix_vente integer
) returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_result jsonb;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  perform app_private.verifier_demarrage_sans_commande(p_simulation_id);
  if exists (select 1 from public.simulations_objectif s
             where s.id = p_simulation_id and s.bon_commande_cree) then
    raise exception using errcode = '55000',
      message = 'Cette simulation est verrouillée car son bon fournisseur est déjà créé';
  end if;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  v_result := app_private.modifier_ligne_simulation_avant_demarrage(
    p_simulation_id, p_code, p_prix_achat, p_prix_vente);
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
  return v_result;
end
$function$;
revoke all on function app_private.modifier_ligne_simulation_controlee(uuid, text, integer, integer)
  from public, anon, authenticated;
grant execute on function app_private.modifier_ligne_simulation_controlee(uuid, text, integer, integer)
  to authenticated;
create function public.modifier_ligne_simulation_objectif(
  p_simulation_id uuid, p_code text, p_prix_achat integer, p_prix_vente integer
) returns jsonb language sql security invoker set search_path = ''
as $function$
  select app_private.modifier_ligne_simulation_controlee(
    p_simulation_id, p_code, p_prix_achat, p_prix_vente)
$function$;
revoke all on function public.modifier_ligne_simulation_objectif(uuid, text, integer, integer)
  from public, anon, authenticated;
grant execute on function public.modifier_ligne_simulation_objectif(uuid, text, integer, integer)
  to authenticated;

alter function public.remplacer_lignes_simulation_objectif(uuid, jsonb)
  rename to remplacer_lignes_simulation_avant_demarrage;
alter function public.remplacer_lignes_simulation_avant_demarrage(uuid, jsonb)
  set schema app_private;
revoke all on function app_private.remplacer_lignes_simulation_avant_demarrage(uuid, jsonb)
  from public, anon, authenticated;
create function app_private.remplacer_lignes_simulation_controlee(p_simulation_id uuid, p_lignes jsonb)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  perform app_private.verifier_demarrage_sans_commande(p_simulation_id);
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  perform app_private.remplacer_lignes_simulation_avant_demarrage(p_simulation_id, p_lignes);
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
end
$function$;
revoke all on function app_private.remplacer_lignes_simulation_controlee(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function app_private.remplacer_lignes_simulation_controlee(uuid, jsonb) to authenticated;
create function public.remplacer_lignes_simulation_objectif(p_simulation_id uuid, p_lignes jsonb)
returns void language sql security invoker set search_path = ''
as $function$
  select app_private.remplacer_lignes_simulation_controlee(p_simulation_id, p_lignes)
$function$;
revoke all on function public.remplacer_lignes_simulation_objectif(uuid, jsonb) from public, anon, authenticated;
grant execute on function public.remplacer_lignes_simulation_objectif(uuid, jsonb) to authenticated;

alter function public.modifier_formulaire_simulation(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) rename to modifier_formulaire_avant_demarrage;
alter function public.modifier_formulaire_avant_demarrage(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) set schema app_private;
revoke all on function app_private.modifier_formulaire_avant_demarrage(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) from public, anon, authenticated;
create function app_private.modifier_formulaire_controle(
  p_simulation_id uuid, p_version text, p_bon_id uuid, p_bon_version timestamptz,
  p_montant_cible integer, p_debut date, p_fin date, p_frequence text,
  p_suivre boolean, p_criteres jsonb, p_lignes jsonb
) returns void language plpgsql security definer set search_path = ''
as $function$
begin
  perform app_private.verifier_demarrage_sans_commande(p_simulation_id);
  perform app_private.modifier_formulaire_avant_demarrage(
    p_simulation_id, p_version, p_bon_id, p_bon_version, p_montant_cible,
    p_debut, p_fin, p_frequence, p_suivre, p_criteres, p_lignes
  );
end
$function$;
revoke all on function app_private.modifier_formulaire_controle(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) from public, anon, authenticated;
grant execute on function app_private.modifier_formulaire_controle(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) to authenticated;
create function public.modifier_formulaire_simulation(
  p_simulation_id uuid, p_version text, p_bon_id uuid, p_bon_version timestamptz,
  p_montant_cible integer, p_debut date, p_fin date, p_frequence text,
  p_suivre boolean, p_criteres jsonb, p_lignes jsonb
) returns void language sql security invoker set search_path = ''
as $function$
  select app_private.modifier_formulaire_controle(
    p_simulation_id, p_version, p_bon_id, p_bon_version, p_montant_cible,
    p_debut, p_fin, p_frequence, p_suivre, p_criteres, p_lignes
  )
$function$;
revoke all on function public.modifier_formulaire_simulation(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) from public, anon, authenticated;
grant execute on function public.modifier_formulaire_simulation(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) to authenticated;

alter function public.creer_bon_fournisseur_simulation(uuid, date, jsonb, numeric, uuid)
  rename to creer_bon_simulation_avant_controle;
alter function public.creer_bon_simulation_avant_controle(uuid, date, jsonb, numeric, uuid)
  set schema app_private;
revoke all on function app_private.creer_bon_simulation_avant_controle(uuid, date, jsonb, numeric, uuid)
  from public, anon, authenticated;
create function app_private.creer_bon_simulation_controle(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_simulation_id uuid
) returns jsonb language plpgsql security definer set search_path = ''
as $function$
begin
  perform app_private.verifier_demarrage_sans_commande(p_simulation_id);
  if not exists (
    select 1 from public.simulations_objectif_lignes l
    where l.simulation_id = p_simulation_id and l.a_commander > 0
  ) then
    raise exception using errcode = '22023', message = 'Aucun article à commander';
  end if;
  return app_private.creer_bon_simulation_avant_controle(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu, p_simulation_id
  );
end
$function$;
revoke all on function app_private.creer_bon_simulation_controle(uuid, date, jsonb, numeric, uuid)
  from public, anon, authenticated;
grant execute on function app_private.creer_bon_simulation_controle(uuid, date, jsonb, numeric, uuid)
  to authenticated;
create function public.creer_bon_fournisseur_simulation(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_simulation_id uuid
) returns jsonb language sql security invoker set search_path = ''
as $function$
  select app_private.creer_bon_simulation_controle(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu, p_simulation_id
  )
$function$;
revoke all on function public.creer_bon_fournisseur_simulation(uuid, date, jsonb, numeric, uuid)
  from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_simulation(uuid, date, jsonb, numeric, uuid)
  to authenticated;

alter function public.get_simulations_objectif_statuts()
  rename to get_simulations_statuts_avant_demarrage;
alter function public.get_simulations_statuts_avant_demarrage()
  set schema app_private;
revoke all on function app_private.get_simulations_statuts_avant_demarrage()
  from public, anon, authenticated;

create function app_private.get_simulations_statuts_controles()
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select precedent.valeur || jsonb_build_object(
    'sans_commande', mode.sans_commande,
    'verrouillee', coalesce((precedent.valeur ->> 'verrouillee')::boolean, false)
      or (mode.sans_commande and s.annulee_le is null
          and s.debut <= (now() at time zone 'Africa/Douala')::date),
    'ca_realise', case when mode.sans_commande then to_jsonb(ca.total)
      else precedent.valeur -> 'ca_realise' end,
    'statut_calcul', case
      when not mode.sans_commande or s.annulee_le is not null
        then precedent.valeur ->> 'statut_calcul'
      when (now() at time zone 'Africa/Douala')::date < s.debut then 'A_VENIR'
      when ca.dans_delai >= s.montant_cible then 'REUSSIE'
      when ca.total >= s.montant_cible then 'REUSSIE_EN_RETARD'
      when (now() at time zone 'Africa/Douala')::date > s.fin then 'ECHOUEE'
      else 'EN_COURS'
    end
  )
  from app_private.get_simulations_statuts_avant_demarrage() precedent(valeur)
  join public.simulations_objectif s on s.id = (precedent.valeur ->> 'id')::uuid
  cross join lateral (
    select app_private.simulation_sans_commande(s.id) as sans_commande
  ) mode
  cross join lateral (
    select coalesce(sum(v.total), 0) as total,
      coalesce(sum(v.total) filter (
        where v.created_at < ((s.fin_initiale + 1)::timestamp at time zone 'Africa/Douala')
      ), 0) as dans_delai
    from public.ventes v
    join app_private.ventes_groupes_simulation vg on vg.vente_id = v.id
    where mode.sans_commande and s.annulee_le is null
      and (now() at time zone 'Africa/Douala')::date >= s.debut
      and vg.groupe_id = s.groupe_id and v.annulee_le is null
      and v.created_at >= greatest(
        s.debut::timestamp at time zone 'Africa/Douala', s.created_at)
      and v.created_at <= now()
  ) ca
  order by s.created_at desc
$function$;
revoke all on function app_private.get_simulations_statuts_controles()
  from public, anon, authenticated;
grant execute on function app_private.get_simulations_statuts_controles() to authenticated;
create function public.get_simulations_objectif_statuts()
returns setof jsonb language sql stable security invoker set search_path = ''
as $function$
  select * from app_private.get_simulations_statuts_controles()
$function$;
revoke all on function public.get_simulations_objectif_statuts()
  from public, anon, authenticated;
grant execute on function public.get_simulations_objectif_statuts() to authenticated;

notify pgrst, 'reload schema';