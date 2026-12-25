create function app_private.verrouiller_gestion_livraisons(p_employe_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text;
  v_groupe uuid;
  v_cible_role text;
  v_cible_groupe uuid;
begin
  select e.role, e.groupe_id into v_role, v_groupe
  from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true
  for share;

  if v_role is null or v_role not in ('ADMINISTRATEUR', 'PROPRIETAIRE') then
    raise exception using errcode = '42501',
      message = 'Gestion des livraisons non autorisée';
  end if;

  select e.role, e.groupe_id into v_cible_role, v_cible_groupe
  from public.employes e
  where e.id = p_employe_id
  for update;
  if not found or v_cible_role not in ('GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    raise exception using errcode = 'P0002', message = 'Employé introuvable';
  end if;
  if v_role = 'PROPRIETAIRE'
    and (v_groupe is null or v_cible_groupe is distinct from v_groupe) then
    raise exception using errcode = '42501',
      message = 'Cet employé appartient à un autre groupe';
  end if;
end
$function$;
revoke all on function app_private.verrouiller_gestion_livraisons(uuid)
  from public, anon, authenticated;

create or replace function app_private.verifier_qualification_livraison()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_suspendu boolean;
begin
  if old.statut = 'A_ACCEPTER' and new.statut = 'EN_COURS' then
    perform 1 from public.employes e
    where e.id = new.livreur_id and e.role <> 'PROPRIETAIRE'
    for update;
    if found then
      select q.suspendu into v_suspendu
      from app_private.qualifications_livraison q
      where q.employe_id = new.livreur_id;
      if v_suspendu then
        raise exception using errcode = '55000',
          message = 'Votre accès aux livraisons est suspendu. Contactez le propriétaire.';
      end if;
    end if;
  end if;
  return new;
end
$function$;

create or replace function public.get_qualification_livraison(p_employe_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = ''
as $function$
declare
  v_result jsonb;
begin
  perform app_private.verrouiller_gestion_livraisons(p_employe_id);
  select jsonb_build_object(
    'rejets', coalesce(q.rejets, 0), 'suspendu', coalesce(q.suspendu, false)
  ) into v_result
  from public.employes e
  left join app_private.qualifications_livraison q on q.employe_id = e.id
  where e.id = p_employe_id;
  return v_result;
end
$function$;

create or replace function public.reactiver_qualification_livraison(p_employe_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande uuid;
begin
  perform app_private.verrouiller_gestion_livraisons(p_employe_id);
  update app_private.qualifications_livraison
  set rejets = 0, suspendu = false
  where employe_id = p_employe_id and suspendu
  returning derniere_commande_id into v_commande;
  if not found then
    raise exception using errcode = '55000', message = 'Cet employé n’est pas suspendu';
  end if;
  if v_commande is not null then
    insert into public.notifications_livraisons (employe_id, commande_id, type, message)
    values (p_employe_id, v_commande, 'LIVRAISON_DEMARREE',
      'Votre accès aux livraisons a été réactivé.');
  end if;
end
$function$;

create function public.suspendre_qualification_livraison(p_employe_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  perform app_private.verrouiller_gestion_livraisons(p_employe_id);
  insert into app_private.qualifications_livraison (employe_id, suspendu)
  values (p_employe_id, true)
  on conflict (employe_id) do update set suspendu = true;
end
$function$;
revoke all on function public.suspendre_qualification_livraison(uuid)
  from public, anon, authenticated;
grant execute on function public.suspendre_qualification_livraison(uuid)
  to authenticated;

create or replace function public.get_mes_livraisons()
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
    or (
      l.livreur_retrait_expire_id is distinct from public.current_employe_id()
      and not exists (
        select 1 from app_private.qualifications_livraison q
        where q.employe_id = public.current_employe_id() and q.suspendu
      )
    )
$function$;

create or replace function public.get_notifications_livraisons()
returns table (
  id uuid, commande_id uuid, type text, message text, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $function$
  select n.id, n.commande_id, n.type, n.message, n.created_at
  from public.notifications_livraisons as n
  join public.commandes_vente as c on c.id = n.commande_id
  where n.employe_id = public.current_employe_id()
    and n.notifie_le is null
    and c.archive_le is null
    and (
      n.type not in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE')
      or (
        not exists (
          select 1 from app_private.qualifications_livraison q
          where q.employe_id = n.employe_id and q.suspendu
        )
        and exists (
          select 1 from public.livraisons_commandes_vente as l
          where l.commande_id = n.commande_id
            and l.statut = 'A_ACCEPTER'
            and l.accepter_avant > now()
            and (l.livreur_id is null or l.livreur_id = public.current_employe_id())
            and l.livreur_retrait_expire_id is distinct from public.current_employe_id()
        )
      )
    )
  order by n.created_at
$function$;

create function app_private.filtrer_offre_livraison_suspendue()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE') and exists (
    select 1 from app_private.qualifications_livraison q
    where q.employe_id = new.employe_id and q.suspendu
  ) then
    return null;
  end if;
  return new;
end
$function$;
revoke all on function app_private.filtrer_offre_livraison_suspendue()
  from public, anon, authenticated;
create trigger filtrer_offre_livraison_suspendue
before insert on public.notifications_livraisons
for each row execute function app_private.filtrer_offre_livraison_suspendue();