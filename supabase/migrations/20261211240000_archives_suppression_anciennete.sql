create or replace function public.supprimer_depense_archivee(p_depense_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_date timestamptz;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut supprimer une dépense';
  end if;

  select coalesce(date_depense::timestamptz, created_at) into v_date
  from public.depenses where id = p_depense_id for update;
  if not found then
    raise exception using errcode = '55000', message = 'Dépense introuvable';
  end if;
  if v_date > now() - interval '6 months' then
    raise exception using errcode = '55000',
      message = 'Une dépense ne peut être supprimée qu''après 6 mois';
  end if;

  delete from public.depenses where id = p_depense_id;
end
$function$;

revoke all on function public.supprimer_depense_archivee(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_depense_archivee(uuid) to authenticated;

create or replace function public.supprimer_commande_vente(p_commande_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut supprimer une commande';
  end if;

  select * into v_livraison from public.livraisons_commandes_vente
  where commande_id = p_commande_id for update;
  select * into v_commande from public.commandes_vente
  where id = p_commande_id for update;

  if v_commande.id is null then
    raise exception using errcode = '55000', message = 'Commande introuvable';
  end if;

  if v_commande.cree_le > now() - interval '1 year' then
    raise exception using errcode = '55000',
      message = 'Une commande ne peut être supprimée qu''après 1 an';
  end if;

  if v_livraison.commande_id is null then
    select * into v_livraison from public.livraisons_commandes_vente
    where commande_id = p_commande_id for update;
  end if;

  if v_commande.statut = 'LIVREE' or v_commande.livree_le is not null
    or v_livraison.statut = 'LIVREE' then
    raise exception using errcode = '55000',
      message = 'Une commande livrée ne peut pas être supprimée';
  end if;
  if v_livraison.retrait_confirme_le is not null
    or exists (
      select 1 from public.commandes_vente_lignes
      where commande_id = p_commande_id and quantite_confirmee > 0
    ) then
    raise exception using errcode = '55000',
      message = 'Les articles retirés doivent être retournés avant suppression';
  end if;

  update public.brouillons_vente set commande_id = null
  where commande_id = p_commande_id;
  delete from public.commandes_vente where id = p_commande_id;
end
$function$;

revoke all on function public.supprimer_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_commande_vente(uuid) to authenticated;

notify pgrst, 'reload schema';
