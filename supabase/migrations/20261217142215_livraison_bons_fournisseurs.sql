create table app_private.livraisons_bons_fournisseurs (
  bon_id uuid primary key references public.commandes_fournisseurs(id) on delete cascade,
  livre_le timestamptz not null default clock_timestamp(),
  employe_id uuid not null references public.employes(id)
);

alter table app_private.livraisons_bons_fournisseurs enable row level security;
revoke all on app_private.livraisons_bons_fournisseurs from public, anon, authenticated;

create table app_private.livraisons_lignes_fournisseurs (
  ligne_id uuid primary key references public.commandes_fournisseurs_lignes(id) on delete cascade,
  livre_le timestamptz not null default clock_timestamp(),
  employe_id uuid not null references public.employes(id)
);

alter table app_private.livraisons_lignes_fournisseurs enable row level security;
revoke all on app_private.livraisons_lignes_fournisseurs from public, anon, authenticated;

create function app_private.ligne_fournisseur_payee(p_ligne_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat) > 0
    and app_private.montant_regle_ligne(l.id) >=
      l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)
  from public.commandes_fournisseurs_lignes l where l.id = p_ligne_id
$function$;
revoke all on function app_private.ligne_fournisseur_payee(uuid) from public, anon, authenticated;

create function app_private.ligne_fournisseur_receptionnable(p_ligne_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select (
    app_private.bon_paye_localement(l.commande_id)
    and exists (select 1 from app_private.livraisons_bons_fournisseurs b where b.bon_id = l.commande_id)
  ) or (
    app_private.ligne_fournisseur_payee(l.id)
    and exists (select 1 from app_private.livraisons_lignes_fournisseurs livraison where livraison.ligne_id = l.id)
  )
  from public.commandes_fournisseurs_lignes l where l.id = p_ligne_id
$function$;
revoke all on function app_private.ligne_fournisseur_receptionnable(uuid) from public, anon, authenticated;

create function app_private.bon_fournisseur_receptionnable(p_bon_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select exists (
    select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_bon_id and app_private.ligne_fournisseur_receptionnable(l.id)
  )
$function$;
revoke all on function app_private.bon_fournisseur_receptionnable(uuid) from public, anon, authenticated;

create function public.marquer_bon_fournisseur_livre(p_bon_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_employe uuid := public.current_employe_id();
  v_principal uuid;
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select coalesce(bon_principal_id, id) into v_principal
  from public.commandes_fournisseurs where id = p_bon_id;
  perform 1 from public.commandes_fournisseurs where id = v_principal for update;
  select * into v_bon
  from public.commandes_fournisseurs
  where id = p_bon_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable';
  end if;
  if v_bon.archive_le is not null or v_bon.supprime_le is not null
    or v_bon.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = '55000', message = 'Ce bon ne peut pas être marqué livré';
  end if;
  if app_private.bon_paye_localement(p_bon_id) is not true then
    raise exception using errcode = '55000', message = 'Le bon doit être payé avant sa livraison';
  end if;
  if not exists (
    select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_bon_id
  ) then
    raise exception using errcode = '55000', message = 'Ce bon ne contient aucun article';
  end if;
  insert into app_private.livraisons_bons_fournisseurs (bon_id, employe_id)
  values (p_bon_id, v_employe)
  on conflict (bon_id) do nothing;
end
$function$;
revoke all on function public.marquer_bon_fournisseur_livre(uuid)
  from public, anon, authenticated;
grant execute on function public.marquer_bon_fournisseur_livre(uuid) to authenticated;

create function public.marquer_ligne_fournisseur_livree(p_ligne_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_bon public.commandes_fournisseurs%rowtype;
  v_principal uuid;
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select coalesce(b.bon_principal_id, b.id) into v_principal
  from public.commandes_fournisseurs_lignes l
  join public.commandes_fournisseurs b on b.id = l.commande_id
  where l.id = p_ligne_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Ligne du bon introuvable';
  end if;
  perform 1 from public.commandes_fournisseurs where id = v_principal for update;
  select b.* into v_bon
  from public.commandes_fournisseurs b
  join public.commandes_fournisseurs_lignes l on l.commande_id = b.id
  where l.id = p_ligne_id
  for update of b, l;
  if not found or v_bon.bon_principal_id is not null then
    raise exception using errcode = '55000', message = 'Seules les lignes du bon parent peuvent être livrées séparément';
  end if;
  if v_bon.archive_le is not null or v_bon.supprime_le is not null
    or v_bon.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = '55000', message = 'Cette ligne ne peut pas être marquée livrée';
  end if;
  if app_private.ligne_fournisseur_payee(p_ligne_id) is not true then
    raise exception using errcode = '55000', message = 'La ligne doit être entièrement payée avant sa livraison';
  end if;
  insert into app_private.livraisons_lignes_fournisseurs (ligne_id, employe_id)
  values (p_ligne_id, v_employe)
  on conflict (ligne_id) do nothing;
end
$function$;
revoke all on function public.marquer_ligne_fournisseur_livree(uuid) from public, anon, authenticated;
grant execute on function public.marquer_ligne_fournisseur_livree(uuid) to authenticated;

create or replace function app_private.proteger_ligne_bon_payee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_principal uuid;
  v_bon_paye boolean;
  v_global_paye boolean;
  v_regle numeric;
  v_prix numeric;
begin
  select coalesce(b.bon_principal_id, b.id), b.payee
  into v_principal, v_bon_paye
  from public.commandes_fournisseurs b where b.id = old.commande_id;
  select b.payee into v_global_paye
  from public.commandes_fournisseurs b where b.id = v_principal for update;
  if (v_global_paye or v_bon_paye) and (
    tg_op = 'DELETE' or
    (to_jsonb(new) - 'qte_recue') is distinct from (to_jsonb(old) - 'qte_recue')
  ) then
    raise exception using errcode = '55000',
      message = 'Le bon payé est verrouillé; retournez le règlement avant toute modification';
  end if;
  v_regle := app_private.montant_regle_ligne(old.id);
  v_prix := coalesce(old.prix_devise, old.prix_achat);
  if v_prix > 0 and v_regle >= old.qte_commandee::numeric * v_prix
    and (tg_op = 'DELETE' or
      (to_jsonb(new) - 'qte_recue') is distinct from (to_jsonb(old) - 'qte_recue')) then
    raise exception using errcode = '55000',
      message = 'Cette ligne est entièrement payée; retournez son règlement avant toute modification';
  end if;
  if v_regle > 0 then
    if tg_op = 'DELETE' then
      raise exception using errcode = '55000', message = 'Une ligne payée ne peut pas être supprimée';
    end if;
    if new.commande_id is distinct from old.commande_id
      or new.code is distinct from old.code
      or new.prix_devise is distinct from old.prix_devise
      or new.prix_achat is distinct from old.prix_achat
      or new.qte_commandee::numeric * v_prix < v_regle then
      raise exception using errcode = '55000',
        message = 'Les quantités et prix déjà payés sont protégés';
    end if;
  end if;
  if tg_op = 'DELETE' or
    (to_jsonb(new) - 'qte_recue') is distinct from (to_jsonb(old) - 'qte_recue') then
    delete from app_private.livraisons_lignes_fournisseurs where ligne_id = old.id;
    delete from app_private.livraisons_bons_fournisseurs where bon_id = old.commande_id;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;

create function app_private.invalider_livraison_ajout_ligne()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  delete from app_private.livraisons_bons_fournisseurs where bon_id = new.commande_id;
  return new;
end
$function$;
revoke all on function app_private.invalider_livraison_ajout_ligne() from public, anon, authenticated;
create trigger invalider_livraison_ajout_ligne
after insert on public.commandes_fournisseurs_lignes
for each row execute function app_private.invalider_livraison_ajout_ligne();

create or replace function app_private.proteger_reception_gestionnaire()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_autorise boolean;
  v_commande uuid;
begin
  if tg_table_name = 'commandes_fournisseurs' then
    v_commande := new.id;
  else
    v_commande := new.commande_id;
  end if;
  select c.reception_gestionnaire_autorisee into v_autorise
  from public.commandes_fournisseurs c where c.id = v_commande for update;
  if (tg_table_name = 'commandes_fournisseurs_lignes'
      and app_private.ligne_fournisseur_receptionnable(new.id) is distinct from true)
    or (tg_table_name = 'commandes_fournisseurs'
      and app_private.bon_fournisseur_receptionnable(v_commande) is distinct from true) then
    raise exception using errcode = '42501',
      message = 'Le bon doit être payé et livré avant sa réception';
  end if;
  if tg_table_name = 'commandes_fournisseurs' then
    if new.statut = 'RECUE' and exists (
        select 1 from public.commandes_fournisseurs_lignes l
        where l.commande_id = v_commande
          and app_private.ligne_fournisseur_receptionnable(l.id) is distinct from true
      ) then
      raise exception using errcode = '55000',
        message = 'Toutes les lignes doivent être payées et livrées avant la clôture';
    end if;
  end if;
  if public.current_employe_role() = 'GESTIONNAIRE' and v_autorise is distinct from true then
    raise exception using errcode = '42501',
      message = 'Réception non autorisée par le propriétaire';
  end if;
  return new;
end
$function$;

create or replace function public.verifier_acces_reception_fournisseur(p_commande_id uuid)
returns boolean language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_commande public.commandes_fournisseurs%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs c where c.id = p_commande_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  return app_private.bon_fournisseur_receptionnable(p_commande_id)
    and (v_role = 'PROPRIETAIRE' or v_commande.reception_gestionnaire_autorisee is true);
end
$function$;

create or replace function app_private.get_bons_avec_compteurs()
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
  select bons.valeur || jsonb_build_object(
    'nombre_articles', compteurs.articles,
    'nombre_sous_bons', compteurs.sous_bons,
    'livre', exists (
      select 1 from app_private.livraisons_bons_fournisseurs livraison
      where livraison.bon_id = parent.id
    ),
    'livraison_partielle', compteurs.lignes_receptionnables > 0
      and compteurs.lignes_receptionnables < compteurs.lignes_actives,
    'livraison_complete', compteurs.lignes_actives > 0
      and compteurs.lignes_receptionnables = compteurs.lignes_actives,
    'sous_bon_livre', compteurs.sous_bons_livres > 0,
    'ligne_livree', app_private.bon_fournisseur_receptionnable(parent.id)
  )
  from app_private.get_bons_avec_paiements() with ordinality as bons(valeur, rang)
  join public.commandes_fournisseurs parent on parent.id = (bons.valeur ->> 'id')::uuid
  cross join lateral (
    select
      (select count(*)::integer
       from public.commandes_fournisseurs_lignes l
       join public.commandes_fournisseurs famille on famille.id = l.commande_id
       where famille.id = parent.id
         or (parent.bon_principal_id is null and famille.bon_principal_id = parent.id)
      ) as articles,
      (select count(*)::integer from public.commandes_fournisseurs enfant
       where enfant.bon_principal_id = parent.id) as sous_bons,
      (select count(*) from public.commandes_fournisseurs_lignes ligne
       join public.commandes_fournisseurs famille on famille.id = ligne.commande_id
       where (famille.id = parent.id or
         (parent.bon_principal_id is null and famille.bon_principal_id = parent.id))
         and famille.statut <> 'ANNULEE' and famille.supprime_le is null) as lignes_actives,
      (select count(*) from public.commandes_fournisseurs_lignes ligne
       join public.commandes_fournisseurs famille on famille.id = ligne.commande_id
       where (famille.id = parent.id or
         (parent.bon_principal_id is null and famille.bon_principal_id = parent.id))
         and famille.statut <> 'ANNULEE' and famille.supprime_le is null
         and app_private.ligne_fournisseur_receptionnable(ligne.id)) as lignes_receptionnables,
      count(*) filter (where f.id <> parent.id and l.bon_id is not null
        and app_private.bon_paye_localement(f.id)) as sous_bons_livres
    from public.commandes_fournisseurs f
    left join app_private.livraisons_bons_fournisseurs l on l.bon_id = f.id
    where (f.id = parent.id or (parent.bon_principal_id is null and f.bon_principal_id = parent.id))
      and f.statut <> 'ANNULEE' and f.supprime_le is null
      and exists (select 1 from public.commandes_fournisseurs_lignes ligne where ligne.commande_id = f.id)
  ) compteurs
  order by bons.rang;
end
$function$;

create or replace function public.get_lignes_bon_fournisseur_devise(p_commande_id uuid)
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(base) || jsonb_build_object(
    'prix_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then case when b.devise = 'USD' then l.prix_devise
        else coalesce(l.prix_devise, l.prix_achat) end end,
    'montant_regle', case when public.current_employe_role() = 'PROPRIETAIRE'
      then app_private.montant_regle_ligne(l.id) end,
    'est_payee', app_private.ligne_fournisseur_payee(l.id),
    'receptionnable', app_private.ligne_fournisseur_receptionnable(l.id),
    'est_livree', exists (
      select 1 from app_private.livraisons_lignes_fournisseurs livraison where livraison.ligne_id = l.id
    ) or exists (
      select 1 from app_private.livraisons_bons_fournisseurs livraison where livraison.bon_id = l.commande_id
    ),
    'photo_commande_url', l.photo_commande_url
  )
  from public.get_lignes_commande_fournisseur(p_commande_id) base
  join public.commandes_fournisseurs_lignes l on l.id = base.id
  join public.commandes_fournisseurs b on b.id = l.commande_id
  order by l.produit, l.id
$function$;


create or replace function public.receptionner_commande_fournisseur_ligne(
  p_commande_id uuid, p_code text, p_ligne_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_candidates integer;
  v_stock integer;
begin
  if auth.uid() is null or v_employe_id is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs c
  where c.id = p_commande_id for update;
  if not found or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002', message = 'Commande introuvable ou réception terminée';
  end if;
  if app_private.bon_fournisseur_receptionnable(p_commande_id) is not true then
    raise exception using errcode = '42501', message = 'Le bon doit être payé et livré avant sa réception';
  end if;
  if v_role = 'GESTIONNAIRE' and v_commande.reception_gestionnaire_autorisee is not true then
    raise exception using errcode = '42501', message = 'Réception non autorisée par le propriétaire';
  end if;
  select count(*) into v_candidates from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
    and l.qte_recue < l.qte_commandee and app_private.ligne_fournisseur_receptionnable(l.id)
    and (p_ligne_id is null or l.id = p_ligne_id);
  if v_candidates > 1 then
    raise exception using errcode = '22023',
      message = 'Plusieurs lignes correspondent : sélectionnez la photo de l’article.';
  end if;
  select l.* into v_ligne from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
    and l.qte_recue < l.qte_commandee and app_private.ligne_fournisseur_receptionnable(l.id)
    and (p_ligne_id is null or l.id = p_ligne_id)
  limit 1 for update;
  if v_ligne.id is null then
    if exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = p_commande_id and code = btrim(p_code)) then
      raise exception using errcode = '22023', message = 'Ligne absente ou quantité déjà reçue.';
    end if;
    raise exception using errcode = 'P0002', message = 'Cet article ne figure pas sur la commande';
  end if;
  update public.commandes_fournisseurs_lignes set qte_recue = qte_recue + 1
  where id = v_ligne.id returning * into v_ligne;
  update public.articles set quantite = quantite + 1, updated_at = clock_timestamp()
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
  update public.commandes_fournisseurs set statut = 'PARTIELLE', updated_at = clock_timestamp()
  where id = p_commande_id;
  return jsonb_build_object(
    'ligne_id', v_ligne.id, 'code', v_ligne.code, 'produit', v_ligne.produit,
    'qte_recue', v_ligne.qte_recue, 'qte_commandee', v_ligne.qte_commandee,
    'stock', v_stock
  );
end
$function$;

create or replace function public.terminer_reception_commande(
  p_commande_id uuid, p_accepter_ecart boolean
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ecarts integer;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs c
  where c.id = p_commande_id for update;
  if not found or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002', message = 'Commande introuvable ou réception déjà terminée';
  end if;
  if app_private.bon_fournisseur_receptionnable(p_commande_id) is not true then
    raise exception using errcode = '42501', message = 'Le bon doit être payé et livré avant sa réception';
  end if;
  if v_role = 'GESTIONNAIRE' and v_commande.reception_gestionnaire_autorisee is not true then
    raise exception using errcode = '42501', message = 'Réception non autorisée par le propriétaire';
  end if;
  if exists (select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_commande_id
      and app_private.ligne_fournisseur_receptionnable(l.id) is distinct from true) then
    raise exception using errcode = '55000',
      message = 'Toutes les lignes doivent être payées et livrées avant la clôture';
  end if;
  select count(*) into v_ecarts from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id and l.qte_recue < l.qte_commandee;
  if v_ecarts > 0 and p_accepter_ecart is not true then
    raise exception using errcode = '22023', message = 'Des quantités restent à recevoir';
  end if;
  if not exists (select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_commande_id and l.qte_recue > 0) then
    raise exception using errcode = '22023', message = 'Aucun article n’a été réceptionné';
  end if;
  update public.commandes_fournisseurs set statut = 'RECUE', updated_at = clock_timestamp()
  where id = p_commande_id;
  return jsonb_build_object('id', p_commande_id, 'statut', 'RECUE', 'ecarts', v_ecarts);
end
$function$;

notify pgrst, 'reload schema';