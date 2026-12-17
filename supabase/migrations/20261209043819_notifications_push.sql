create table app_private.appareils_push (
  id uuid primary key default gen_random_uuid(),
  auth_user_id uuid not null references auth.users(id) on delete cascade,
  employe_id uuid not null references public.employes(id) on delete cascade,
  jeton text not null unique check (length(jeton) between 20 and 4096),
  actualise_le timestamptz not null default now()
);

create index appareils_push_employe_idx
  on app_private.appareils_push (employe_id);

create table app_private.envois_push (
  id uuid primary key default gen_random_uuid(),
  appareil_id uuid not null references app_private.appareils_push(id) on delete cascade,
  evenement_id uuid not null,
  type text not null,
  element_id uuid not null,
  alerte text,
  disponible_le timestamptz not null default now(),
  expiration_le timestamptz not null default now() + interval '1 day',
  tentative integer not null default 0,
  verrou uuid,
  envoye_le timestamptz,
  erreur text,
  unique (appareil_id, type, evenement_id)
);

create index envois_push_a_traiter_idx
  on app_private.envois_push (disponible_le, id) where envoye_le is null;

revoke all on app_private.appareils_push, app_private.envois_push
  from public, anon, authenticated;

create function app_private.nettoyer_envois_changement_utilisateur()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if new.auth_user_id is distinct from old.auth_user_id
    or new.employe_id is distinct from old.employe_id then
    delete from app_private.envois_push
    where appareil_id = old.id;
  end if;
  return new;
end
$$;
revoke all on function app_private.nettoyer_envois_changement_utilisateur()
  from public, anon, authenticated;
create trigger nettoyer_envois_changement_utilisateur
before update of auth_user_id, employe_id on app_private.appareils_push
for each row execute function app_private.nettoyer_envois_changement_utilisateur();

create function public.enregistrer_appareil_push(p_jeton text)
returns void language plpgsql security definer set search_path = ''
as $$
declare
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null or not exists (
    select 1 from public.employes e
    where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif
  ) then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_jeton is null or length(p_jeton) not between 20 and 4096 then
    raise exception using errcode = '22023', message = 'Jeton de notification invalide';
  end if;
  insert into app_private.appareils_push (auth_user_id, employe_id, jeton)
  values (auth.uid(), v_employe, p_jeton)
  on conflict (jeton) do update
  set auth_user_id = excluded.auth_user_id,
      employe_id = excluded.employe_id,
      actualise_le = now();
end
$$;

create function public.retirer_appareil_push(p_jeton text)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  delete from app_private.appareils_push
  where jeton = p_jeton and auth_user_id = auth.uid();
end
$$;

revoke all on function public.enregistrer_appareil_push(text),
  public.retirer_appareil_push(text) from public, anon, authenticated;
grant execute on function public.enregistrer_appareil_push(text),
  public.retirer_appareil_push(text) to authenticated;

create function public.resoudre_notification_push(p_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $$
declare
  v_resultat jsonb;
begin
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select jsonb_build_object('type', q.type, 'id', q.element_id)
  into v_resultat
  from app_private.envois_push q
  join app_private.appareils_push a on a.id = q.appareil_id
  join public.employes e on e.id = a.employe_id
  where q.id = p_id and a.auth_user_id = auth.uid()
    and e.actif and e.auth_user_id = auth.uid();
  if v_resultat is null then
    raise exception using errcode = 'P0002', message = 'Notification introuvable ou inaccessible';
  end if;
  return v_resultat;
end
$$;
revoke all on function public.resoudre_notification_push(uuid) from public, anon, authenticated;
grant execute on function public.resoudre_notification_push(uuid) to authenticated;

create function app_private.mettre_push_en_file(
  p_employe uuid, p_evenement uuid, p_type text, p_element uuid,
  p_duree interval default interval '1 day', p_alerte text default null
) returns void language sql security definer set search_path = ''
as $$
  insert into app_private.envois_push (appareil_id, evenement_id, type, element_id, expiration_le, alerte)
  select a.id, p_evenement, p_type, p_element, now() + p_duree, p_alerte
  from app_private.appareils_push a
  join public.employes e on e.id = a.employe_id
  where a.employe_id = p_employe and e.actif
    and e.auth_user_id = a.auth_user_id
  on conflict (appareil_id, type, evenement_id) do nothing
$$;
revoke all on function app_private.mettre_push_en_file(uuid, uuid, text, uuid, interval, text)
  from public, anon, authenticated;

create function app_private.notification_push()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  if tg_table_name = 'notifications_commandes_vente' then
    perform app_private.mettre_push_en_file(new.employe_id, new.id, 'commande', new.commande_vente_id);
  elsif tg_table_name = 'notifications_livraisons' then
    perform app_private.mettre_push_en_file(new.employe_id, new.id, 'livraison', new.commande_id,
      case when new.type = 'A_ACCEPTER' then interval '10 minutes' else interval '1 day' end,
      case when new.type = 'A_ACCEPTER' then 'A_ACCEPTER' else null end);
  elsif tg_table_name = 'notifications_depenses' then
    perform app_private.mettre_push_en_file(new.employe_id, new.id, 'depense', new.depense_id);
  elsif tg_table_name = 'notifications_approvisionnement' then
    perform app_private.mettre_push_en_file(new.employe_id, new.id, 'approvisionnement', new.demande_id);
  elsif tg_table_name = 'notifications_employes' then
    perform app_private.mettre_push_en_file(new.employe_id, new.id, 'code_barres', new.id);
  end if;
  return new;
end
$$;
revoke all on function app_private.notification_push() from public, anon, authenticated;

create trigger notification_push after insert on public.notifications_commandes_vente
  for each row execute function app_private.notification_push();
create trigger notification_push after insert on public.notifications_livraisons
  for each row execute function app_private.notification_push();
create trigger notification_push after insert on public.notifications_depenses
  for each row execute function app_private.notification_push();
create trigger notification_push after insert on public.notifications_approvisionnement
  for each row execute function app_private.notification_push();
create trigger notification_push after insert on public.notifications_employes
  for each row execute function app_private.notification_push();

create function app_private.notification_reimpression_push()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_owner record;
begin
  if tg_op = 'DELETE' then
    delete from app_private.envois_push
    where type = 'reimpression' and evenement_id = old.id and envoye_le is null;
    return old;
  end if;
  if tg_op = 'UPDATE' and old.statut is distinct from new.statut then
    delete from app_private.envois_push
    where type = 'reimpression' and evenement_id = old.id and envoye_le is null;
  end if;
  if tg_op = 'INSERT' and new.statut = 'A_VALIDER' then
    for v_owner in select id from public.employes where actif and role = 'PROPRIETAIRE' loop
      perform app_private.mettre_push_en_file(v_owner.id, new.id, 'reimpression', new.id);
    end loop;
  elsif (tg_op = 'INSERT' and new.statut = 'A_IMPRIMER')
    or (tg_op = 'UPDATE' and old.statut = 'A_VALIDER' and new.statut = 'A_IMPRIMER') then
    perform app_private.mettre_push_en_file(new.destinataire_id, new.id, 'reimpression', new.id);
  end if;
  return new;
end
$$;
revoke all on function app_private.notification_reimpression_push() from public, anon, authenticated;
create trigger notification_reimpression_push
after insert or update of statut or delete on public.demandes_reimpression_etiquette
for each row execute function app_private.notification_reimpression_push();

create function public.reserver_envois_push(p_limite integer default 50)
returns table (id uuid, verrou uuid, jeton text, type text, element_id uuid,
  evenement_id uuid, alerte text, ttl integer)
language plpgsql security definer set search_path = ''
as $$
begin
  if p_limite is null or p_limite not between 1 and 100 then
    raise exception using errcode = '22023', message = 'Limite invalide';
  end if;
  delete from app_private.envois_push q
  where q.id in (
    select ancien.id from app_private.envois_push ancien
    where ancien.envoye_le is null
      and ancien.expiration_le < now() - interval '1 day'
    order by ancien.disponible_le
    limit 500
  );
  return query
  with candidats as (
    select q.id
    from app_private.envois_push q
    join app_private.appareils_push a on a.id = q.appareil_id
    join public.employes e on e.id = a.employe_id
    where q.envoye_le is null and q.disponible_le <= now()
      and q.expiration_le > now() and q.tentative < 12
      and e.actif and e.auth_user_id = a.auth_user_id
    order by q.disponible_le, q.id
    for update of q skip locked
    limit p_limite
  ), reserves as (
    update app_private.envois_push q
    set verrou = gen_random_uuid(), disponible_le = now() + interval '2 minutes',
        tentative = q.tentative + 1
    from candidats c where q.id = c.id
    returning q.id, q.verrou, q.appareil_id, q.type, q.element_id, q.evenement_id,
      q.alerte, q.expiration_le
  )
  select r.id, r.verrou, a.jeton, r.type, r.element_id, r.evenement_id, r.alerte,
    greatest(0, least(3600, extract(epoch from (r.expiration_le - now()))::integer))
  from reserves r join app_private.appareils_push a on a.id = r.appareil_id;
end
$$;

create function public.terminer_envoi_push(
  p_id uuid, p_verrou uuid, p_envoye boolean, p_jeton_invalide boolean default false,
  p_erreur text default null
) returns void language plpgsql security definer set search_path = ''
as $$
declare
  v_appareil uuid;
begin
  if p_envoye is null or p_jeton_invalide is null then
    raise exception using errcode = '22023', message = 'Résultat invalide';
  end if;
  update app_private.envois_push
  set envoye_le = case when p_envoye then now() else null end,
      disponible_le = case when p_envoye then disponible_le
        else now() + make_interval(secs => least(3600, 30 * (2 ^ least(tentative, 7))::integer)) end,
      erreur = case when p_envoye then null else left(coalesce(p_erreur, 'Envoi échoué'), 300) end,
      verrou = null
  where id = p_id and verrou = p_verrou and envoye_le is null
  returning appareil_id into v_appareil;
  if not found then
    raise exception using errcode = '55000', message = 'Envoi absent ou réservation expirée';
  end if;
  if p_jeton_invalide then
    delete from app_private.appareils_push where id = v_appareil;
  end if;
end
$$;

revoke all on function public.reserver_envois_push(integer),
  public.terminer_envoi_push(uuid, uuid, boolean, boolean, text)
  from public, anon, authenticated;
grant execute on function public.reserver_envois_push(integer),
  public.terminer_envoi_push(uuid, uuid, boolean, boolean, text) to service_role;