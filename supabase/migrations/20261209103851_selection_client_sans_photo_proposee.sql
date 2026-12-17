create or replace function app_private.verifier_photos_brouillon(p_id uuid, p_donnees jsonb)
returns void
language plpgsql
set search_path = ''
as $function$
declare
  v_ligne jsonb;
  v_cle text;
  v_chemin text;
  v_chemins text[] := '{}'::text[];
  v_selection_confirmee boolean;
begin
  if p_donnees ? 'selection_client_confirmee'
    and jsonb_typeof(p_donnees -> 'selection_client_confirmee') <> 'boolean' then
    raise exception using errcode = '22023', message = 'Confirmation invalide';
  end if;
  if p_donnees ? 'autoriser_elements_manquants'
    and jsonb_typeof(p_donnees -> 'autoriser_elements_manquants') <> 'boolean' then
    raise exception using errcode = '22023', message = 'Autorisation invalide';
  end if;
  v_selection_confirmee := coalesce(
    (p_donnees ->> 'selection_client_confirmee')::boolean, false
  );
  if v_selection_confirmee and jsonb_array_length(p_donnees -> 'lignes') = 0 then
    raise exception using errcode = '22023', message = 'La sélection est vide';
  end if;
  for v_ligne in select value from jsonb_array_elements(p_donnees -> 'lignes')
  loop
    if jsonb_typeof(v_ligne) is distinct from 'object' then
      raise exception using errcode = '22023', message = 'Article invalide';
    end if;
    foreach v_cle in array array['photo_proposition', 'photo_selection_client']
    loop
      if v_ligne ? v_cle and jsonb_typeof(v_ligne -> v_cle) <> 'string' then
        raise exception using errcode = '22023', message = 'Photo invalide';
      end if;
      v_chemin := v_ligne ->> v_cle;
      if v_chemin is null then
        if v_selection_confirmee and v_cle = 'photo_selection_client' then
          raise exception using errcode = '22023',
            message = 'Chaque article confirmé doit avoir une photo du client';
        end if;
        continue;
      end if;
      if v_chemin !~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,100}[.]jpg$'
        or split_part(v_chemin, '/', 1) <> p_id::text
        or v_chemin = any(v_chemins)
        or not exists (
          select 1 from storage.objects as o
          where o.bucket_id = 'brouillons-vente' and o.name = v_chemin
        ) then
        raise exception using errcode = '22023',
          message = 'Photo du brouillon introuvable ou invalide';
      end if;
      v_chemins := array_append(v_chemins, v_chemin);
    end loop;
  end loop;
  if p_donnees ? 'elements_import_manquants' then
    if jsonb_typeof(p_donnees -> 'elements_import_manquants') <> 'array'
      or jsonb_array_length(p_donnees -> 'elements_import_manquants') > 500 then
      raise exception using errcode = '22023', message = 'Éléments non importés invalides';
    end if;
    for v_ligne in select value from jsonb_array_elements(p_donnees -> 'elements_import_manquants')
    loop
      if jsonb_typeof(v_ligne) is distinct from 'object'
        or (v_ligne ? 'photo' and jsonb_typeof(v_ligne -> 'photo') <> 'string') then
        raise exception using errcode = '22023', message = 'Photo non importée invalide';
      end if;
      v_chemin := v_ligne ->> 'photo';
      if v_chemin is null then continue; end if;
      if v_chemin !~ '^[0-9a-f-]{36}/[A-Za-z0-9_-]{1,100}[.]jpg$'
        or split_part(v_chemin, '/', 1) <> p_id::text
        or v_chemin = any(v_chemins)
        or not exists (
          select 1 from storage.objects as o
          where o.bucket_id = 'brouillons-vente' and o.name = v_chemin
        ) then
        raise exception using errcode = '22023',
          message = 'Photo non importée introuvable ou invalide';
      end if;
      v_chemins := array_append(v_chemins, v_chemin);
    end loop;
  end if;
end
$function$;

create or replace function public.soumettre_brouillon_vente(p_id uuid, p_version integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_brouillon public.brouillons_vente%rowtype;
  v_role_createur text;
  v_commande jsonb;
  v_assignees uuid[];
begin
  if v_employe is null or v_role is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_brouillon
  from public.brouillons_vente
  where id = p_id and cree_par = v_employe for update;
  if v_brouillon.id is null then
    raise exception using errcode = '42501', message = 'Brouillon inaccessible';
  end if;
  if v_brouillon.commande_id is not null then
    raise exception using errcode = '55000', message = 'Ce brouillon a déjà été soumis';
  end if;
  if p_version is distinct from v_brouillon.version then
    raise exception using errcode = '40001',
      message = 'Le brouillon a été modifié. Actualisez-le avant de continuer';
  end if;
  select role into v_role_createur from public.employes
  where id = v_brouillon.cree_par and actif is true;
  if v_role_createur is distinct from v_brouillon.role_creation then
    raise exception using errcode = '55000',
      message = 'Le créateur est inactif ou son rôle a changé';
  end if;
  perform app_private.verifier_photos_brouillon(v_brouillon.id, v_brouillon.donnees);
  if jsonb_array_length(coalesce(v_brouillon.donnees -> 'elements_import_manquants', '[]'::jsonb)) > 0
    and coalesce((v_brouillon.donnees ->> 'autoriser_elements_manquants')::boolean, false) is not true then
    raise exception using errcode = '22023',
      message = 'Résolvez les éléments non importés ou autorisez explicitement la commande';
  end if;
  select coalesce(array_agg(value::uuid), '{}'::uuid[]) into v_assignees
  from jsonb_array_elements_text(coalesce(v_brouillon.donnees -> 'assignees', '[]'::jsonb));
  v_commande := app_private.creer_commande_vente_pour_employe(
    v_employe,
    v_brouillon.donnees ->> 'client',
    v_brouillon.donnees ->> 'telephone',
    v_brouillon.donnees ->> 'adresse',
    (v_brouillon.donnees ->> 'frais_livraison')::integer,
    v_brouillon.donnees -> 'lignes',
    v_assignees
  );
  update public.commandes_vente_lignes as l
  set photo_proposition_url = line.value ->> 'photo_proposition',
      photo_selection_client_url = line.value ->> 'photo_selection_client'
  from jsonb_array_elements(v_brouillon.donnees -> 'lignes') as line(value)
  where l.commande_id = (v_commande ->> 'id')::uuid
    and l.code = btrim(line.value ->> 'code');
  update public.brouillons_vente
  set commande_id = (v_commande ->> 'id')::uuid,
      version = version + 1,
      modifie_le = now()
  where id = p_id;
  return v_commande;
end
$function$;