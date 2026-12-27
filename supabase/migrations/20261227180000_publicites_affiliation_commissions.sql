create table app_private.configurations_commissions_affiliation (
  proprietaire_id uuid primary key references public.employes(id) on delete cascade,
  groupe_id uuid not null references public.groupes(id) on delete cascade,
  actif boolean not null default false,
  taux numeric(5,2) not null default 0 check (taux between 0 and 100),
  modifie_le timestamptz not null default now()
);

create table app_private.invitations_affiliation_publicite (
  id uuid primary key default gen_random_uuid(),
  publicite_id uuid not null references public.publicites(id) on delete cascade,
  groupe_id uuid not null references public.groupes(id) on delete cascade,
  proprietaire_id uuid not null references public.employes(id) on delete cascade,
  jeton text not null unique check (jeton ~ '^[0-9a-f]{64}$'),
  cree_par uuid not null references public.employes(id) on delete restrict,
  cree_le timestamptz not null default now(),
  utilise_le timestamptz
);

create table app_private.affiliations_publicites (
  id uuid primary key default gen_random_uuid(),
  publicite_id uuid not null references public.publicites(id) on delete cascade,
  groupe_id uuid not null references public.groupes(id) on delete cascade,
  proprietaire_id uuid not null references public.employes(id) on delete cascade,
  invitation_id uuid not null unique
    references app_private.invitations_affiliation_publicite(id) on delete restrict,
  code text not null unique check (code ~ '^[A-F0-9]{10}$'),
  jeton_acces text not null unique check (jeton_acces ~ '^[0-9a-f]{64}$'),
  jeton_public text unique check (
    jeton_public is null or jeton_public ~ '^[0-9a-f]{64}$'
  ),
  telephone text not null,
  cree_le timestamptz not null default now(),
  actif boolean not null default true
);

create index affiliations_publicites_publicite_idx
  on app_private.affiliations_publicites(publicite_id, cree_le desc);

alter table app_private.demandes_publicitaires
  add column affiliation_id uuid
    references app_private.affiliations_publicites(id) on delete set null,
  add column affiliation_taux numeric(5,2)
    check (affiliation_taux is null or affiliation_taux between 0 and 100),
  add column affiliation_verrouillee boolean not null default false;

alter table public.commandes_vente
  add column affiliation_id uuid
    references app_private.affiliations_publicites(id) on delete set null,
  add column affiliation_taux numeric(5,2)
    check (affiliation_taux is null or affiliation_taux between 0 and 100);

create index commandes_vente_affiliation_idx
  on public.commandes_vente(affiliation_id, statut)
  where affiliation_id is not null;

create table app_private.commissions_affiliation (
  commande_id uuid primary key references public.commandes_vente(id) on delete cascade,
  affiliation_id uuid not null
    references app_private.affiliations_publicites(id) on delete cascade,
  montant integer not null check (montant >= 0),
  montant_paye integer not null default 0 check (montant_paye >= 0),
  active boolean not null default false,
  cree_le timestamptz not null default now(),
  modifie_le timestamptz not null default now()
);

create table app_private.paiements_commissions_affiliation (
  id uuid primary key default gen_random_uuid(),
  affiliation_id uuid not null
    references app_private.affiliations_publicites(id) on delete restrict,
  depense_id uuid not null unique references public.depenses(id) on delete restrict,
  montant integer not null check (montant > 0),
  mode_retrait text not null check (mode_retrait in ('ESPECE', 'MOMO')),
  cree_par uuid not null references public.employes(id) on delete restrict,
  cree_le timestamptz not null default now()
);

create table app_private.paiements_commissions_affiliation_lignes (
  paiement_id uuid not null
    references app_private.paiements_commissions_affiliation(id) on delete cascade,
  commande_id uuid not null
    references app_private.commissions_affiliation(commande_id) on delete restrict,
  montant integer not null check (montant > 0),
  primary key (paiement_id, commande_id)
);

alter table app_private.configurations_commissions_affiliation enable row level security;
alter table app_private.invitations_affiliation_publicite enable row level security;
alter table app_private.affiliations_publicites enable row level security;
alter table app_private.commissions_affiliation enable row level security;
alter table app_private.paiements_commissions_affiliation enable row level security;
alter table app_private.paiements_commissions_affiliation_lignes enable row level security;
revoke all on app_private.configurations_commissions_affiliation,
  app_private.invitations_affiliation_publicite,
  app_private.affiliations_publicites,
  app_private.commissions_affiliation,
  app_private.paiements_commissions_affiliation,
  app_private.paiements_commissions_affiliation_lignes
  from public, anon, authenticated;

create function public.get_configuration_affiliation()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe uuid;
  v_groupe uuid;
  v_resultat jsonb;
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire.';
  end if;
  select e.id, e.groupe_id into v_employe, v_groupe
  from public.employes e where e.id = public.current_employe_id()
    and e.actif is true;
  if v_groupe is null then
    raise exception using errcode = '42501', message = 'Groupe inaccessible.';
  end if;
  select jsonb_build_object('actif', c.actif, 'taux', c.taux)
  into v_resultat
  from app_private.configurations_commissions_affiliation c
  where c.proprietaire_id = v_employe;
  return coalesce(v_resultat, jsonb_build_object('actif', false, 'taux', 0));
end
$function$;
revoke all on function public.get_configuration_affiliation()
  from public, anon, authenticated;
grant execute on function public.get_configuration_affiliation() to authenticated;

create function public.definir_configuration_affiliation(
  p_actif boolean, p_taux numeric
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid;
  v_groupe uuid;
begin
  if auth.uid() is null or p_actif is null or p_taux is null
    or p_taux < 0 or p_taux > 100
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Configuration non autorisée.';
  end if;
  select e.id, e.groupe_id into v_employe, v_groupe from public.employes e
  where e.id = public.current_employe_id() and e.actif is true;
  if v_groupe is null then
    raise exception using errcode = '42501', message = 'Groupe inaccessible.';
  end if;
  insert into app_private.configurations_commissions_affiliation(
    proprietaire_id, groupe_id, actif, taux, modifie_le
  ) values (v_employe, v_groupe, p_actif, p_taux, now())
  on conflict (proprietaire_id) do update set
    groupe_id = excluded.groupe_id,
    actif = excluded.actif, taux = excluded.taux, modifie_le = now();
end
$function$;
revoke all on function public.definir_configuration_affiliation(boolean, numeric)
  from public, anon, authenticated;
grant execute on function public.definir_configuration_affiliation(boolean, numeric)
  to authenticated;

create function public.creer_invitation_affiliation_publicite(p_publicite_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_groupe uuid;
  v_jeton text := replace(gen_random_uuid()::text, '-', '')
    || replace(gen_random_uuid()::text, '-', '');
  v_id uuid;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or v_employe is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire.';
  end if;
  select p.groupe_id into v_groupe from public.publicites p
  join public.employes e on e.id = v_employe and e.groupe_id = p.groupe_id
    and e.actif is true
  join app_private.configurations_commissions_affiliation c
    on c.proprietaire_id = v_employe
    and c.groupe_id = p.groupe_id and c.actif is true
  join app_private.publicites_recus r
    on r.publicite_id = p.id and r.revoque_le is null
  where p.id = p_publicite_id and p.archive is false;
  if v_groupe is null then
    raise exception using errcode = '42501',
      message = 'Activez les commissions et le lien public de cette publicité.';
  end if;
  insert into app_private.invitations_affiliation_publicite(
    publicite_id, groupe_id, proprietaire_id, jeton, cree_par
  ) values (p_publicite_id, v_groupe, v_employe, v_jeton, v_employe)
  returning id into v_id;
  return jsonb_build_object('jeton', v_jeton, 'id', v_id);
end
$function$;
revoke all on function public.creer_invitation_affiliation_publicite(uuid)
  from public, anon, authenticated;
grant execute on function public.creer_invitation_affiliation_publicite(uuid)
  to authenticated;

create function public.lister_affiliations_publicite(p_publicite_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
  v_resultat jsonb;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire.';
  end if;
  select p.groupe_id into v_groupe from public.publicites p
  where p.id = p_publicite_id;
  if v_groupe is null or not exists (
    select 1 from public.employes e where e.id = public.current_employe_id()
      and e.groupe_id = v_groupe and e.actif is true
  ) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', a.id, 'telephone', a.telephone, 'code', a.code,
    'jeton_acces', a.jeton_acces,
    'cree_le', a.cree_le, 'commandes_placees', coalesce(stats.placees, 0),
    'commandes_vendues', coalesce(stats.vendues, 0),
    'commission_initiale', coalesce(stats.initiale, 0),
    'commission_payee', coalesce(stats.payee, 0),
    'commission_restante', greatest(coalesce(stats.initiale, 0) - coalesce(stats.payee, 0), 0),
    'jeton_public', r.jeton
  ) order by a.cree_le desc), '[]'::jsonb) into v_resultat
  from app_private.affiliations_publicites a
  join app_private.publicites_recus r
    on r.publicite_id = a.publicite_id and r.revoque_le is null
  left join lateral (
    select count(d.id)::bigint as placees,
      count(d.commande_creee_id) filter (
        where c.statut = 'LIVREE' and c.paiement is not null
      )::bigint as vendues,
      (select coalesce(sum(ca.montant), 0)::bigint
       from app_private.commissions_affiliation ca
       where ca.affiliation_id = a.id and ca.active is true) as initiale,
      (select coalesce(sum(ca.montant_paye), 0)::bigint
       from app_private.commissions_affiliation ca
       where ca.affiliation_id = a.id and ca.active is true) as payee
    from app_private.demandes_publicitaires d
    left join public.commandes_vente c on c.id = d.commande_creee_id
    where d.affiliation_id = a.id
  ) stats on true
  where a.publicite_id = p_publicite_id and a.actif is true
    and a.proprietaire_id = public.current_employe_id();
  return v_resultat;
end
$function$;
revoke all on function public.lister_affiliations_publicite(uuid)
  from public, anon, authenticated;
grant execute on function public.lister_affiliations_publicite(uuid)
  to authenticated;

create function public.payer_commission_affiliation(
  p_affiliation_id uuid, p_mode_retrait text, p_montant integer default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_groupe uuid;
  v_affiliation app_private.affiliations_publicites%rowtype;
  v_montant bigint;
  v_montant_restant bigint;
  v_restant bigint;
  v_ligne record;
  v_alloue integer;
  v_depense uuid;
  v_paiement uuid;
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or p_mode_retrait not in ('ESPECE', 'MOMO') then
    raise exception using errcode = '42501', message = 'Paiement non autorisé.';
  end if;
  select e.groupe_id into v_groupe from public.employes e
  where e.id = v_employe and e.actif is true;
  select * into v_affiliation from app_private.affiliations_publicites a
  where a.id = p_affiliation_id and a.groupe_id = v_groupe
    and a.proprietaire_id = v_employe for update;
  if not found then
    raise exception using errcode = '42501', message = 'Affilié inaccessible.';
  end if;
  select coalesce(sum(greatest(c.montant - c.montant_paye, 0)), 0)::bigint
  into v_montant_restant from app_private.commissions_affiliation c
  where c.affiliation_id = p_affiliation_id and c.active is true;
  v_montant := coalesce(p_montant::bigint, v_montant_restant);
  if v_montant_restant <= 0 or v_montant <= 0
    or v_montant > v_montant_restant or v_montant > 2147483647 then
    raise exception using errcode = '55000', message = 'Aucune commission à payer.';
  end if;
  insert into public.depenses(
    libelle, montant, cree_par, statut_validation, mode_retrait,
    description, validee_par_proprietaire, validee_le_proprietaire
  ) values (
    'Commission affiliation ' || v_affiliation.code,
    v_montant::integer, v_employe, 'VALIDEE', p_mode_retrait,
    'Paiement de commission à ' || v_affiliation.telephone ||
      ' · code ' || v_affiliation.code,
    v_employe, now()
  ) returning id into v_depense;
  insert into app_private.paiements_commissions_affiliation(
    affiliation_id, depense_id, montant, mode_retrait, cree_par
  ) values (
    p_affiliation_id, v_depense, v_montant::integer, p_mode_retrait, v_employe
  ) returning id into v_paiement;

  v_restant := v_montant;
  for v_ligne in
    select c.commande_id, c.montant, c.montant_paye
    from app_private.commissions_affiliation c
    join public.commandes_vente commande on commande.id = c.commande_id
    where c.affiliation_id = p_affiliation_id and c.active is true
      and c.montant > c.montant_paye
    order by commande.cree_le, c.commande_id
    for update of c
  loop
    exit when v_restant <= 0;
    v_alloue := least(v_restant, v_ligne.montant - v_ligne.montant_paye)::integer;
    update app_private.commissions_affiliation
    set montant_paye = montant_paye + v_alloue, modifie_le = now()
    where commande_id = v_ligne.commande_id;
    insert into app_private.paiements_commissions_affiliation_lignes(
      paiement_id, commande_id, montant
    ) values (v_paiement, v_ligne.commande_id, v_alloue);
    v_restant := v_restant - v_alloue;
  end loop;
  if v_restant <> 0 then
    raise exception using errcode = '40001', message = 'La commission a changé. Réessayez.';
  end if;
  return jsonb_build_object(
    'paiement_id', v_paiement, 'depense_id', v_depense,
    'montant', v_montant, 'mode_retrait', p_mode_retrait
  );
end
$function$;
revoke all on function public.payer_commission_affiliation(uuid, text, integer)
  from public, anon, authenticated;
grant execute on function public.payer_commission_affiliation(uuid, text, integer)
  to authenticated;

create function public.action_affiliation_public(
  p_action text, p_jeton text, p_telephone text default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_invitation app_private.invitations_affiliation_publicite%rowtype;
  v_affiliation app_private.affiliations_publicites%rowtype;
  v_public_jeton text;
  v_placees bigint;
  v_vendues bigint;
  v_commission_initiale bigint;
  v_commission_payee bigint;
  v_telephone text := nullif(btrim(p_telephone), '');
begin
  if p_jeton is null or p_jeton !~ '^[0-9a-f]{64}$'
    or p_action not in ('inscrire', 'commission', 'lien_public', 'boutique') then
    raise exception using errcode = '22023', message = 'Lien invalide.';
  end if;
  if p_action = 'inscrire' then
    if v_telephone is null or char_length(v_telephone) > 30
      or v_telephone !~ '^\+?[0-9 ()-]+$'
      or not app_private.telephone_recu_valide(v_telephone) then
      raise exception using errcode = '22023', message = 'Numéro de téléphone invalide.';
    end if;
    select * into v_invitation from app_private.invitations_affiliation_publicite i
    where i.jeton = p_jeton and i.utilise_le is null for update;
    if not found then
      raise exception using errcode = 'P0002', message = 'Invitation déjà utilisée ou indisponible.';
    end if;
    if not exists (
      select 1 from app_private.configurations_commissions_affiliation c
      join public.publicites p on p.groupe_id = c.groupe_id and p.id = v_invitation.publicite_id
      join app_private.publicites_recus r on r.publicite_id = p.id and r.revoque_le is null
      where c.proprietaire_id = v_invitation.proprietaire_id
        and c.groupe_id = v_invitation.groupe_id
        and c.actif is true and p.archive is false
    ) then
      raise exception using errcode = 'P0002', message = 'Invitation indisponible.';
    end if;
    select r.jeton into v_public_jeton from app_private.publicites_recus r
    where r.publicite_id = v_invitation.publicite_id and r.revoque_le is null;
    insert into app_private.affiliations_publicites(
      publicite_id, groupe_id, proprietaire_id, invitation_id,
      code, jeton_acces, telephone
    ) values (
      v_invitation.publicite_id, v_invitation.groupe_id,
      v_invitation.proprietaire_id, v_invitation.id,
      upper(substr(replace(gen_random_uuid()::text, '-', ''), 1, 10)),
      replace(gen_random_uuid()::text, '-', '') || replace(gen_random_uuid()::text, '-', ''),
      v_telephone
    ) returning * into v_affiliation;
    update app_private.invitations_affiliation_publicite
      set utilise_le = now() where id = v_invitation.id;
    return jsonb_build_object(
      'code', v_affiliation.code, 'jeton_acces', v_affiliation.jeton_acces,
      'jeton_public', v_public_jeton, 'telephone', v_affiliation.telephone
    );
  end if;

  if p_action = 'lien_public' then
    update app_private.affiliations_publicites a
    set jeton_public = coalesce(
      a.jeton_public,
      replace(gen_random_uuid()::text, '-', '')
        || replace(gen_random_uuid()::text, '-', '')
    )
    where a.jeton_acces = p_jeton and a.actif is true
      and exists (
        select 1
        from app_private.configurations_commissions_affiliation cfg
        join public.publicites p on p.id = a.publicite_id and p.archive is false
        join app_private.publicites_recus r
          on r.publicite_id = p.id and r.revoque_le is null
        where cfg.proprietaire_id = a.proprietaire_id and cfg.actif is true
      )
    returning a.* into v_affiliation;
    if not found then
      raise exception using errcode = 'P0002', message = 'Espace affilié indisponible.';
    end if;
    return jsonb_build_object(
      'jeton', v_affiliation.jeton_public,
      'code', v_affiliation.code,
      'telephone', v_affiliation.telephone
    );
  end if;

  if p_action = 'boutique' then
    select a.* into v_affiliation
    from app_private.affiliations_publicites a
    join app_private.publicites_recus r
      on r.publicite_id = a.publicite_id and r.revoque_le is null
    join public.publicites p on p.id = a.publicite_id and p.archive is false
    join app_private.configurations_commissions_affiliation cfg
      on cfg.proprietaire_id = a.proprietaire_id and cfg.actif is true
    where a.jeton_public = p_jeton and a.actif is true;
    if not found then
      raise exception using errcode = 'P0002', message = 'Lien public affilié indisponible.';
    end if;
    select r.jeton into v_public_jeton
    from app_private.publicites_recus r
    where r.publicite_id = v_affiliation.publicite_id and r.revoque_le is null;
    return jsonb_build_object(
      'jeton_public', v_public_jeton,
      'code', v_affiliation.code
    );
  end if;

  select * into v_affiliation from app_private.affiliations_publicites a
  where a.jeton_acces = p_jeton and a.actif is true;
  if not found then
    raise exception using errcode = 'P0002', message = 'Espace affilié indisponible.';
  end if;
  select count(d.id)::bigint,
    count(d.commande_creee_id) filter (
      where c.statut = 'LIVREE' and c.paiement is not null
    )::bigint
  into v_placees, v_vendues
  from app_private.demandes_publicitaires d
  left join public.commandes_vente c on c.id = d.commande_creee_id
  where d.affiliation_id = v_affiliation.id;
  select coalesce(sum(c.montant) filter (where c.active), 0)::bigint,
    coalesce(sum(c.montant_paye) filter (where c.active), 0)::bigint
  into v_commission_initiale, v_commission_payee
  from app_private.commissions_affiliation c
  where c.affiliation_id = v_affiliation.id;
  return jsonb_build_object(
    'code', v_affiliation.code, 'telephone', v_affiliation.telephone,
    'commandes_placees', coalesce(v_placees, 0),
    'commandes_vendues', coalesce(v_vendues, 0),
    'taux', coalesce((
      select cfg.taux
      from app_private.configurations_commissions_affiliation cfg
      where cfg.proprietaire_id = v_affiliation.proprietaire_id
    ), 0),
    'commission_initiale', coalesce(v_commission_initiale, 0),
    'commission_payee', coalesce(v_commission_payee, 0),
    'commission_restante', greatest(
      coalesce(v_commission_initiale, 0) - coalesce(v_commission_payee, 0), 0
    ),
    'commandes', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'reference', coalesce(c.reference, d.reference),
        'cree_le', d.cree_le,
        'statut', case
          when d.statut = 'ANNULEE' or c.statut in ('ANNULEE', 'RETOURNEE')
            then 'ANNULEE'
          when c.statut = 'LIVREE' then 'LIVREE'
          when c.paiement is not null then 'PAYEE'
          when c.id is null then 'EN_COURS'
          else 'EN_COURS'
        end,
        'articles', (
          select coalesce(jsonb_agg(jsonb_build_object(
            'nom', l.nom, 'photo_chemin', l.photo_chemin,
            'quantite', l.quantite,
            'prix_unitaire', l.prix_unitaire,
            'total', l.total,
            'commission_estimee', greatest(0, round((
              l.total::numeric + case
                when c.id is not null and coalesce(c.montant_marchandise, 0) > 0
                  then coalesce(c.frais_livraison, 0)::numeric
                    * l.total::numeric / c.montant_marchandise
                else 0
              end
            ) * coalesce(
              c.affiliation_taux,
              (select cfg.taux
               from app_private.configurations_commissions_affiliation cfg
               where cfg.proprietaire_id = v_affiliation.proprietaire_id)
            ) / 100)::integer)
          ) order by l.id), '[]'::jsonb)
          from app_private.demandes_publicitaires_lignes l
          where l.demande_id = d.id
        ),
        'commission', coalesce(ca.montant, 0),
        'taux', c.affiliation_taux,
        'commission_payee', coalesce(ca.montant_paye, 0),
        'commission_active', coalesce(ca.active, false)
      ) order by d.cree_le desc), '[]'::jsonb)
      from app_private.demandes_publicitaires d
      left join public.commandes_vente c on c.id = d.commande_creee_id
      left join app_private.commissions_affiliation ca on ca.commande_id = c.id
      where d.affiliation_id = v_affiliation.id
    )
  );
end
$function$;
revoke all on function public.action_affiliation_public(text, text, text)
  from public, anon, authenticated;
grant execute on function public.action_affiliation_public(text, text, text)
  to service_role;

create function public.envoyer_demande_publicitaire_affilie(
  p_jeton text, p_cle_soumission uuid, p_lignes jsonb,
  p_client text, p_telephone text, p_note text, p_code_affiliation text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_resultat jsonb;
  v_publicite uuid;
  v_demande app_private.demandes_publicitaires%rowtype;
  v_affiliation app_private.affiliations_publicites%rowtype;
  v_taux numeric(5,2);
begin
  if p_jeton is null or p_jeton !~ '^[0-9a-f]{64}$'
    or p_cle_soumission is null
    or (p_code_affiliation is not null and p_code_affiliation !~ '^[A-F0-9]{10}$') then
    raise exception using errcode = '22023', message = 'Demande invalide.';
  end if;
  select r.publicite_id into v_publicite from app_private.publicites_recus r
  where r.jeton = p_jeton and r.revoque_le is null;
  if v_publicite is null then
    raise exception using errcode = 'P0002', message = 'Lien indisponible.';
  end if;
  v_resultat := public.envoyer_demande_publicitaire(
    p_jeton, p_cle_soumission, p_lignes, p_client, p_telephone, p_note
  );
  select * into v_demande from app_private.demandes_publicitaires d
  where d.publicite_id = v_publicite and d.cle_soumission = p_cle_soumission
  for update;
  if not found then
    raise exception using errcode = '55000', message = 'Demande introuvable.';
  end if;
  if v_demande.affiliation_verrouillee then
    if (p_code_affiliation is null and v_demande.affiliation_id is not null)
      or (p_code_affiliation is not null and not exists (
        select 1 from app_private.affiliations_publicites a
        where a.id = v_demande.affiliation_id and a.code = p_code_affiliation
      )) then
      raise exception using errcode = '22023', message = 'Attribution d’affiliation déjà fixée.';
    end if;
    return v_resultat;
  end if;
  if p_code_affiliation is not null then
    select a.* into v_affiliation
    from app_private.affiliations_publicites a
    join app_private.configurations_commissions_affiliation c
      on c.proprietaire_id = a.proprietaire_id and c.actif is true
    where a.publicite_id = v_publicite and a.code = p_code_affiliation
      and a.actif is true;
    if not found then
      raise exception using errcode = 'P0002', message = 'Code affilié indisponible.';
    end if;
    select c.taux into v_taux
    from app_private.configurations_commissions_affiliation c
    where c.proprietaire_id = v_affiliation.proprietaire_id and c.actif is true;
  end if;
  update app_private.demandes_publicitaires
  set affiliation_id = v_affiliation.id,
      affiliation_taux = v_taux,
      affiliation_verrouillee = true
  where id = v_demande.id;
  return v_resultat;
end
$function$;
revoke all on function public.envoyer_demande_publicitaire_affilie(
  text, uuid, jsonb, text, text, text, text
) from public, anon, authenticated;
grant execute on function public.envoyer_demande_publicitaire_affilie(
  text, uuid, jsonb, text, text, text, text
) to service_role;

create function app_private.appliquer_affiliation_demande_commande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.commande_creee_id is not null and new.affiliation_id is not null then
    update public.commandes_vente
    set affiliation_id = new.affiliation_id,
        affiliation_taux = new.affiliation_taux
    where id = new.commande_creee_id;
  end if;
  return new;
end
$function$;
revoke all on function app_private.appliquer_affiliation_demande_commande()
  from public, anon, authenticated;
create trigger appliquer_affiliation_demande_commande
after update of commande_creee_id, affiliation_id, affiliation_taux
on app_private.demandes_publicitaires
for each row execute function app_private.appliquer_affiliation_demande_commande();

create function app_private.actualiser_commission_affiliation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_active boolean;
  v_montant integer;
begin
  if new.affiliation_id is null or new.affiliation_taux is null then
    return new;
  end if;
  v_active := new.statut = 'LIVREE'
    and new.livree_le is not null and new.paiement is not null;
  v_montant := greatest(0, round(new.total::numeric * new.affiliation_taux / 100)::integer);
  insert into app_private.commissions_affiliation(
    commande_id, affiliation_id, montant, active, modifie_le
  ) values (new.id, new.affiliation_id, v_montant, v_active, now())
  on conflict (commande_id) do update set
    affiliation_id = excluded.affiliation_id,
    montant = excluded.montant,
    active = excluded.active,
    modifie_le = now();
  return new;
end
$function$;
revoke all on function app_private.actualiser_commission_affiliation()
  from public, anon, authenticated;
create trigger actualiser_commission_affiliation
after insert or update of statut, total, paiement, livree_le, affiliation_id, affiliation_taux
on public.commandes_vente
for each row execute function app_private.actualiser_commission_affiliation();

create function public.lister_commissions_commandes_publicite(p_publicite_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
  v_resultat jsonb;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire.';
  end if;
  select p.groupe_id into v_groupe from public.publicites p
  where p.id = p_publicite_id;
  if v_groupe is null or not exists (
    select 1 from public.employes e where e.id = public.current_employe_id()
      and e.groupe_id = v_groupe and e.actif is true
  ) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'commande_id', c.id,
    'code', a.code,
    'telephone', a.telephone,
    'jeton_acces', a.jeton_acces,
    'commission', coalesce(ca.montant, 0),
    'commission_payee', coalesce(ca.montant_paye, 0),
    'commission_active', coalesce(ca.active, false),
    'jeton_public', r.jeton
  ) order by c.cree_le desc), '[]'::jsonb) into v_resultat
  from public.commandes_vente c
  join app_private.demandes_publicitaires d on d.commande_creee_id = c.id
  join app_private.affiliations_publicites a on a.id = d.affiliation_id
  join app_private.publicites_recus r
    on r.publicite_id = c.publicite_id and r.revoque_le is null
  left join app_private.commissions_affiliation ca on ca.commande_id = c.id
  where c.publicite_id = p_publicite_id
    and a.proprietaire_id = public.current_employe_id();
  return v_resultat;
end
$function$;
revoke all on function public.lister_commissions_commandes_publicite(uuid)
  from public, anon, authenticated;
grant execute on function public.lister_commissions_commandes_publicite(uuid)
  to authenticated;

create function public.lister_commissions_commandes_vente()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
  v_role text := public.current_employe_role();
  v_resultat jsonb;
begin
  if auth.uid() is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire.';
  end if;
  select e.groupe_id into v_groupe from public.employes e
  where e.id = public.current_employe_id() and e.actif is true;
  select coalesce(jsonb_agg(jsonb_build_object(
    'commande_id', c.id,
    'affiliation_id', case when v_role = 'PROPRIETAIRE' then a.id else null end,
    'code', a.code,
    'telephone', case when v_role = 'PROPRIETAIRE' then a.telephone else null end,
    'commande_statut', c.statut,
    'commission', coalesce(ca.montant, 0),
    'commission_payee', coalesce(ca.montant_paye, 0),
    'commission_restante', case when coalesce(ca.active, false)
      then greatest(coalesce(ca.montant, 0) - coalesce(ca.montant_paye, 0), 0)
      else 0 end,
    'commission_active', coalesce(ca.active, false),
    'jeton_acces', case when v_role = 'PROPRIETAIRE' then a.jeton_acces else null end,
    'jeton_public', case when v_role = 'PROPRIETAIRE' then r.jeton else null end
  ) order by c.cree_le desc), '[]'::jsonb) into v_resultat
  from public.commandes_vente c
  join app_private.affiliations_publicites a on a.id = c.affiliation_id
  join app_private.publicites_recus r
    on r.publicite_id = c.publicite_id and r.revoque_le is null
  left join app_private.commissions_affiliation ca on ca.commande_id = c.id
  where c.groupe_id = v_groupe
    and (v_role = 'GESTIONNAIRE'
      or a.proprietaire_id = public.current_employe_id());
  return v_resultat;
end
$function$;
revoke all on function public.lister_commissions_commandes_vente()
  from public, anon, authenticated;
grant execute on function public.lister_commissions_commandes_vente()
  to authenticated;
