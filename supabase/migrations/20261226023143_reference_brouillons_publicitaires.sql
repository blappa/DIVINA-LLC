create function app_private.reference_brouillon_publicitaire()
returns trigger
language plpgsql
set search_path = ''
as $function$
declare
  v_telephone text := regexp_replace(coalesce(new.telephone, ''), '[^0-9]', '', 'g');
  v_base text;
  v_suffixe integer := 1;
begin
  if v_telephone = '' then
    raise exception using errcode = '22023', message = 'Téléphone client requis.';
  end if;

  v_base := v_telephone || '-' ||
    to_char(new.cree_le at time zone 'Africa/Douala', 'DDMMYYYY-HH24MI');
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended('reference-brouillon:' || v_base, 0)
  );
  new.reference := v_base;
  while exists (
    select 1 from app_private.demandes_publicitaires d
    where d.reference = new.reference
  ) loop
    v_suffixe := v_suffixe + 1;
    new.reference := v_base || '-' || v_suffixe::text;
  end loop;
  return new;
end
$function$;

revoke all on function app_private.reference_brouillon_publicitaire()
  from public, anon, authenticated;

create trigger reference_brouillon_publicitaire
before insert on app_private.demandes_publicitaires
for each row execute function app_private.reference_brouillon_publicitaire();