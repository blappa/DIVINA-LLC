create table if not exists public.catalogue_liens_editeurs (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete cascade,
  code_hash text not null check (code_hash ~ '^[0-9a-f]{64}$'),
  created_at timestamptz not null default now(),
  expires_at timestamptz not null default (now() + interval '48 hours'),
  tentatives_echec integer not null default 0 check (tentatives_echec >= 0),
  bloque_jusqua timestamptz,
  revoked_at timestamptz,
  created_by uuid not null references public.employes(id) on delete restrict
);
create unique index if not exists catalogue_liens_editeurs_proprietaire_actif_idx
  on public.catalogue_liens_editeurs (proprietaire_id)
  where revoked_at is null;
alter table public.catalogue_liens_editeurs enable row level security;
revoke all on public.catalogue_liens_editeurs from public, anon, authenticated;
grant select, insert, update on public.catalogue_liens_editeurs to service_role;

create or replace function public.catalogue_public_compter_echec(
  p_partage_id uuid
)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_now timestamptz := now();
  v_tentatives integer;
  v_bloque timestamptz;
begin
  select l.tentatives_echec, l.bloque_jusqua
    into v_tentatives, v_bloque
  from public.catalogue_liens_editeurs l
  where l.id = p_partage_id and l.revoked_at is null
    and l.expires_at > v_now
  for update;
  if not found then return null; end if;
  if v_bloque is not null and v_bloque > v_now then
    return v_bloque;
  end if;
  if v_bloque is not null then v_tentatives := 0; end if;
  v_tentatives := coalesce(v_tentatives, 0) + 1;
  if v_tentatives >= 5 then
    v_bloque := v_now + interval '15 minutes';
    v_tentatives := 0;
  else
    v_bloque := null;
  end if;
  update public.catalogue_liens_editeurs l
  set tentatives_echec = v_tentatives, bloque_jusqua = v_bloque
  where l.id = p_partage_id;
  return v_bloque;
end
$function$;
revoke all on function public.catalogue_public_compter_echec(uuid)
  from public, anon, authenticated;
grant execute on function public.catalogue_public_compter_echec(uuid)
  to service_role;

create table if not exists public.catalogue_editeur_modifications (
  partage_id uuid not null references public.catalogue_liens_editeurs(id)
    on delete cascade,
  article_id uuid not null references public.articles(id) on delete cascade,
  champ text not null check (champ in ('NOM','PRIX_VENTE','PHOTOS')),
  updated_at timestamptz not null default now(),
  primary key (partage_id, article_id, champ)
);
alter table public.catalogue_editeur_modifications enable row level security;
revoke all on public.catalogue_editeur_modifications
  from public, anon, authenticated;
grant select, insert, update on public.catalogue_editeur_modifications
  to service_role;

create or replace function public.catalogue_public_retirer_photo(
  p_partage_id uuid,
  p_code_hash text,
  p_article_id uuid,
  p_photo_id uuid
)
returns table (chemin_supprime text, image_principale text)
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_image text;
  v_chemin text;
  v_suivante text;
  v_nombre integer;
begin
  if p_partage_id is null or p_article_id is null or p_photo_id is null
    or p_code_hash is null or p_code_hash !~ '^[0-9a-f]{64}$'
    or not exists (
      select 1 from public.catalogue_liens_editeurs l
      join public.employes e on e.id = l.proprietaire_id
      where l.id = p_partage_id and l.code_hash = p_code_hash
        and l.revoked_at is null and l.expires_at > now()
        and e.actif and e.role = 'PROPRIETAIRE'
    ) then
    raise exception using errcode = 'P0002',
      message = 'Lien de catalogue invalide ou expiré.';
  end if;

  select a.image_url into v_image
  from public.articles a
  where a.id = p_article_id and a.actif is true
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article indisponible.';
  end if;

  select p.chemin into v_chemin
  from public.photos_articles p
  where p.id = p_photo_id and p.article_id = p_article_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Photo indisponible.';
  end if;

  select count(*) into v_nombre
  from public.photos_articles p where p.article_id = p_article_id;
  if v_nombre <= 1 then
    raise exception using errcode = '22023',
      message = 'Un article doit conserver au moins une photo.';
  end if;

  select p.chemin into v_suivante
  from public.photos_articles p
  where p.article_id = p_article_id and p.id <> p_photo_id
  order by p.created_at, p.id
  limit 1;
  delete from public.photos_articles p
  where p.id = p_photo_id and p.article_id = p_article_id;
  if v_image = v_chemin then
    update public.articles a set image_url = v_suivante, updated_at = now()
    where a.id = p_article_id;
  end if;
  return query select v_chemin, case when v_image = v_chemin
    then v_suivante else v_image end;
end
$function$;
revoke all on function public.catalogue_public_retirer_photo(
  uuid, text, uuid, uuid
) from public, anon, authenticated;
grant execute on function public.catalogue_public_retirer_photo(
  uuid, text, uuid, uuid
) to service_role;
