-- Suivi visible des commandes de vente et acceptation d'une livraison par un
-- vendeur, un gestionnaire ou le propriétaire tant qu'aucun livreur n'a accepté.

create or replace function public.get_suivi_commandes_vente()
returns table (
  commande_id uuid,
  cree_par_nom text,
  suivi jsonb,
  livreur_id uuid,
  livreur_nom text,
  livreur_role text,
  livraison_statut text,
  acceptee_le timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
begin
  if v_employe_id is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  return query
  select
    c.id,
    nullif(btrim(concat_ws(' ', createur.prenom, createur.nom)), ''),
    coalesce(
      (
        select jsonb_agg(
          jsonb_build_object(
            'id', e.id,
            'nom', nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
            'role', e.role
          )
          order by e.prenom, e.nom
        )
        from public.commandes_vente_assignees as a
        join public.employes as e on e.id = a.employe_id
        where a.commande_id = c.id
      ),
      '[]'::jsonb
    ),
    l.livreur_id,
    nullif(btrim(concat_ws(' ', liv.prenom, liv.nom)), ''),
    liv.role,
    l.statut,
    l.acceptee_le
  from public.commandes_vente as c
  join public.employes as createur on createur.id = c.cree_par
  left join public.livraisons_commandes_vente as l on l.commande_id = c.id
  left join public.employes as liv on liv.id = l.livreur_id
  where v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
    or c.cree_par = v_employe_id
    or c.assigne_a = v_employe_id
    or l.livreur_id = v_employe_id
    or exists (
      select 1
      from public.commandes_vente_assignees as a
      where a.commande_id = c.id and a.employe_id = v_employe_id
    );
end
$function$;

revoke all on function public.get_suivi_commandes_vente()
  from public, anon, authenticated;
grant execute on function public.get_suivi_commandes_vente()
  to authenticated;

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
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_nom text;
begin
  if v_employe_id is null
    or v_role not in ('LIVREUR', 'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501',
      message = 'Employé non autorisé';
  end if;
  if v_role = 'VENDEUR' and not exists (
    select 1
    from public.commandes_vente_assignees as a
    where a.commande_id = p_commande_id and a.employe_id = v_employe_id
  ) then
    raise exception using errcode = '42501',
      message = 'Vous ne suivez pas cette commande';
  end if;

  perform public.expirer_livraisons_commandes();
  update public.livraisons_commandes_vente as l
  set livreur_id = v_employe_id,
      statut = 'EN_COURS',
      acceptee_le = now(),
      livrer_avant = now() + interval '2 hours',
      updated_at = now()
  where l.commande_id = p_commande_id
    and (l.livreur_id is null or l.livreur_id = v_employe_id)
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
  select nullif(btrim(concat_ws(' ', e.prenom, e.nom)), '') into v_nom
  from public.employes as e
  where e.id = v_employe_id;

  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  )
  select e.id, p_commande_id, 'LIVRAISON_DEMARREE',
    format(
      '%s a accepté la livraison de la commande %s.',
      coalesce(v_nom, 'Le livreur'),
      v_commande.reference
    )
  from public.employes as e
  where e.actif is true
    and e.id <> v_employe_id
    and (
      e.role in ('PROPRIETAIRE', 'GESTIONNAIRE')
      or e.id = v_commande.cree_par
      or exists (
        select 1 from public.commandes_vente_assignees as a
        where a.commande_id = p_commande_id and a.employe_id = e.id
      )
    );

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'livreur_id', v_livraison.livreur_id,
    'statut', v_livraison.statut,
    'livrer_avant', v_livraison.livrer_avant
  );
end
$function$;

revoke all on function public.accepter_livraison_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.accepter_livraison_commande_vente(uuid)
  to authenticated;

create or replace function public.terminer_livraison_commande_vente(
  p_commande_id uuid,
  p_livree boolean,
  p_motif text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_commande public.commandes_vente%rowtype;
  v_type text;
  v_message text;
begin
  if public.current_employe_role() not in (
      'LIVREUR', 'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'
    )
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Employé non autorisé';
  end if;
  if p_livree is null then
    raise exception using errcode = '22023',
      message = 'Indiquez si la livraison a abouti';
  end if;
  if not p_livree and nullif(btrim(p_motif), '') is null then
    raise exception using errcode = '22023',
      message = 'Indiquez pourquoi la commande n’a pas été livrée';
  end if;

  perform public.expirer_livraisons_commandes();
  update public.livraisons_commandes_vente as l
  set statut = case when p_livree then 'LIVREE' else 'NON_LIVREE' end,
      terminee_le = now(),
      motif_non_livree = case
        when p_livree then null
        else btrim(p_motif)
      end,
      updated_at = now()
  where l.commande_id = p_commande_id
    and l.livreur_id = public.current_employe_id()
    and l.statut = 'EN_COURS'
    and l.livrer_avant > now()
  returning l.* into v_livraison;
  if v_livraison.commande_id is null then
    raise exception using errcode = '55000',
      message = 'La livraison a expiré ou n’est pas en cours';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id;

  if p_livree then
    v_type := 'LIVRAISON_TERMINEE';
    v_message := format(
      'La commande %s a été livrée. Le vendeur ou le gestionnaire peut terminer la vente.',
      v_commande.reference
    );
    insert into public.notifications_livraisons (
      employe_id, commande_id, type, message
    )
    select e.id, p_commande_id, v_type, v_message
    from public.employes as e
    where e.actif is true
      and e.id <> public.current_employe_id()
      and (
        e.role in ('PROPRIETAIRE', 'GESTIONNAIRE')
        or e.id = v_commande.cree_par
        or exists (
          select 1 from public.commandes_vente_assignees as a
          where a.commande_id = p_commande_id and a.employe_id = e.id
        )
      );
  else
    v_type := 'LIVRAISON_NON_EFFECTUEE';
    v_message := format(
      'La commande %s n’a pas été livrée : %s. Un propriétaire ou gestionnaire peut la réactiver.',
      v_commande.reference,
      btrim(p_motif)
    );
    insert into public.notifications_livraisons (
      employe_id, commande_id, type, message
    )
    select e.id, p_commande_id, v_type, v_message
    from public.employes as e
    where e.actif is true
      and e.id <> public.current_employe_id()
      and (
        e.role in ('PROPRIETAIRE', 'GESTIONNAIRE')
        or e.id = v_commande.cree_par
      );
  end if;

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'statut', v_livraison.statut,
    'motif', v_livraison.motif_non_livree
  );
end
$function$;

revoke all on function public.terminer_livraison_commande_vente(uuid, boolean, text)
  from public, anon, authenticated;
grant execute on function public.terminer_livraison_commande_vente(uuid, boolean, text)
  to authenticated;
