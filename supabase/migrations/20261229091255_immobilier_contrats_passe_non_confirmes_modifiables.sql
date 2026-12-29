create or replace function app_private.verrouiller_contrat_termine_ou_expire()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Douala')::date;
begin
  if old.confirme_par_proprietaire is true
    and (old.statut in ('TERMINE','RESILIE','RUPTURE') or old.date_fin < v_today)
    and (
      new.logement_id is distinct from old.logement_id
      or new.date_debut is distinct from old.date_debut
      or new.date_fin is distinct from old.date_fin
      or new.loyer_mensuel is distinct from old.loyer_mensuel
      or new.montant_caution is distinct from old.montant_caution
      or new.frequence is distinct from old.frequence
      or new.index_eau is distinct from old.index_eau
      or new.index_electricite is distinct from old.index_electricite
      or new.confirme_par_proprietaire is distinct from old.confirme_par_proprietaire
      or new.confirme_le is distinct from old.confirme_le
      or new.confirme_par is distinct from old.confirme_par
      or new.archive is distinct from old.archive
    ) then
    raise exception using errcode = '55000',
      message = 'Un contrat terminé, expiré ou rompu est verrouillé et ne peut plus être modifié.';
  end if;
  return new;
end
$function$;

revoke all on function app_private.verrouiller_contrat_termine_ou_expire()
  from public, anon, authenticated;
