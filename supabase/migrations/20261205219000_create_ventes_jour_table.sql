-- Create ventes_jour table if it doesn't exist
-- This table tracks daily sales statistics

create table if not exists public.ventes_jour (
  id bigserial primary key,
  date date not null unique,
  total numeric default 0,
  nombre_commandes integer default 0,
  marge_total numeric default 0,
  profit_total numeric default 0,
  created_at timestamptz default now(),
  updated_at timestamptz default now()
);

-- Enable RLS
alter table public.ventes_jour enable row level security;

-- Create policy to allow reading
drop policy if exists ventes_jour_read on public.ventes_jour;
create policy ventes_jour_read
  on public.ventes_jour for select to authenticated
  using (
    public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
  );

-- Create indexes
create index if not exists idx_ventes_jour_date on public.ventes_jour(date);

comment on table public.ventes_jour is 'Daily sales statistics';
comment on column public.ventes_jour.date is 'Date of the sales day';
comment on column public.ventes_jour.total is 'Total revenue for the day';
comment on column public.ventes_jour.nombre_commandes is 'Number of orders for the day';
comment on column public.ventes_jour.marge_total is 'Total margin for the day';
comment on column public.ventes_jour.profit_total is 'Total profit for the day';
