update public.commandes_fournisseurs
set verrouillage_anticipe = false
where verrouillage_anticipe;

create or replace function public.creer_bon_simulation_petite_quantite(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb,
  p_taux_attendu numeric, p_simulation_id uuid, p_nouveau_debut date
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_resultat jsonb;
  v_nombre bigint;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' or p_nouveau_debut is null
    or p_nouveau_debut < (now() at time zone 'Africa/Douala')::date then
    raise exception using errcode = '22023', message = 'Choisissez une date de début valide';
  end if;
  select sum(l.quantite) into v_nombre
  from jsonb_to_recordset(p_lignes) as l(quantite integer);
  if v_nombre is null or v_nombre <= 0 or v_nombre >= 100 then
    raise exception using errcode = '22023',
      message = 'Cette option est réservée aux bons de moins de 100 unités';
  end if;
  v_resultat := public.creer_bon_fournisseur_simulation(
    p_fournisseur_id, p_date_prevue, p_lignes, p_taux_attendu, p_simulation_id
  );
  perform app_private.decaler_simulation_bon(p_simulation_id, p_nouveau_debut);
  return v_resultat;
end
$function$;

create or replace function public.modifier_bon_petite_quantite(
  p_commande_id uuid, p_version timestamptz, p_lignes jsonb, p_nouveau_debut date
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon public.commandes_fournisseurs%rowtype;
  v_ancien_total bigint;
  v_nouveau_total bigint;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Liste des articles invalide';
  end if;
  select * into v_bon from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if not found or v_bon.simulation_id is null then
    raise exception using errcode = '22023',
      message = 'Bon associé à une simulation introuvable';
  end if;
  select sum(qte_commandee) into v_ancien_total
  from public.commandes_fournisseurs_lignes where commande_id = p_commande_id;
  select sum(l.quantite) into v_nouveau_total
  from jsonb_to_recordset(p_lignes) as l(quantite integer);
  if v_ancien_total is null or v_ancien_total < 100
    or v_nouveau_total is null or v_nouveau_total <= 0 or v_nouveau_total >= 100 then
    raise exception using errcode = '22023',
      message = 'Le bon doit passer sous le seuil de 100 unités';
  end if;
  perform public.modifier_bon_fournisseur(p_commande_id, p_version, p_lignes);
  perform app_private.decaler_simulation_bon(v_bon.simulation_id, p_nouveau_debut);
end
$function$;

revoke all on function app_private.modifier_formulaire_simulation_famille(
  uuid, text, uuid, timestamptz, integer, date, date, text, boolean, jsonb, jsonb
) from public, anon, authenticated;

notify pgrst, 'reload schema';