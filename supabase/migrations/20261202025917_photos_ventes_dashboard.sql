alter table public.ventes
  add column article_code text,
  add column image_produit_url text;

-- Only recover historical lines when both sides identify a single row.
with correspondances as (
  select v.id as vente_id, l.code, coalesce(l.image_produit_url, a.image_url) as image_url,
    count(*) over (partition by v.id) as lignes_correspondantes,
    count(*) over (partition by l.id) as ventes_correspondantes
  from public.ventes as v
  join public.commandes_vente_lignes as l
    on l.commande_id = v.commande_vente_id
    and l.produit = v.produit and l.quantite = v.qte and l.total = v.total
  left join public.articles as a on a.id = l.article_id
)
update public.ventes as v
set article_code = c.code, image_produit_url = c.image_url
from correspondances as c
where c.vente_id = v.id
  and c.lignes_correspondantes = 1 and c.ventes_correspondantes = 1;

create or replace function public.enregistrer_vente(
  p_code text, p_qte integer, p_client text default 'Client'
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  employe public.employes%rowtype;
  article public.articles%rowtype;
  vente public.ventes%rowtype;
begin
  select e.* into employe from public.employes as e
  where e.auth_user_id = auth.uid() and e.actif is true limit 1;
  if employe.id is null
    or employe.role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_qte is null or p_qte <= 0 then
    raise exception using errcode = '22023', message = 'La quantité doit être positive';
  end if;
  select a.* into article from public.articles as a
  where a.code = p_code for update;
  if article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if article.quantite < p_qte then
    raise exception using errcode = '23514', message = 'Stock insuffisant';
  end if;
  update public.articles set quantite = quantite - p_qte where id = article.id;
  insert into public.ventes (
    vendeuse_id, vendeuse, produit, qte, total, client, cout,
    article_code, image_produit_url
  ) values (
    employe.id, employe.prenom, article.nom, p_qte,
    article.prix_vente * p_qte,
    coalesce(nullif(btrim(p_client), ''), 'Client'),
    article.prix_achat * p_qte, article.code, article.image_url
  ) returning * into vente;
  return to_jsonb(vente);
end
$function$;

create or replace function public.confirmer_livraison_commande_vente(
  p_commande_id uuid,
  p_paiement text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_commande public.commandes_vente%rowtype;
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_article public.articles%rowtype;
begin
  if v_employe_id is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_paiement is null
    or p_paiement not in ('ESPECES', 'MOMO', 'ORANGE_MONEY') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide';
  end if;
  select c.* into v_commande from public.commandes_vente as c
  where c.id = p_commande_id for update;
  if v_commande.id is null then
    raise exception using errcode = 'P0002', message = 'Commande introuvable';
  end if;
  if v_commande.statut not in ('EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000', message = 'Commande déjà clôturée';
  end if;
  select l.* into v_livraison from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id for update;
  if v_livraison.commande_id is not null and v_livraison.statut <> 'LIVREE' then
    raise exception using errcode = '55000',
      message = 'Le livreur doit d’abord marquer la commande comme livrée';
  end if;
  if not exists (
    select 1 from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
  ) then
    raise exception using errcode = '22023',
      message = 'La commande ne contient aucun article';
  end if;
  perform a.id from public.articles as a
  join public.commandes_vente_lignes as l on l.article_id = a.id
  where l.commande_id = p_commande_id order by a.id for update of a;
  for v_ligne in
    select l.* from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id order by l.article_id
  loop
    select a.* into v_article from public.articles as a
    where a.id = v_ligne.article_id and a.actif is true;
    if v_article.id is null or v_article.quantite < v_ligne.quantite then
      raise exception using errcode = '22023',
        message = format('Stock insuffisant pour %s', v_ligne.produit);
    end if;
    update public.articles set quantite = quantite - v_ligne.quantite,
      updated_at = now() where id = v_article.id;
    insert into public.ventes (
      vendeuse_id, vendeuse, produit, qte, total, client, cout, mode_paiement,
      client_telephone, commande_vente_id, article_code, image_produit_url
    ) values (
      v_employe_id,
      (select e.prenom from public.employes as e where e.id = v_employe_id),
      v_ligne.produit, v_ligne.quantite, v_ligne.total, v_commande.client,
      v_article.prix_achat * v_ligne.quantite, p_paiement,
      v_commande.client_telephone, v_commande.id, v_ligne.code,
      coalesce(v_ligne.image_produit_url, v_article.image_url)
    );
  end loop;
  update public.commandes_vente_lignes set quantite_confirmee = quantite
  where commande_id = p_commande_id and quantite_confirmee <> quantite;
  update public.commandes_vente set statut = 'LIVREE', paiement = p_paiement,
    livreur_id = coalesce(v_livraison.livreur_id, v_commande.livreur_id),
    livree_le = now(), updated_at = now()
  where id = p_commande_id returning * into v_commande;
  return jsonb_build_object(
    'id', v_commande.id, 'reference', v_commande.reference,
    'statut', v_commande.statut, 'total', v_commande.total,
    'livreur_id', v_commande.livreur_id
  );
end
$function$;