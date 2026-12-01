create or replace function public.get_historique_livraisons()
returns table (
  commande_id uuid,
  reference text,
  client text,
  livreur_id uuid,
  livreur text,
  frais_livraison integer,
  total integer,
  livree_le timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select
    l.commande_id,
    c.reference,
    c.client,
    l.livreur_id,
    coalesce(e.prenom || ' ' || e.nom, e.prenom, e.nom, 'Livreur'),
    c.frais_livraison,
    c.total + c.frais_livraison,
    l.terminee_le
  from public.livraisons_commandes_vente as l
  join public.commandes_vente as c on c.id = l.commande_id
  left join public.employes as e on e.id = l.livreur_id
  where l.statut = 'LIVREE'
    and l.terminee_le is not null
    and (
      public.current_employe_role() = 'PROPRIETAIRE'
      or (
        public.current_employe_role() = 'LIVREUR'
        and l.livreur_id = public.current_employe_id()
      )
    )
  order by l.terminee_le desc
$function$;

revoke all on function public.get_historique_livraisons()
  from public, anon, authenticated;
grant execute on function public.get_historique_livraisons()
  to authenticated;

create or replace function public.supprimer_historique_livraison(
  p_commande_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;

  select l.* into v_livraison
  from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id
    and l.statut = 'LIVREE';
  if v_livraison.commande_id is null then
    raise exception using errcode = 'P0002',
      message = 'Livraison livrée introuvable';
  end if;

  delete from public.livraisons_commandes_vente
  where commande_id = p_commande_id
    and statut = 'LIVREE';
end
$function$;

revoke all on function public.supprimer_historique_livraison(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_historique_livraison(uuid)
  to authenticated;
