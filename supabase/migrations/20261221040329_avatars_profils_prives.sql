insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'avatars-profils', 'avatars-profils', false, 6291456,
  array['image/jpeg']
);

create policy avatars_profils_lecture on storage.objects
for select to authenticated
using (
  bucket_id = 'avatars-profils'
  and exists (
    select 1 from public.employes e
    where e.auth_user_id = (select auth.uid()) and e.actif is true
  )
  and (
    name = (select public.current_employe_id())::text || '/avatar.jpg'
    or (select public.current_employe_role()) = 'PROPRIETAIRE'
  )
);

create policy avatars_profils_ajout on storage.objects
for insert to authenticated
with check (
  bucket_id = 'avatars-profils'
  and name = (select public.current_employe_id())::text || '/avatar.jpg'
  and exists (
    select 1 from public.employes e
    where e.auth_user_id = (select auth.uid()) and e.actif is true
  )
);

create policy avatars_profils_modification on storage.objects
for update to authenticated
using (
  bucket_id = 'avatars-profils'
  and name = (select public.current_employe_id())::text || '/avatar.jpg'
  and exists (
    select 1 from public.employes e
    where e.auth_user_id = (select auth.uid()) and e.actif is true
  )
)
with check (
  bucket_id = 'avatars-profils'
  and name = (select public.current_employe_id())::text || '/avatar.jpg'
  and exists (
    select 1 from public.employes e
    where e.auth_user_id = (select auth.uid()) and e.actif is true
  )
);;
