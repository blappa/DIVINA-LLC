-- ============================================================================
-- BUG 4: Allow proprietaire to request and decide on returns
-- 
-- Problem: The proprietaire was unable to request returns or validate them
-- Solution: Allow proprietaire role to call demander_retour_commande_vente
--          and terminer_impression_retour_commande_vente
-- ============================================================================

create or replace function public.demander_retour_commande_vente(
  p_commande_id uuid,
  p_motif text,
  p_photos jsonb
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_nombre integer;
  v_modifiees integer;
begin
  -- Allow PROPRIETAIRE, GESTIONNAIRE, or VENDEUR
  if v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if nullif(btrim(p_motif), '') is null
    or jsonb_typeof(p_photos) is distinct from 'array' then
    raise exception using errcode = '22023',
      message = 'Motif et photos des articles obligatoires';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null or v_commande.statut <> 'LIVREE' then
    raise exception using errcode = '42501',
      message = 'Seul un employé affecté peut demander le retour de cette vente livrée';
  end if;

  -- For proprietaire or gestionnaire role, allow without assignment check
  -- For other roles, check if assigned
  if v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE')
    and not exists (
      select 1 from public.commandes_vente_assignees as a
      where a.commande_id = p_commande_id
        and a.employe_id = v_employe_id
    ) then
    raise exception using errcode = '42501',
      message = 'Seul un employé affecté peut demander le retour de cette vente livrée';
  end if;

  select count(*) into v_nombre
  from public.commandes_vente_lignes as l
  where l.commande_id = p_commande_id;
  if v_nombre = 0 or jsonb_array_length(p_photos) <> v_nombre then
    raise exception using errcode = '22023',
      message = 'Ajoutez une photo de retour pour chaque article';
  end if;

  update public.commandes_vente_lignes as l
  set photo_retour_url = p.photo
  from (
    select
      (value ->> 'ligne_id')::uuid as ligne_id,
      nullif(btrim(value ->> 'photo'), '') as photo
    from jsonb_array_elements(p_photos)
  ) as p
  where l.id = p.ligne_id
    and l.commande_id = p_commande_id
    and p.photo like format(
      'retours/%s/%s/%%',
      p_commande_id,
      l.id
    );
  get diagnostics v_modifiees = row_count;
  if v_modifiees <> v_nombre
    or exists (
      select 1 from public.commandes_vente_lignes as l
      where l.commande_id = p_commande_id and l.photo_retour_url is null
    ) then
    raise exception using errcode = '22023',
      message = 'Une ou plusieurs photos de retour sont invalides';
  end if;

  update public.commandes_vente
  set statut = 'RETOUR_DEMANDE',
      motif_retour = btrim(p_motif),
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select e.id, v_commande.id, 'RETOUR_A_VALIDER',
    format('La demande de retour %s attend votre validation.', v_commande.reference)
  from public.employes as e
  where e.actif is true and e.role = 'PROPRIETAIRE';
end
$function$;

create or replace function public.terminer_impression_retour_commande_vente(
  p_commande_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_employe_id uuid := public.current_employe_id();
  v_commande public.commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
  v_nombre integer;
begin
  -- Allow PROPRIETAIRE, GESTIONNAIRE, or VENDEUR
  if public.current_employe_role() not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR')
    or v_employe_id is null then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select c.* into v_commande
  from public.commandes_vente as c
  where c.id = p_commande_id
  for update;
  if v_commande.id is null
    or v_commande.statut <> 'IMPRESSION_CODE_BARRE'
    or (
      public.current_employe_role() not in ('PROPRIETAIRE', 'GESTIONNAIRE')
      and not exists (
        select 1 from public.commandes_vente_assignees as a
        where a.commande_id = p_commande_id
          and a.employe_id = v_employe_id
      )
    ) then
    raise exception using errcode = '42501',
      message = 'Cette commande ne vous est pas affectée pour impression';
  end if;
  if exists (
    select 1 from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
      and l.photo_retour_url is null
  ) then
    raise exception using errcode = '22023',
      message = 'Une étiquette ou une photo de retour est manquante';
  end if;

  perform a.id
  from public.articles as a
  join public.commandes_vente_lignes as l on l.article_id = a.id
  where l.commande_id = p_commande_id
  order by a.id
  for update of a;

  for v_ligne in
    select l.*
    from public.commandes_vente_lignes as l
    where l.commande_id = p_commande_id
    order by l.article_id
  loop
    update public.articles
    set quantite = quantite + v_ligne.quantite,
        updated_at = now()
    where id = v_ligne.article_id;
    get diagnostics v_nombre = row_count;
    if v_nombre <> 1 then
      raise exception using errcode = 'P0002', message = 'Article introuvable';
    end if;

    insert into public.mouvements_stock (
      article_id, employe_id, type, variation, reference_type, reference_id, motif
    )
    values (
      v_ligne.article_id, v_employe_id, 'ANNULATION', v_ligne.quantite,
      'RETOUR_COMMANDE_VENTE', p_commande_id,
      format('Retour confirmé après impression des étiquettes : %s', v_commande.reference)
    );
  end loop;

  update public.ventes
  set annulee_le = now()
  where commande_vente_id = p_commande_id and annulee_le is null;

  update public.commandes_vente
  set statut = 'ANNULEE',
      annulee_le = now(),
      updated_at = now()
  where id = p_commande_id
  returning * into v_commande;

  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select e.id, v_commande.id, 'RETOUR_TERMINE',
    format('La vente %s est annulée et le stock a été réintégré.', v_commande.reference)
  from public.employes as e
  where e.actif is true and e.role in ('PROPRIETAIRE', 'GESTIONNAIRE');

  return jsonb_build_object(
    'id', v_commande.id,
    'reference', v_commande.reference,
    'statut', v_commande.statut
  );
end
$function$;
