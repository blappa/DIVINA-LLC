-- Le workflow d'inscription du locataire conserve aussi son créateur.
alter table public.immobilier_locataires
  add column if not exists cree_par uuid
    references public.employes(id) on delete set null;

alter table app_private.demandes_publicitaires
  add column commission_affiliation_utilisee integer not null default 0
    check (commission_affiliation_utilisee >= 0);

alter table public.commandes_vente
  add column commission_affiliation_utilisee integer not null default 0
    check (commission_affiliation_utilisee >= 0),
  add constraint commandes_vente_commission_affiliation_max_marchandise
    check (commission_affiliation_utilisee <= coalesce(montant_marchandise, 0));

create table app_private.utilisations_commissions_affiliation (
  id uuid primary key default gen_random_uuid(),
  demande_id uuid not null unique
    references app_private.demandes_publicitaires(id) on delete restrict,
  commande_id uuid unique
    references public.commandes_vente(id) on delete restrict,
  affiliation_id uuid not null
    references app_private.affiliations_publicites(id) on delete restrict,
  montant integer not null check (montant > 0),
  statut text not null default 'RESERVEE'
    check (statut in ('RESERVEE', 'UTILISEE', 'LIBEREE')),
  cree_le timestamptz not null default now(),
  modifie_le timestamptz not null default now()
);

create index utilisations_commissions_affiliation_solde_idx
  on app_private.utilisations_commissions_affiliation(affiliation_id, statut);

create table app_private.mouvements_commissions_affiliation (
  id uuid primary key default gen_random_uuid(),
  affiliation_id uuid not null
    references app_private.affiliations_publicites(id) on delete cascade,
  utilisation_id uuid
    references app_private.utilisations_commissions_affiliation(id) on delete set null,
  type text not null check (type in (
    'GAIN', 'ANNULATION', 'PAIEMENT', 'UTILISATION', 'RESTITUTION'
  )),
  variation integer not null check (variation <> 0),
  reference text,
  cree_le timestamptz not null default now()
);

create index mouvements_commissions_affiliation_date_idx
  on app_private.mouvements_commissions_affiliation(affiliation_id, cree_le desc);

alter table app_private.utilisations_commissions_affiliation enable row level security;
alter table app_private.mouvements_commissions_affiliation enable row level security;
revoke all on app_private.utilisations_commissions_affiliation,
  app_private.mouvements_commissions_affiliation
  from public, anon, authenticated;

create function app_private.journaliser_commission_affiliation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_reference text;
  v_variation integer;
begin
  select coalesce(c.reference, c.id::text) into v_reference
  from public.commandes_vente c where c.id = new.commande_id;
  if tg_op = 'INSERT' then
    if new.active and new.montant > 0 then
      insert into app_private.mouvements_commissions_affiliation(
        affiliation_id, type, variation, reference
      ) values (new.affiliation_id, 'GAIN', new.montant, v_reference);
    end if;
    return new;
  end if;
  if old.affiliation_id is distinct from new.affiliation_id then
    if old.active and old.montant > 0 then
      insert into app_private.mouvements_commissions_affiliation(
        affiliation_id, type, variation, reference
      ) values (old.affiliation_id, 'ANNULATION', -old.montant, v_reference);
    end if;
    if new.active and new.montant > 0 then
      insert into app_private.mouvements_commissions_affiliation(
        affiliation_id, type, variation, reference
      ) values (new.affiliation_id, 'GAIN', new.montant, v_reference);
    end if;
  elsif old.active and not new.active and old.montant > 0 then
    insert into app_private.mouvements_commissions_affiliation(
      affiliation_id, type, variation, reference
    ) values (old.affiliation_id, 'ANNULATION', -old.montant, v_reference);
  elsif new.active and (not old.active or old.montant is distinct from new.montant)
    and new.montant > 0 then
    v_variation := case when old.active then new.montant - old.montant
      else new.montant end;
    if v_variation <> 0 then
      insert into app_private.mouvements_commissions_affiliation(
        affiliation_id, type, variation, reference
      ) values (new.affiliation_id, 'GAIN', v_variation, v_reference);
    end if;
  end if;
  return new;
end
$function$;
revoke all on function app_private.journaliser_commission_affiliation()
  from public, anon, authenticated;

create trigger journaliser_commission_affiliation
after insert or update of affiliation_id, montant, active
on app_private.commissions_affiliation
for each row execute function app_private.journaliser_commission_affiliation();

create function app_private.journaliser_paiement_commission_affiliation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  insert into app_private.mouvements_commissions_affiliation(
    affiliation_id, type, variation, reference
  ) values (
    new.affiliation_id, 'PAIEMENT', -new.montant,
    'Paiement de commission · ' || new.mode_retrait
  );
  return new;
end
$function$;
revoke all on function app_private.journaliser_paiement_commission_affiliation()
  from public, anon, authenticated;

create trigger journaliser_paiement_commission_affiliation
after insert on app_private.paiements_commissions_affiliation
for each row execute function app_private.journaliser_paiement_commission_affiliation();

insert into app_private.mouvements_commissions_affiliation(
  affiliation_id, type, variation, reference, cree_le
)
select c.affiliation_id, 'GAIN', c.montant,
  coalesce(cv.reference, cv.id::text), c.cree_le
from app_private.commissions_affiliation c
join public.commandes_vente cv on cv.id = c.commande_id
where c.active is true and c.montant > 0;

insert into app_private.mouvements_commissions_affiliation(
  affiliation_id, type, variation, reference, cree_le
)
select p.affiliation_id, 'PAIEMENT', -p.montant,
  'Paiement de commission · ' || p.mode_retrait, p.cree_le
from app_private.paiements_commissions_affiliation p
where p.montant > 0;

create function app_private.journaliser_utilisation_commission_affiliation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_reference text;
begin
  select d.reference into v_reference
  from app_private.demandes_publicitaires d where d.id = new.demande_id;
  if tg_op = 'INSERT' then
    insert into app_private.mouvements_commissions_affiliation(
      affiliation_id, utilisation_id, type, variation, reference
    ) values (new.affiliation_id, new.id, 'UTILISATION', -new.montant, v_reference);
    return new;
  end if;
  if old.statut <> 'LIBEREE' and new.statut = 'LIBEREE' then
    insert into app_private.mouvements_commissions_affiliation(
      affiliation_id, utilisation_id, type, variation, reference
    ) values (old.affiliation_id, old.id, 'RESTITUTION', old.montant, v_reference);
  elsif old.montant is distinct from new.montant
    and old.statut in ('RESERVEE', 'UTILISEE') then
    insert into app_private.mouvements_commissions_affiliation(
      affiliation_id, utilisation_id, type, variation, reference
    ) values (
      old.affiliation_id, old.id, 'RESTITUTION', old.montant - new.montant,
      v_reference
    );
  end if;
  return new;
end
$function$;
revoke all on function app_private.journaliser_utilisation_commission_affiliation()
  from public, anon, authenticated;

create trigger journaliser_utilisation_commission_affiliation
after insert or update of montant, statut
on app_private.utilisations_commissions_affiliation
for each row execute function app_private.journaliser_utilisation_commission_affiliation();

drop function public.envoyer_demande_publicitaire_affilie(
  text, uuid, jsonb, text, text, text, text
);

create function public.envoyer_demande_publicitaire_affilie(
  p_jeton text,
  p_cle_soumission uuid,
  p_lignes jsonb,
  p_client text,
  p_telephone text,
  p_note text,
  p_code_affiliation text,
  p_jeton_acces_affiliation text,
  p_commission_montant integer
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_resultat jsonb;
  v_publicite uuid;
  v_demande app_private.demandes_publicitaires%rowtype;
  v_affiliation app_private.affiliations_publicites%rowtype;
  v_taux numeric(5,2);
  v_montant integer := coalesce(p_commission_montant, 0);
  v_disponible bigint;
begin
  if p_jeton is null or p_jeton !~ '^[0-9a-f]{64}$'
    or p_cle_soumission is null or v_montant < 0
    or (p_code_affiliation is not null and p_code_affiliation !~ '^[A-F0-9]{10}$')
    or (p_jeton_acces_affiliation is not null
      and p_jeton_acces_affiliation !~ '^[0-9a-f]{64}$') then
    raise exception using errcode = '22023', message = 'Demande invalide.';
  end if;
  if v_montant > 0 and p_jeton_acces_affiliation is null then
    raise exception using errcode = '42501', message = 'Accès affilié requis.';
  end if;
  select r.publicite_id into v_publicite
  from app_private.publicites_recus r
  where r.jeton = p_jeton and r.revoque_le is null;
  if v_publicite is null then
    raise exception using errcode = 'P0002', message = 'Lien indisponible.';
  end if;

  v_resultat := public.envoyer_demande_publicitaire(
    p_jeton, p_cle_soumission, p_lignes, p_client, p_telephone, p_note
  );
  select * into v_demande
  from app_private.demandes_publicitaires d
  where d.publicite_id = v_publicite and d.cle_soumission = p_cle_soumission
  for update;
  if not found then
    raise exception using errcode = '55000', message = 'Demande introuvable.';
  end if;

  if v_demande.affiliation_verrouillee then
    if v_demande.commission_affiliation_utilisee <> v_montant
      or (p_code_affiliation is null and p_jeton_acces_affiliation is null
        and v_demande.affiliation_id is not null)
      or (p_code_affiliation is not null and not exists (
        select 1 from app_private.affiliations_publicites a
        where a.id = v_demande.affiliation_id and a.code = p_code_affiliation
      ))
      or (p_jeton_acces_affiliation is not null and not exists (
        select 1 from app_private.affiliations_publicites a
        where a.id = v_demande.affiliation_id
          and a.jeton_acces = p_jeton_acces_affiliation
      )) then
      raise exception using errcode = '22023', message = 'Attribution ou commission déjà fixée.';
    end if;
    return v_resultat;
  end if;

  if p_code_affiliation is not null or p_jeton_acces_affiliation is not null then
    select a.* into v_affiliation
    from app_private.affiliations_publicites a
    join app_private.configurations_commissions_affiliation cfg
      on cfg.proprietaire_id = a.proprietaire_id and cfg.actif is true
    where a.publicite_id = v_publicite and a.actif is true
      and (p_code_affiliation is null or a.code = p_code_affiliation)
      and (p_jeton_acces_affiliation is null
        or a.jeton_acces = p_jeton_acces_affiliation)
    for update of a;
    if not found then
      raise exception using errcode = 'P0002', message = 'Code affilié indisponible.';
    end if;
    select cfg.taux into v_taux
    from app_private.configurations_commissions_affiliation cfg
    where cfg.proprietaire_id = v_affiliation.proprietaire_id and cfg.actif is true;
  end if;

  if v_montant > 0 then
    if v_affiliation.id is null then
      raise exception using errcode = '42501', message = 'Accès affilié invalide.';
    end if;
    if v_montant > v_demande.total then
      raise exception using errcode = '22023', message = 'Le crédit dépasse le total des articles.';
    end if;
    select coalesce(sum(c.montant_paye), 0)::bigint - coalesce((
      select sum(u.montant)::bigint
      from app_private.utilisations_commissions_affiliation u
      where u.affiliation_id = v_affiliation.id
        and u.statut in ('RESERVEE', 'UTILISEE')
    ), 0)
    into v_disponible
    from app_private.commissions_affiliation c
    where c.affiliation_id = v_affiliation.id and c.active is true;
    if v_montant > greatest(coalesce(v_disponible, 0), 0) then
      raise exception using errcode = '55000', message = 'Commission disponible insuffisante.';
    end if;
    insert into app_private.utilisations_commissions_affiliation(
      demande_id, affiliation_id, montant
    ) values (v_demande.id, v_affiliation.id, v_montant);
  end if;

  update app_private.demandes_publicitaires
  set affiliation_id = v_affiliation.id,
      affiliation_taux = v_taux,
      affiliation_verrouillee = true,
      commission_affiliation_utilisee = v_montant
  where id = v_demande.id;
  return v_resultat;
end
$function$;
revoke all on function public.envoyer_demande_publicitaire_affilie(
  text, uuid, jsonb, text, text, text, text, text, integer
) from public, anon, authenticated;
grant execute on function public.envoyer_demande_publicitaire_affilie(
  text, uuid, jsonb, text, text, text, text, text, integer
) to service_role;

create or replace function app_private.appliquer_affiliation_demande_commande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.commande_creee_id is not null and new.affiliation_id is not null then
    update public.commandes_vente
    set affiliation_id = new.affiliation_id,
        affiliation_taux = new.affiliation_taux,
        commission_affiliation_utilisee = new.commission_affiliation_utilisee
    where id = new.commande_creee_id;
    update app_private.utilisations_commissions_affiliation
    set commande_id = new.commande_creee_id
    where demande_id = new.id and statut = 'RESERVEE';
  end if;
  return new;
end
$function$;

create function app_private.proteger_commission_affiliation_commande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.commission_affiliation_utilisee
      is distinct from old.commission_affiliation_utilisee
    and not exists (
      select 1 from app_private.demandes_publicitaires d
      where d.commande_creee_id = new.id
        and d.commission_affiliation_utilisee = new.commission_affiliation_utilisee
    ) then
    raise exception using errcode = '42501',
      message = 'Le montant de commission de cette commande est verrouillé.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_commission_affiliation_commande()
  from public, anon, authenticated;

create trigger proteger_commission_affiliation_commande
before update of commission_affiliation_utilisee on public.commandes_vente
for each row execute function app_private.proteger_commission_affiliation_commande();

create or replace function app_private.liberer_commission_demande_annulee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.statut = 'ANNULEE' and old.statut is distinct from new.statut then
    update app_private.utilisations_commissions_affiliation
    set statut = 'LIBEREE', modifie_le = now()
    where demande_id = new.id and statut = 'RESERVEE';
  end if;
  return new;
end
$function$;
revoke all on function app_private.liberer_commission_demande_annulee()
  from public, anon, authenticated;

create trigger liberer_commission_demande_annulee
after update of statut on app_private.demandes_publicitaires
for each row execute function app_private.liberer_commission_demande_annulee();

create or replace function app_private.actualiser_utilisation_commission_commande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if new.statut in ('ANNULEE', 'RETOURNEE') then
    update app_private.utilisations_commissions_affiliation
    set statut = 'LIBEREE', modifie_le = now()
    where commande_id = new.id and statut in ('RESERVEE', 'UTILISEE');
  elsif new.statut = 'LIVREE' and new.paiement is not null then
    update app_private.utilisations_commissions_affiliation
    set statut = 'UTILISEE', modifie_le = now()
    where commande_id = new.id and statut = 'RESERVEE';
  end if;
  return new;
end
$function$;
revoke all on function app_private.actualiser_utilisation_commission_commande()
  from public, anon, authenticated;

create trigger actualiser_utilisation_commission_commande
after update of statut, paiement on public.commandes_vente
for each row execute function app_private.actualiser_utilisation_commission_commande();

create or replace function public.dashboard_commission_affiliation(p_jeton text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_affiliation app_private.affiliations_publicites%rowtype;
  v_resultat jsonb;
  v_disponible bigint;
begin
  if p_jeton is null or p_jeton !~ '^[0-9a-f]{64}$' then
    raise exception using errcode = '22023', message = 'Lien invalide.';
  end if;
  select a.* into v_affiliation
  from app_private.affiliations_publicites a
  where a.jeton_acces = p_jeton and a.actif is true;
  if not found then
    raise exception using errcode = 'P0002', message = 'Espace affilié indisponible.';
  end if;
  v_resultat := public.action_affiliation_public('commission', p_jeton, null);
  select greatest(
    coalesce((select sum(c.montant_paye)::bigint
      from app_private.commissions_affiliation c
      where c.affiliation_id = v_affiliation.id and c.active is true), 0)
    - coalesce((select sum(u.montant)::bigint
      from app_private.utilisations_commissions_affiliation u
      where u.affiliation_id = v_affiliation.id
        and u.statut in ('RESERVEE', 'UTILISEE')), 0),
    0
  ) into v_disponible;
  return v_resultat || jsonb_build_object(
    'commission_disponible', v_disponible,
    'mouvements_commission', (
      select coalesce(jsonb_agg(jsonb_build_object(
        'type', m.type,
        'libelle', case m.type
          when 'GAIN' then 'Commission gagnée'
          when 'ANNULATION' then 'Commission annulée'
          when 'PAIEMENT' then 'Commission payée par le propriétaire'
          when 'RESTITUTION' then 'Commission restituée'
          when 'UTILISATION' then case u.statut
            when 'RESERVEE' then 'Commission réservée pour une commande'
            when 'UTILISEE' then 'Commission utilisée pour une commande'
            when 'LIBEREE' then 'Réservation de commission libérée'
            else 'Commission utilisée'
          end
          else 'Mouvement de commission'
        end,
        'variation', m.variation,
        'reference', m.reference,
        'cree_le', m.cree_le
      ) order by m.cree_le desc, m.id desc), '[]'::jsonb)
      from app_private.mouvements_commissions_affiliation m
      left join app_private.utilisations_commissions_affiliation u
        on u.id = m.utilisation_id
      where m.affiliation_id = v_affiliation.id
    )
  );
end
$function$;
revoke all on function public.dashboard_commission_affiliation(text)
  from public, anon, authenticated;
grant execute on function public.dashboard_commission_affiliation(text)
  to service_role;

create or replace function public.maj_soldes_apres_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_ancien_paye boolean := false;
  v_nouveau_paye boolean;
  v_ancien_compte text;
  v_nouveau_compte text;
  v_ancien_montant integer := 0;
  v_nouveau_montant integer := 0;
  v_acteur uuid := auth.uid();
begin
  v_nouveau_paye := new.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
  v_nouveau_montant := greatest(
    coalesce(new.montant_marchandise, 0)
      - coalesce(new.commission_affiliation_utilisee, 0), 0
  );
  if tg_op = 'UPDATE' then
    v_ancien_paye := old.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
    v_ancien_montant := greatest(
      coalesce(old.montant_marchandise, 0)
        - coalesce(old.commission_affiliation_utilisee, 0), 0
    );
  end if;
  v_nouveau_compte := case coalesce(new.paiement, 'ESPECES')
    when 'ESPECES' then 'ESPECE'
    when 'MOMO' then 'MOMO'
    when 'ORANGE_MONEY' then 'MOMO'
  end;
  if tg_op = 'UPDATE' then
    v_ancien_compte := case coalesce(old.paiement, 'ESPECES')
      when 'ESPECES' then 'ESPECE'
      when 'MOMO' then 'MOMO'
      when 'ORANGE_MONEY' then 'MOMO'
    end;
  end if;
  if v_ancien_paye and v_nouveau_paye
    and v_ancien_compte = v_nouveau_compte
    and v_ancien_montant = v_nouveau_montant then
    return new;
  end if;
  if not v_ancien_paye and not v_nouveau_paye then
    return new;
  end if;
  if v_acteur is null then
    raise exception using errcode = '42501',
      message = 'Employé non authentifié pour le mouvement financier';
  end if;
  if (v_ancien_paye and v_ancien_compte is null)
    or (v_nouveau_paye and v_nouveau_compte is null) then
    raise exception using errcode = '22023', message = 'Mode de paiement inconnu';
  end if;
  if not v_ancien_paye and v_nouveau_paye and exists (
    select 1 from public.tresorerie_mouvements
    where reference_vente_id = new.id and type = 'VERSEMENT'
  ) then
    raise exception using errcode = '23505',
      message = 'Cette vente possède déjà un mouvement';
  end if;
  if v_ancien_paye and v_ancien_montant > 0 then
    update public.tresorerie_comptes
    set solde = solde - v_ancien_montant, updated_at = now()
    where type = v_ancien_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_ancien_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_source_type, description,
      reference_vente_id, commande_id, numero_commande, cree_par
    ) values (
      'RETRAIT', v_ancien_montant, v_ancien_compte,
      format('%s %s', case when new.statut = 'RETOURNEE'
        then 'Retour commande' else 'Correction commande' end, new.reference),
      null, new.id, new.reference, v_acteur
    );
  end if;
  if v_nouveau_paye and v_nouveau_montant > 0 then
    update public.tresorerie_comptes
    set solde = solde + v_nouveau_montant, updated_at = now()
    where type = v_nouveau_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_nouveau_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_dest_type, description,
      reference_vente_id, commande_id, numero_commande, cree_par
    ) values (
      'VERSEMENT', v_nouveau_montant, v_nouveau_compte,
      format('Vente commande %s', new.reference),
      case when v_ancien_paye then null else new.id end,
      new.id, new.reference, v_acteur
    );
  end if;
  return new;
end
$function$;

create or replace function app_private.maj_retrait_commande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_ancien_paye boolean := old.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
  v_nouveau_paye boolean := new.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
  v_ancien_compte text := case coalesce(old.paiement, 'ESPECES')
    when 'ESPECES' then 'ESPECE' when 'MOMO' then 'MOMO'
    when 'ORANGE_MONEY' then 'MOMO' end;
  v_nouveau_compte text := case coalesce(new.paiement, 'ESPECES')
    when 'ESPECES' then 'ESPECE' when 'MOMO' then 'MOMO'
    when 'ORANGE_MONEY' then 'MOMO' end;
  v_ancien_montant integer := greatest(
    coalesce(old.montant_marchandise, 0)
      - coalesce(old.commission_affiliation_utilisee, 0), 0
  );
  v_nouveau_montant integer := greatest(
    coalesce(new.montant_marchandise, 0)
      - coalesce(new.commission_affiliation_utilisee, 0), 0
  );
begin
  if not new.retrait_a_la_livraison then
    return new;
  end if;
  if v_ancien_paye = v_nouveau_paye
    and (not v_nouveau_paye or (v_ancien_compte = v_nouveau_compte
      and v_ancien_montant = v_nouveau_montant)) then
    return new;
  end if;
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Employé non authentifié';
  end if;
  if (v_ancien_paye and v_ancien_compte is null)
    or (v_nouveau_paye and v_nouveau_compte is null) then
    raise exception using errcode = '22023', message = 'Mode de paiement inconnu';
  end if;
  if v_ancien_paye and v_ancien_montant > 0 then
    update public.tresorerie_comptes
    set solde = solde + v_ancien_montant, updated_at = now()
    where type = v_ancien_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_ancien_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_dest_type, description, commande_id,
      numero_commande, cree_par, retrait_automatique_commande
    ) values (
      'VERSEMENT', v_ancien_montant, v_ancien_compte,
      format('Annulation du retrait commande %s', new.reference), new.id,
      new.reference, auth.uid(), true
    );
  end if;
  if v_nouveau_paye and v_nouveau_montant > 0 then
    update public.tresorerie_comptes
    set solde = solde - v_nouveau_montant, updated_at = now()
    where type = v_nouveau_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_nouveau_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_source_type, description, commande_id,
      numero_commande, cree_par, retrait_automatique_commande
    ) values (
      'RETRAIT', v_nouveau_montant, v_nouveau_compte,
      format('Retrait commande %s', new.reference), new.id,
      new.reference, auth.uid(), true
    );
  end if;
  return new;
end
$function$;

drop trigger if exists maj_retrait_commande on public.commandes_vente;
create trigger maj_retrait_commande
after update of statut, paiement, montant_marchandise,
  commission_affiliation_utilisee on public.commandes_vente
for each row execute function app_private.maj_retrait_commande();
