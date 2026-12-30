-- Allow one contract to hand over to the next on the same calendar date.
create or replace function app_private.verifier_contrat_sans_chevauchement()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if new.archive is true or new.logement_id is null
    or new.date_debut is null or new.date_fin is null then
    return new;
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('immobilier/contrat/logement:' || new.logement_id::text, 0)
  );
  if exists (
    select 1 from public.immobilier_contrats c
    where c.logement_id = new.logement_id and c.archive is false
      and c.id is distinct from new.id
      and daterange(c.date_debut, c.date_fin, '[]')
        && daterange(new.date_debut, new.date_fin, '[]')
      and c.date_fin is distinct from new.date_debut
      and new.date_fin is distinct from c.date_debut
  ) then
    raise exception using errcode = '23P01',
      message = 'Un contrat existe déjà dans ce logement pour cette période.';
  end if;
  return new;
end
$function$;

revoke all on function app_private.verifier_contrat_sans_chevauchement()
  from public, anon, authenticated;
