-- Propriétaire, gestionnaire et vendeur créent des demandes d'impression.
-- Gestionnaire/vendeur : la demande attend la validation du propriétaire
-- (A_VALIDER) puis passe à A_IMPRIMER. Le propriétaire n'a pas besoin de
-- validation : il imprime directement ou affecte la demande à un
-- gestionnaire ou un vendeur.
alter table public.demandes_reimpression_etiquette
  drop constraint if exists demandes_reimpression_etiquette_statut_check;
alter table public.demandes_reimpression_etiquette
  add constraint demandes_reimpression_etiquette_statut_check
  check (statut in ('A_VALIDER', 'A_IMPRIMER', 'TERMINEE'));

drop policy if exists demandes_reimpression_owner_or_recipient
  on public.demandes_reimpression_etiquette;
create policy demandes_reimpression_owner_or_recipient
  on public.demandes_reimpression_etiquette for select to authenticated
  using (
    (select public.current_employe_role()) = 'PROPRIETAIRE'
    or destinataire_id = (select public.current_employe_id())
    or demandeur_id = (select public.current_employe_id())
  );

drop policy if exists demandes_reimpression_suppression_proprietaire
  on public.demandes_reimpression_etiquette;
drop policy if exists demandes_reimpression_suppression
  on public.demandes_reimpression_etiquette;
create policy demandes_reimpression_suppression
  on public.demandes_reimpression_etiquette for delete to authenticated
  using (
    (select auth.uid()) is not null
    and (
      (select public.current_employe_role()) = 'PROPRIETAIRE'
      or (
        (select public.current_employe_role()) in ('GESTIONNAIRE', 'VENDEUR')
        and (
          (statut = 'TERMINEE'
            and destinataire_id = (select public.current_employe_id()))
          or (statut = 'A_VALIDER'
            and demandeur_id = (select public.current_employe_id()))
        )
      )
    )
  );

create or replace function public.supprimer_demande_reimpression(
  p_demande_id uuid,
  p_statut text
)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
begin
  if auth.uid() is null
    or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Accès refusé';
  end if;
  if p_statut is null
    or p_statut not in ('A_VALIDER', 'A_IMPRIMER', 'TERMINEE') then
    raise exception using errcode = '22023', message = 'Statut invalide';
  end if;
  if v_role <> 'PROPRIETAIRE' and p_statut = 'A_IMPRIMER' then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut annuler une demande validée';
  end if;
  delete from public.demandes_reimpression_etiquette
  where id = p_demande_id and statut = p_statut;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande introuvable ou son statut a changé. Actualisez la liste.';
  end if;
end
$function$;

drop function if exists public.demander_reimpression_etiquette(text, uuid);
create or replace function public.demander_reimpression_etiquette(
  p_code text,
  p_destinataire_id uuid default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_destinataire uuid;
  v_statut text;
  v_article public.articles%rowtype;
  v_demande public.demandes_reimpression_etiquette%rowtype;
begin
  if v_employe_id is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Accès refusé';
  end if;
  select a.* into v_article
  from public.articles as a
  where a.code = btrim(p_code) and a.actif is true;
  if v_article.id is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;

  if v_role = 'PROPRIETAIRE' then
    if p_destinataire_id is null
      or not exists (
        select 1 from public.employes as e
        where e.id = p_destinataire_id and e.actif is true
          and e.role in ('GESTIONNAIRE', 'VENDEUR')
      ) then
      raise exception using errcode = '22023',
        message = 'Choisissez un gestionnaire ou un vendeur actif';
    end if;
    v_destinataire := p_destinataire_id;
    v_statut := 'A_IMPRIMER';
  else
    v_destinataire := v_employe_id;
    v_statut := 'A_VALIDER';
  end if;

  insert into public.demandes_reimpression_etiquette (
    article_id, demandeur_id, destinataire_id, code, produit, image_url, statut
  ) values (
    v_article.id, v_employe_id, v_destinataire, v_article.code, v_article.nom,
    v_article.image_url, v_statut
  ) returning * into v_demande;

  return jsonb_build_object(
    'id', v_demande.id,
    'code', v_demande.code,
    'produit', v_demande.produit,
    'destinataire_id', v_demande.destinataire_id,
    'statut', v_demande.statut
  );
end
$function$;

create or replace function public.valider_demande_reimpression(
  p_demande_id uuid,
  p_destinataire_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_destinataire_id is not null and not exists (
    select 1 from public.employes as e
    where e.id = p_destinataire_id and e.actif is true
      and e.role in ('GESTIONNAIRE', 'VENDEUR')
  ) then
    raise exception using errcode = '22023',
      message = 'Choisissez un gestionnaire ou un vendeur actif';
  end if;
  update public.demandes_reimpression_etiquette
  set statut = 'A_IMPRIMER',
      destinataire_id = coalesce(p_destinataire_id, destinataire_id),
      notifie_le = null
  where id = p_demande_id and statut = 'A_VALIDER';
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande introuvable ou déjà traitée';
  end if;
end
$function$;

drop function if exists public.get_demandes_reimpression_etiquette();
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
  destinataire_nom text
)
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select
    d.id, d.article_id, d.demandeur_id, d.destinataire_id, d.code,
    d.produit, d.image_url, d.statut, d.created_at, d.notifie_le,
    btrim(coalesce(dm.prenom, '') || ' ' || coalesce(dm.nom, '')),
    btrim(coalesce(ds.prenom, '') || ' ' || coalesce(ds.nom, ''))
  from public.demandes_reimpression_etiquette as d
  left join public.employes as dm on dm.id = d.demandeur_id
  left join public.employes as ds on ds.id = d.destinataire_id
  where public.current_employe_role() = 'PROPRIETAIRE'
    or d.destinataire_id = public.current_employe_id()
    or d.demandeur_id = public.current_employe_id()
  order by d.created_at desc
$function$;

create or replace function public.terminer_demande_reimpression(
  p_demande_id uuid
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  if public.current_employe_role() not in ('GESTIONNAIRE', 'VENDEUR')
    or public.current_employe_id() is null then
    raise exception using errcode = '42501',
      message = 'Réservé au gestionnaire ou au vendeur destinataire';
  end if;
  update public.demandes_reimpression_etiquette
  set statut = 'TERMINEE', terminee_le = now()
  where id = p_demande_id
    and destinataire_id = public.current_employe_id()
    and statut = 'A_IMPRIMER';
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande introuvable ou déjà terminée';
  end if;
end
$function$;

revoke all on function public.demander_reimpression_etiquette(text, uuid)
  from public, anon, authenticated;
revoke all on function public.valider_demande_reimpression(uuid, uuid)
  from public, anon, authenticated;
revoke all on function public.get_demandes_reimpression_etiquette()
  from public, anon, authenticated;
revoke all on function public.terminer_demande_reimpression(uuid)
  from public, anon, authenticated;
grant execute on function public.demander_reimpression_etiquette(text, uuid)
  to authenticated;
grant execute on function public.valider_demande_reimpression(uuid, uuid)
  to authenticated;
grant execute on function public.get_demandes_reimpression_etiquette()
  to authenticated;
grant execute on function public.terminer_demande_reimpression(uuid)
  to authenticated;
