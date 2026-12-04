alter table public.simulations_objectif add column annulee_le timestamptz;

alter table public.commandes_fournisseurs
  drop constraint commandes_fournisseurs_simulation_id_fkey,
  add constraint commandes_fournisseurs_simulation_id_fkey
    foreign key (simulation_id) references public.simulations_objectif(id)
    on delete set null;

-- Les fonctions du bon peuvent ajuster une simulation verrouillée.
create or replace function public.verifier_simulation_non_verrouillee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare v_verrouille boolean;
begin
  if pg_catalog.current_setting('app_private.synchro_bon_simulation', true) = 'on' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  if tg_table_name = 'simulations_objectif' then
    v_verrouille := old.bon_commande_cree;
    if tg_op = 'UPDATE' and
      (to_jsonb(new) - array['fin', 'fin_initiale', 'objectif_id']) =
      (to_jsonb(old) - array['fin', 'fin_initiale', 'objectif_id']) then
      return new;
    end if;
  else
    select s.bon_commande_cree into v_verrouille
    from public.simulations_objectif as s where s.id = old.simulation_id;
    if tg_op = 'UPDATE' and
      (to_jsonb(new) - 'par_semaine') = (to_jsonb(old) - 'par_semaine') then
      return new;
    end if;
  end if;
  if v_verrouille is true then
    raise exception using errcode = '55000',
      message = 'Cette simulation est verrouillée car son bon fournisseur est déjà créé';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;

create or replace function app_private.initialiser_fin_simulation()
returns trigger language plpgsql set search_path = ''
as $function$
begin
  if tg_op = 'INSERT' then
    new.fin_initiale := new.fin;
  elsif pg_catalog.current_setting('app_private.synchro_bon_simulation', true) is distinct from 'on' then
    new.fin_initiale := old.fin_initiale;
  end if;
  return new;
end
$function$;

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
    'statut_calcul', case
      when s.annulee_le is not null then 'ANNULEE'
      when (now() at time zone 'Africa/Douala')::date < s.debut then 'A_VENIR'
      when ca.dans_delai >= s.montant_cible then 'REUSSIE'
      when ca.total >= s.montant_cible then 'REUSSIE_EN_RETARD'
      when (now() at time zone 'Africa/Douala')::date > s.fin then 'ECHOUEE'
      else 'EN_COURS'
    end
  )
  from public.simulations_objectif as s
  cross join lateral (
    select coalesce(sum(v.total), 0) as total,
      coalesce(sum(v.total) filter (
        where v.created_at < ((s.fin_initiale + 1)::timestamp at time zone 'Africa/Douala')
      ), 0) as dans_delai
    from public.ventes as v
    where v.annulee_le is null
      and v.created_at >= (s.debut::timestamp at time zone 'Africa/Douala')
      and v.created_at <= now()
  ) as ca
  order by s.created_at desc;
end
$function$;

create function public.annuler_bon_fournisseur(p_commande_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_bon from public.commandes_fournisseurs where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_bon.statut <> 'EN_ATTENTE' then
    raise exception using errcode = '55000',
      message = 'Seul un bon dont la réception est en attente peut être annulé';
  end if;
  update public.commandes_fournisseurs
  set statut = 'ANNULEE', updated_at = now() where id = p_commande_id;
  if v_bon.simulation_id is not null then
    perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
    update public.simulations_objectif
    set annulee_le = now(), bon_commande_cree = false
    where id = v_bon.simulation_id;
    update public.objectifs_ca set statut = 'ANNULE'
    where id = (select objectif_id from public.simulations_objectif where id = v_bon.simulation_id);
  end if;
  return jsonb_build_object('statut', 'ANNULEE', 'simulation_id', v_bon.simulation_id);
end
$function$;
revoke all on function public.annuler_bon_fournisseur(uuid) from public, anon, authenticated;
grant execute on function public.annuler_bon_fournisseur(uuid) to authenticated;

create function public.repousser_bon_fournisseur(p_commande_id uuid, p_date date)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_simulation public.simulations_objectif%rowtype;
  v_aujourdhui date := (now() at time zone 'Africa/Douala')::date;
  v_fin date;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_bon from public.commandes_fournisseurs where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_bon.statut <> 'EN_ATTENTE' then
    raise exception using errcode = '55000',
      message = 'Seule la livraison d’un bon en attente peut être repoussée';
  end if;
  if p_date is null or p_date < v_aujourdhui
    or (v_bon.date_prevue is not null and p_date <= v_bon.date_prevue) then
    raise exception using errcode = '22023',
      message = 'Choisissez une date après la livraison prévue et à partir d’aujourd’hui';
  end if;
  update public.commandes_fournisseurs
  set date_prevue = p_date, updated_at = now() where id = p_commande_id;
  if v_bon.simulation_id is not null then
    select * into v_simulation from public.simulations_objectif
    where id = v_bon.simulation_id for update;
    if found then
      v_fin := case when p_date > v_simulation.fin
        then p_date + (v_simulation.fin - v_simulation.debut)
        else v_simulation.fin end;
      perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
      update public.simulations_objectif
      set debut = p_date, fin = v_fin,
          fin_initiale = case when v_fin <> v_simulation.fin then v_fin else fin_initiale end
      where id = v_simulation.id;
      update public.simulations_objectif_lignes
      set par_semaine = round(quantite::numeric * 7 / (v_fin - p_date + 1), 2)
      where simulation_id = v_simulation.id;
      update public.objectifs_ca set debut = p_date, fin = v_fin
      where id = v_simulation.objectif_id;
    end if;
  end if;
  return jsonb_build_object('date_prevue', p_date, 'simulation_id', v_bon.simulation_id);
end
$function$;
revoke all on function public.repousser_bon_fournisseur(uuid, date) from public, anon, authenticated;
grant execute on function public.repousser_bon_fournisseur(uuid, date) to authenticated;

create function public.resimuler_simulation_annulee(p_simulation_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare v_simulation public.simulations_objectif%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_simulation from public.simulations_objectif
  where id = p_simulation_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  if v_simulation.annulee_le is null then
    raise exception using errcode = '55000', message = 'Cette simulation n’est pas annulée';
  end if;
  update public.simulations_objectif set annulee_le = null where id = p_simulation_id;
  update public.objectifs_ca set statut = 'ACTIF'
  where id = v_simulation.objectif_id and fin >= (now() at time zone 'Africa/Douala')::date;
end
$function$;
revoke all on function public.resimuler_simulation_annulee(uuid) from public, anon, authenticated;
grant execute on function public.resimuler_simulation_annulee(uuid) to authenticated;

-- Le bon prend la devise du fournisseur ; USD par défaut si la localisation manque.
create or replace function public.creer_bon_fournisseur_devise(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb, p_taux_attendu numeric
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_localisation text;
  v_taux numeric;
  v_devise text;
  v_lignes jsonb;
  v_result jsonb;
  v_total numeric;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select coalesce(localisation, 'ETRANGER') into v_localisation from public.fournisseurs
  where id = p_fournisseur_id and actif is true for share;
  if not found then
    raise exception using errcode = '22023', message = 'Fournisseur introuvable';
  end if;
  v_devise := case when v_localisation = 'CAMEROUN' then 'FCFA' else 'USD' end;
  if jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Le bon doit contenir un article';
  end if;
  perform 1 from public.articles as a
    join jsonb_to_recordset(p_lignes) as l(code text) on a.code = btrim(l.code)
    order by a.id for share of a;
  if v_devise = 'FCFA' then
    select taux into v_taux from app_private.taux_change_usd where id for share;
    if v_taux is null then
      raise exception using errcode = '22023', message = 'Renseignez le taux global USD/FCFA';
    end if;
    if v_taux is distinct from p_taux_attendu then
      raise exception using errcode = '55000', message = 'Le taux a changé. Actualisez le bon avant de continuer';
    end if;
  end if;
  if exists (
    select 1 from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_usd numeric)
    left join public.articles as a on a.code = btrim(l.code) and a.actif is true
    where a.id is null or a.prix_achat_usd is null or l.prix_usd is distinct from a.prix_achat_usd
      or l.quantite is null or l.quantite <= 0
  ) then
    raise exception using errcode = '22023',
      message = 'Article introuvable, sans prix USD ou prix modifié. Actualisez les articles';
  end if;
  if exists (
    select 1 from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_usd numeric)
    where v_devise = 'FCFA' and round(l.prix_usd * v_taux) > 2147483647
  ) then
    raise exception using errcode = '22003', message = 'Prix converti trop élevé';
  end if;
  select jsonb_agg(jsonb_build_object(
      'code', a.code, 'quantite', l.quantite,
      'prix_achat', case when v_devise = 'FCFA'
        then round(l.prix_usd * v_taux)::integer else a.prix_achat end
    )),
    sum(l.quantite * case when v_devise = 'FCFA'
      then round(l.prix_usd * v_taux) else l.prix_usd end)
  into v_lignes, v_total
  from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_usd numeric)
  join public.articles as a on a.code = btrim(l.code);
  v_result := app_private.creer_commande_fournisseur(p_fournisseur_id, p_date_prevue, v_lignes);
  update public.commandes_fournisseurs set devise = v_devise, taux_usd = v_taux, total_devise = v_total
  where id = (v_result ->> 'id')::uuid;
  update public.commandes_fournisseurs_lignes as cl
  set prix_devise = case when v_devise = 'FCFA'
    then round(l.prix_usd * v_taux) else l.prix_usd end
  from jsonb_to_recordset(p_lignes) as l(code text, quantite integer, prix_usd numeric)
  where cl.commande_id = (v_result ->> 'id')::uuid and cl.code = btrim(l.code);
  return v_result || jsonb_build_object('devise', v_devise, 'total_devise', v_total, 'taux_usd', v_taux);
end
$function$;

-- Le coût de livraison est notifié aussi aux livreurs qui peuvent encore accepter la course.
create or replace function public.modifier_frais_livraison_commande_vente(
  p_commande_id uuid, p_frais integer
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_frais is null or p_frais < 0 then
    raise exception using errcode = '22023', message = 'Le coût de livraison doit être positif ou nul';
  end if;
  select c.* into v_commande from public.commandes_vente as c
  where c.id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Commande introuvable';
  end if;
  if v_commande.statut not in ('A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000',
      message = 'Le coût ne peut plus être modifié après la clôture ou l’annulation de la commande';
  end if;
  if v_commande.montant_marchandise::bigint + p_frais::bigint > 2147483647 then
    raise exception using errcode = '22003', message = 'Le total de la commande est trop élevé';
  end if;
  if v_commande.frais_livraison is distinct from p_frais then
    update public.commandes_vente
    set frais_livraison = p_frais, total = montant_marchandise + p_frais,
        updated_at = clock_timestamp()
    where id = p_commande_id returning * into v_commande;

    select l.* into v_livraison
    from public.livraisons_commandes_vente as l where l.commande_id = p_commande_id;
    insert into public.notifications_livraisons (employe_id, commande_id, type, message)
    select e.id, p_commande_id, 'LIVRAISON_DEMARREE',
      format('Le coût de livraison de la commande %s a été modifié : %s FCFA.',
        v_commande.reference, p_frais)
    from public.employes as e
    where e.actif is true and e.id <> public.current_employe_id()
      and (e.id = v_livraison.livreur_id or e.id = v_commande.cree_par
        or e.role = 'GESTIONNAIRE'
        or (e.role = 'LIVREUR' and v_livraison.statut = 'A_ACCEPTER'
          and v_livraison.livreur_id is null)
        or exists (select 1 from public.commandes_vente_assignees as a
          where a.commande_id = p_commande_id and a.employe_id = e.id));
  end if;
  return jsonb_build_object('frais_livraison', v_commande.frais_livraison, 'total', v_commande.total);
end
$function$;
