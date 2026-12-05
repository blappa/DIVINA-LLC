-- Trigger pour mettre à jour automatiquement les soldes de trésorerie quand une vente est créée/validée

-- Fonction: mettre à jour les soldes après une vente
create or replace function maj_soldes_apres_vente()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
declare
  v_compte_type text;
  v_montant integer;
begin
  -- Vérifier que la vente est validée et pas annulée
  if new.statut = 'ANNULEE' then
    return new;
  end if;

  -- Déterminer le compte de trésorerie selon le mode de paiement
  v_compte_type := coalesce(new.paiement, 'ESPECE');
  
  -- Normaliser MOMO (peut être ORANGE_MONEY ou MOBILE_MONEY)
  if v_compte_type in ('ORANGE_MONEY', 'MOBILE_MONEY') then
    v_compte_type := 'MOMO';
  end if;

  v_montant := new.total;

  -- Si c'est une insertion (nouvelle vente)
  if TG_OP = 'INSERT' then
    -- Ajouter le montant au compte de trésorerie
    update tresorerie_comptes
    set solde = solde + v_montant, updated_at = now()
    where type = v_compte_type;

  -- Si c'est une mise à jour
  elsif TG_OP = 'UPDATE' then
    -- Si la vente était annulée et ne l'est plus, ajouter à nouveau
    if old.statut = 'ANNULEE' and new.statut != 'ANNULEE' then
      update tresorerie_comptes
      set solde = solde + v_montant, updated_at = now()
      where type = v_compte_type;
    -- Si la vente devient annulée, retirer du compte
    elsif old.statut != 'ANNULEE' and new.statut = 'ANNULEE' then
      update tresorerie_comptes
      set solde = solde - old.total, updated_at = now()
      where type = coalesce(old.paiement, 'ESPECE');
    -- Si le paiement a changé, refaire le calcul
    elsif old.paiement is distinct from new.paiement or old.total is distinct from new.total then
      -- Retirer l'ancien montant
      update tresorerie_comptes
      set solde = solde - old.total, updated_at = now()
      where type = coalesce(old.paiement, 'ESPECE');
      -- Ajouter le nouveau montant
      update tresorerie_comptes
      set solde = solde + v_montant, updated_at = now()
      where type = v_compte_type;
    end if;
  end if;

  return new;
end;
$$;

-- Créer le trigger sur la table commandes_vente
drop trigger if exists trigger_maj_soldes_vente on commandes_vente;
create trigger trigger_maj_soldes_vente
after insert or update on commandes_vente
for each row
execute function maj_soldes_apres_vente();

-- Fonction pour recalculer tous les soldes (utile pour les remises en zéro)
create or replace function recalculer_tous_soldes()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Vérifier que l'utilisateur est propriétaire
  if (select role from auth.users where id = auth.uid()) != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut recalculer les soldes';
  end if;

  -- Réinitialiser les soldes
  update tresorerie_comptes set solde = 0;

  -- Recalculer en sommant toutes les ventes non annulées
  update tresorerie_comptes tc
  set solde = (
    select coalesce(sum(cv.total), 0)
    from commandes_vente cv
    where cv.statut != 'ANNULEE'
      and cv.paiement is not distinct from tc.type
  ),
  updated_at = now();

  -- Gérer les MOMO (cas des 'ESPECE' quand le paiement est null)
  update tresorerie_comptes
  set solde = (
    select coalesce(sum(cv.total), 0)
    from commandes_vente cv
    where cv.statut != 'ANNULEE'
      and cv.paiement is null
  ),
  updated_at = now()
  where type = 'ESPECE' and solde = 0;
end;
$$;
