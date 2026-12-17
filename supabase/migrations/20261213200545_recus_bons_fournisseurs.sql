insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values (
  'recus-bons-fournisseurs', 'recus-bons-fournisseurs', false, 6291456,
  array['application/pdf', 'image/jpeg', 'image/png']
);

create function app_private.bon_pour_recu_existe(p_id text)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select auth.uid() is not null
    and public.current_employe_role() = 'PROPRIETAIRE'
    and exists (
      select 1 from public.commandes_fournisseurs c
      where c.id::text = p_id and c.supprime_le is null
    );
$function$;
revoke all on function app_private.bon_pour_recu_existe(text) from public, anon, authenticated;
grant execute on function app_private.bon_pour_recu_existe(text) to authenticated;

create policy recus_bons_fournisseurs_lecture on storage.objects
for select to authenticated
using (
  bucket_id = 'recus-bons-fournisseurs'
  and (select public.current_employe_role()) = 'PROPRIETAIRE'
);

create policy recus_bons_fournisseurs_ajout on storage.objects
for insert to authenticated
with check (
  bucket_id = 'recus-bons-fournisseurs'
  and (select public.current_employe_role()) = 'PROPRIETAIRE'
  and array_length(storage.foldername(name), 1) = 1
  and app_private.bon_pour_recu_existe((storage.foldername(name))[1])
);