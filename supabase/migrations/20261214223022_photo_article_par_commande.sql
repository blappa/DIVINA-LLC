alter table public.commandes_fournisseurs_lignes
  add column photo_commande_url text;

create function app_private.verifier_photo_ligne_commande(
  p_chemin text, p_code text, p_brouillon uuid default null
)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    or p_chemin is null or btrim(p_chemin) = ''
    or not (
      exists (
        select 1 from public.articles a
        where a.code = p_code
          and (a.image_url = p_chemin or exists (
            select 1 from public.photos_articles p
            where p.article_id = a.id and p.chemin = p_chemin
          ))
      )
      or exists (
        select 1 from public.brouillons_vente b,
          jsonb_array_elements(b.donnees -> 'lignes') l
        where (p_brouillon is null or b.id = p_brouillon)
          and b.commande_id is null
          and (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
            or b.cree_par = public.current_employe_id())
          and l ->> 'code' = p_code
          and l ->> 'photo_commande' = p_chemin
      )
    ) then
    raise exception using errcode = '22023', message = 'Photo de commande inaccessible ou introuvable';
  end if;
end
$function$;
revoke all on function app_private.verifier_photo_ligne_commande(text, text, uuid)
  from public, anon, authenticated;

alter function app_private.verifier_photos_brouillon(uuid, jsonb)
  rename to verifier_photos_brouillon_avant_photo_ligne;
create function app_private.verifier_photos_brouillon(p_id uuid, p_donnees jsonb)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_ligne jsonb;
begin
  perform app_private.verifier_photos_brouillon_avant_photo_ligne(p_id, p_donnees);
  for v_ligne in select value from jsonb_array_elements(p_donnees -> 'lignes')
  loop
    if v_ligne ? 'photo_commande' then
      if jsonb_typeof(v_ligne -> 'photo_commande') is distinct from 'string' then
        raise exception using errcode = '22023', message = 'Photo de commande invalide';
      end if;
      perform app_private.verifier_photo_ligne_commande(
        v_ligne ->> 'photo_commande', v_ligne ->> 'code', p_id
      );
    end if;
  end loop;
end
$function$;
revoke all on function app_private.verifier_photos_brouillon(uuid, jsonb)
  from public, anon, authenticated;

alter function public.sauver_brouillon_vente(uuid, integer, jsonb)
  rename to sauver_brouillon_avant_photo_ligne;
alter function public.sauver_brouillon_avant_photo_ligne(uuid, integer, jsonb)
  set schema app_private;
revoke all on function app_private.sauver_brouillon_avant_photo_ligne(uuid, integer, jsonb)
  from public, anon, authenticated;
create function public.sauver_brouillon_vente(p_id uuid, p_version integer, p_donnees jsonb)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_ligne jsonb;
begin
  for v_ligne in select value from jsonb_array_elements(p_donnees -> 'lignes')
  loop
    if v_ligne ? 'photo_commande' then
      if jsonb_typeof(v_ligne -> 'photo_commande') is distinct from 'string' then
        raise exception using errcode = '22023', message = 'Photo de commande invalide';
      end if;
      if p_id is null and not exists (
        select 1 from public.articles a
        where a.code = v_ligne ->> 'code'
          and (a.image_url = v_ligne ->> 'photo_commande' or exists (
            select 1 from public.photos_articles p
            where p.article_id = a.id and p.chemin = v_ligne ->> 'photo_commande'
          ))
      ) then
        raise exception using errcode = '22023', message = 'Photo de commande inaccessible';
      end if;
      perform app_private.verifier_photo_ligne_commande(
        v_ligne ->> 'photo_commande', v_ligne ->> 'code', p_id
      );
    end if;
  end loop;
  return app_private.sauver_brouillon_avant_photo_ligne(p_id, p_version, p_donnees);
end
$function$;
revoke all on function public.sauver_brouillon_vente(uuid, integer, jsonb)
  from public, anon, authenticated;
grant execute on function public.sauver_brouillon_vente(uuid, integer, jsonb) to authenticated;

alter function app_private.creer_commande_vente_pour_employe(
  uuid, text, text, text, integer, jsonb, uuid[]
) rename to creer_commande_vente_avant_photo_ligne;
create function app_private.creer_commande_vente_pour_employe(
  p_createur uuid, p_client text, p_client_telephone text,
  p_adresse_livraison text, p_frais_livraison integer,
  p_lignes jsonb, p_assignees uuid[]
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_ligne jsonb;
  v_commande jsonb;
begin
  for v_ligne in select value from jsonb_array_elements(p_lignes)
  loop
    if v_ligne ? 'photo_commande' then
      if jsonb_typeof(v_ligne -> 'photo_commande') is distinct from 'string' then
        raise exception using errcode = '22023', message = 'Photo de commande invalide';
      end if;
      perform app_private.verifier_photo_ligne_commande(
        v_ligne ->> 'photo_commande', v_ligne ->> 'code'
      );
    end if;
  end loop;
  v_commande := app_private.creer_commande_vente_avant_photo_ligne(
    p_createur, p_client, p_client_telephone, p_adresse_livraison,
    p_frais_livraison, p_lignes, p_assignees
  );
  update public.commandes_vente_lignes l
  set image_produit_url = i.value ->> 'photo_commande'
  from jsonb_array_elements(p_lignes) i
  where l.commande_id = (v_commande ->> 'id')::uuid
    and l.code = btrim(i.value ->> 'code') and i.value ? 'photo_commande';
  return v_commande;
end
$function$;
revoke all on function app_private.creer_commande_vente_pour_employe(
  uuid, text, text, text, integer, jsonb, uuid[]
) from public, anon, authenticated;

alter function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  set schema app_private;
alter function app_private.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  rename to creer_bon_fournisseur_avant_photo_ligne;
revoke all on function app_private.creer_bon_fournisseur_avant_photo_ligne(uuid, date, jsonb, numeric)
  from public, anon, authenticated;
create function public.creer_bon_fournisseur_devise(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb, p_taux_attendu numeric
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_ligne jsonb;
  v_bon jsonb;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  for v_ligne in select value from jsonb_array_elements(p_lignes)
  loop
    if v_ligne ? 'photo_commande' then
      if jsonb_typeof(v_ligne -> 'photo_commande') is distinct from 'string' then
        raise exception using errcode = '22023', message = 'Photo de commande invalide';
      end if;
      perform app_private.verifier_photo_ligne_commande(
        v_ligne ->> 'photo_commande', v_ligne ->> 'code'
      );
    end if;
  end loop;
  v_bon := app_private.creer_bon_fournisseur_avant_photo_ligne(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu
  );
  update public.commandes_fournisseurs_lignes l
  set photo_commande_url = i.value ->> 'photo_commande'
  from jsonb_array_elements(p_lignes) i
  where l.commande_id = (v_bon ->> 'id')::uuid
    and l.code = btrim(i.value ->> 'code') and i.value ? 'photo_commande';
  return v_bon;
end
$function$;
revoke all on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  from public, anon, authenticated;
grant execute on function public.creer_bon_fournisseur_devise(uuid, date, jsonb, numeric)
  to authenticated;

create or replace function public.get_lignes_bon_fournisseur_devise(p_commande_id uuid)
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(b) || jsonb_build_object(
    'prix_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then coalesce(l.prix_devise, l.prix_achat) end,
    'photo_commande_url', l.photo_commande_url)
  from public.get_lignes_commande_fournisseur(p_commande_id) b
  join public.commandes_fournisseurs_lignes l on l.id = b.id
  order by l.produit
$function$;

create function app_private.livreur_peut_lire_photo_commande(p_chemin text)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select public.current_employe_role() = 'LIVREUR' and exists (
    select 1 from public.commandes_vente_lignes l
    join public.livraisons_commandes_vente livraison on livraison.commande_id = l.commande_id
    where l.image_produit_url = p_chemin
      and (livraison.livreur_id = public.current_employe_id()
        or (livraison.livreur_id is null and livraison.statut = 'A_ACCEPTER'))
  )
$function$;
revoke all on function app_private.livreur_peut_lire_photo_commande(text) from public, anon;
grant execute on function app_private.livreur_peut_lire_photo_commande(text) to authenticated;
create policy photos_commandes_livraison_read on storage.objects
  for select to authenticated using (
    bucket_id = 'divina-images'
    and name like 'articles/%'
    and app_private.livreur_peut_lire_photo_commande(name)
  );