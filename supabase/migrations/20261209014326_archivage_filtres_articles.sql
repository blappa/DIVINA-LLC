alter table public.articles
  add column supprime_definitivement boolean not null default false;

create function public.get_articles_stock(p_archives boolean default false)
returns table (
  code text, nom text, prix_vente integer, quantite integer, categorie text,
  prix_achat integer, prix_achat_usd numeric, image_url text,
  fournisseur_id uuid, fournisseur_nom text, fournisseur_localisation text,
  created_at timestamptz, nombre_photos bigint
)
language plpgsql stable security definer set search_path = ''
as $$
declare
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE')
    or (p_archives and v_role <> 'PROPRIETAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
    select a.code, a.nom, a.prix_vente, a.quantite, a.categorie,
      case when v_role = 'PROPRIETAIRE' then a.prix_achat end,
      case when v_role = 'PROPRIETAIRE' then a.prix_achat_usd end,
      a.image_url, f.id, f.nom, f.localisation, a.created_at,
      (select count(*) from public.photos_articles p where p.article_id = a.id)
    from public.articles a
    left join public.fournisseurs f on f.id = a.fournisseur_id
    where a.actif = not p_archives and not a.supprime_definitivement
    order by a.code;
end
$$;
revoke all on function public.get_articles_stock(boolean) from public, anon, authenticated;
grant execute on function public.get_articles_stock(boolean) to authenticated;

create function public.restaurer_article(p_code text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  update public.articles set actif = true, updated_at = now()
  where code = btrim(p_code) and actif is false
    and supprime_definitivement is false;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article archivé introuvable';
  end if;
end
$$;
revoke all on function public.restaurer_article(text) from public, anon, authenticated;
grant execute on function public.restaurer_article(text) to authenticated;

create function public.supprimer_article_definitivement(p_code text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  update public.articles set supprime_definitivement = true, updated_at = now()
  where code = btrim(p_code) and actif is false
    and supprime_definitivement is false;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article archivé introuvable';
  end if;
end
$$;
revoke all on function public.supprimer_article_definitivement(text) from public, anon, authenticated;
grant execute on function public.supprimer_article_definitivement(text) to authenticated;

create function app_private.reactiver_article_stock_recu()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if old.actif is false and new.quantite > old.quantite then
    new.actif := true;
    new.supprime_definitivement := false;
  end if;
  return new;
end
$$;
revoke all on function app_private.reactiver_article_stock_recu() from public, anon, authenticated;
create trigger reactiver_article_stock_recu
  before update of quantite on public.articles
  for each row execute function app_private.reactiver_article_stock_recu();

drop trigger verifier_articles_vente_reactivee on public.commandes_vente;
drop trigger verifier_articles_fournisseur_reactivee on public.commandes_fournisseurs;

create or replace function public.receptionner_ligne_commande(p_commande_id uuid, p_code text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_stock integer;
begin
  if v_role is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs c
  where c.id = p_commande_id for update;
  if v_commande.id is null or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002', message = 'Commande introuvable ou réception terminée';
  end if;
  select l.* into v_ligne from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id and l.code = btrim(p_code) for update;
  if v_ligne.id is null then
    raise exception using errcode = 'P0002', message = 'Cet article ne figure pas sur la commande';
  end if;
  if v_ligne.qte_recue >= v_ligne.qte_commandee then
    raise exception using errcode = '22023', message = 'La quantité commandée pour cet article est déjà reçue';
  end if;
  update public.commandes_fournisseurs_lignes set qte_recue = qte_recue + 1
  where id = v_ligne.id returning * into v_ligne;
  update public.articles set quantite = quantite + 1, updated_at = now()
  where id = v_ligne.article_id returning quantite into v_stock;
  if v_stock is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  insert into public.mouvements_stock (
    article_id, employe_id, type, variation, reference_type, reference_id, motif
  ) values (
    v_ligne.article_id, v_employe_id, 'RECEPTION', 1,
    'COMMANDE_FOURNISSEUR', p_commande_id, 'Réception par scan'
  );
  update public.commandes_fournisseurs set statut = 'PARTIELLE', updated_at = now()
  where id = p_commande_id;
  return jsonb_build_object(
    'code', v_ligne.code, 'produit', v_ligne.produit,
    'qte_recue', v_ligne.qte_recue, 'qte_commandee', v_ligne.qte_commandee,
    'stock', v_stock
  );
end
$$;

create or replace function public.scanner_commande_vente(p_commande_id uuid, p_code text)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_article public.articles%rowtype;
begin
  if public.current_employe_role() not in ('GESTIONNAIRE', 'VENDEUR')
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_vente c
  where c.id = p_commande_id for update;
  if v_commande.id is null or not exists (
    select 1 from public.commandes_vente_assignees a
    where a.commande_id = p_commande_id and a.employe_id = v_employe_id
  ) then
    raise exception using errcode = '42501', message = 'Commande non affectée';
  end if;
  if v_commande.statut not in ('EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000', message = 'Commande déjà clôturée';
  end if;
  select a.* into v_article from public.articles a where a.code = btrim(p_code);
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Code-barres introuvable';
  end if;
  select l.* into v_ligne from public.commandes_vente_lignes l
  where l.commande_id = p_commande_id and l.article_id = v_article.id
    and l.quantite_confirmee < l.quantite for update;
  if v_ligne.id is null then
    raise exception using errcode = '22023',
      message = 'Article absent de la commande ou quantité déjà atteinte';
  end if;
  update public.commandes_vente_lignes set quantite_confirmee = quantite_confirmee + 1
  where id = v_ligne.id returning * into v_ligne;
  update public.commandes_vente set statut = 'EN_LIVRAISON',
    prise_en_charge_le = coalesce(prise_en_charge_le, now()), updated_at = now()
  where id = p_commande_id;
  return jsonb_build_object(
    'produit', v_ligne.produit, 'quantite_confirmee', v_ligne.quantite_confirmee,
    'quantite', v_ligne.quantite
  );
end
$$;

create or replace function public.confirmer_livraison_commande_vente(
  p_commande_id uuid, p_paiement text
)
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_commande public.commandes_vente%rowtype;
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_article public.articles%rowtype;
begin
  if v_employe_id is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_paiement is null or p_paiement not in ('ESPECES', 'MOMO', 'ORANGE_MONEY') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide';
  end if;
  select c.* into v_commande from public.commandes_vente c where c.id = p_commande_id for update;
  if v_commande.id is null then
    raise exception using errcode = 'P0002', message = 'Commande introuvable';
  end if;
  if v_commande.statut not in ('EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000', message = 'Commande déjà clôturée';
  end if;
  select l.* into v_livraison from public.livraisons_commandes_vente l
  where l.commande_id = p_commande_id for update;
  if v_livraison.commande_id is not null and v_livraison.statut <> 'LIVREE' then
    raise exception using errcode = '55000', message = 'Le livreur doit d’abord marquer la commande comme livrée';
  end if;
  if not exists (select 1 from public.commandes_vente_lignes l where l.commande_id = p_commande_id) then
    raise exception using errcode = '22023', message = 'La commande ne contient aucun article';
  end if;
  perform a.id from public.articles a join public.commandes_vente_lignes l on l.article_id = a.id
  where l.commande_id = p_commande_id order by a.id for update of a;
  for v_ligne in
    select l.* from public.commandes_vente_lignes l
    where l.commande_id = p_commande_id order by l.article_id
  loop
    select a.* into v_article from public.articles a where a.id = v_ligne.article_id;
    if v_article.id is null or v_article.quantite < v_ligne.quantite then
      raise exception using errcode = '22023', message = format('Stock insuffisant pour %s', v_ligne.produit);
    end if;
    update public.articles set quantite = quantite - v_ligne.quantite, updated_at = now()
    where id = v_article.id;
    insert into public.ventes (
      vendeuse_id, vendeuse, produit, qte, total, client, cout, mode_paiement,
      client_telephone, commande_vente_id, article_code, image_produit_url
    ) values (
      v_employe_id, (select e.prenom from public.employes e where e.id = v_employe_id),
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
    'id', v_commande.id, 'reference', v_commande.reference, 'statut', v_commande.statut,
    'total', v_commande.total, 'livreur_id', v_commande.livreur_id
  );
end
$$;

create or replace function public.decider_demande_approvisionnement(
  p_demande_id uuid, p_approuver boolean, p_fournisseur text default null,
  p_motif text default null
)
returns jsonb language plpgsql security definer set search_path = public, pg_temp
as $$
declare
  v_demande public.demandes_approvisionnement%rowtype;
  v_article public.articles%rowtype;
  v_employe public.employes%rowtype;
  v_resultat jsonb;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if not p_approuver and nullif(btrim(p_motif), '') is null then
    raise exception using errcode = '22023', message = 'Un motif de refus est obligatoire';
  end if;
  if p_approuver and nullif(btrim(p_fournisseur), '') is null then
    raise exception using errcode = '22023', message = 'Indiquez le fournisseur pour confirmer la réception';
  end if;
  select d.* into v_demande from public.demandes_approvisionnement d
  where d.id = p_demande_id for update;
  if v_demande.id is null or v_demande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000', message = 'Cette demande a déjà été traitée';
  end if;
  select a.* into v_article from public.articles a where a.id = v_demande.article_id for update;
  select e.* into v_employe from public.employes e where e.id = v_demande.employe_id;
  if v_article.id is null or v_employe.id is null then
    raise exception using errcode = 'P0002', message = 'Article ou demandeur introuvable';
  end if;
  if p_approuver then
    if not v_article.actif then
      update public.articles set actif = true, supprime_definitivement = false, updated_at = now()
      where id = v_article.id;
    end if;
    v_resultat := public.enregistrer_approvisionnement(
      v_article.code, v_demande.quantite, btrim(p_fournisseur),
      to_char(current_date, 'DD/MM/YYYY'), null, null
    );
    update public.demandes_approvisionnement set statut = 'APPROUVEE',
      approuve_par = public.current_employe_id(), traitee_le = now()
    where id = v_demande.id;
  else
    update public.demandes_approvisionnement set statut = 'REFUSEE',
      motif = btrim(p_motif), approuve_par = public.current_employe_id(), traitee_le = now()
    where id = v_demande.id;
  end if;
  insert into public.notifications_approvisionnement(demande_id, employe_id, message)
  values (
    v_demande.id, v_demande.employe_id,
    case when p_approuver
      then format('Demande %s approuvée : %s unités de %s sont en stock.',
        v_demande.reference, v_demande.quantite, v_article.nom)
      else format('Demande %s refusée : %s', v_demande.reference, btrim(p_motif))
    end
  );
  return jsonb_build_object(
    'id', v_demande.id, 'reference', v_demande.reference,
    'statut', case when p_approuver then 'APPROUVEE' else 'REFUSEE' end,
    'article', v_article.nom, 'quantite', v_demande.quantite,
    'stock', case when p_approuver then (v_resultat ->> 'quantite')::integer else v_article.quantite end
  );
end
$$;

notify pgrst, 'reload schema';