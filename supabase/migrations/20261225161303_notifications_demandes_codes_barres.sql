alter table public.notifications_demandes_code_barres
  add column notifie_le timestamptz;

create function public.get_notifications_demandes_code_barres()
returns table (
  id uuid, demande_id uuid, article_code text, produit text,
  demandeur_nom text, statut text, ancien_code text, nouveau_code text,
  cree_le timestamptz, lue_le timestamptz, notifie_le timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe uuid;
begin
  select e.id into v_employe from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true;
  if auth.uid() is null or v_employe is null then
    raise exception using errcode = '42501', message = 'Employé actif requis.';
  end if;
  return query
    select n.id, d.id, a.code, a.nom,
      btrim(concat_ws(' ', demandeur.prenom, demandeur.nom)),
      d.statut, d.ancien_code, d.nouveau_code, n.cree_le, n.lue_le, n.notifie_le
    from public.notifications_demandes_code_barres n
    join public.demandes_code_barres_articles d on d.id = n.demande_id
    join public.articles a on a.id = d.article_id
    join public.employes demandeur on demandeur.id = d.demandeur_id
    where n.employe_id = v_employe
    order by n.cree_le desc, n.id desc;
end
$function$;

create function public.marquer_notification_demande_code_barres(
  p_id uuid, p_lue boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid;
begin
  select e.id into v_employe from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true;
  if auth.uid() is null or v_employe is null then
    raise exception using errcode = '42501', message = 'Employé actif requis.';
  end if;
  if p_id is null or p_lue is null then
    raise exception using errcode = '22023', message = 'Notification invalide.';
  end if;
  update public.notifications_demandes_code_barres n
  set notifie_le = coalesce(n.notifie_le, now()),
      lue_le = case when p_lue then coalesce(n.lue_le, now()) else n.lue_le end
  where n.id = p_id and n.employe_id = v_employe;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Notification introuvable ou inaccessible.';
  end if;
end
$function$;

revoke all on function public.get_notifications_demandes_code_barres(),
  public.marquer_notification_demande_code_barres(uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.get_notifications_demandes_code_barres(),
  public.marquer_notification_demande_code_barres(uuid, boolean) to authenticated;

create or replace function app_private.notification_cible_active(
  p_type text, p_element_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  case p_type
    when 'commande', 'vente', 'livraison' then
      return exists (
        select 1 from public.commandes_vente c
        where c.id = p_element_id and c.archive_le is null
      );
    when 'achat', 'bon_commande', 'commande_fournisseur' then
      return exists (
        select 1 from public.commandes_fournisseurs c
        where c.id = p_element_id and c.archive_le is null
          and c.supprime_le is null and c.statut <> 'ANNULEE'
      );
    when 'simulation' then
      return exists (
        select 1 from public.simulations_objectif s
        where s.id = p_element_id and s.archive_le is null and s.supprime_le is null
      );
    when 'approvisionnement' then
      return exists (
        select 1 from public.demandes_approvisionnement d
        join public.articles a on a.id = d.article_id
        where d.id = p_element_id and d.archive_le is null and a.actif is true
      );
    when 'depense' then
      return exists (select 1 from public.depenses d where d.id = p_element_id);
    when 'code_barres' then
      return exists (
        select 1 from public.notifications_employes n
        join public.articles a on a.id = n.article_id
        where n.id = p_element_id and a.actif is true
      );
    when 'demande_code_barres' then
      return exists (
        select 1 from public.notifications_demandes_code_barres n
        where n.id = p_element_id
      );
    when 'reimpression', 'impression' then
      return exists (
        select 1 from public.demandes_reimpression_etiquette r
        join public.articles a on a.id = r.article_id
        where r.id = p_element_id and r.statut = 'A_IMPRIMER'
          and a.actif is true
      );
    else
      return true;
  end case;
end
$function$;

create function app_private.notifier_demande_code_barres_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  perform app_private.mettre_push_en_file(
    new.employe_id, new.id, 'demande_code_barres', new.id
  );
  return new;
end
$function$;
revoke all on function app_private.notifier_demande_code_barres_push()
  from public, anon, authenticated;
create trigger notifier_demande_code_barres_push
after insert on public.notifications_demandes_code_barres
for each row execute function app_private.notifier_demande_code_barres_push();

notify pgrst, 'reload schema';