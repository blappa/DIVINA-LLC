alter table public.immobilier_factures
  add column if not exists type_contrat boolean not null default false,
  add column if not exists contrat_facture_id uuid;
alter table public.immobilier_factures
  add constraint immobilier_facture_contrat_fk foreign key (contrat_facture_id, proprietaire_id)
    references public.immobilier_contrats(id, proprietaire_id) on delete restrict,
  add constraint immobilier_facture_contrat_periode_check check (
    not type_contrat or (contrat_facture_id is not null and periode_debut is not null
      and periode_fin is not null and periode_fin >= periode_debut));
create unique index immobilier_facture_type_contrat_unique
  on public.immobilier_factures(contrat_facture_id)
  where type_contrat and not archive;

create or replace function app_private.verifier_demande_facture_contrat()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare v_contrat public.immobilier_contrats%rowtype; v_locataire uuid;
begin
  if new.type_action <> 'FACTURE_CREER' or new.statut <> 'EN_ATTENTE_PROPRIETAIRE'
     or not coalesce((new.donnees->>'type_contrat')::boolean, false) then return new; end if;
  v_locataire := (new.donnees->>'locataire_id')::uuid;
  perform pg_advisory_xact_lock(hashtext(new.proprietaire_id::text || ':' || v_locataire::text));
  select c.* into v_contrat from public.immobilier_contrats c
    where c.proprietaire_id=new.proprietaire_id and c.locataire_id=v_locataire and not c.archive
    order by c.date_fin desc, c.created_at desc limit 1;
  if not found or v_contrat.date_fin >= (now() at time zone 'Africa/Douala')::date
     or v_contrat.statut in ('RENOUVELE','RESILIE','RUPTURE')
     or nullif(new.donnees->>'periode_debut','') is null
     or nullif(new.donnees->>'periode_fin','') is null
     or (new.donnees->>'periode_fin')::date < (new.donnees->>'periode_debut')::date
     or (new.donnees->>'periode_fin')::date <= v_contrat.date_fin then
    raise exception using errcode='22023', message='Le contrat doit être terminé et la période de la facture valide.';
  end if;
  if exists (select 1 from public.immobilier_factures f where f.contrat_facture_id=v_contrat.id and f.type_contrat and not f.archive)
     or exists (select 1 from public.immobilier_actions_gestionnaires a
       where a.id <> new.id and a.proprietaire_id=new.proprietaire_id
       and a.type_action='FACTURE_CREER' and a.statut='EN_ATTENTE_PROPRIETAIRE'
       and a.donnees->>'locataire_id'=v_locataire::text
       and coalesce((a.donnees->>'type_contrat')::boolean,false)) then
    raise exception using errcode='23505', message='Une facture de contrat existe déjà ou attend une validation.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_demande_facture_contrat() from public, anon, authenticated;
create trigger verifier_demande_facture_contrat before insert or update of statut, donnees
on public.immobilier_actions_gestionnaires for each row execute function app_private.verifier_demande_facture_contrat();

create or replace function public.creer_facture_type_contrat_immobiliere(
  p_proprietaire_id uuid, p_locataire_id uuid, p_logement_id uuid,
  p_nature text, p_libelle text, p_date_limite date, p_montant bigint,
  p_periode_debut date, p_periode_fin date, p_document_path text,
  p_justificatif_path text, p_montant_recu bigint, p_date_paiement date,
  p_mode_paiement text, p_observations text
) returns uuid language plpgsql security definer set search_path = ''
as $function$
declare v_contrat public.immobilier_contrats%rowtype; v_facture uuid;
begin
  if auth.uid() is null or not app_private.immobilier_peut_facturer(p_proprietaire_id)
     or p_periode_debut is null or p_periode_fin is null or p_periode_fin < p_periode_debut then
    raise exception using errcode='42501', message='Facture de contrat non autorisée ou période invalide.';
  end if;
  perform pg_advisory_xact_lock(hashtext(p_proprietaire_id::text || ':' || p_locataire_id::text));
  select c.* into v_contrat from public.immobilier_contrats c
  where c.proprietaire_id=p_proprietaire_id and c.locataire_id=p_locataire_id
    and c.logement_id=p_logement_id and c.archive is false
  order by c.date_fin desc, c.created_at desc limit 1 for update;
  if not found or v_contrat.date_fin >= (now() at time zone 'Africa/Douala')::date
     or v_contrat.statut in ('RENOUVELE','RESILIE','RUPTURE')
     or p_periode_fin <= v_contrat.date_fin then
    raise exception using errcode='22023', message='Le contrat doit être terminé et la fin de facture doit suivre sa date de fin.';
  end if;
  if exists (select 1 from public.immobilier_factures f where f.contrat_facture_id=v_contrat.id and f.type_contrat and not f.archive)
     or exists (select 1 from public.immobilier_v_factures f where f.proprietaire_id=p_proprietaire_id and f.locataire_id=p_locataire_id and not f.archive and f.montant_restant>0) then
    raise exception using errcode='23505', message='Une facture de contrat existe déjà ou une facture reste ouverte.';
  end if;
  v_facture := public.creer_facture_immobiliere_avec_encaissement(
    p_proprietaire_id,p_locataire_id,p_logement_id,p_nature,p_libelle,p_date_limite,p_montant,
    p_periode_debut,p_periode_fin,p_document_path,p_justificatif_path,p_montant_recu,
    p_date_paiement,p_mode_paiement,p_observations);
  update public.immobilier_factures set type_contrat=true, contrat_facture_id=v_contrat.id
    where id=v_facture and proprietaire_id=p_proprietaire_id;
  return v_facture;
end
$function$;
revoke all on function public.creer_facture_type_contrat_immobiliere(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text) from public, anon;
grant execute on function public.creer_facture_type_contrat_immobiliere(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text) to authenticated;

create or replace view public.immobilier_v_factures
with (security_invoker = true)
as
select f.id, f.proprietaire_id, f.locataire_id, f.logement_id, f.nature,
  f.libelle, f.periode_debut, f.periode_fin, f.date_limite, f.montant,
  f.document_path,
  (coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0))::bigint
    as montant_paye,
  greatest(f.montant - coalesce(p.montant_paye, 0)
    - coalesce(c.montant_impute, 0), 0)::bigint as montant_restant,
  greatest(((now() at time zone 'Africa/Douala')::date - f.date_limite), 0)
    as jours_retard,
  case
    when f.montant <= coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0)
      then 'PAYEE'
    when coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0) > 0
      then 'INSUFFISANTE'
    when f.date_limite < (now() at time zone 'Africa/Douala')::date
      then 'RETARD'
    else 'OUVERTE'
  end as statut,
  f.archive, f.created_at, f.updated_at,
  f.facture_recurrente_id, f.date_occurrence,
  coalesce(c.montant_impute, 0)::bigint as montant_caution_impute,
  f.reference, f.facture_precedente_id, f.type_contrat, f.contrat_facture_id
from public.immobilier_factures f
left join lateral (
  select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye
  from public.immobilier_paiements p
  where p.facture_id = f.id and p.proprietaire_id = f.proprietaire_id
) p on true
left join lateral (
  select coalesce(sum(i.montant), 0)::bigint as montant_impute
  from public.immobilier_imputations_caution i
  where i.facture_id = f.id and i.proprietaire_id = f.proprietaire_id
) c on true;


create or replace function app_private.prolonger_contrat_immobilier_legacy(
  p_contrat_precedent_id uuid,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_frequence text,
  p_montant_verse bigint,
  p_date_versement date,
  p_mode_paiement text,
  p_reference_versement text,
  p_document_path text,
  p_index_eau numeric,
  p_index_electricite numeric
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_previous public.immobilier_contrats%rowtype;
  v_new_contract uuid;
  v_start date;
  v_interval integer;
  v_months integer;
  v_today date := (now() at time zone 'Africa/Douala')::date;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Prolongement non autorisé.';
  end if;
  select c.* into v_previous
  from public.immobilier_contrats c
  where c.id = p_contrat_precedent_id and c.archive is false
  for update;
  if not found or not app_private.immobilier_autorise_proprietaire(v_previous.proprietaire_id) then
    raise exception using errcode = '42501', message = 'Contrat inaccessible.';
  end if;
  if v_previous.date_fin >= v_today then
    raise exception using errcode = '22023',
      message = 'Le renouvellement est disponible après l’expiration du contrat.';
  end if;
  if nullif(btrim(p_document_path), '') is null
    or split_part(p_document_path, '/', 1) <> v_previous.proprietaire_id::text
    or p_date_fin is null or p_loyer_mensuel is null
    or p_loyer_mensuel <= 0 or p_montant_verse is null
    or p_date_versement is null or p_mode_paiement not in ('ESPECE','MOMO') then
    raise exception using errcode = '22023',
      message = 'Le contrat signé et les informations de renouvellement sont obligatoires.';
  end if;
  if exists (
    select 1 from public.immobilier_contrats c
    where c.contrat_precedent_id = v_previous.id and c.archive is false
  ) then
    raise exception using errcode = '23505', message = 'Ce contrat a déjà été renouvelé.';
  end if;
  select coalesce((select f.periode_fin from public.immobilier_factures f where f.contrat_facture_id = v_previous.id and f.type_contrat and not f.archive limit 1), v_previous.date_fin + 1) into v_start;
  v_months := greatest(
    extract(year from age(p_date_fin + 1, v_start))::integer * 12
    + extract(month from age(p_date_fin + 1, v_start))::integer
    + case when extract(day from age(p_date_fin + 1, v_start)) > 0 then 1 else 0 end,
    1
  );
  v_interval := case p_frequence
    when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
    when 'TOTALITE' then v_months else 1
  end;
  if p_frequence not in (
      'MENSUELLE','BIMENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','ANNUELLE','TOTALITE'
    ) or p_date_fin < v_start
    or (p_frequence <> 'TOTALITE' and
      (p_premiere_echeance < v_start or p_premiere_echeance > p_date_fin))
    or (p_frequence = 'TOTALITE' and p_premiere_echeance <> p_date_fin)
    or (p_frequence <> 'TOTALITE' and v_interval > v_months)
    or p_montant_verse < p_loyer_mensuel * v_interval then
    raise exception using errcode = '22023',
      message = 'Le versement doit couvrir au moins une séquence complète du nouveau contrat.';
  end if;
  v_new_contract := public.creer_contrat_immobilier_avec_versement(
    v_previous.proprietaire_id, v_previous.locataire_id, v_previous.logement_id,
    v_start, p_date_fin, p_premiere_echeance, p_loyer_mensuel,
    v_previous.montant_caution, p_frequence, p_montant_verse,
    p_date_versement, p_mode_paiement, p_reference_versement,
    p_index_eau, p_index_electricite, true
  );
  update public.immobilier_contrats
  set contrat_precedent_id = v_previous.id,
      document_path = btrim(p_document_path),
      updated_at = now()
  where id = v_new_contract;
  update public.immobilier_contrats
  set statut = 'RENOUVELE', updated_at = now()
  where id = v_previous.id;
  update public.immobilier_locataires
  set date_entree = v_start, date_sortie = null,
      montant_caution = v_previous.montant_caution, updated_at = now()
  where id = v_previous.locataire_id
    and proprietaire_id = v_previous.proprietaire_id;
  update public.immobilier_logements
  set statut = case when v_start <= v_today and p_date_fin >= v_today
    then 'OCCUPE' else 'DISPONIBLE' end,
    updated_at = now()
  where id = v_previous.logement_id
    and proprietaire_id = v_previous.proprietaire_id;
  return v_new_contract;
end
$function$;

create or replace function public.traiter_action_immobilier_gestionnaire(
  p_action_id uuid,
  p_accepter boolean,
  p_motif text default null,
  p_montant_remboursement bigint default null
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_action public.immobilier_actions_gestionnaires%rowtype;
  v_annonce uuid;
  v_d jsonb;
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or coalesce(public.current_employe_role(), '') not in
    ('PROPRIETAIRE','ADMINISTRATEUR')
    or p_accepter is null then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire ou l’administrateur peut traiter une action du gestionnaire.';
  end if;
  select a.* into v_action
  from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id
    and (
      (public.current_employe_role() = 'PROPRIETAIRE'
        and a.proprietaire_id = v_employee)
      or (public.current_employe_role() = 'ADMINISTRATEUR'
        and app_private.immobilier_peut_gerer(a.proprietaire_id))
    )
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
  for update;
  if not found or not app_private.immobilier_peut_gerer(v_action.proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Cette action n’est plus en attente ou est inaccessible.';
  end if;

  if p_accepter then
    v_d := v_action.donnees;
    case v_action.type_action
      when 'ANNONCE_CREER' then
        v_annonce := public.creer_annonce_immobilier(v_action.proprietaire_id,
          v_d->>'categorie', v_d->>'libelle', v_d->>'description', v_d->>'document_path');
        update public.immobilier_annonces set cree_par = v_action.gestionnaire_id where id = v_annonce;
      when 'IMMEUBLE_CREER' then
        insert into public.immobilier_immeubles (
          proprietaire_id, groupe_id, nom, adresse, localisation
        ) values (
          v_action.proprietaire_id, (v_d->>'groupe_id')::uuid,
          v_d->>'nom', coalesce(v_d->>'adresse',''),
          coalesce(v_d->>'localisation','')
        );
      when 'IMMEUBLE_MODIFIER' then
        perform public.modifier_immeuble_immobilier_admin(
          (v_d->>'immeuble_id')::uuid, v_d->>'nom',
          v_d->>'adresse', v_d->>'localisation'
        );
      when 'IMMEUBLE_ARCHIVER' then
        perform public.supprimer_immeuble_immobilier_admin(
          (v_d->>'immeuble_id')::uuid
        );
      when 'LOGEMENT_CREER' then
        insert into public.immobilier_logements (
          proprietaire_id, immeuble_id, reference, etage,
          type_logement, loyer_mensuel
        ) values (
          v_action.proprietaire_id, (v_d->>'immeuble_id')::uuid,
          v_d->>'reference', coalesce(v_d->>'etage',''),
          coalesce(v_d->>'type_logement','AUTRE'),
          coalesce((v_d->>'loyer_mensuel')::bigint,0)
        );
      when 'LOGEMENT_MODIFIER' then
        perform public.modifier_logement_immobilier_admin(
          (v_d->>'logement_id')::uuid, v_d->>'nom', v_d->>'reference'
        );
      when 'LOGEMENT_ARCHIVER' then
        perform public.supprimer_logement_immobilier_admin(
          (v_d->>'logement_id')::uuid
        );
      when 'LOGEMENT_STATUT' then
        perform public.changer_statut_logement_immobilier(
          (v_d->>'logement_id')::uuid, v_d->>'action',
          v_d->>'motif', nullif(v_d->>'prochaine_echeance','')::date
        );
      when 'LOCATAIRE_CREER' then
        perform public.creer_locataire_immobilier(
          v_action.proprietaire_id, (v_d->>'logement_id')::uuid,
          v_d->>'prenom', v_d->>'nom', coalesce(v_d->>'telephone',''),
          coalesce(v_d->>'whatsapp',''), coalesce(v_d->>'email',''),
          v_d->>'numero_carte_identite',
          (v_d->>'date_delivrance_carte')::date,
          v_d->>'lieu_delivrance_carte', v_d->>'lieu_travail',
          v_d->>'fonction', (v_d->>'date_entree')::date
        );
      when 'LOCATAIRE_MODIFIER' then
        perform public.modifier_locataire_immobilier(
          (v_d->>'locataire_id')::uuid, v_d->>'prenom', v_d->>'nom',
          v_d->>'telephone', v_d->>'whatsapp', v_d->>'email',
          nullif(v_d->>'montant_caution','')::bigint,
          (v_d->>'date_entree')::date
        );
      when 'LOCATAIRE_ARCHIVER' then
        perform public.supprimer_locataire_immobilier(
          (v_d->>'locataire_id')::uuid
        );
      when 'LOCATAIRE_CLOTURER' then
        perform public.cloturer_locataire_immobilier(
          (v_d->>'locataire_id')::uuid,
          v_d->>'type_cloture',
          coalesce(p_montant_remboursement,
            (v_d->>'montant_remboursement')::bigint)
        );
      when 'DOCUMENT_AJOUTER' then
        insert into public.immobilier_documents_locataires (
          proprietaire_id, locataire_id, categorie, titre,
          date_document, document_path, cree_par
        ) values (
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          v_d->>'categorie', v_d->>'titre',
          (v_d->>'date_document')::date, v_d->>'document_path', v_employee
        );
      when 'DOCUMENT_SUPPRIMER' then
        perform public.supprimer_document_immobilier_locataire(
          (v_d->>'document_id')::uuid
        );
      when 'CONTRAT_DOCUMENT_RETIRER' then
        perform public.retirer_document_contrat_immobilier(
          (v_d->>'contrat_id')::uuid
        );
      when 'CONTRAT_CREER' then
        insert into public.immobilier_contrats (
          proprietaire_id, locataire_id, logement_id, date_debut,
          date_fin, premiere_echeance, loyer_mensuel, montant_caution,
          frequence, index_eau, index_electricite, document_path
        ) values (
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, (v_d->>'date_debut')::date,
          (v_d->>'date_fin')::date, (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          coalesce((v_d->>'montant_caution')::bigint,0),
          v_d->>'frequence', coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'document_path'
        );
      when 'CONTRAT_INITIAL' then
        if nullif(v_d->>'logement_reprise','') is not null then
        perform public.creer_nouveau_contrat_immobilier(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'date_debut')::date, (v_d->>'date_fin')::date,
          (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          (v_d->>'montant_caution')::bigint, v_d->>'frequence',
          (v_d->>'montant_verse')::bigint,
          coalesce((v_d->>'versement_confirme')::boolean,false),
          (v_d->>'date_versement')::date, v_d->>'mode_paiement',
          v_d->>'reference_versement',
          coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'document_path', (v_d->>'logement_reprise')::uuid, v_d->>'justificatif_path'
        );
        else
        perform public.creer_contrat_initial_immobilier(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'date_debut')::date, (v_d->>'date_fin')::date,
          (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          (v_d->>'montant_caution')::bigint, v_d->>'frequence',
          (v_d->>'montant_verse')::bigint,
          coalesce((v_d->>'versement_confirme')::boolean,false),
          (v_d->>'date_versement')::date, v_d->>'mode_paiement',
          v_d->>'reference_versement',
          coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'document_path', v_d->>'justificatif_path'
        );
        end if;
      when 'CONTRAT_PROLONGER' then
        perform public.prolonger_contrat_immobilier(
          (v_d->>'contrat_precedent_id')::uuid,
          (v_d->>'date_fin')::date, (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint, v_d->>'frequence',
          (v_d->>'montant_verse')::bigint,
          (v_d->>'date_versement')::date, v_d->>'mode_paiement',
          v_d->>'reference_versement', v_d->>'document_path',
          coalesce((v_d->>'index_eau')::numeric,0),
          coalesce((v_d->>'index_electricite')::numeric,0),
          v_d->>'justificatif_path'
        );
      when 'CONTRAT_MODIFIER' then
        perform public.modifier_contrat_immobilier(
          (v_d->>'contrat_id')::uuid, (v_d->>'date_debut')::date,
          (v_d->>'date_fin')::date, (v_d->>'premiere_echeance')::date,
          (v_d->>'loyer_mensuel')::bigint,
          (v_d->>'montant_caution')::bigint, v_d->>'frequence',
          (v_d->>'index_eau')::numeric,
          (v_d->>'index_electricite')::numeric
        );
      when 'CONTRAT_ARCHIVER' then
        perform public.supprimer_contrat_immobilier(
          (v_d->>'contrat_id')::uuid
        );
      when 'PAIEMENT_ENREGISTRER' then
        perform public.enregistrer_paiement_immobilier(
          (v_d->>'cle_operation')::uuid, v_action.proprietaire_id,
          (v_d->>'locataire_id')::uuid, (v_d->>'logement_id')::uuid,
          nullif(v_d->>'echeance_id','')::uuid,
          nullif(v_d->>'facture_id','')::uuid,
          v_d->>'nature', v_d->>'sens', (v_d->>'montant')::bigint,
          (v_d->>'date_paiement')::date,
          nullif(v_d->>'periode_debut','')::date,
          nullif(v_d->>'periode_fin','')::date,
          v_d->>'mode_paiement', v_d->>'reference_transaction',
          v_d->>'justificatif_path', v_d->>'observations',
          nullif(v_d->>'remboursement_de','')::uuid
        );
      when 'FACTURE_CREER' then
        if coalesce((v_d->>'type_contrat')::boolean, false) then
        perform public.creer_facture_type_contrat_immobiliere(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, v_d->>'nature', v_d->>'libelle',
          (v_d->>'date_limite')::date, (v_d->>'montant')::bigint,
          nullif(v_d->>'periode_debut','')::date,
          nullif(v_d->>'periode_fin','')::date,
          v_d->>'document_path', v_d->>'justificatif_path',
          coalesce((v_d->>'montant_recu')::bigint,0),
          nullif(v_d->>'date_paiement','')::date,
          coalesce(v_d->>'mode_paiement','ESPECE'),
          v_d->>'observations'
        );
        else
        perform public.creer_facture_immobiliere_avec_encaissement(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, v_d->>'nature', v_d->>'libelle',
          (v_d->>'date_limite')::date, (v_d->>'montant')::bigint,
          nullif(v_d->>'periode_debut','')::date,
          nullif(v_d->>'periode_fin','')::date,
          v_d->>'document_path', v_d->>'justificatif_path',
          coalesce((v_d->>'montant_recu')::bigint,0),
          nullif(v_d->>'date_paiement','')::date,
          coalesce(v_d->>'mode_paiement','ESPECE'),
          v_d->>'observations'
        );
        end if;
      when 'FACTURE_RECURRENTE_CREER' then
        perform public.creer_facture_recurrente_immobiliere(
          v_action.proprietaire_id, (v_d->>'locataire_id')::uuid,
          (v_d->>'logement_id')::uuid, (v_d->>'contrat_id')::uuid,
          v_d->>'nature', v_d->>'libelle',
          (v_d->>'premiere_occurrence')::date,
          (v_d->>'montant')::bigint, v_d->>'frequence',
          v_d->>'document_path'
        );
        perform public.generer_factures_recurrentes_immobilier(
          v_action.proprietaire_id
        );
      else
        raise exception using errcode = '22023',
          message = 'Type d’action immobilière non pris en charge.';
    end case;
    update public.immobilier_actions_gestionnaires set
      statut = 'VALIDEE', traitee_le = now(), traitee_par = v_employee
    where id = p_action_id;
  else
    update public.immobilier_actions_gestionnaires set
      statut = 'REFUSEE', traitee_le = now(), traitee_par = v_employee,
      motif_refus = nullif(btrim(p_motif), '')
    where id = p_action_id;
  end if;
end
$function$;

notify pgrst, 'reload schema';
