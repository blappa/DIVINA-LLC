-- Ajouter publicite_id à brouillons_vente pour tracker les commandes créées depuis une publicité
alter table public.brouillons_vente
add column if not exists publicite_id uuid references public.publicites(id) on delete set null;

-- Créer un index pour les recherches rapides
create index if not exists brouillons_vente_publicite_id_idx
on public.brouillons_vente(publicite_id);

-- Optionnel: Ajouter publicite_id à commandes_vente aussi (pour requêtes directes)
alter table public.commandes_vente
add column if not exists publicite_id uuid references public.publicites(id) on delete set null;

-- Créer un index pour les recherches rapides
create index if not exists commandes_vente_publicite_id_idx
on public.commandes_vente(publicite_id);

-- Fonction pour récupérer les commandes ventes associées à une publicité
create or replace function public.get_commandes_vente_by_publicite(
  p_publicite_id uuid,
  p_limit int default 10,
  p_offset int default 0
)
returns table (
  id uuid,
  reference text,
  client_nom text,
  total integer,
  statut text,
  cree_le timestamptz,
  articles_count integer
)
language plpgsql
security definer
set search_path = public
as $$
begin
  return query
  select
    c.id,
    c.reference,
    c.client_nom,
    c.total,
    c.statut,
    c.cree_le,
    count(cvl.id)::integer as articles_count
  from public.commandes_vente c
  left join public.commandes_vente_lignes cvl on c.id = cvl.commande_id
  where c.publicite_id = p_publicite_id
  group by c.id, c.reference, c.client_nom, c.total, c.statut, c.cree_le
  order by c.cree_le desc
  limit p_limit
  offset p_offset;
end;
$$;

revoke all on function public.get_commandes_vente_by_publicite(uuid, int, int)
  from public, anon, authenticated;
grant execute on function public.get_commandes_vente_by_publicite(uuid, int, int)
  to authenticated;

-- Fonction pour compter les commandes associées à une publicité
create or replace function public.count_commandes_vente_by_publicite(
  p_publicite_id uuid
)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_count integer;
begin
  select count(*)
  into v_count
  from public.commandes_vente
  where publicite_id = p_publicite_id;
  
  return v_count;
end;
$$;

revoke all on function public.count_commandes_vente_by_publicite(uuid)
  from public, anon, authenticated;
grant execute on function public.count_commandes_vente_by_publicite(uuid)
  to authenticated;
