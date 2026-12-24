create table app_private.dashboard_ventes_groupes (
  vente_id uuid primary key references public.ventes(id) on delete cascade,
  groupe_id uuid references public.groupes(id) on delete restrict
);
create index dashboard_ventes_groupes_groupe_idx
  on app_private.dashboard_ventes_groupes (groupe_id, vente_id);
revoke all on app_private.dashboard_ventes_groupes from public, anon, authenticated;

create table app_private.dashboard_depenses_groupes (
  depense_id uuid primary key references public.depenses(id) on delete cascade,
  groupe_id uuid references public.groupes(id) on delete restrict
);
create index dashboard_depenses_groupes_groupe_idx
  on app_private.dashboard_depenses_groupes (groupe_id, depense_id);
revoke all on app_private.dashboard_depenses_groupes from public, anon, authenticated;

create function app_private.enregistrer_groupe_dashboard()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_table_name = 'ventes' then
    insert into app_private.dashboard_ventes_groupes (vente_id, groupe_id)
    select new.id,
      case
        when new.commande_vente_id is null then vg.groupe_id
        when c.groupe_id is not null
          and (vg.groupe_id is null or vg.groupe_id = c.groupe_id)
          then c.groupe_id
      end
    from (select 1) x
    left join app_private.ventes_groupes_simulation vg on vg.vente_id = new.id
    left join public.commandes_vente c on c.id = new.commande_vente_id;
  else
    insert into app_private.dashboard_depenses_groupes (depense_id, groupe_id)
    select new.id, e.groupe_id
    from (select 1) x
    left join public.employes e on e.id = new.cree_par;
  end if;
  return new;
end
$function$;
revoke all on function app_private.enregistrer_groupe_dashboard()
  from public, anon, authenticated;

create trigger zz_enregistrer_groupe_dashboard
after insert on public.ventes
for each row execute function app_private.enregistrer_groupe_dashboard();
create trigger enregistrer_groupe_dashboard
after insert on public.depenses
for each row execute function app_private.enregistrer_groupe_dashboard();

do $historique$
declare
  v_groupe_a uuid;
begin
  if exists (select 1 from public.depenses)
    or exists (
      select 1 from public.ventes v
      left join app_private.ventes_groupes_simulation vg on vg.vente_id = v.id
      where v.commande_vente_id is null and vg.groupe_id is null
    ) then
    select id into strict v_groupe_a from public.groupes where label = 'A';
  end if;

  insert into app_private.dashboard_ventes_groupes (vente_id, groupe_id)
  select v.id,
    case
      when v.commande_vente_id is null then coalesce(vg.groupe_id, v_groupe_a)
      when c.groupe_id is not null
        and (vg.groupe_id is null or vg.groupe_id = c.groupe_id)
        then c.groupe_id
    end
  from public.ventes v
  left join app_private.ventes_groupes_simulation vg on vg.vente_id = v.id
  left join public.commandes_vente c on c.id = v.commande_vente_id
  on conflict (vente_id) do nothing;

  insert into app_private.dashboard_depenses_groupes (depense_id, groupe_id)
  select d.id, v_groupe_a from public.depenses d
  on conflict (depense_id) do nothing;
end
$historique$;

create or replace function public.dashboard_gestionnaire_groupe()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
  v_jour date := (now() at time zone 'Africa/Douala')::date;
  v_debut timestamptz;
  v_fin timestamptz;
  v_ventes jsonb;
  v_depenses jsonb;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Authentification requise';
  end if;
  select e.groupe_id into v_groupe
  from public.employes e
  where e.auth_user_id = auth.uid()
    and e.role = 'GESTIONNAIRE'
    and e.actif;
  if not found then
    raise exception using errcode = '42501', message = 'Gestionnaire actif requis';
  end if;
  if v_groupe is null then
    raise exception using errcode = '42501',
      message = 'Aucun groupe attribué à ce gestionnaire';
  end if;
  v_debut := v_jour::timestamp at time zone 'Africa/Douala';
  v_fin := (v_jour + 1)::timestamp at time zone 'Africa/Douala';

  select coalesce(jsonb_agg(jsonb_build_object(
    'vendeuse', coalesce(v.vendeuse, ''),
    'total', coalesce(v.total, 0)
  )), '[]'::jsonb)
  into v_ventes
  from public.ventes v
  join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
  where vg.groupe_id = v_groupe
    and v.created_at >= v_debut and v.created_at < v_fin
    and v.annulee_le is null;

  select coalesce(jsonb_agg(jsonb_build_object(
    'montant', coalesce(d.montant, 0)
  )), '[]'::jsonb)
  into v_depenses
  from public.depenses d
  join app_private.dashboard_depenses_groupes dg on dg.depense_id = d.id
  where dg.groupe_id = v_groupe
    and d.date_depense = v_jour
    and d.statut_validation = 'VALIDEE';

  return jsonb_build_object('ventes', v_ventes, 'depenses', v_depenses);
end
$function$;

revoke all on function public.dashboard_gestionnaire_groupe()
  from public, anon, authenticated;
grant execute on function public.dashboard_gestionnaire_groupe() to authenticated;

create or replace function app_private.exiger_groupe_gestionnaire()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.role = 'GESTIONNAIRE' and new.groupe_id is null then
    raise exception using errcode = '23514',
      message = 'Un groupe est obligatoire pour un gestionnaire';
  end if;
  return new;
end
$function$;

revoke all on function app_private.exiger_groupe_gestionnaire()
  from public, anon, authenticated;
create trigger exiger_groupe_gestionnaire
before insert or update of role, groupe_id on public.employes
for each row execute function app_private.exiger_groupe_gestionnaire();

create or replace function public.modifier_employe_et_groupe(
  p_employe_id uuid,
  p_prenom text,
  p_nom text,
  p_role text,
  p_actif boolean,
  p_date_entree date,
  p_groupe_id uuid
)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;

  if p_groupe_id is not null then
    perform public.definir_groupe_employe(p_employe_id, p_groupe_id);
  end if;

  update public.employes
  set prenom = p_prenom,
      nom = p_nom,
      role = p_role,
      actif = p_actif,
      date_entree = p_date_entree
  where id = p_employe_id;
  if not found then
    raise exception using errcode = '42501',
      message = 'Profil introuvable ou modification non autorisée';
  end if;

  if p_groupe_id is null then
    perform public.definir_groupe_employe(p_employe_id, null);
  end if;
end
$function$;

revoke all on function public.modifier_employe_et_groupe(uuid, text, text, text, boolean, date, uuid)
  from public, anon, authenticated;
grant execute on function public.modifier_employe_et_groupe(uuid, text, text, text, boolean, date, uuid)
  to authenticated;

create or replace function public.get_commandes_ventes_jour(
  p_debut timestamptz, p_fin timestamptz
)
returns table(
  id uuid, reference text, cree_par uuid, client text, client_telephone text,
  adresse_livraison text, statut text, paiement text, paiement_confirme boolean,
  total integer, montant_marchandise integer, frais_livraison integer,
  motif_retour text, cree_le timestamptz, prise_en_charge_le timestamptz,
  livree_le timestamptz, annulee_le timestamptz, livreur_id uuid,
  livraison_statut text
)
language sql stable security definer set search_path = ''
as $function$
  select v.id, v.reference, v.cree_par, v.client,
    case when public.current_employe_role() in ('PROPRIETAIRE', 'LIVREUR')
      or (public.current_employe_role() = 'GESTIONNAIRE'
        and c.contact_gestionnaire_autorise) then v.client_telephone end,
    v.adresse_livraison, v.statut, v.paiement, v.paiement_confirme,
    v.total, v.montant_marchandise, v.frais_livraison, v.motif_retour,
    v.cree_le, v.prise_en_charge_le, v.livree_le, v.annulee_le,
    v.livreur_id, v.livraison_statut
  from app_private.get_commandes_ventes_jour(p_debut, p_fin) v
  join public.commandes_vente c on c.id = v.id
  where public.current_employe_role() <> 'GESTIONNAIRE'
    or (app_private.mon_groupe() is not null
        and c.groupe_id = app_private.mon_groupe())
$function$;

notify pgrst, 'reload schema';