create function public.actualiser_prix_articles_usd(
  p_taux numeric,
  p_coefficient numeric
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_modifies integer;
  v_sans_usd integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_taux is null or p_taux <= 0 or p_taux > 1000000000
    or p_taux <> round(p_taux, 6) then
    raise exception using errcode = '22023', message = 'Taux de change invalide';
  end if;
  if p_coefficient is null or p_coefficient <= 0
    or p_coefficient > 1000000
    or p_coefficient <> round(p_coefficient, 6) then
    raise exception using errcode = '22023', message = 'Coefficient invalide';
  end if;

  perform 1 from public.articles where actif is true order by id for update;
  if exists (
    select 1 from public.articles
    where actif is true and prix_achat_usd is not null
      and (
        round(prix_achat_usd * p_taux) > 2147483647
        or round(round(prix_achat_usd * p_taux) * p_coefficient) > 2147483647
      )
  ) then
    raise exception using errcode = '22003', message = 'Un prix converti est trop élevé';
  end if;

  update public.articles
  set prix_achat = round(prix_achat_usd * p_taux)::integer,
      prix_vente = round(round(prix_achat_usd * p_taux) * p_coefficient)::integer,
      updated_at = now()
  where actif is true and prix_achat_usd is not null;
  get diagnostics v_modifies = row_count;
  select count(*) into v_sans_usd from public.articles
  where actif is true and prix_achat_usd is null;
  perform public.definir_taux_change_usd(p_taux);
  return jsonb_build_object('modifies', v_modifies, 'sans_usd', v_sans_usd);
end
$function$;
revoke all on function public.actualiser_prix_articles_usd(numeric, numeric)
  from public, anon, authenticated;
grant execute on function public.actualiser_prix_articles_usd(numeric, numeric)
  to authenticated;

alter table public.simulations_objectif
  add column numero bigint generated always as identity;
alter table public.simulations_objectif
  add constraint simulations_objectif_numero_unique unique (numero);
alter table public.commandes_fournisseurs
  add column simulation_id uuid references public.simulations_objectif(id)
    on delete restrict;
create index commandes_fournisseurs_simulation_idx
  on public.commandes_fournisseurs (simulation_id)
  where simulation_id is not null;

create function public.creer_bon_fournisseur_simulation(
  p_fournisseur_id uuid,
  p_date_prevue date,
  p_lignes jsonb,
  p_taux_attendu numeric,
  p_simulation_id uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_result jsonb;
  v_verrouille boolean;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select bon_commande_cree into v_verrouille
  from public.simulations_objectif
  where id = p_simulation_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  if v_verrouille then
    raise exception using errcode = '55000', message = 'Simulation déjà verrouillée';
  end if;
  v_result := public.creer_bon_fournisseur_devise(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  update public.commandes_fournisseurs
  set simulation_id = p_simulation_id
  where id = (v_result ->> 'id')::uuid;
  perform public.marquer_simulation_bon_cree(p_simulation_id);
  return v_result;
end
$function$;
revoke all on function public.creer_bon_fournisseur_simulation(uuid, date, jsonb, numeric, uuid)
  from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_simulation(uuid, date, jsonb, numeric, uuid)
  to authenticated;

create or replace function public.get_bons_fournisseurs_devise()
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(b) || jsonb_build_object(
    'devise', c.devise,
    'taux_usd', case when public.current_employe_role() = 'PROPRIETAIRE' then c.taux_usd end,
    'total_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then coalesce(c.total_devise, c.total) end,
    'simulation_id', case when public.current_employe_role() = 'PROPRIETAIRE' then c.simulation_id end,
    'simulation_numero', s.numero,
    'issue_de_simulation', c.simulation_id is not null)
  from public.get_commandes_fournisseurs() as b
  join public.commandes_fournisseurs as c on c.id = b.id
  left join public.simulations_objectif as s on s.id = c.simulation_id
  order by c.created_at desc
$function$;

alter table public.simulations_objectif_lignes
  add column devise_achat_snapshot text
    check (devise_achat_snapshot in ('FCFA', 'USD')),
  add column prix_achat_usd_snapshot numeric(18, 6)
    check (prix_achat_usd_snapshot >= 0),
  add column taux_usd_snapshot numeric(16, 6)
    check (taux_usd_snapshot > 0);

create function public.fournisseurs_articles_simulation_devise()
returns table (code text, fournisseur_id uuid, fournisseur_nom text, localisation text)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
    select a.code, f.id, f.nom, f.localisation
    from public.articles as a
    left join public.fournisseurs as f on f.id = a.fournisseur_id
    where a.actif is true;
end
$function$;
revoke all on function public.fournisseurs_articles_simulation_devise()
  from public, anon, authenticated;
grant execute on function public.fournisseurs_articles_simulation_devise()
  to authenticated;

alter function public.enregistrer_simulation_objectif(
  uuid, integer, date, date, bigint, bigint, integer, jsonb
) set schema app_private;
revoke all on function app_private.enregistrer_simulation_objectif(
  uuid, integer, date, date, bigint, bigint, integer, jsonb
) from public, anon, authenticated;

create function public.enregistrer_simulation_objectif(
  p_objectif_id uuid, p_montant_cible integer, p_debut date, p_fin date,
  p_cout_achat_total bigint, p_revenu_prevu_total bigint,
  p_quantite_totale integer, p_lignes jsonb
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_id uuid;
begin
  v_id := app_private.enregistrer_simulation_objectif(
    p_objectif_id, p_montant_cible, p_debut, p_fin,
    p_cout_achat_total, p_revenu_prevu_total, p_quantite_totale, p_lignes
  );
  update public.simulations_objectif_lignes as l
  set devise_achat_snapshot = nullif(item.value ->> 'devise_achat_snapshot', ''),
      prix_achat_usd_snapshot = nullif(item.value ->> 'prix_achat_usd_snapshot', '')::numeric,
      taux_usd_snapshot = nullif(item.value ->> 'taux_usd_snapshot', '')::numeric
  from pg_catalog.jsonb_array_elements(p_lignes) as item(value)
  where l.simulation_id = v_id and l.code = btrim(item.value ->> 'code');
  return v_id;
end
$function$;
revoke all on function public.enregistrer_simulation_objectif(
  uuid, integer, date, date, bigint, bigint, integer, jsonb
) from public, anon, authenticated;
grant execute on function public.enregistrer_simulation_objectif(
  uuid, integer, date, date, bigint, bigint, integer, jsonb
) to authenticated;

alter function public.mettre_a_jour_simulation_objectif(uuid, jsonb)
  set schema app_private;
revoke all on function app_private.mettre_a_jour_simulation_objectif(uuid, jsonb)
  from public, anon, authenticated;
create function public.mettre_a_jour_simulation_objectif(
  p_simulation_id uuid, p_lignes jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare v_result jsonb;
begin
  v_result := app_private.mettre_a_jour_simulation_objectif(p_simulation_id, p_lignes);
  update public.simulations_objectif_lignes as l
  set prix_achat_usd_snapshot = case
        when item.value ? 'prix_achat_usd_snapshot'
        then nullif(item.value ->> 'prix_achat_usd_snapshot', '')::numeric
        else l.prix_achat_usd_snapshot end
  from pg_catalog.jsonb_array_elements(p_lignes) as item(value)
  where l.simulation_id = p_simulation_id and l.code = btrim(item.value ->> 'code');
  return v_result;
end
$function$;
revoke all on function public.mettre_a_jour_simulation_objectif(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.mettre_a_jour_simulation_objectif(uuid, jsonb)
  to authenticated;