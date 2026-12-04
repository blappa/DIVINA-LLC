alter table public.brouillons_vente
  add column suppression_en_cours boolean not null default false;

create function app_private.proteger_brouillon_en_suppression()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if old.suppression_en_cours then
    raise exception using errcode = '55000',
      message = 'La suppression de ce brouillon est en cours';
  end if;
  return new;
end
$function$;

create trigger proteger_brouillon_en_suppression
before update on public.brouillons_vente
for each row execute function app_private.proteger_brouillon_en_suppression();

create function public.peut_televerser_photo_brouillon(p_dossier text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_brouillon public.brouillons_vente%rowtype;
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
begin
  if v_employe is null or v_role is null then return false; end if;
  select * into v_brouillon from public.brouillons_vente
  where id::text = p_dossier
    and (v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
      or (v_role = 'VENDEUR' and cree_par = v_employe))
  for share;
  return v_brouillon.id is not null
    and v_brouillon.commande_id is null
    and not v_brouillon.suppression_en_cours;
end
$function$;

revoke all on function public.peut_televerser_photo_brouillon(text)
  from public, anon, authenticated;
grant execute on function public.peut_televerser_photo_brouillon(text)
  to authenticated;

drop policy brouillons_vente_photos_ajout on storage.objects;
create policy brouillons_vente_photos_ajout on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'brouillons-vente'
    and name ~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,100}[.]jpg$'
    and public.peut_televerser_photo_brouillon(
      (storage.foldername(storage.objects.name))[1]
    )
  );

create policy brouillons_vente_photos_suppression on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'brouillons-vente'
    and exists (
      select 1 from public.brouillons_vente as b
      where b.id::text = (storage.foldername(storage.objects.name))[1]
        and b.commande_id is null
        and b.suppression_en_cours
        and (
          (select public.current_employe_role()) = 'PROPRIETAIRE'
          or ((select public.current_employe_role()) = 'GESTIONNAIRE'
              and b.role_creation <> 'PROPRIETAIRE')
          or ((select public.current_employe_role()) = 'VENDEUR'
              and b.cree_par = (select public.current_employe_id()))
        )
    )
  );

create function public.supprimer_brouillon_vente(
  p_id uuid, p_version integer, p_finaliser boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_brouillon public.brouillons_vente%rowtype;
begin
  if v_employe is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_brouillon from public.brouillons_vente
  where id = p_id for update;
  if v_brouillon.id is null
    or (v_role = 'VENDEUR' and v_brouillon.cree_par <> v_employe)
    or (v_role = 'GESTIONNAIRE' and v_brouillon.role_creation = 'PROPRIETAIRE') then
    raise exception using errcode = '42501', message = 'Suppression non autorisée';
  end if;
  if v_brouillon.commande_id is not null then
    raise exception using errcode = '55000', message = 'Ce brouillon a déjà été soumis';
  end if;
  if p_version is distinct from v_brouillon.version then
    raise exception using errcode = '40001',
      message = 'Le brouillon a été modifié. Actualisez-le avant de le supprimer';
  end if;
  if p_finaliser is null then
    raise exception using errcode = '22023', message = 'Étape de suppression invalide';
  end if;
  if not p_finaliser then
    if not v_brouillon.suppression_en_cours then
      update public.brouillons_vente set suppression_en_cours = true where id = p_id;
    end if;
  else
    if not v_brouillon.suppression_en_cours then
      raise exception using errcode = '55000', message = 'Suppression non démarrée';
    end if;
    if exists (
      select 1 from storage.objects
      where bucket_id = 'brouillons-vente'
        and split_part(name, '/', 1) = p_id::text
    ) then
      raise exception using errcode = '55000',
        message = 'Les photos du brouillon doivent être supprimées avant de terminer';
    end if;
    delete from public.brouillons_vente where id = p_id;
  end if;
end
$function$;

revoke all on function public.supprimer_brouillon_vente(uuid, integer, boolean)
  from public, anon, authenticated;
grant execute on function public.supprimer_brouillon_vente(uuid, integer, boolean)
  to authenticated;