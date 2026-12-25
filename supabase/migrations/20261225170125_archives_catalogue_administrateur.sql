create or replace function public.archiver_article(p_code text)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
begin
  if not (select app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur';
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

create or replace function public.restaurer_article(p_code text)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not (select app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur';
  end if;
  update public.articles set actif = true, updated_at = now()
  where code = btrim(p_code) and actif is false
    and supprime_definitivement is false;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article archivé introuvable';
  end if;
end
$function$;

create or replace function public.supprimer_article_definitivement(p_code text)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if not (select app_private.est_administrateur_actif()) then
    raise exception using errcode = '42501', message = 'Réservé à l’administrateur';
  end if;
  update public.articles set supprime_definitivement = true, updated_at = now()
  where code = btrim(p_code) and actif is false
    and supprime_definitivement is false;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article archivé introuvable';
  end if;
end
$function$;