create or replace function app_private.verifier_chevauchement_contrat_immobilier()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if new.archive then return new; end if;
  perform pg_advisory_xact_lock(
    hashtext(new.proprietaire_id::text || ':' || new.locataire_id::text || ':contrat')
  );
  if exists (
    select 1
    from public.immobilier_contrats c
    where c.proprietaire_id = new.proprietaire_id
      and c.locataire_id = new.locataire_id
      and c.archive is false
      and c.id is distinct from new.id
      and (
        (new.date_debut < c.date_fin and new.date_fin > c.date_debut)
        or (new.date_debut = c.date_debut and new.date_fin = c.date_fin)
      )
  ) then
    raise exception using errcode = '23P01',
      message = 'Les dates du nouveau contrat chevauchent un contrat déjà enregistré.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_chevauchement_contrat_immobilier()
  from public, anon, authenticated;
drop trigger if exists immobilier_contrat_chevauchement_biu
  on public.immobilier_contrats;
create trigger immobilier_contrat_chevauchement_biu
before insert or update of proprietaire_id, locataire_id, date_debut, date_fin, archive
on public.immobilier_contrats
for each row execute function app_private.verifier_chevauchement_contrat_immobilier();

create or replace function app_private.verifier_chevauchement_facture_contrat()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
begin
  if not new.type_contrat or new.archive then return new; end if;
  if new.periode_debut is null or new.periode_fin is null then
    raise exception using errcode = '22023',
      message = 'Les dates de période sont obligatoires pour une facture de contrat.';
  end if;
  perform pg_advisory_xact_lock(
    hashtext(new.proprietaire_id::text || ':' || new.locataire_id::text || ':facture-contrat')
  );
  if exists (
    select 1
    from public.immobilier_factures f
    where f.proprietaire_id = new.proprietaire_id
      and f.locataire_id = new.locataire_id
      and f.type_contrat is true
      and f.archive is false
      and f.id is distinct from new.id
      and new.periode_debut <= f.periode_fin
      and new.periode_fin >= f.periode_debut
  ) then
    raise exception using errcode = '23P01',
      message = 'La période de cette facture chevauche une autre facture de contrat.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_chevauchement_facture_contrat()
  from public, anon, authenticated;
drop trigger if exists immobilier_facture_contrat_chevauchement_biu
  on public.immobilier_factures;
create trigger immobilier_facture_contrat_chevauchement_biu
before insert or update of proprietaire_id, locataire_id, periode_debut,
  periode_fin, type_contrat, archive
on public.immobilier_factures
for each row execute function app_private.verifier_chevauchement_facture_contrat();

