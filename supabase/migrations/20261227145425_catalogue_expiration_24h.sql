-- Existing active links used a 48-hour inactivity period. Preserve their
-- recorded last activity while shortening the period to 24 hours.
update public.catalogue_liens_editeurs
set expires_at = expires_at - interval '24 hours'
where revoked_at is null and expires_at > now();

alter table public.catalogue_liens_editeurs
  alter column expires_at set default (now() + interval '24 hours');
