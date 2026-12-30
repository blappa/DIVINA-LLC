alter table public.immobilier_annonces
  add column type_notification text
    check (type_notification is null or type_notification in ('LOCATAIRE', 'GLOBALE')),
  add column notification_immeuble_id uuid
    references public.immobilier_immeubles(id) on delete set null,
  add constraint immobilier_annonces_id_proprietaire_unique
    unique (id, proprietaire_id);

create table app_private.immobilier_notifications_locataires (
  id uuid primary key default gen_random_uuid(),
  annonce_id uuid not null,
  proprietaire_id uuid not null,
  locataire_id uuid not null,
  created_at timestamptz not null default now(),
  lue_le timestamptz,
  unique (annonce_id, locataire_id),
  foreign key (annonce_id, proprietaire_id)
    references public.immobilier_annonces(id, proprietaire_id) on delete cascade,
  foreign key (locataire_id, proprietaire_id)
    references public.immobilier_locataires(id, proprietaire_id) on delete cascade
);
create index immobilier_notifications_locataires_recipient_idx
  on app_private.immobilier_notifications_locataires(
    proprietaire_id, locataire_id, created_at desc
  );
alter table app_private.immobilier_notifications_locataires enable row level security;
revoke all on app_private.immobilier_notifications_locataires
  from public, anon, authenticated;

create function app_private.configurer_cibles_notification_immobilier(
  p_annonce_id uuid,
  p_type_notification text,
  p_immeuble_id uuid,
  p_locataire_ids uuid[]
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_proprietaire_id uuid;
  v_categorie text;
begin
  select a.proprietaire_id, a.categorie
  into v_proprietaire_id, v_categorie
  from public.immobilier_annonces a
  where a.id = p_annonce_id;
  if not found or v_categorie <> 'NOTIFICATION'
    or not app_private.immobilier_peut_gerer(v_proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Notification immobiliere inaccessible.';
  end if;
  if p_type_notification is null or p_type_notification not in ('LOCATAIRE', 'GLOBALE') then
    raise exception using errcode = '22023',
      message = 'Type de notification invalide.';
  end if;
  if p_type_notification = 'LOCATAIRE' then
    if p_immeuble_id is not null or coalesce(cardinality(p_locataire_ids), 0) = 0
      or exists (
        select 1 from unnest(p_locataire_ids) selected(id)
        where not exists (
          select 1 from public.immobilier_locataires l
          where l.id = selected.id
            and l.proprietaire_id = v_proprietaire_id and l.archive is false
        )
      ) then
      raise exception using errcode = '22023',
        message = 'Selection de locataires invalide.';
    end if;
    insert into app_private.immobilier_notifications_locataires(
      annonce_id, proprietaire_id, locataire_id
    )
    select p_annonce_id, v_proprietaire_id, l.id
    from public.immobilier_locataires l
    where l.proprietaire_id = v_proprietaire_id and l.archive is false
      and l.id = any(p_locataire_ids)
    on conflict (annonce_id, locataire_id) do nothing;
  else
    if p_immeuble_id is null or coalesce(cardinality(p_locataire_ids), 0) <> 0
      or not exists (
        select 1 from public.immobilier_immeubles i
        where i.id = p_immeuble_id
          and i.proprietaire_id = v_proprietaire_id and i.archive is false
      ) then
      raise exception using errcode = '22023',
        message = 'Immeuble de notification invalide.';
    end if;
    insert into app_private.immobilier_notifications_locataires(
      annonce_id, proprietaire_id, locataire_id
    )
    select p_annonce_id, v_proprietaire_id, l.id
    from public.immobilier_locataires l
    join public.immobilier_logements logement
      on logement.id = l.logement_id
      and logement.proprietaire_id = l.proprietaire_id
    where l.proprietaire_id = v_proprietaire_id and l.archive is false
      and l.date_sortie is null
      and logement.immeuble_id = p_immeuble_id
      and logement.archive is false
    on conflict (annonce_id, locataire_id) do nothing;
  end if;
  if not exists (
    select 1 from app_private.immobilier_notifications_locataires c
    where c.annonce_id = p_annonce_id
  ) then
    raise exception using errcode = '22023',
      message = 'Aucun locataire actif ne correspond a cette notification.';
  end if;
  update public.immobilier_annonces
  set type_notification = p_type_notification,
      notification_immeuble_id = case
        when p_type_notification = 'GLOBALE' then p_immeuble_id else null end
  where id = p_annonce_id;
end
$function$;
revoke all on function app_private.configurer_cibles_notification_immobilier(
  uuid, text, uuid, uuid[]
) from public, anon, authenticated;

create function public.creer_notification_locataires_immobilier(
  p_proprietaire_id uuid,
  p_libelle text,
  p_description text,
  p_document_path text,
  p_type_notification text,
  p_immeuble_id uuid,
  p_locataire_ids uuid[]
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_annonce_id uuid;
begin
  v_annonce_id := public.creer_annonce_immobilier(
    p_proprietaire_id, 'NOTIFICATION', p_libelle, p_description, p_document_path
  );
  perform app_private.configurer_cibles_notification_immobilier(
    v_annonce_id, p_type_notification, p_immeuble_id, p_locataire_ids
  );
  return v_annonce_id;
end
$function$;
revoke all on function public.creer_notification_locataires_immobilier(
  uuid, text, text, text, text, uuid, uuid[]
) from public, anon;
grant execute on function public.creer_notification_locataires_immobilier(
  uuid, text, text, text, text, uuid, uuid[]
) to authenticated;

drop function public.lister_annonces_immobilier(uuid);
create function public.lister_annonces_immobilier(p_proprietaire_id uuid)
returns table (
  id uuid, proprietaire_id uuid, categorie text, libelle text,
  description text, document_path text, cree_par uuid,
  created_at timestamptz, lue boolean, peut_marquer boolean,
  type_notification text, immeuble_id uuid, nombre_destinataires bigint
)
language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe_id is null
    or not app_private.immobilier_autorise_proprietaire(p_proprietaire_id) then
    raise exception using errcode = '42501',
      message = 'Acces immobilier refuse.';
  end if;
  return query
  select a.id, a.proprietaire_id, a.categorie, a.libelle,
    a.description, a.document_path, a.cree_par, a.created_at,
    (r.annonce_id is not null), true, a.type_notification,
    a.notification_immeuble_id, count(c.id)
  from public.immobilier_annonces a
  left join app_private.immobilier_annonces_lectures r
    on r.annonce_id = a.id and r.employe_id = v_employe_id
  left join app_private.immobilier_notifications_locataires c
    on c.annonce_id = a.id
  where a.proprietaire_id = p_proprietaire_id
  group by a.id, r.annonce_id
  order by a.created_at desc, a.id desc;
end
$function$;
revoke all on function public.lister_annonces_immobilier(uuid)
  from public, anon;
grant execute on function public.lister_annonces_immobilier(uuid)
  to authenticated;

create or replace function public.immobilier_notifications_locataire(
  p_locataire_id uuid
)
returns table (
  id uuid, proprietaire_id uuid, locataire_id uuid, evenement text,
  type_cible text, cible_id uuid, date_cible date, titre text,
  message text, created_at timestamptz, lue_le timestamptz,
  telephone text, whatsapp text
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or p_locataire_id is null then
    raise exception using errcode = '42501', message = 'Profil locataire requis.';
  end if;
  return query
  select n.id, n.proprietaire_id, l.id, n.evenement, n.type_cible,
    n.cible_id, n.date_cible, n.titre, n.message, n.created_at,
    lecture.lue_le, l.telephone, l.whatsapp
  from public.immobilier_notifications n
  left join public.immobilier_echeances e
    on n.type_cible = 'ECHEANCE' and e.id = n.cible_id
      and e.proprietaire_id = n.proprietaire_id
  left join public.immobilier_factures f
    on n.type_cible = 'FACTURE' and f.id = n.cible_id
      and f.proprietaire_id = n.proprietaire_id
  left join public.immobilier_contrats c
    on n.type_cible = 'CONTRAT' and c.id = n.cible_id
      and c.proprietaire_id = n.proprietaire_id
  join public.immobilier_locataires l
    on l.id = coalesce(e.locataire_id, f.locataire_id, c.locataire_id)
    and l.proprietaire_id = n.proprietaire_id
  left join public.immobilier_notifications_lectures lecture
    on lecture.notification_id = n.id
    and lecture.employe_id = public.current_employe_id()
  where l.id = p_locataire_id and n.suspendue is false
    and app_private.immobilier_autorise_proprietaire(n.proprietaire_id)
  union all
  select cible.id, a.proprietaire_id, l.id, 'NOTIFICATION', 'ANNONCE',
    a.id, a.created_at::date, a.libelle, a.description,
    cible.created_at, cible.lue_le, l.telephone, l.whatsapp
  from app_private.immobilier_notifications_locataires cible
  join public.immobilier_annonces a on a.id = cible.annonce_id
  join public.immobilier_locataires l
    on l.id = cible.locataire_id and l.proprietaire_id = cible.proprietaire_id
  where cible.locataire_id = p_locataire_id
    and a.categorie = 'NOTIFICATION'
    and app_private.immobilier_autorise_proprietaire(a.proprietaire_id)
  order by 10 desc;
end
$function$;
revoke all on function public.immobilier_notifications_locataire(uuid)
  from public, anon;
grant execute on function public.immobilier_notifications_locataire(uuid)
  to authenticated;

create or replace function public.marquer_notification_immobilier_lue(
  p_notification_id uuid
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
begin
  if auth.uid() is null or v_employee is null then
    raise exception using errcode = '42501', message = 'Profil employe requis.';
  end if;
  select n.proprietaire_id into v_owner
  from public.immobilier_notifications n where n.id = p_notification_id;
  if v_owner is not null then
    if not app_private.immobilier_autorise_proprietaire(v_owner) then
      raise exception using errcode = '42501', message = 'Notification inaccessible.';
    end if;
    insert into public.immobilier_notifications_lectures (
      notification_id, employe_id, lue_le
    ) values (p_notification_id, v_employee, now())
    on conflict (notification_id, employe_id) do update
      set lue_le = excluded.lue_le;
    return;
  end if;
  select c.proprietaire_id into v_owner
  from app_private.immobilier_notifications_locataires c
  where c.id = p_notification_id;
  if v_owner is null or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501', message = 'Notification inaccessible.';
  end if;
  update app_private.immobilier_notifications_locataires
  set lue_le = now()
  where id = p_notification_id and locataire_id is not null;
end
$function$;
revoke all on function public.marquer_notification_immobilier_lue(uuid)
  from public, anon;
grant execute on function public.marquer_notification_immobilier_lue(uuid)
  to authenticated;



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
        if v_d->>'categorie' = 'NOTIFICATION'
          and nullif(v_d->>'type_notification', '') is not null then
          perform app_private.configurer_cibles_notification_immobilier(
            v_annonce,
            v_d->>'type_notification',
            nullif(v_d->>'immeuble_id', '')::uuid,
            array(
              select value::uuid
              from jsonb_array_elements_text(
                coalesce(v_d->'locataire_ids', '[]'::jsonb)
              ) as selected(value)
            )
          );
        end if;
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
