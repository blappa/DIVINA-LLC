alter table public.livraisons_commandes_vente
  add column livreur_retrait_expire_id uuid references public.employes(id);

create index livraisons_retrait_expiration_idx
  on public.livraisons_commandes_vente ((coalesce(acceptee_le, affectee_le)))
  where statut = 'EN_COURS' and retrait_confirme_le is null;

create function app_private.horaire_acceptation_livreur(p_instant timestamptz)
returns boolean language sql stable set search_path = ''
as $function$
  select (p_instant at time zone 'Africa/Douala')::time >= time '08:00'
    and (p_instant at time zone 'Africa/Douala')::time < time '14:00'
$function$;
revoke all on function app_private.horaire_acceptation_livreur(timestamptz)
  from public, anon, authenticated;

create function app_private.definir_delai_offre_livraison()
returns trigger language plpgsql set search_path = ''
as $function$
begin
  if new.statut = 'A_ACCEPTER'
    and (tg_op = 'INSERT' or old.statut is distinct from new.statut) then
    new.accepter_avant := new.affectee_le + interval '1 hour';
  end if;
  return new;
end
$function$;
revoke all on function app_private.definir_delai_offre_livraison()
  from public, anon, authenticated;
create trigger definir_delai_offre_livraison
  before insert or update of statut on public.livraisons_commandes_vente
  for each row execute function app_private.definir_delai_offre_livraison();

update public.livraisons_commandes_vente
set accepter_avant = affectee_le + interval '1 hour'
where statut = 'A_ACCEPTER';

create function app_private.actualiser_message_offre_livraison()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_reference text;
begin
  if new.type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE') then
    select c.reference into strict v_reference
    from public.commandes_vente as c where c.id = new.commande_id;
    new.message := format(
      'Commande %s disponible pendant 1 heure. Après acceptation, le retrait doit être confirmé dans les 2 heures, puis la livraison effectuée en 4 heures. Les livreurs peuvent accepter de 8 h à 14 h, heure du Cameroun.',
      v_reference
    );
  end if;
  return new;
end
$function$;
revoke all on function app_private.actualiser_message_offre_livraison()
  from public, anon, authenticated;
create trigger actualiser_message_offre_livraison
  before insert on public.notifications_livraisons
  for each row execute function app_private.actualiser_message_offre_livraison();

update public.notifications_livraisons as n
set message = format(
  'Commande %s disponible pendant 1 heure. Après acceptation, le retrait doit être confirmé dans les 2 heures, puis la livraison effectuée en 4 heures. Les livreurs peuvent accepter de 8 h à 14 h, heure du Cameroun.',
  c.reference
)
from public.commandes_vente as c
where c.id = n.commande_id and n.notifie_le is null
  and n.type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE');

create or replace function app_private.preparer_retrait_livraison()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if old.statut = 'A_ACCEPTER' and new.statut = 'EN_COURS' then
    if exists (select 1 from public.employes as e
      where e.id = new.livreur_id and e.role = 'LIVREUR')
      and not app_private.horaire_acceptation_livreur(clock_timestamp()) then
      raise exception using errcode = '55000',
        message = 'Les livreurs peuvent accepter une commande de 8 h à 14 h, heure du Cameroun';
    end if;
    if new.livreur_id = old.livreur_retrait_expire_id then
      raise exception using errcode = '55000',
        message = 'Cette commande a été remise en attente pour un autre livreur après expiration du retrait';
    end if;
    new.livreur_retrait_expire_id := null;
    new.livrer_avant := null;
    new.retrait_confirme_le := null;
    new.retrait_confirme_par := null;
    delete from public.scans_retrait_livraison as s
    using public.commandes_vente_lignes as l
    where s.ligne_id = l.id and l.commande_id = new.commande_id;
  end if;
  if old.statut = 'EN_COURS' and old.retrait_confirme_le is null
    and new.retrait_confirme_le is not null
    and coalesce(old.acceptee_le, old.affectee_le) + interval '2 hours' <= clock_timestamp() then
    raise exception using errcode = '55000',
      message = 'Le délai de deux heures pour confirmer le retrait est dépassé';
  end if;
  if old.statut <> 'LIVREE' and new.statut = 'LIVREE'
    and old.retrait_confirme_le is null then
    raise exception using errcode = '55000',
      message = 'Scannez les articles et confirmez le retrait avant la livraison';
  end if;
  return new;
end
$function$;

create function app_private.verifier_delai_scan_retrait()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if exists (
    select 1
    from public.commandes_vente_lignes as cl
    join public.livraisons_commandes_vente as l on l.commande_id = cl.commande_id
    where cl.id = new.ligne_id and l.statut = 'EN_COURS'
      and l.retrait_confirme_le is null
      and coalesce(l.acceptee_le, l.affectee_le) <= clock_timestamp() - interval '2 hours'
  ) then
    raise exception using errcode = '55000',
      message = 'Le délai de deux heures pour confirmer le retrait est dépassé';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_delai_scan_retrait() from public, anon, authenticated;
create trigger verifier_delai_scan_retrait
  before insert or update on public.scans_retrait_livraison
  for each row execute function app_private.verifier_delai_scan_retrait();

create or replace function public.expirer_livraisons_commandes()
returns integer language plpgsql security definer set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_count integer := 0;
  v_expirees integer;
  v_maintenant timestamptz;
begin
  for v_livraison in
    select l.* from public.livraisons_commandes_vente as l
    where l.statut = 'EN_COURS' and l.retrait_confirme_le is null
      and coalesce(l.acceptee_le, l.affectee_le) <= clock_timestamp() - interval '2 hours'
    order by coalesce(l.acceptee_le, l.affectee_le), l.commande_id
    for update skip locked
  loop
    v_maintenant := clock_timestamp();
    update public.livraisons_commandes_vente
    set statut = 'A_ACCEPTER', livreur_id = null,
        livreur_retrait_expire_id = v_livraison.livreur_id,
        affectee_le = v_maintenant,
        accepter_avant = v_maintenant + interval '1 hour',
        acceptee_le = null, livrer_avant = null, terminee_le = null,
        motif_non_livree = null, retrait_confirme_par = null,
        updated_at = v_maintenant
    where commande_id = v_livraison.commande_id;

    delete from public.scans_retrait_livraison as s
    using public.commandes_vente_lignes as cl
    where s.ligne_id = cl.id and cl.commande_id = v_livraison.commande_id;

    update public.notifications_livraisons
    set notifie_le = coalesce(notifie_le, v_maintenant)
    where commande_id = v_livraison.commande_id
      and type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE') and notifie_le is null;

    insert into public.notifications_livraisons (employe_id, commande_id, type, message)
    select e.id, c.id, 'LIVRAISON_EXPIREE',
      format('Le délai de retrait de la commande %s a expiré. Elle est proposée à un autre livreur.', c.reference)
    from public.commandes_vente as c
    join public.employes as e on e.actif is true
      and (e.id = v_livraison.livreur_id or e.role in ('PROPRIETAIRE', 'GESTIONNAIRE'))
    where c.id = v_livraison.commande_id;

    insert into public.notifications_livraisons (employe_id, commande_id, type, message)
    select e.id, c.id, 'LIVRAISON_REACTIVEE',
      format('La commande %s est de nouveau disponible.', c.reference)
    from public.commandes_vente as c
    join public.employes as e on e.actif is true
      and e.role in ('LIVREUR', 'VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE')
      and e.id is distinct from v_livraison.livreur_id
    where c.id = v_livraison.commande_id;
    v_count := v_count + 1;
  end loop;

  with expirees as (
    update public.livraisons_commandes_vente as l
    set statut = 'EXPIREE', updated_at = clock_timestamp()
    where (l.statut = 'A_ACCEPTER' and l.accepter_avant <= clock_timestamp())
       or (l.statut = 'EN_COURS' and l.livrer_avant <= clock_timestamp())
    returning l.commande_id, l.livreur_id
  ),
  avis as (
    insert into public.notifications_livraisons (employe_id, commande_id, type, message)
    select e.id, expirees.commande_id, 'LIVRAISON_EXPIREE',
      format('La livraison de la commande %s a expiré. Un propriétaire ou gestionnaire peut la réactiver.', c.reference)
    from expirees
    join public.commandes_vente as c on c.id = expirees.commande_id
    join public.employes as e on e.actif is true
      and (e.id = expirees.livreur_id or e.role in ('PROPRIETAIRE', 'GESTIONNAIRE'))
    returning id
  )
  select count(*) into v_expirees from expirees;
  return v_count + v_expirees;
end
$function$;

alter function public.get_mes_livraisons() set schema app_private;
revoke all on function app_private.get_mes_livraisons() from public, anon, authenticated;
create function public.get_mes_livraisons()
returns table (
  commande_id uuid, reference text, client text, client_telephone text,
  adresse_livraison text, total integer, frais_livraison integer, statut text,
  affectee_le timestamptz, accepter_avant timestamptz, acceptee_le timestamptz,
  livrer_avant timestamptz, terminee_le timestamptz, motif_non_livree text, lignes jsonb
)
language sql stable security definer set search_path = ''
as $function$
  select offre.*
  from app_private.get_mes_livraisons() as offre
  join public.livraisons_commandes_vente as l on l.commande_id = offre.commande_id
  where l.statut <> 'A_ACCEPTER'
    or l.livreur_retrait_expire_id is distinct from public.current_employe_id()
$function$;
revoke all on function public.get_mes_livraisons() from public, anon, authenticated;
grant execute on function public.get_mes_livraisons() to authenticated;

create or replace function public.get_notifications_livraisons()
returns table (id uuid, commande_id uuid, type text, message text, created_at timestamptz)
language sql stable security definer set search_path = ''
as $function$
  select n.id, n.commande_id, n.type, n.message, n.created_at
  from public.notifications_livraisons as n
  where n.employe_id = public.current_employe_id()
    and n.notifie_le is null
    and (
      n.type not in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE')
      or exists (
        select 1 from public.livraisons_commandes_vente as l
        where l.commande_id = n.commande_id and l.statut = 'A_ACCEPTER'
          and l.accepter_avant > now()
          and (l.livreur_id is null or l.livreur_id = public.current_employe_id())
          and l.livreur_retrait_expire_id is distinct from public.current_employe_id()
      )
    )
  order by n.created_at
$function$;