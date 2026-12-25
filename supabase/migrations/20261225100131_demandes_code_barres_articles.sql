create table public.demandes_code_barres_articles (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.articles(id) on delete cascade,
  demandeur_id uuid not null references public.employes(id) on delete restrict,
  ancien_code text not null,
  statut text not null default 'A_VALIDER'
    check (statut in ('A_VALIDER', 'VALIDEE', 'REFUSEE')),
  cree_le timestamptz not null default now(),
  traite_le timestamptz,
  traite_par uuid references public.employes(id) on delete restrict,
  nouveau_code text,
  constraint demandes_code_barres_traitement_coherent check (
    (statut = 'A_VALIDER' and traite_le is null and traite_par is null
      and nouveau_code is null)
    or (statut = 'REFUSEE' and traite_le is not null and traite_par is not null
      and nouveau_code is null)
    or (statut = 'VALIDEE' and traite_le is not null and traite_par is not null
      and nouveau_code is not null)
  )
);

create index demandes_code_barres_articles_attente_idx
  on public.demandes_code_barres_articles (article_id, cree_le, id)
  where statut = 'A_VALIDER';

create table public.notifications_demandes_code_barres (
  id uuid primary key default gen_random_uuid(),
  demande_id uuid not null
    references public.demandes_code_barres_articles(id) on delete cascade,
  employe_id uuid not null references public.employes(id) on delete cascade,
  cree_le timestamptz not null default now(),
  lue_le timestamptz,
  unique (demande_id, employe_id)
);

create index notifications_demandes_code_barres_destinataire_idx
  on public.notifications_demandes_code_barres (employe_id, cree_le desc);

alter table public.demandes_code_barres_articles enable row level security;
alter table public.notifications_demandes_code_barres enable row level security;
revoke all on public.demandes_code_barres_articles,
  public.notifications_demandes_code_barres from public, anon, authenticated;
grant select on public.notifications_demandes_code_barres to authenticated;

create policy notifications_demandes_code_barres_lecture
  on public.notifications_demandes_code_barres for select to authenticated
  using (employe_id = (select public.current_employe_id()));

create function public.demander_nouveau_code_barres(p_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_demandeur uuid := public.current_employe_id();
  v_article public.articles%rowtype;
  v_demande uuid;
begin
  if auth.uid() is null or v_demandeur is null
    or coalesce(public.current_employe_role(), '') not in
      ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Demande non autorisée';
  end if;

  select * into v_article from public.articles
  where code = btrim(p_code) and actif is true
    and supprime_definitivement is false
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;

  insert into public.demandes_code_barres_articles
    (article_id, demandeur_id, ancien_code)
  values (v_article.id, v_demandeur, v_article.code)
  returning id into v_demande;

  insert into public.notifications_demandes_code_barres (demande_id, employe_id)
  select v_demande, e.id from public.employes e;

  return v_demande;
end
$function$;

create function public.get_demandes_code_barres_articles()
returns table (
  demande_id uuid,
  article_code text,
  demandeur_nom text,
  cree_le timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select d.id, a.code, btrim(concat_ws(' ', e.prenom, e.nom)), d.cree_le
  from public.demandes_code_barres_articles d
  join public.articles a on a.id = d.article_id
  join public.employes e on e.id = d.demandeur_id
  where auth.uid() is not null
    and public.current_employe_id() is not null
    and d.statut = 'A_VALIDER'
    and a.actif is true
    and a.supprime_definitivement is false
  order by d.cree_le, d.id
$function$;

revoke all on function public.demander_nouveau_code_barres(text),
  public.get_demandes_code_barres_articles() from public, anon, authenticated;
grant execute on function public.demander_nouveau_code_barres(text),
  public.get_demandes_code_barres_articles() to authenticated;

create table app_private.codes_barres_historiques (
  code text primary key,
  article_id uuid references public.articles(id) on delete set null,
  modifie_par uuid references public.employes(id) on delete set null,
  modifie_le timestamptz not null default now()
);
revoke all on app_private.codes_barres_historiques
  from public, anon, authenticated;

create function app_private.verifier_code_barres_article()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if tg_op = 'UPDATE' and new.code is not distinct from old.code then
    return new;
  end if;
  if tg_op = 'UPDATE' and (
    auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'ADMINISTRATEUR'
  ) then
    raise exception using errcode = '42501',
      message = 'Seul l’administrateur peut modifier le code-barres';
  end if;

  if tg_op = 'UPDATE' then
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('article-code:' || least(old.code, new.code), 0)
    );
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('article-code:' || greatest(old.code, new.code), 0)
    );
  else
    perform pg_catalog.pg_advisory_xact_lock(
      pg_catalog.hashtextextended('article-code:' || new.code, 0)
    );
  end if;
  if exists (
    select 1 from app_private.codes_barres_historiques where code = new.code
  ) then
    raise exception using errcode = '23505',
      message = 'Ce code-barres a été remplacé et ne peut pas être réutilisé';
  end if;
  if tg_op = 'UPDATE' then
    insert into app_private.codes_barres_historiques (code, article_id, modifie_par)
    values (old.code, old.id, public.current_employe_id());
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_code_barres_article()
  from public, anon, authenticated;

create trigger verifier_code_barres_article
before insert or update of code on public.articles
for each row execute function app_private.verifier_code_barres_article();

create function app_private.remplacer_code_tableau(
  p_tableau jsonb, p_ancien text, p_nouveau text
)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $function$
begin
  if p_tableau is null then
    return null;
  end if;
  if jsonb_typeof(p_tableau) <> 'array' then
    raise exception using errcode = '22023',
      message = 'Liste d’articles invalide pendant le changement de code-barres';
  end if;
  return (
    select coalesce(jsonb_agg(
      case when jsonb_typeof(t.valeur) = 'object'
        and t.valeur ->> 'code' = p_ancien
        then jsonb_set(t.valeur, '{code}', to_jsonb(p_nouveau), false)
        else t.valeur end order by t.position
    ), '[]'::jsonb)
    from jsonb_array_elements(p_tableau) with ordinality as t(valeur, position)
  );
end
$function$;
revoke all on function app_private.remplacer_code_tableau(jsonb, text, text)
  from public, anon, authenticated;

create function app_private.remplacer_code_brouillon(
  p_donnees jsonb, p_ancien text, p_nouveau text
)
returns jsonb
language plpgsql
immutable
set search_path = ''
as $function$
declare
  v_resultat jsonb := p_donnees;
  v_champ text;
begin
  foreach v_champ in array array[
    'lignes', 'photos_client_publicite_en_attente', 'elements_import_manquants'
  ] loop
    if v_resultat ? v_champ then
      v_resultat := jsonb_set(
        v_resultat, array[v_champ],
        app_private.remplacer_code_tableau(
          v_resultat -> v_champ, p_ancien, p_nouveau
        )
      );
    end if;
  end loop;
  return v_resultat;
end
$function$;
revoke all on function app_private.remplacer_code_brouillon(jsonb, text, text)
  from public, anon, authenticated;

create function app_private.synchroniser_code_barres_article()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_synchro text := pg_catalog.current_setting(
    'app_private.synchro_bon_simulation', true
  );
begin
  update public.commandes_fournisseurs_lignes l
  set code = new.code
  from public.commandes_fournisseurs c
  where l.commande_id = c.id and l.article_id = new.id
    and c.statut in ('EN_ATTENTE', 'PARTIELLE');

  update public.commandes_vente_lignes l
  set code = new.code
  from public.commandes_vente c
  where l.commande_id = c.id and l.article_id = new.id
    and (
      c.statut in ('A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON',
                   'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE')
      or exists (
        select 1 from public.livraisons_commandes_vente livraison
        where livraison.commande_id = c.id
          and livraison.statut = 'EN_COURS'
          and livraison.retrait_confirme_le is null
      )
    );

  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  update public.simulations_objectif_lignes
  set code = new.code
  where article_id = new.id and code = old.code;
  perform pg_catalog.set_config(
    'app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true
  );

  update public.publicite_articles
  set article_code = new.code
  where article_code = old.code;

  update public.publicites p
  set photos_client_associees = app_private.remplacer_code_tableau(
        p.photos_client_associees, old.code, new.code)
  where p.photos_client_associees @>
    jsonb_build_array(jsonb_build_object('code', old.code));

  update public.publicites p
  set elements_import_manquants = app_private.remplacer_code_tableau(
        p.elements_import_manquants, old.code, new.code)
  where p.elements_import_manquants @>
    jsonb_build_array(jsonb_build_object('code', old.code));

  update public.brouillons_vente b
  set donnees = app_private.remplacer_code_brouillon(
        b.donnees, old.code, new.code),
      version = b.version + 1,
      modifie_le = now()
  where b.commande_id is null
    and (
      b.donnees -> 'lignes' @> jsonb_build_array(jsonb_build_object('code', old.code))
      or b.donnees -> 'photos_client_publicite_en_attente' @>
        jsonb_build_array(jsonb_build_object('code', old.code))
      or b.donnees -> 'elements_import_manquants' @>
        jsonb_build_array(jsonb_build_object('code', old.code))
    );

  update public.demandes_code_barres_articles
  set statut = 'VALIDEE', traite_le = now(),
      traite_par = public.current_employe_id(), nouveau_code = new.code
  where article_id = new.id and ancien_code = old.code and statut = 'A_VALIDER';
  return new;
end
$function$;
revoke all on function app_private.synchroniser_code_barres_article()
  from public, anon, authenticated;

create trigger synchroniser_code_barres_article
after update of code on public.articles
for each row when (old.code is distinct from new.code)
execute function app_private.synchroniser_code_barres_article();

create or replace function public.regenerer_code_barres_article(
  p_code_actuel text
)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_article public.articles%rowtype;
  v_chiffres text;
  v_code text;
  v_somme integer;
  v_reussi boolean := false;
  v_tentative integer;
  v_index integer;
begin
  if auth.uid() is null or v_employe_id is null
    or public.current_employe_role() is distinct from 'ADMINISTRATEUR' then
    raise exception using errcode = '42501',
      message = 'Réservé à l’administrateur';
  end if;

  select a.* into v_article from public.articles a
  where a.code = btrim(p_code_actuel) and a.actif is true
    and a.supprime_definitivement is false
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;

  for v_tentative in 1..10 loop
    v_chiffres := lpad(floor(random() * 1000000000000)::bigint::text, 12, '0');
    v_somme := 0;
    for v_index in 1..12 loop
      v_somme := v_somme + substring(v_chiffres from v_index for 1)::integer
        * case when v_index % 2 = 0 then 3 else 1 end;
    end loop;
    v_code := v_chiffres || ((10 - v_somme % 10) % 10)::text;
    if v_code = v_article.code then
      continue;
    end if;
    begin
      update public.articles set code = v_code, updated_at = now()
      where id = v_article.id;
      v_reussi := true;
      exit;
    exception when unique_violation then
      null;
    end;
  end loop;
  if not v_reussi then
    raise exception using errcode = '23505',
      message = 'Impossible de générer un code-barres unique';
  end if;

  insert into public.notifications_employes (
    employe_id, article_id, produit, ancien_code, nouveau_code, message
  )
  select e.id, v_article.id, v_article.nom, v_article.code, v_code,
    format(
      'Le code-barres de %s a changé. Imprimez et collez l’étiquette %s.',
      v_article.nom, v_code
    )
  from public.employes e
  where e.actif is true and e.role in ('GESTIONNAIRE', 'VENDEUR');
  return v_code;
end
$function$;

create function public.valider_demande_code_barres(p_demande_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_article_id uuid;
  v_code text;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'ADMINISTRATEUR' then
    raise exception using errcode = '42501',
      message = 'Réservé à l’administrateur';
  end if;
  select article_id into v_article_id
  from public.demandes_code_barres_articles
  where id = p_demande_id and statut = 'A_VALIDER';
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande introuvable ou déjà traitée';
  end if;
  select code into v_code from public.articles
  where id = v_article_id and actif is true
    and supprime_definitivement is false for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  perform 1 from public.demandes_code_barres_articles
  where id = p_demande_id and statut = 'A_VALIDER' for update;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande introuvable ou déjà traitée';
  end if;
  return public.regenerer_code_barres_article(v_code);
end
$function$;

create function public.refuser_demande_code_barres(p_demande_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_article_id uuid;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'ADMINISTRATEUR' then
    raise exception using errcode = '42501',
      message = 'Réservé à l’administrateur';
  end if;
  select article_id into v_article_id from public.demandes_code_barres_articles
  where id = p_demande_id and statut = 'A_VALIDER';
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande introuvable ou déjà traitée';
  end if;
  perform 1 from public.articles where id = v_article_id for update;
  update public.demandes_code_barres_articles
  set statut = 'REFUSEE', traite_le = now(), traite_par = public.current_employe_id()
  where id = p_demande_id and statut = 'A_VALIDER';
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande introuvable ou déjà traitée';
  end if;
end
$function$;

revoke all on function public.regenerer_code_barres_article(text),
  public.valider_demande_code_barres(uuid),
  public.refuser_demande_code_barres(uuid) from public, anon, authenticated;
grant execute on function public.regenerer_code_barres_article(text),
  public.valider_demande_code_barres(uuid),
  public.refuser_demande_code_barres(uuid) to authenticated;