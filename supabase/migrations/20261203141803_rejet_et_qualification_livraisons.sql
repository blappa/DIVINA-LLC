alter table public.livraisons_commandes_vente
  drop constraint livraisons_commandes_vente_statut_check;
alter table public.livraisons_commandes_vente
  add constraint livraisons_commandes_vente_statut_check
  check (statut in ('A_ACCEPTER', 'EN_COURS', 'RETOUR_A_CONFIRMER', 'LIVREE', 'NON_LIVREE', 'EXPIREE'));

create table app_private.qualifications_livraison (
  employe_id uuid primary key references public.employes(id) on delete cascade,
  rejets integer not null default 0 check (rejets >= 0),
  suspendu boolean not null default false,
  derniere_commande_id uuid references public.commandes_vente(id) on delete set null
);
alter table app_private.qualifications_livraison enable row level security;
revoke all on app_private.qualifications_livraison from public, anon, authenticated;

create function app_private.verifier_qualification_livraison()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_suspendu boolean;
begin
  if old.statut = 'A_ACCEPTER' and new.statut = 'EN_COURS' then
    select q.suspendu into v_suspendu
    from app_private.qualifications_livraison as q
    join public.employes as e on e.id = q.employe_id
    where q.employe_id = new.livreur_id and e.role <> 'PROPRIETAIRE'
    for update of q;
    if v_suspendu then
      raise exception using errcode = '55000',
        message = 'Votre accès aux livraisons est suspendu. Contactez le propriétaire.';
    end if;
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_qualification_livraison() from public, anon, authenticated;
create trigger verifier_qualification_livraison
  before update on public.livraisons_commandes_vente
  for each row execute function app_private.verifier_qualification_livraison();

create function app_private.reproposer_livraison(p_commande_id uuid, p_ancien_livreur uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_maintenant timestamptz := clock_timestamp();
begin
  update public.livraisons_commandes_vente
  set statut = 'A_ACCEPTER', livreur_id = null,
      livreur_retrait_expire_id = p_ancien_livreur,
      affectee_le = v_maintenant, accepter_avant = v_maintenant + interval '1 hour',
      acceptee_le = null, livrer_avant = null, terminee_le = null,
      motif_non_livree = null, retrait_confirme_le = null,
      retrait_confirme_par = null, updated_at = v_maintenant
  where commande_id = p_commande_id;

  delete from public.scans_retrait_livraison as s
  using public.commandes_vente_lignes as cl
  where s.ligne_id = cl.id and cl.commande_id = p_commande_id;

  update public.notifications_livraisons
  set notifie_le = coalesce(notifie_le, v_maintenant)
  where commande_id = p_commande_id and notifie_le is null
    and type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE');

  insert into public.notifications_livraisons (employe_id, commande_id, type, message)
  select e.id, p_commande_id, 'LIVRAISON_REACTIVEE', ''
  from public.employes as e
  where e.actif is true and e.id is distinct from p_ancien_livreur
    and e.role in ('LIVREUR', 'VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE');
end
$function$;
revoke all on function app_private.reproposer_livraison(uuid, uuid) from public, anon, authenticated;

create function public.rejeter_livraison_commande_vente(p_commande_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_rejets integer := 0;
  v_suspendu boolean := false;
begin
  if v_employe is null or coalesce(v_role, '') not in ('LIVREUR', 'VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select l.* into v_livraison from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id and l.livreur_id = v_employe
    and l.statut = 'EN_COURS'
  for update;
  if not found then
    raise exception using errcode = '55000', message = 'Cette livraison ne vous est plus attribuée';
  end if;
  if v_livraison.retrait_confirme_le is null
    and coalesce(v_livraison.acceptee_le, v_livraison.affectee_le) + interval '2 hours' <= clock_timestamp() then
    raise exception using errcode = '55000', message = 'Le délai de retrait est dépassé';
  end if;

  if v_role <> 'PROPRIETAIRE' then
    insert into app_private.qualifications_livraison as q (employe_id, rejets, suspendu, derniere_commande_id)
    values (v_employe, 1, false, p_commande_id)
    on conflict (employe_id) do update
      set rejets = q.rejets + 1,
          suspendu = q.suspendu or q.rejets + 1 > 10,
          derniere_commande_id = excluded.derniere_commande_id
    returning rejets, suspendu into v_rejets, v_suspendu;
  end if;

  if v_livraison.retrait_confirme_le is null then
    perform app_private.reproposer_livraison(p_commande_id, v_employe);
  else
    update public.livraisons_commandes_vente
    set statut = 'RETOUR_A_CONFIRMER', updated_at = clock_timestamp()
    where commande_id = p_commande_id;
  end if;

  insert into public.notifications_livraisons (employe_id, commande_id, type, message)
  select e.id, p_commande_id, 'LIVRAISON_NON_EFFECTUEE',
    format('%s a rejeté la commande %s.%s%s',
      coalesce(nullif(btrim(concat_ws(' ', auteur.prenom, auteur.nom)), ''), 'Un employé'),
      c.reference,
      case when v_livraison.retrait_confirme_le is null then ' Elle est de nouveau proposée.' else ' Confirmez le retour physique des articles avant de la reproposer.' end,
      case when v_suspendu then ' Son accès aux livraisons est suspendu ; seul le propriétaire peut le réactiver.' else '' end)
  from public.commandes_vente as c
  join public.employes as auteur on auteur.id = v_employe
  join public.employes as e on e.actif is true
    and (e.role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') or e.id = v_employe)
  where c.id = p_commande_id;

  return jsonb_build_object('retour_a_confirmer', v_livraison.retrait_confirme_le is not null,
    'rejets', v_rejets, 'suspendu', v_suspendu);
end
$function$;
revoke all on function public.rejeter_livraison_commande_vente(uuid) from public, anon, authenticated;
grant execute on function public.rejeter_livraison_commande_vente(uuid) to authenticated;

alter function public.get_retraits_livraison() set schema app_private;
revoke all on function app_private.get_retraits_livraison() from public, anon, authenticated;
create function public.get_retraits_livraison()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_retraits jsonb;
begin
  v_retraits := app_private.get_retraits_livraison();
  return v_retraits || coalesce((
    select jsonb_agg(jsonb_build_object(
      'type', 'RETOUR', 'commande_id', l.commande_id, 'reference', c.reference,
      'livreur', nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
      'lignes', (select jsonb_agg(jsonb_build_object('produit', cl.produit,
        'code', cl.code, 'quantite', cl.quantite) order by cl.produit, cl.id)
        from public.commandes_vente_lignes as cl where cl.commande_id = l.commande_id)
    ) order by l.updated_at)
    from public.livraisons_commandes_vente as l
    join public.commandes_vente as c on c.id = l.commande_id
    join public.employes as e on e.id = l.livreur_id
    where l.statut = 'RETOUR_A_CONFIRMER'
      and public.current_employe_role() = 'PROPRIETAIRE'
  ), '[]'::jsonb);
end
$function$;
revoke all on function public.get_retraits_livraison() from public, anon, authenticated;
grant execute on function public.get_retraits_livraison() to authenticated;

create function public.confirmer_retour_livraison(p_commande_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Confirmation du retour réservée au propriétaire';
  end if;
  select l.* into v_livraison from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id and l.statut = 'RETOUR_A_CONFIRMER'
  for update;
  if not found then
    raise exception using errcode = '55000', message = 'Retour déjà confirmé ou indisponible';
  end if;
  perform app_private.reproposer_livraison(p_commande_id, v_livraison.livreur_id);
end
$function$;
revoke all on function public.confirmer_retour_livraison(uuid) from public, anon, authenticated;
grant execute on function public.confirmer_retour_livraison(uuid) to authenticated;

create function public.get_qualification_livraison(p_employe_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_result jsonb;
begin
  if public.current_employe_id() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select jsonb_build_object('rejets', coalesce(q.rejets, 0), 'suspendu', coalesce(q.suspendu, false))
  into v_result from public.employes as e
  left join app_private.qualifications_livraison as q on q.employe_id = e.id
  where e.id = p_employe_id and e.role <> 'PROPRIETAIRE';
  if v_result is null then
    raise exception using errcode = 'P0002', message = 'Employé introuvable';
  end if;
  return v_result;
end
$function$;
revoke all on function public.get_qualification_livraison(uuid) from public, anon, authenticated;
grant execute on function public.get_qualification_livraison(uuid) to authenticated;

create function public.reactiver_qualification_livraison(p_employe_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande uuid;
begin
  if public.current_employe_id() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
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
      'Le propriétaire a réactivé votre accès aux livraisons.');
  end if;
end
$function$;
revoke all on function public.reactiver_qualification_livraison(uuid) from public, anon, authenticated;
grant execute on function public.reactiver_qualification_livraison(uuid) to authenticated;