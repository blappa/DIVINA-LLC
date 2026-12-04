create function public.creer_article_photo_bon_fournisseur(
  p_fournisseur_id uuid, p_nom text, p_prix_usd numeric, p_prix_vente integer,
  p_taux_attendu numeric, p_photo text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_fournisseur public.fournisseurs%rowtype;
  v_taux numeric;
  v_achat numeric;
  v_article jsonb;
  v_resultat public.articles%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if nullif(btrim(p_nom), '') is null or p_prix_usd is null or p_prix_usd < 0
    or p_prix_usd >= 1000000000000 or p_prix_usd <> round(p_prix_usd, 6)
    or p_prix_vente is null or p_prix_vente < 0 then
    raise exception using errcode = '22023', message = 'Informations article invalides';
  end if;
  if p_photo is null or p_photo !~ '^articles/galerie/[a-zA-Z0-9_-]+[.]jpg$'
    or not exists (
      select 1 from storage.objects where bucket_id = 'divina-images'
        and name = p_photo and owner_id = (select auth.uid())::text
    ) then
    raise exception using errcode = '22023', message = 'Photo téléversée introuvable';
  end if;
  select * into v_fournisseur from public.fournisseurs
  where id = p_fournisseur_id and actif is true for update;
  if v_fournisseur.id is null then
    raise exception using errcode = 'P0002', message = 'Fournisseur introuvable';
  end if;
  select taux into v_taux from app_private.taux_change_usd where id for share;
  if v_taux is null or v_taux is distinct from p_taux_attendu then
    raise exception using errcode = '55000',
      message = 'Le taux global est absent ou a changé. Vérifiez le taux avant de continuer';
  end if;
  v_achat := round(p_prix_usd * v_taux);
  if v_achat > 2147483647 then
    raise exception using errcode = '22003', message = 'Prix converti trop élevé';
  end if;
  v_article := public.creer_article('', btrim(p_nom), v_achat::integer, v_fournisseur.nom);
  update public.articles set fournisseur_id = p_fournisseur_id,
    prix_achat_usd = p_prix_usd, prix_vente = p_prix_vente,
    image_url = p_photo, updated_at = now()
  where code = v_article ->> 'code' returning * into v_resultat;
  return jsonb_build_object(
    'code', v_resultat.code, 'nom', v_resultat.nom,
    'prix_vente', v_resultat.prix_vente, 'quantite', v_resultat.quantite,
    'categorie', v_resultat.categorie, 'prix_achat', v_resultat.prix_achat,
    'prix_achat_usd', v_resultat.prix_achat_usd, 'image_url', v_resultat.image_url
  );
end
$function$;
revoke all on function public.creer_article_photo_bon_fournisseur(uuid, text, numeric, integer, numeric, text)
  from public, anon, authenticated;
grant execute on function public.creer_article_photo_bon_fournisseur(uuid, text, numeric, integer, numeric, text)
  to authenticated;