alter table public.livraisons_commandes_vente
  alter column livreur_id drop not null;

create index if not exists livraisons_commandes_vente_available_idx
  on public.livraisons_commandes_vente (accepter_avant, affectee_le desc)
  where livreur_id is null and statut = 'A_ACCEPTER';

create or replace function public.proposer_commande_aux_livreurs()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_actor uuid;
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if new.statut is distinct from 'EN_ATTENTE'
    or (tg_op = 'UPDATE' and old.statut is not distinct from new.statut) then
    return new;
  end if;

  v_actor := coalesce(public.current_employe_id(), new.cree_par);
  if v_actor is null then
    raise exception using errcode = '42501',
      message = 'Impossible d’identifier l’employé qui propose la commande';
  end if;

  insert into public.livraisons_commandes_vente as livraison (
    commande_id, livreur_id, affecte_par, statut, affectee_le,
    accepter_avant, acceptee_le, livrer_avant, terminee_le,
    motif_non_livree, updated_at
  ) values (
    new.id, null, v_actor, 'A_ACCEPTER', now(),
    now() + interval '10 minutes', null, null, null, null, now()
  )
  on conflict (commande_id) do update
  set livreur_id = null,
      affecte_par = excluded.affecte_par,
      statut = 'A_ACCEPTER',
      affectee_le = now(),
      accepter_avant = now() + interval '10 minutes',
      acceptee_le = null,
      livrer_avant = null,
      terminee_le = null,
      motif_non_livree = null,
      updated_at = now()
  where livraison.statut in ('EXPIREE', 'NON_LIVREE')
  returning * into v_livraison;

  if not found then
    raise exception using errcode = '55000',
      message = 'Cette commande a déjà une livraison active ou terminée';
  end if;

  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  )
  select e.id, new.id, 'A_ACCEPTER',
    format(
      'Nouvelle commande %s disponible. Acceptez-la dans les 10 minutes ; une fois acceptée, vous aurez 2 heures pour livrer. Sinon, l’offre expirera.',
      new.reference
    )
  from public.employes as e
  where e.actif is true and e.role = 'LIVREUR';

  update public.commandes_vente
  set livreur_id = null,
      updated_at = now()
  where id = new.id and livreur_id is not null;

  return new;
end
$function$;

revoke all on function public.proposer_commande_aux_livreurs()
  from public, anon, authenticated;

drop trigger if exists proposer_commande_livraison_apres_creation
  on public.commandes_vente;
create trigger proposer_commande_livraison_apres_creation
  after insert on public.commandes_vente
  for each row execute function public.proposer_commande_aux_livreurs();

drop trigger if exists proposer_commande_livraison_apres_validation
  on public.commandes_vente;
create trigger proposer_commande_livraison_apres_validation
  after update of statut on public.commandes_vente
  for each row execute function public.proposer_commande_aux_livreurs();

insert into public.livraisons_commandes_vente (
  commande_id, livreur_id, affecte_par, statut, affectee_le,
  accepter_avant, acceptee_le, livrer_avant, terminee_le,
  motif_non_livree, updated_at
)
select
  c.id, null, c.cree_par, 'A_ACCEPTER', now(),
  now() + interval '10 minutes', null, null, null, null, now()
from public.commandes_vente as c
where c.statut = 'EN_ATTENTE'
  and not exists (
    select 1
    from public.livraisons_commandes_vente as l
    where l.commande_id = c.id
  );

insert into public.notifications_livraisons (
  employe_id, commande_id, type, message
)
select e.id, l.commande_id, 'A_ACCEPTER',
  format(
    'Nouvelle commande %s disponible. Acceptez-la dans les 10 minutes ; une fois acceptée, vous aurez 2 heures pour livrer. Sinon, l’offre expirera.',
    c.reference
  )
from public.livraisons_commandes_vente as l
join public.commandes_vente as c on c.id = l.commande_id
join public.employes as e on e.actif is true and e.role = 'LIVREUR'
where l.livreur_id is null
  and l.statut = 'A_ACCEPTER'
  and l.affectee_le >= now();

create or replace function public.get_mes_livraisons()
returns table (
  commande_id uuid,
  reference text,
  client text,
  client_telephone text,
  adresse_livraison text,
  total integer,
  frais_livraison integer,
  statut text,
  affectee_le timestamptz,
  accepter_avant timestamptz,
  acceptee_le timestamptz,
  livrer_avant timestamptz,
  terminee_le timestamptz,
  motif_non_livree text,
  lignes jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if public.current_employe_role() is distinct from 'LIVREUR'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au livreur';
  end if;

  return query
  select
    l.commande_id,
    c.reference,
    c.client,
    c.client_telephone,
    c.adresse_livraison,
    c.total,
    c.frais_livraison,
    l.statut,
    l.affectee_le,
    l.accepter_avant,
    l.acceptee_le,
    l.livrer_avant,
    l.terminee_le,
    l.motif_non_livree,
    coalesce(
      jsonb_agg(
        jsonb_build_object(
          'produit', cl.produit,
          'code', cl.code,
          'quantite', cl.quantite,
          'image_url', cl.image_produit_url
        )
        order by cl.produit
      ) filter (where cl.id is not null),
      '[]'::jsonb
    )
  from public.livraisons_commandes_vente as l
  join public.commandes_vente as c on c.id = l.commande_id
  left join public.commandes_vente_lignes as cl
    on cl.commande_id = l.commande_id
  where l.livreur_id = public.current_employe_id()
    or (
      l.livreur_id is null
      and l.statut = 'A_ACCEPTER'
      and l.accepter_avant > now()
    )
  group by l.commande_id, c.reference, c.client, c.client_telephone,
    c.adresse_livraison, c.total, c.frais_livraison, l.statut,
    l.affectee_le, l.accepter_avant, l.acceptee_le, l.livrer_avant,
    l.terminee_le, l.motif_non_livree
  order by l.affectee_le desc;
end
$function$;

create or replace function public.accepter_livraison_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_commande public.commandes_vente%rowtype;
  v_livreur_id uuid := public.current_employe_id();
begin
  if public.current_employe_role() is distinct from 'LIVREUR'
    or v_livreur_id is null then
    raise exception using errcode = '42501',
      message = 'Réservé au livreur';
  end if;

  perform public.expirer_livraisons_commandes();
  update public.livraisons_commandes_vente as l
  set livreur_id = v_livreur_id,
      statut = 'EN_COURS',
      acceptee_le = now(),
      livrer_avant = now() + interval '2 hours',
      updated_at = now()
  where l.commande_id = p_commande_id
    and (l.livreur_id is null or l.livreur_id = v_livreur_id)
    and l.statut = 'A_ACCEPTER'
    and l.accepter_avant > now()
  returning l.* into v_livraison;
  if v_livraison.commande_id is null then
    raise exception using errcode = '55000',
      message = 'La livraison a expiré, a déjà été acceptée ou ne vous est pas disponible';
  end if;

  update public.notifications_livraisons
  set notifie_le = coalesce(notifie_le, now())
  where commande_id = p_commande_id
    and type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE')
    and notifie_le is null;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id;
  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  )
  select e.id, p_commande_id, 'LIVRAISON_DEMARREE',
    format('Le livreur a accepté la commande %s.', v_commande.reference)
  from public.employes as e
  where e.actif is true and e.role in ('PROPRIETAIRE', 'GESTIONNAIRE');

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'livreur_id', v_livraison.livreur_id,
    'statut', v_livraison.statut,
    'livrer_avant', v_livraison.livrer_avant
  );
end
$function$;

create or replace function public.reactiver_livraison_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_commande public.commandes_vente%rowtype;
begin
  if v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE')
    or v_employe_id is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire ou au gestionnaire';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null
    or v_commande.statut not in ('EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000',
      message = 'Cette commande ne peut pas être réactivée';
  end if;

  update public.livraisons_commandes_vente as l
  set livreur_id = null,
      statut = 'A_ACCEPTER',
      affecte_par = v_employe_id,
      affectee_le = now(),
      accepter_avant = now() + interval '10 minutes',
      acceptee_le = null,
      livrer_avant = null,
      terminee_le = null,
      motif_non_livree = null,
      updated_at = now()
  where l.commande_id = p_commande_id
    and l.statut in ('EXPIREE', 'NON_LIVREE')
  returning l.* into v_livraison;
  if v_livraison.commande_id is null then
    raise exception using errcode = '55000',
      message = 'Seule une livraison expirée ou non livrée peut être réactivée';
  end if;

  update public.notifications_livraisons
  set notifie_le = coalesce(notifie_le, now())
  where commande_id = p_commande_id
    and type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE')
    and notifie_le is null;

  update public.commandes_vente
  set livreur_id = null,
      updated_at = now()
  where id = p_commande_id and livreur_id is not null;

  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  )
  select e.id, p_commande_id, 'LIVRAISON_REACTIVEE',
    format(
      'La livraison de la commande %s est de nouveau disponible. Acceptez-la dans les 10 minutes ; vous aurez ensuite 2 heures pour livrer.',
      v_commande.reference
    )
  from public.employes as e
  where e.actif is true and e.role = 'LIVREUR';

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'statut', v_livraison.statut,
    'accepter_avant', v_livraison.accepter_avant
  );
end
$function$;

create or replace function public.get_notifications_livraisons()
returns table (
  id uuid,
  commande_id uuid,
  type text,
  message text,
  created_at timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select n.id, n.commande_id, n.type, n.message, n.created_at
  from public.notifications_livraisons as n
  where n.employe_id = public.current_employe_id()
    and n.notifie_le is null
    and (
      n.type not in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE')
      or exists (
        select 1
        from public.livraisons_commandes_vente as l
        where l.commande_id = n.commande_id
          and l.statut = 'A_ACCEPTER'
          and l.accepter_avant > now()
          and (
            l.livreur_id is null
            or l.livreur_id = public.current_employe_id()
          )
      )
    )
  order by n.created_at
$function$;

create or replace function public.marquer_notification_livraison(
  p_notification_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Session invalide';
  end if;

  update public.notifications_livraisons
  set notifie_le = coalesce(notifie_le, now())
  where id = p_notification_id
    and employe_id = public.current_employe_id();
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Notification introuvable';
  end if;
end
$function$;

revoke all on function public.assigner_livreur_commande_vente(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.get_mes_livraisons()
  from public, anon, authenticated;
revoke all on function public.accepter_livraison_commande_vente(uuid)
  from public, anon, authenticated;
revoke all on function public.reactiver_livraison_commande_vente(uuid)
  from public, anon, authenticated;
revoke all on function public.get_notifications_livraisons()
  from public, anon, authenticated;
revoke all on function public.marquer_notification_livraison(uuid)
  from public, anon, authenticated;
grant execute on function public.get_mes_livraisons()
  to authenticated;
grant execute on function public.accepter_livraison_commande_vente(uuid)
  to authenticated;
grant execute on function public.reactiver_livraison_commande_vente(uuid)
  to authenticated;
grant execute on function public.get_notifications_livraisons()
  to authenticated;
grant execute on function public.marquer_notification_livraison(uuid)
  to authenticated;