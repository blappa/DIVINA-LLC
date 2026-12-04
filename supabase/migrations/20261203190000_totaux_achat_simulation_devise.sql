-- Les totaux d'achat d'une simulation sont donnés dans la devise du fournisseur.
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
    'cout_achat_usd', achat.usd,
    'cout_achat_fcfa', achat.fcfa,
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
  cross join lateral (
    select
      coalesce(sum(l.quantite * l.prix_achat_usd_snapshot) filter (
        where l.devise_achat_snapshot = 'USD' and l.prix_achat_usd_snapshot is not null
      ), 0) as usd,
      coalesce(sum(l.quantite::bigint * l.prix_achat) filter (
        where not (l.devise_achat_snapshot = 'USD' and l.prix_achat_usd_snapshot is not null)
      ), 0) as fcfa
    from public.simulations_objectif_lignes as l
    where l.simulation_id = s.id
  ) as achat
  order by s.created_at desc;
end
$function$;
