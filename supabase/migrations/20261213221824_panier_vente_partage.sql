create table app_private.paniers_partages (
  id uuid primary key default gen_random_uuid(),
  createur uuid not null references public.employes(id),
  groupe_id uuid references public.groupes(id),
  invitation_hash bytea not null unique,
  fermeture_hash bytea not null,
  expire_le timestamptz not null default (now() + interval '1 day'),
  ferme boolean not null default false
);
create table app_private.paniers_partages_membres (
  panier_id uuid not null references app_private.paniers_partages(id) on delete cascade,
  employe_id uuid not null references public.employes(id),
  primary key (panier_id, employe_id)
);
create table app_private.paniers_partages_lignes (
  panier_id uuid not null references app_private.paniers_partages(id) on delete cascade,
  article_id uuid not null references public.articles(id) on delete cascade,
  quantite integer not null check (quantite between 1 and 100000),
  archive_confirme boolean not null default false,
  primary key (panier_id, article_id)
);
create table app_private.paniers_partages_operations (
  panier_id uuid not null references app_private.paniers_partages(id) on delete cascade,
  operation_id uuid not null,
  employe_id uuid not null references public.employes(id),
  code text not null,
  action text not null,
  archive_confirme boolean not null,
  primary key (panier_id, operation_id)
);
alter table app_private.paniers_partages enable row level security;
alter table app_private.paniers_partages_membres enable row level security;
alter table app_private.paniers_partages_lignes enable row level security;
alter table app_private.paniers_partages_operations enable row level security;
revoke all on app_private.paniers_partages, app_private.paniers_partages_membres,
  app_private.paniers_partages_lignes, app_private.paniers_partages_operations
  from public, anon, authenticated;

create function app_private.acces_panier_partage(p_panier uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select auth.uid() is not null
    and coalesce(public.current_employe_role(), '') in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    and exists (select 1 from public.employes e
      where e.id = public.current_employe_id()
        and e.auth_user_id = auth.uid() and e.actif is true)
    and exists (
      select 1 from app_private.paniers_partages p
      join app_private.paniers_partages_membres m on m.panier_id = p.id
      where p.id = p_panier and p.expire_le > now()
        and m.employe_id = public.current_employe_id()
        and (p.groupe_id is null or public.current_employe_role() = 'PROPRIETAIRE'
          or p.groupe_id = app_private.mon_groupe())
    )
$function$;
revoke all on function app_private.acces_panier_partage(uuid) from public, anon, authenticated;
grant execute on function app_private.acces_panier_partage(uuid) to authenticated;

create table public.evenements_panier_partage (
  id uuid primary key default gen_random_uuid(),
  panier_id uuid unique references app_private.paniers_partages(id) on delete set null,
  revision bigint not null default 1
);
alter table public.evenements_panier_partage enable row level security;
revoke all on public.evenements_panier_partage from public, anon, authenticated;
grant select on public.evenements_panier_partage to authenticated;
create policy evenements_panier_lecture on public.evenements_panier_partage
  for select to authenticated using (
    panier_id is not null and app_private.acces_panier_partage(panier_id)
  );
alter publication supabase_realtime add table public.evenements_panier_partage;

create function app_private.signaler_ligne_panier_partage()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  update public.evenements_panier_partage set revision = revision + 1
  where panier_id = case when tg_op = 'DELETE' then old.panier_id else new.panier_id end;
  return null;
end
$function$;
revoke all on function app_private.signaler_ligne_panier_partage()
  from public, anon, authenticated;
create trigger signaler_ligne_panier_partage
after insert or update or delete on app_private.paniers_partages_lignes
for each row execute function app_private.signaler_ligne_panier_partage();

create function public.creer_panier_partage()
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_code text := gen_random_uuid()::text;
  v_cle text := gen_random_uuid()::text;
  v_panier uuid;
begin
  if auth.uid() is null or v_employe is null or not exists (
    select 1 from public.employes e
    where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif is true
  ) or
    coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  insert into app_private.paniers_partages(createur, groupe_id, invitation_hash, fermeture_hash)
  values (v_employe, app_private.mon_groupe(), sha256(convert_to(v_code, 'UTF8')),
    sha256(convert_to(v_cle, 'UTF8')))
  returning id into v_panier;
  insert into app_private.paniers_partages_membres values (v_panier, v_employe);
  insert into public.evenements_panier_partage(panier_id) values (v_panier);
  return jsonb_build_object('id', v_panier, 'invitation', v_code, 'cle_fermeture', v_cle);
end
$function$;

create function public.rejoindre_panier_partage(p_invitation text)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_panier app_private.paniers_partages%rowtype;
begin
  if auth.uid() is null or v_employe is null or not exists (
    select 1 from public.employes e
    where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif is true
  ) or
    coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_panier from app_private.paniers_partages
  where invitation_hash = sha256(convert_to(trim(p_invitation), 'UTF8'))
    and expire_le > now() and not ferme for update;
  if not found or (v_panier.groupe_id is not null
    and public.current_employe_role() <> 'PROPRIETAIRE'
    and v_panier.groupe_id is distinct from app_private.mon_groupe()) then
    raise exception using errcode = '42501', message = 'Invitation invalide ou expirée';
  end if;
  insert into app_private.paniers_partages_membres values (v_panier.id, v_employe)
  on conflict do nothing;
  return v_panier.id;
end
$function$;

create function public.lire_panier_partage(p_panier uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_resultat jsonb;
begin
  if not app_private.acces_panier_partage(p_panier) then
    raise exception using errcode = '42501', message = 'Panier inaccessible';
  end if;
  select jsonb_build_object(
    'ferme', p.ferme, 'createur', p.createur = public.current_employe_id(),
    'revision', (select e.revision from public.evenements_panier_partage e
      where e.panier_id = p.id),
    'lignes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'code', a.code, 'nom', a.nom, 'prix_vente', a.prix_vente,
        'quantite_stock', a.quantite, 'categorie', a.categorie,
        'image_url', a.image_url, 'quantite', l.quantite,
        'archive_confirme', l.archive_confirme
      ) order by a.code)
      from app_private.paniers_partages_lignes l
      join public.articles a on a.id = l.article_id where l.panier_id = p.id
    ), '[]'::jsonb)
  ) into v_resultat from app_private.paniers_partages p where p.id = p_panier;
  return v_resultat;
end
$function$;

create function public.modifier_panier_partage(
  p_panier uuid, p_operation uuid, p_code text, p_action text, p_archive_confirme boolean default false
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_article public.articles%rowtype;
  v_quantite integer;
begin
  if not app_private.acces_panier_partage(p_panier) then
    raise exception using errcode = '42501', message = 'Panier inaccessible';
  end if;
  perform 1 from app_private.paniers_partages
  where id = p_panier and expire_le > now() for update;
  if not found then
    raise exception using errcode = '55000', message = 'Panier fermé ou expiré';
  end if;
  if p_operation is null or p_action is null
    or p_action not in ('AJOUTER', 'AJOUTER_UNIQUE', 'RETIRER', 'SUPPRIMER')
    or p_archive_confirme is null or nullif(trim(p_code), '') is null then
    raise exception using errcode = '22023', message = 'Opération de panier invalide';
  end if;
  if exists (select 1 from app_private.paniers_partages_operations
    where panier_id = p_panier and operation_id = p_operation) then
    if not exists (
      select 1 from app_private.paniers_partages_operations
      where panier_id = p_panier and operation_id = p_operation
        and employe_id = public.current_employe_id()
        and code = trim(p_code) and action = p_action
        and archive_confirme = p_archive_confirme
    ) then
      raise exception using errcode = '22023', message = 'Identifiant d’opération déjà utilisé';
    end if;
    return public.lire_panier_partage(p_panier);
  end if;
  if (select ferme from app_private.paniers_partages where id = p_panier) then
    raise exception using errcode = '55000', message = 'Panier fermé ou expiré';
  end if;
  select * into v_article from public.articles where code = trim(p_code);
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if p_action in ('AJOUTER', 'AJOUTER_UNIQUE') then
    if p_action = 'AJOUTER_UNIQUE' and exists (
      select 1 from app_private.paniers_partages_lignes
      where panier_id = p_panier and article_id = v_article.id
    ) then
      raise exception using errcode = '23505', message = 'Article déjà présent dans le panier';
    end if;
    if (not v_article.actif or v_article.supprime_definitivement)
      and not p_archive_confirme and not exists (
        select 1 from app_private.paniers_partages_lignes
        where panier_id = p_panier and article_id = v_article.id and archive_confirme
      ) then
      raise exception using errcode = '55000', message = 'Confirmation de l’article archivé requise';
    end if;
    insert into app_private.paniers_partages_lignes(panier_id, article_id, quantite, archive_confirme)
    values (p_panier, v_article.id, 1, p_archive_confirme)
    on conflict (panier_id, article_id) do update
      set quantite = app_private.paniers_partages_lignes.quantite + 1,
          archive_confirme = app_private.paniers_partages_lignes.archive_confirme or excluded.archive_confirme;
  elsif p_action = 'SUPPRIMER' then
    delete from app_private.paniers_partages_lignes
    where panier_id = p_panier and article_id = v_article.id;
  else
    select quantite into v_quantite from app_private.paniers_partages_lignes
    where panier_id = p_panier and article_id = v_article.id;
    if v_quantite = 1 then
      delete from app_private.paniers_partages_lignes
      where panier_id = p_panier and article_id = v_article.id;
    elsif v_quantite > 1 then
      update app_private.paniers_partages_lignes set quantite = quantite - 1
      where panier_id = p_panier and article_id = v_article.id;
    end if;
  end if;
  insert into app_private.paniers_partages_operations values
    (p_panier, p_operation, public.current_employe_id(), trim(p_code), p_action, p_archive_confirme);
  return public.lire_panier_partage(p_panier);
end
$function$;

create function public.fermer_panier_partage(p_panier uuid, p_cle text)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
begin
  if not app_private.acces_panier_partage(p_panier) then
    raise exception using errcode = '42501', message = 'Panier inaccessible';
  end if;
  perform 1 from app_private.paniers_partages
  where id = p_panier and createur = public.current_employe_id()
    and fermeture_hash = sha256(convert_to(p_cle, 'UTF8')) for update;
  if not found then
    raise exception using errcode = '42501', message = 'Seul le créateur peut valider ce panier';
  end if;
  update app_private.paniers_partages set ferme = true where id = p_panier and not ferme;
  if found then
    update public.evenements_panier_partage set revision = revision + 1 where panier_id = p_panier;
  end if;
  return public.lire_panier_partage(p_panier);
end
$function$;

revoke all on function public.creer_panier_partage(), public.rejoindre_panier_partage(text),
  public.lire_panier_partage(uuid), public.modifier_panier_partage(uuid, uuid, text, text, boolean),
  public.fermer_panier_partage(uuid, text) from public, anon, authenticated;
grant execute on function public.creer_panier_partage(), public.rejoindre_panier_partage(text),
  public.lire_panier_partage(uuid), public.modifier_panier_partage(uuid, uuid, text, text, boolean),
  public.fermer_panier_partage(uuid, text) to authenticated;