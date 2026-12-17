create or replace function public.get_commandes_vente_by_publicite(
  p_publicite_id uuid,
  p_limit integer default 10,
  p_offset integer default 0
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
language sql
security invoker
set search_path = ''
as $$
  select c.id, c.reference, c.client, c.total, c.statut, c.cree_le,
         count(l.id)::integer
  from public.commandes_vente c
  left join public.commandes_vente_lignes l on l.commande_id = c.id
  where c.publicite_id = p_publicite_id
    and exists (select 1 from public.publicites p where p.id = p_publicite_id)
  group by c.id, c.reference, c.client, c.total, c.statut, c.cree_le
  order by c.cree_le desc, c.id desc
  limit p_limit offset p_offset;
$$;

create or replace function public.count_commandes_vente_by_publicite(
  p_publicite_id uuid
)
returns integer
language sql
security invoker
set search_path = ''
as $$
  select count(*)::integer
  from public.commandes_vente c
  where c.publicite_id = p_publicite_id
    and exists (select 1 from public.publicites p where p.id = p_publicite_id);
$$;

revoke all on function public.get_commandes_vente_by_publicite(uuid, integer, integer)
  from public, anon, authenticated;
grant execute on function public.get_commandes_vente_by_publicite(uuid, integer, integer)
  to authenticated;

revoke all on function public.count_commandes_vente_by_publicite(uuid)
  from public, anon, authenticated;
grant execute on function public.count_commandes_vente_by_publicite(uuid)
  to authenticated;