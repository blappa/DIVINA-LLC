-- Fonction pour vider les données de statistiques

create or replace function public.reinitialiser_statistiques()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if (select role from auth.users where id = auth.uid()) != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut réinitialiser';
  end if;

  -- Réinitialiser les soldes des comptes de trésorerie
  update tresorerie_comptes set solde = 0, derniere_mise_a_jour = now();

  -- Supprimer l'historique des mouvements
  delete from tresorerie_mouvements;
  
  -- Supprimer les ventes (optionnel, à confirmer)
  -- Garder pour l'instant pour ne pas perdre les données de commandes
end;
$$;

revoke all on function public.reinitialiser_statistiques() from public, anon, authenticated;
grant execute on function public.reinitialiser_statistiques() to authenticated;
