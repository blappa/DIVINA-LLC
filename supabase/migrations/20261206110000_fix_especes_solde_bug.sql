-- Migration 20261206110000: Fix Bug 0 - Espèces solde not updating
-- ============================================================================
-- The issue: when confirming delivery with payment = 'ESPECES',
-- the trigger tries to match against tresorerie_comptes.type = 'ESPECE'
-- This normalization fix handles the ESPECES/ESPECE mapping correctly.

-- Update trigger to properly normalize ESPECES to ESPECE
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
  -- Vérifier que la vente n'est pas annulée
  if new.statut = 'ANNULEE' then
    return new;
  end if;

  -- Déterminer le compte de trésorerie selon le mode de paiement
  v_compte_type := coalesce(new.paiement, 'ESPECE');
  
  -- Normaliser les variantes de ESPECES (input may come as 'ESPECES')
  if v_compte_type = 'ESPECES' then
    v_compte_type := 'ESPECE';
  end if;
  
  -- Normaliser MOMO (peut être ORANGE_MONEY, MOBILE_MONEY, ou MOMO)
  if v_compte_type in ('ORANGE_MONEY', 'MOBILE_MONEY') then
    v_compte_type := 'MOMO';
  end if;

  v_montant := new.total;

  -- Si c'est une insertion (nouvelle vente)
  if TG_OP = 'INSERT' then
    -- Vérifier que le compte existe
    if exists (select 1 from tresorerie_comptes where type = v_compte_type) then
      update tresorerie_comptes
      set solde = solde + v_montant, updated_at = now()
      where type = v_compte_type;
    else
      raise warning 'Compte de trésorerie introuvable pour type: %', v_compte_type;
    end if;

  -- Si c'est une mise à jour
  elsif TG_OP = 'UPDATE' then
    -- Si la vente était annulée et ne l'est plus, ajouter à nouveau
    if old.statut = 'ANNULEE' and new.statut != 'ANNULEE' then
      if exists (select 1 from tresorerie_comptes where type = v_compte_type) then
        update tresorerie_comptes
        set solde = solde + v_montant, updated_at = now()
        where type = v_compte_type;
      end if;
    -- Si la vente devient annulée, retirer du compte
    elsif old.statut != 'ANNULEE' and new.statut = 'ANNULEE' then
      declare
        old_compte_type text := coalesce(old.paiement, 'ESPECE');
      begin
        if old_compte_type = 'ESPECES' then
          old_compte_type := 'ESPECE';
        end if;
        if old_compte_type in ('ORANGE_MONEY', 'MOBILE_MONEY') then
          old_compte_type := 'MOMO';
        end if;
        if exists (select 1 from tresorerie_comptes where type = old_compte_type) then
          update tresorerie_comptes
          set solde = solde - old.total, updated_at = now()
          where type = old_compte_type;
        end if;
      end;
    -- Si le paiement a changé ou le total a changé, refaire le calcul
    elsif old.paiement is distinct from new.paiement or old.total is distinct from new.total then
      declare
        old_compte_type text := coalesce(old.paiement, 'ESPECE');
      begin
        -- Normaliser l'ancien compte
        if old_compte_type = 'ESPECES' then
          old_compte_type := 'ESPECE';
        end if;
        if old_compte_type in ('ORANGE_MONEY', 'MOBILE_MONEY') then
          old_compte_type := 'MOMO';
        end if;
        
        -- Retirer l'ancien montant si le compte existe
        if exists (select 1 from tresorerie_comptes where type = old_compte_type) then
          update tresorerie_comptes
          set solde = solde - old.total, updated_at = now()
          where type = old_compte_type;
        end if;
      end;
      
      -- Ajouter le nouveau montant si le compte existe
      if exists (select 1 from tresorerie_comptes where type = v_compte_type) then
        update tresorerie_comptes
        set solde = solde + v_montant, updated_at = now()
        where type = v_compte_type;
      end if;
    end if;
  end if;

  return new;
end;
$$;

-- Ensure the trigger exists
drop trigger if exists trigger_maj_soldes_vente on commandes_vente;
create trigger trigger_maj_soldes_vente
after insert or update on commandes_vente
for each row
execute function maj_soldes_apres_vente();

-- ============================================================================
-- Also normalize in the enregistrer_mouvement_tresorerie function
-- ============================================================================
create or replace function public.enregistrer_mouvement_tresorerie(
  p_type text,
  p_montant bigint,
  p_compte_source_type text,
  p_compte_dest_type text,
  p_description text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_mouvement_id uuid;
  v_compte_source_normalized text;
  v_compte_dest_normalized text;
begin
  if (select role from auth.users where id = auth.uid()) != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut enregistrer des mouvements';
  end if;

  if p_montant <= 0 then
    raise exception 'Le montant doit être positif';
  end if;

  -- Normalize compte types
  v_compte_source_normalized := p_compte_source_type;
  v_compte_dest_normalized := p_compte_dest_type;
  
  if v_compte_source_normalized = 'ESPECES' then
    v_compte_source_normalized := 'ESPECE';
  end if;
  if v_compte_dest_normalized = 'ESPECES' then
    v_compte_dest_normalized := 'ESPECE';
  end if;

  if p_type = 'VERSEMENT' and (v_compte_source_normalized is not null or v_compte_dest_normalized is null) then
    raise exception 'VERSEMENT: pas de compte_source, compte_dest_type obligatoire';
  end if;

  if p_type = 'RETRAIT' and (v_compte_source_normalized is null or v_compte_dest_normalized is not null) then
    raise exception 'RETRAIT: compte_source_type obligatoire, pas de compte_dest';
  end if;

  if p_type = 'TRANSFERT' and (v_compte_source_normalized is null or v_compte_dest_normalized is null) then
    raise exception 'TRANSFERT: comptes source et destination obligatoires';
  end if;

  -- Enregistrer le mouvement avec normalisation
  insert into tresorerie_mouvements (
    type, montant, compte_source_type, compte_dest_type, description, cree_par
  ) values (
    p_type, p_montant, v_compte_source_normalized, v_compte_dest_normalized, p_description, auth.uid()
  ) returning id into v_mouvement_id;

  -- Mettre à jour les soldes
  if p_type = 'VERSEMENT' then
    update tresorerie_comptes
    set solde = solde + p_montant, updated_at = now()
    where type = v_compte_dest_normalized;
  elsif p_type = 'RETRAIT' then
    update tresorerie_comptes
    set solde = solde - p_montant, updated_at = now()
    where type = v_compte_source_normalized;
  elsif p_type = 'TRANSFERT' then
    update tresorerie_comptes
    set solde = solde - p_montant, updated_at = now()
    where type = v_compte_source_normalized;
    update tresorerie_comptes
    set solde = solde + p_montant, updated_at = now()
    where type = v_compte_dest_normalized;
  end if;

  return v_mouvement_id;
end;
$$;
