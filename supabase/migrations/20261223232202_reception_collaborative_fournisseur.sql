-- Cette installation est mono-entreprise ; les groupes restent une restriction
-- supplementaire et le code ne remplace jamais l'authentification.
begin;

create table app_private.sessions_reception_fournisseur (
  commande_id uuid not null references public.commandes_fournisseurs(id) on delete cascade,
  code text primary key check (code ~ '^[0-9]{4}$'),
  ferme_le timestamptz
);
create unique index sessions_reception_fournisseur_commande_ouverte_idx
  on app_private.sessions_reception_fournisseur (commande_id) where ferme_le is null;
alter table app_private.sessions_reception_fournisseur enable row level security;
revoke all on app_private.sessions_reception_fournisseur from public, anon, authenticated;

create table app_private.tentatives_reception_fournisseur (
  id bigint generated always as identity primary key,
  employe_id uuid not null references public.employes(id) on delete cascade,
  tente_le timestamptz not null default now()
);
create index tentatives_reception_fournisseur_employe_tente_idx
  on app_private.tentatives_reception_fournisseur (employe_id, tente_le);
alter table app_private.tentatives_reception_fournisseur enable row level security;
revoke all on app_private.tentatives_reception_fournisseur from public, anon, authenticated;

create function app_private.peut_consulter_reception_collaborative(p_commande_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select auth.uid() is not null
    and exists (
      select 1
      from public.commandes_fournisseurs c
      join public.employes e on e.id = public.current_employe_id()
      where c.id = p_commande_id and e.actif is true and e.auth_user_id = auth.uid()
        and e.role in ('PROPRIETAIRE', 'GESTIONNAIRE')
        and c.supprime_le is null
        and app_private.groupe_visible(c.groupe_id) is true
    )
$function$;
revoke all on function app_private.peut_consulter_reception_collaborative(uuid)
  from public, anon, authenticated;
grant execute on function app_private.peut_consulter_reception_collaborative(uuid)
  to authenticated;

create function app_private.reception_collaborative_ouverte(p_commande_id uuid)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select app_private.peut_consulter_reception_collaborative(p_commande_id)
    and exists (
      select 1 from public.commandes_fournisseurs c
      where c.id = p_commande_id and c.statut in ('EN_ATTENTE', 'PARTIELLE')
        and c.archive_le is null and c.supprime_le is null
        and (public.current_employe_role() = 'PROPRIETAIRE'
             or c.reception_gestionnaire_autorisee is true)
        and app_private.bon_fournisseur_receptionnable(c.id) is true
    )
$function$;
revoke all on function app_private.reception_collaborative_ouverte(uuid)
  from public, anon, authenticated;

create function public.code_reception_fournisseur(p_commande_id uuid)
returns text language plpgsql security definer set search_path = ''
as $function$
declare
  v_code text;
  v_essais integer := 0;
  v_octets bytea;
  v_valeur bigint;
begin
  perform 1 from public.commandes_fournisseurs where id = p_commande_id for update;
  if app_private.reception_collaborative_ouverte(p_commande_id) is not true then
    raise exception using errcode = '42501', message = 'Réception inaccessible';
  end if;
  delete from app_private.sessions_reception_fournisseur
    where ferme_le < statement_timestamp() - interval '24 hours';
  select code into v_code
    from app_private.sessions_reception_fournisseur
    where commande_id = p_commande_id and ferme_le is null;
  if found then return v_code; end if;
  loop
    v_essais := v_essais + 1;
    if v_essais > 200 then
      raise exception using errcode = '54000', message = 'Aucun code de réception disponible';
    end if;
    v_octets := uuid_send(gen_random_uuid());
    v_valeur := get_byte(v_octets, 0)::bigint * 16777216
      + get_byte(v_octets, 1)::bigint * 65536
      + get_byte(v_octets, 2)::bigint * 256
      + get_byte(v_octets, 3)::bigint;
    v_code := lpad((v_valeur % 10000)::text, 4, '0');
    begin
      insert into app_private.sessions_reception_fournisseur(commande_id, code)
      values (p_commande_id, v_code);
      return v_code;
    exception when unique_violation then
      null;
    end;
  end loop;
end
$function$;
revoke all on function public.code_reception_fournisseur(uuid) from public, anon, authenticated;
grant execute on function public.code_reception_fournisseur(uuid) to authenticated;

create function public.rejoindre_reception_fournisseur(p_code text)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande uuid;
  v_employe uuid := public.current_employe_id();
  v_tentatives_jour integer;
  v_tentatives_courtes integer;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE')
    or not exists (select 1 from public.employes e
      where e.id = v_employe and e.actif is true and e.auth_user_id = auth.uid()) then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('reception-fournisseur:' || v_employe::text, 0));
  delete from app_private.tentatives_reception_fournisseur
    where employe_id = v_employe and tente_le <= statement_timestamp() - interval '24 hours';
  select count(*) into v_tentatives_jour from app_private.tentatives_reception_fournisseur
    where employe_id = v_employe;
  select count(*) into v_tentatives_courtes from app_private.tentatives_reception_fournisseur
    where employe_id = v_employe and tente_le > statement_timestamp() - interval '15 minutes';
  if v_tentatives_jour >= 10 or v_tentatives_courtes >= 5 then
    return null;
  end if;
  if p_code ~ '^[0-9]{4}$' then
    select s.commande_id into v_commande
    from app_private.sessions_reception_fournisseur s
    where s.code = p_code and s.ferme_le is null
      and app_private.reception_collaborative_ouverte(s.commande_id) is true;
  end if;
  if v_commande is null then
    insert into app_private.tentatives_reception_fournisseur(employe_id) values (v_employe);
    return null;
  end if;
  delete from app_private.tentatives_reception_fournisseur where employe_id = v_employe;
  return v_commande;
end
$function$;
revoke all on function public.rejoindre_reception_fournisseur(text) from public, anon, authenticated;
grant execute on function public.rejoindre_reception_fournisseur(text) to authenticated;

create function app_private.expirer_session_reception_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.statut = 'RECUE' and old.statut is distinct from new.statut
    and auth.uid() is not null
    and app_private.peut_consulter_reception_collaborative(new.id) is not true then
    raise exception using errcode = '42501', message = 'Commande inaccessible';
  end if;
  if new.statut not in ('EN_ATTENTE', 'PARTIELLE')
    or new.archive_le is not null or new.supprime_le is not null then
    update app_private.sessions_reception_fournisseur set ferme_le = clock_timestamp()
    where commande_id = new.id and ferme_le is null;
  end if;
  return new;
end
$function$;
revoke all on function app_private.expirer_session_reception_fournisseur()
  from public, anon, authenticated;
create trigger expirer_session_reception_fournisseur
after update of statut, archive_le, supprime_le on public.commandes_fournisseurs
for each row execute function app_private.expirer_session_reception_fournisseur();

create function app_private.sujet_presence_reception_autorise(p_sujet text)
returns boolean language sql stable security definer set search_path = ''
as $function$
  select exists (
    select 1 from public.commandes_fournisseurs c
    where p_sujet = 'reception-presence-' || c.id::text
      and app_private.peut_consulter_reception_collaborative(c.id)
  )
$function$;
revoke all on function app_private.sujet_presence_reception_autorise(text)
  from public, anon, authenticated;
grant execute on function app_private.sujet_presence_reception_autorise(text) to authenticated;

create policy reception_presence_lecture on realtime.messages
for select to authenticated
using (extension = 'presence'
  and app_private.sujet_presence_reception_autorise((select realtime.topic())));
create policy reception_presence_ecriture on realtime.messages
for insert to authenticated
with check (extension = 'presence'
  and app_private.sujet_presence_reception_autorise((select realtime.topic())));

drop policy reception_evenements_lecture on public.evenements_reception_fournisseur;
create policy reception_evenements_lecture on public.evenements_reception_fournisseur
for select to authenticated
using (commande_id is not null
  and app_private.peut_consulter_reception_collaborative(commande_id)
  and public.verifier_acces_reception_fournisseur(commande_id));

alter table public.commandes_fournisseurs_lignes
  add column dernier_scan_par uuid references public.employes(id) on delete set null,
  add column dernier_scan_le timestamptz;

create function app_private.marquer_scan_reception_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.qte_recue is distinct from old.qte_recue and auth.uid() is not null
    and app_private.peut_consulter_reception_collaborative(new.commande_id) is not true then
    raise exception using errcode = '42501', message = 'Commande inaccessible';
  end if;
  if new.qte_recue > old.qte_recue then
    new.dernier_scan_par := public.current_employe_id();
    new.dernier_scan_le := clock_timestamp();
  end if;
  return new;
end
$function$;
revoke all on function app_private.marquer_scan_reception_fournisseur()
  from public, anon, authenticated;
create trigger marquer_scan_reception_fournisseur
before update of qte_recue on public.commandes_fournisseurs_lignes
for each row execute function app_private.marquer_scan_reception_fournisseur();

create or replace function public.get_lignes_bon_fournisseur_devise(p_commande_id uuid)
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(base) || jsonb_build_object(
    'prix_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then case when b.devise = 'USD' then l.prix_devise
        else coalesce(l.prix_devise, l.prix_achat) end end,
    'montant_regle', case when public.current_employe_role() = 'PROPRIETAIRE'
      then app_private.montant_regle_ligne(l.id) end,
    'est_payee', app_private.ligne_fournisseur_payee(l.id),
    'receptionnable', app_private.ligne_fournisseur_receptionnable(l.id),
    'est_livree', exists (
      select 1 from app_private.livraisons_lignes_fournisseurs livraison where livraison.ligne_id = l.id
    ) or exists (
      select 1 from app_private.livraisons_bons_fournisseurs livraison where livraison.bon_id = l.commande_id
    ),
    'photo_commande_url', l.photo_commande_url,
    'dernier_scan_le', l.dernier_scan_le,
    'dernier_scan_initiales', upper(left(coalesce(e.prenom, ''), 1) || left(coalesce(e.nom, ''), 1))
  )
  from public.get_lignes_commande_fournisseur(p_commande_id) base
  join public.commandes_fournisseurs_lignes l on l.id = base.id
  join public.commandes_fournisseurs b on b.id = l.commande_id
  left join public.employes e on e.id = l.dernier_scan_par
  where app_private.peut_consulter_reception_collaborative(p_commande_id)
  order by l.produit, l.id
$function$;

notify pgrst, 'reload schema';
commit;