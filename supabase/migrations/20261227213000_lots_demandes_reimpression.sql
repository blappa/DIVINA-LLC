alter table public.demandes_reimpression_etiquette
  add column if not exists lot_id uuid;

create index if not exists demandes_reimpression_lot_idx
  on public.demandes_reimpression_etiquette(lot_id, created_at)
  where lot_id is not null;

create or replace function public.demander_lot_reimpression_etiquette(
  p_codes text[],
  p_destinataire_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe uuid := public.current_employe_id();
  v_groupe uuid;
  v_destinataire uuid;
  v_statut text;
  v_lot uuid := gen_random_uuid();
  v_codes text[];
  v_count integer;
  v_demandes jsonb;
begin
  if v_employe is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Accès refusé';
  end if;
  if p_codes is null or cardinality(p_codes) not between 1 and 200 then
    raise exception using errcode = '22023', message = 'Sélectionnez entre 1 et 200 articles.';
  end if;

  select e.groupe_id into v_groupe
  from public.employes e
  where e.id = v_employe and e.actif and not e.lecture_seule;
  if not found then
    raise exception using errcode = '42501', message = 'Profil inactif ou en lecture seule.';
  end if;

  select array_agg(c.code order by c.code), count(*)::integer
  into v_codes, v_count
  from (
    select btrim(code) as code
    from unnest(p_codes) as entree(code)
    where nullif(btrim(code), '') is not null
    group by btrim(code)
  ) c;
  if v_codes is null or v_count <> cardinality(p_codes) then
    raise exception using errcode = '22023', message = 'La sélection contient un code vide ou en double.';
  end if;
  if (select count(*) from public.articles a where a.code = any(v_codes) and a.actif)
      <> v_count then
    raise exception using errcode = 'P0002', message = 'Un article sélectionné est introuvable ou inactif.';
  end if;

  if v_role = 'PROPRIETAIRE' then
    if p_destinataire_id is null or not exists (
      select 1 from public.employes e
      where e.id = p_destinataire_id and e.actif and not e.lecture_seule
        and e.role in ('GESTIONNAIRE', 'VENDEUR')
        and e.groupe_id is not distinct from v_groupe
    ) then
      raise exception using errcode = '22023',
        message = 'Choisissez un gestionnaire ou vendeur actif de votre groupe.';
    end if;
    v_destinataire := p_destinataire_id;
    v_statut := 'A_IMPRIMER';
  else
    if p_destinataire_id is not null then
      raise exception using errcode = '42501', message = 'Seul le propriétaire affecte une demande.';
    end if;
    v_destinataire := v_employe;
    v_statut := 'A_VALIDER';
  end if;

  insert into public.demandes_reimpression_etiquette (
    article_id, demandeur_id, destinataire_id, code, produit, image_url,
    statut, lot_id
  )
  select a.id, v_employe, v_destinataire, a.code, a.nom, a.image_url,
    v_statut, v_lot
  from public.articles a
  where a.code = any(v_codes) and a.actif;

  select jsonb_agg(jsonb_build_object(
    'id', r.id,
    'code', r.code,
    'produit', r.produit,
    'destinataire_id', r.destinataire_id,
    'statut', r.statut
  ) order by r.code)
  into v_demandes
  from public.demandes_reimpression_etiquette r
  where r.lot_id = v_lot;

  return jsonb_build_object('lot_id', v_lot, 'demandes', coalesce(v_demandes, '[]'::jsonb));
end
$function$;

create or replace function public.demander_reimpression_etiquette(
  p_code text,
  p_destinataire_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_lot jsonb;
begin
  v_lot := public.demander_lot_reimpression_etiquette(
    array[btrim(p_code)], p_destinataire_id
  );
  return (v_lot -> 'demandes' -> 0) || jsonb_build_object('lot_id', v_lot -> 'lot_id');
end
$function$;

drop function public.get_demandes_reimpression_etiquette();
create function public.get_demandes_reimpression_etiquette()
returns table (
  id uuid,
  article_id uuid,
  demandeur_id uuid,
  destinataire_id uuid,
  code text,
  produit text,
  image_url text,
  statut text,
  created_at timestamptz,
  notifie_le timestamptz,
  demandeur_nom text,
  destinataire_nom text,
  lot_id uuid
)
language sql
stable
security definer
set search_path = ''
as $function$
  select r.id, r.article_id, r.demandeur_id, r.destinataire_id,
    r.code, r.produit, r.image_url, r.statut, r.created_at, r.notifie_le,
    btrim(coalesce(dm.prenom, '') || ' ' || coalesce(dm.nom, '')),
    btrim(coalesce(ds.prenom, '') || ' ' || coalesce(ds.nom, '')),
    r.lot_id
  from public.demandes_reimpression_etiquette r
  join public.articles a on a.id = r.article_id
  left join public.employes dm on dm.id = r.demandeur_id
  left join public.employes ds on ds.id = r.destinataire_id
  where a.actif and (
    public.current_employe_role() = 'ADMINISTRATEUR'
    or public.current_employe_role() = 'PROPRIETAIRE'
    or r.destinataire_id = public.current_employe_id()
    or r.demandeur_id = public.current_employe_id()
  )
  order by r.created_at desc, r.id
$function$;

create or replace function public.terminer_lot_reimpression(p_lot_id uuid)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_count integer;
begin
  if auth.uid() is null or public.current_employe_role() not in ('GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Accès refusé';
  end if;
  update public.demandes_reimpression_etiquette
  set statut = 'TERMINEE', terminee_le = now()
  where lot_id = p_lot_id and destinataire_id = public.current_employe_id()
    and statut = 'A_IMPRIMER';
  get diagnostics v_count = row_count;
  if v_count = 0 then
    raise exception using errcode = 'P0002', message = 'Lot introuvable ou déjà imprimé.';
  end if;
  return v_count;
end
$function$;

create or replace function app_private.notification_cible_active(
  p_type text, p_element_id uuid
)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if p_type = 'demande_publicite' then
    return exists (
      select 1 from public.notifications_demandes_publicitaires n
      join public.employes e on e.id = n.employe_id and e.actif
      where n.id = p_element_id
        and (e.role = 'ADMINISTRATEUR' or e.groupe_id = n.groupe_id)
    );
  elsif p_type in ('reimpression', 'impression') then
    return exists (
      select 1 from public.demandes_reimpression_etiquette r
      join public.articles a on a.id = r.article_id and a.actif
      where (r.id = p_element_id or r.lot_id = p_element_id)
        and r.statut in ('A_VALIDER', 'A_IMPRIMER')
    );
  end if;
  return app_private.notification_cible_active_socle(p_type, p_element_id);
end
$function$;

create or replace function app_private.notification_reimpression_push()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_groupe uuid;
  v_element uuid;
  v_owner record;
  v_dest record;
begin
  v_element := coalesce(new.lot_id, new.id);
  if tg_op = 'DELETE' then
    v_element := coalesce(old.lot_id, old.id);
    if not exists (
      select 1 from public.demandes_reimpression_etiquette r
      where coalesce(r.lot_id, r.id) = v_element
        and r.statut in ('A_VALIDER', 'A_IMPRIMER')
    ) then
      delete from app_private.envois_push
      where type = 'reimpression' and element_id = v_element and envoye_le is null;
    end if;
    return old;
  end if;

  if tg_op = 'INSERT' and new.statut = 'A_VALIDER' then
    select e.groupe_id into v_groupe from public.employes e where e.id = new.demandeur_id;
    for v_owner in
      select e.id from public.employes e
      where e.actif and e.role = 'PROPRIETAIRE' and e.groupe_id is not distinct from v_groupe
    loop
      perform app_private.mettre_push_en_file(
        v_owner.id, v_element, 'reimpression', v_element,
        interval '1 day', 'DEMANDE_REIMPRESSION'
      );
    end loop;
  elsif tg_op = 'INSERT' and new.statut = 'A_IMPRIMER' then
    perform app_private.mettre_push_en_file(
      new.destinataire_id, v_element, 'reimpression', v_element,
      interval '1 day', 'DEMANDE_REIMPRESSION'
    );
  elsif tg_op = 'UPDATE' and old.statut = 'A_VALIDER' and new.statut = 'A_IMPRIMER' then
    if new.lot_id is null then
      perform app_private.mettre_push_en_file(
        new.destinataire_id, new.id, 'reimpression', new.id
      );
    elsif not exists (
      select 1 from public.demandes_reimpression_etiquette r
      where r.lot_id = new.lot_id and r.statut = 'A_VALIDER'
    ) then
      for v_dest in
        select distinct r.destinataire_id as id
        from public.demandes_reimpression_etiquette r
        where r.lot_id = new.lot_id and r.statut = 'A_IMPRIMER'
      loop
        perform app_private.mettre_push_en_file(
          v_dest.id, new.lot_id, 'reimpression', new.lot_id,
          interval '1 day', 'DEMANDE_REIMPRESSION'
        );
      end loop;
    end if;
  elsif tg_op = 'UPDATE' and new.statut = 'TERMINEE' then
    if not exists (
      select 1 from public.demandes_reimpression_etiquette r
      where coalesce(r.lot_id, r.id) = v_element
        and r.statut in ('A_VALIDER', 'A_IMPRIMER')
    ) then
      delete from app_private.envois_push
      where type = 'reimpression' and element_id = v_element and envoye_le is null;
    end if;
  end if;
  return new;
end
$function$;
drop trigger if exists notification_reimpression_push
  on public.demandes_reimpression_etiquette;
create trigger notification_reimpression_push
after insert or update of statut or delete on public.demandes_reimpression_etiquette
for each row execute function app_private.notification_reimpression_push();

revoke all on function public.demander_lot_reimpression_etiquette(text[], uuid),
  public.demander_reimpression_etiquette(text, uuid),
  public.get_demandes_reimpression_etiquette(),
  public.terminer_lot_reimpression(uuid)
  from public, anon, authenticated;
grant execute on function public.demander_lot_reimpression_etiquette(text[], uuid),
  public.demander_reimpression_etiquette(text, uuid),
  public.get_demandes_reimpression_etiquette(),
  public.terminer_lot_reimpression(uuid)
  to authenticated;

revoke all on function app_private.notification_cible_active(text, uuid),
  app_private.notification_reimpression_push()
  from public, anon, authenticated;

notify pgrst, 'reload schema';
