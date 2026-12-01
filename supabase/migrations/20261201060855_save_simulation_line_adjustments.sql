alter table public.simulations_objectif
  add column if not exists bon_commande_cree boolean not null default false;

create or replace function public.verifier_simulation_non_verrouillee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_simulation_id uuid;
  v_verrouille boolean;
begin
  if tg_table_name = 'simulations_objectif' then
    v_simulation_id := old.id;
    v_verrouille := old.bon_commande_cree;
  else
    v_simulation_id := old.simulation_id;
    select s.bon_commande_cree
    into v_verrouille
    from public.simulations_objectif as s
    where s.id = v_simulation_id;
  end if;

  if v_verrouille is true then
    raise exception using errcode = '55000',
      message = 'Cette simulation est verrouillée car son bon fournisseur est déjà créé';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end
$function$;

revoke all on function public.verifier_simulation_non_verrouillee()
  from public, anon, authenticated;

drop trigger if exists verifier_simulation_lignes_non_verrouillee
  on public.simulations_objectif_lignes;
create trigger verifier_simulation_lignes_non_verrouillee
  before update or delete on public.simulations_objectif_lignes
  for each row execute function public.verifier_simulation_non_verrouillee();

drop trigger if exists verifier_simulation_entete_non_verrouillee
  on public.simulations_objectif;
create trigger verifier_simulation_entete_non_verrouillee
  before update or delete on public.simulations_objectif
  for each row execute function public.verifier_simulation_non_verrouillee();

create or replace function public.mettre_a_jour_simulation_objectif(
  p_simulation_id uuid,
  p_lignes jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_debut date;
  v_fin date;
  v_verrouille boolean;
  v_jours integer;
  v_item jsonb;
  v_code text;
  v_prix_achat integer;
  v_prix_vente integer;
  v_a_commander integer;
  v_quantite integer;
  v_ligne public.simulations_objectif_lignes%rowtype;
  v_nombre_lignes integer;
  v_modifiees integer := 0;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  if p_simulation_id is null
    or jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023',
      message = 'La simulation ou la liste des articles est invalide';
  end if;
  if jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023',
      message = 'La simulation doit contenir au moins un article';
  end if;
  if exists (
    select 1
    from jsonb_array_elements(p_lignes) as item(value)
    group by nullif(pg_catalog.btrim(item.value ->> 'code'), '')
    having nullif(pg_catalog.btrim(item.value ->> 'code'), '') is null
      or count(*) > 1
  ) then
    raise exception using errcode = '22023',
      message = 'La simulation contient un code-barres invalide ou dupliqué';
  end if;

  select s.debut, s.fin, s.bon_commande_cree
  into v_debut, v_fin, v_verrouille
  from public.simulations_objectif as s
  where s.id = p_simulation_id
  for update;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Simulation introuvable';
  end if;
  if v_verrouille then
    raise exception using errcode = '55000',
      message = 'Cette simulation est verrouillée car son bon fournisseur est déjà créé';
  end if;

  select count(*)
  into v_nombre_lignes
  from public.simulations_objectif_lignes as l
  where l.simulation_id = p_simulation_id;
  if v_nombre_lignes <> jsonb_array_length(p_lignes) then
    raise exception using errcode = '22023',
      message = 'La liste doit contenir tous les articles de la simulation';
  end if;
  v_jours := (v_fin - v_debut) + 1;

  for v_item in
    select item.value from jsonb_array_elements(p_lignes) as item(value)
  loop
    v_code := nullif(pg_catalog.btrim(v_item ->> 'code'), '');
    if coalesce(v_item ->> 'prix_achat', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_vente', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'a_commander', '') !~ '^[0-9]+$' then
      raise exception using errcode = '22023',
        message = 'Prix ou quantité à commander invalide';
    end if;
    v_prix_achat := (v_item ->> 'prix_achat')::integer;
    v_prix_vente := (v_item ->> 'prix_vente')::integer;
    v_a_commander := (v_item ->> 'a_commander')::integer;
    if v_prix_vente <= 0 then
      raise exception using errcode = '22023',
        message = 'Le prix de vente doit être supérieur à zéro';
    end if;

    select l.*
    into v_ligne
    from public.simulations_objectif_lignes as l
    where l.simulation_id = p_simulation_id
      and l.code = v_code
    for update;
    if not found then
      raise exception using errcode = 'P0002',
        message = 'Article introuvable dans cette simulation';
    end if;

    v_quantite := case
      when v_ligne.part_cible = 0 then 0
      else pg_catalog.ceil(v_ligne.part_cible::numeric / v_prix_vente)::integer
    end;

    update public.simulations_objectif_lignes as l
    set prix_achat = v_prix_achat,
        prix_vente = v_prix_vente,
        quantite = v_quantite,
        par_semaine = case
          when v_jours > 0 then v_quantite::numeric * 7 / v_jours
          else 0
        end,
        a_commander = v_a_commander,
        cout_total = v_prix_achat::bigint * v_quantite,
        revenu_prevu = v_prix_vente::bigint * v_quantite
    where l.id = v_ligne.id;
    v_modifiees := v_modifiees + 1;
  end loop;

  if v_modifiees <> v_nombre_lignes then
    raise exception using errcode = '22023',
      message = 'La liste doit contenir tous les articles de la simulation';
  end if;

  update public.simulations_objectif as s
  set cout_achat_total = totals.cout,
      revenu_prevu_total = totals.revenu,
      quantite_totale = totals.quantite
  from (
    select
      coalesce(sum(l.cout_total), 0)::bigint as cout,
      coalesce(sum(l.revenu_prevu), 0)::bigint as revenu,
      coalesce(sum(l.quantite), 0)::integer as quantite
    from public.simulations_objectif_lignes as l
    where l.simulation_id = p_simulation_id
  ) as totals
  where s.id = p_simulation_id;

  return jsonb_build_object(
    'simulation_id', p_simulation_id,
    'cout_achat_total', (
      select s.cout_achat_total
      from public.simulations_objectif as s
      where s.id = p_simulation_id
    ),
    'revenu_prevu_total', (
      select s.revenu_prevu_total
      from public.simulations_objectif as s
      where s.id = p_simulation_id
    ),
    'quantite_totale', (
      select s.quantite_totale
      from public.simulations_objectif as s
      where s.id = p_simulation_id
    )
  );
end
$function$;

revoke all on function public.mettre_a_jour_simulation_objectif(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.mettre_a_jour_simulation_objectif(uuid, jsonb)
  to authenticated;

create or replace function public.marquer_simulation_bon_cree(
  p_simulation_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_verrouille boolean;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;

  select s.bon_commande_cree
  into v_verrouille
  from public.simulations_objectif as s
  where s.id = p_simulation_id
  for update;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Simulation introuvable';
  end if;
  if v_verrouille then
    raise exception using errcode = '55000',
      message = 'Un bon fournisseur a déjà été créé pour cette simulation';
  end if;
  if not exists (
    select 1
    from public.simulations_objectif_lignes as l
    where l.simulation_id = p_simulation_id
      and l.a_commander > 0
  ) then
    raise exception using errcode = '22023',
      message = 'Aucun article à commander pour cette simulation';
  end if;

  update public.simulations_objectif
  set bon_commande_cree = true
  where id = p_simulation_id;
end
$function$;

revoke all on function public.marquer_simulation_bon_cree(uuid)
  from public, anon, authenticated;
grant execute on function public.marquer_simulation_bon_cree(uuid)
  to authenticated;
