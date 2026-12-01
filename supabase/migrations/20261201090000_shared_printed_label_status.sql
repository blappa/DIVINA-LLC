alter table public.notifications_employes
  add column if not exists imprime_le timestamptz,
  add column if not exists imprime_par uuid references public.employes (id) on delete set null;

create index if not exists notifications_employes_article_printed_idx
  on public.notifications_employes (article_id, imprime_le)
  where imprime_le is not null;

create or replace function public.marquer_notification_employe(
  p_notification_id uuid,
  p_lue boolean default false
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_article_id uuid;
begin
  if v_employe_id is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select article_id into v_article_id
  from public.notifications_employes
  where id = p_notification_id
    and (
      v_role = 'PROPRIETAIRE'
      or employe_id = v_employe_id
    );
  if v_article_id is null then
    raise exception using errcode = 'P0002',
      message = 'Notification introuvable';
  end if;

  if p_lue then
    update public.notifications_employes
    set lue_le = now(),
        notifie_le = coalesce(notifie_le, now()),
        imprime_le = coalesce(imprime_le, now()),
        imprime_par = coalesce(imprime_par, v_employe_id)
    where article_id = v_article_id
      and lue_le is null;
  else
    update public.notifications_employes
    set notifie_le = coalesce(notifie_le, now())
    where article_id = v_article_id
      and employe_id = v_employe_id;
  end if;
end
$function$;

revoke all on function public.marquer_notification_employe(uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.marquer_notification_employe(uuid, boolean)
  to authenticated;

create or replace function public.get_notifications_employe()
returns table (
  id uuid,
  article_id uuid,
  produit text,
  ancien_code text,
  nouveau_code text,
  message text,
  created_at timestamptz,
  notifie_le timestamptz,
  lue_le timestamptz,
  imprime_le timestamptz,
  imprime_par uuid
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select n.id, n.article_id, n.produit, n.ancien_code, n.nouveau_code,
         n.message, n.created_at, n.notifie_le, n.lue_le,
         n.imprime_le, n.imprime_par
  from public.notifications_employes as n
  where public.current_employe_role() = 'PROPRIETAIRE'
     or n.employe_id = public.current_employe_id()
  order by n.created_at desc
$function$;

revoke all on function public.get_notifications_employe()
  from public, anon, authenticated;
grant execute on function public.get_notifications_employe()
  to authenticated;

create or replace function public.supprimer_notification_employe(
  p_notification_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_article_id uuid;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;

  select article_id into v_article_id
  from public.notifications_employes
  where id = p_notification_id;
  if v_article_id is null then
    raise exception using errcode = 'P0002',
      message = 'Notification introuvable';
  end if;

  delete from public.notifications_employes
  where article_id = v_article_id;
end
$function$;

revoke all on function public.supprimer_notification_employe(uuid)
  from public, anon, authenticated;
grant execute on function public.supprimer_notification_employe(uuid)
  to authenticated;
