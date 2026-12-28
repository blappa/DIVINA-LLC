create table public.immobilier_annonces (
  id uuid primary key default gen_random_uuid(),
  proprietaire_id uuid not null references public.employes(id) on delete restrict,
  categorie text not null check (categorie in ('ANNONCE','NOTIFICATION','AUTRE')),
  libelle text not null check (length(btrim(libelle)) between 1 and 200),
  description text not null default '', document_path text,
  cree_par uuid not null references public.employes(id) on delete restrict,
  created_at timestamptz not null default now()
);
create index immobilier_annonces_owner_date_idx on public.immobilier_annonces(proprietaire_id, created_at desc);
create table app_private.immobilier_annonces_lectures (
  annonce_id uuid not null references public.immobilier_annonces(id) on delete cascade,
  employe_id uuid not null references public.employes(id) on delete cascade,
  lue_le timestamptz not null default now(), primary key (annonce_id, employe_id)
);
alter table public.immobilier_annonces enable row level security;
alter table app_private.immobilier_annonces_lectures enable row level security;
revoke all on public.immobilier_annonces, app_private.immobilier_annonces_lectures from public, anon, authenticated;

create function public.lister_annonces_immobilier(p_proprietaire_id uuid)
returns table(id uuid, proprietaire_id uuid, categorie text, libelle text, description text,
  document_path text, cree_par uuid, created_at timestamptz, lue boolean, peut_marquer boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or not app_private.immobilier_autorise_proprietaire(p_proprietaire_id) then
    raise exception 'Accès immobilier refusé.' using errcode = '42501';
  end if;
  return query select a.id,a.proprietaire_id,a.categorie,a.libelle,a.description,a.document_path,
    a.cree_par,a.created_at, (r.annonce_id is not null), (public.current_employe_role() = 'PROPRIETAIRE' and public.current_employe_id() = a.proprietaire_id)
  from public.immobilier_annonces a
  left join app_private.immobilier_annonces_lectures r on r.annonce_id=a.id and r.employe_id=a.proprietaire_id
  where a.proprietaire_id=p_proprietaire_id order by a.created_at desc,a.id desc;
end $$;
revoke all on function public.lister_annonces_immobilier(uuid) from public, anon;
grant execute on function public.lister_annonces_immobilier(uuid) to authenticated;

create function public.creer_annonce_immobilier(p_proprietaire_id uuid,p_categorie text,p_libelle text,p_description text,p_document_path text)
returns uuid language plpgsql security definer set search_path = '' as $$
declare v_id uuid; v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employee is null or not app_private.immobilier_peut_gerer(p_proprietaire_id) then
    raise exception 'Création réservée au propriétaire ou à l’administrateur.' using errcode='42501'; end if;
  if p_categorie not in ('ANNONCE','NOTIFICATION','AUTRE') or nullif(btrim(p_libelle),'') is null
    or length(btrim(p_libelle)) > 200 or (p_document_path is not null and split_part(p_document_path,'/',1) <> p_proprietaire_id::text) then
    raise exception 'Libellé, catégorie ou document invalide.' using errcode='22023'; end if;
  insert into public.immobilier_annonces(proprietaire_id,categorie,libelle,description,document_path,cree_par)
    values(p_proprietaire_id,p_categorie,btrim(p_libelle),coalesce(btrim(p_description),''),p_document_path,v_employee) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.creer_annonce_immobilier(uuid,text,text,text,text) from public, anon;
grant execute on function public.creer_annonce_immobilier(uuid,text,text,text,text) to authenticated;

create function public.lire_annonce_immobilier(p_annonce_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare v_owner uuid; v_employee uuid := public.current_employe_id();
begin
  select a.proprietaire_id into v_owner from public.immobilier_annonces a where a.id=p_annonce_id;
  if auth.uid() is null or v_employee is null or v_owner is null
    or public.current_employe_role() <> 'PROPRIETAIRE' or v_employee <> v_owner
    or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception 'Seul le propriétaire peut marquer cet élément comme lu.' using errcode='42501'; end if;
  insert into app_private.immobilier_annonces_lectures(annonce_id,employe_id) values(p_annonce_id,v_employee)
    on conflict(annonce_id,employe_id) do nothing;
end $$;
revoke all on function public.lire_annonce_immobilier(uuid) from public, anon;
grant execute on function public.lire_annonce_immobilier(uuid) to authenticated;

create or replace function public.soumettre_action_immobilier_gestionnaire(
  p_proprietaire_id uuid,
  p_type_action text,
  p_titre text,
  p_details text,
  p_donnees jsonb
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_gestionnaire uuid := public.current_employe_id();
  v_id uuid;
begin
  if auth.uid() is null or v_role <> 'GESTIONNAIRE'
    or v_gestionnaire is null
    or not app_private.immobilier_autorise_proprietaire(p_proprietaire_id)
    or nullif(btrim(p_titre), '') is null
    or jsonb_typeof(p_donnees) <> 'object'
    or p_type_action is null or p_type_action not in (
      'IMMEUBLE_CREER','IMMEUBLE_MODIFIER','IMMEUBLE_ARCHIVER',
      'LOGEMENT_CREER','LOGEMENT_MODIFIER','LOGEMENT_ARCHIVER','LOGEMENT_STATUT',
      'LOCATAIRE_CREER','LOCATAIRE_MODIFIER','LOCATAIRE_ARCHIVER',
      'LOCATAIRE_CLOTURER','ANNONCE_CREER',
      'DOCUMENT_AJOUTER','DOCUMENT_SUPPRIMER','CONTRAT_DOCUMENT_RETIRER',
      'CONTRAT_CREER','CONTRAT_INITIAL','CONTRAT_PROLONGER',
      'CONTRAT_MODIFIER','CONTRAT_ARCHIVER','PAIEMENT_ENREGISTRER',
      'FACTURE_CREER','FACTURE_RECURRENTE_CREER'
    ) then
    raise exception using errcode = '42501',
      message = 'Action immobilière gestionnaire non autorisée.';
  end if;
  insert into public.immobilier_actions_gestionnaires (
    proprietaire_id, gestionnaire_id, type_action, titre, details, donnees
  ) values (
    p_proprietaire_id, v_gestionnaire, p_type_action,
    left(btrim(p_titre), 160), left(coalesce(p_details, ''), 2000), p_donnees
  ) returning id into v_id;
  return v_id;
end
$function$;
revoke all on function public.soumettre_action_immobilier_gestionnaire(
  uuid, text, text, text, jsonb
) from public, anon;
grant execute on function public.soumettre_action_immobilier_gestionnaire(
  uuid, text, text, text, jsonb
) to authenticated;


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
revoke all on function public.traiter_action_immobilier_gestionnaire(
  uuid, boolean, text, bigint
) from public, anon;
grant execute on function public.traiter_action_immobilier_gestionnaire(
  uuid, boolean, text, bigint
) to authenticated;
notify pgrst, 'reload schema';
