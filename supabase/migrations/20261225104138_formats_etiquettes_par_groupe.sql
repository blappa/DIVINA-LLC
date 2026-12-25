create table public.formats_etiquettes_groupes (
  groupe_id uuid primary key references public.groupes(id) on delete cascade,
  largeur_mm numeric,
  hauteur_mm numeric,
  constraint formats_etiquettes_groupes_dimensions_valides check (
    (largeur_mm is null and hauteur_mm is null)
    or (
      largeur_mm is not null and hauteur_mm is not null
      and largeur_mm > 2 and largeur_mm < 'Infinity'::numeric
      and hauteur_mm > 2 and hauteur_mm < 'Infinity'::numeric
    )
  )
);

alter table public.formats_etiquettes_groupes enable row level security;
revoke all on public.formats_etiquettes_groupes from public, anon, authenticated;

do $migration$
begin
  if not exists (select 1 from public.format_etiquettes where id) then
    raise exception 'Le format historique des étiquettes est introuvable';
  end if;
end
$migration$;

insert into public.formats_etiquettes_groupes (groupe_id, largeur_mm, hauteur_mm)
select g.id, f.largeur_mm, f.hauteur_mm
from public.groupes g
cross join public.format_etiquettes f
where f.id;

create function app_private.initialiser_format_etiquettes_groupe()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  insert into public.formats_etiquettes_groupes (groupe_id, largeur_mm, hauteur_mm)
  select new.id, f.largeur_mm, f.hauteur_mm
  from public.format_etiquettes f where f.id;
  if not found then
    raise exception 'Le format initial des étiquettes est introuvable';
  end if;
  return new;
end
$function$;
revoke all on function app_private.initialiser_format_etiquettes_groupe()
  from public, anon, authenticated;

create trigger initialiser_format_etiquettes_groupe
after insert on public.groupes
for each row execute function app_private.initialiser_format_etiquettes_groupe();

create function app_private.groupe_format_etiquettes(
  p_groupe_id uuid, p_modification boolean
)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_groupe uuid := app_private.mon_groupe();
begin
  if auth.uid() is null or not exists (
    select 1 from public.employes e
    where e.id = public.current_employe_id()
      and e.auth_user_id = auth.uid()
      and e.actif is true
  ) then
    raise exception using errcode = '42501', message = 'Authentification requise';
  end if;
  if v_role = 'ADMINISTRATEUR' then
    if p_groupe_id is null then
      raise exception using errcode = '22023', message = 'Sélectionnez un groupe';
    end if;
    v_groupe := p_groupe_id;
  elsif v_role in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    if v_groupe is null then
      raise exception using errcode = '55000', message = 'Aucun groupe associé au profil';
    end if;
    if p_groupe_id is not null and p_groupe_id <> v_groupe then
      raise exception using errcode = '42501', message = 'Accès interdit à ce groupe';
    end if;
    if p_modification and v_role <> 'PROPRIETAIRE' then
      raise exception using errcode = '42501', message = 'Modification réservée au propriétaire';
    end if;
  else
    raise exception using errcode = '42501', message = 'Profil non autorisé';
  end if;
  return v_groupe;
end
$function$;
revoke all on function app_private.groupe_format_etiquettes(uuid, boolean)
  from public, anon, authenticated;

create function public.get_format_etiquettes_groupe(p_groupe_id uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid := app_private.groupe_format_etiquettes(p_groupe_id, false);
  v_resultat jsonb;
begin
  select jsonb_build_object('largeur_mm', f.largeur_mm, 'hauteur_mm', f.hauteur_mm)
  into v_resultat from public.formats_etiquettes_groupes f
  where f.groupe_id = v_groupe;
  if not found then
    raise exception using errcode = 'P0002', message = 'Format du groupe introuvable';
  end if;
  return v_resultat;
end
$function$;

create function public.enregistrer_format_etiquettes_groupe(
  p_largeur_mm numeric, p_hauteur_mm numeric, p_groupe_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid := app_private.groupe_format_etiquettes(p_groupe_id, true);
begin
  update public.formats_etiquettes_groupes
  set largeur_mm = p_largeur_mm, hauteur_mm = p_hauteur_mm
  where groupe_id = v_groupe;
  if not found then
    raise exception using errcode = 'P0002', message = 'Format du groupe introuvable';
  end if;
end
$function$;

revoke all on function public.get_format_etiquettes_groupe(uuid),
  public.enregistrer_format_etiquettes_groupe(numeric, numeric, uuid)
  from public, anon, authenticated;
grant execute on function public.get_format_etiquettes_groupe(uuid),
  public.enregistrer_format_etiquettes_groupe(numeric, numeric, uuid)
  to authenticated;

revoke all on public.format_etiquettes from public, anon, authenticated;