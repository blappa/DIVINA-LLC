drop trigger if exists proposer_commande_livraison_apres_creation
  on public.commandes_vente;
drop trigger if exists proposer_commande_livraison_apres_validation
  on public.commandes_vente;

create or replace function public.valider_commande_vente(
  p_commande_id uuid,
  p_frais_livraison integer,
  p_lignes jsonb,
  p_assignees uuid[]
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_prix integer;
  v_total bigint := 0;
  v_nb_assignees integer;
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or public.current_employe_id() is null then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_frais_livraison is null or p_frais_livraison < 0
    or coalesce(array_length(p_assignees, 1), 0) = 0 then
    raise exception using errcode = '22023', message = 'Informations de validation invalides';
  end if;
  if jsonb_typeof(p_lignes) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Liste des prix invalide';
  end if;
  if jsonb_array_length(p_lignes) = 0 then
    raise exception using errcode = '22023', message = 'Liste des prix vide';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null or v_commande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000',
      message = 'Cette commande n’attend pas une validation';
  end if;

  select count(*) into v_nb_assignees
  from (
    select distinct assigned.id
    from unnest(p_assignees) as assigned(id)
    join public.employes as e on e.id = assigned.id
    where e.actif is true and e.role in ('GESTIONNAIRE', 'VENDEUR')
  ) as valid_assignees;
  if v_nb_assignees <> (
    select count(distinct assigned.id)
    from unnest(p_assignees) as assigned(id)
  ) then
    raise exception using errcode = '22023',
      message = 'Affectez uniquement des gestionnaires ou vendeurs actifs';
  end if;

  if jsonb_array_length(p_lignes) <> (
    select count(*) from public.commandes_vente_lignes
    where commande_id = p_commande_id
  ) then
    raise exception using errcode = '22023',
      message = 'Les prix de toutes les lignes doivent être fournis';
  end if;

  for v_ligne in
    select l.* from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
    order by l.id
    for update
  loop
    select (j.value ->> 'prix_unitaire')::integer into v_prix
    from jsonb_array_elements(p_lignes) as j(value)
    where j.value ->> 'id' = v_ligne.id::text;
    if v_prix is null or v_prix < 0 then
      raise exception using errcode = '22023',
        message = format('Prix invalide pour %s', v_ligne.produit);
    end if;
    if v_prix::bigint * v_ligne.quantite > 2147483647 then
      raise exception using errcode = '22003',
        message = format('Total trop élevé pour %s', v_ligne.produit);
    end if;
    update public.commandes_vente_lignes
    set prix_unitaire = v_prix,
        total = (v_prix::bigint * quantite)::integer
    where id = v_ligne.id;
    v_total := v_total + v_prix::bigint * v_ligne.quantite;
  end loop;

  if v_total + p_frais_livraison::bigint > 2147483647 then
    raise exception using errcode = '22003', message = 'Total de commande trop élevé';
  end if;
  insert into public.commandes_vente_assignees (commande_id, employe_id)
  select p_commande_id, assigned.id
  from (select distinct unnest(p_assignees) as id) as assigned
  on conflict do nothing;

  update public.commandes_vente
  set statut = 'EN_ATTENTE',
      assigne_a = p_assignees[1],
      montant_marchandise = v_total::integer,
      frais_livraison = p_frais_livraison,
      total = v_total::integer + p_frais_livraison,
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select e.id, v_commande.id, 'COMMANDE_A_LIVRER',
    format('La commande %s est validée et attend son envoi en livraison.', v_commande.reference)
  from public.employes as e
  where e.actif is true
    and e.id in (
      select distinct assigned.id from unnest(p_assignees) as assigned(id)
    );

  return jsonb_build_object(
    'id', v_commande.id,
    'reference', v_commande.reference,
    'statut', v_commande.statut,
    'montant_marchandise', v_commande.montant_marchandise,
    'frais_livraison', v_commande.frais_livraison,
    'total', v_commande.total
  );
end
$function$;