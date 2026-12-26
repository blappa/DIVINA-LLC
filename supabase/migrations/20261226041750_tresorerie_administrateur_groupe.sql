create function public.tresorerie_administrateur_groupe(p_groupe_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid()
      and e.actif is true and e.role = 'ADMINISTRATEUR'
  ) then
    raise exception using errcode = '42501', message = 'Administrateur actif requis.';
  end if;
  if p_groupe_id is null or not exists (
    select 1 from public.groupes g where g.id = p_groupe_id
  ) then
    raise exception using errcode = '22023', message = 'Groupe introuvable.';
  end if;

  return jsonb_build_object(
    'soldes', jsonb_build_object(
      'ESPECE', app_private.solde_tresorerie_groupe(p_groupe_id, 'ESPECE'),
      'MOMO', app_private.solde_tresorerie_groupe(p_groupe_id, 'MOMO')
    ),
    'mouvements', (
      select coalesce(jsonb_agg(to_jsonb(x) order by x.date_comptable desc, x.id desc), '[]'::jsonb)
      from (
        select m.id, m.type, m.montant, m.compte_source_type, m.compte_dest_type,
          m.description, m.created_at, m.numero_commande,
          coalesce(d.numero_depense, m.reference_transaction) as numero_depense,
          coalesce(c.cree_le, m.created_at at time zone 'UTC') as date_comptable,
          m.groupe_id
        from public.tresorerie_mouvements m
        left join public.commandes_vente c on c.id = m.commande_id
        left join public.depenses d on d.id = m.depense_id
        where m.groupe_id = p_groupe_id
        order by date_comptable desc, m.id desc
        limit 50
      ) x
    ),
    'retraits', (
      select coalesce(jsonb_agg(to_jsonb(x) order by x.date_retrait desc, x.mouvement_id desc), '[]'::jsonb)
      from (
        select m.id as mouvement_id, c.id as commande_id, c.reference,
          coalesce((select sum(l.quantite) from public.commandes_vente_lignes l
                    where l.commande_id = c.id), 0)::bigint as quantite,
          c.montant_marchandise::bigint as total_vente, c.cree_le as date_commande,
          m.created_at at time zone 'UTC' as date_retrait,
          m.montant as montant_retrait, m.compte_source_type as compte,
          m.description, c.statut, c.cree_par as employe_id,
          nullif(btrim(concat_ws(' ', e.prenom, e.nom)), '') as employe_nom,
          m.groupe_id, g.label as groupe_label
        from public.tresorerie_mouvements m
        join public.commandes_vente c on c.id = m.commande_id
        left join public.employes e on e.id = c.cree_par
        left join public.groupes g on g.id = m.groupe_id
        where m.type = 'RETRAIT' and m.groupe_id = p_groupe_id
          and (c.groupe_id is null or c.groupe_id = p_groupe_id)
      ) x
    ),
    'depenses', (
      select coalesce(jsonb_agg(to_jsonb(x) - 'cree_le' order by x.date_depense desc, x.cree_le desc), '[]'::jsonb)
      from (
        select d.id, d.numero_depense, d.libelle, d.montant, d.date_depense,
          d.statut_validation as statut, d.cree_par as employe_id,
          nullif(btrim(concat_ws(' ', e.prenom, e.nom)), '') as employe_nom,
          dg.groupe_id, g.label as groupe_label, d.created_at as cree_le
        from public.depenses d
        join app_private.dashboard_depenses_groupes dg on dg.depense_id = d.id
        left join public.employes e on e.id = d.cree_par
        left join public.groupes g on g.id = dg.groupe_id
        where dg.groupe_id = p_groupe_id
      ) x
    ),
    'recompenses', (
      select coalesce(jsonb_agg(to_jsonb(x) order by x.date_depense desc, x.depense_id), '[]'::jsonb)
      from (
        select d.depense_id, d.numero_depense, d.libelle, d.montant, d.date_depense,
          d.employe_id, d.employe_nom, d.groupe_id, d.groupe_label, d.compte,
          coalesce((select sum(m.montant) from public.tresorerie_mouvements m
            where m.depense_reference = d.depense_id and m.recompense_depense
              and m.type = 'VERSEMENT' and m.groupe_id = p_groupe_id), 0)::bigint
            as montant_recompense
        from app_private.depenses_recompensees d
        where d.groupe_id = p_groupe_id
      ) x
    )
  );
end
$function$;

revoke all on function public.tresorerie_administrateur_groupe(uuid)
  from public, anon, authenticated;
grant execute on function public.tresorerie_administrateur_groupe(uuid)
  to authenticated;

create function public.enregistrer_mouvement_administrateur_groupe(
  p_groupe_id uuid, p_cle_operation uuid, p_type text, p_montant bigint,
  p_compte_source_type text, p_compte_dest_type text, p_description text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_existant public.tresorerie_mouvements%rowtype;
  v_id uuid;
begin
  if auth.uid() is null or not exists (
    select 1 from public.employes e
    where e.auth_user_id = auth.uid()
      and e.actif is true and e.role = 'ADMINISTRATEUR'
  ) then
    raise exception using errcode = '42501', message = 'Administrateur actif requis.';
  end if;
  if p_groupe_id is null or not exists (
    select 1 from public.groupes g where g.id = p_groupe_id
  ) then
    raise exception using errcode = '22023', message = 'Groupe introuvable.';
  end if;
  if p_cle_operation is null or p_montant is null or p_montant <= 0
    or p_type is null or p_type not in ('VERSEMENT', 'RETRAIT', 'TRANSFERT')
    or p_description is null then
    raise exception using errcode = '22023', message = 'Mouvement invalide';
  end if;
  if (p_type = 'VERSEMENT' and (p_compte_source_type is not null or p_compte_dest_type is null))
    or (p_type = 'RETRAIT' and (p_compte_source_type is null or p_compte_dest_type is not null))
    or (p_type = 'TRANSFERT' and (p_compte_source_type is null or p_compte_dest_type is null
      or p_compte_source_type = p_compte_dest_type))
    or (p_compte_source_type is not null and p_compte_source_type not in ('ESPECE', 'MOMO'))
    or (p_compte_dest_type is not null and p_compte_dest_type not in ('ESPECE', 'MOMO')) then
    raise exception using errcode = '22023', message = 'Comptes du mouvement invalides';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(
    pg_catalog.hashtextextended(p_cle_operation::text, 0)
  );
  select * into v_existant from public.tresorerie_mouvements
  where cle_operation = p_cle_operation;
  if found then
    if v_existant.cree_par is distinct from auth.uid()
      or v_existant.groupe_id is distinct from p_groupe_id
      or v_existant.type is distinct from p_type
      or v_existant.montant is distinct from p_montant
      or v_existant.compte_source_type is distinct from p_compte_source_type
      or v_existant.compte_dest_type is distinct from p_compte_dest_type
      or v_existant.description is distinct from p_description then
      raise exception using errcode = '22023',
        message = 'Cette clé correspond déjà à un autre mouvement';
    end if;
    return v_existant.id;
  end if;
  perform app_private.verifier_groupe_nouvelle_operation(p_groupe_id);

  perform id from public.tresorerie_comptes
  where type in (p_compte_source_type, p_compte_dest_type)
  order by id for update;
  update public.tresorerie_comptes
  set solde = solde - p_montant, updated_at = now()
  where type = p_compte_source_type;
  if p_compte_source_type is not null and not found then
    raise exception using errcode = 'P0002', message = 'Compte de trésorerie introuvable';
  end if;
  update public.tresorerie_comptes
  set solde = solde + p_montant, updated_at = now()
  where type = p_compte_dest_type;
  if p_compte_dest_type is not null and not found then
    raise exception using errcode = 'P0002', message = 'Compte de trésorerie introuvable';
  end if;

  insert into public.tresorerie_mouvements (
    type, montant, compte_source_type, compte_dest_type, description,
    cree_par, cle_operation, groupe_id
  ) values (
    p_type, p_montant, p_compte_source_type, p_compte_dest_type, p_description,
    auth.uid(), p_cle_operation, p_groupe_id
  ) returning id into v_id;
  return v_id;
end
$function$;

revoke all on function public.enregistrer_mouvement_administrateur_groupe(
  uuid, uuid, text, bigint, text, text, text
) from public, anon, authenticated;
grant execute on function public.enregistrer_mouvement_administrateur_groupe(
  uuid, uuid, text, bigint, text, text, text
) to authenticated;

notify pgrst, 'reload schema';
