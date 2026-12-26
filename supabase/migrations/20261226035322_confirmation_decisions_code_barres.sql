alter table public.demandes_code_barres_articles
  add column confirme_le timestamptz;

alter table public.demandes_code_barres_articles
  add constraint demandes_code_barres_confirmation_coherente
  check (confirme_le is null or (statut <> 'A_VALIDER' and confirme_le >= traite_le));

create function app_private.notifier_decision_code_barres()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.statut = 'A_VALIDER' and new.statut in ('VALIDEE', 'REFUSEE') then
    delete from public.notifications_demandes_code_barres
    where demande_id = new.id and employe_id = new.demandeur_id;
    insert into public.notifications_demandes_code_barres (demande_id, employe_id)
    values (new.id, new.demandeur_id);
  end if;
  return new;
end
$function$;

revoke all on function app_private.notifier_decision_code_barres()
  from public, anon, authenticated;
create trigger notifier_decision_code_barres
after update of statut on public.demandes_code_barres_articles
for each row execute function app_private.notifier_decision_code_barres();

drop function public.get_etat_demandes_code_barres();
create function public.get_etat_demandes_code_barres()
returns table (
  demande_id uuid,
  article_code text,
  demandeur_nom text,
  statut text,
  a_moi boolean,
  cree_le timestamptz,
  confirme_le timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select d.id, a.code, btrim(concat_ws(' ', e.prenom, e.nom)), d.statut,
    d.demandeur_id = public.current_employe_id(), d.cree_le, d.confirme_le
  from public.demandes_code_barres_articles d
  join public.articles a on a.id = d.article_id
  join public.employes e on e.id = d.demandeur_id
  where auth.uid() is not null
    and public.current_employe_id() is not null
    and a.actif is true and a.supprime_definitivement is false
    and (
      d.statut = 'A_VALIDER'
      or (
        (d.confirme_le is null or d.confirme_le > now() - interval '1 month')
        and (d.demandeur_id = public.current_employe_id()
          or public.current_employe_role() = 'ADMINISTRATEUR')
      )
    )
  order by d.cree_le, d.id
$function$;

revoke all on function public.get_etat_demandes_code_barres()
  from public, anon, authenticated;
grant execute on function public.get_etat_demandes_code_barres() to authenticated;

drop function public.get_notifications_demandes_code_barres();
create function public.get_notifications_demandes_code_barres()
returns table (
  id uuid, demande_id uuid, article_code text, produit text,
  demandeur_nom text, statut text, ancien_code text, nouveau_code text,
  cree_le timestamptz, lue_le timestamptz, notifie_le timestamptz,
  doit_confirmer boolean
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
      d.statut, d.ancien_code, d.nouveau_code, n.cree_le, n.lue_le, n.notifie_le,
      d.demandeur_id = v_employe and d.statut <> 'A_VALIDER' and d.confirme_le is null
    from public.notifications_demandes_code_barres n
    join public.demandes_code_barres_articles d on d.id = n.demande_id
    join public.articles a on a.id = d.article_id
    join public.employes demandeur on demandeur.id = d.demandeur_id
    where n.employe_id = v_employe
    order by n.cree_le desc, n.id desc;
end
$function$;

revoke all on function public.get_notifications_demandes_code_barres()
  from public, anon, authenticated;
grant execute on function public.get_notifications_demandes_code_barres() to authenticated;

create or replace function public.marquer_notification_demande_code_barres(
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
      lue_le = case
        when p_lue and not (
          d.demandeur_id = v_employe and d.statut <> 'A_VALIDER'
          and d.confirme_le is null
        ) then coalesce(n.lue_le, now())
        else n.lue_le
      end
  from public.demandes_code_barres_articles d
  where n.id = p_id and n.employe_id = v_employe and d.id = n.demande_id;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Notification introuvable ou inaccessible.';
  end if;
end
$function$;

create function public.confirmer_decision_code_barres(p_demande_id uuid)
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
  update public.demandes_code_barres_articles
  set confirme_le = coalesce(confirme_le, now())
  where id = p_demande_id and demandeur_id = v_employe
    and statut in ('VALIDEE', 'REFUSEE');
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Décision introuvable ou inaccessible.';
  end if;
  update public.notifications_demandes_code_barres
  set lue_le = coalesce(lue_le, now()), notifie_le = coalesce(notifie_le, now())
  where demande_id = p_demande_id and employe_id = v_employe;
end
$function$;

revoke all on function public.confirmer_decision_code_barres(uuid)
  from public, anon, authenticated;
grant execute on function public.confirmer_decision_code_barres(uuid) to authenticated;

select cron.schedule(
  'divina-purger-demandes-code-barres',
  '30 1 * * *',
  $$delete from public.demandes_code_barres_articles
    where confirme_le is not null and confirme_le <= now() - interval '1 month'$$
);

notify pgrst, 'reload schema';