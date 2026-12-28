create or replace function public.tresorerie_administrateur_groupe(p_groupe_id uuid)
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
          coalesce(m.date_comptable, c.cree_le, ip.date_paiement::timestamp at time zone 'Africa/Douala', idp.date_depense::timestamp at time zone 'Africa/Douala', m.created_at at time zone 'UTC') as date_comptable,
          m.groupe_id, m.source_transaction, m.reference_transaction,
          m.immobilier_proprietaire_id, m.immobilier_paiement_id,
          m.immobilier_depense_id, l.id as locataire_id,
          concat_ws(' ', l.prenom, l.nom) as locataire,
          i.id as immeuble_id, i.nom as immeuble,
          u.id as logement_id, u.reference as logement,
          ip.nature as nature_versement, ip.mode_paiement
        from public.tresorerie_mouvements m
        left join public.commandes_vente c on c.id = m.commande_id
        left join public.depenses d on d.id = m.depense_id
        left join public.immobilier_paiements ip on ip.id = m.immobilier_paiement_id
          and ip.proprietaire_id = m.immobilier_proprietaire_id
        left join public.immobilier_depenses idp on idp.id = m.immobilier_depense_id
          and idp.proprietaire_id = m.immobilier_proprietaire_id
        left join public.immobilier_locataires l on l.id = ip.locataire_id
          and l.proprietaire_id = ip.proprietaire_id
        left join public.immobilier_logements u on u.id = coalesce(ip.logement_id, idp.logement_id)
          and u.proprietaire_id = m.immobilier_proprietaire_id
        left join public.immobilier_immeubles i on i.id = coalesce(u.immeuble_id, idp.immeuble_id)
          and i.proprietaire_id = m.immobilier_proprietaire_id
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

notify pgrst, 'reload schema';
