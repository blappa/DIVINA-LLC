create or replace function public.creer_nouveau_contrat_immobilier(
  p_proprietaire_id uuid,
  p_locataire_id uuid,
  p_date_debut date,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_montant_caution bigint,
  p_frequence text,
  p_montant_verse bigint,
  p_versement_confirme boolean,
  p_date_versement date,
  p_mode_paiement text,
  p_reference_versement text,
  p_index_eau numeric,
  p_index_electricite numeric,
  p_document_path text,
  p_logement_reprise uuid,
  p_justificatif_path text default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_logement uuid;
  v_contract uuid;
  v_interval integer;
  v_months integer;
  v_total_loyer bigint;
  v_sequence bigint;
  v_loyer_verse bigint;
  v_rest bigint;
  v_part bigint;
  v_due record;
  v_today date := (now() at time zone 'Africa/Douala')::date;
begin
  if auth.uid() is null or v_owner is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR')
    or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501',
      message = 'Accès immobilier autorisé requis.';
  end if;
  perform 1 from public.immobilier_locataires l
  where l.id = p_locataire_id and l.proprietaire_id = v_owner
    and l.archive is false and l.date_sortie is not null
    and p_date_debut > l.date_sortie for update;
  if not found then raise exception using errcode = '22023',
    message = 'Le nouveau contrat doit commencer après la clôture du profil.'; end if;
  if exists (select 1 from public.immobilier_v_factures f
    where f.proprietaire_id = v_owner and f.locataire_id = p_locataire_id
      and f.archive is false and f.montant_restant > 0) then
    raise exception using errcode = '22023', message = 'Réglez les factures ouvertes avant de créer le contrat.';
  end if;
  perform 1 from public.immobilier_logements u where u.id = p_logement_reprise
    and u.proprietaire_id = v_owner and u.archive is false and u.statut = 'DISPONIBLE' for update;
  if not found or exists (select 1 from public.immobilier_locataires l
    where l.logement_id = p_logement_reprise and l.archive is false and l.date_sortie is null) then
    raise exception using errcode = '22023', message = 'Le logement choisi n’est plus disponible.';
  end if;
  if p_justificatif_path is not null and split_part(p_justificatif_path,'/',1) <> v_owner::text then
    raise exception using errcode = '42501', message = 'Preuve de paiement invalide.';
  end if;
  v_logement := p_logement_reprise;
  update public.immobilier_locataires set logement_id = v_logement, date_sortie = null,
    statut_profil = 'ACTIF', updated_at = now() where id = p_locataire_id and proprietaire_id = v_owner;
  if nullif(btrim(p_document_path), '') is null
    or split_part(p_document_path, '/', 1) <> v_owner::text
    or p_date_debut is null or p_date_fin is null
    or p_date_fin < p_date_debut or p_premiere_echeance is null
    or p_date_versement is null or p_loyer_mensuel is null
    or p_loyer_mensuel <= 0 or p_montant_caution is null
    or p_montant_caution < 0 or p_montant_verse is null
    or p_montant_verse < p_montant_caution
    or p_index_eau is null or p_index_eau < 0
    or p_index_electricite is null or p_index_electricite < 0
    or p_mode_paiement not in ('ESPECE','MOMO') then
    raise exception using errcode = '22023',
      message = 'Document signé, dates et montants du contrat obligatoires.';
  end if;
  v_months := greatest(
    extract(year from age(p_date_fin + 1, p_date_debut))::integer * 12
    + extract(month from age(p_date_fin + 1, p_date_debut))::integer
    + case when extract(day from age(p_date_fin + 1, p_date_debut)) > 0
      then 1 else 0 end,
    1
  );
  v_interval := case p_frequence
    when 'BIMENSUELLE' then 2 when 'TRIMESTRIELLE' then 3
    when 'SEMESTRIELLE' then 6 when 'ANNUELLE' then 12
    when 'TOTALITE' then v_months else 1
  end;
  if p_frequence not in (
      'MENSUELLE','BIMENSUELLE','TRIMESTRIELLE','SEMESTRIELLE','ANNUELLE','TOTALITE'
    ) or (p_frequence <> 'TOTALITE' and v_interval > v_months)
    or (p_frequence <> 'TOTALITE' and
      (p_premiere_echeance < p_date_debut or p_premiere_echeance > p_date_fin))
    or (p_frequence = 'TOTALITE' and p_premiere_echeance <> p_date_fin) then
    raise exception using errcode = '22023',
      message = 'Dates ou séquence du contrat invalides.';
  end if;

  v_contract := public.creer_contrat_immobilier_avec_versement(
    v_owner, p_locataire_id, v_logement, p_date_debut, p_date_fin,
    p_premiere_echeance, p_loyer_mensuel, p_montant_caution, p_frequence,
    0, p_date_versement, p_mode_paiement, p_reference_versement,
    p_index_eau, p_index_electricite, false
  );
  select coalesce(sum(e.montant_attendu), 0)::bigint,
    coalesce((array_agg(e.montant_attendu order by e.date_limite))[1], 0)::bigint
  into v_total_loyer, v_sequence
  from public.immobilier_echeances e where e.contrat_id = v_contract;
  v_loyer_verse := p_montant_verse - p_montant_caution;
  if v_loyer_verse < v_sequence then
    raise exception using errcode = '22023',
      message = 'Le versement doit couvrir la caution et au moins une séquence du contrat.';
  end if;
  if v_loyer_verse > v_total_loyer then
    raise exception using errcode = '22023',
      message = 'Après déduction de la caution, le versement dépasse le loyer total prévu au contrat.';
  end if;

  update public.immobilier_contrats set
    document_path = btrim(p_document_path),
    versement_initial_annonce = p_montant_verse,
    date_versement_initial = p_date_versement,
    versement_initial_confirme = coalesce(p_versement_confirme, false),
    updated_at = now()
  where id = v_contract and proprietaire_id = v_owner;
  update public.immobilier_locataires set
    date_entree = p_date_debut,
    date_sortie = case when p_date_fin < v_today then p_date_fin else null end,
    montant_caution = p_montant_caution,
    updated_at = now()
  where id = p_locataire_id and proprietaire_id = v_owner;

  if coalesce(p_versement_confirme, false) then
    if p_montant_caution > 0 then
      perform public.enregistrer_paiement_immobilier(
        p_cle_operation := gen_random_uuid(),
        p_proprietaire_id := v_owner,
        p_locataire_id := p_locataire_id,
        p_logement_id := v_logement,
        p_echeance_id := null,
        p_facture_id := null,
        p_nature := 'CAUTION',
        p_sens := 'ENTREE',
        p_montant := p_montant_caution,
        p_date_paiement := p_date_versement,
        p_periode_debut := null,
        p_periode_fin := null,
        p_mode_paiement := p_mode_paiement,
        p_reference_transaction := p_reference_versement,
        p_justificatif_path := p_justificatif_path,
        p_observations := 'Caution remboursable du contrat',
        p_remboursement_de := null
      );
    end if;
    v_rest := v_loyer_verse;
    for v_due in
      select e.id, e.montant_attendu from public.immobilier_echeances e
      where e.contrat_id = v_contract order by e.date_limite
    loop
      exit when v_rest <= 0;
      v_part := least(v_rest, v_due.montant_attendu);
      perform public.enregistrer_paiement_immobilier(
        p_cle_operation := gen_random_uuid(),
        p_proprietaire_id := v_owner,
        p_locataire_id := p_locataire_id,
        p_logement_id := v_logement,
        p_echeance_id := v_due.id,
        p_facture_id := null,
        p_nature := 'LOYER',
        p_sens := 'ENTREE',
        p_montant := v_part,
        p_date_paiement := p_date_versement,
        p_periode_debut := null,
        p_periode_fin := null,
        p_mode_paiement := p_mode_paiement,
        p_reference_transaction := p_reference_versement,
        p_justificatif_path := p_justificatif_path,
        p_observations := 'Versement initial du contrat',
        p_remboursement_de := null
      );
      v_rest := v_rest - v_part;
    end loop;
  end if;
  update public.immobilier_logements set
    statut = 'OCCUPE',
    updated_at = now()
  where id = v_logement and proprietaire_id = v_owner;
  return v_contract;
end
$function$;
revoke all on function public.creer_nouveau_contrat_immobilier(uuid,uuid,date,date,date,bigint,bigint,text,bigint,boolean,date,text,text,numeric,numeric,text,uuid,text) from public, anon, authenticated;
grant execute on function public.creer_nouveau_contrat_immobilier(uuid,uuid,date,date,date,bigint,bigint,text,bigint,boolean,date,text,text,numeric,numeric,text,uuid,text) to authenticated;
notify pgrst, 'reload schema';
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
  v_d jsonb;
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or public.current_employe_role() <> 'PROPRIETAIRE'
    or p_accepter is null then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut traiter une action du gestionnaire.';
  end if;
  select a.* into v_action
  from public.immobilier_actions_gestionnaires a
  where a.id = p_action_id
    and a.proprietaire_id = v_employee
    and a.statut = 'EN_ATTENTE_PROPRIETAIRE'
  for update;
  if not found or not app_private.immobilier_peut_gerer(v_action.proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Cette action n’est plus en attente ou est inaccessible.';
  end if;

  if p_accepter then
    v_d := v_action.donnees;
    case v_action.type_action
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
