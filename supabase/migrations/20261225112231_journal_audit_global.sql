create table app_private.journal_audit_global (
  id bigint generated always as identity primary key,
  date_action timestamptz not null default clock_timestamp(),
  acteur_id uuid,
  acteur_auth_id uuid,
  action text not null,
  type_objet text not null,
  objet_id uuid,
  avant jsonb,
  apres jsonb
);

create index journal_audit_global_date_idx
  on app_private.journal_audit_global (date_action desc, id desc);
revoke all on app_private.journal_audit_global from public, anon, authenticated;
revoke all on sequence app_private.journal_audit_global_id_seq
  from public, anon, authenticated;

create function app_private.enregistrer_audit_global(
  p_action text, p_type_objet text, p_objet_id uuid, p_avant jsonb, p_apres jsonb
)
returns void
language sql
security definer
set search_path = ''
as $function$
  insert into app_private.journal_audit_global
    (acteur_id, acteur_auth_id, action, type_objet, objet_id, avant, apres)
  values
    (public.current_employe_id(), auth.uid(), p_action, p_type_objet,
     p_objet_id, p_avant, p_apres)
$function$;
revoke all on function app_private.enregistrer_audit_global(text, text, uuid, jsonb, jsonb)
  from public, anon, authenticated;

create function app_private.auditer_article_global()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'INSERT' then
    perform app_private.enregistrer_audit_global(
      'ARTICLE_CREE', 'ARTICLE', new.id, null,
      jsonb_build_object('code', new.code, 'nom', new.nom)
    );
  elsif tg_op = 'DELETE' then
    perform app_private.enregistrer_audit_global(
      'ARTICLE_SUPPRIME', 'ARTICLE', old.id,
      jsonb_build_object('code', old.code, 'nom', old.nom), null
    );
  else
    if (old.prix_vente, old.prix_achat, old.prix_achat_usd)
        is distinct from (new.prix_vente, new.prix_achat, new.prix_achat_usd) then
      perform app_private.enregistrer_audit_global(
        'PRIX_ARTICLE_MODIFIE', 'ARTICLE', new.id,
        jsonb_build_object('code', old.code, 'prix_vente', old.prix_vente,
          'prix_achat', old.prix_achat, 'prix_achat_usd', old.prix_achat_usd),
        jsonb_build_object('code', new.code, 'prix_vente', new.prix_vente,
          'prix_achat', new.prix_achat, 'prix_achat_usd', new.prix_achat_usd)
      );
    end if;
    if old.actif is distinct from new.actif then
      perform app_private.enregistrer_audit_global(
        case when new.actif then 'ARTICLE_REACTIVE' else 'ARTICLE_ARCHIVE' end,
        'ARTICLE', new.id,
        jsonb_build_object('code', old.code, 'actif', old.actif),
        jsonb_build_object('code', new.code, 'actif', new.actif)
      );
    end if;
  end if;
  return null;
end
$function$;
revoke all on function app_private.auditer_article_global()
  from public, anon, authenticated;
create trigger auditer_article_global
after insert or update or delete on public.articles
for each row execute function app_private.auditer_article_global();

create function app_private.auditer_ajustement_stock()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.type = 'AJUSTEMENT' then
    perform app_private.enregistrer_audit_global(
      'STOCK_AJUSTE', 'ARTICLE', new.article_id, null,
      jsonb_build_object('mouvement_id', new.id, 'variation', new.variation,
        'motif', new.motif)
    );
  end if;
  return null;
end
$function$;
revoke all on function app_private.auditer_ajustement_stock()
  from public, anon, authenticated;
create trigger auditer_ajustement_stock
after insert on public.mouvements_stock
for each row execute function app_private.auditer_ajustement_stock();

create function app_private.auditer_employe_global()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if old.groupe_id is distinct from new.groupe_id then
    perform app_private.enregistrer_audit_global(
      'TRANSFERT_EMPLOYE', 'EMPLOYE', new.id,
      jsonb_build_object('groupe_id', old.groupe_id,
        'groupe', (select g.label from public.groupes g where g.id = old.groupe_id)),
      jsonb_build_object('groupe_id', new.groupe_id,
        'groupe', (select g.label from public.groupes g where g.id = new.groupe_id))
    );
  end if;
  if (old.role, old.actif) is distinct from (new.role, new.actif) then
    perform app_private.enregistrer_audit_global(
      'COMPTE_EMPLOYE_MODIFIE', 'EMPLOYE', new.id,
      jsonb_build_object('role', old.role, 'actif', old.actif),
      jsonb_build_object('role', new.role, 'actif', new.actif)
    );
  end if;
  return null;
end
$function$;
revoke all on function app_private.auditer_employe_global()
  from public, anon, authenticated;
create trigger auditer_employe_global
after update of groupe_id, role, actif on public.employes
for each row execute function app_private.auditer_employe_global();

create function app_private.auditer_parametres_prix()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'INSERT' or (old.taux, old.coefficient)
      is distinct from (new.taux, new.coefficient) then
    perform app_private.enregistrer_audit_global(
      'PARAMETRES_PRIX_MODIFIES', 'CONFIGURATION', null,
      case when tg_op = 'INSERT' then null
        else jsonb_build_object('taux', old.taux, 'coefficient', old.coefficient) end,
      jsonb_build_object('taux', new.taux, 'coefficient', new.coefficient)
    );
  end if;
  return null;
end
$function$;
revoke all on function app_private.auditer_parametres_prix()
  from public, anon, authenticated;
create trigger auditer_parametres_prix
after insert or update of taux, coefficient on app_private.taux_change_usd
for each row execute function app_private.auditer_parametres_prix();

create function public.get_journal_audit_global(
  p_limite integer default 50,
  p_avant_date timestamptz default null,
  p_avant_id bigint default null
)
returns table (
  id bigint, date_action timestamptz, acteur_id uuid, acteur_nom text, action text,
  type_objet text, objet_id uuid, avant jsonb, apres jsonb
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null or not exists (
    select 1 from public.employes e
    where e.id = public.current_employe_id()
      and e.auth_user_id = auth.uid()
      and e.role = 'ADMINISTRATEUR' and e.actif is true
  ) then
    raise exception using errcode = '42501',
      message = 'Journal réservé à l’administrateur actif';
  end if;
  if p_limite is null or p_limite not between 1 and 100
    or (p_avant_date is null) <> (p_avant_id is null) then
    raise exception using errcode = '22023', message = 'Pagination invalide';
  end if;
  return query
    select j.id, j.date_action, j.acteur_id,
      case when j.acteur_id is null then 'Système ou auteur inconnu'
        else coalesce(nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
          'Compte indisponible') end,
      j.action, j.type_objet,
      j.objet_id, j.avant, j.apres
    from app_private.journal_audit_global j
    left join public.employes e on e.id = j.acteur_id
    where p_avant_date is null
      or (j.date_action, j.id) < (p_avant_date, p_avant_id)
    order by j.date_action desc, j.id desc
    limit p_limite;
end
$function$;
revoke all on function public.get_journal_audit_global(integer, timestamptz, bigint)
  from public, anon, authenticated;
grant execute on function public.get_journal_audit_global(integer, timestamptz, bigint)
  to authenticated;