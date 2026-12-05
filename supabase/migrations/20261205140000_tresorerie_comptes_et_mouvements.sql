-- Comptes de trésorerie: Espèce et MoMo (Orange Money + Mobile Money)
-- Chaque compte a un solde enregistré au moment des ventes et des mouvements

create table if not exists tresorerie_comptes (
  id uuid primary key default gen_random_uuid(),
  type text not null check (type in ('ESPECE', 'MOMO')), -- ESPECE, MOMO
  solde bigint not null default 0, -- En francs
  derniere_mise_a_jour timestamp not null default now(),
  created_at timestamp not null default now(),
  updated_at timestamp not null default now()
);

-- Enregistrement des mouvements de trésorerie (versements, retraits, transferts)
create table if not exists tresorerie_mouvements (
  id uuid primary key default gen_random_uuid(),
  type text not null check (type in ('VERSEMENT', 'RETRAIT', 'TRANSFERT')), -- VERSEMENT (vente), RETRAIT, TRANSFERT (cash->momo)
  montant bigint not null, -- Toujours positif; le type indique direction
  compte_source_type text, -- Null pour VERSEMENT, type du compte pour RETRAIT/TRANSFERT
  compte_dest_type text, -- Null pour RETRAIT, type du compte destination pour TRANSFERT
  description text, -- Ex: "Vente article X" ou "Transfert espèce vers MoMo"
  reference_vente_id uuid references commandes_vente(id) on delete set null, -- Lien à la vente si applicable
  cree_par uuid not null references auth.users(id) on delete restrict,
  created_at timestamp not null default now()
);

-- RLS: uniquement PROPRIETAIRE peut voir et modifier
alter table tresorerie_comptes enable row level security;
alter table tresorerie_mouvements enable row level security;

create policy "tresorerie_comptes_proprietaire" on tresorerie_comptes
  for all
  using (
    (select role from auth.users where id = auth.uid()) = 'PROPRIETAIRE'
  )
  with check (
    (select role from auth.users where id = auth.uid()) = 'PROPRIETAIRE'
  );

create policy "tresorerie_mouvements_proprietaire" on tresorerie_mouvements
  for all
  using (
    (select role from auth.users where id = auth.uid()) = 'PROPRIETAIRE'
  )
  with check (
    (select role from auth.users where id = auth.uid()) = 'PROPRIETAIRE'
  );

-- Fonction: enregistrer un mouvement de trésorerie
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
  if (select role from auth.users where id = auth.uid()) != 'PROPRIETAIRE' then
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

-- Fonction: obtenir les soldes actuels des comptes
create or replace function obtenir_soldes_comptes()
returns table (type text, solde bigint)
language plpgsql
security definer
set search_path = public
as $$
begin
  if (select role from auth.users where id = auth.uid()) != 'PROPRIETAIRE' then
    raise exception 'Seul le propriétaire peut voir les soldes';
  end if;

  return query
  select tresorerie_comptes.type, tresorerie_comptes.solde
  from tresorerie_comptes
  order by type;
end;
$$;

-- Fonction: obtenir l'historique des mouvements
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
  if (select role from auth.users where id = auth.uid()) != 'PROPRIETAIRE' then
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

-- Données initiales: créer les deux comptes s'ils n'existent pas
insert into tresorerie_comptes (type, solde) values
  ('ESPECE', 0),
  ('MOMO', 0)
on conflict do nothing;
