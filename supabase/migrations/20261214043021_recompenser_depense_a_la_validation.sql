create function public.valider_depense_avec_recompense(p_depense_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;

  update public.depenses
  set recompensee = true,
      statut_validation = 'VALIDEE',
      validee_par_proprietaire = v_employe,
      validee_le_proprietaire = now()
  where id = p_depense_id
    and statut_validation in ('EN_ATTENTE_GESTIONNAIRE', 'EN_ATTENTE_PROPRIETAIRE')
    and refusee_par is null and refusee_le is null and motif_refus is null;

  if not found then
    raise exception using errcode = '55000',
      message = 'La dépense est déjà traitée ou inaccessible';
  end if;
end
$function$;

revoke all on function public.valider_depense_avec_recompense(uuid)
  from public, anon, authenticated;
grant execute on function public.valider_depense_avec_recompense(uuid)
  to authenticated;

create function public.obtenir_recompenses_depenses_personnelles()
returns table(depense_id uuid, montant_recompense bigint)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null
    or coalesce(public.current_employe_role(), '') not in ('GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
  select d.depense_id, coalesce(sum(m.montant), 0)::bigint
  from app_private.depenses_recompensees d
  left join public.tresorerie_mouvements m
    on m.depense_reference = d.depense_id
    and m.recompense_depense and m.type = 'VERSEMENT'
  where d.employe_id = v_employe
  group by d.depense_id
  order by d.depense_id;
end
$function$;
revoke all on function public.obtenir_recompenses_depenses_personnelles()
  from public, anon, authenticated;
grant execute on function public.obtenir_recompenses_depenses_personnelles()
  to authenticated;

notify pgrst, 'reload schema';