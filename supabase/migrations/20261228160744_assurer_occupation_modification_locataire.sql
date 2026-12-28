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
    if v_loc.date_sortie is not null then raise exception 'Un profil clôturé ne peut pas changer de logement.' using errcode = '22023'; end if;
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
  if p_logement_id is distinct from v_loc.logement_id then
    update public.immobilier_logements set statut = 'OCCUPE', updated_at = now()
      where id = p_logement_id and proprietaire_id = v_loc.proprietaire_id;
    update public.immobilier_logements u set statut = 'DISPONIBLE', updated_at = now()
      where u.id = v_loc.logement_id and u.proprietaire_id = v_loc.proprietaire_id and u.statut = 'OCCUPE'
        and not exists (select 1 from public.immobilier_locataires l where l.logement_id = u.id and l.archive is false and l.date_sortie is null);
  end if;
end $$;
