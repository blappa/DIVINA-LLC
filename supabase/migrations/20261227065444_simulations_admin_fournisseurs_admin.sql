-- Autorise l'administrateur à consulter toutes les simulations et à en créer
-- une pour un groupe précis. Le propriétaire garde son groupe implicite.

drop policy if exists simulations_objectif_admin_read
  on public.simulations_objectif;
create policy simulations_objectif_admin_read
  on public.simulations_objectif for select to authenticated
  using ((select app_private.est_administrateur_actif()));

drop policy if exists simulations_objectif_lignes_admin_read
  on public.simulations_objectif_lignes;
create policy simulations_objectif_lignes_admin_read
  on public.simulations_objectif_lignes for select to authenticated
  using ((select app_private.est_administrateur_actif()));

create or replace function app_private.get_simulations_statuts_avant_demarrage()
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if public.current_employe_id() is null
    or (public.current_employe_role() is distinct from 'PROPRIETAIRE'
      and not app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Accès réservé';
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
      and vg.groupe_id = s.groupe_id and v.annulee_le is null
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

create or replace function app_private.get_simulations_statuts_attribues()
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or (public.current_employe_role() is distinct from 'PROPRIETAIRE'
      and not app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Accès réservé';
  end if;
  return query select precedent.valeur || jsonb_build_object(
    'ca_realise', ca.total,
    'verrouillee', exists (
      select 1 from public.commandes_fournisseurs b
      where b.simulation_id = s.id and b.statut <> 'ANNULEE' and b.payee
    ),
    'statut_calcul', case
      when s.annulee_le is not null then 'ANNULEE'
      when (now() at time zone 'Africa/Douala')::date < s.debut then 'A_VENIR'
      when ca.dans_delai >= s.montant_cible then 'REUSSIE'
      when ca.total >= s.montant_cible then 'REUSSIE_EN_RETARD'
      when (now() at time zone 'Africa/Douala')::date > s.fin then 'ECHOUEE'
      else 'EN_COURS'
    end,
    'devises_achat', devises.valeurs
  )
  from app_private.get_simulations_statuts_controles()
    with ordinality as precedent(valeur, rang)
  join public.simulations_objectif s on s.id = (precedent.valeur ->> 'id')::uuid
  cross join lateral (
    select coalesce(sum(v.total), 0) as total,
      coalesce(sum(v.total) filter (
        where v.created_at < ((s.fin_initiale + 1)::timestamp at time zone 'Africa/Douala')
      ), 0) as dans_delai
    from app_private.ventes_simulations vs
    join public.ventes v on v.id = vs.vente_id
    where vs.simulation_id = s.id and s.annulee_le is null
      and v.annulee_le is null and v.created_at <= now()
  ) ca
  cross join lateral (
    select coalesce(
      jsonb_agg(distinct l.devise_achat_snapshot)
        filter (where l.devise_achat_snapshot in ('USD', 'FCFA')),
      '[]'::jsonb
    ) as valeurs
    from public.simulations_objectif_lignes l where l.simulation_id = s.id
  ) devises
  order by precedent.rang;
end
$function$;

create or replace function public.obtenir_groupes_entites(
  p_entite text, p_ids uuid[] default null
)
returns table(id uuid, groupe_id uuid)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or (public.current_employe_role() is distinct from 'PROPRIETAIRE'
      and not app_private.est_administrateur_actif()) then
    return;
  end if;
  if p_entite = 'commandes_vente' then
    return query select t.id, t.groupe_id from public.commandes_vente t
      where t.groupe_id is not null
        and (app_private.est_administrateur_actif() or app_private.groupe_visible(t.groupe_id))
        and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'commandes_fournisseurs' then
    return query select t.id, t.groupe_id from public.commandes_fournisseurs t
      where t.groupe_id is not null
        and (app_private.est_administrateur_actif() or app_private.groupe_visible(t.groupe_id))
        and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'simulations_objectif' then
    return query select t.id, t.groupe_id from public.simulations_objectif t
      where t.groupe_id is not null
        and (app_private.est_administrateur_actif() or app_private.groupe_visible(t.groupe_id))
        and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'employes' then
    return query select t.id, t.groupe_id from public.employes t
      where t.groupe_id is not null
        and (app_private.est_administrateur_actif() or app_private.groupe_visible(t.groupe_id))
        and (p_ids is null or t.id = any(p_ids));
  elsif p_entite = 'tresorerie_mouvements' then
    return query select t.id, t.groupe_id from public.tresorerie_mouvements t
      where t.groupe_id is not null
        and (app_private.est_administrateur_actif() or app_private.groupe_visible(t.groupe_id))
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

create or replace function public.get_simulation_edition(p_simulation_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_result jsonb;
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null or public.current_employe_id() is null
    or (v_role is distinct from 'PROPRIETAIRE'
      and not app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Accès réservé';
  end if;
  select jsonb_build_object(
    'simulation', to_jsonb(s), 'version', s.xmin::text,
    'frequence', coalesce(s.criteres_selection ->> 'frequence', o.frequence_notification),
    'suivre', coalesce((s.criteres_selection ->> 'suivre')::boolean, o.suivre),
    'bon_id', b.id, 'bon_version', b.updated_at, 'bon_fournisseur_id', b.fournisseur_id,
    'bon_payee', b.payee, 'bon_verrouillage_anticipe', b.verrouillage_anticipe,
    'stocks_recus', coalesce((
      select jsonb_object_agg(sl.code, sl.stock)
      from public.simulations_objectif_lignes sl
      where sl.simulation_id = s.id and exists (
        select 1 from public.commandes_fournisseurs_lignes l
        join public.commandes_fournisseurs famille on famille.id = l.commande_id
        where (famille.id = b.id or famille.bon_principal_id = b.id)
          and famille.statut <> 'ANNULEE' and l.code = sl.code and l.qte_recue > 0
      )
    ), '{}'::jsonb)
  ) into v_result
  from public.simulations_objectif s
  left join public.objectifs_ca o on o.id = s.objectif_id
  left join public.commandes_fournisseurs b on b.simulation_id = s.id and b.statut <> 'ANNULEE'
  where s.id = p_simulation_id
    and (app_private.est_administrateur_actif() or app_private.groupe_visible(s.groupe_id));
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  return v_result;
end
$function$;
revoke all on function public.get_simulation_edition(uuid)
  from public, anon, authenticated;
grant execute on function public.get_simulation_edition(uuid) to authenticated;

create function public.enregistrer_simulation_administrateur(
  p_objectif_id uuid, p_montant_cible integer, p_debut date, p_fin date,
  p_cout_achat_total bigint, p_revenu_prevu_total bigint,
  p_quantite_totale integer, p_lignes jsonb, p_criteres jsonb, p_groupe_id uuid,
  p_frequence text, p_suivre boolean
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_objectif_id uuid := p_objectif_id;
  v_simulation_id uuid;
  v_ligne jsonb;
  v_prix_achat integer;
  v_prix_vente integer;
  v_stock integer;
  v_part_cible integer;
  v_quantite integer;
  v_par_semaine numeric(12, 2);
  v_a_commander integer;
begin
  if not app_private.est_administrateur_actif() or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur';
  end if;
  if p_groupe_id is null or not exists (
    select 1 from public.groupes g where g.id = p_groupe_id and g.actif is true
  ) then
    raise exception using errcode = '22023', message = 'Choisissez un groupe actif';
  end if;
  if p_montant_cible is null or p_montant_cible <= 0
    or p_debut is null or p_fin is null or p_fin < p_debut
    or p_cout_achat_total is null or p_cout_achat_total < 0
    or p_revenu_prevu_total is null or p_revenu_prevu_total < 0
    or p_quantite_totale is null or p_quantite_totale < 0
    or p_frequence is null
    or p_frequence not in ('QUOTIDIENNE', 'HEBDOMADAIRE')
    or (p_criteres is not null and jsonb_typeof(p_criteres) is distinct from 'object')
    or jsonb_typeof(p_lignes) is distinct from 'array'
    or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Données de simulation invalides';
  end if;
  if v_objectif_id is null then
    insert into public.objectifs_ca(
      cree_par, montant_cible, debut, fin, frequence_notification, suivre
    ) values (
      v_employe_id, p_montant_cible, p_debut, p_fin, p_frequence, coalesce(p_suivre, true)
    ) returning id into v_objectif_id;
  elsif not exists (
    select 1 from public.objectifs_ca o where o.id = v_objectif_id and o.cree_par = v_employe_id
  ) then
    raise exception using errcode = '42501', message = 'Objectif inaccessible';
  end if;

  insert into public.simulations_objectif(
    cree_par, objectif_id, montant_cible, debut, fin, cout_achat_total,
    revenu_prevu_total, quantite_totale, groupe_id
  ) values (
    v_employe_id, v_objectif_id, p_montant_cible, p_debut, p_fin,
    p_cout_achat_total, p_revenu_prevu_total, p_quantite_totale, p_groupe_id
  ) returning id into v_simulation_id;

  for v_ligne in select value from jsonb_array_elements(p_lignes)
  loop
    v_prix_achat := nullif(v_ligne ->> 'prix_achat', '')::integer;
    v_prix_vente := nullif(v_ligne ->> 'prix_vente', '')::integer;
    v_stock := nullif(v_ligne ->> 'stock', '')::integer;
    v_part_cible := nullif(v_ligne ->> 'part_cible', '')::integer;
    v_quantite := nullif(v_ligne ->> 'quantite', '')::integer;
    v_par_semaine := nullif(v_ligne ->> 'par_semaine', '')::numeric;
    v_a_commander := nullif(v_ligne ->> 'a_commander', '')::integer;
    if nullif(btrim(v_ligne ->> 'code'), '') is null
      or nullif(btrim(v_ligne ->> 'produit'), '') is null
      or v_prix_achat is null or v_prix_achat < 0
      or v_prix_vente is null or v_prix_vente <= 0
      or v_stock is null or v_stock < 0
      or v_part_cible is null or v_part_cible < 0
      or v_quantite is null or v_quantite < 0
      or v_par_semaine is null or v_par_semaine < 0
      or v_a_commander is null or v_a_commander < 0 then
      raise exception using errcode = '22023', message = 'Ligne de simulation invalide';
    end if;
    insert into public.simulations_objectif_lignes(
      simulation_id, article_id, code, produit, image_url, prix_achat,
      prix_vente, stock, part_cible, quantite, par_semaine, a_commander,
      cout_total, revenu_prevu
    ) values (
      v_simulation_id, nullif(v_ligne ->> 'article_id', '')::uuid,
      btrim(v_ligne ->> 'code'), btrim(v_ligne ->> 'produit'),
      nullif(btrim(coalesce(v_ligne ->> 'image_url', '')), ''),
      v_prix_achat, v_prix_vente, v_stock, v_part_cible, v_quantite,
      v_par_semaine, v_a_commander, v_prix_achat::bigint * v_quantite,
      v_prix_vente::bigint * v_quantite
    );
  end loop;
  if p_criteres is not null then
    update public.simulations_objectif set criteres_selection = p_criteres
    where id = v_simulation_id;
  end if;
  update public.simulations_objectif_lignes l
  set devise_achat_snapshot = nullif(item.value ->> 'devise_achat_snapshot', ''),
      prix_achat_usd_snapshot = nullif(item.value ->> 'prix_achat_usd_snapshot', '')::numeric,
      taux_usd_snapshot = nullif(item.value ->> 'taux_usd_snapshot', '')::numeric
  from pg_catalog.jsonb_array_elements(p_lignes) as item(value)
  where l.simulation_id = v_simulation_id and l.code = btrim(item.value ->> 'code');
  return v_simulation_id;
end
$function$;
revoke all on function public.enregistrer_simulation_administrateur(
  uuid, integer, date, date, bigint, bigint, integer, jsonb, jsonb, uuid, text, boolean
) from public, anon, authenticated;
grant execute on function public.enregistrer_simulation_administrateur(
  uuid, integer, date, date, bigint, bigint, integer, jsonb, jsonb, uuid, text, boolean
) to authenticated;

drop policy if exists fournisseurs_manage_owner on public.fournisseurs;
drop policy if exists fournisseurs_manage_administrateur on public.fournisseurs;
create policy fournisseurs_manage_administrateur
  on public.fournisseurs for all to authenticated
  using ((select app_private.est_administrateur_actif()))
  with check ((select app_private.est_administrateur_actif()));

notify pgrst, 'reload schema';
