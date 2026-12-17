create index commandes_vente_lignes_article_idx
  on public.commandes_vente_lignes (article_id, commande_id);
create index commandes_fournisseurs_lignes_article_idx
  on public.commandes_fournisseurs_lignes (article_id, commande_id);

create function public.modifier_article_fournisseur(
  p_code text, p_nom text, p_montant numeric, p_prix_vente integer,
  p_fournisseur_id uuid, p_fournisseur_id_attendu uuid,
  p_taux_attendu numeric, p_localisation_attendue text
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
  v_fournisseur public.fournisseurs%rowtype;
  v_prix jsonb;
  v_resultat jsonb;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_article from public.articles
  where code = btrim(p_code) and actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if v_article.fournisseur_id is distinct from p_fournisseur_id_attendu then
    raise exception using errcode = '55000',
      message = 'Le fournisseur a changé. Actualisez l’article.';
  end if;
  if p_fournisseur_id is not null then
    select * into v_fournisseur from public.fournisseurs
    where id = p_fournisseur_id and actif is true for share;
    if not found then
      raise exception using errcode = 'P0002', message = 'Fournisseur introuvable ou inactif';
    end if;
  end if;
  if v_fournisseur.localisation is distinct from p_localisation_attendue then
    raise exception using errcode = '55000',
      message = 'La localisation du fournisseur a changé. Actualisez la liste.';
  end if;
  v_prix := app_private.calculer_prix_fournisseur(
    p_montant, v_fournisseur.localisation, p_taux_attendu
  );
  v_resultat := public.modifier_details_article(
    p_code, p_nom, (v_prix ->> 'fcfa')::integer,
    p_prix_vente, (v_prix ->> 'usd')::numeric
  );
  update public.articles set fournisseur_id = p_fournisseur_id
  where id = v_article.id;
  return v_resultat || jsonb_build_object(
    'fournisseur_nom', v_fournisseur.nom,
    'fournisseur_localisation', v_fournisseur.localisation
  );
end
$function$;
revoke all on function public.modifier_article_fournisseur(text, text, numeric, integer, uuid, uuid, numeric, text)
  from public, anon, authenticated;
grant execute on function public.modifier_article_fournisseur(text, text, numeric, integer, uuid, uuid, numeric, text)
  to authenticated;

create function public.archiver_article(p_code text)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_article from public.articles
  where code = btrim(p_code) and actif is true for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if v_article.quantite <> 0 then
    raise exception using errcode = '55000',
      message = 'Impossible d’archiver un article ayant du stock.';
  end if;
  if exists (
    select 1 from public.commandes_fournisseurs_lignes l
    join public.commandes_fournisseurs c on c.id = l.commande_id
    where l.article_id = v_article.id and c.statut in ('EN_ATTENTE', 'PARTIELLE')
  ) or exists (
    select 1 from public.commandes_vente_lignes l
    join public.commandes_vente c on c.id = l.commande_id
    where l.article_id = v_article.id and c.statut in
      ('A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE')
  ) then
    raise exception using errcode = '55000',
      message = 'Impossible d’archiver un article lié à une commande en cours.';
  end if;
  update public.articles set actif = false, updated_at = now()
  where id = v_article.id;
end
$function$;
revoke all on function public.archiver_article(text) from public, anon, authenticated;
grant execute on function public.archiver_article(text) to authenticated;

create function app_private.verifier_article_commande_actif()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  perform 1 from public.articles where id = new.article_id and actif is true for update;
  if not found then
    raise exception using errcode = '55000',
      message = 'Cet article est archivé ou introuvable. Actualisez la commande.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_article_commande_actif() from public, anon, authenticated;
create trigger verifier_article_actif_ligne_fournisseur
  before insert or update of article_id on public.commandes_fournisseurs_lignes
  for each row execute function app_private.verifier_article_commande_actif();
create trigger verifier_article_actif_ligne_vente
  before insert or update of article_id on public.commandes_vente_lignes
  for each row execute function app_private.verifier_article_commande_actif();

create function app_private.verifier_articles_commande_reactivee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_article record;
begin
  if tg_table_name = 'commandes_vente' then
    for v_article in
      select a.id, a.actif from public.articles a
      join public.commandes_vente_lignes l on l.article_id = a.id
      where l.commande_id = new.id order by a.id for update of a
    loop
      if v_article.actif is not true then
        if old.statut = 'LIVREE'
          and new.statut in ('RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE') then
          update public.articles set actif = true, updated_at = now()
          where id = v_article.id;
        else
          raise exception using errcode = '55000',
            message = 'La commande contient un article archivé.';
        end if;
      end if;
    end loop;
  else
    for v_article in
      select a.actif from public.articles a
      join public.commandes_fournisseurs_lignes l on l.article_id = a.id
      where l.commande_id = new.id order by a.id for update of a
    loop
      if v_article.actif is not true then
        raise exception using errcode = '55000',
          message = 'La commande contient un article archivé.';
      end if;
    end loop;
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_articles_commande_reactivee() from public, anon, authenticated;
create trigger verifier_articles_vente_reactivee
  before update of statut on public.commandes_vente
  for each row when (
    old.statut not in ('A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE')
    and new.statut in ('A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE')
  ) execute function app_private.verifier_articles_commande_reactivee();
create trigger verifier_articles_fournisseur_reactivee
  before update of statut on public.commandes_fournisseurs
  for each row when (
    old.statut not in ('EN_ATTENTE', 'PARTIELLE')
    and new.statut in ('EN_ATTENTE', 'PARTIELLE')
  ) execute function app_private.verifier_articles_commande_reactivee();

notify pgrst, 'reload schema';