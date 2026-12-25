-- Montant approuvé par le propriétaire. La ligne reste à décider tant qu'il
-- diffère de prix_a_valider.
alter table public.commandes_vente_lignes
  add column prix_valide integer check (prix_valide >= 0);

create function public.decider_prix_ligne_vente(
  p_ligne_id uuid, p_accepte boolean, p_prix integer default null
)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_version timestamptz;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_accepte is null or (p_accepte and (p_prix is null or p_prix < 0)) then
    raise exception using errcode = '22023', message = 'Prix de vente invalide';
  end if;

  select c.* into v_commande
  from public.commandes_vente c
  join public.commandes_vente_lignes l on l.commande_id = c.id
  where l.id = p_ligne_id
    and app_private.groupe_vente_visible(c.id, c.cree_par)
  for update of c;
  if not found or v_commande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000',
      message = 'Cette commande n’attend pas une validation';
  end if;

  select * into v_ligne from public.commandes_vente_lignes
  where id = p_ligne_id for update;
  if p_accepte and p_prix::bigint * v_ligne.quantite > 2147483647 then
    raise exception using errcode = '22003', message = 'Total de ligne trop élevé';
  end if;

  update public.commandes_vente_lignes
  set prix_a_valider = case when p_accepte then p_prix else prix_unitaire end,
      prix_valide = case when p_accepte then p_prix end
  where id = p_ligne_id;

  -- Le total est recalculé par le trigger de la commande.
  update public.commandes_vente
  set total = total, updated_at = clock_timestamp()
  where id = v_commande.id
  returning updated_at into v_version;
  return v_version;
end
$function$;

revoke all on function public.decider_prix_ligne_vente(uuid, boolean, integer)
  from public, anon, authenticated;
grant execute on function public.decider_prix_ligne_vente(uuid, boolean, integer)
  to authenticated;

notify pgrst, 'reload schema';
