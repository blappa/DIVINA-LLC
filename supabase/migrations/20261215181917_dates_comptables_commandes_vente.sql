-- Les dates opérationnelles restent inchangées. Les rapports imputent les
-- mouvements liés à une commande à sa date de création.
create or replace function public.obtenir_mouvements_ca()
returns table (id uuid, created_at timestamptz, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
    select m.id, coalesce(c.cree_le, m.created_at at time zone 'UTC'),
      case m.type when 'VERSEMENT' then m.montant else -m.montant end
    from public.tresorerie_mouvements m
    left join public.commandes_vente c on c.id = m.commande_id
    where m.type in ('VERSEMENT', 'RETRAIT')
    union all
    select v.id, coalesce(c.cree_le, v.created_at), v.total::bigint
    from public.ventes v
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where v.annulee_le is null
      and (v.commande_vente_id is null or not exists (
        select 1 from public.tresorerie_mouvements m
        where m.commande_id = v.commande_vente_id and m.type = 'VERSEMENT'
      ));
end
$$;

create function public.obtenir_ventes_comptables()
returns table (
  id uuid, produit text, qte integer, total integer, cout integer, client text,
  created_at timestamptz, date_comptable timestamptz, commande_vente_id uuid,
  operation_id uuid, article_code text, image_produit_url text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
    select v.id, v.produit, v.qte, v.total, v.cout, v.client, v.created_at,
      coalesce(c.cree_le, v.created_at), v.commande_vente_id, v.operation_id,
      v.article_code, v.image_produit_url
    from public.ventes v
    left join public.commandes_vente c on c.id = v.commande_vente_id
    where v.annulee_le is null;
end
$$;

create function public.obtenir_historique_mouvements_comptable(p_limite integer default 50)
returns table (
  id uuid, type text, montant bigint, compte_source_type text,
  compte_dest_type text, description text, created_at timestamp without time zone,
  numero_commande text, numero_depense text, date_comptable timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_limite is null or p_limite < 1 then
    raise exception using errcode = '22023', message = 'Limite invalide';
  end if;
  return query
    select m.id, m.type, m.montant, m.compte_source_type, m.compte_dest_type,
      m.description, m.created_at, m.numero_commande,
      coalesce(d.numero_depense, m.reference_transaction),
      coalesce(c.cree_le, m.created_at at time zone 'UTC')
    from public.tresorerie_mouvements m
    left join public.commandes_vente c on c.id = m.commande_id
    left join public.depenses d on d.id = m.depense_id
    order by coalesce(c.cree_le, m.created_at at time zone 'UTC') desc, m.id desc
    limit p_limite;
end
$$;

revoke all on function public.obtenir_ventes_comptables() from public, anon, authenticated;
revoke all on function public.obtenir_historique_mouvements_comptable(integer) from public, anon, authenticated;
grant execute on function public.obtenir_ventes_comptables() to authenticated;
grant execute on function public.obtenir_historique_mouvements_comptable(integer) to authenticated;

notify pgrst, 'reload schema';