alter table public.commandes_fournisseurs
  add column bon_principal_id uuid references public.commandes_fournisseurs(id) on delete restrict,
  add column montant_paye_historique numeric(30, 6) not null default 0
    check (montant_paye_historique >= 0),
  add constraint bon_fournisseur_parent_different check (bon_principal_id is distinct from id);

create index commandes_fournisseurs_bon_principal_idx
  on public.commandes_fournisseurs(bon_principal_id);

create table app_private.historique_modifications_bons (
  id bigint generated always as identity primary key,
  bon_id uuid not null,
  table_source text not null,
  operation text not null check (operation in ('INSERT', 'UPDATE', 'DELETE')),
  auteur uuid,
  employe_id uuid,
  avant jsonb,
  apres jsonb,
  created_at timestamptz not null default clock_timestamp()
);
create index historique_modifications_bons_bon_idx
  on app_private.historique_modifications_bons(bon_id, created_at desc, id desc);
revoke all on app_private.historique_modifications_bons from public, anon, authenticated;

create function app_private.historiser_modification_bon()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_avant jsonb;
  v_apres jsonb;
  v_bon_id uuid;
begin
  if tg_op <> 'INSERT' then v_avant := to_jsonb(old); end if;
  if tg_op <> 'DELETE' then v_apres := to_jsonb(new); end if;
  if tg_op = 'UPDATE' and v_avant is not distinct from v_apres then return new; end if;
  v_bon_id := case when tg_table_name = 'commandes_fournisseurs'
    then coalesce(v_apres ->> 'id', v_avant ->> 'id')::uuid
    else coalesce(v_apres ->> 'commande_id', v_avant ->> 'commande_id')::uuid end;
  insert into app_private.historique_modifications_bons(
    bon_id, table_source, operation, auteur, employe_id, avant, apres
  ) values (v_bon_id, tg_table_name, tg_op, auth.uid(),
    public.current_employe_id(), v_avant, v_apres);
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;
revoke all on function app_private.historiser_modification_bon()
  from public, anon, authenticated;
create or replace function app_private.verifier_demarrage_sans_commande(p_id uuid)
returns void language plpgsql set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  perform 1 from public.simulations_objectif where id = p_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
end
$function$;

create or replace function public.verifier_simulation_non_verrouillee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
  v_id uuid;
begin
  if pg_catalog.current_setting('app_private.synchro_bon_simulation', true) = 'on' then
    if tg_op = 'DELETE' then return old; end if;
    return new;
  end if;
  if tg_table_name = 'simulations_objectif' then
    v_simulation := old;
    if tg_op in ('UPDATE', 'DELETE') and old.bon_commande_cree
      and exists (select 1 from public.commandes_fournisseurs b
        where b.simulation_id = old.id and b.statut <> 'ANNULEE' and b.payee)
      and (tg_op = 'DELETE' or to_jsonb(new) is distinct from to_jsonb(old)) then
      raise exception using errcode = '55000',
        message = 'La simulation est verrouillée car tous ses bons sont payés';
    end if;
    if tg_op = 'UPDATE' and
      (to_jsonb(new) - array['fin', 'fin_initiale', 'objectif_id']) =
      (to_jsonb(old) - array['fin', 'fin_initiale', 'objectif_id']) then
      return new;
    end if;
    if tg_op = 'UPDATE' and not old.bon_commande_cree
      and app_private.simulation_sans_commande(old.id)
      and old.groupe_id is null and new.groupe_id is not null
      and (to_jsonb(new) - 'groupe_id') = (to_jsonb(old) - 'groupe_id') then
      return new;
    end if;
    if tg_op = 'UPDATE' and old.bon_commande_cree
      and (to_jsonb(new) - 'groupe_id') = (to_jsonb(old) - 'groupe_id')
      and exists (select 1 from public.commandes_fournisseurs b
        where b.simulation_id = old.id and b.statut <> 'ANNULEE' and not b.payee) then
      return new;
    end if;
  else
    if tg_op = 'INSERT' then v_id := new.simulation_id;
    else v_id := old.simulation_id; end if;
    select * into v_simulation from public.simulations_objectif where id = v_id;
    if tg_op = 'UPDATE' and
      (to_jsonb(new) - 'par_semaine') = (to_jsonb(old) - 'par_semaine') then
      return new;
    end if;
  end if;
  if v_simulation.bon_commande_cree then
    raise exception using errcode = '55000',
      message = 'Cette simulation est verrouillée car son bon fournisseur est déjà créé';
  end if;
  if tg_table_name = 'simulations_objectif' and tg_op = 'DELETE'
    and v_simulation.annulee_le is null
    and v_simulation.created_at < transaction_timestamp()
    and v_simulation.debut <= (now() at time zone 'Africa/Douala')::date
    and app_private.simulation_sans_commande(v_simulation.id) then
    raise exception using errcode = '55000',
      message = 'Cette simulation sans commande a démarré et ne peut pas être supprimée';
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;

do $controle$
begin
  if exists (
    select 1 from public.commandes_fournisseurs b
    where b.payee and b.devise = 'USD' and (
      b.total_devise is null or exists (
        select 1 from public.commandes_fournisseurs_lignes l
        where l.commande_id = b.id and l.prix_devise is null
      )
    )
  ) then
    raise exception 'Un bon payé historique ne possède pas ses montants USD';
  end if;
end
$controle$;

update public.commandes_fournisseurs
set montant_paye_historique = coalesce(total_devise, total)
where payee;

do $controle$
begin
  if exists (
    select 1 from public.commandes_fournisseurs b
    cross join lateral (
      select coalesce(sum(l.qte_commandee * coalesce(l.prix_devise, l.prix_achat)), 0) as total
      from public.commandes_fournisseurs_lignes l where l.commande_id = b.id
    ) lignes
    where b.payee and b.montant_paye_historique is distinct from lignes.total
  ) then
    raise exception 'Un bon payé historique ne correspond pas au total de ses lignes';
  end if;
end
$controle$;

create table app_private.paiements_fournisseurs (
  id uuid primary key,
  bon_id uuid not null references public.commandes_fournisseurs(id) on delete restrict,
  type text not null check (type in ('PAIEMENT', 'REMBOURSEMENT')),
  montant numeric(30, 6) not null check (montant > 0),
  montant_fcfa bigint check (montant_fcfa > 0),
  origine text not null check (origine in ('EXTERNE', 'INTERNE')),
  compte text check (compte in ('ESPECE', 'MOMO')),
  mode text not null check (btrim(mode) <> ''),
  auteur uuid not null references auth.users(id) on delete restrict,
  employe_id uuid not null references public.employes(id) on delete restrict,
  mouvement_id uuid unique references public.tresorerie_mouvements(id) on delete restrict,
  donnees jsonb not null,
  created_at timestamptz not null default now(),
  check (
    (origine = 'EXTERNE' and compte is null and montant_fcfa is null and mouvement_id is null)
    or (origine = 'INTERNE' and compte is not null and montant_fcfa is not null and mouvement_id is not null)
  )
);
create index paiements_fournisseurs_bon_idx on app_private.paiements_fournisseurs(bon_id, created_at);

create table app_private.paiements_fournisseurs_lignes (
  paiement_id uuid not null references app_private.paiements_fournisseurs(id) on delete restrict,
  ligne_id uuid not null,
  code text not null,
  quantite integer not null check (quantite > 0),
  montant numeric(30, 6) not null check (montant > 0),
  primary key (paiement_id, ligne_id)
);
create index paiements_fournisseurs_lignes_ligne_idx
  on app_private.paiements_fournisseurs_lignes(ligne_id);

create table app_private.paiements_fournisseurs_historiques_lignes (
  ligne_id uuid primary key,
  bon_id uuid not null references public.commandes_fournisseurs(id) on delete restrict,
  montant numeric(30, 6) not null check (montant >= 0)
);
insert into app_private.paiements_fournisseurs_historiques_lignes(ligne_id, bon_id, montant)
select l.id, l.commande_id, l.qte_commandee * coalesce(l.prix_devise, l.prix_achat)
from public.commandes_fournisseurs_lignes l
join public.commandes_fournisseurs b on b.id = l.commande_id
where b.payee;

create trigger historiser_modification_bon
after insert or update or delete on public.commandes_fournisseurs
for each row execute function app_private.historiser_modification_bon();
create trigger historiser_modification_ligne_bon
after insert or update or delete on public.commandes_fournisseurs_lignes
for each row execute function app_private.historiser_modification_bon();

revoke all on app_private.paiements_fournisseurs,
  app_private.paiements_fournisseurs_lignes,
  app_private.paiements_fournisseurs_historiques_lignes
  from public, anon, authenticated;

create function app_private.montant_regle_bon(p_bon_id uuid)
returns numeric language sql stable set search_path = ''
as $function$
  select b.montant_paye_historique + coalesce((
    select sum(case p.type when 'PAIEMENT' then p.montant else -p.montant end)
    from app_private.paiements_fournisseurs p where p.bon_id = b.id
  ), 0)
  from public.commandes_fournisseurs b where b.id = p_bon_id
$function$;
revoke all on function app_private.montant_regle_bon(uuid)
  from public, anon, authenticated;

create function app_private.bon_paye_localement(p_bon_id uuid)
returns boolean language sql stable set search_path = ''
as $function$
  select case when b.payee then true
    when b.devise = 'USD' and b.total_devise is null then false
    else coalesce(b.total_devise, b.total) > 0
      and app_private.montant_regle_bon(b.id) >= coalesce(b.total_devise, b.total)
    end
  from public.commandes_fournisseurs b where b.id = p_bon_id
$function$;
revoke all on function app_private.bon_paye_localement(uuid)
  from public, anon, authenticated;

create function app_private.recalculer_paiement_bons(p_principal uuid)
returns void language plpgsql set search_path = ''
as $function$
declare
  v_total numeric;
  v_regle numeric;
begin
  if exists (
    select 1 from public.commandes_fournisseurs b
    where (b.id = p_principal or b.bon_principal_id = p_principal)
      and b.statut <> 'ANNULEE' and b.devise = 'USD' and b.total_devise is null
  ) then
    raise exception using errcode = '22023', message = 'Total USD du bon indisponible';
  end if;
  update public.commandes_fournisseurs b
  set payee = app_private.montant_regle_bon(b.id) >= coalesce(b.total_devise, b.total),
      updated_at = clock_timestamp()
  where b.bon_principal_id = p_principal
    and b.statut <> 'ANNULEE'
    and b.payee is distinct from
      (app_private.montant_regle_bon(b.id) >= coalesce(b.total_devise, b.total));
  select sum(coalesce(b.total_devise, b.total)),
         sum(app_private.montant_regle_bon(b.id))
  into v_total, v_regle
  from public.commandes_fournisseurs b
  where (b.id = p_principal or b.bon_principal_id = p_principal)
    and b.statut <> 'ANNULEE';
  update public.commandes_fournisseurs b
  set payee = v_total > 0 and v_regle >= v_total,
      updated_at = clock_timestamp()
  where b.id = p_principal
    and b.payee is distinct from (v_total > 0 and v_regle >= v_total);
end
$function$;
revoke all on function app_private.recalculer_paiement_bons(uuid)
  from public, anon, authenticated;

create function app_private.montant_regle_ligne(p_ligne_id uuid)
returns numeric language sql stable set search_path = ''
as $function$
  select coalesce((
    select h.montant from app_private.paiements_fournisseurs_historiques_lignes h
    where h.ligne_id = p_ligne_id
  ), 0) + coalesce((
    select sum(case p.type when 'PAIEMENT' then pl.montant else -pl.montant end)
    from app_private.paiements_fournisseurs_lignes pl
    join app_private.paiements_fournisseurs p on p.id = pl.paiement_id
    where pl.ligne_id = p_ligne_id
  ), 0)
$function$;
revoke all on function app_private.montant_regle_ligne(uuid)
  from public, anon, authenticated;

create function app_private.enregistrer_reglement_fournisseur(
  p_bon_id uuid, p_cle_operation uuid, p_type text, p_montant numeric,
  p_origine text, p_compte text, p_mode text, p_lignes jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_compte public.tresorerie_comptes%rowtype;
  v_existant app_private.paiements_fournisseurs%rowtype;
  v_element jsonb;
  v_ligne_id uuid;
  v_quantite integer;
  v_montant numeric;
  v_prix numeric;
  v_regle numeric;
  v_total numeric := 0;
  v_fcfa bigint;
  v_mouvement uuid;
  v_principal uuid;
  v_donnees jsonb;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_bon_id is null or p_cle_operation is null
    or p_type is null or p_type not in ('PAIEMENT', 'REMBOURSEMENT')
    or p_origine is null or p_origine not in ('INTERNE', 'EXTERNE')
    or p_mode is null or btrim(p_mode) = ''
    or p_montant is null or p_montant <= 0 or scale(p_montant) > 6
    or jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0
    or (p_origine = 'EXTERNE' and p_compte is not null)
    or (p_origine = 'INTERNE' and (p_compte is null or p_compte not in ('ESPECE', 'MOMO'))) then
    raise exception using errcode = '22023', message = 'Règlement fournisseur invalide';
  end if;
  v_donnees := jsonb_build_object(
    'bon_id', p_bon_id, 'type', p_type, 'montant', p_montant,
    'origine', p_origine, 'compte', p_compte, 'mode', p_mode, 'lignes', p_lignes
  );
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_cle_operation::text, 0));
  select * into v_existant from app_private.paiements_fournisseurs where id = p_cle_operation;
  if found then
    if v_existant.auteur is distinct from auth.uid() or v_existant.donnees is distinct from v_donnees then
      raise exception using errcode = '22023', message = 'Cette clé correspond déjà à un autre règlement';
    end if;
    return jsonb_build_object('id', v_existant.id, 'mouvement_id', v_existant.mouvement_id);
  end if;

  select coalesce(b.bon_principal_id, b.id) into v_principal
  from public.commandes_fournisseurs b where b.id = p_bon_id;
  if not found then raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable'; end if;
  perform 1 from public.commandes_fournisseurs where id = v_principal for update;
  select * into v_bon from public.commandes_fournisseurs where id = p_bon_id for update;
  if not found or coalesce(v_bon.bon_principal_id, v_bon.id) is distinct from v_principal
    or v_bon.statut = 'ANNULEE' or v_bon.supprime_le is not null then
    raise exception using errcode = '55000', message = 'Bon fournisseur indisponible';
  end if;
  if v_bon.devise = 'FCFA' and p_montant <> trunc(p_montant) then
    raise exception using errcode = '22023', message = 'Le montant FCFA doit être entier';
  end if;
  if v_bon.devise = 'USD' and (v_bon.total_devise is null or exists (
    select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_bon_id and l.prix_devise is null
  )) then
    raise exception using errcode = '22023', message = 'Montants USD du bon indisponibles';
  end if;
  if coalesce(v_bon.total_devise, v_bon.total) is distinct from (
    select coalesce(sum(l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)), 0)
    from public.commandes_fournisseurs_lignes l where l.commande_id = p_bon_id
  ) then
    raise exception using errcode = '55000', message = 'Total du bon différent du total de ses lignes';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    group by i.value ->> 'ligne_id' having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Ligne de règlement dupliquée';
  end if;

  for v_element in select value from jsonb_array_elements(p_lignes) loop
    if jsonb_typeof(v_element) is distinct from 'object'
      or coalesce(v_element ->> 'quantite', '') !~ '^[0-9]{1,10}$'
      or coalesce(v_element ->> 'montant', '') !~ '^[0-9]+(\.[0-9]{1,6})?$'
      or nullif(v_element ->> 'ligne_id', '') is null then
      raise exception using errcode = '22023', message = 'Ligne de règlement invalide';
    end if;
    v_ligne_id := (v_element ->> 'ligne_id')::uuid;
    v_quantite := (v_element ->> 'quantite')::integer;
    v_montant := (v_element ->> 'montant')::numeric;
    select * into v_ligne from public.commandes_fournisseurs_lignes
    where id = v_ligne_id and commande_id = p_bon_id for update;
    if not found then raise exception using errcode = '22023', message = 'Ligne du bon introuvable'; end if;
    if v_bon.devise = 'USD' and v_ligne.prix_devise is null then
      raise exception using errcode = '22023', message = 'Prix USD de la ligne indisponible';
    end if;
    v_prix := coalesce(v_ligne.prix_devise, v_ligne.prix_achat);
    v_regle := app_private.montant_regle_ligne(v_ligne.id);
    if v_quantite <= 0 or v_quantite > v_ligne.qte_commandee
      or v_montant <= 0 or v_montant > v_quantite::numeric * v_prix
      or (v_bon.devise = 'FCFA' and v_montant <> trunc(v_montant))
      or (p_type = 'PAIEMENT' and v_regle + v_montant > v_ligne.qte_commandee::numeric * v_prix)
      or (p_type = 'REMBOURSEMENT' and v_regle < v_montant) then
      raise exception using errcode = '22023', message = 'Montant ou quantité du règlement invalide';
    end if;
    v_total := v_total + v_montant;
  end loop;
  if v_total <> p_montant then
    raise exception using errcode = '22023', message = 'La somme des lignes doit correspondre au montant';
  end if;

  if p_origine = 'INTERNE' then
    if v_bon.devise = 'USD' and (v_bon.taux_usd is null or v_bon.taux_usd <= 0) then
      raise exception using errcode = '22023', message = 'Renseignez le taux USD du bon avant ce règlement';
    end if;
    if round(p_montant * case when v_bon.devise = 'USD' then v_bon.taux_usd else 1 end) > 9223372036854775807 then
      raise exception using errcode = '22003', message = 'Montant FCFA trop élevé';
    end if;
    v_fcfa := round(p_montant * case when v_bon.devise = 'USD' then v_bon.taux_usd else 1 end)::bigint;
    if v_fcfa <= 0 then raise exception using errcode = '22023', message = 'Montant FCFA trop faible'; end if;
    select * into v_compte from public.tresorerie_comptes where type = p_compte for update;
    if not found then raise exception using errcode = 'P0002', message = 'Compte de trésorerie introuvable'; end if;
    if p_type = 'PAIEMENT' and v_compte.solde < v_fcfa then
      raise exception using errcode = '22003', message = 'Solde de trésorerie insuffisant';
    end if;
    v_mouvement := public.enregistrer_mouvement_tresorerie_idempotent(
      p_cle_operation, case when p_type = 'PAIEMENT' then 'RETRAIT' else 'VERSEMENT' end,
      v_fcfa, case when p_type = 'PAIEMENT' then p_compte end,
      case when p_type = 'REMBOURSEMENT' then p_compte end,
      case when p_type = 'PAIEMENT' then 'Paiement fournisseur ' else 'Remboursement fournisseur ' end || v_bon.reference
    );
    update public.tresorerie_mouvements
    set reference_transaction = v_bon.reference, groupe_id = v_bon.groupe_id
    where id = v_mouvement;
  end if;

  insert into app_private.paiements_fournisseurs(
    id, bon_id, type, montant, montant_fcfa, origine, compte, mode,
    auteur, employe_id, mouvement_id, donnees
  ) values (
    p_cle_operation, p_bon_id, p_type, p_montant, v_fcfa, p_origine,
    p_compte, btrim(p_mode), auth.uid(), public.current_employe_id(), v_mouvement, v_donnees
  );
  insert into app_private.paiements_fournisseurs_lignes(paiement_id, ligne_id, code, quantite, montant)
  select p_cle_operation, l.id, l.code, (i.value ->> 'quantite')::integer,
    (i.value ->> 'montant')::numeric
  from jsonb_array_elements(p_lignes) i(value)
  join public.commandes_fournisseurs_lignes l on l.id = (i.value ->> 'ligne_id')::uuid
  where l.commande_id = p_bon_id;
  perform app_private.recalculer_paiement_bons(v_principal);
  return jsonb_build_object('id', p_cle_operation, 'mouvement_id', v_mouvement);
end
$function$;
revoke all on function app_private.enregistrer_reglement_fournisseur(
  uuid, uuid, text, numeric, text, text, text, jsonb
) from public, anon, authenticated;
grant execute on function app_private.enregistrer_reglement_fournisseur(
  uuid, uuid, text, numeric, text, text, text, jsonb
) to authenticated;

create function public.enregistrer_reglement_fournisseur(
  p_bon_id uuid, p_cle_operation uuid, p_type text, p_montant numeric,
  p_origine text, p_compte text, p_mode text, p_lignes jsonb
)
returns jsonb language sql security invoker set search_path = ''
as $function$
  select app_private.enregistrer_reglement_fournisseur(
    p_bon_id, p_cle_operation, p_type, p_montant, p_origine, p_compte, p_mode, p_lignes
  )
$function$;
revoke all on function public.enregistrer_reglement_fournisseur(
  uuid, uuid, text, numeric, text, text, text, jsonb
) from public, anon, authenticated;
grant execute on function public.enregistrer_reglement_fournisseur(
  uuid, uuid, text, numeric, text, text, text, jsonb
) to authenticated;

create function app_private.verifier_bon_principal_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_principal public.commandes_fournisseurs%rowtype;
begin
  if tg_op = 'UPDATE' and old.bon_principal_id is distinct from new.bon_principal_id then
    raise exception using errcode = '55000', message = 'Le bon principal ne peut pas être modifié';
  end if;
  if new.bon_principal_id is not null then
    select * into v_principal from public.commandes_fournisseurs where id = new.bon_principal_id for update;
    if not found or v_principal.bon_principal_id is not null
      or new.simulation_id is not null
      or new.fournisseur_id is distinct from v_principal.fournisseur_id
      or (new.groupe_id is distinct from v_principal.groupe_id
        and pg_catalog.current_setting('app_private.changement_groupe_famille', true) is distinct from 'on')
      or new.devise is distinct from v_principal.devise then
      raise exception using errcode = '22023', message = 'Sous-bon incompatible avec son bon principal';
    end if;
  elsif tg_op = 'UPDATE' and exists (
    select 1 from public.commandes_fournisseurs b
    where b.bon_principal_id = new.id
      and (b.fournisseur_id is distinct from new.fournisseur_id
        or (b.groupe_id is distinct from new.groupe_id
          and pg_catalog.current_setting('app_private.changement_groupe_famille', true) is distinct from 'on')
        or b.devise is distinct from new.devise)
  ) then
    raise exception using errcode = '55000', message = 'Le fournisseur, le groupe ou la devise des sous-bons ne peuvent pas diverger';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_bon_principal_fournisseur() from public, anon, authenticated;
create trigger verifier_bon_principal_fournisseur
before insert or update of bon_principal_id, fournisseur_id, groupe_id, devise, simulation_id
on public.commandes_fournisseurs
for each row execute function app_private.verifier_bon_principal_fournisseur();

create function app_private.proteger_ligne_bon_payee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_principal uuid;
  v_global_paye boolean;
  v_regle numeric;
  v_prix numeric;
begin
  select coalesce(b.bon_principal_id, b.id)
  into v_principal from public.commandes_fournisseurs b where b.id = old.commande_id;
  select b.payee into v_global_paye
  from public.commandes_fournisseurs b where b.id = v_principal for update;
  if v_global_paye and (
    tg_op = 'DELETE' or (to_jsonb(new) - 'qte_recue') is distinct from (to_jsonb(old) - 'qte_recue')
  ) then
    raise exception using errcode = '55000', message = 'La commande est entièrement payée et verrouillée';
  end if;
  v_regle := app_private.montant_regle_ligne(old.id);
  if v_regle > 0 then
    if tg_op = 'DELETE' then
      raise exception using errcode = '55000', message = 'Une ligne payée ne peut pas être supprimée';
    end if;
    v_prix := coalesce(old.prix_devise, old.prix_achat);
    if new.commande_id is distinct from old.commande_id or new.code is distinct from old.code
      or new.prix_devise is distinct from old.prix_devise or new.prix_achat is distinct from old.prix_achat
      or new.qte_commandee::numeric * v_prix < v_regle then
      raise exception using errcode = '55000', message = 'Les quantités et prix déjà payés sont protégés';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_ligne_bon_payee() from public, anon, authenticated;
create trigger proteger_ligne_bon_payee
before update or delete on public.commandes_fournisseurs_lignes
for each row execute function app_private.proteger_ligne_bon_payee();

create function app_private.verifier_prix_famille_bons()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_principal uuid;
  v_simulation uuid;
  v_devise text;
  v_payee boolean;
begin
  select coalesce(b.bon_principal_id, b.id) into v_principal
  from public.commandes_fournisseurs b where b.id = new.commande_id;
  select b.simulation_id, b.devise, b.payee into v_simulation, v_devise, v_payee
  from public.commandes_fournisseurs b where b.id = v_principal for update;
  if tg_op = 'INSERT' and v_payee then
    raise exception using errcode = '55000',
      message = 'La commande est entièrement payée et verrouillée';
  end if;
  if v_simulation is not null and exists (
    select 1 from public.commandes_fournisseurs_lignes l
    join public.commandes_fournisseurs b on b.id = l.commande_id
    where (b.id = v_principal or b.bon_principal_id = v_principal)
      and l.id is distinct from new.id and l.code = new.code
      and (case when v_devise = 'USD' then l.prix_devise
                else coalesce(l.prix_devise, l.prix_achat) end)
        is distinct from
          (case when v_devise = 'USD' then new.prix_devise
                else coalesce(new.prix_devise, new.prix_achat) end)
  ) then
    raise exception using errcode = '22023',
      message = 'Un article de simulation doit conserver le même prix dans tous ses bons';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_prix_famille_bons() from public, anon, authenticated;
create trigger verifier_prix_famille_bons
before insert or update of commande_id, code, prix_devise, prix_achat
on public.commandes_fournisseurs_lignes
for each row execute function app_private.verifier_prix_famille_bons();

create function app_private.proteger_annulation_famille_bons()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.statut = 'ANNULEE' and old.statut <> 'ANNULEE'
    and (old.bon_principal_id is not null
      or app_private.montant_regle_bon(old.id) > 0
      or exists (select 1 from public.commandes_fournisseurs b where b.bon_principal_id = old.id)) then
    raise exception using errcode = '55000',
      message = 'Remboursez les paiements et régularisez les sous-bons avant l’annulation';
  end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_annulation_famille_bons() from public, anon, authenticated;
create trigger proteger_annulation_famille_bons
before update of statut on public.commandes_fournisseurs
for each row execute function app_private.proteger_annulation_famille_bons();

create function app_private.get_reglements_fournisseur(p_bon_id uuid)
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if not exists (select 1 from public.commandes_fournisseurs where id = p_bon_id) then
    raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable';
  end if;
  return query
  select historique.valeur from (
    select p.created_at as date_reglement, p.id, jsonb_build_object(
      'id', p.id, 'bon_id', p.bon_id, 'reference', b.reference, 'type', p.type,
      'montant', p.montant, 'devise', b.devise, 'montant_fcfa', p.montant_fcfa,
      'origine', p.origine, 'compte', p.compte, 'mode', p.mode,
      'auteur', concat_ws(' ', e.prenom, e.nom), 'created_at', p.created_at,
      'mouvement_id', p.mouvement_id
    ) as valeur
    from app_private.paiements_fournisseurs p
    join public.commandes_fournisseurs b on b.id = p.bon_id
    join public.employes e on e.id = p.employe_id
    where p.bon_id = p_bon_id or b.bon_principal_id = p_bon_id
    union all
    select null::timestamptz, b.id, jsonb_build_object(
      'bon_id', b.id, 'reference', b.reference, 'type', 'HISTORIQUE',
      'montant', b.montant_paye_historique, 'devise', b.devise
    )
    from public.commandes_fournisseurs b
    where (b.id = p_bon_id or b.bon_principal_id = p_bon_id)
      and b.montant_paye_historique > 0
  ) historique
  order by historique.date_reglement desc nulls last, historique.id;
end
$function$;
revoke all on function app_private.get_reglements_fournisseur(uuid) from public, anon, authenticated;
grant execute on function app_private.get_reglements_fournisseur(uuid) to authenticated;

create function public.get_reglements_fournisseur(p_bon_id uuid)
returns setof jsonb language sql stable security invoker set search_path = ''
as $function$
  select * from app_private.get_reglements_fournisseur(p_bon_id)
$function$;
revoke all on function public.get_reglements_fournisseur(uuid) from public, anon, authenticated;
grant execute on function public.get_reglements_fournisseur(uuid) to authenticated;

create function app_private.get_modifications_bon_fournisseur(p_bon_id uuid)
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if not exists (select 1 from public.commandes_fournisseurs where id = p_bon_id) then
    raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable';
  end if;
  return query
  select jsonb_build_object(
    'id', h.id, 'bon_id', h.bon_id, 'reference', b.reference,
    'table_source', h.table_source, 'operation', h.operation,
    'auteur', concat_ws(' ', e.prenom, e.nom),
    'avant', h.avant, 'apres', h.apres, 'created_at', h.created_at
  )
  from app_private.historique_modifications_bons h
  join public.commandes_fournisseurs b on b.id = h.bon_id
  left join public.employes e on e.id = h.employe_id
  where h.bon_id = p_bon_id or b.bon_principal_id = p_bon_id
  order by h.created_at desc, h.id desc;
end
$function$;
revoke all on function app_private.get_modifications_bon_fournisseur(uuid)
  from public, anon, authenticated;
grant execute on function app_private.get_modifications_bon_fournisseur(uuid) to authenticated;
create function public.get_modifications_bon_fournisseur(p_bon_id uuid)
returns setof jsonb language sql stable security invoker set search_path = ''
as $function$
  select * from app_private.get_modifications_bon_fournisseur(p_bon_id)
$function$;
revoke all on function public.get_modifications_bon_fournisseur(uuid)
  from public, anon, authenticated;
grant execute on function public.get_modifications_bon_fournisseur(uuid) to authenticated;

create or replace function public.marquer_bon_fournisseur_paye(p_commande_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_lignes jsonb;
  v_montant numeric;
  v_principal uuid;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select coalesce(b.bon_principal_id, b.id) into v_principal
  from public.commandes_fournisseurs b where b.id = p_commande_id;
  if not found then raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable'; end if;
  perform 1 from public.commandes_fournisseurs where id = v_principal for update;
  select * into v_bon from public.commandes_fournisseurs where id = p_commande_id for update;
  if v_bon.statut = 'ANNULEE' then
    raise exception using errcode = '55000', message = 'Un bon annulé ne peut pas être marqué payé';
  end if;
  if v_bon.devise = 'USD' and exists (
    select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_commande_id and l.prix_devise is null
  ) then
    raise exception using errcode = '22023', message = 'Prix USD de la ligne indisponible';
  end if;
  select jsonb_agg(jsonb_build_object(
    'ligne_id', l.id, 'quantite', l.qte_commandee,
    'montant', l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)
      - app_private.montant_regle_ligne(l.id)
  ) order by l.id),
    sum(l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)
      - app_private.montant_regle_ligne(l.id))
  into v_lignes, v_montant
  from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id
    and l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)
      > app_private.montant_regle_ligne(l.id);
  if v_montant is not null and v_montant > 0 then
    perform app_private.enregistrer_reglement_fournisseur(
      p_commande_id, gen_random_uuid(), 'PAIEMENT', v_montant,
      'EXTERNE', null, 'NON_RENSEIGNE', v_lignes
    );
  elsif app_private.montant_regle_bon(p_commande_id) < coalesce(v_bon.total_devise, v_bon.total) then
    raise exception using errcode = '55000', message = 'Montants du bon incohérents';
  end if;
end
$function$;

create table app_private.sous_bons_operations (
  id uuid primary key,
  bon_principal_id uuid not null references public.commandes_fournisseurs(id) on delete restrict,
  sous_bon_id uuid not null unique references public.commandes_fournisseurs(id) on delete restrict,
  auteur uuid not null references auth.users(id) on delete restrict,
  lignes jsonb not null,
  created_at timestamptz not null default now()
);
revoke all on app_private.sous_bons_operations from public, anon, authenticated;

create function app_private.creer_sous_bon_fournisseur(
  p_bon_id uuid, p_cle_operation uuid, p_lignes jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_existant app_private.sous_bons_operations%rowtype;
  v_element jsonb;
  v_sous_bon uuid := gen_random_uuid();
  v_reference text := 'CMD-' || to_char(current_date, 'YYMMDD') || '-'
    || upper(substr(replace(v_sous_bon::text, '-', ''), 1, 12));
  v_quantite integer;
  v_prix numeric;
  v_regle numeric;
  v_protege integer;
  v_total_devise numeric := 0;
  v_total_fcfa bigint := 0;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_bon_id is null or p_cle_operation is null
    or jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Sélection de sous-bon invalide';
  end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(p_cle_operation::text, 0));
  select * into v_existant from app_private.sous_bons_operations where id = p_cle_operation;
  if found then
    if v_existant.bon_principal_id is distinct from p_bon_id
      or v_existant.auteur is distinct from auth.uid() or v_existant.lignes is distinct from p_lignes then
      raise exception using errcode = '22023', message = 'Cette clé correspond déjà à un autre transfert';
    end if;
    return (select jsonb_build_object('id', b.id, 'reference', b.reference)
      from public.commandes_fournisseurs b where b.id = v_existant.sous_bon_id);
  end if;

  select * into v_bon from public.commandes_fournisseurs where id = p_bon_id for update;
  if not found then raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable'; end if;
  if v_bon.bon_principal_id is not null or v_bon.payee or v_bon.statut in ('ANNULEE', 'RECUE')
    or v_bon.archive_le is not null or v_bon.supprime_le is not null then
    raise exception using errcode = '55000', message = 'Ce bon ne permet pas de créer un sous-bon';
  end if;
  if v_bon.devise = 'USD' and (v_bon.total_devise is null or exists (
    select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_bon_id and l.prix_devise is null
  )) then
    raise exception using errcode = '22023', message = 'Montants USD du bon indisponibles';
  end if;
  if coalesce(v_bon.total_devise, v_bon.total) is distinct from (
    select coalesce(sum(l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)), 0)
    from public.commandes_fournisseurs_lignes l where l.commande_id = p_bon_id
  ) then
    raise exception using errcode = '55000', message = 'Total du bon différent du total de ses lignes';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    group by i.value ->> 'ligne_id' having count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Ligne de transfert dupliquée';
  end if;
  for v_element in select value from jsonb_array_elements(p_lignes) loop
    if jsonb_typeof(v_element) is distinct from 'object'
      or nullif(v_element ->> 'ligne_id', '') is null
      or coalesce(v_element ->> 'quantite', '') !~ '^[0-9]{1,10}$' then
      raise exception using errcode = '22023', message = 'Ligne de transfert invalide';
    end if;
    v_quantite := (v_element ->> 'quantite')::integer;
    select * into v_ligne from public.commandes_fournisseurs_lignes
    where id = (v_element ->> 'ligne_id')::uuid and commande_id = p_bon_id for update;
    if not found then raise exception using errcode = '22023', message = 'Ligne du bon introuvable'; end if;
    if v_element ? 'photo_url' then
      if jsonb_typeof(v_element -> 'photo_url') is distinct from 'string'
        or nullif(btrim(v_element ->> 'photo_url'), '') is null then
        raise exception using errcode = '22023', message = 'Photo invalide';
      end if;
      perform app_private.verifier_photo_ligne_commande(
        v_element ->> 'photo_url', v_ligne.code
      );
    end if;
    v_prix := coalesce(v_ligne.prix_devise, v_ligne.prix_achat);
    v_regle := app_private.montant_regle_ligne(v_ligne.id);
    v_protege := greatest(v_ligne.qte_recue,
      case when v_regle > 0 and v_prix > 0 then ceil(v_regle / v_prix)::integer else 0 end);
    if v_quantite <= 0 or v_quantite > v_ligne.qte_commandee - v_protege then
      raise exception using errcode = '22023', message = 'La quantité dépasse les unités non payées et non reçues';
    end if;
    v_total_devise := v_total_devise + v_quantite::numeric * v_prix;
    v_total_fcfa := v_total_fcfa + v_quantite::bigint * v_ligne.prix_achat;
  end loop;
  if v_total_fcfa > 2147483647 then
    raise exception using errcode = '22003', message = 'Total du sous-bon trop élevé';
  end if;
  insert into public.commandes_fournisseurs(
    id, reference, fournisseur_id, cree_par, date_prevue, total, devise,
    taux_usd, total_devise, groupe_id, bon_principal_id, reception_gestionnaire_autorisee
  ) values (
    v_sous_bon, v_reference, v_bon.fournisseur_id, public.current_employe_id(),
    v_bon.date_prevue, v_total_fcfa::integer, v_bon.devise, v_bon.taux_usd,
    v_total_devise, v_bon.groupe_id, p_bon_id, v_bon.reception_gestionnaire_autorisee
  );
  for v_element in select value from jsonb_array_elements(p_lignes) loop
    v_quantite := (v_element ->> 'quantite')::integer;
    select * into strict v_ligne from public.commandes_fournisseurs_lignes
    where id = (v_element ->> 'ligne_id')::uuid and commande_id = p_bon_id for update;
    insert into public.commandes_fournisseurs_lignes(
      commande_id, article_id, code, produit, qte_commandee, prix_achat,
      prix_devise, photo_commande_url
    ) values (
      v_sous_bon, v_ligne.article_id, v_ligne.code, v_ligne.produit,
      v_quantite, v_ligne.prix_achat, v_ligne.prix_devise,
      coalesce(v_element ->> 'photo_url', v_ligne.photo_commande_url)
    );
    if v_quantite = v_ligne.qte_commandee then
      delete from public.commandes_fournisseurs_lignes where id = v_ligne.id;
    else
      update public.commandes_fournisseurs_lignes
      set qte_commandee = qte_commandee - v_quantite where id = v_ligne.id;
    end if;
  end loop;
  update public.commandes_fournisseurs b
  set total = (
        select coalesce(sum(l.qte_commandee::bigint * l.prix_achat), 0)::integer
        from public.commandes_fournisseurs_lignes l where l.commande_id = b.id
      ),
      total_devise = (
        select coalesce(sum(l.qte_commandee::numeric * coalesce(l.prix_devise, l.prix_achat)), 0)
        from public.commandes_fournisseurs_lignes l where l.commande_id = b.id
      ), updated_at = clock_timestamp()
  where b.id = p_bon_id;
  insert into app_private.sous_bons_operations(id, bon_principal_id, sous_bon_id, auteur, lignes)
  values (p_cle_operation, p_bon_id, v_sous_bon, auth.uid(), p_lignes);
  perform app_private.recalculer_paiement_bons(p_bon_id);
  return jsonb_build_object('id', v_sous_bon, 'reference', v_reference);
end
$function$;
revoke all on function app_private.creer_sous_bon_fournisseur(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function app_private.creer_sous_bon_fournisseur(uuid, uuid, jsonb) to authenticated;

create function public.creer_sous_bon_fournisseur(p_bon_id uuid, p_cle_operation uuid, p_lignes jsonb)
returns jsonb language sql security invoker set search_path = ''
as $function$
  select app_private.creer_sous_bon_fournisseur(p_bon_id, p_cle_operation, p_lignes)
$function$;
revoke all on function public.creer_sous_bon_fournisseur(uuid, uuid, jsonb) from public, anon, authenticated;
grant execute on function public.creer_sous_bon_fournisseur(uuid, uuid, jsonb) to authenticated;

alter function public.get_bons_fournisseurs_devise() rename to get_bons_avant_sous_bons;
alter function public.get_bons_avant_sous_bons() set schema app_private;
revoke all on function app_private.get_bons_avant_sous_bons() from public, anon, authenticated;

create function app_private.get_bons_avec_paiements()
returns setof jsonb language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  return query
  select precedent.valeur || jsonb_build_object(
    'bon_principal_id', b.bon_principal_id,
    'paye_localement', app_private.bon_paye_localement(b.id),
    'reference_bon_principal', principal.reference,
    'simulation_id', case when public.current_employe_role() = 'PROPRIETAIRE'
      then coalesce(b.simulation_id, principal.simulation_id) end,
    'issue_de_simulation', coalesce(b.simulation_id, principal.simulation_id) is not null,
    'simulation_numero', s.numero,
    'montant_regle', case when public.current_employe_role() = 'PROPRIETAIRE'
      then montants.regle end,
    'montant_du', case when public.current_employe_role() = 'PROPRIETAIRE'
      then montants.du end,
    'reste_a_payer', case when public.current_employe_role() = 'PROPRIETAIRE'
      and montants.du is not null then greatest(montants.du - montants.regle, 0) end,
    'statut_paiement', case when public.current_employe_role() <> 'PROPRIETAIRE' then null
      when montants.du is null then 'INCONNU'
      when montants.du > 0 and montants.regle >= montants.du then 'PAYE'
      when montants.regle > 0 then 'PARTIEL'
      else 'NON_PAYE' end
  )
  from app_private.get_bons_avant_sous_bons() with ordinality as precedent(valeur, rang)
  join public.commandes_fournisseurs b on b.id = (precedent.valeur ->> 'id')::uuid
  left join public.commandes_fournisseurs principal on principal.id = b.bon_principal_id
  left join public.simulations_objectif s on s.id = coalesce(b.simulation_id, principal.simulation_id)
  cross join lateral (
    select case when b.bon_principal_id is null
      then (select case when bool_or(famille.devise = 'USD' and famille.total_devise is null)
        then null else sum(case when famille.devise = 'USD' then famille.total_devise
          else coalesce(famille.total_devise, famille.total) end) end
        from public.commandes_fournisseurs famille
        where (famille.id = b.id or famille.bon_principal_id = b.id) and famille.statut <> 'ANNULEE')
      else case when b.devise = 'USD' then b.total_devise else coalesce(b.total_devise, b.total) end
      end as du,
      case when b.bon_principal_id is null
      then (select sum(app_private.montant_regle_bon(famille.id))
        from public.commandes_fournisseurs famille
        where (famille.id = b.id or famille.bon_principal_id = b.id) and famille.statut <> 'ANNULEE')
      else app_private.montant_regle_bon(b.id) end as regle
  ) montants
  order by precedent.rang;
end
$function$;
revoke all on function app_private.get_bons_avec_paiements() from public, anon, authenticated;
grant execute on function app_private.get_bons_avec_paiements() to authenticated;

create function public.get_bons_fournisseurs_devise()
returns setof jsonb language sql stable security invoker set search_path = ''
as $function$
  select * from app_private.get_bons_avec_paiements()
$function$;
revoke all on function public.get_bons_fournisseurs_devise() from public, anon, authenticated;
grant execute on function public.get_bons_fournisseurs_devise() to authenticated;

create function app_private.renseigner_taux_bon_fournisseur(p_bon_id uuid, p_taux numeric)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_principal uuid;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_taux is null or p_taux <= 0 or scale(p_taux) > 6 or p_taux > 1000000000000 then
    raise exception using errcode = '22023', message = 'Taux USD invalide';
  end if;
  select coalesce(b.bon_principal_id, b.id) into v_principal
  from public.commandes_fournisseurs b where b.id = p_bon_id;
  if not found then raise exception using errcode = 'P0002', message = 'Bon fournisseur introuvable'; end if;
  perform 1 from public.commandes_fournisseurs where id = v_principal for update;
  select * into v_bon from public.commandes_fournisseurs where id = p_bon_id for update;
  if v_bon.devise <> 'USD' or v_bon.statut = 'ANNULEE' or v_bon.supprime_le is not null then
    raise exception using errcode = '55000', message = 'Ce bon ne permet pas de renseigner un taux USD';
  end if;
  if v_bon.taux_usd is not null then
    if v_bon.taux_usd = p_taux then return; end if;
    raise exception using errcode = '55000', message = 'Le taux USD de ce bon est déjà renseigné';
  end if;
  update public.commandes_fournisseurs set taux_usd = p_taux, updated_at = clock_timestamp()
  where id = p_bon_id;
end
$function$;
revoke all on function app_private.renseigner_taux_bon_fournisseur(uuid, numeric)
  from public, anon, authenticated;
grant execute on function app_private.renseigner_taux_bon_fournisseur(uuid, numeric)
  to authenticated;
create function public.renseigner_taux_bon_fournisseur(p_bon_id uuid, p_taux numeric)
returns void language sql security invoker set search_path = ''
as $function$
  select app_private.renseigner_taux_bon_fournisseur(p_bon_id, p_taux)
$function$;
revoke all on function public.renseigner_taux_bon_fournisseur(uuid, numeric)
  from public, anon, authenticated;
grant execute on function public.renseigner_taux_bon_fournisseur(uuid, numeric)
  to authenticated;

create or replace function public.get_lignes_bon_fournisseur_devise(p_commande_id uuid)
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(base) || jsonb_build_object(
    'prix_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then case when b.devise = 'USD' then l.prix_devise
        else coalesce(l.prix_devise, l.prix_achat) end end,
    'montant_regle', case when public.current_employe_role() = 'PROPRIETAIRE'
      then app_private.montant_regle_ligne(l.id) end,
    'photo_commande_url', l.photo_commande_url
  )
  from public.get_lignes_commande_fournisseur(p_commande_id) base
  join public.commandes_fournisseurs_lignes l on l.id = base.id
  join public.commandes_fournisseurs b on b.id = l.commande_id
  order by l.produit, l.id
$function$;

create or replace function public.modifier_bon_fournisseur(
  p_commande_id uuid, p_version timestamptz, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_principal public.commandes_fournisseurs%rowtype;
  v_bon public.commandes_fournisseurs%rowtype;
  v_simulation public.simulations_objectif%rowtype;
  v_codes_anciens text[];
  v_cout bigint;
  v_revenu numeric;
  v_quantite numeric;
  v_cible numeric;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select * into v_bon from public.commandes_fournisseurs where id = p_commande_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  select * into v_principal from public.commandes_fournisseurs
  where id = coalesce(v_bon.bon_principal_id, v_bon.id) for update;
  select * into v_bon from public.commandes_fournisseurs where id = p_commande_id for update;
  if v_principal.payee then
    raise exception using errcode = '55000', message = 'La commande est entièrement payée et verrouillée';
  end if;
  if v_bon.statut = 'RECUE' then
    raise exception using errcode = '55000', message = 'Un bon entièrement reçu ne peut plus être modifié';
  end if;
  if v_principal.simulation_id is not null then
    select * into v_simulation from public.simulations_objectif
    where id = v_principal.simulation_id for update;
    if not found or v_simulation.annulee_le is not null then
      raise exception using errcode = '55000', message = 'Simulation associée indisponible';
    end if;
    if v_bon.bon_principal_id is not null and jsonb_typeof(p_lignes) = 'array'
      and exists (
        select 1 from jsonb_array_elements(p_lignes) i(value)
        where not exists (
          select 1 from public.simulations_objectif_lignes sl
          where sl.simulation_id = v_simulation.id and sl.code = btrim(i.value ->> 'code')
        )
      ) then
      raise exception using errcode = '22023',
        message = 'Ajoutez les nouveaux articles de simulation au bon principal';
    end if;
  end if;
  select array_agg(distinct code) into v_codes_anciens
  from public.commandes_fournisseurs_lignes where commande_id = p_commande_id;
  perform app_private.modifier_bon_fournisseur_avant_verrouillage_reception(
    p_commande_id, p_version, p_lignes
  );
  if v_principal.simulation_id is not null then
    perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
    delete from public.simulations_objectif_lignes sl
    where sl.simulation_id = v_simulation.id
      and sl.code = any(coalesce(v_codes_anciens, array[]::text[]))
      and not exists (
        select 1 from public.commandes_fournisseurs_lignes bl
        join public.commandes_fournisseurs b on b.id = bl.commande_id
        where (b.id = v_principal.id or b.bon_principal_id = v_principal.id)
          and b.statut <> 'ANNULEE' and bl.code = sl.code
      );
    if exists (
      select 1 from public.simulations_objectif_lignes sl
      join (
        select bl.code, sum(bl.qte_commandee::bigint) as quantite
        from public.commandes_fournisseurs_lignes bl
        join public.commandes_fournisseurs b on b.id = bl.commande_id
        where (b.id = v_principal.id or b.bon_principal_id = v_principal.id)
          and b.statut <> 'ANNULEE'
        group by bl.code
      ) famille on famille.code = sl.code
      where sl.simulation_id = v_simulation.id
        and (sl.code = any(coalesce(v_codes_anciens, array[]::text[]))
          or exists (select 1 from jsonb_array_elements(p_lignes) i(value)
            where btrim(i.value ->> 'code') = sl.code))
        and sl.stock::bigint + famille.quantite > 2147483647
    ) then
      raise exception using errcode = '22003', message = 'Quantité à vendre trop élevée';
    end if;
    update public.simulations_objectif_lignes sl set
      a_commander = famille.quantite::integer,
      quantite = (sl.stock::bigint + famille.quantite)::integer,
      part_cible = (sl.stock::bigint + famille.quantite) * sl.prix_vente,
      par_semaine = (sl.stock::numeric + famille.quantite) * 7
        / (v_simulation.fin - v_simulation.debut + 1),
      cout_total = sl.prix_achat::bigint * (sl.stock::bigint + famille.quantite),
      revenu_prevu = sl.prix_vente::bigint * (sl.stock::bigint + famille.quantite)
    from (
      select bl.code, sum(bl.qte_commandee::bigint) as quantite
      from public.commandes_fournisseurs_lignes bl
      join public.commandes_fournisseurs b on b.id = bl.commande_id
      where (b.id = v_principal.id or b.bon_principal_id = v_principal.id)
        and b.statut <> 'ANNULEE'
      group by bl.code
    ) famille
    where sl.simulation_id = v_simulation.id and sl.code = famille.code
      and (sl.code = any(coalesce(v_codes_anciens, array[]::text[]))
        or exists (select 1 from jsonb_array_elements(p_lignes) i(value)
          where btrim(i.value ->> 'code') = sl.code));
    select sum(cout_total), sum(revenu_prevu), sum(quantite), sum(part_cible)
    into v_cout, v_revenu, v_quantite, v_cible
    from public.simulations_objectif_lignes where simulation_id = v_simulation.id;
    if v_cible is null or v_cible <= 0 or v_cible > 2147483647
      or v_revenu > 2147483647 or v_quantite > 2147483647 then
      raise exception using errcode = '22003', message = 'Objectif ou quantité de simulation invalide';
    end if;
    update public.simulations_objectif set montant_cible = v_cible::integer,
      cout_achat_total = v_cout, revenu_prevu_total = v_revenu::bigint,
      quantite_totale = v_quantite::integer
    where id = v_simulation.id;
    if v_simulation.objectif_id is not null then
      update public.objectifs_ca set montant_cible = v_cible::integer
      where id = v_simulation.objectif_id;
    end if;
    perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
  end if;
  perform app_private.recalculer_paiement_bons(v_principal.id);
end
$function$;

create or replace function app_private.modifier_formulaire_simulation(
  p_simulation_id uuid, p_version text, p_bon_id uuid, p_bon_version timestamptz,
  p_montant_cible integer, p_debut date, p_fin date, p_frequence text,
  p_suivre boolean, p_criteres jsonb, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
  v_bon public.commandes_fournisseurs%rowtype;
  v_fournisseur public.fournisseurs%rowtype;
  v_article public.articles%rowtype;
  v_item jsonb;
  v_code text;
  v_part integer;
  v_quantite integer;
  v_stock integer;
  v_commander integer;
  v_sous integer;
  v_protege bigint;
  v_restant bigint;
  v_a_garder bigint;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_prix_bon numeric;
  v_prix_vente integer;
  v_index_ligne integer;
  v_total_parts bigint := 0;
  v_lignes_bon jsonb := '[]'::jsonb;
  v_fournisseur_id uuid;
  v_devise text;
  v_min numeric;
  v_max numeric;
  v_nombre integer;
  v_objectif_id uuid;
  v_synchro text := pg_catalog.current_setting('app_private.synchro_bon_simulation', true);
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_montant_cible is null or p_montant_cible <= 0 or p_debut is null
    or p_fin is null or p_fin < p_debut
    or p_frequence not in ('QUOTIDIENNE', 'HEBDOMADAIRE') or p_frequence is null
    or p_suivre is null or jsonb_typeof(p_criteres) is distinct from 'object'
    or jsonb_typeof(p_lignes) is distinct from 'array' or jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Formulaire de simulation invalide';
  end if;
  if exists (
    select 1 from jsonb_array_elements(p_lignes) i(value)
    group by nullif(btrim(i.value ->> 'code'), '')
    having nullif(btrim(i.value ->> 'code'), '') is null or count(*) > 1
  ) then
    raise exception using errcode = '22023', message = 'Code-barres invalide ou dupliqué';
  end if;
  if (p_criteres ->> 'prix_min' is not null and p_criteres ->> 'prix_min' !~ '^[0-9]+(\.[0-9]{1,6})?$')
    or (p_criteres ->> 'prix_max' is not null and p_criteres ->> 'prix_max' !~ '^[0-9]+(\.[0-9]{1,6})?$')
    or (p_criteres ->> 'nombre' is not null and p_criteres ->> 'nombre' !~ '^[0-9]+$') then
    raise exception using errcode = '22023', message = 'Filtres de simulation invalides';
  end if;
  v_fournisseur_id := nullif(p_criteres ->> 'fournisseur_id', '')::uuid;
  v_min := (p_criteres ->> 'prix_min')::numeric;
  v_max := (p_criteres ->> 'prix_max')::numeric;
  v_nombre := (p_criteres ->> 'nombre')::integer;
  if (v_min is not null and v_max is not null and v_min > v_max)
    or (v_nombre is not null and (v_nombre <= 0 or v_nombre <> jsonb_array_length(p_lignes)))
    or (v_fournisseur_id is null and (v_min is not null or v_max is not null)) then
    raise exception using errcode = '22023', message = 'Filtres de simulation invalides';
  end if;
  if v_fournisseur_id is not null then
    select * into v_fournisseur from public.fournisseurs
    where id = v_fournisseur_id and actif is true for share;
    if not found then
      raise exception using errcode = '22023', message = 'Fournisseur indisponible';
    end if;
    v_devise := case v_fournisseur.localisation when 'CAMEROUN' then 'FCFA'
      when 'ETRANGER' then 'USD' end;
    if (v_min is not null or v_max is not null)
      and (v_devise is null or p_criteres ->> 'devise' is distinct from v_devise) then
      raise exception using errcode = '22023', message = 'Devise du fournisseur indisponible ou modifiée';
    end if;
    if v_devise = 'FCFA' and (v_min <> trunc(v_min) or v_max <> trunc(v_max)) then
      raise exception using errcode = '22023', message = 'Les prix FCFA doivent être entiers';
    end if;
  end if;

  if p_bon_id is not null then
    select * into v_bon from public.commandes_fournisseurs
    where id = p_bon_id for update;
    if not found or v_bon.simulation_id is distinct from p_simulation_id
      or v_bon.statut = 'ANNULEE' or v_bon.updated_at is distinct from p_bon_version then
      raise exception using errcode = '55000', message = 'Le bon a changé. Actualisez la simulation';
    end if;
  end if;
  select * into v_simulation from public.simulations_objectif
  where id = p_simulation_id and xmin::text = p_version for update;
  if not found then
    raise exception using errcode = '55000', message = 'La simulation a changé. Actualisez-la';
  end if;
  if v_simulation.annulee_le is not null
    or v_simulation.bon_commande_cree is distinct from (p_bon_id is not null)
    or (p_bon_id is not null and v_bon.payee)
    or (p_bon_id is null and exists (select 1 from public.commandes_fournisseurs
      where simulation_id = p_simulation_id and statut <> 'ANNULEE')) then
    raise exception using errcode = '55000', message = 'Simulation verrouillée ou bon associé modifié';
  end if;
  if p_bon_id is not null then
    v_fournisseur_id := coalesce(v_fournisseur_id, v_bon.fournisseur_id);
    if v_fournisseur_id is distinct from v_bon.fournisseur_id
      and (v_bon.statut = 'RECUE' or app_private.montant_regle_bon(p_bon_id) > 0
        or exists (select 1 from public.commandes_fournisseurs b where b.bon_principal_id = p_bon_id)
        or exists (select 1 from public.commandes_fournisseurs_lignes
          where commande_id = p_bon_id and qte_recue > 0)) then
      raise exception using errcode = '22023',
        message = 'Impossible de changer de fournisseur après une réception';
    end if;
    select * into v_fournisseur from public.fournisseurs
    where id = v_fournisseur_id and actif is true for share;
    if not found then
      raise exception using errcode = '22023', message = 'Fournisseur du bon indisponible';
    end if;
    v_devise := case v_fournisseur.localisation
      when 'CAMEROUN' then 'FCFA' when 'ETRANGER' then 'USD' end;
    if v_devise is null then
      raise exception using errcode = '22023', message = 'Devise du fournisseur indisponible';
    end if;
    if exists (
      select 1 from public.commandes_fournisseurs_lignes l
      join public.commandes_fournisseurs b on b.id = l.commande_id
      where b.bon_principal_id = p_bon_id and b.statut <> 'ANNULEE'
        and not exists (select 1 from jsonb_array_elements(p_lignes) i(value)
          where btrim(i.value ->> 'code') = l.code)
    ) then
      raise exception using errcode = '22023',
        message = 'Un article transféré dans un sous-bon ne peut pas être retiré de la simulation';
    end if;
  end if;

  perform 1 from public.articles a
  join jsonb_array_elements(p_lignes) i(value) on a.code = btrim(i.value ->> 'code')
  order by a.id for share of a;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', 'on', true);
  for v_item in select value from jsonb_array_elements(p_lignes) loop
    v_code := btrim(v_item ->> 'code');
    if coalesce(v_item ->> 'part_cible', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'stock', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_achat', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'prix_vente', '') !~ '^[0-9]+$'
      or coalesce(v_item ->> 'a_commander', '') !~ '^[0-9]+$' then
      raise exception using errcode = '22023', message = 'Ligne de simulation invalide';
    end if;
    select * into v_article from public.articles where code = v_code and actif is true;
    if not found or v_article.prix_vente <= 0
      or ((p_criteres ->> 'fournisseur_id') is not null
        and v_article.fournisseur_id::text is distinct from p_criteres ->> 'fournisseur_id')
      or (v_min is not null and case p_criteres ->> 'devise'
        when 'USD' then v_article.prix_achat_usd when 'FCFA' then v_article.prix_achat::numeric end is null)
      or (v_max is not null and case p_criteres ->> 'devise'
        when 'USD' then v_article.prix_achat_usd when 'FCFA' then v_article.prix_achat::numeric end is null)
      or (v_min is not null and case p_criteres ->> 'devise'
        when 'USD' then v_article.prix_achat_usd when 'FCFA' then v_article.prix_achat::numeric end < v_min)
      or (v_max is not null and case p_criteres ->> 'devise'
        when 'USD' then v_article.prix_achat_usd when 'FCFA' then v_article.prix_achat::numeric end > v_max)
      or (p_bon_id is null and (
        (v_item ->> 'prix_achat')::integer is distinct from v_article.prix_achat
        or (v_item ->> 'prix_vente')::integer is distinct from v_article.prix_vente
        or (v_item ->> 'prix_achat_usd_snapshot')::numeric is distinct from v_article.prix_achat_usd
      )) then
      raise exception using errcode = '55000',
        message = 'Article, prix ou fournisseur modifié ; actualisez le catalogue';
    end if;
    select coalesce((
      select sl.stock from public.commandes_fournisseurs_lignes bl
      join public.simulations_objectif_lignes sl on sl.simulation_id = p_simulation_id and sl.code = bl.code
      where (bl.commande_id = p_bon_id or exists (
        select 1 from public.commandes_fournisseurs b
        where b.id = bl.commande_id and b.bon_principal_id = p_bon_id
          and b.statut <> 'ANNULEE'))
        and bl.code = v_code and bl.qte_recue > 0
      limit 1
    ), v_article.quantite) into v_stock;
    if (v_item ->> 'stock')::integer is distinct from v_stock then
      raise exception using errcode = '55000', message = 'Stock modifié ; actualisez la simulation';
    end if;
    v_part := (v_item ->> 'part_cible')::integer;
    v_prix_vente := (v_item ->> 'prix_vente')::integer;
    if v_prix_vente <= 0 then
      raise exception using errcode = '22023', message = 'Prix de vente invalide';
    end if;
    v_total_parts := v_total_parts + v_part;
    v_quantite := ceil(v_part::numeric / v_prix_vente)::integer;
    v_commander := greatest(0, v_quantite - v_stock);
    if (v_item ->> 'a_commander')::integer is distinct from v_commander then
      raise exception using errcode = '22023', message = 'Quantité à commander invalide';
    end if;
    if p_bon_id is not null then
      select coalesce(sum(bl.qte_commandee), 0)::integer into v_sous
      from public.commandes_fournisseurs_lignes bl
      join public.commandes_fournisseurs b on b.id = bl.commande_id
      where b.bon_principal_id = p_bon_id and b.statut <> 'ANNULEE' and bl.code = v_code;
      if v_sous > v_commander or (v_sous > 0 and v_article.fournisseur_id is distinct from v_fournisseur_id) then
        raise exception using errcode = '22023',
          message = 'La quantité ne peut pas être inférieure à celle des sous-bons';
      end if;
      if v_sous > 0 then
        if v_devise = 'USD'
          and coalesce(v_item ->> 'prix_achat_usd_snapshot', '') !~ '^[0-9]+(\.[0-9]{1,6})?$' then
          raise exception using errcode = '22023', message = 'Prix USD manquant pour le bon';
        end if;
        v_prix_bon := case when v_devise = 'USD'
          then (v_item ->> 'prix_achat_usd_snapshot')::numeric
          else (v_item ->> 'prix_achat')::numeric end;
        if exists (
          select 1 from public.commandes_fournisseurs_lignes bl
          join public.commandes_fournisseurs b on b.id = bl.commande_id
          where b.bon_principal_id = p_bon_id and b.statut <> 'ANNULEE' and bl.code = v_code
            and v_prix_bon is distinct from
              case when v_devise = 'USD' then bl.prix_devise
                else coalesce(bl.prix_devise, bl.prix_achat) end
        ) then
          raise exception using errcode = '22023',
            message = 'Le prix doit rester identique dans tous les bons de cet article';
        end if;
      end if;
    end if;
    if p_bon_id is not null and v_article.fournisseur_id = v_fournisseur_id
      and v_commander - v_sous > 0 then
      if v_devise = 'USD' and (
        coalesce(v_item ->> 'prix_achat_usd_snapshot', '') !~ '^[0-9]+(\.[0-9]{1,6})?$'
      ) then
        raise exception using errcode = '22023', message = 'Prix USD manquant pour le bon';
      end if;
      v_prix_bon := case when v_devise = 'USD'
        then (v_item ->> 'prix_achat_usd_snapshot')::numeric
        else (v_item ->> 'prix_achat')::numeric end;
      select coalesce(sum(greatest(bl.qte_recue,
        case when app_private.montant_regle_ligne(bl.id) > 0 and v_prix_bon > 0
          then ceil(app_private.montant_regle_ligne(bl.id) / v_prix_bon)::integer
          else 0 end)), 0) into v_protege
      from public.commandes_fournisseurs_lignes bl
      where bl.commande_id = p_bon_id and bl.code = v_code;
      v_restant := v_commander::bigint - v_sous - v_protege;
      if v_restant < 0 then
        raise exception using errcode = '22023',
          message = 'La quantité est inférieure aux unités déjà payées ou réceptionnées';
      end if;
      v_index_ligne := null;
      for v_ligne in select * from public.commandes_fournisseurs_lignes
        where commande_id = p_bon_id and code = v_code order by id for update loop
        v_a_garder := greatest(v_ligne.qte_recue,
          case when app_private.montant_regle_ligne(v_ligne.id) > 0 and v_prix_bon > 0
            then ceil(app_private.montant_regle_ligne(v_ligne.id) / v_prix_bon)::integer
            else 0 end);
        v_protege := least(v_restant, v_ligne.qte_commandee::bigint - v_a_garder);
        v_a_garder := v_a_garder + v_protege;
        v_restant := v_restant - v_protege;
        if v_a_garder > 0 then
          v_index_ligne := jsonb_array_length(v_lignes_bon);
          v_lignes_bon := v_lignes_bon || jsonb_build_array(jsonb_build_object(
            'id', v_ligne.id, 'code', v_code, 'quantite', v_a_garder, 'prix_devise', v_prix_bon
          ));
        end if;
      end loop;
      if v_restant > 0 then
        if v_index_ligne is null then
          v_lignes_bon := v_lignes_bon || jsonb_build_array(jsonb_build_object(
            'nouvelle_ligne', true, 'code', v_code, 'quantite', v_restant, 'prix_devise', v_prix_bon
          ));
        else
          v_lignes_bon := jsonb_set(v_lignes_bon, array[v_index_ligne::text, 'quantite'],
            to_jsonb((v_lignes_bon -> v_index_ligne ->> 'quantite')::bigint + v_restant));
        end if;
      end if;
    end if;
  end loop;
  if v_total_parts <> p_montant_cible then
    raise exception using errcode = '22023', message = 'Les parts ne correspondent pas à l’objectif';
  end if;
  delete from public.simulations_objectif_lignes where simulation_id = p_simulation_id;
  insert into public.simulations_objectif_lignes(
    simulation_id, article_id, code, produit, image_url, prix_achat, prix_vente, stock,
    part_cible, quantite, par_semaine, a_commander, cout_total, revenu_prevu,
    fournisseur_id_snapshot, fournisseur_nom_snapshot, devise_achat_snapshot,
    prix_achat_usd_snapshot, taux_usd_snapshot
  )
  select p_simulation_id, a.id, a.code, a.nom, a.image_url,
    (i.value ->> 'prix_achat')::integer, (i.value ->> 'prix_vente')::integer,
    (i.value ->> 'stock')::integer, (i.value ->> 'part_cible')::integer,
    ceil((i.value ->> 'part_cible')::numeric / (i.value ->> 'prix_vente')::integer)::integer,
    ceil((i.value ->> 'part_cible')::numeric / (i.value ->> 'prix_vente')::integer) * 7 / (p_fin - p_debut + 1),
    (i.value ->> 'a_commander')::integer,
    (i.value ->> 'prix_achat')::bigint * (i.value ->> 'a_commander')::bigint,
    (i.value ->> 'prix_vente')::bigint * ceil((i.value ->> 'part_cible')::numeric / (i.value ->> 'prix_vente')::integer)::bigint,
    a.fournisseur_id, f.nom,
    case f.localisation when 'CAMEROUN' then 'FCFA' when 'ETRANGER' then 'USD' end,
    nullif(i.value ->> 'prix_achat_usd_snapshot', '')::numeric,
    nullif(i.value ->> 'taux_usd_snapshot', '')::numeric
  from jsonb_array_elements(p_lignes) i(value)
  join public.articles a on a.code = btrim(i.value ->> 'code')
  left join public.fournisseurs f on f.id = a.fournisseur_id;
  update public.simulations_objectif s set
    montant_cible = p_montant_cible, debut = p_debut, fin = p_fin, fin_initiale = p_fin,
    criteres_selection = p_criteres || jsonb_build_object('frequence', p_frequence, 'suivre', p_suivre),
    cout_achat_total = t.cout, revenu_prevu_total = t.revenu, quantite_totale = t.quantite
  from (select sum(cout_total)::bigint as cout, sum(revenu_prevu)::bigint as revenu,
    sum(quantite)::integer as quantite from public.simulations_objectif_lignes
    where simulation_id = p_simulation_id) t where s.id = p_simulation_id;
  v_objectif_id := v_simulation.objectif_id;
  if v_objectif_id is null then
    insert into public.objectifs_ca(
      cree_par, montant_cible, debut, fin, frequence_notification, suivre
    ) values (
      public.current_employe_id(), p_montant_cible, p_debut, p_fin, p_frequence, p_suivre
    ) returning id into v_objectif_id;
    update public.simulations_objectif set objectif_id = v_objectif_id
    where id = p_simulation_id;
  else
    update public.objectifs_ca set montant_cible = p_montant_cible, debut = p_debut,
      fin = p_fin, frequence_notification = p_frequence, suivre = p_suivre
    where id = v_objectif_id;
  end if;

  if p_bon_id is not null then
    if v_fournisseur_id is distinct from v_bon.fournisseur_id then
      delete from public.commandes_fournisseurs_lignes where commande_id = p_bon_id;
      update public.commandes_fournisseurs set fournisseur_id = v_fournisseur_id,
        devise = v_devise, taux_usd = null where id = p_bon_id;
    end if;
    if jsonb_array_length(v_lignes_bon) = 0 then
      delete from public.commandes_fournisseurs_lignes where commande_id = p_bon_id;
      update public.commandes_fournisseurs set total = 0, total_devise = 0,
        updated_at = clock_timestamp() where id = p_bon_id;
    elsif exists (
      select 1 from public.commandes_fournisseurs_lignes l where l.commande_id = p_bon_id
        and not exists (
          select 1 from jsonb_array_elements(v_lignes_bon) i(value)
          where i.value ->> 'id' = l.id::text
            and (i.value ->> 'quantite')::integer = l.qte_commandee
            and (i.value ->> 'prix_devise')::numeric =
              case when v_devise = 'USD' then l.prix_devise else coalesce(l.prix_devise, l.prix_achat) end
        )
    ) or exists (
      select 1 from jsonb_array_elements(v_lignes_bon) i(value)
      where nullif(i.value ->> 'id', '') is null
        or not exists (select 1 from public.commandes_fournisseurs_lignes l
          where l.id::text = i.value ->> 'id' and l.commande_id = p_bon_id)
    ) then
      select updated_at into p_bon_version from public.commandes_fournisseurs where id = p_bon_id;
      perform app_private.modifier_bon_fournisseur_sans_recalcul(
        p_bon_id, p_bon_version, v_lignes_bon
      );
    end if;
    update public.simulations_objectif_lignes sl
    set a_commander = (i.value ->> 'a_commander')::integer
    from jsonb_array_elements(p_lignes) i(value)
    where sl.simulation_id = p_simulation_id and sl.code = btrim(i.value ->> 'code');
    update public.simulations_objectif s set
      cout_achat_total = t.cout, revenu_prevu_total = t.revenu,
      quantite_totale = t.quantite
    from (select sum(cout_total)::bigint as cout, sum(revenu_prevu)::bigint as revenu,
      sum(quantite)::integer as quantite from public.simulations_objectif_lignes
      where simulation_id = p_simulation_id) t where s.id = p_simulation_id;
    perform app_private.recalculer_paiement_bons(p_bon_id);
  end if;
  perform pg_catalog.set_config('app_private.synchro_bon_simulation', coalesce(v_synchro, ''), true);
end
$function$;

create or replace function app_private.modifier_formulaire_controle(
  p_simulation_id uuid, p_version text, p_bon_id uuid, p_bon_version timestamptz,
  p_montant_cible integer, p_debut date, p_fin date, p_frequence text,
  p_suivre boolean, p_criteres jsonb, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  perform app_private.modifier_formulaire_simulation(
    p_simulation_id, p_version, p_bon_id, p_bon_version, p_montant_cible,
    p_debut, p_fin, p_frequence, p_suivre, p_criteres, p_lignes
  );
end
$function$;

create or replace function public.get_simulation_edition(p_simulation_id uuid)
returns jsonb language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_result jsonb;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  select jsonb_build_object(
    'simulation', to_jsonb(s), 'version', s.xmin::text,
    'frequence', coalesce(s.criteres_selection ->> 'frequence', o.frequence_notification),
    'suivre', coalesce((s.criteres_selection ->> 'suivre')::boolean, o.suivre),
    'bon_id', b.id, 'bon_version', b.updated_at, 'bon_fournisseur_id', b.fournisseur_id,
    'bon_payee', b.payee, 'bon_verrouillage_anticipe', b.verrouillage_anticipe,
    'stocks_recus', coalesce((
      select jsonb_object_agg(sl.code, sl.stock)
      from public.simulations_objectif_lignes sl
      where sl.simulation_id = s.id and exists (
        select 1 from public.commandes_fournisseurs_lignes l
        join public.commandes_fournisseurs famille on famille.id = l.commande_id
        where (famille.id = b.id or famille.bon_principal_id = b.id)
          and famille.statut <> 'ANNULEE' and l.code = sl.code and l.qte_recue > 0
      )
    ), '{}'::jsonb)
  ) into v_result
  from public.simulations_objectif s
  left join public.objectifs_ca o on o.id = s.objectif_id
  left join public.commandes_fournisseurs b on b.simulation_id = s.id and b.statut <> 'ANNULEE'
  where s.id = p_simulation_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Simulation introuvable';
  end if;
  return v_result;
end
$function$;

create or replace function app_private.propager_groupe_simulation()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_precedent text := pg_catalog.current_setting('app_private.changement_groupe_famille', true);
begin
  for v_bon in select * from public.commandes_fournisseurs b
    where b.simulation_id = new.id and b.statut <> 'ANNULEE'
    order by b.id for update loop
    if v_bon.payee then
      raise exception using errcode = '55000',
        message = 'La simulation est verrouillée car tous ses bons sont payés';
    end if;
  end loop;
  perform pg_catalog.set_config('app_private.changement_groupe_famille', 'on', true);
  update public.commandes_fournisseurs b
  set groupe_id = new.groupe_id
  where b.simulation_id = new.id and b.statut <> 'ANNULEE'
    and b.groupe_id is distinct from new.groupe_id;
  update public.commandes_fournisseurs b
  set groupe_id = new.groupe_id
  where b.bon_principal_id in (
    select p.id from public.commandes_fournisseurs p
    where p.simulation_id = new.id and p.statut <> 'ANNULEE'
  ) and b.groupe_id is distinct from new.groupe_id;
  perform pg_catalog.set_config('app_private.changement_groupe_famille', coalesce(v_precedent, ''), true);
  return null;
end
$function$;

create function public.definir_groupe_simulation_versionne(
  p_simulation_id uuid, p_groupe_id uuid, p_version text,
  p_bon_id uuid, p_bon_version timestamptz
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_simulation public.simulations_objectif%rowtype;
  v_bon public.commandes_fournisseurs%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_bon_id is not null then
    select * into v_bon from public.commandes_fournisseurs where id = p_bon_id for update;
    if not found or v_bon.simulation_id is distinct from p_simulation_id
      or v_bon.statut = 'ANNULEE' or v_bon.updated_at is distinct from p_bon_version then
      raise exception using errcode = '55000', message = 'Le bon a changé. Actualisez la simulation';
    end if;
  end if;
  select s.* into v_simulation from public.simulations_objectif s
  where s.id = p_simulation_id and s.xmin::text = p_version for update;
  if not found then
    raise exception using errcode = '55000', message = 'La simulation a changé. Actualisez-la';
  end if;
  if v_simulation.bon_commande_cree is distinct from (p_bon_id is not null)
    or (p_bon_id is not null and v_bon.payee)
    or (p_bon_id is null and exists (select 1 from public.commandes_fournisseurs
      where simulation_id = p_simulation_id and statut <> 'ANNULEE')) then
    raise exception using errcode = '55000', message = 'Simulation verrouillée ou bon associé modifié';
  end if;
  perform public.definir_groupe_simulation(p_simulation_id, p_groupe_id);
  return jsonb_build_object(
    'version', (select xmin::text from public.simulations_objectif where id = p_simulation_id),
    'bon_version', (select updated_at from public.commandes_fournisseurs where id = p_bon_id)
  );
end
$function$;
revoke all on function public.definir_groupe_simulation_versionne(uuid, uuid, text, uuid, timestamptz)
  from public, anon, authenticated;
grant execute on function public.definir_groupe_simulation_versionne(uuid, uuid, text, uuid, timestamptz)
  to authenticated;

create or replace function public.verifier_acces_reception_fournisseur(p_commande_id uuid)
returns boolean language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_commande public.commandes_fournisseurs%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs c where c.id = p_commande_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  return app_private.bon_paye_localement(p_commande_id)
    and (v_role = 'PROPRIETAIRE'
      or (v_role = 'GESTIONNAIRE' and v_commande.reception_gestionnaire_autorisee is true));
end
$function$;

create or replace function app_private.proteger_reception_gestionnaire()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_autorise boolean;
  v_commande uuid;
begin
  if public.current_employe_role() is distinct from 'GESTIONNAIRE' then
    return new;
  end if;
  if tg_table_name = 'commandes_fournisseurs' then
    v_commande := new.id;
  else
    v_commande := new.commande_id;
  end if;
  select c.reception_gestionnaire_autorisee into v_autorise
  from public.commandes_fournisseurs c where c.id = v_commande for update;
  if app_private.bon_paye_localement(v_commande) is distinct from true then
    raise exception using errcode = '42501', message = 'Le bon doit être payé avant sa réception';
  end if;
  if v_autorise is distinct from true then
    raise exception using errcode = '42501',
      message = 'Réception non autorisée par le propriétaire';
  end if;
  return new;
end
$function$;

create or replace function public.receptionner_commande_fournisseur_ligne(
  p_commande_id uuid, p_code text, p_ligne_id uuid default null
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ligne public.commandes_fournisseurs_lignes%rowtype;
  v_candidates integer;
  v_stock integer;
begin
  if auth.uid() is null or v_employe_id is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs c
  where c.id = p_commande_id for update;
  if not found or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002', message = 'Commande introuvable ou réception terminée';
  end if;
  if app_private.bon_paye_localement(p_commande_id) is not true then
    raise exception using errcode = '42501', message = 'Le bon doit être payé avant sa réception';
  end if;
  if v_role = 'GESTIONNAIRE' and v_commande.reception_gestionnaire_autorisee is not true then
    raise exception using errcode = '42501', message = 'Réception non autorisée par le propriétaire';
  end if;
  select count(*) into v_candidates from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
    and l.qte_recue < l.qte_commandee and (p_ligne_id is null or l.id = p_ligne_id);
  if v_candidates > 1 then
    raise exception using errcode = '22023',
      message = 'Plusieurs lignes correspondent : sélectionnez la photo de l’article.';
  end if;
  select l.* into v_ligne from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id and l.code = btrim(p_code)
    and l.qte_recue < l.qte_commandee and (p_ligne_id is null or l.id = p_ligne_id)
  limit 1 for update;
  if v_ligne.id is null then
    if exists (select 1 from public.commandes_fournisseurs_lignes
      where commande_id = p_commande_id and code = btrim(p_code)) then
      raise exception using errcode = '22023', message = 'Ligne absente ou quantité déjà reçue.';
    end if;
    raise exception using errcode = 'P0002', message = 'Cet article ne figure pas sur la commande';
  end if;
  update public.commandes_fournisseurs_lignes set qte_recue = qte_recue + 1
  where id = v_ligne.id returning * into v_ligne;
  update public.articles set quantite = quantite + 1, updated_at = clock_timestamp()
  where id = v_ligne.article_id returning quantite into v_stock;
  if v_stock is null then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  insert into public.mouvements_stock (
    article_id, employe_id, type, variation, reference_type, reference_id, motif
  ) values (
    v_ligne.article_id, v_employe_id, 'RECEPTION', 1,
    'COMMANDE_FOURNISSEUR', p_commande_id, 'Réception par scan'
  );
  update public.commandes_fournisseurs set statut = 'PARTIELLE', updated_at = clock_timestamp()
  where id = p_commande_id;
  return jsonb_build_object(
    'ligne_id', v_ligne.id, 'code', v_ligne.code, 'produit', v_ligne.produit,
    'qte_recue', v_ligne.qte_recue, 'qte_commandee', v_ligne.qte_commandee,
    'stock', v_stock
  );
end
$function$;

create or replace function public.terminer_reception_commande(
  p_commande_id uuid, p_accepter_ecart boolean
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_commande public.commandes_fournisseurs%rowtype;
  v_ecarts integer;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.* into v_commande from public.commandes_fournisseurs c
  where c.id = p_commande_id for update;
  if not found or v_commande.statut not in ('EN_ATTENTE', 'PARTIELLE') then
    raise exception using errcode = 'P0002', message = 'Commande introuvable ou réception déjà terminée';
  end if;
  if app_private.bon_paye_localement(p_commande_id) is not true then
    raise exception using errcode = '42501', message = 'Le bon doit être payé avant sa réception';
  end if;
  if v_role = 'GESTIONNAIRE' and v_commande.reception_gestionnaire_autorisee is not true then
    raise exception using errcode = '42501', message = 'Réception non autorisée par le propriétaire';
  end if;
  select count(*) into v_ecarts from public.commandes_fournisseurs_lignes l
  where l.commande_id = p_commande_id and l.qte_recue < l.qte_commandee;
  if v_ecarts > 0 and p_accepter_ecart is not true then
    raise exception using errcode = '22023', message = 'Des quantités restent à recevoir';
  end if;
  if not exists (select 1 from public.commandes_fournisseurs_lignes l
    where l.commande_id = p_commande_id and l.qte_recue > 0) then
    raise exception using errcode = '22023', message = 'Aucun article n’a été réceptionné';
  end if;
  update public.commandes_fournisseurs set statut = 'RECUE', updated_at = clock_timestamp()
  where id = p_commande_id;
  return jsonb_build_object('id', p_commande_id, 'statut', 'RECUE', 'ecarts', v_ecarts);
end
$function$;

notify pgrst, 'reload schema';