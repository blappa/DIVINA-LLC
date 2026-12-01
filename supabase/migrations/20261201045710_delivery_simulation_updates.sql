create table if not exists public.livraisons_commandes_vente (
  commande_id uuid primary key
    references public.commandes_vente (id) on delete cascade,
  livreur_id uuid not null references public.employes (id) on delete restrict,
  affecte_par uuid not null references public.employes (id) on delete restrict,
  statut text not null default 'A_ACCEPTER'
    check (
      statut in (
        'A_ACCEPTER',
        'EN_COURS',
        'LIVREE',
        'NON_LIVREE',
        'EXPIREE'
      )
    ),
  affectee_le timestamptz not null default now(),
  accepter_avant timestamptz not null,
  acceptee_le timestamptz,
  livrer_avant timestamptz,
  terminee_le timestamptz,
  motif_non_livree text,
  updated_at timestamptz not null default now()
);

create index if not exists livraisons_commandes_vente_driver_idx
  on public.livraisons_commandes_vente (livreur_id, affectee_le desc);
create index if not exists livraisons_commandes_vente_expiry_idx
  on public.livraisons_commandes_vente (statut, accepter_avant, livrer_avant)
  where statut in ('A_ACCEPTER', 'EN_COURS');

create or replace function public.verifier_etape_livraison_commande()
returns trigger
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if tg_table_name = 'commandes_vente_lignes' then
    if new.quantite_confirmee > old.quantite_confirmee then
      select l.* into v_livraison
      from public.livraisons_commandes_vente as l
      where l.commande_id = new.commande_id;
      if v_livraison.commande_id is not null
        and v_livraison.statut <> 'LIVREE' then
        raise exception using errcode = '55000',
          message = 'Le livreur doit marquer la commande comme livrée avant le scan';
      end if;
    end if;
    return new;
  end if;

  if new.statut = 'LIVREE' and old.statut <> 'LIVREE' then
    select l.* into v_livraison
    from public.livraisons_commandes_vente as l
    where l.commande_id = new.id;
    if v_livraison.commande_id is not null then
      if v_livraison.statut <> 'LIVREE' then
        raise exception using errcode = '55000',
          message = 'La livraison doit être confirmée par le livreur avant de terminer la vente';
      end if;
      new.livreur_id := v_livraison.livreur_id;
    end if;
  end if;
  return new;
end
$function$;

revoke all on function public.verifier_etape_livraison_commande()
  from public, anon, authenticated;

drop trigger if exists verifier_livraison_avant_scan
  on public.commandes_vente_lignes;
create trigger verifier_livraison_avant_scan
  before update of quantite_confirmee on public.commandes_vente_lignes
  for each row execute function public.verifier_etape_livraison_commande();

drop trigger if exists verifier_livraison_avant_cloture
  on public.commandes_vente;
create trigger verifier_livraison_avant_cloture
  before update of statut on public.commandes_vente
  for each row execute function public.verifier_etape_livraison_commande();

create table if not exists public.notifications_livraisons (
  id uuid primary key default gen_random_uuid(),
  employe_id uuid not null references public.employes (id) on delete cascade,
  commande_id uuid not null
    references public.commandes_vente (id) on delete cascade,
  type text not null
    check (
      type in (
        'A_ACCEPTER',
        'LIVRAISON_DEMARREE',
        'LIVRAISON_TERMINEE',
        'LIVRAISON_NON_EFFECTUEE',
        'LIVRAISON_EXPIREE',
        'LIVRAISON_REACTIVEE'
      )
    ),
  message text not null,
  created_at timestamptz not null default now(),
  notifie_le timestamptz
);

create index if not exists notifications_livraisons_unread_idx
  on public.notifications_livraisons (employe_id, created_at)
  where notifie_le is null;

alter table public.livraisons_commandes_vente enable row level security;
alter table public.notifications_livraisons enable row level security;
revoke all on public.livraisons_commandes_vente,
  public.notifications_livraisons from public, anon, authenticated;
grant select on public.livraisons_commandes_vente,
  public.notifications_livraisons to authenticated;

drop policy if exists livraisons_commandes_vente_read_access
  on public.livraisons_commandes_vente;
create policy livraisons_commandes_vente_read_access
  on public.livraisons_commandes_vente for select to authenticated
  using (
    public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
    or livreur_id = public.current_employe_id()
    or exists (
      select 1
      from public.commandes_vente_assignees as a
      where a.commande_id = livraisons_commandes_vente.commande_id
        and a.employe_id = public.current_employe_id()
    )
  );

drop policy if exists notifications_livraisons_read_self
  on public.notifications_livraisons;
create policy notifications_livraisons_read_self
  on public.notifications_livraisons for select to authenticated
  using (employe_id = public.current_employe_id());

create or replace function public.expirer_livraisons_commandes()
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_count integer;
begin
  with expirees as (
    update public.livraisons_commandes_vente as l
    set statut = 'EXPIREE',
        updated_at = clock_timestamp()
    where (
        l.statut = 'A_ACCEPTER'
        and l.accepter_avant <= clock_timestamp()
      )
      or (
        l.statut = 'EN_COURS'
        and l.livrer_avant <= clock_timestamp()
      )
    returning l.commande_id, l.livreur_id
  ),
  avis as (
    insert into public.notifications_livraisons (
      employe_id, commande_id, type, message
    )
    select
      e.id,
      expirees.commande_id,
      'LIVRAISON_EXPIREE',
      format(
        'La livraison de la commande %s a expiré. Un propriétaire ou gestionnaire peut la réactiver.',
        c.reference
      )
    from expirees
    join public.commandes_vente as c on c.id = expirees.commande_id
    join public.employes as e
      on e.actif is true
      and (
        e.id = expirees.livreur_id
        or e.role in ('PROPRIETAIRE', 'GESTIONNAIRE')
      )
    returning id
  )
  select count(*) into v_count from expirees;
  return coalesce(v_count, 0);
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
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or v_employe_id is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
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
      message = 'Seule une commande validée peut être affectée';
  end if;

  select e.* into v_livreur
  from public.employes as e
  where e.id = p_livreur_id
    and e.role = 'LIVREUR'
    and e.actif is true;
  if v_livreur.id is null then
    raise exception using errcode = '22023',
      message = 'Choisissez un livreur actif';
  end if;

  select l.* into v_livraison
  from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id
  for update;
  if v_livraison.commande_id is not null
    and v_livraison.statut not in ('EXPIREE', 'NON_LIVREE') then
    raise exception using errcode = '55000',
      message = 'Cette commande a déjà une livraison active ou terminée';
  end if;

  insert into public.livraisons_commandes_vente (
    commande_id, livreur_id, affecte_par, statut, affectee_le,
    accepter_avant, acceptee_le, livrer_avant, terminee_le,
    motif_non_livree, updated_at
  ) values (
    p_commande_id, p_livreur_id, v_employe_id, 'A_ACCEPTER', now(),
    now() + interval '10 minutes', null, null, null, null, now()
  )
  on conflict (commande_id) do update
  set livreur_id = excluded.livreur_id,
      affecte_par = excluded.affecte_par,
      statut = 'A_ACCEPTER',
      affectee_le = now(),
      accepter_avant = now() + interval '10 minutes',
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
      'La commande %s est prête. Acceptez la livraison dans les 10 minutes.',
      v_commande.reference
    )
  );
  update public.commandes_vente
  set livreur_id = p_livreur_id,
      updated_at = now()
  where id = p_commande_id;

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'livreur_id', p_livreur_id,
    'statut', v_livraison.statut,
    'accepter_avant', v_livraison.accepter_avant
  );
end
$function$;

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
set search_path = public, pg_temp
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
set search_path = public, pg_temp
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_commande public.commandes_vente%rowtype;
begin
  if public.current_employe_role() is distinct from 'LIVREUR'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au livreur';
  end if;

  perform public.expirer_livraisons_commandes();
  update public.livraisons_commandes_vente as l
  set statut = 'EN_COURS',
      acceptee_le = now(),
      livrer_avant = now() + interval '2 hours',
      updated_at = now()
  where l.commande_id = p_commande_id
    and l.livreur_id = public.current_employe_id()
    and l.statut = 'A_ACCEPTER'
    and l.accepter_avant > now()
  returning l.* into v_livraison;
  if v_livraison.commande_id is null then
    raise exception using errcode = '55000',
      message = 'La livraison a expiré ou ne vous est pas affectée';
  end if;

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
    'statut', v_livraison.statut,
    'livrer_avant', v_livraison.livrer_avant
  );
end
$function$;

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
  if public.current_employe_role() is distinct from 'LIVREUR'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au livreur';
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
      'Le livreur a livré la commande %s. Le vendeur ou le gestionnaire peut terminer la vente.',
      v_commande.reference
    );
    insert into public.notifications_livraisons (
      employe_id, commande_id, type, message
    )
    select e.id, p_commande_id, v_type, v_message
    from public.employes as e
    where e.actif is true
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
      and (
        e.role in ('PROPRIETAIRE', 'GESTIONNAIRE')
        or e.id = v_commande.cree_par
        or e.id = public.current_employe_id()
      );
  end if;

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'statut', v_livraison.statut,
    'motif', v_livraison.motif_non_livree
  );
end
$function$;

create or replace function public.reactiver_livraison_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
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
  if v_commande.id is null or v_commande.statut not in ('EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000',
      message = 'Cette commande ne peut pas être réactivée';
  end if;

  update public.livraisons_commandes_vente as l
  set statut = 'A_ACCEPTER',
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

  insert into public.notifications_livraisons (
    employe_id, commande_id, type, message
  ) values (
    v_livraison.livreur_id,
    p_commande_id,
    'LIVRAISON_REACTIVEE',
    format(
      'La livraison de la commande %s a été réactivée. Acceptez-la dans les 10 minutes.',
      v_commande.reference
    )
  );

  return jsonb_build_object(
    'commande_id', p_commande_id,
    'livreur_id', v_livraison.livreur_id,
    'statut', v_livraison.statut,
    'accepter_avant', v_livraison.accepter_avant
  );
end
$function$;

create or replace function public.get_livraison_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
stable
security definer
set search_path = public, pg_temp
as $function$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() not in (
      'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR'
    ) then
    raise exception using errcode = '42501',
      message = 'Employé non autorisé';
  end if;
  select l.* into v_livraison
  from public.livraisons_commandes_vente as l
  where l.commande_id = p_commande_id
    and (
      public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
      or l.livreur_id = public.current_employe_id()
      or exists (
        select 1 from public.commandes_vente_assignees as a
        where a.commande_id = p_commande_id
          and a.employe_id = public.current_employe_id()
      )
    );
  if v_livraison.commande_id is null then
    return null;
  end if;
  return jsonb_build_object(
    'commande_id', v_livraison.commande_id,
    'livreur_id', v_livraison.livreur_id,
    'statut', v_livraison.statut,
    'affectee_le', v_livraison.affectee_le,
    'accepter_avant', v_livraison.accepter_avant,
    'acceptee_le', v_livraison.acceptee_le,
    'livrer_avant', v_livraison.livrer_avant,
    'terminee_le', v_livraison.terminee_le,
    'motif_non_livree', v_livraison.motif_non_livree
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
set search_path = public, pg_temp
as $function$
  select n.id, n.commande_id, n.type, n.message, n.created_at
  from public.notifications_livraisons as n
  where n.employe_id = public.current_employe_id()
    and n.notifie_le is null
  order by n.created_at
$function$;

create or replace function public.marquer_notification_livraison(
  p_notification_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Session invalide';
  end if;
  update public.notifications_livraisons
  set notifie_le = coalesce(notifie_le, now())
  where id = p_notification_id
    and employe_id = public.current_employe_id()
    and notifie_le is null;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Notification introuvable ou déjà envoyée';
  end if;
end
$function$;

revoke all on function public.expirer_livraisons_commandes()
  from public, anon, authenticated;
revoke all on function public.assigner_livreur_commande_vente(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.get_mes_livraisons()
  from public, anon, authenticated;
revoke all on function public.accepter_livraison_commande_vente(uuid)
  from public, anon, authenticated;
revoke all on function public.terminer_livraison_commande_vente(uuid, boolean, text)
  from public, anon, authenticated;
revoke all on function public.reactiver_livraison_commande_vente(uuid)
  from public, anon, authenticated;
revoke all on function public.get_livraison_commande_vente(uuid)
  from public, anon, authenticated;
revoke all on function public.get_notifications_livraisons()
  from public, anon, authenticated;
revoke all on function public.marquer_notification_livraison(uuid)
  from public, anon, authenticated;
grant execute on function public.assigner_livreur_commande_vente(uuid, uuid)
  to authenticated;
grant execute on function public.get_mes_livraisons()
  to authenticated;
grant execute on function public.accepter_livraison_commande_vente(uuid)
  to authenticated;
grant execute on function public.terminer_livraison_commande_vente(uuid, boolean, text)
  to authenticated;
grant execute on function public.reactiver_livraison_commande_vente(uuid)
  to authenticated;
grant execute on function public.get_livraison_commande_vente(uuid)
  to authenticated;
grant execute on function public.get_notifications_livraisons()
  to authenticated;
grant execute on function public.marquer_notification_livraison(uuid)
  to authenticated;

create extension if not exists pg_cron;
select cron.schedule(
  'divina-expire-driver-deliveries',
  '* * * * *',
  'select public.expirer_livraisons_commandes()'
);

create or replace function public.modifier_ligne_simulation_objectif(
  p_simulation_id uuid,
  p_code text,
  p_prix_achat integer,
  p_prix_vente integer
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_ligne public.simulations_objectif_lignes%rowtype;
  v_debut date;
  v_fin date;
  v_jours integer;
  v_quantite integer;
  v_a_commander integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  if p_prix_achat is null or p_prix_achat < 0
    or p_prix_vente is null or p_prix_vente <= 0 then
    raise exception using errcode = '22023',
      message = 'Prix d’achat ou de vente invalide';
  end if;

  select s.debut, s.fin into v_debut, v_fin
  from public.simulations_objectif as s
  where s.id = p_simulation_id;
  if v_debut is null or v_fin is null then
    raise exception using errcode = 'P0002',
      message = 'Simulation introuvable';
  end if;
  select l.* into v_ligne
  from public.simulations_objectif_lignes as l
  where l.simulation_id = p_simulation_id
    and l.code = btrim(p_code)
  for update;
  if v_ligne.id is null then
    raise exception using errcode = 'P0002',
      message = 'Article introuvable dans cette simulation';
  end if;

  v_quantite := case
    when v_ligne.part_cible = 0 then 0
    else ceil(v_ligne.part_cible::numeric / p_prix_vente)::integer
  end;
  v_a_commander := greatest(0, v_quantite - v_ligne.stock);
  v_jours := (v_fin - v_debut) + 1;

  update public.simulations_objectif_lignes
  set prix_achat = p_prix_achat,
      prix_vente = p_prix_vente,
      quantite = v_quantite,
      par_semaine = case
        when v_jours > 0 then v_quantite::numeric * 7 / v_jours
        else 0
      end,
      a_commander = v_a_commander,
      cout_total = p_prix_achat::bigint * v_quantite,
      revenu_prevu = p_prix_vente::bigint * v_quantite
  where id = v_ligne.id
  returning * into v_ligne;

  update public.simulations_objectif as s
  set cout_achat_total = totals.cout,
      revenu_prevu_total = totals.revenu,
      quantite_totale = totals.quantite
  from (
    select
      sum(l.cout_total)::bigint as cout,
      sum(l.revenu_prevu)::bigint as revenu,
      sum(l.quantite)::integer as quantite
    from public.simulations_objectif_lignes as l
    where l.simulation_id = p_simulation_id
  ) as totals
  where s.id = p_simulation_id;

  return jsonb_build_object(
    'code', v_ligne.code,
    'produit', v_ligne.produit,
    'prix_achat', v_ligne.prix_achat,
    'prix_vente', v_ligne.prix_vente,
    'stock', v_ligne.stock,
    'part_cible', v_ligne.part_cible,
    'quantite', v_ligne.quantite,
    'par_semaine', v_ligne.par_semaine,
    'a_commander', v_ligne.a_commander,
    'cout_total', v_ligne.cout_total,
    'revenu_prevu', v_ligne.revenu_prevu
  );
end
$function$;

revoke all on function public.modifier_ligne_simulation_objectif(
  uuid, text, integer, integer
) from public, anon, authenticated;
grant execute on function public.modifier_ligne_simulation_objectif(
  uuid, text, integer, integer
) to authenticated;

create or replace function public.importer_articles(
  p_articles jsonb
)
returns integer
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_item jsonb;
  v_code text;
  v_nom text;
  v_image_url text;
  v_quantite integer;
  v_prix_achat integer;
  v_prix_vente integer;
  v_count integer := 0;
  v_article_id uuid;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or v_employe_id is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_articles) is distinct from 'array' then
    raise exception using errcode = '22023',
      message = 'Le fichier Excel doit contenir une liste d’articles';
  end if;
  if jsonb_array_length(p_articles) = 0 then
    raise exception using errcode = '22023',
      message = 'Le fichier ne contient aucun article';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_articles) as item(value)
    group by nullif(btrim(item.value ->> 'code'), '')
    having count(*) > 1
  ) then
    raise exception using errcode = '22023',
      message = 'Le fichier contient des codes-barres en double';
  end if;

  for v_item in select value from jsonb_array_elements(p_articles)
  loop
    v_code := nullif(btrim(v_item ->> 'code'), '');
    v_nom := nullif(btrim(v_item ->> 'nom'), '');
    if v_code is null or v_nom is null
      or coalesce(v_item ->> 'quantite', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_achat', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_vente', '') !~ '^[0-9]+$' then
      raise exception using errcode = '22023',
        message = 'Un article contient un code, un nom, une quantité ou un prix invalide';
    end if;
    v_quantite := (v_item ->> 'quantite')::integer;
    v_prix_achat := (v_item ->> 'prix_achat')::integer;
    v_prix_vente := (v_item ->> 'prix_vente')::integer;
    v_image_url := nullif(btrim(v_item ->> 'image_url'), '');
    if v_image_url is not null
      and v_image_url not like 'articles/import/%' then
      raise exception using errcode = '22023',
        message = 'Le chemin de stockage d’une image importée est invalide';
    end if;
    if exists (
      select 1 from public.articles as a where a.code = v_code
    ) then
      raise exception using errcode = '23505',
        message = format('Le code-barres %s existe déjà', v_code);
    end if;

    insert into public.articles (
      code, nom, categorie, prix_achat, prix_vente, quantite,
      image_url, actif, updated_at
    )
    values (
      v_code, v_nom, 'Divers', v_prix_achat, v_prix_vente, v_quantite,
      v_image_url, true, now()
    )
    returning id into v_article_id;

    if v_quantite > 0 then
      insert into public.mouvements_stock (
        article_id, employe_id, type, variation, reference_type, motif
      )
      values (
        v_article_id,
        v_employe_id,
        'RECEPTION',
        v_quantite,
        'IMPORT_ARTICLES',
        format('Stock initial importé pour %s', v_nom)
      );
    end if;
    v_count := v_count + 1;
  end loop;
  return v_count;
end
$function$;

revoke all on function public.importer_articles(jsonb)
  from public, anon, authenticated;
grant execute on function public.importer_articles(jsonb)
  to authenticated;