create function public.dashboard_administrateur_groupe(p_groupe_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_jour date := (now() at time zone 'Africa/Douala')::date;
  v_mois date := date_trunc('month', now() at time zone 'Africa/Douala')::date;
  v_debut timestamptz;
  v_fin timestamptz;
  v_ventes_jour bigint;
  v_cout_jour bigint;
  v_ventes_mois bigint;
  v_cout_mois bigint;
  v_depenses_jour bigint;
  v_depenses_mois bigint;
  v_recompenses_jour bigint;
  v_sans_groupe bigint;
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

  v_debut := v_mois::timestamp at time zone 'Africa/Douala';
  v_fin := (v_jour + 1)::timestamp at time zone 'Africa/Douala';

  if exists (
    select 1
    from public.ventes v
    join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where vg.groupe_id = p_groupe_id and v.annulee_le is null
      and coalesce(c.cree_le, v.created_at) >= v_debut
      and coalesce(c.cree_le, v.created_at) < v_fin
      and (v.total is null or v.total < 0 or v.cout is null or v.cout < 0)
  ) then
    raise exception using errcode = '22023', message = 'Montant de vente invalide.';
  end if;

  select
    coalesce(sum(v.total) filter (
      where coalesce(c.cree_le, v.created_at) >=
        (v_jour::timestamp at time zone 'Africa/Douala')), 0),
    coalesce(sum(v.cout) filter (
      where coalesce(c.cree_le, v.created_at) >=
        (v_jour::timestamp at time zone 'Africa/Douala')), 0),
    coalesce(sum(v.total), 0), coalesce(sum(v.cout), 0)
  into v_ventes_jour, v_cout_jour, v_ventes_mois, v_cout_mois
  from public.ventes v
  join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
  left join public.commandes_vente c on c.id = v.commande_vente_id
  where vg.groupe_id = p_groupe_id and v.annulee_le is null
    and coalesce(c.cree_le, v.created_at) >= v_debut
    and coalesce(c.cree_le, v.created_at) < v_fin;

  if exists (
    select 1
    from public.depenses d
    join app_private.dashboard_depenses_groupes dg on dg.depense_id = d.id
    where dg.groupe_id = p_groupe_id and d.statut_validation = 'VALIDEE'
      and d.date_depense between v_mois and v_jour
      and (d.montant is null or d.montant < 0
        or (d.recompensee and not exists (
          select 1 from public.tresorerie_mouvements m
          where m.depense_reference = d.id
            and m.recompense_depense and m.type = 'VERSEMENT'
        )))
  ) then
    raise exception using errcode = '22023', message = 'Montant de dépense ou récompense indisponible.';
  end if;

  select coalesce(sum(d.montant) filter (where d.date_depense = v_jour), 0),
    coalesce(sum(d.montant), 0)
  into v_depenses_jour, v_depenses_mois
  from public.depenses d
  join app_private.dashboard_depenses_groupes dg on dg.depense_id = d.id
  where dg.groupe_id = p_groupe_id and d.statut_validation = 'VALIDEE'
    and d.date_depense between v_mois and v_jour;

  select coalesce(sum(m.montant), 0)
  into v_recompenses_jour
  from public.depenses d
  join app_private.dashboard_depenses_groupes dg on dg.depense_id = d.id
  join public.tresorerie_mouvements m on m.depense_reference = d.id
    and m.recompense_depense and m.type = 'VERSEMENT'
  where dg.groupe_id = p_groupe_id and d.statut_validation = 'VALIDEE'
    and d.recompensee and d.date_depense = v_jour;

  select
    (select count(*) from public.ventes v
      left join app_private.dashboard_ventes_groupes vg on vg.vente_id = v.id
      left join public.commandes_vente c on c.id = v.commande_vente_id
      where vg.groupe_id is null and v.annulee_le is null
        and coalesce(c.cree_le, v.created_at) >= v_debut
        and coalesce(c.cree_le, v.created_at) < v_fin)
    +
    (select count(*) from public.depenses d
      left join app_private.dashboard_depenses_groupes dg on dg.depense_id = d.id
      where dg.groupe_id is null and d.statut_validation = 'VALIDEE'
        and d.date_depense between v_mois and v_jour)
  into v_sans_groupe;

  return jsonb_build_object(
    'ventes_jour', v_ventes_jour, 'cout_jour', v_cout_jour,
    'depenses_jour', v_depenses_jour, 'recompenses_jour', v_recompenses_jour,
    'ventes_mois', v_ventes_mois, 'cout_mois', v_cout_mois,
    'depenses_mois', v_depenses_mois, 'operations_sans_groupe', v_sans_groupe
  );
end
$function$;

revoke all on function public.dashboard_administrateur_groupe(uuid)
  from public, anon, authenticated;
grant execute on function public.dashboard_administrateur_groupe(uuid)
  to authenticated;