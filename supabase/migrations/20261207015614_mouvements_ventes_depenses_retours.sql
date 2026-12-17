-- Les anciens déclencheurs déduisaient une vente dès la demande de retour.
-- Ne pas changer leur logique pendant qu'un retour ancien est en cours.
do $$
begin
  lock table public.commandes_vente in share row exclusive mode;
  if exists (
    select 1 from public.commandes_vente
    where statut in ('RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE')
  ) then
    raise exception 'Terminez ou refusez les retours en cours avant cette migration';
  end if;
end
$$;

alter table public.commandes_vente
  drop constraint commandes_vente_statut_check;
alter table public.commandes_vente
  add constraint commandes_vente_statut_check
  check (statut in (
    'A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON', 'LIVREE',
    'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'ANNULEE', 'RETOURNEE'
  ));

alter table public.tresorerie_mouvements
  add column if not exists depense_id uuid
  references public.depenses(id) on delete set null;
create unique index if not exists tresorerie_mouvements_depense_unique
  on public.tresorerie_mouvements (depense_id)
  where depense_id is not null;

drop trigger if exists trg_commande_vente_solde on public.commandes_vente;

create or replace function public.maj_soldes_apres_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ancien_paye boolean := false;
  v_nouveau_paye boolean;
  v_ancien_compte text;
  v_nouveau_compte text;
  v_acteur uuid := auth.uid();
begin
  v_nouveau_paye := new.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
  if tg_op = 'UPDATE' then
    v_ancien_paye := old.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
  end if;
  v_nouveau_compte := case coalesce(new.paiement, 'ESPECES')
    when 'ESPECES' then 'ESPECE'
    when 'MOMO' then 'MOMO'
    when 'ORANGE_MONEY' then 'MOMO'
  end;
  if tg_op = 'UPDATE' then
    v_ancien_compte := case coalesce(old.paiement, 'ESPECES')
      when 'ESPECES' then 'ESPECE'
      when 'MOMO' then 'MOMO'
      when 'ORANGE_MONEY' then 'MOMO'
    end;
  end if;

  if v_ancien_paye and v_nouveau_paye
    and v_ancien_compte = v_nouveau_compte and old.total = new.total then
    return new;
  end if;
  if not v_ancien_paye and not v_nouveau_paye then
    return new;
  end if;
  if v_acteur is null then
    raise exception using errcode = '42501', message = 'Employé non authentifié pour le mouvement financier';
  end if;
  if (v_ancien_paye and v_ancien_compte is null)
    or (v_nouveau_paye and v_nouveau_compte is null) then
    raise exception using errcode = '22023', message = 'Mode de paiement inconnu';
  end if;

  if not v_ancien_paye and v_nouveau_paye and exists (
    select 1 from public.tresorerie_mouvements
    where reference_vente_id = new.id and type = 'VERSEMENT'
  ) then
    raise exception using errcode = '23505', message = 'Cette vente possède déjà un mouvement';
  end if;

  if v_ancien_paye and old.total > 0 then
    update public.tresorerie_comptes
    set solde = solde - old.total, updated_at = now()
    where type = v_ancien_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_ancien_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_source_type, description,
      reference_vente_id, commande_id, numero_commande, cree_par
    ) values (
      'RETRAIT', old.total, v_ancien_compte,
      format('%s %s', case when new.statut = 'RETOURNEE' then 'Retour commande' else 'Correction commande' end, new.reference),
      null, new.id, new.reference, v_acteur
    );
  end if;

  if v_nouveau_paye and new.total > 0 then
    update public.tresorerie_comptes
    set solde = solde + new.total, updated_at = now()
    where type = v_nouveau_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_nouveau_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_dest_type, description,
      reference_vente_id, commande_id, numero_commande, cree_par
    ) values (
      'VERSEMENT', new.total, v_nouveau_compte,
      format('Vente commande %s', new.reference),
      case when v_ancien_paye then null else new.id end,
      new.id, new.reference, v_acteur
    );
  end if;
  return new;
end
$$;

create or replace function public.enregistrer_mouvement_depense_validee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_compte text;
  v_acteur uuid := auth.uid();
begin
  if new.statut_validation <> 'VALIDEE'
    or (tg_op = 'UPDATE' and old.statut_validation = 'VALIDEE') then
    return new;
  end if;
  v_compte := case coalesce(new.mode_retrait, new.mode_paiement)
    when 'ESPECE' then 'ESPECE'
    when 'ESPECES' then 'ESPECE'
    when 'MOMO' then 'MOMO'
    when 'ORANGE_MONEY' then 'MOMO'
    when 'MOBILE_MONEY' then 'MOMO'
  end;
  if v_acteur is null or v_compte is null or new.montant is null or new.montant <= 0 then
    raise exception using errcode = '22023', message = 'Dépense ou compte de retrait invalide';
  end if;
  update public.tresorerie_comptes
  set solde = solde - new.montant, updated_at = now()
  where type = v_compte;
  if not found then
    raise exception 'Compte de trésorerie introuvable : %', v_compte;
  end if;
  insert into public.tresorerie_mouvements (
    type, montant, compte_source_type, description, depense_id, cree_par
  ) values (
    'RETRAIT', new.montant, v_compte,
    format('Dépense %s : %s', new.numero_depense, new.libelle),
    new.id, v_acteur
  );
  return new;
end
$$;

revoke all on function public.enregistrer_mouvement_depense_validee() from public, anon, authenticated;
create trigger depense_mouvement_validee
after insert or update of statut_validation on public.depenses
for each row execute function public.enregistrer_mouvement_depense_validee();

revoke all on function public.enregistrer_depense_mouvement(numeric, text, text)
  from public, anon, authenticated;

drop function public.obtenir_historique_mouvements(integer);
create function public.obtenir_historique_mouvements(p_limite integer default 50)
returns table (
  id uuid, type text, montant bigint, compte_source_type text,
  compte_dest_type text, description text, created_at timestamp without time zone,
  numero_commande text, numero_depense text
)
language plpgsql
security definer
set search_path = ''
as $$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Seul le propriétaire peut voir l’historique';
  end if;
  if p_limite is null or p_limite < 1 then
    raise exception using errcode = '22023', message = 'Limite invalide';
  end if;
  return query
  select m.id, m.type, m.montant, m.compte_source_type, m.compte_dest_type,
    m.description, m.created_at, m.numero_commande, d.numero_depense
  from public.tresorerie_mouvements m
  left join public.depenses d on d.id = m.depense_id
  order by m.created_at desc, m.id desc
  limit p_limite;
end
$$;
revoke all on function public.obtenir_historique_mouvements(integer) from public, anon, authenticated;
grant execute on function public.obtenir_historique_mouvements(integer) to authenticated;

create or replace function public.demander_retour_commande_vente(
  p_commande_id uuid, p_motif text, p_photos jsonb
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_commande public.commandes_vente%rowtype;
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_nombre integer;
  v_modifiees integer;
begin
  if v_employe_id is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if nullif(btrim(p_motif), '') is null or jsonb_typeof(p_photos) is distinct from 'array' then
    raise exception using errcode = '22023', message = 'Motif et photos des articles obligatoires';
  end if;
  select * into v_commande from public.commandes_vente
  where id = p_commande_id for update;
  if v_commande.id is null or v_commande.statut <> 'LIVREE' then
    raise exception using errcode = '42501', message = 'Seule une vente livrée peut être retournée';
  end if;
  if v_role = 'GESTIONNAIRE' and (
    v_commande.livree_le is null or v_commande.livree_le > now()
    or now() >= v_commande.livree_le + interval '2 days'
  ) then
    raise exception using errcode = '42501', message = 'Le délai de deux jours pour demander le retour est expiré';
  end if;
  if v_role = 'VENDEUR' and not exists (
    select 1 from public.commandes_vente_assignees
    where commande_id = p_commande_id and employe_id = v_employe_id
  ) then
    raise exception using errcode = '42501', message = 'Commande non affectée';
  end if;
  select count(*) into v_nombre from public.commandes_vente_lignes
  where commande_id = p_commande_id;
  if v_nombre = 0 or jsonb_array_length(p_photos) <> v_nombre then
    raise exception using errcode = '22023', message = 'Ajoutez une photo de retour pour chaque article';
  end if;
  update public.commandes_vente_lignes l
  set photo_retour_url = p.photo
  from (
    select (value ->> 'ligne_id')::uuid as ligne_id,
      nullif(btrim(value ->> 'photo'), '') as photo
    from jsonb_array_elements(p_photos)
  ) p
  where l.id = p.ligne_id and l.commande_id = p_commande_id
    and p.photo like format('retours/%s/%s/%%', p_commande_id, l.id);
  get diagnostics v_modifiees = row_count;
  if v_modifiees <> v_nombre then
    raise exception using errcode = '22023', message = 'Une ou plusieurs photos de retour sont invalides';
  end if;
  update public.commandes_vente
  set statut = case when v_role = 'PROPRIETAIRE' then 'IMPRESSION_CODE_BARRE' else 'RETOUR_DEMANDE' end,
      motif_retour = btrim(p_motif), updated_at = now()
  where id = p_commande_id returning * into v_commande;
  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select e.id, v_commande.id,
    case when v_role = 'PROPRIETAIRE' then 'RETOUR_AUTORISE' else 'RETOUR_A_VALIDER' end,
    case when v_role = 'PROPRIETAIRE'
      then format('Retour %s autorisé : imprimez les étiquettes.', v_commande.reference)
      else format('La demande de retour %s attend votre validation.', v_commande.reference)
    end
  from public.employes e
  where e.actif is true
    and e.role = case when v_role = 'PROPRIETAIRE' then 'GESTIONNAIRE' else 'PROPRIETAIRE' end;
end
$$;

create or replace function public.terminer_impression_retour_commande_vente(p_commande_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_employe_id uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_commande public.commandes_vente%rowtype;
  v_ligne public.commandes_vente_lignes%rowtype;
begin
  if v_employe_id is null or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select * into v_commande from public.commandes_vente
  where id = p_commande_id for update;
  if v_commande.id is null or v_commande.statut <> 'IMPRESSION_CODE_BARRE'
    or (v_role = 'VENDEUR' and not exists (
      select 1 from public.commandes_vente_assignees
      where commande_id = p_commande_id and employe_id = v_employe_id
    )) then
    raise exception using errcode = '42501', message = 'Retour non autorisé ou déjà terminé';
  end if;
  if not exists (select 1 from public.commandes_vente_lignes where commande_id = p_commande_id)
    or exists (
      select 1 from public.commandes_vente_lignes
      where commande_id = p_commande_id and photo_retour_url is null
    ) then
    raise exception using errcode = '22023', message = 'Une photo de retour est manquante';
  end if;
  perform a.id from public.articles a
  join public.commandes_vente_lignes l on l.article_id = a.id
  where l.commande_id = p_commande_id order by a.id for update of a;
  for v_ligne in
    select * from public.commandes_vente_lignes
    where commande_id = p_commande_id order by article_id
  loop
    update public.articles
    set quantite = quantite + v_ligne.quantite, updated_at = now()
    where id = v_ligne.article_id;
    if not found then
      raise exception using errcode = 'P0002', message = 'Article introuvable';
    end if;
    insert into public.mouvements_stock (
      article_id, employe_id, type, variation, reference_type, reference_id, motif
    ) values (
      v_ligne.article_id, v_employe_id, 'ANNULATION', v_ligne.quantite,
      'RETOUR_COMMANDE_VENTE', p_commande_id,
      format('Retour confirmé après impression des étiquettes : %s', v_commande.reference)
    );
  end loop;
  update public.ventes set annulee_le = now()
  where commande_vente_id = p_commande_id and annulee_le is null;
  update public.commandes_vente
  set statut = 'RETOURNEE', annulee_le = now(), updated_at = now()
  where id = p_commande_id returning * into v_commande;
  insert into public.notifications_commandes_vente (
    employe_id, commande_vente_id, type, message
  )
  select e.id, v_commande.id, 'RETOUR_TERMINE',
    format('La vente %s est retournée et le stock a été réintégré.', v_commande.reference)
  from public.employes e
  where e.actif is true and e.role in ('PROPRIETAIRE', 'GESTIONNAIRE');
  return jsonb_build_object(
    'id', v_commande.id, 'reference', v_commande.reference, 'statut', v_commande.statut
  );
end
$$;