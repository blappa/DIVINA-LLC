create or replace function public.marquer_bon_fournisseur_paye(p_commande_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_cible_bon record;
  v_lignes jsonb;
  v_montant numeric;
  v_principal uuid;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_bon from public.commandes_fournisseurs
  where id = p_commande_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable';
  end if;
  v_principal := coalesce(v_bon.bon_principal_id, v_bon.id);
  perform 1 from public.commandes_fournisseurs
  where id = v_principal for update;
  select * into v_bon from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if v_bon.statut = 'ANNULEE' then
    raise exception using errcode = '55000',
      message = 'Un bon annulé ne peut pas être marqué payé';
  end if;

  for v_cible_bon in
    select b.*
    from public.commandes_fournisseurs b
    where (v_bon.bon_principal_id is null
        and (b.id = v_principal or b.bon_principal_id = v_principal))
      or (v_bon.bon_principal_id is not null and b.id = v_bon.id)
    order by (b.id = v_principal) desc, b.id
    for update
  loop
    if v_cible_bon.statut = 'ANNULEE' then continue; end if;
    if v_cible_bon.devise = 'USD' and exists (
      select 1 from public.commandes_fournisseurs_lignes l
      where l.commande_id = v_cible_bon.id and l.prix_devise is null
    ) then
      raise exception using errcode = '22023',
        message = 'Prix USD de la ligne indisponible';
    end if;
    select jsonb_agg(jsonb_build_object(
      'ligne_id', l.id, 'quantite', l.qte_commandee,
      'montant', l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)
        - app_private.montant_regle_ligne(l.id)
    ) order by l.id),
      sum(l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)
        - app_private.montant_regle_ligne(l.id))
    into v_lignes, v_montant
    from public.commandes_fournisseurs_lignes l
    where l.commande_id = v_cible_bon.id
      and l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)
        > app_private.montant_regle_ligne(l.id);
    if v_montant is not null and v_montant > 0 then
      perform app_private.enregistrer_reglement_fournisseur(
        v_cible_bon.id, gen_random_uuid(), 'PAIEMENT', v_montant,
        'EXTERNE', null, 'NON_RENSEIGNE', v_lignes
      );
    elsif app_private.montant_regle_bon(v_cible_bon.id)
      < coalesce(v_cible_bon.total_devise, v_cible_bon.total) then
      raise exception using errcode = '55000',
        message = 'Montants du bon incohérents';
    end if;
  end loop;
  perform app_private.recalculer_paiement_bons(v_principal);
end
$function$;

create table app_private.paiements_fournisseurs_retours_integrals (
  remboursement_id uuid primary key
    references app_private.paiements_fournisseurs(id) on delete restrict,
  paiement_initial_id uuid not null unique
    references app_private.paiements_fournisseurs(id) on delete restrict,
  auteur uuid not null references auth.users(id) on delete restrict,
  paiement_initial_snapshot jsonb not null,
  created_at timestamptz not null default now()
);
revoke all on app_private.paiements_fournisseurs_retours_integrals
  from public, anon, authenticated;

create table app_private.paiements_fournisseurs_retours_integrals_lignes (
  remboursement_id uuid not null
    references app_private.paiements_fournisseurs_retours_integrals(remboursement_id)
    on delete restrict,
  ligne_initiale_id uuid not null,
  code text not null,
  produit text,
  quantite_demandee integer not null check (quantite_demandee > 0),
  quantite_reintegree integer not null default 0
    check (quantite_reintegree >= 0 and quantite_reintegree <= quantite_demandee),
  ligne_snapshot jsonb not null,
  primary key (remboursement_id, ligne_initiale_id)
);
create index paiements_fournisseurs_retours_ligne_pending_idx
  on app_private.paiements_fournisseurs_retours_integrals_lignes(ligne_initiale_id)
  where quantite_reintegree < quantite_demandee;
revoke all on app_private.paiements_fournisseurs_retours_integrals_lignes
  from public, anon, authenticated;

create function app_private.reintegrer_quantites_retour_sous_bon(p_sous_bon_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_sous_bon public.commandes_fournisseurs%rowtype;
  v_parent public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_ligne_parent public.commandes_fournisseurs_lignes%rowtype;
  v_retour record;
  v_quantite_active bigint;
  v_quantite_demandee bigint;
  v_quantite_protegee integer;
  v_quantite_disponible integer;
  v_quantite_a_reintegrer integer;
  v_quantite_restante integer;
  v_regle numeric;
  v_prix numeric;
begin
  select * into v_sous_bon
  from public.commandes_fournisseurs
  where id = p_sous_bon_id
  for update;
  if not found or v_sous_bon.bon_principal_id is null then return; end if;
  select * into v_parent
  from public.commandes_fournisseurs
  where id = v_sous_bon.bon_principal_id
  for update;
  if not found or v_parent.statut = 'ANNULEE'
    or v_parent.archive_le is not null or v_parent.supprime_le is not null then
    raise exception using errcode = '55000',
      message = 'Le bon parent ne permet pas de réintégrer les quantités';
  end if;

  for v_ligne in
    select l.* from public.commandes_fournisseurs_lignes l
    where l.commande_id = v_sous_bon.id
      and exists (
        select 1
        from app_private.paiements_fournisseurs_retours_integrals_lignes retour
        where retour.ligne_initiale_id = l.id
          and retour.quantite_reintegree < retour.quantite_demandee
      )
    order by l.id
    for update
  loop
    select coalesce(sum(
      case p.type when 'PAIEMENT' then pl.quantite else -pl.quantite end
    ), 0)
    into v_quantite_active
    from app_private.paiements_fournisseurs_lignes pl
    join app_private.paiements_fournisseurs p on p.id = pl.paiement_id
    where pl.ligne_id = v_ligne.id and p.bon_id = v_sous_bon.id;

    select coalesce(sum(retour.quantite_demandee - retour.quantite_reintegree), 0)
    into v_quantite_demandee
    from app_private.paiements_fournisseurs_retours_integrals_lignes retour
    where retour.ligne_initiale_id = v_ligne.id;
    if v_quantite_demandee <= 0 then continue; end if;

    v_prix := coalesce(v_ligne.prix_devise, v_ligne.prix_achat);
    v_regle := app_private.montant_regle_ligne(v_ligne.id);
    v_quantite_protegee := greatest(
      v_ligne.qte_recue,
      case when v_regle > 0 and v_prix > 0
        then ceil(v_regle / v_prix)::integer else 0 end,
      case when v_quantite_active > 2147483647 then 2147483647
        else greatest(v_quantite_active, 0)::integer end
    );
    v_quantite_disponible := greatest(
      v_ligne.qte_commandee - v_quantite_protegee, 0
    );
    v_quantite_a_reintegrer := least(
      v_quantite_disponible, v_quantite_demandee::integer
    );
    if v_quantite_a_reintegrer <= 0 then continue; end if;

    select * into v_ligne_parent
    from public.commandes_fournisseurs_lignes
    where commande_id = v_parent.id
      and article_id = v_ligne.article_id
      and code = v_ligne.code
      and prix_achat = v_ligne.prix_achat
      and prix_devise is not distinct from v_ligne.prix_devise
      and photo_commande_url is not distinct from v_ligne.photo_commande_url
    order by id
    limit 1
    for update;
    if found then
      if v_ligne_parent.qte_commandee::bigint + v_quantite_a_reintegrer
        > 2147483647 then
        raise exception using errcode = '22003',
          message = 'Quantité réintégrée trop élevée';
      end if;
      update public.commandes_fournisseurs_lignes
      set qte_commandee = qte_commandee + v_quantite_a_reintegrer
      where id = v_ligne_parent.id;
    else
      insert into public.commandes_fournisseurs_lignes(
        commande_id, article_id, code, produit, qte_commandee, qte_recue,
        prix_achat, prix_devise, photo_commande_url
      ) values (
        v_parent.id, v_ligne.article_id, v_ligne.code, v_ligne.produit,
        v_quantite_a_reintegrer, 0, v_ligne.prix_achat, v_ligne.prix_devise,
        v_ligne.photo_commande_url
      ) returning * into v_ligne_parent;
    end if;

    v_quantite_restante := v_ligne.qte_commandee - v_quantite_a_reintegrer;
    if v_quantite_restante > 0 then
      update public.commandes_fournisseurs_lignes
      set qte_commandee = v_quantite_restante
      where id = v_ligne.id;
    else
      if app_private.montant_regle_ligne(v_ligne.id) <> 0 then
        raise exception using errcode = '55000',
          message = 'La ligne conserve un règlement actif et ne peut pas être déplacée';
      end if;
      update app_private.paiements_fournisseurs_lignes
      set ligne_id = v_ligne_parent.id
      where ligne_id = v_ligne.id;
      update app_private.paiements_fournisseurs_historiques_lignes
      set ligne_id = v_ligne_parent.id
      where ligne_id = v_ligne.id;
      delete from public.commandes_fournisseurs_lignes where id = v_ligne.id;
    end if;

    v_quantite_restante := v_quantite_a_reintegrer;
    for v_retour in
      select retour.remboursement_id, retour.ligne_initiale_id,
        retour.quantite_demandee, retour.quantite_reintegree
      from app_private.paiements_fournisseurs_retours_integrals_lignes retour
      join app_private.paiements_fournisseurs_retours_integrals audit
        on audit.remboursement_id = retour.remboursement_id
      where retour.ligne_initiale_id = v_ligne.id
        and retour.quantite_reintegree < retour.quantite_demandee
      order by audit.created_at, retour.remboursement_id
    loop
      exit when v_quantite_restante <= 0;
      v_quantite_a_reintegrer := least(
        v_quantite_restante,
        v_retour.quantite_demandee - v_retour.quantite_reintegree
      );
      update app_private.paiements_fournisseurs_retours_integrals_lignes
      set quantite_reintegree = quantite_reintegree + v_quantite_a_reintegrer
      where remboursement_id = v_retour.remboursement_id
        and ligne_initiale_id = v_retour.ligne_initiale_id;
      v_quantite_restante := v_quantite_restante - v_quantite_a_reintegrer;
    end loop;
  end loop;

  update public.commandes_fournisseurs b set
    total = (
      select coalesce(sum(l.qte_commandee::bigint * l.prix_achat), 0)::integer
      from public.commandes_fournisseurs_lignes l where l.commande_id = b.id
    ),
    total_devise = (
      select coalesce(sum(
        l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)
      ), 0)
      from public.commandes_fournisseurs_lignes l where l.commande_id = b.id
    ),
    updated_at = clock_timestamp()
  where b.id in (v_parent.id, v_sous_bon.id);
  perform app_private.recalculer_paiement_bons(v_parent.id);
end
$function$;
revoke all on function app_private.reintegrer_quantites_retour_sous_bon(uuid)
  from public, anon, authenticated;

create function app_private.retourner_reglement_fournisseur(
  p_paiement_initial_id uuid, p_cle_operation uuid
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_source app_private.paiements_fournisseurs%rowtype;
  v_existant app_private.paiements_fournisseurs_retours_integrals%rowtype;
  v_ligne_source app_private.paiements_fournisseurs_lignes%rowtype;
  v_ligne_commande public.commandes_fournisseurs_lignes%rowtype;
  v_lignes jsonb;
  v_montant numeric;
  v_bon_principal_id uuid;
  v_resultat jsonb;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_paiement_initial_id is null or p_cle_operation is null
    or p_paiement_initial_id = p_cle_operation then
    raise exception using errcode = '22023', message = 'Règlement ou clé invalide';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_cle_operation::text, 0)
  );
  select * into v_source
  from app_private.paiements_fournisseurs
  where id = p_paiement_initial_id
  for update;
  if not found or v_source.type <> 'PAIEMENT' then
    raise exception using errcode = '22023', message = 'Le règlement initial est introuvable';
  end if;

  select * into v_existant
  from app_private.paiements_fournisseurs_retours_integrals
  where paiement_initial_id = v_source.id
     or remboursement_id = p_cle_operation;
  if found then
    if v_existant.paiement_initial_id = v_source.id
      and v_existant.remboursement_id = p_cle_operation then
      return jsonb_build_object(
        'id', v_existant.remboursement_id,
        'remboursement_de', v_source.id,
        'retour_integral', true
      );
    end if;
    raise exception using errcode = '55000',
      message = 'Ce règlement a déjà été retourné intégralement';
  end if;
  if exists (
    select 1 from app_private.paiements_fournisseurs
    where id = p_cle_operation
  ) then
    raise exception using errcode = '22023',
      message = 'Cette clé correspond déjà à un autre règlement';
  end if;

  select
    jsonb_agg(jsonb_build_object(
      'ligne_id', source_ligne.ligne_id,
      'quantite', source_ligne.quantite,
      'montant', greatest(source_ligne.montant - coalesce(remboursement.montant, 0), 0)
    ) order by source_ligne.code),
    sum(greatest(source_ligne.montant - coalesce(remboursement.montant, 0), 0))
  into v_lignes, v_montant
  from app_private.paiements_fournisseurs_lignes source_ligne
  left join lateral (
    select sum(remboursement_ligne.montant) as montant
    from app_private.paiements_fournisseurs remboursements
    join app_private.paiements_fournisseurs_lignes remboursement_ligne
      on remboursement_ligne.paiement_id = remboursements.id
    where remboursements.remboursement_de = v_source.id
      and remboursement_ligne.ligne_id = source_ligne.ligne_id
  ) remboursement on true
  where source_ligne.paiement_id = v_source.id
    and source_ligne.montant > coalesce(remboursement.montant, 0);
  if v_lignes is null or v_montant is null or v_montant <= 0 then
    raise exception using errcode = '55000',
      message = 'Aucun montant restant à retourner pour ce règlement';
  end if;

  v_resultat := app_private.rembourser_reglement_fournisseur(
    v_source.id, p_cle_operation, v_montant,
    v_source.origine, v_source.compte, v_source.mode, v_lignes
  );
  insert into app_private.paiements_fournisseurs_retours_integrals(
    remboursement_id, paiement_initial_id, auteur, paiement_initial_snapshot
  ) values (
    p_cle_operation, v_source.id, auth.uid(), pg_catalog.to_jsonb(v_source)
  );
  select bon_principal_id into v_bon_principal_id
  from public.commandes_fournisseurs where id = v_source.bon_id;
  if v_bon_principal_id is not null then
    for v_ligne_source in
      select * from app_private.paiements_fournisseurs_lignes
      where paiement_id = v_source.id order by code, ligne_id
    loop
      select * into v_ligne_commande
      from public.commandes_fournisseurs_lignes
      where id = v_ligne_source.ligne_id and commande_id = v_source.bon_id
      for update;
      if not found then
        raise exception using errcode = '55000',
          message = 'La ligne du sous-bon est indisponible pour le retour';
      end if;
      if v_ligne_source.quantite > v_ligne_commande.qte_commandee
        - v_ligne_commande.qte_recue then
        raise exception using errcode = '55000',
          message = 'La quantité liée au règlement ne peut pas être réintégrée car elle a été réceptionnée';
      end if;
      insert into app_private.paiements_fournisseurs_retours_integrals_lignes(
        remboursement_id, ligne_initiale_id, code, produit,
        quantite_demandee, ligne_snapshot
      ) values (
        p_cle_operation, v_ligne_source.ligne_id, v_ligne_source.code,
        v_ligne_commande.produit, v_ligne_source.quantite,
        pg_catalog.to_jsonb(v_ligne_commande)
      );
    end loop;
    perform app_private.reintegrer_quantites_retour_sous_bon(v_source.bon_id);
  end if;
  return v_resultat || jsonb_build_object('retour_integral', true);
end
$function$;
revoke all on function app_private.retourner_reglement_fournisseur(uuid, uuid)
  from public, anon, authenticated;
grant execute on function app_private.retourner_reglement_fournisseur(uuid, uuid)
  to authenticated;

create function public.retourner_reglement_fournisseur(
  p_paiement_initial_id uuid, p_cle_operation uuid
)
returns jsonb language sql security invoker set search_path = ''
as $function$
  select app_private.retourner_reglement_fournisseur(
    p_paiement_initial_id, p_cle_operation
  )
$function$;
revoke all on function public.retourner_reglement_fournisseur(uuid, uuid)
  from public, anon, authenticated;
grant execute on function public.retourner_reglement_fournisseur(uuid, uuid)
  to authenticated;

create or replace function app_private.get_reglements_fournisseur(p_bon_id uuid)
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if not exists (
    select 1 from public.commandes_fournisseurs where id = p_bon_id
  ) then
    raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable';
  end if;
  return query
  select historique.valeur from (
    select p.created_at as date_reglement, p.id, jsonb_build_object(
      'id', p.id, 'reference_reglement', p.id, 'bon_id', p.bon_id,
      'bon_principal_id', b.bon_principal_id,
      'reference', b.reference, 'type', p.type,
      'statut', case when exists (
        select 1
        from app_private.paiements_fournisseurs_retours_integrals retour
        where retour.remboursement_id = p.id
      ) then 'RETOUR_INTEGRAL' else p.type end,
      'montant', p.montant, 'devise', b.devise, 'montant_fcfa', p.montant_fcfa,
      'origine', p.origine, 'compte', p.compte, 'mode', p.mode,
      'auteur', concat_ws(' ', e.prenom, e.nom), 'created_at', p.created_at,
      'mouvement_id', p.mouvement_id, 'remboursement_de', p.remboursement_de,
      'reglement_initial', case when initial.id is null then null else jsonb_build_object(
        'id', initial.id, 'montant', initial.montant,
        'created_at', initial.created_at, 'mode', initial.mode,
        'retourne_integralement', exists (
          select 1 from app_private.paiements_fournisseurs_retours_integrals retour
          where retour.paiement_initial_id = initial.id
        )
      ) end,
      'lignes', (
        select jsonb_agg(jsonb_build_object(
          'ligne_id', pl.ligne_id, 'code', pl.code, 'produit', l.produit,
          'quantite', pl.quantite, 'montant', pl.montant,
          'montant_remboursable', case when p.type = 'PAIEMENT' then
            greatest(pl.montant - coalesce((
              select sum(rpl.montant)
              from app_private.paiements_fournisseurs rp
              join app_private.paiements_fournisseurs_lignes rpl
                on rpl.paiement_id = rp.id
              where rp.remboursement_de = p.id and rpl.ligne_id = pl.ligne_id
            ), 0), 0) else 0 end,
          'photo_commande_url', l.photo_commande_url
        ) order by pl.code)
        from app_private.paiements_fournisseurs_lignes pl
        left join public.commandes_fournisseurs_lignes l on l.id = pl.ligne_id
        where pl.paiement_id = p.id
      )
    ) as valeur
    from app_private.paiements_fournisseurs p
    join public.commandes_fournisseurs b on b.id = p.bon_id
    join public.employes e on e.id = p.employe_id
    left join app_private.paiements_fournisseurs initial
      on initial.id = p.remboursement_de
    where (p.bon_id = p_bon_id or b.bon_principal_id = p_bon_id)
      and not (
        p.type = 'PAIEMENT'
        and exists (
          select 1
          from app_private.paiements_fournisseurs_retours_integrals retour
          where retour.paiement_initial_id = p.id
        )
      )
    union all
    select null::timestamptz, b.id, jsonb_build_object(
      'id', b.id, 'reference_reglement', b.id, 'bon_id', b.id,
      'bon_principal_id', b.bon_principal_id,
      'reference', b.reference, 'type', 'HISTORIQUE', 'statut', 'HISTORIQUE',
      'montant', b.montant_paye_historique, 'devise', b.devise,
      'lignes', (
        select jsonb_agg(jsonb_build_object(
          'ligne_id', h.ligne_id, 'code', l.code, 'produit', l.produit,
          'quantite', l.qte_commandee, 'montant', h.montant,
          'montant_remboursable', 0,
          'photo_commande_url', l.photo_commande_url
        ) order by l.code)
        from app_private.paiements_fournisseurs_historiques_lignes h
        join public.commandes_fournisseurs_lignes l on l.id = h.ligne_id
        where h.bon_id = b.id
      )
    )
    from public.commandes_fournisseurs b
    where (b.id = p_bon_id or b.bon_principal_id = p_bon_id)
      and b.montant_paye_historique > 0
  ) historique
  order by historique.date_reglement desc nulls last, historique.id;
end
$function$;
revoke all on function app_private.get_reglements_fournisseur(uuid)
  from public, anon, authenticated;
grant execute on function app_private.get_reglements_fournisseur(uuid)
  to authenticated;

create or replace function public.annuler_bon_fournisseur(p_commande_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_parent public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_parent_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_simulation public.simulations_objectif%rowtype;
  v_principal_id uuid;
  v_simulation_id uuid;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
  v_cible bigint;
  v_revenu bigint;
  v_cout bigint;
  v_quantite bigint;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select coalesce(b.bon_principal_id, b.id) into v_principal_id
  from public.commandes_fournisseurs b where b.id = p_commande_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  perform 1 from public.commandes_fournisseurs
  where id = v_principal_id for update;
  select * into v_bon from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if v_bon.statut <> 'EN_ATTENTE' then
    raise exception using errcode = '55000',
      message = 'Seul un bon dont la réception est en attente peut être annulé';
  end if;

  if v_bon.bon_principal_id is null then
    update public.commandes_fournisseurs
    set statut = 'ANNULEE', updated_at = now()
    where id = p_commande_id;
    if v_bon.simulation_id is not null then
      perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
      update public.simulations_objectif
      set annulee_le = now(), bon_commande_cree = false
      where id = v_bon.simulation_id;
      update public.objectifs_ca set statut = 'ANNULE'
      where id = (
        select objectif_id from public.simulations_objectif
        where id = v_bon.simulation_id
      );
    end if;
    return jsonb_build_object(
      'statut', 'ANNULEE', 'simulation_id', v_bon.simulation_id
    );
  end if;

  select * into v_parent
  from public.commandes_fournisseurs
  where id = v_bon.bon_principal_id for update;
  if not found or v_parent.statut = 'ANNULEE'
    or v_parent.archive_le is not null or v_parent.supprime_le is not null then
    raise exception using errcode = '55000',
      message = 'Le bon parent ne permet pas de réintégrer les quantités';
  end if;
  if exists (
    select 1 from public.commandes_fournisseurs_lignes
    where commande_id = v_bon.id and qte_recue > 0
  ) then
    raise exception using errcode = '55000',
      message = 'Un sous-bon réceptionné ne peut pas être annulé';
  end if;
  if app_private.montant_regle_bon(v_bon.id) <> 0 then
    raise exception using errcode = '55000',
      message = 'Remboursez intégralement les règlements du sous-bon avant son annulation';
  end if;

  update public.commandes_fournisseurs
  set payee = false, updated_at = clock_timestamp()
  where id = v_parent.id and payee;
  update public.commandes_fournisseurs
  set statut = 'ANNULEE', updated_at = clock_timestamp()
  where id = v_bon.id;

  for v_ligne in
    select * from public.commandes_fournisseurs_lignes
    where commande_id = v_bon.id order by id
  loop
    select * into v_parent_ligne
    from public.commandes_fournisseurs_lignes
    where commande_id = v_parent.id
      and article_id = v_ligne.article_id
      and code = v_ligne.code
      and prix_achat = v_ligne.prix_achat
      and prix_devise is not distinct from v_ligne.prix_devise
      and photo_commande_url is not distinct from v_ligne.photo_commande_url
    order by id
    limit 1
    for update;
    if found then
      if v_parent_ligne.qte_commandee::bigint + v_ligne.qte_commandee > 2147483647 then
        raise exception using errcode = '22003',
          message = 'Quantité réintégrée trop élevée';
      end if;
      update public.commandes_fournisseurs_lignes
      set qte_commandee = qte_commandee + v_ligne.qte_commandee
      where id = v_parent_ligne.id;
    else
      insert into public.commandes_fournisseurs_lignes(
        commande_id, article_id, code, produit, qte_commandee, qte_recue,
        prix_achat, prix_devise, photo_commande_url
      ) values (
        v_parent.id, v_ligne.article_id, v_ligne.code, v_ligne.produit,
        v_ligne.qte_commandee, 0, v_ligne.prix_achat, v_ligne.prix_devise,
        v_ligne.photo_commande_url
      );
    end if;
  end loop;

  update public.commandes_fournisseurs b
  set total = (
        select coalesce(sum(l.qte_commandee::bigint * l.prix_achat), 0)::integer
        from public.commandes_fournisseurs_lignes l where l.commande_id = b.id
      ),
      total_devise = (
        select coalesce(sum(
          l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)
        ), 0)
        from public.commandes_fournisseurs_lignes l where l.commande_id = b.id
      ),
      updated_at = clock_timestamp()
  where b.id = v_parent.id;

  v_simulation_id := v_parent.simulation_id;
  if v_simulation_id is not null then
    select * into v_simulation
    from public.simulations_objectif where id = v_simulation_id for update;
    if not found or v_simulation.annulee_le is not null then
      raise exception using errcode = '55000',
        message = 'La simulation associée est indisponible';
    end if;
    perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
    if exists (
      select 1
      from public.simulations_objectif_lignes sl
      left join (
        select l.code, sum(l.qte_commandee::bigint) as quantite
        from public.commandes_fournisseurs_lignes l
        join public.commandes_fournisseurs b on b.id = l.commande_id
        where (b.id = v_parent.id or b.bon_principal_id = v_parent.id)
          and b.statut <> 'ANNULEE'
        group by l.code
      ) famille on famille.code = sl.code
      where sl.simulation_id = v_simulation_id
        and sl.stock::bigint + coalesce(famille.quantite, 0) > 2147483647
    ) then
      raise exception using errcode = '22003',
        message = 'Quantité de simulation réintégrée trop élevée';
    end if;
    update public.simulations_objectif_lignes sl set
      a_commander = coalesce(famille.quantite, 0)::integer,
      quantite = (sl.stock::bigint + coalesce(famille.quantite, 0))::integer,
      part_cible = (
        (sl.stock::bigint + coalesce(famille.quantite, 0)) * sl.prix_vente
      )::integer,
      par_semaine = (sl.stock::numeric + coalesce(famille.quantite, 0)) * 7
        / (v_simulation.fin - v_simulation.debut + 1),
      cout_total = sl.prix_achat::bigint
        * (sl.stock::bigint + coalesce(famille.quantite, 0)),
      revenu_prevu = sl.prix_vente::bigint
        * (sl.stock::bigint + coalesce(famille.quantite, 0))
    from (
      select sl2.code, sum(l.qte_commandee::bigint) as quantite
      from public.simulations_objectif_lignes sl2
      left join public.commandes_fournisseurs_lignes l on l.code = sl2.code
      left join public.commandes_fournisseurs b on b.id = l.commande_id
      where sl2.simulation_id = v_simulation_id
        and (b.id = v_parent.id or b.bon_principal_id = v_parent.id)
        and b.statut <> 'ANNULEE'
      group by sl2.code
    ) famille
    where sl.simulation_id = v_simulation_id and sl.code = famille.code;
    select sum(part_cible), sum(revenu_prevu), sum(cout_total), sum(quantite)
    into v_cible, v_revenu, v_cout, v_quantite
    from public.simulations_objectif_lignes
    where simulation_id = v_simulation_id;
    if v_cible is null or v_cible <= 0 or v_cible > 2147483647
      or v_revenu > 2147483647 or v_quantite > 2147483647 then
      raise exception using errcode = '22003',
        message = 'Objectif ou quantité de simulation invalide après annulation';
    end if;
    update public.simulations_objectif set
      montant_cible = v_cible::integer,
      cout_achat_total = v_cout,
      revenu_prevu_total = v_revenu::bigint,
      quantite_totale = v_quantite::integer
    where id = v_simulation_id;
    if v_simulation.objectif_id is not null then
      update public.objectifs_ca set montant_cible = v_cible::integer
      where id = v_simulation.objectif_id;
    end if;
    perform pg_catalog.set_config(
      'app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true
    );
  end if;

  perform app_private.recalculer_paiement_bons(v_parent.id);
  return jsonb_build_object(
    'statut', 'ANNULEE',
    'bon_principal_id', v_parent.id,
    'simulation_id', v_simulation_id,
    'quantites_reintegrees', true
  );
end
$function$;
revoke all on function public.annuler_bon_fournisseur(uuid)
  from public, anon, authenticated;
grant execute on function public.annuler_bon_fournisseur(uuid)
  to authenticated;

notify pgrst, 'reload schema';