create or replace function public.proteger_paiement_commande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (tg_op = 'INSERT' and new.paiement is not null)
    or (tg_op = 'UPDATE' and new.paiement is distinct from old.paiement) then
    if auth.uid() is null then
      raise exception using errcode = '42501', message = 'Employé non autorisé';
    end if;
    if public.current_employe_role() = 'PROPRIETAIRE' then
      return new;
    end if;
    if tg_op = 'UPDATE'
      and old.statut = 'A_VALIDER'
      and new.statut = 'A_VALIDER'
      and exists (
        select 1 from public.employes e
        where e.id = public.current_employe_id()
          and e.auth_user_id = auth.uid()
          and e.role = 'GESTIONNAIRE' and e.actif
      ) then
      return new;
    end if;
    raise exception using errcode = '42501',
      message = 'Modification du mode de paiement non autorisée';
  end if;
  return new;
end
$$;

create function public.modifier_paiement_commande_a_valider(
  p_commande_id uuid, p_paiement text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or not exists (
    select 1 from public.employes e
    where e.id = public.current_employe_id()
      and e.auth_user_id = auth.uid()
      and e.role = 'GESTIONNAIRE' and e.actif
  ) then
    raise exception using errcode = '42501', message = 'Gestionnaire non autorisé';
  end if;
  if p_paiement is null or p_paiement not in ('ESPECES', 'MOMO', 'ORANGE_MONEY') then
    raise exception using errcode = '22023', message = 'Mode de paiement invalide';
  end if;
  update public.commandes_vente
  set paiement = p_paiement
  where id = p_commande_id and statut = 'A_VALIDER';
  if not found then
    raise exception using errcode = '55000',
      message = 'Cette commande n’attend plus une validation';
  end if;
end
$$;

revoke all on function public.modifier_paiement_commande_a_valider(uuid, text)
  from public, anon, authenticated;
grant execute on function public.modifier_paiement_commande_a_valider(uuid, text)
  to authenticated;

notify pgrst, 'reload schema';