drop policy preuves_paiement_commandes_modification on storage.objects;
drop policy preuves_paiement_commandes_ajout on storage.objects;

create policy documents_commandes_ajout on storage.objects
for insert to authenticated
with check (
  bucket_id = 'preuves-paiement-commandes'
  and (select auth.uid()) is not null
  and (select public.current_employe_role()) in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
  and array_length(storage.foldername(name), 1) = 1
  and storage.filename(name) = 'preuve'
  and coalesce(user_metadata ->> 'type_document', 'paiement')
    in ('paiement', 'facture', 'livraison', 'devis', 'autre')
  and exists (
    select 1 from public.commandes_vente c
    where c.id::text = (storage.foldername(name))[1]
  )
);

create function public.document_associe_commande(p_commande_id uuid)
returns table (type_document text)
language sql stable security invoker set search_path = ''
as $function$
  select coalesce(o.user_metadata ->> 'type_document', 'paiement')
  from storage.objects o
  where o.bucket_id = 'preuves-paiement-commandes'
    and o.name = p_commande_id::text || '/preuve'
$function$;
revoke all on function public.document_associe_commande(uuid) from public, anon, authenticated;
grant execute on function public.document_associe_commande(uuid) to authenticated;

notify pgrst, 'reload schema';
