create policy recus_bons_fournisseurs_suppression on storage.objects
for delete to authenticated
using (
  bucket_id = 'recus-bons-fournisseurs'
  and (select public.current_employe_role()) = 'PROPRIETAIRE'
  and array_length(storage.foldername(name), 1) = 1
  and app_private.bon_pour_recu_existe((storage.foldername(name))[1])
);