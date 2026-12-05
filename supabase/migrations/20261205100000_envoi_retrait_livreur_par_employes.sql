-- Envoi d'une commande à un livreur ou retrait avant acceptation, ouvert au
-- propriétaire, aux gestionnaires et aux vendeurs (vendeur : commandes suivies
-- ou créées par lui). Le livreur ne voit que ses commandes et les offres ouvertes.

create or replace function app_private.peut_gerer_envoi_livreur(
  p_commande_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select case public.current_employe_role()
    when 'PROPRIETAIRE' then true
    when 'GESTIONNAIRE' then true
    when 'VENDEUR' then exists (
      select 1
      from public.commandes_vente as c
      where c.id = p_commande_id
        and (
          c.cree_par = public.current_employe_id()
          or exists (
            select 1
            from public.commandes_vente_assignees as a
            where a.commande_id = c.id
              and a.employe_id = public.current_employe_id()
          )
        )
    )
    else false
  end
$function$;

create or replace function public.get_livreurs_actifs()
returns table (id uuid, prenom text, nom text)
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_role() not in
    ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Accès refusé';
  end if;
  return query
  select e.id, e.prenom::text, e.nom::text
  from public.employes as e
  where e.role = 'LIVREUR' and e.actif is true
  order by e.prenom, e.nom;
end
$function$;

create or replace function public.assigner_livreur_commande_vente(
  p_commande_id uuid,
  p_livreur_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_vente%rowtype;
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_livreur public.employes%rowtype;
begin
  if v_employe_id is null
    or not app_private.peut_gerer_envoi_livreur(p_commande_id) then
    raise exception using errcode = '42501',
      message = 'Vous ne pouvez pas envoyer cette commande à un livreur';
  end if;
  if p_livreur_id is null then
    raise exception using errcode = '22023',
      message = 'Choisissez un livreur';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null or v_commande.statut <> 'EN_ATTENTE' then
    raise exception using errcode = '55000',
      message = 'Seule une commande validée peut être envoyée à un livreur';
  end if;

  select e.* into v_livreur
  from public.employes as e
  where e.id = p_livreur_id and e.role = 'LIVREUR' and e.actif is true;
  if v_livreur.id is null then
    raise exception using errcode = '22023',
      message = 'Choisissez un livreur actif';
  end if;

  select l.* into v_livraison
  from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id
  for update;
  if v_livraison.commande_id is not null
    and v_livraison.statut not in ('A_ACCEPTER', 'EXPIREE', 'NON_LIVREE') then
    raise exception using errcode = '55000',
      message = 'Cette commande a déjà été acceptée par un livreur';
  end if;

  insert into public.livraisons_commandes_vente (
    commande_id, livreur_id, affecte_par, statut, affectee_le,
    accepter_avant, acceptee_le, livrer_avant, terminee_le,
    motif_non_livree, updated_at
  ) values (
    p_commande_id, p_livreur_id, v_employe_id, 'A_ACCEPTER', now(),
    now() + interval '1 hour', null, null, null, null, now()
  )
  on conflict (commande_id) do update
  set livreur_id = excluded.livreur_id,
      affecte_par = excluded.affecte_par,
      statut = 'A_ACCEPTER',
      affectee_le = now(),
      accepter_avant = now() + interval '1 hour',
      acceptee_le = null,
      livrer_avant = null,
      terminee_le = null,
      motif_non_livree = null,
      updated_at = now()
  returning * into v_livraison;

  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  ) values (
    p_livreur_id,
    p_commande_id,
    'A_ACCEPTER',
    format(
      'La commande %s vous a été envoyée. Acceptez la livraison.',
      v_commande.reference
    )
  );
  update public.commandes_vente
  set livreur_id = p_livreur_id, updated_at = now()
  where id = p_commande_id;

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'livreur_id', p_livreur_id,
    'statut', v_livraison.statut,
    'accepter_avant', v_livraison.accepter_avant
  );
end
$function$;

create or replace function public.retirer_livreur_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_ancien uuid;
  v_reference text;
begin
  if public.current_employe_id() is null
    or not app_private.peut_gerer_envoi_livreur(p_commande_id) then
    raise exception using errcode = '42501',
      message = 'Vous ne pouvez pas retirer cette commande au livreur';
  end if;

  select l.* into v_livraison
  from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id
  for update;
  if v_livraison.commande_id is null
    or v_livraison.statut <> 'A_ACCEPTER'
    or v_livraison.livreur_id is null then
    raise exception using errcode = '55000',
      message = 'Aucun livreur en attente d’acceptation pour cette commande';
  end if;

  v_ancien := v_livraison.livreur_id;
  update public.livraisons_commandes_vente
  set livreur_id = null, updated_at = now()
  where commande_id = p_commande_id;
  update public.commandes_vente
  set livreur_id = null, updated_at = now()
  where id = p_commande_id
  returning reference into v_reference;

  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  ) values (
    v_ancien,
    p_commande_id,
    'A_ACCEPTER',
    format('La commande %s vous a été retirée.', v_reference)
  );

  return jsonb_build_object('commande_id', p_commande_id, 'livreur_id', null);
end
$function$;

revoke all on function public.get_livreurs_actifs() from public, anon;
revoke all on function public.assigner_livreur_commande_vente(uuid, uuid)
  from public, anon;
revoke all on function public.retirer_livreur_commande_vente(uuid)
  from public, anon;
grant execute on function public.get_livreurs_actifs() to authenticated;
grant execute on function public.assigner_livreur_commande_vente(uuid, uuid)
  to authenticated;
grant execute on function public.retirer_livreur_commande_vente(uuid)
  to authenticated;
revoke all on function app_private.peut_gerer_envoi_livreur(uuid)
  from public, anon;
grant execute on function app_private.peut_gerer_envoi_livreur(uuid)
  to authenticated;
