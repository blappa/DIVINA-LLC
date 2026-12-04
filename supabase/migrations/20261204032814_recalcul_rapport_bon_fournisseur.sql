alter function public.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  set schema app_private;
alter function app_private.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  rename to modifier_bon_fournisseur_sans_recalcul;
revoke all on function app_private.modifier_bon_fournisseur_sans_recalcul(uuid, timestamptz, jsonb)
  from public, anon, authenticated;

create function public.modifier_bon_fournisseur(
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
  if v_bon.simulation_id is null then
    return;
  end if;

  select * into v_simulation from public.simulations_objectif
  where id = v_bon.simulation_id;
  if exists (
    select 1 from public.simulations_objectif_lignes as l
    where l.simulation_id = v_simulation.id
      and (l.code = any(coalesce(v_codes_anciens, array[]::text[]))
        or exists (select 1 from jsonb_array_elements(p_lignes) as i(value)
          where btrim(i.value ->> 'code') = l.code))
      and l.stock::bigint + l.a_commander > 2147483647
  ) then
    raise exception using errcode = '22003', message = 'Quantité à vendre trop élevée';
  end if;

  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  update public.simulations_objectif_lignes as l
  set quantite = l.stock + l.a_commander,
      par_semaine = (l.stock::numeric + l.a_commander) * 7
        / (v_simulation.fin - v_simulation.debut + 1),
      cout_total = l.prix_achat::bigint * (l.stock::bigint + l.a_commander),
      revenu_prevu = l.prix_vente::bigint * (l.stock::bigint + l.a_commander)
  where l.simulation_id = v_simulation.id
    and (l.code = any(coalesce(v_codes_anciens, array[]::text[]))
      or exists (select 1 from jsonb_array_elements(p_lignes) as i(value)
        where btrim(i.value ->> 'code') = l.code));

  select sum(cout_total), sum(revenu_prevu), sum(quantite)
  into v_cout, v_revenu, v_quantite
  from public.simulations_objectif_lignes where simulation_id = v_simulation.id;
  if v_revenu is null or v_revenu <= 0 or v_revenu > 2147483647
    or v_quantite > 2147483647 then
    raise exception using errcode = '22003',
      message = 'Revenu prévu ou quantité totale trop élevé pour la simulation';
  end if;
  update public.simulations_objectif_lignes
  set part_cible = revenu_prevu::integer
  where simulation_id = v_simulation.id;
  update public.simulations_objectif
  set montant_cible = v_revenu::integer, cout_achat_total = v_cout,
      revenu_prevu_total = v_revenu::bigint, quantite_totale = v_quantite::integer
  where id = v_simulation.id;
  update public.objectifs_ca set montant_cible = v_revenu::integer
  where id = v_simulation.objectif_id;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
end
$function$;
revoke all on function public.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  from public, anon, authenticated;
grant execute on function public.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  to authenticated;