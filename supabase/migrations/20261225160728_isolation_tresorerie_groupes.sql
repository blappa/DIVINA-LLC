begin;

lock table public.tresorerie_comptes, public.tresorerie_mouvements
  in share row exclusive mode;

update public.tresorerie_mouvements m
set groupe_id = c.groupe_id
from public.commandes_vente c
where m.groupe_id is null and c.id = m.commande_id and c.groupe_id is not null;

update public.tresorerie_mouvements m
set groupe_id = e.groupe_id
from public.employes e
join public.groupes g on g.id = e.groupe_id
where m.groupe_id is null and m.cree_par = e.auth_user_id
  and lower(g.label) = 'a' and m.type = 'RETRAIT'
  and m.created_at = timestamp '2026-12-20 22:12:38.834756';

do $historique$
declare
  v_groupe_a uuid;
  v_nombre integer;
begin
  select count(*) into v_nombre
  from public.tresorerie_mouvements where groupe_id is null;
  if v_nombre > 0 then
    if v_nombre <> 3
      or (select count(*) from public.tresorerie_mouvements
        where groupe_id is null and type = 'RETRAIT'
          and created_at = timestamp '2026-12-14 00:34:07.317967') <> 1
      or (select count(*) from public.tresorerie_mouvements
        where groupe_id is null and type in ('RETRAIT', 'VERSEMENT')
          and created_at = timestamp '2026-12-14 04:16:15.640502') <> 2 then
      raise exception using errcode = '55000',
        message = 'Des mouvements de trésorerie restent à affecter à un groupe.';
    end if;
    select id into strict v_groupe_a
    from public.groupes where lower(label) = 'a';
    update public.tresorerie_mouvements
    set groupe_id = v_groupe_a where groupe_id is null;
  end if;

  if (select count(*) from public.tresorerie_comptes) <> 2
    or (select count(distinct type) from public.tresorerie_comptes
        where type in ('ESPECE', 'MOMO')) <> 2 then
    raise exception using errcode = '55000',
      message = 'Les comptes de trésorerie sont incomplets ou dupliqués.';
  end if;
  if exists (
    select 1 from public.tresorerie_comptes c
    where c.solde <> (
      select coalesce(sum(
        case when m.compte_dest_type = c.type then m.montant else 0 end -
        case when m.compte_source_type = c.type then m.montant else 0 end
      ), 0)
      from public.tresorerie_mouvements m
    )
  ) then
    raise exception using errcode = '55000',
      message = 'Les mouvements ne correspondent pas aux soldes de trésorerie.';
  end if;
end
$historique$;

alter table public.tresorerie_mouvements alter column groupe_id set not null;

create or replace function app_private.groupe_visible(p_groupe_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select auth.uid() is not null and exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid() and e.actif is true
      and (
        e.role = 'ADMINISTRATEUR'
        or (e.groupe_id is not null and e.groupe_id = p_groupe_id)
      )
  )
$function$;

create or replace function app_private.affecter_groupe_mouvement()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.groupe_id is null then
    new.groupe_id := coalesce(
      (select c.groupe_id from public.commandes_vente c where c.id = new.commande_id),
      (select dg.groupe_id from app_private.dashboard_depenses_groupes dg
       where dg.depense_id = coalesce(new.depense_id, new.depense_reference)),
      (select e.groupe_id from public.employes e where e.auth_user_id = new.cree_par)
    );
  end if;
  if new.groupe_id is null then
    raise exception using errcode = '23502',
      message = 'Un groupe est requis pour le mouvement de trésorerie.';
  end if;
  return new;
end
$function$;

create function app_private.solde_tresorerie_groupe(p_groupe_id uuid, p_type text)
returns bigint
language sql
volatile
security definer
set search_path = ''
as $function$
  select coalesce(sum(
    case when m.compte_dest_type = p_type then m.montant else 0 end -
    case when m.compte_source_type = p_type then m.montant else 0 end
  ), 0)::bigint
  from public.tresorerie_mouvements m
  where m.groupe_id = p_groupe_id
    and (m.compte_source_type = p_type or m.compte_dest_type = p_type)
$function$;
revoke all on function app_private.solde_tresorerie_groupe(uuid, text)
  from public, anon, authenticated;

create or replace function public.obtenir_soldes_comptes()
returns table (type text, solde bigint)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
begin
  select e.groupe_id into v_groupe
  from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
    and e.role = 'PROPRIETAIRE';
  if not found or v_groupe is null then
    raise exception using errcode = '42501',
      message = 'Un propriétaire actif rattaché à un groupe est requis.';
  end if;
  return query
    select c.type, coalesce(sum(
      case when m.compte_dest_type = c.type then m.montant else 0 end -
      case when m.compte_source_type = c.type then m.montant else 0 end
    ), 0)::bigint
    from public.tresorerie_comptes c
    left join public.tresorerie_mouvements m on m.groupe_id = v_groupe
      and (m.compte_source_type = c.type or m.compte_dest_type = c.type)
    group by c.type order by c.type;
end
$function$;

create or replace function public.obtenir_retraits_commandes()
returns table (
  mouvement_id uuid, commande_id uuid, reference text, quantite bigint,
  total_vente bigint, date_commande timestamptz, date_retrait timestamptz,
  montant_retrait bigint, compte text, description text, statut text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
begin
  select e.groupe_id into v_groupe
  from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
    and e.role = 'PROPRIETAIRE';
  if not found or v_groupe is null then
    raise exception using errcode = '42501',
      message = 'Un propriétaire actif rattaché à un groupe est requis.';
  end if;
  return query
    select m.id, c.id, c.reference,
      coalesce((select sum(l.quantite)::bigint from public.commandes_vente_lignes l
                where l.commande_id = c.id), 0::bigint),
      c.montant_marchandise::bigint, c.cree_le,
      m.created_at at time zone 'UTC', m.montant, m.compte_source_type,
      m.description, c.statut
    from public.tresorerie_mouvements m
    join public.commandes_vente c on c.id = m.commande_id
    where m.type = 'RETRAIT' and m.groupe_id = v_groupe
      and (c.groupe_id is null or c.groupe_id = v_groupe);
end
$function$;

alter function public.enregistrer_mouvement_tresorerie_idempotent(
  uuid, text, bigint, text, text, text
) set schema app_private;
alter function app_private.enregistrer_mouvement_tresorerie_idempotent(
  uuid, text, bigint, text, text, text
) rename to enregistrer_mouvement_tresorerie_interne;
revoke all on function app_private.enregistrer_mouvement_tresorerie_interne(
  uuid, text, bigint, text, text, text
) from public, anon, authenticated;

create function public.enregistrer_mouvement_tresorerie_idempotent(
  p_cle_operation uuid, p_type text, p_montant bigint,
  p_compte_source_type text, p_compte_dest_type text, p_description text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
begin
  select e.groupe_id into v_groupe
  from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
    and e.role = 'PROPRIETAIRE'
  for share;
  if not found or v_groupe is null then
    raise exception using errcode = '42501',
      message = 'Un propriétaire actif rattaché à un groupe est requis.';
  end if;
  if not exists (
    select 1 from public.tresorerie_mouvements m
    where m.cle_operation = p_cle_operation and m.cree_par = auth.uid()
  ) then
    perform app_private.verifier_groupe_nouvelle_operation(v_groupe);
  end if;
  return app_private.enregistrer_mouvement_tresorerie_interne(
    p_cle_operation, p_type, p_montant,
    p_compte_source_type, p_compte_dest_type, p_description
  );
end
$function$;
revoke all on function public.enregistrer_mouvement_tresorerie_idempotent(
  uuid, text, bigint, text, text, text
) from public, anon, authenticated;
grant execute on function public.enregistrer_mouvement_tresorerie_idempotent(
  uuid, text, bigint, text, text, text
) to authenticated;

create or replace function app_private.enregistrer_reglement_fournisseur(
  p_bon_id uuid, p_cle_operation uuid, p_type text, p_montant numeric,
  p_origine text, p_compte text, p_mode text, p_lignes jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_compte public.tresorerie_comptes%rowtype;
  v_existant app_private.paiements_fournisseurs%rowtype;
  v_element jsonb;
  v_ligne_id uuid;
  v_quantite integer;
  v_montant numeric;
  v_prix numeric;
  v_regle numeric;
  v_total numeric := 0;
  v_taux numeric;
  v_fcfa bigint;
  v_mouvement uuid;
  v_principal uuid;
  v_donnees jsonb;
  v_groupe uuid;
begin
  select e.groupe_id into v_groupe
  from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
    and e.role = 'PROPRIETAIRE'
  for share;
  if not found or v_groupe is null then
    raise exception using errcode = '42501',
      message = 'Un propriétaire actif rattaché à un groupe est requis.';
  end if;
  if p_bon_id is null or p_cle_operation is null
    or p_type is null or p_type not in ('PAIEMENT', 'REMBOURSEMENT')
    or p_origine is null or p_origine not in ('INTERNE', 'EXTERNE')
    or p_mode is null or btrim(p_mode) = ''
    or p_montant is null or p_montant <= 0 or scale(p_montant) > 6
    or jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0
    or (p_origine = 'EXTERNE' and p_compte is not null)
    or (p_origine = 'INTERNE' and (p_compte is null or p_compte not in ('ESPECE', 'MOMO'))) then
    raise exception using errcode = '22023', message = 'Règlement fournisseur invalide';
  end if;
  if not exists (
    select 1 from public.commandes_fournisseurs b
    where b.id = p_bon_id and b.groupe_id = v_groupe
  ) then
    raise exception using errcode = '42501', message = 'Bon fournisseur inaccessible.';
  end if;
  v_donnees := jsonb_build_object(
    'bon_id', p_bon_id, 'type', p_type, 'montant', p_montant,
    'origine', p_origine, 'compte', p_compte, 'mode', p_mode, 'lignes', p_lignes
  );
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_cle_operation::text, 0));
  select * into v_existant from app_private.paiements_fournisseurs where id = p_cle_operation;
  if found then
    if v_existant.auteur is distinct from auth.uid() or v_existant.donnees is distinct from v_donnees then
      raise exception using errcode = '22023', message = 'Cette clé correspond déjà à un autre règlement';
    end if;
    return jsonb_build_object('id', v_existant.id, 'mouvement_id', v_existant.mouvement_id);
  end if;

  select coalesce(b.bon_principal_id, b.id) into v_principal
  from public.commandes_fournisseurs b where b.id = p_bon_id;
  if not found then raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable'; end if;
  perform 1 from public.commandes_fournisseurs where id = v_principal for update;
  select * into v_bon from public.commandes_fournisseurs where id = p_bon_id for update;
  if not found or v_bon.groupe_id is distinct from v_groupe
    or coalesce(v_bon.bon_principal_id, v_bon.id) is distinct from v_principal
    or v_bon.statut = 'ANNULEE' or v_bon.supprime_le is not null then
    raise exception using errcode = '55000', message = 'Bon fournisseur indisponible';
  end if;
  if v_bon.devise = 'FCFA' and p_montant <> trunc(p_montant) then
    raise exception using errcode = '22023', message = 'Le montant FCFA doit être entier';
  end if;
  if v_bon.devise = 'USD' and (v_bon.total_devise is null or exists (
    select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_bon_id and l.prix_devise is null
  )) then
    raise exception using errcode = '22023', message = 'Montants USD du bon indisponibles';
  end if;
  if coalesce(v_bon.total_devise, v_bon.total) is distinct from (
    select coalesce(sum(l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)), 0)
    from public.commandes_fournisseurs_lignes l where l.commande_id = p_bon_id
  ) then
    raise exception using errcode = '55000', message = 'Total du bon différent du total de ses lignes';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    group by i.value ->> 'ligne_id' having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Ligne de règlement dupliquée';
  end if;

  for v_element in select value from jsonb_array_elements(p_lignes) loop
    if jsonb_typeof(v_element) is distinct from 'object'
      or coalesce(v_element ->> 'quantite', '') !~ '^[0-9]{1,10}$'
      or coalesce(v_element ->> 'montant', '') !~ '^[0-9]+(\.[0-9]{1,6})?$'
      or nullif(v_element ->> 'ligne_id', '') is null then
      raise exception using errcode = '22023', message = 'Ligne de règlement invalide';
    end if;
    v_ligne_id := (v_element ->> 'ligne_id')::uuid;
    v_quantite := (v_element ->> 'quantite')::integer;
    v_montant := (v_element ->> 'montant')::numeric;
    select * into v_ligne from public.commandes_fournisseurs_lignes
    where id = v_ligne_id and commande_id = p_bon_id for update;
    if not found then raise exception using errcode = '22023', message = 'Ligne du bon introuvable'; end if;
    if v_bon.devise = 'USD' and v_ligne.prix_devise is null then
      raise exception using errcode = '22023', message = 'Prix USD de la ligne indisponible';
    end if;
    v_prix := coalesce(v_ligne.prix_devise, v_ligne.prix_achat);
    v_regle := app_private.montant_regle_ligne(v_ligne.id);
    if v_quantite <= 0 or v_quantite > v_ligne.qte_commandee
      or v_montant <= 0 or v_montant > v_quantite::numeric * v_prix
      or (v_bon.devise = 'FCFA' and v_montant <> trunc(v_montant))
      or (p_type = 'PAIEMENT' and v_regle + v_montant > v_ligne.qte_commandee::numeric * v_prix)
      or (p_type = 'REMBOURSEMENT' and v_regle < v_montant) then
      raise exception using errcode = '22023', message = 'Montant ou quantité du règlement invalide';
    end if;
    v_total := v_total + v_montant;
  end loop;
  if v_total <> p_montant then
    raise exception using errcode = '22023', message = 'La somme des lignes doit correspondre au montant';
  end if;

  if p_origine = 'INTERNE' then
    if v_bon.devise = 'USD' then
      select taux into v_taux from app_private.taux_change_usd where id for share;
      if v_taux is null or v_taux <= 0 then
        raise exception using errcode = '22023', message = 'Renseignez le taux global USD/FCFA';
      end if;
    else
      v_taux := 1;
    end if;
    if round(p_montant * v_taux) > 9223372036854775807 then
      raise exception using errcode = '22003', message = 'Montant FCFA trop élevé';
    end if;
    v_fcfa := round(p_montant * v_taux)::bigint;
    if v_fcfa <= 0 then raise exception using errcode = '22023', message = 'Montant FCFA trop faible'; end if;
    select * into v_compte from public.tresorerie_comptes where type = p_compte for update;
    if not found then raise exception using errcode = 'P0002', message = 'Compte de trésorerie introuvable'; end if;
    if p_type = 'PAIEMENT'
      and app_private.solde_tresorerie_groupe(v_groupe, p_compte) < v_fcfa then
      raise exception using errcode = '22003', message = 'Solde de trésorerie du groupe insuffisant';
    end if;
    v_mouvement := app_private.enregistrer_mouvement_tresorerie_interne(
      p_cle_operation, case when p_type = 'PAIEMENT' then 'RETRAIT' else 'VERSEMENT' end,
      v_fcfa, case when p_type = 'PAIEMENT' then p_compte end,
      case when p_type = 'REMBOURSEMENT' then p_compte end,
      case when p_type = 'PAIEMENT' then 'Paiement fournisseur ' else 'Remboursement fournisseur ' end || v_bon.reference
    );
    update public.tresorerie_mouvements
    set reference_transaction = v_bon.reference, groupe_id = v_bon.groupe_id
    where id = v_mouvement;
  end if;

  insert into app_private.paiements_fournisseurs(
    id, bon_id, type, montant, montant_fcfa, origine, compte, mode,
    auteur, employe_id, mouvement_id, donnees
  ) values (
    p_cle_operation, p_bon_id, p_type, p_montant, v_fcfa, p_origine,
    p_compte, btrim(p_mode), auth.uid(), public.current_employe_id(), v_mouvement, v_donnees
  );
  insert into app_private.paiements_fournisseurs_lignes(paiement_id, ligne_id, code, quantite, montant)
  select p_cle_operation, l.id, l.code, (i.value ->> 'quantite')::integer,
    (i.value ->> 'montant')::numeric
  from jsonb_array_elements(p_lignes) i(value)
  join public.commandes_fournisseurs_lignes l on l.id = (i.value ->> 'ligne_id')::uuid
  where l.commande_id = p_bon_id;
  perform app_private.recalculer_paiement_bons(v_principal);
  return jsonb_build_object('id', p_cle_operation, 'mouvement_id', v_mouvement);
end
$function$;

notify pgrst, 'reload schema';

commit;