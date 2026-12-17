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
  v_lignes jsonb;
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
  select coalesce(jsonb_agg(ligne.value order by ligne.ordre), '[]'::jsonb)
  into v_lignes
  from jsonb_array_elements(v_brouillon.donnees -> 'lignes')
    with ordinality as ligne(value, ordre)
  where not exists (
    select 1
    from jsonb_array_elements(
      coalesce(v_brouillon.donnees -> 'elements_import_manquants', '[]'::jsonb)
    ) as element(value)
    where element.value ->> 'type' = 'articleAbsentSelection'
      and btrim(element.value ->> 'code') = btrim(ligne.value ->> 'code')
  );
  if jsonb_array_length(v_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Ajoutez un article confirmé';
  end if;
  select coalesce(array_agg(value::uuid), '{}'::uuid[]) into v_assignees
  from jsonb_array_elements_text(coalesce(v_brouillon.donnees -> 'assignees', '[]'::jsonb));
  v_commande := app_private.creer_commande_vente_pour_employe(
    v_employe,
    v_brouillon.donnees ->> 'client',
    v_brouillon.donnees ->> 'telephone',
    v_brouillon.donnees ->> 'adresse',
    (v_brouillon.donnees ->> 'frais_livraison')::integer,
    v_lignes,
    v_assignees
  );
  update public.commandes_vente_lignes as l
  set photo_proposition_url = line.value ->> 'photo_proposition',
      photo_selection_client_url = line.value ->> 'photo_selection_client'
  from jsonb_array_elements(v_lignes) as line(value)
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