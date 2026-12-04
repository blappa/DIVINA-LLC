alter table public.livraisons_commandes_vente
  add column retrait_confirme_le timestamptz,
  add column retrait_confirme_par uuid references public.employes(id);

create table public.scans_retrait_livraison (
  ligne_id uuid primary key references public.commandes_vente_lignes(id) on delete cascade,
  quantite integer not null check (quantite > 0)
);
alter table public.scans_retrait_livraison enable row level security;
revoke all on public.scans_retrait_livraison from public, anon, authenticated;

create function app_private.preparer_retrait_livraison()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if old.statut = 'A_ACCEPTER' and new.statut = 'EN_COURS' then
    new.livrer_avant := null;
    new.retrait_confirme_le := null;
    new.retrait_confirme_par := null;
    delete from public.scans_retrait_livraison as s
    using public.commandes_vente_lignes as l
    where s.ligne_id = l.id and l.commande_id = new.commande_id;
  end if;
  if old.statut <> 'LIVREE' and new.statut = 'LIVREE'
    and old.retrait_confirme_le is null then
    raise exception using errcode = '55000',
      message = 'Scannez les articles et confirmez le retrait avant la livraison';
  end if;
  return new;
end
$function$;
revoke all on function app_private.preparer_retrait_livraison() from public, anon, authenticated;
create trigger preparer_retrait_livraison
  before update on public.livraisons_commandes_vente
  for each row execute function app_private.preparer_retrait_livraison();

update public.livraisons_commandes_vente
set livrer_avant = null, retrait_confirme_le = null, retrait_confirme_par = null
where statut = 'EN_COURS';

create function public.get_retraits_livraison()
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
begin
  if v_employe is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé de boutique non autorisé';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'commande_id', l.commande_id,
      'reference', c.reference,
      'livreur', nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
      'scannes', coalesce(s.scannes, 0),
      'attendus', coalesce(s.attendus, 0)
    ) order by l.acceptee_le)
    from public.livraisons_commandes_vente as l
    join public.commandes_vente as c on c.id = l.commande_id
    join public.employes as e on e.id = l.livreur_id
    left join lateral (
      select sum(coalesce(sr.quantite, 0)) as scannes, sum(cl.quantite) as attendus
      from public.commandes_vente_lignes as cl
      left join public.scans_retrait_livraison as sr on sr.ligne_id = cl.id
      where cl.commande_id = l.commande_id
    ) as s on true
    where l.statut = 'EN_COURS' and l.retrait_confirme_le is null
  ), '[]'::jsonb);
end
$function$;
revoke all on function public.get_retraits_livraison() from public, anon, authenticated;
grant execute on function public.get_retraits_livraison() to authenticated;

create function public.get_retrait_livraison(p_commande_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if v_employe is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_livraison from public.livraisons_commandes_vente
  where commande_id = p_commande_id and statut = 'EN_COURS'
    and (livreur_id = v_employe or v_role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'));
  if v_livraison.commande_id is null then
    raise exception using errcode = '42501', message = 'Retrait inaccessible';
  end if;
  return (
    select jsonb_build_object(
      'reference', c.reference,
      'livreur', nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
      'confirme_le', v_livraison.retrait_confirme_le,
      'livrer_avant', v_livraison.livrer_avant,
      'peut_scanner', v_livraison.livreur_id = v_employe and v_livraison.retrait_confirme_le is null,
      'peut_confirmer', v_role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') and v_livraison.retrait_confirme_le is null,
      'lignes', coalesce((
        select jsonb_agg(jsonb_build_object(
          'code', cl.code, 'produit', cl.produit, 'quantite', cl.quantite,
          'scannes', coalesce(sr.quantite, 0), 'image_url', cl.image_produit_url
        ) order by cl.produit, cl.id)
        from public.commandes_vente_lignes as cl
        left join public.scans_retrait_livraison as sr on sr.ligne_id = cl.id
        where cl.commande_id = p_commande_id
      ), '[]'::jsonb)
    )
    from public.commandes_vente as c
    join public.employes as e on e.id = v_livraison.livreur_id
    where c.id = p_commande_id
  );
end
$function$;
revoke all on function public.get_retrait_livraison(uuid) from public, anon, authenticated;
grant execute on function public.get_retrait_livraison(uuid) to authenticated;

create function public.scanner_retrait_livraison(p_commande_id uuid, p_code text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_quantite integer;
begin
  if public.current_employe_id() is null or public.current_employe_role() is null
    or public.current_employe_role() not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_livraison from public.livraisons_commandes_vente
  where commande_id = p_commande_id and livreur_id = public.current_employe_id()
    and statut = 'EN_COURS' and retrait_confirme_le is null for update;
  if v_livraison.commande_id is null then
    raise exception using errcode = '42501', message = 'Retrait inaccessible ou déjà confirmé';
  end if;
  if nullif(btrim(p_code), '') is null then
    raise exception using errcode = '22023', message = 'Code-barres obligatoire';
  end if;
  select cl.* into v_ligne from public.commandes_vente_lignes as cl
  left join public.scans_retrait_livraison as sr on sr.ligne_id = cl.id
  where cl.commande_id = p_commande_id and cl.code = btrim(p_code)
    and coalesce(sr.quantite, 0) < cl.quantite
  order by cl.id limit 1;
  if v_ligne.id is null then
    if exists (select 1 from public.commandes_vente_lignes
      where commande_id = p_commande_id and code = btrim(p_code)) then
      raise exception using errcode = '22023', message = 'Tous les exemplaires de cet article sont déjà scannés';
    end if;
    raise exception using errcode = '22023', message = 'Cet article ne figure pas dans la commande';
  end if;
  insert into public.scans_retrait_livraison as s (ligne_id, quantite)
  values (v_ligne.id, 1)
  on conflict (ligne_id) do update set quantite = s.quantite + 1
  returning quantite into v_quantite;
  return jsonb_build_object('produit', v_ligne.produit, 'scannes', v_quantite, 'attendus', v_ligne.quantite);
end
$function$;
revoke all on function public.scanner_retrait_livraison(uuid, text) from public, anon, authenticated;
grant execute on function public.scanner_retrait_livraison(uuid, text) to authenticated;

create function public.confirmer_retrait_livraison(p_commande_id uuid)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_confirme_le timestamptz;
begin
  if v_employe is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Confirmation réservée à la boutique';
  end if;
  select * into v_livraison from public.livraisons_commandes_vente
  where commande_id = p_commande_id and statut = 'EN_COURS'
    and retrait_confirme_le is null for update;
  if v_livraison.commande_id is null then
    raise exception using errcode = '55000', message = 'Retrait déjà confirmé ou indisponible';
  end if;
  if not exists (select 1 from public.commandes_vente_lignes where commande_id = p_commande_id)
    or exists (
      select 1 from public.commandes_vente_lignes as cl
      left join public.scans_retrait_livraison as sr on sr.ligne_id = cl.id
      where cl.commande_id = p_commande_id and coalesce(sr.quantite, 0) <> cl.quantite
    ) then
    raise exception using errcode = '55000', message = 'Tous les exemplaires doivent être scannés';
  end if;
  v_confirme_le := clock_timestamp();
  update public.livraisons_commandes_vente
  set retrait_confirme_le = v_confirme_le, retrait_confirme_par = v_employe,
      livrer_avant = v_confirme_le + interval '4 hours', updated_at = v_confirme_le
  where commande_id = p_commande_id returning * into v_livraison;
  insert into public.notifications_livraisons(employe_id, commande_id, type, message)
  select v_livraison.livreur_id, p_commande_id, 'LIVRAISON_DEMARREE',
    format('Retrait de la commande %s confirmé. Vous avez quatre heures pour livrer.', c.reference)
  from public.commandes_vente as c where c.id = p_commande_id;
  return jsonb_build_object('livrer_avant', v_livraison.livrer_avant);
end
$function$;
revoke all on function public.confirmer_retrait_livraison(uuid) from public, anon, authenticated;
grant execute on function public.confirmer_retrait_livraison(uuid) to authenticated;

create or replace function public.terminer_livraison_commande_vente(
  p_commande_id uuid, p_livree boolean, p_motif text default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_commande public.commandes_vente%rowtype;
  v_type text;
  v_message text;
begin
  if public.current_employe_id() is null or public.current_employe_role() is null
    or public.current_employe_role() not in ('LIVREUR', 'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if p_livree is null then
    raise exception using errcode = '22023', message = 'Indiquez si la livraison a abouti';
  end if;
  if not p_livree and nullif(btrim(p_motif), '') is null then
    raise exception using errcode = '22023', message = 'Indiquez pourquoi la commande n’a pas été livrée';
  end if;
  perform public.expirer_livraisons_commandes();
  update public.livraisons_commandes_vente as l
  set statut = case when p_livree then 'LIVREE' else 'NON_LIVREE' end,
      terminee_le = now(),
      motif_non_livree = case when p_livree then null else btrim(p_motif) end,
      updated_at = now()
  where l.commande_id = p_commande_id
    and l.livreur_id = public.current_employe_id()
    and l.statut = 'EN_COURS'
    and (l.livrer_avant > now() or (not p_livree and l.retrait_confirme_le is null))
  returning l.* into v_livraison;
  if v_livraison.commande_id is null then
    raise exception using errcode = '55000', message = 'La livraison a expiré ou n’est pas en cours';
  end if;
  select c.* into v_commande from public.commandes_vente as c where c.id = p_commande_id;
  if p_livree then
    v_type := 'LIVRAISON_TERMINEE';
    v_message := format(
      'La commande %s a été livrée. Le vendeur ou le gestionnaire peut terminer la vente.',
      v_commande.reference
    );
    insert into public.notifications_livraisons(employe_id, commande_id, type, message)
    select e.id, p_commande_id, v_type, v_message from public.employes as e
    where e.actif is true and e.id <> public.current_employe_id()
      and (
        e.role in ('PROPRIETAIRE', 'GESTIONNAIRE')
        or e.id = v_commande.cree_par
        or exists (select 1 from public.commandes_vente_assignees as a
          where a.commande_id = p_commande_id and a.employe_id = e.id)
      );
  else
    v_type := 'LIVRAISON_NON_EFFECTUEE';
    v_message := format(
      'La commande %s n’a pas été livrée : %s. Un propriétaire ou gestionnaire peut la réactiver.',
      v_commande.reference, btrim(p_motif)
    );
    insert into public.notifications_livraisons(employe_id, commande_id, type, message)
    select e.id, p_commande_id, v_type, v_message from public.employes as e
    where e.actif is true and e.id <> public.current_employe_id()
      and (e.role in ('PROPRIETAIRE', 'GESTIONNAIRE') or e.id = v_commande.cree_par);
  end if;
  return jsonb_build_object(
    'commande_id', p_commande_id, 'statut', v_livraison.statut, 'motif', v_livraison.motif_non_livree
  );
end
$function$;
revoke all on function public.terminer_livraison_commande_vente(uuid, boolean, text)
  from public, anon, authenticated;
grant execute on function public.terminer_livraison_commande_vente(uuid, boolean, text) to authenticated;