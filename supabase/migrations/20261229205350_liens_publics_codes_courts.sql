create table app_private.liens_publics_courts (
  code text primary key check (code ~ '^[A-Za-z0-9]{8}$'),
  type_lien text not null check (type_lien in (
    'recu', 'affiliation', 'commission', 'boutique-affilie', 'catalogue-edit',
    'commande', 'depense', 'simulation', 'bon-fournisseur'
  )),
  cible text not null,
  cree_le timestamptz not null default now(),
  unique (type_lien, cible)
);
alter table app_private.liens_publics_courts enable row level security;
revoke all on app_private.liens_publics_courts from public, anon, authenticated;

create function app_private.assurer_code_lien_public_court(
  p_type_lien text, p_cible text
)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_code text;
  v_aleatoire bytea;
  v_alphabet constant text :=
    '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz';
  v_index integer;
  v_tentative integer;
begin
  select l.code into v_code
  from app_private.liens_publics_courts l
  where l.type_lien = p_type_lien and l.cible = p_cible;
  if found then return v_code; end if;

  for v_tentative in 1..32 loop
    v_aleatoire := pg_catalog.decode(
      pg_catalog.replace(pg_catalog.gen_random_uuid()::text, '-', ''), 'hex'
    );
    v_code := '';
    for v_index in 0..7 loop
      v_code := v_code || pg_catalog.substr(
        v_alphabet, pg_catalog.get_byte(v_aleatoire, v_index) % 62 + 1, 1
      );
    end loop;
    insert into app_private.liens_publics_courts(code, type_lien, cible)
    values (v_code, p_type_lien, p_cible)
    on conflict do nothing;
    if found then return v_code; end if;
    select l.code into v_code
    from app_private.liens_publics_courts l
    where l.type_lien = p_type_lien and l.cible = p_cible;
    if found then return v_code; end if;
  end loop;
  raise exception using errcode = '54000', message = 'Impossible de créer le lien public.';
end
$function$;
revoke all on function app_private.assurer_code_lien_public_court(text, text)
  from public, anon, authenticated;

create function public.creer_lien_public_court(p_type_lien text, p_cible text)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := pg_catalog.current_setting('request.jwt.claim.role', true);
  v_employe uuid := public.current_employe_id();
  v_employe_role text := public.current_employe_role();
  v_publicite_id uuid;
  v_commande_id uuid;
begin
  if p_type_lien not in (
      'recu', 'affiliation', 'commission', 'boutique-affilie', 'catalogue-edit',
      'commande', 'depense', 'simulation', 'bon-fournisseur'
    ) or p_cible is null then
    raise exception using errcode = '22023', message = 'Lien public invalide.';
  end if;

  if v_role = 'service_role' then
    if (p_type_lien in ('recu', 'affiliation', 'commission', 'boutique-affilie')
        and p_cible !~ '^[0-9a-f]{64}$')
      or (p_type_lien in (
        'catalogue-edit', 'commande', 'depense', 'simulation', 'bon-fournisseur'
      ) and p_cible !~
        '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') then
      raise exception using errcode = '22023', message = 'Lien public invalide.';
    end if;
  else
    if auth.uid() is null or v_employe is null then
      raise exception using errcode = '42501', message = 'Connexion requise.';
    end if;
    if p_type_lien = 'recu' then
      select r.publicite_id, r.commande_id into v_publicite_id, v_commande_id
      from app_private.publicites_recus r
      where r.jeton = p_cible and r.revoque_le is null;
      if not found or not app_private.publicite_partage_autorise(v_publicite_id)
        or (v_commande_id is not null
          and not app_private.contact_commande_accessible(v_commande_id))
        or (v_commande_id is not null and v_employe_role = 'GESTIONNAIRE'
          and not exists (
            select 1 from public.publicites p
            join public.commandes_vente c on c.id = v_commande_id
            where p.id = v_publicite_id
              and (p.cree_par = v_employe or p.assigned_to = v_employe)
              and c.contact_gestionnaire_autorise is true
              and not exists (
                select 1 from app_private.demandes_contact_commande_vente d
                where d.commande_id = c.id
              )
          )) then
        raise exception using errcode = '42501', message = 'Reçu inaccessible.';
      end if;
    elsif p_type_lien = 'affiliation' then
      if v_employe_role is distinct from 'PROPRIETAIRE' or not exists (
        select 1 from app_private.invitations_affiliation_publicite i
        where i.jeton = p_cible and i.proprietaire_id = v_employe
          and i.utilise_le is null
      ) then
        raise exception using errcode = '42501', message = 'Invitation inaccessible.';
      end if;
    elsif p_type_lien = 'commission' then
      if not exists (
        select 1 from app_private.affiliations_publicites a
        where a.jeton_acces = p_cible and a.proprietaire_id = v_employe
          and a.actif is true
      ) then
        raise exception using errcode = '42501', message = 'Commission inaccessible.';
      end if;
    elsif p_type_lien = 'catalogue-edit' then
      if v_employe_role is distinct from 'PROPRIETAIRE' or not exists (
        select 1 from public.catalogue_liens_editeurs l
        where l.id::text = p_cible and l.proprietaire_id = v_employe
          and l.revoked_at is null and l.expires_at > now()
      ) then
        raise exception using errcode = '42501', message = 'Catalogue inaccessible.';
      end if;
    elsif p_type_lien in ('commande', 'depense', 'simulation', 'bon-fournisseur') then
      if p_cible !~
        '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
        or not (
          (p_type_lien = 'commande'
            and v_employe_role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
            and exists (select 1 from public.commandes_vente c
              where c.id::text = p_cible))
          or (p_type_lien = 'depense'
            and v_employe_role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
            and exists (select 1 from public.depenses d
              where d.id::text = p_cible))
          or (p_type_lien = 'simulation'
            and v_employe_role = 'PROPRIETAIRE'
            and exists (select 1 from public.simulations_objectif s
              where s.id::text = p_cible))
          or (p_type_lien = 'bon-fournisseur'
            and v_employe_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
            and exists (select 1 from public.commandes_fournisseurs b
              where b.id::text = p_cible))
        ) then
        raise exception using errcode = '42501', message = 'Partage inaccessible.';
      end if;
    else
      raise exception using errcode = '42501', message = 'Lien public inaccessible.';
    end if;
  end if;

  if p_type_lien = 'recu' and not exists (
    select 1 from app_private.publicites_recus r
    where r.jeton = p_cible and r.revoque_le is null
  ) then
    raise exception using errcode = 'P0002', message = 'Lien public indisponible.';
  elsif p_type_lien = 'affiliation' and not exists (
    select 1 from app_private.invitations_affiliation_publicite i
    where i.jeton = p_cible and i.utilise_le is null
  ) then
    raise exception using errcode = 'P0002', message = 'Invitation indisponible.';
  elsif p_type_lien = 'commission' and not exists (
    select 1 from app_private.affiliations_publicites a
    where a.jeton_acces = p_cible and a.actif is true
  ) then
    raise exception using errcode = 'P0002', message = 'Commission indisponible.';
  elsif p_type_lien = 'boutique-affilie' and not exists (
    select 1 from app_private.affiliations_publicites a
    join app_private.publicites_recus r
      on r.publicite_id = a.publicite_id and r.revoque_le is null
    join public.publicites p on p.id = a.publicite_id and p.archive is false
    join app_private.configurations_commissions_affiliation cfg
      on cfg.proprietaire_id = a.proprietaire_id and cfg.actif is true
    where a.jeton_public = p_cible and a.actif is true
  ) then
    raise exception using errcode = 'P0002', message = 'Boutique indisponible.';
  elsif p_type_lien = 'catalogue-edit' and not exists (
    select 1 from public.catalogue_liens_editeurs l
    where l.id::text = p_cible and l.revoked_at is null and l.expires_at > now()
  ) then
    raise exception using errcode = 'P0002', message = 'Catalogue indisponible.';
  elsif p_type_lien = 'commande' and not exists (
    select 1 from public.commandes_vente c where c.id::text = p_cible
  ) then
    raise exception using errcode = 'P0002', message = 'Commande indisponible.';
  elsif p_type_lien = 'depense' and not exists (
    select 1 from public.depenses d where d.id::text = p_cible
  ) then
    raise exception using errcode = 'P0002', message = 'Depense indisponible.';
  elsif p_type_lien = 'simulation' and not exists (
    select 1 from public.simulations_objectif s where s.id::text = p_cible
  ) then
    raise exception using errcode = 'P0002', message = 'Simulation indisponible.';
  elsif p_type_lien = 'bon-fournisseur' and not exists (
    select 1 from public.commandes_fournisseurs b where b.id::text = p_cible
  ) then
    raise exception using errcode = 'P0002', message = 'Bon indisponible.';
  end if;

  return app_private.assurer_code_lien_public_court(p_type_lien, p_cible);
end
$function$;
revoke all on function public.creer_lien_public_court(text, text)
  from public, anon, authenticated;
grant execute on function public.creer_lien_public_court(text, text)
  to authenticated, service_role;

create function public.resoudre_lien_public_court(p_type_lien text, p_code text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_role text := pg_catalog.current_setting('request.jwt.claim.role', true);
  v_cible text;
begin
  if v_role is distinct from 'service_role' then
    raise exception using errcode = '42501', message = 'Accès réservé au serveur.';
  end if;
  if p_type_lien not in (
      'recu', 'affiliation', 'commission', 'boutique-affilie', 'catalogue-edit'
    ) or p_code is null then
    raise exception using errcode = '22023', message = 'Lien public invalide.';
  end if;
  if (p_type_lien in ('recu', 'affiliation', 'commission', 'boutique-affilie')
      and p_code ~ '^[0-9a-f]{64}$')
    or (p_type_lien = 'catalogue-edit' and p_code ~
      '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$') then
    return p_code;
  end if;
  if p_code !~ '^[A-Za-z0-9]{8}$' then
    raise exception using errcode = '22023', message = 'Lien public invalide.';
  end if;
  select l.cible into v_cible from app_private.liens_publics_courts l
  where l.type_lien = p_type_lien and l.code = p_code;
  if v_cible is null then
    raise exception using errcode = 'P0002', message = 'Lien public indisponible.';
  end if;
  return v_cible;
end
$function$;
revoke all on function public.resoudre_lien_public_court(text, text)
  from public, anon, authenticated;
grant execute on function public.resoudre_lien_public_court(text, text)
  to service_role;

create function public.resoudre_lien_partage_court(
  p_type_lien text,
  p_code text
)
returns uuid
language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_cible text;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or v_role is null then
    raise exception using errcode = '42501', message = 'Connexion requise.';
  end if;
  if p_type_lien not in ('commande', 'depense', 'simulation', 'bon-fournisseur')
    or p_code is null then
    raise exception using errcode = '22023', message = 'Partage invalide.';
  end if;
  if (p_type_lien = 'commande'
      and v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'))
    or (p_type_lien = 'depense'
      and v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'))
    or (p_type_lien = 'simulation' and v_role <> 'PROPRIETAIRE')
    or (p_type_lien = 'bon-fournisseur'
      and v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE')) then
    raise exception using errcode = '42501', message = 'Partage inaccessible.';
  end if;
  if p_code ~
    '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' then
    return p_code::uuid;
  end if;
  if p_code !~ '^[A-Za-z0-9]{8}$' then
    raise exception using errcode = '22023', message = 'Partage invalide.';
  end if;
  select l.cible into v_cible
  from app_private.liens_publics_courts l
  where l.type_lien = p_type_lien and l.code = p_code;
  if v_cible is null then
    raise exception using errcode = 'P0002', message = 'Partage indisponible.';
  end if;
  return v_cible::uuid;
end
$function$;
revoke all on function public.resoudre_lien_partage_court(text, text)
  from public, anon;
grant execute on function public.resoudre_lien_partage_court(text, text)
  to authenticated;
