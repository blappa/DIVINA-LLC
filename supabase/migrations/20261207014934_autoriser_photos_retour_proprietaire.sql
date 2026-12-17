create policy divina_images_retours_proprietaire_insert
on storage.objects
for insert
to authenticated
with check (
  bucket_id = 'divina-images'
  and (storage.foldername(name))[1] = 'retours'
  and public.current_employe_role() = 'PROPRIETAIRE'
  and exists (
    select 1
    from public.commandes_vente c
    join public.commandes_vente_lignes l on l.commande_id = c.id
    where c.id::text = (storage.foldername(name))[2]
      and l.id::text = (storage.foldername(name))[3]
      and c.statut = 'LIVREE'
  )
);