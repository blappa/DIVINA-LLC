alter table public.simulations_objectif_lignes
  add column fournisseur_id_snapshot uuid,
  add column fournisseur_nom_snapshot text;

create function public.fournisseurs_articles_simulation()
returns table (code text, fournisseur_id uuid, fournisseur_nom text)
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
    select a.code, f.id, f.nom
    from public.articles as a
    left join public.fournisseurs as f on f.id = a.fournisseur_id
    where a.actif is true;
end
$function$;

revoke all on function public.fournisseurs_articles_simulation()
  from public, anon, authenticated;
grant execute on function public.fournisseurs_articles_simulation()
  to authenticated;

alter function public.enregistrer_simulation_objectif(
  uuid, integer, date, date, bigint, bigint, integer, jsonb
) rename to enregistrer_simulation_objectif_sans_fournisseur;
revoke all on function public.enregistrer_simulation_objectif_sans_fournisseur(
  uuid, integer, date, date, bigint, bigint, integer, jsonb
) from public, anon, authenticated;

create function public.enregistrer_simulation_objectif(
  p_objectif_id uuid, p_montant_cible integer, p_debut date, p_fin date,
  p_cout_achat_total bigint, p_revenu_prevu_total bigint,
  p_quantite_totale integer, p_lignes jsonb
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_id uuid;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  v_id := public.enregistrer_simulation_objectif_sans_fournisseur(
    p_objectif_id, p_montant_cible, p_debut, p_fin, p_cout_achat_total,
    p_revenu_prevu_total, p_quantite_totale, p_lignes
  );
  update public.simulations_objectif_lignes as l
  set fournisseur_id_snapshot = case
        when item.value ? 'fournisseur_nom_snapshot'
          then nullif(item.value ->> 'fournisseur_id_snapshot', '')::uuid
        else a.fournisseur_id end,
      fournisseur_nom_snapshot = case
        when item.value ? 'fournisseur_nom_snapshot'
          then nullif(btrim(item.value ->> 'fournisseur_nom_snapshot'), '')
        else f.nom end
  from pg_catalog.jsonb_array_elements(p_lignes) as item(value)
  left join public.articles as a on a.code = btrim(item.value ->> 'code')
  left join public.fournisseurs as f on f.id = a.fournisseur_id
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