drop policy depenses_read_manager_or_owner on public.depenses;
drop policy depenses_validate_gestionnaire on public.depenses;
create policy depenses_read_profils on public.depenses
  for select to authenticated
  using (
    (select public.current_employe_role()) = 'PROPRIETAIRE'
    or (
      (select public.current_employe_role()) in ('GESTIONNAIRE', 'VENDEUR')
      and cree_par = (select public.current_employe_id())
    )
    or (
      (select public.current_employe_role()) = 'GESTIONNAIRE'
      and statut_validation = 'EN_ATTENTE_GESTIONNAIRE'
      and cree_par is distinct from (select public.current_employe_id())
    )
  );

create function public.traiter_depense_gestionnaire(
  p_depense_id uuid, p_approuver boolean, p_motif text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'GESTIONNAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au gestionnaire';
  end if;
  if p_approuver is null or (not p_approuver and nullif(btrim(p_motif), '') is null) then
    raise exception using errcode = '22023', message = 'Motif de refus obligatoire';
  end if;
  update public.depenses
  set statut_validation = case when p_approuver then 'EN_ATTENTE_PROPRIETAIRE' else 'REFUSEE' end,
      validee_par_gestionnaire = v_employe,
      validee_le_gestionnaire = now(),
      refusee_par = case when p_approuver then null else v_employe end,
      refusee_le = case when p_approuver then null else now() end,
      motif_refus = case when p_approuver then null else btrim(p_motif) end
  where id = p_depense_id
    and statut_validation = 'EN_ATTENTE_GESTIONNAIRE'
    and cree_par is distinct from v_employe;
  if not found then
    raise exception using errcode = '55000', message = 'Dépense déjà traitée ou inaccessible';
  end if;
end
$$;
revoke all on function public.traiter_depense_gestionnaire(uuid, boolean, text)
  from public, anon, authenticated;
grant execute on function public.traiter_depense_gestionnaire(uuid, boolean, text)
  to authenticated;