-- ============================================================================
-- Migration: Corriger les vérifications de rôle dans les fonctions trésorerie
-- Date: 2026-12-05
-- Description: Utiliser public.current_employe_role() au lieu de chercher dans auth.users
-- ============================================================================

-- Fonction: obtenir les soldes actuels des comptes (corrigée)
create or replace function obtenir_soldes_comptes()
returns table (type text, solde bigint)
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.current_employe_role() != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut voir les soldes';
  end if;

  return query
  select tresorerie_comptes.type, tresorerie_comptes.solde
  from tresorerie_comptes
  order by type;
end;
$$;

-- Fonction: obtenir l'historique des mouvements (corrigée)
create or replace function obtenir_historique_mouvements(p_limite int default 50)
returns table (
  id uuid,
  type text,
  montant bigint,
  compte_source_type text,
  compte_dest_type text,
  description text,
  created_at timestamp
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.current_employe_role() != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut voir l''historique';
  end if;

  return query
  select tresorerie_mouvements.id,
         tresorerie_mouvements.type,
         tresorerie_mouvements.montant,
         tresorerie_mouvements.compte_source_type,
         tresorerie_mouvements.compte_dest_type,
         tresorerie_mouvements.description,
         tresorerie_mouvements.created_at
  from tresorerie_mouvements
  order by created_at desc
  limit p_limite;
end;
$$;

-- Fonction: enregistrer un mouvement de trésorerie (corrigée)
create or replace function enregistrer_mouvement_tresorerie(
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
begin
  if public.current_employe_role() != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut enregistrer des mouvements';
  end if;

  if p_montant <= 0 then
    raise exception 'Le montant doit être positif';
  end if;

  if p_type = 'VERSEMENT' and (p_compte_source_type is not null or p_compte_dest_type is null) then
    raise exception 'VERSEMENT: pas de compte_source, compte_dest_type obligatoire';
  end if;

  if p_type = 'RETRAIT' and (p_compte_source_type is null or p_compte_dest_type is not null) then
    raise exception 'RETRAIT: compte_source_type obligatoire, pas de compte_dest';
  end if;

  if p_type = 'TRANSFERT' and (p_compte_source_type is null or p_compte_dest_type is null) then
    raise exception 'TRANSFERT: comptes source et destination obligatoires';
  end if;

  -- Enregistrer le mouvement
  insert into tresorerie_mouvements (
    type, montant, compte_source_type, compte_dest_type, description, cree_par
  ) values (
    p_type, p_montant, p_compte_source_type, p_compte_dest_type, p_description, auth.uid()
  ) returning id into v_mouvement_id;

  -- Mettre à jour les soldes
  if p_type = 'VERSEMENT' then
    update tresorerie_comptes
    set solde = solde + p_montant, updated_at = now()
    where type = p_compte_dest_type;
  elsif p_type = 'RETRAIT' then
    update tresorerie_comptes
    set solde = solde - p_montant, updated_at = now()
    where type = p_compte_source_type;
  elsif p_type = 'TRANSFERT' then
    update tresorerie_comptes
    set solde = solde - p_montant, updated_at = now()
    where type = p_compte_source_type;
    update tresorerie_comptes
    set solde = solde + p_montant, updated_at = now()
    where type = p_compte_dest_type;
  end if;

  return v_mouvement_id;
end;
$$;

-- Fonction: initialiser les comptes de trésorerie (corrigée)
create or replace function public.initialiser_comptes_tresorerie()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.current_employe_role() != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut initialiser';
  end if;
  insert into tresorerie_comptes (type, solde) values ('ESPECE', 0), ('MOMO', 0)
  on conflict (type) do nothing;
end;
$$;
