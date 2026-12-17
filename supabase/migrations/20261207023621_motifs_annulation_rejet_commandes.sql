alter table public.commandes_vente
  drop constraint commandes_vente_statut_check;
alter table public.commandes_vente
  add constraint commandes_vente_statut_check check (statut in (
    'A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON', 'LIVREE',
    'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'ANNULEE', 'RETOURNEE', 'REJETEE'
  ));

alter table public.commandes_vente_modifications
  add column action text not null default 'MODIFICATION'
    check (action in ('MODIFICATION', 'REJET', 'ANNULATION')),
  add column motif text;

create or replace function public.get_livraison_commande_vente(p_commande_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_livraison public.livraisons_commandes_vente%rowtype;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select l.* into v_livraison
  from public.livraisons_commandes_vente l
  where l.commande_id = p_commande_id
    and (public.current_employe_role() in ('PROPRIETAIRE', 'GESTIONNAIRE')
      or l.livreur_id = public.current_employe_id()
      or exists (select 1 from public.commandes_vente_assignees a
        where a.commande_id = p_commande_id and a.employe_id = public.current_employe_id()));
  if v_livraison.commande_id is null then return null; end if;
  return jsonb_build_object(
    'commande_id', v_livraison.commande_id,
    'livreur_id', v_livraison.livreur_id,
    'statut', v_livraison.statut,
    'affectee_le', v_livraison.affectee_le,
    'accepter_avant', v_livraison.accepter_avant,
    'acceptee_le', v_livraison.acceptee_le,
    'livrer_avant', v_livraison.livrer_avant,
    'terminee_le', v_livraison.terminee_le,
    'motif_non_livree', v_livraison.motif_non_livree,
    'reactivation_count', v_livraison.reactivation_count,
    'retrait_confirme_le', v_livraison.retrait_confirme_le
  );
end
$$;

create or replace function public.rejeter_commande_vente_a_valider(
  p_commande_id uuid, p_motif_rejet text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_commande public.commandes_vente%rowtype;
  v_acteur uuid := public.current_employe_id();
  v_nom text;
begin
  if v_acteur is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if nullif(btrim(p_motif_rejet), '') is null then
    raise exception using errcode = '22023', message = 'Le motif du rejet est obligatoire';
  end if;
  select * into v_commande from public.commandes_vente
  where id = p_commande_id for update;
  if v_commande.id is null or v_commande.statut <> 'A_VALIDER' then
    raise exception using errcode = '55000', message = 'Cette commande ne peut pas être rejetée';
  end if;
  update public.commandes_vente
  set statut = 'REJETEE', motif_rejet = btrim(p_motif_rejet), updated_at = now()
  where id = p_commande_id;
  select btrim(concat_ws(' ', prenom, nom)) into v_nom
  from public.employes where id = v_acteur;
  insert into public.commandes_vente_modifications (
    commande_id, createur_id, acteur_id, acteur_nom, avant, apres, action, motif
  ) values (
    p_commande_id, v_commande.cree_par, v_acteur, v_nom, '{}'::jsonb, '{}'::jsonb,
    'REJET', btrim(p_motif_rejet)
  );
  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select v_commande.cree_par, p_commande_id, 'COMMANDE_ANNULEE',
    format('La commande %s a été rejetée : %s', v_commande.reference, btrim(p_motif_rejet))
  where v_commande.cree_par <> v_acteur;
end
$$;

create function public.annuler_commande_avec_motif(
  p_commande_id uuid, p_motif text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_commande public.commandes_vente%rowtype;
  v_livraison public.livraisons_commandes_vente%rowtype;
  v_acteur uuid := public.current_employe_id();
  v_nom text;
begin
  if v_acteur is null or coalesce(public.current_employe_role(), '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if nullif(btrim(p_motif), '') is null then
    raise exception using errcode = '22023', message = 'Le motif de l’annulation est obligatoire';
  end if;
  select * into v_livraison from public.livraisons_commandes_vente
  where commande_id = p_commande_id for update;
  select * into v_commande from public.commandes_vente
  where id = p_commande_id for update;
  if v_commande.id is null or v_commande.statut not in ('A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON') then
    raise exception using errcode = '55000', message = 'Cette commande ne peut pas être annulée';
  end if;
  -- A validation concurrente peut avoir créé une livraison pendant l'attente du verrou.
  if v_livraison.commande_id is null then
    select * into v_livraison from public.livraisons_commandes_vente
    where commande_id = p_commande_id for update;
  end if;
  if v_livraison.commande_id is not null and
    (v_livraison.retrait_confirme_le is not null
      or v_livraison.statut not in ('A_ACCEPTER', 'EN_COURS', 'EXPIREE', 'NON_LIVREE')) then
    raise exception using errcode = '55000',
      message = 'La livraison est terminée ou les articles ont été retirés ; confirmez leur retour avant annulation';
  end if;
  update public.livraisons_commandes_vente
  set statut = 'NON_LIVREE', terminee_le = now(),
      motif_non_livree = 'Commande annulée : ' || btrim(p_motif), updated_at = now()
  where commande_id = p_commande_id;
  update public.notifications_livraisons
  set notifie_le = coalesce(notifie_le, now())
  where commande_id = p_commande_id and type in ('A_ACCEPTER', 'LIVRAISON_REACTIVEE');
  update public.commandes_vente
  set statut = 'ANNULEE', annulee_le = now(), livreur_id = null, updated_at = now()
  where id = p_commande_id;
  select btrim(concat_ws(' ', prenom, nom)) into v_nom
  from public.employes where id = v_acteur;
  insert into public.commandes_vente_modifications (
    commande_id, createur_id, acteur_id, acteur_nom, avant, apres, action, motif
  ) values (
    p_commande_id, v_commande.cree_par, v_acteur, v_nom, '{}'::jsonb, '{}'::jsonb,
    'ANNULATION', btrim(p_motif)
  );
  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select distinct e.id, p_commande_id, 'COMMANDE_ANNULEE',
    format('La commande %s a été annulée : %s', v_commande.reference, btrim(p_motif))
  from public.employes e
  where e.actif is true and e.id <> v_acteur
    and (e.id = v_commande.cree_par or e.id = v_livraison.livreur_id
      or exists (select 1 from public.commandes_vente_assignees a
        where a.commande_id = p_commande_id and a.employe_id = e.id));
  return jsonb_build_object(
    'id', v_commande.id, 'reference', v_commande.reference, 'statut', 'ANNULEE'
  );
end
$$;

revoke all on function public.rejeter_commande_vente_a_valider(uuid, text)
  from public, anon, authenticated;
grant execute on function public.rejeter_commande_vente_a_valider(uuid, text)
  to authenticated;
revoke all on function public.annuler_commande_avec_motif(uuid, text)
  from public, anon, authenticated;
grant execute on function public.annuler_commande_avec_motif(uuid, text)
  to authenticated;
revoke all on function public.annuler_commande_vente_non_livree(uuid)
  from public, anon, authenticated;