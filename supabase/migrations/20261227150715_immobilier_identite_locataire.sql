alter table public.immobilier_locataires
  add column numero_carte_identite text,
  add column date_delivrance_carte date,
  add column lieu_delivrance_carte text,
  add column lieu_travail text,
  add column fonction text;

create function public.verifier_identite_nouveau_locataire()
returns trigger language plpgsql set search_path = '' as $function$
begin
  if nullif(btrim(new.numero_carte_identite), '') is null
    or new.date_delivrance_carte is null
    or nullif(btrim(new.lieu_delivrance_carte), '') is null then
    raise exception using errcode = '22023',
      message = 'Le numéro, la date et le lieu de délivrance de la carte d’identité sont obligatoires.';
  end if;
  return new;
end
$function$;

create trigger immobilier_locataire_identite_obligatoire
before insert on public.immobilier_locataires
for each row execute function public.verifier_identite_nouveau_locataire();

create or replace function public.creer_locataire_avec_contrat_immobilier(
  p_proprietaire_id uuid,
  p_logement_id uuid,
  p_prenom text,
  p_nom text,
  p_telephone text,
  p_whatsapp text,
  p_email text,
  p_montant_caution bigint,
  p_date_entree date,
  p_date_fin date,
  p_premiere_echeance date,
  p_loyer_mensuel bigint,
  p_frequence text,
  p_montant_verse bigint,
  p_versement_confirme boolean,
  p_date_versement date,
  p_mode_paiement text,
  p_reference_versement text,
  p_index_eau numeric,
  p_index_electricite numeric,
  p_numero_carte_identite text,
  p_date_delivrance_carte date,
  p_lieu_delivrance_carte text,
  p_lieu_travail text,
  p_fonction text
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_tenant uuid;
  v_contract uuid;
begin
  if auth.uid() is null or v_owner is null
    or v_role not in ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR')
    or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501',
      message = 'Accès immobilier autorisé requis.';
  end if;
  if p_logement_id is null or nullif(btrim(p_prenom), '') is null
    or nullif(btrim(p_nom), '') is null or p_date_entree is null
    or p_montant_caution is null or p_montant_caution < 0 then
    raise exception using errcode = '22023',
      message = 'Identité du locataire et caution invalides.';
  end if;
  perform 1 from public.immobilier_logements g
  where g.id = p_logement_id and g.proprietaire_id = v_owner
    and g.archive is false and g.statut = 'DISPONIBLE'
  for update;
  if not found then
    raise exception using errcode = '23503',
      message = 'Choisissez un logement disponible.';
  end if;
  if exists (
    select 1 from public.immobilier_locataires l
    where l.proprietaire_id = v_owner and l.logement_id = p_logement_id
      and l.archive is false and l.date_sortie is null
  ) then
    raise exception using errcode = '23505',
      message = 'Ce logement a déjà un locataire actif.';
  end if;
  insert into public.immobilier_locataires (
    proprietaire_id, logement_id, prenom, nom, telephone, whatsapp, email,
    montant_caution, date_entree, cree_par, numero_carte_identite,
    date_delivrance_carte, lieu_delivrance_carte, lieu_travail, fonction
  ) values (
    v_owner, p_logement_id, btrim(p_prenom), btrim(p_nom),
    coalesce(btrim(p_telephone), ''), coalesce(btrim(p_whatsapp), ''),
    coalesce(btrim(p_email), ''), p_montant_caution, p_date_entree, v_employee,
    btrim(p_numero_carte_identite), p_date_delivrance_carte,
    btrim(p_lieu_delivrance_carte), nullif(btrim(p_lieu_travail), ''),
    nullif(btrim(p_fonction), '')
  ) returning id into v_tenant;
  v_contract := public.creer_contrat_immobilier_avec_versement(
    v_owner, v_tenant, p_logement_id, p_date_entree, p_date_fin,
    p_premiere_echeance, p_loyer_mensuel, p_montant_caution, p_frequence,
    p_montant_verse, p_date_versement, p_mode_paiement,
    p_reference_versement, p_index_eau, p_index_electricite,
    coalesce(p_versement_confirme, false)
  );
  update public.immobilier_logements set statut = 'OCCUPE', updated_at = now()
  where id = p_logement_id and proprietaire_id = v_owner;
  return v_tenant;
end
$function$;

revoke all on function public.creer_locataire_avec_contrat_immobilier(
  uuid, uuid, text, text, text, text, text, bigint, date, date, date,
  bigint, text, bigint, boolean, date, text, text, numeric, numeric,
  text, date, text, text, text
) from public, anon;
grant execute on function public.creer_locataire_avec_contrat_immobilier(
  uuid, uuid, text, text, text, text, text, bigint, date, date, date,
  bigint, text, bigint, boolean, date, text, text, numeric, numeric,
  text, date, text, text, text
) to authenticated;
