create table app_private.publicites_recus (
  commande_id uuid unique
    references public.commandes_vente(id) on delete restrict,
  publicite_id uuid primary key
    references public.publicites(id) on delete restrict,
  jeton text not null unique
    check (jeton ~ '^[0-9a-f]{64}$'),
  emis_par uuid not null references public.employes(id) on delete restrict,
  emis_le timestamptz not null default now(),
  revoque_le timestamptz,
  lectures_debut timestamptz not null default now(),
  lectures_nombre integer not null default 0 check (lectures_nombre >= 0)
);

alter table app_private.publicites_recus enable row level security;
revoke all on app_private.publicites_recus from public, anon, authenticated;

create function app_private.telephone_recu_valide(p_telephone text)
returns boolean
language plpgsql
immutable
security invoker
set search_path = ''
as $function$
declare
  v_chiffres text := regexp_replace(coalesce(p_telephone, ''), '[^0-9+]', '', 'g');
begin
  if left(v_chiffres, 1) = '+' then
    v_chiffres := substr(v_chiffres, 2);
  elsif left(v_chiffres, 2) = '00' then
    v_chiffres := substr(v_chiffres, 3);
  elsif length(v_chiffres) = 9 then
    v_chiffres := '237' || v_chiffres;
  end if;
  return length(replace(v_chiffres, '+', '')) between 8 and 15;
end
$function$;
revoke all on function app_private.telephone_recu_valide(text)
  from public, anon, authenticated;

create function public.commandes_avec_recu_disponible()
returns table (commande_id uuid)
language sql
stable
security definer
set search_path = ''
as $function$
  select c.id from public.commandes_vente c
  where coalesce(public.current_employe_role(), '')
      in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
    and app_private.contact_commande_accessible(c.id)
    and app_private.telephone_recu_valide(c.client_telephone)
    and (
      public.current_employe_role() <> 'GESTIONNAIRE'
      or (
        c.contact_gestionnaire_autorise is true
        and not exists (
          select 1 from app_private.demandes_contact_commande_vente d
          where d.commande_id = c.id
        )
      )
    )
  order by c.id
$function$;
revoke all on function public.commandes_avec_recu_disponible()
  from public, anon, authenticated;
grant execute on function public.commandes_avec_recu_disponible() to authenticated;

create function public.preparer_recu_public(p_commande_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_commande public.commandes_vente%rowtype;
  v_groupe uuid;
  v_publicite uuid;
  v_jeton text;
  v_revoque_le timestamptz;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'ADMINISTRATEUR')
    or not app_private.contact_commande_accessible(p_commande_id) then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;

  select c.* into v_commande from public.commandes_vente c
  where c.id = p_commande_id for update;
  if not found or not app_private.contact_commande_accessible(p_commande_id) then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  if v_role = 'GESTIONNAIRE' and (
    v_commande.contact_gestionnaire_autorise is not true
    or exists (
      select 1 from app_private.demandes_contact_commande_vente d
      where d.commande_id = p_commande_id
    )
  ) then
    raise exception using errcode = '42501', message = 'Contact client non autorisé.';
  end if;
  if not app_private.telephone_recu_valide(v_commande.client_telephone) then
    raise exception using errcode = '22023', message = 'Le numéro du client est invalide.';
  end if;

  select p.publicite_id, p.jeton, p.revoque_le
  into v_publicite, v_jeton, v_revoque_le
  from app_private.publicites_recus p
  where p.commande_id = p_commande_id for update;
  if not found then
    select coalesce(v_commande.groupe_id, e.groupe_id) into v_groupe
    from public.employes e where e.id = v_commande.cree_par;
    if v_groupe is null then
      raise exception using errcode = '55000', message = 'Groupe de commande introuvable.';
    end if;
    perform app_private.verifier_groupe_nouvelle_operation(v_groupe);
    perform app_private.creer_instantane_recu_public(p_commande_id);
    insert into public.publicites(nom, cree_par, assigned_to, groupe_id)
    values (
      'Reçu ' || v_commande.reference, v_employe,
      case when v_role = 'GESTIONNAIRE' then v_employe end, v_groupe
    ) returning id into v_publicite;
    insert into public.publicite_articles(publicite_id, article_code, position)
    select v_publicite, l.code, row_number() over (order by l.code)::integer
    from public.commandes_vente_lignes l
    where l.commande_id = p_commande_id
    group by l.code;
    v_jeton := replace(gen_random_uuid()::text, '-', '')
      || replace(gen_random_uuid()::text, '-', '');
    insert into app_private.publicites_recus(commande_id, publicite_id, jeton, emis_par)
    values (p_commande_id, v_publicite, v_jeton, v_employe);
  elsif v_revoque_le is not null then
    v_jeton := replace(gen_random_uuid()::text, '-', '')
      || replace(gen_random_uuid()::text, '-', '');
    update app_private.publicites_recus
    set jeton = v_jeton, revoque_le = null, emis_par = v_employe, emis_le = now(),
      lectures_debut = now(), lectures_nombre = 0
    where commande_id = p_commande_id;
  end if;

  return jsonb_build_object(
    'jeton', v_jeton,
    'telephone', v_commande.client_telephone,
    'publicite_id', v_publicite
  );
end
$function$;
revoke all on function public.preparer_recu_public(uuid)
  from public, anon, authenticated;
grant execute on function public.preparer_recu_public(uuid) to authenticated;

create function app_private.publicite_partage_autorise(p_publicite_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select exists (
    select 1 from public.publicites p
    join public.employes e on e.auth_user_id = auth.uid() and e.actif is true
    where p.id = p_publicite_id and (
      e.role = 'ADMINISTRATEUR'
      or (e.groupe_id is not null and e.groupe_id = p.groupe_id and (
        e.role = 'PROPRIETAIRE'
        or (e.role = 'GESTIONNAIRE' and (p.cree_par = e.id or p.assigned_to = e.id))
      ))
    )
  )
$function$;
revoke all on function app_private.publicite_partage_autorise(uuid)
  from public, anon, authenticated;

create function public.preparer_publicite_manuelle(p_publicite_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_publicite public.publicites%rowtype;
  v_lien app_private.publicites_recus%rowtype;
  v_jeton text;
begin
  if auth.uid() is null or not app_private.publicite_partage_autorise(p_publicite_id) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
  select * into v_publicite from public.publicites
  where id = p_publicite_id for update;
  if not found or not app_private.publicite_partage_autorise(p_publicite_id) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
  if not exists (
    select 1 from public.publicite_articles where publicite_id = p_publicite_id
  ) then
    raise exception using errcode = '22023', message = 'La publicité ne contient aucun article.';
  end if;
  select * into v_lien from app_private.publicites_recus
  where publicite_id = p_publicite_id for update;
  if found and v_lien.commande_id is not null then
    raise exception using errcode = '55000', message = 'Cette publicité est liée à un reçu.';
  end if;
  if v_lien.publicite_id is null or v_lien.revoque_le is not null then
    perform app_private.verifier_groupe_nouvelle_operation(v_publicite.groupe_id);
    v_jeton := replace(gen_random_uuid()::text, '-', '')
      || replace(gen_random_uuid()::text, '-', '');
    insert into app_private.publicites_recus(publicite_id, jeton, emis_par)
    values (p_publicite_id, v_jeton, public.current_employe_id())
    on conflict (publicite_id) do update
      set jeton = excluded.jeton, emis_par = excluded.emis_par, emis_le = now(),
        revoque_le = null, lectures_debut = now(), lectures_nombre = 0;
  else
    v_jeton := v_lien.jeton;
  end if;
  return jsonb_build_object('jeton', v_jeton);
end
$function$;
revoke all on function public.preparer_publicite_manuelle(uuid)
  from public, anon, authenticated;
grant execute on function public.preparer_publicite_manuelle(uuid) to authenticated;

create function public.revoquer_recu_public(p_publicite_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_commande uuid;
begin
  select p.commande_id into v_commande
  from app_private.publicites_recus p
  where p.publicite_id = p_publicite_id for update;
  if not found or not app_private.publicite_partage_autorise(p_publicite_id)
    or (v_commande is not null and not app_private.contact_commande_accessible(v_commande)) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
  update app_private.publicites_recus
  set revoque_le = coalesce(revoque_le, now())
  where publicite_id = p_publicite_id;
end
$function$;
revoke all on function public.revoquer_recu_public(uuid)
  from public, anon, authenticated;
grant execute on function public.revoquer_recu_public(uuid) to authenticated;

create function public.get_lien_publicite_recu(p_publicite_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_lien app_private.publicites_recus%rowtype;
  v_role text := public.current_employe_role();
begin
  select * into v_lien from app_private.publicites_recus
  where publicite_id = p_publicite_id;
  if not found then return null; end if;
  if not app_private.publicite_partage_autorise(p_publicite_id)
    or (v_lien.commande_id is not null
      and not app_private.contact_commande_accessible(v_lien.commande_id))
    or (v_lien.commande_id is not null and v_role = 'GESTIONNAIRE' and not exists (
      select 1 from public.publicites p
      join public.commandes_vente c on c.id = v_lien.commande_id
      where p.id = p_publicite_id
        and (p.cree_par = public.current_employe_id()
          or p.assigned_to = public.current_employe_id())
        and c.contact_gestionnaire_autorise is true
        and not exists (
          select 1 from app_private.demandes_contact_commande_vente d
          where d.commande_id = c.id
        )
    )) then
    raise exception using errcode = '42501', message = 'Publicité inaccessible.';
  end if;
  return jsonb_build_object(
    'commande_id', v_lien.commande_id,
    'actif', v_lien.revoque_le is null,
    'jeton', case when v_lien.revoque_le is null then v_lien.jeton end
  );
end
$function$;
revoke all on function public.get_lien_publicite_recu(uuid)
  from public, anon, authenticated;
grant execute on function public.get_lien_publicite_recu(uuid) to authenticated;