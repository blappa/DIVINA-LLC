alter table app_private.paiements_fournisseurs
  add column remboursement_de uuid
    references app_private.paiements_fournisseurs(id) on delete restrict,
  add constraint paiements_fournisseurs_remboursement_source
    check (remboursement_de is null or type = 'REMBOURSEMENT');

create index paiements_fournisseurs_remboursement_source_idx
  on app_private.paiements_fournisseurs(remboursement_de)
  where remboursement_de is not null;

create function app_private.verifier_remboursement_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_source_id uuid;
begin
  if new.type <> 'REMBOURSEMENT' then return new; end if;
  v_source_id := nullif(
    pg_catalog.current_setting('app_private.remboursement_initial', true), ''
  )::uuid;
  if v_source_id is null or not exists (
    select 1 from app_private.paiements_fournisseurs p
    where p.id = v_source_id and p.type = 'PAIEMENT' and p.bon_id = new.bon_id
  ) then
    raise exception using errcode = '55000',
      message = 'Un remboursement doit être associé à un règlement initial';
  end if;
  if new.remboursement_de is not null and new.remboursement_de <> v_source_id then
    raise exception using errcode = '22023',
      message = 'Le remboursement est associé à un autre règlement initial';
  end if;
  new.remboursement_de := v_source_id;
  return new;
end
$function$;
revoke all on function app_private.verifier_remboursement_fournisseur()
  from public, anon, authenticated;
create trigger verifier_remboursement_fournisseur
before insert or update of remboursement_de on app_private.paiements_fournisseurs
for each row execute function app_private.verifier_remboursement_fournisseur();

create function app_private.rembourser_reglement_fournisseur(
  p_paiement_initial_id uuid,
  p_cle_operation uuid,
  p_montant numeric,
  p_origine text,
  p_compte text,
  p_mode text,
  p_lignes jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_source app_private.paiements_fournisseurs%rowtype;
  v_source_ligne app_private.paiements_fournisseurs_lignes%rowtype;
  v_existant app_private.paiements_fournisseurs%rowtype;
  v_element jsonb;
  v_rembourse numeric;
  v_montant numeric;
  v_quantite integer;
  v_resultat jsonb;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_paiement_initial_id is null or p_cle_operation is null
    or p_cle_operation = p_paiement_initial_id then
    raise exception using errcode = '22023', message = 'Règlement initial ou clé invalide';
  end if;
  select * into v_source
  from app_private.paiements_fournisseurs
  where id = p_paiement_initial_id
  for update;
  if not found or v_source.type <> 'PAIEMENT' then
    raise exception using errcode = '22023', message = 'Le règlement initial est introuvable';
  end if;
  select * into v_existant
  from app_private.paiements_fournisseurs
  where id = p_cle_operation;
  if found and (
    v_existant.type <> 'REMBOURSEMENT'
    or v_existant.bon_id is distinct from v_source.bon_id
    or v_existant.remboursement_de is distinct from v_source.id
  ) then
    raise exception using errcode = '22023',
      message = 'Cette clé correspond déjà à un autre règlement';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Ligne de remboursement invalide';
  end if;
  if jsonb_array_length(p_lignes) = 0 or exists (
      select 1
      from jsonb_array_elements(p_lignes) i(value)
      where jsonb_typeof(i.value) is distinct from 'object'
        or coalesce(i.value ->> 'ligne_id', '') !~
          '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
        or coalesce(i.value ->> 'quantite', '') !~ '^[0-9]{1,10}$'
        or coalesce(i.value ->> 'montant', '') !~ '^[0-9]+(\.[0-9]{1,6})?$'
    ) then
    raise exception using errcode = '22023', message = 'Ligne de remboursement invalide';
  end if;

  for v_element in select value from jsonb_array_elements(p_lignes) loop
    select * into v_source_ligne
    from app_private.paiements_fournisseurs_lignes
    where paiement_id = v_source.id
      and ligne_id = (v_element ->> 'ligne_id')::uuid;
    if not found then
      raise exception using errcode = '22023',
        message = 'La ligne ne figure pas dans le règlement initial';
    end if;
    v_montant := (v_element ->> 'montant')::numeric;
    v_quantite := (v_element ->> 'quantite')::integer;
    select coalesce(sum(pl.montant), 0)
    into v_rembourse
    from app_private.paiements_fournisseurs p
    join app_private.paiements_fournisseurs_lignes pl on pl.paiement_id = p.id
    where p.remboursement_de = v_source.id
      and p.id <> p_cle_operation
      and pl.ligne_id = v_source_ligne.ligne_id;
    if v_montant <= 0 or v_quantite <= 0
      or v_montant > v_source_ligne.montant - v_rembourse
      or v_quantite > v_source_ligne.quantite then
      raise exception using errcode = '22023',
        message = 'Le remboursement dépasse le règlement initial';
    end if;
  end loop;

  perform pg_catalog.set_config(
    'app_private.remboursement_initial', v_source.id::text, true
  );
  v_resultat := app_private.enregistrer_reglement_fournisseur(
    v_source.bon_id, p_cle_operation, 'REMBOURSEMENT', p_montant,
    p_origine, p_compte, p_mode, p_lignes
  );
  update app_private.paiements_fournisseurs
  set remboursement_de = v_source.id
  where id = p_cle_operation
    and type = 'REMBOURSEMENT'
    and bon_id = v_source.bon_id
    and (remboursement_de is null or remboursement_de = v_source.id);
  if not found then
    raise exception using errcode = '55000',
      message = 'Impossible d’associer le remboursement au règlement initial';
  end if;
  perform pg_catalog.set_config('app_private.remboursement_initial', '', true);
  return v_resultat || jsonb_build_object('remboursement_de', v_source.id);
end
$function$;
revoke all on function app_private.rembourser_reglement_fournisseur(
  uuid, uuid, numeric, text, text, text, jsonb
) from public, anon, authenticated;
grant execute on function app_private.rembourser_reglement_fournisseur(
  uuid, uuid, numeric, text, text, text, jsonb
) to authenticated;

create function public.rembourser_reglement_fournisseur(
  p_paiement_initial_id uuid,
  p_cle_operation uuid,
  p_montant numeric,
  p_origine text,
  p_compte text,
  p_mode text,
  p_lignes jsonb
)
returns jsonb language sql security invoker set search_path = ''
as $function$
  select app_private.rembourser_reglement_fournisseur(
    p_paiement_initial_id, p_cle_operation, p_montant,
    p_origine, p_compte, p_mode, p_lignes
  )
$function$;
revoke all on function public.rembourser_reglement_fournisseur(
  uuid, uuid, numeric, text, text, text, jsonb
) from public, anon, authenticated;
grant execute on function public.rembourser_reglement_fournisseur(
  uuid, uuid, numeric, text, text, text, jsonb
) to authenticated;

create or replace function public.enregistrer_reglement_fournisseur(
  p_bon_id uuid, p_cle_operation uuid, p_type text, p_montant numeric,
  p_origine text, p_compte text, p_mode text, p_lignes jsonb
)
returns jsonb language plpgsql security invoker set search_path = ''
as $function$
begin
  if p_type = 'REMBOURSEMENT' then
    raise exception using errcode = '42501',
      message = 'Utilisez le remboursement lié à un règlement initial';
  end if;
  return app_private.enregistrer_reglement_fournisseur(
    p_bon_id, p_cle_operation, p_type, p_montant,
    p_origine, p_compte, p_mode, p_lignes
  );
end
$function$;
revoke all on function public.enregistrer_reglement_fournisseur(
  uuid, uuid, text, numeric, text, text, text, jsonb
) from public, anon, authenticated;
grant execute on function public.enregistrer_reglement_fournisseur(
  uuid, uuid, text, numeric, text, text, text, jsonb
) to authenticated;

create or replace function app_private.get_reglements_fournisseur(p_bon_id uuid)
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if not exists (select 1 from public.commandes_fournisseurs where id = p_bon_id) then
    raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable';
  end if;
  return query
  select historique.valeur from (
    select p.created_at as date_reglement, p.id, jsonb_build_object(
      'id', p.id, 'bon_id', p.bon_id, 'reference', b.reference, 'type', p.type,
      'montant', p.montant, 'devise', b.devise, 'montant_fcfa', p.montant_fcfa,
      'origine', p.origine, 'compte', p.compte, 'mode', p.mode,
      'auteur', concat_ws(' ', e.prenom, e.nom), 'created_at', p.created_at,
      'mouvement_id', p.mouvement_id, 'remboursement_de', p.remboursement_de,
      'reglement_initial', case when initial.id is null then null else jsonb_build_object(
        'id', initial.id, 'montant', initial.montant,
        'created_at', initial.created_at, 'mode', initial.mode
      ) end,
      'lignes', (
        select jsonb_agg(jsonb_build_object(
          'ligne_id', pl.ligne_id, 'code', pl.code, 'produit', l.produit,
          'quantite', pl.quantite, 'montant', pl.montant,
          'montant_remboursable', case when p.type = 'PAIEMENT' then
            greatest(pl.montant - coalesce((
              select sum(rpl.montant)
              from app_private.paiements_fournisseurs rp
              join app_private.paiements_fournisseurs_lignes rpl on rpl.paiement_id = rp.id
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
    left join app_private.paiements_fournisseurs initial on initial.id = p.remboursement_de
    where p.bon_id = p_bon_id or b.bon_principal_id = p_bon_id
    union all
    select null::timestamptz, b.id, jsonb_build_object(
      'bon_id', b.id, 'reference', b.reference, 'type', 'HISTORIQUE',
      'montant', b.montant_paye_historique, 'devise', b.devise,
      'lignes', (
        select jsonb_agg(jsonb_build_object(
          'ligne_id', h.ligne_id, 'code', l.code, 'produit', l.produit,
          'montant', h.montant, 'montant_remboursable', 0,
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