create or replace function public.modifier_profil_locataire_immobilier(
  p_locataire_id uuid, p_prenom text, p_nom text, p_telephone text,
  p_whatsapp text, p_email text, p_montant_caution bigint, p_date_entree date,
  p_logement_id uuid, p_numero_carte_identite text, p_date_delivrance_carte date,
  p_lieu_delivrance_carte text, p_lieu_travail text, p_fonction text
) returns void language plpgsql security definer set search_path = '' as $$
declare v_loc public.immobilier_locataires%rowtype;
begin
  if auth.uid() is null or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception 'Modification réservée au propriétaire ou à l’administrateur.' using errcode = '42501';
  end if;
  select * into v_loc from public.immobilier_locataires where id = p_locataire_id and archive is false for update;
  if not found or not app_private.immobilier_peut_gerer(v_loc.proprietaire_id) then
    raise exception 'Locataire inaccessible.' using errcode = '42501';
  end if;
  if nullif(btrim(p_prenom),'') is null or nullif(btrim(p_nom),'') is null
    or p_date_entree is null or p_logement_id is null
    or nullif(btrim(p_numero_carte_identite),'') is null
    or p_date_delivrance_carte is null or p_date_delivrance_carte > (now() at time zone 'Africa/Douala')::date
    or nullif(btrim(p_lieu_delivrance_carte),'') is null
    or coalesce(p_montant_caution, v_loc.montant_caution, 0) < 0 then
    raise exception 'Informations du locataire invalides.' using errcode = '22023';
  end if;
  if p_logement_id is distinct from v_loc.logement_id then
    if exists (select 1 from public.immobilier_contrats c where c.locataire_id = v_loc.id) then
      raise exception 'Le logement ne peut pas être changé pour un locataire ayant un historique de contrat.' using errcode = '22023';
    end if;
    perform 1 from public.immobilier_logements u where u.id = p_logement_id
      and u.proprietaire_id = v_loc.proprietaire_id and u.archive is false and u.statut = 'DISPONIBLE' for update;
    if not found or exists (select 1 from public.immobilier_locataires l where l.logement_id = p_logement_id and l.archive is false and l.date_sortie is null and l.id <> v_loc.id) then
      raise exception 'Ce logement n’est plus disponible.' using errcode = '22023';
    end if;
  end if;
  update public.immobilier_locataires set prenom = btrim(p_prenom), nom = btrim(p_nom),
    telephone = coalesce(btrim(p_telephone),''), whatsapp = coalesce(btrim(p_whatsapp),''),
    email = coalesce(btrim(p_email),''), montant_caution = coalesce(p_montant_caution, montant_caution),
    date_entree = p_date_entree, logement_id = p_logement_id,
    numero_carte_identite = btrim(p_numero_carte_identite), date_delivrance_carte = p_date_delivrance_carte,
    lieu_delivrance_carte = btrim(p_lieu_delivrance_carte), lieu_travail = nullif(btrim(p_lieu_travail),''),
    fonction = nullif(btrim(p_fonction),''), updated_at = now()
  where id = v_loc.id;
end $$;
revoke all on function public.modifier_profil_locataire_immobilier(uuid,text,text,text,text,text,bigint,date,uuid,text,date,text,text,text) from public, anon;
grant execute on function public.modifier_profil_locataire_immobilier(uuid,text,text,text,text,text,bigint,date,uuid,text,date,text,text,text) to authenticated;

create or replace function public.actions_immobilier_en_attente()
returns table (id uuid, proprietaire_id uuid, gestionnaire_id uuid, type_action text,
  titre text, details text, donnees jsonb, statut text, motif_refus text,
  soumise_le timestamptz, traitee_le timestamptz)
language sql stable security definer set search_path = '' as $$
  select a.id,a.proprietaire_id,a.gestionnaire_id,a.type_action,a.titre,a.details,
    a.donnees,a.statut,a.motif_refus,a.soumise_le,a.traitee_le
  from public.immobilier_actions_gestionnaires a
  where a.statut = 'EN_ATTENTE_PROPRIETAIRE' and (
    (public.current_employe_role() = 'PROPRIETAIRE' and a.proprietaire_id = public.current_employe_id())
    or (public.current_employe_role() = 'ADMINISTRATEUR' and a.type_action = 'LOCATAIRE_MODIFIER'
      and app_private.immobilier_peut_gerer(a.proprietaire_id))
  ) order by a.soumise_le,a.id
$$;

create or replace function public.traiter_modification_locataire_immobilier(
  p_action_id uuid, p_accepter boolean, p_motif text default null
) returns void language plpgsql security definer set search_path = '' as $$
declare v_action public.immobilier_actions_gestionnaires%rowtype;
  v_loc public.immobilier_locataires%rowtype; d jsonb; v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or p_accepter is null or coalesce(public.current_employe_role(),'') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception 'Validation non autorisée.' using errcode = '42501';
  end if;
  select * into v_action from public.immobilier_actions_gestionnaires where id = p_action_id
    and type_action = 'LOCATAIRE_MODIFIER' and statut = 'EN_ATTENTE_PROPRIETAIRE' for update;
  if not found or not app_private.immobilier_peut_gerer(v_action.proprietaire_id)
    or (public.current_employe_role() = 'PROPRIETAIRE' and v_action.proprietaire_id <> v_employee) then
    raise exception 'Demande inaccessible ou déjà traitée.' using errcode = '42501';
  end if;
  d := v_action.donnees;
  if p_accepter then
    select * into v_loc from public.immobilier_locataires where id = (d->>'locataire_id')::uuid and proprietaire_id = v_action.proprietaire_id for update;
    if not found then raise exception 'Locataire introuvable.' using errcode = '23503'; end if;
    perform public.modifier_profil_locataire_immobilier(v_loc.id, d->>'prenom', d->>'nom', d->>'telephone', d->>'whatsapp', d->>'email',
      nullif(d->>'montant_caution','')::bigint, (d->>'date_entree')::date,
      coalesce(nullif(d->>'logement_id','')::uuid,v_loc.logement_id), coalesce(d->>'numero_carte_identite',v_loc.numero_carte_identite),
      coalesce(nullif(d->>'date_delivrance_carte','')::date,v_loc.date_delivrance_carte),
      coalesce(d->>'lieu_delivrance_carte',v_loc.lieu_delivrance_carte), coalesce(d->>'lieu_travail',v_loc.lieu_travail), coalesce(d->>'fonction',v_loc.fonction));
  end if;
  update public.immobilier_actions_gestionnaires set statut = case when p_accepter then 'VALIDEE' else 'REFUSEE' end,
    traitee_le = now(), traitee_par = v_employee, motif_refus = case when p_accepter then null else nullif(btrim(p_motif),'') end
  where id = p_action_id;
end $$;
revoke all on function public.traiter_modification_locataire_immobilier(uuid,boolean,text) from public, anon;
grant execute on function public.traiter_modification_locataire_immobilier(uuid,boolean,text) to authenticated;
notify pgrst, 'reload schema';
