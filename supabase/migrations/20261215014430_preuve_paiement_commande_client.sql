insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values (
  'preuves-paiement-commandes', 'preuves-paiement-commandes', false, 6291456,
  array['application/pdf', 'image/jpeg', 'image/png']
);

create policy preuves_paiement_commandes_lecture on storage.objects
for select to authenticated
using (
  bucket_id = 'preuves-paiement-commandes'
  and (select auth.uid()) is not null
  and array_length(storage.foldername(name), 1) = 1
  and exists (
    select 1 from public.commandes_vente c
    where c.id::text = (storage.foldername(name))[1]
  )
);

create policy preuves_paiement_commandes_ajout on storage.objects
for insert to authenticated
with check (
  bucket_id = 'preuves-paiement-commandes'
  and (select auth.uid()) is not null
  and (select public.current_employe_role()) in
    ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
  and array_length(storage.foldername(name), 1) = 1
  and storage.filename(name) = 'preuve'
  and exists (
    select 1 from public.commandes_vente c
    where c.id::text = (storage.foldername(name))[1]
  )
);

create policy preuves_paiement_commandes_modification on storage.objects
for update to authenticated
using (
  bucket_id = 'preuves-paiement-commandes'
  and (select auth.uid()) is not null
  and (select public.current_employe_role()) = 'PROPRIETAIRE'
  and array_length(storage.foldername(name), 1) = 1
  and storage.filename(name) = 'preuve'
  and exists (
    select 1 from public.commandes_vente c
    where c.id::text = (storage.foldername(name))[1]
  )
)
with check (
  bucket_id = 'preuves-paiement-commandes'
  and (select auth.uid()) is not null
  and (select public.current_employe_role()) = 'PROPRIETAIRE'
  and array_length(storage.foldername(name), 1) = 1
  and storage.filename(name) = 'preuve'
  and exists (
    select 1 from public.commandes_vente c
    where c.id::text = (storage.foldername(name))[1]
  )
);

create policy preuves_paiement_commandes_suppression on storage.objects
for delete to authenticated
using (
  bucket_id = 'preuves-paiement-commandes'
  and (select auth.uid()) is not null
  and (select public.current_employe_role()) = 'PROPRIETAIRE'
  and array_length(storage.foldername(name), 1) = 1
  and storage.filename(name) = 'preuve'
  and exists (
    select 1 from public.commandes_vente c
    where c.id::text = (storage.foldername(name))[1]
  )
);

create function public.commandes_avec_preuve_paiement()
returns table (commande_id uuid)
language sql stable security invoker set search_path = ''
as $function$
  select distinct c.id
  from storage.objects o
  join public.commandes_vente c
    on c.id::text = (storage.foldername(o.name))[1]
  where o.bucket_id = 'preuves-paiement-commandes'
$function$;

revoke all on function public.commandes_avec_preuve_paiement()
  from public, anon, authenticated;
grant execute on function public.commandes_avec_preuve_paiement()
  to authenticated;

notify pgrst, 'reload schema';