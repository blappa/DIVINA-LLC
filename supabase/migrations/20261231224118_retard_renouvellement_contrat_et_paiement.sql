begin;

-- La date effective est distincte de la date de début du nouveau contrat et
-- de la date du versement. Aucun retard n'est déduit des imports historiques.
alter table public.immobilier_contrats
  add column renouvellement_effectue_le date,
  add column renouvellement_fin_precedente date,
  add column jours_retard_renouvellement integer generated always as
    (greatest(renouvellement_effectue_le-renouvellement_fin_precedente,0)) stored,
  add constraint immobilier_renouvellement_dates_coherentes check (
    (renouvellement_effectue_le is null and renouvellement_fin_precedente is null)
    or (renouvellement_effectue_le is not null and renouvellement_fin_precedente is not null
      and contrat_precedent_id is not null));

alter table public.immobilier_paiements
  add column renouvellement_contrat_id uuid,
  add column jours_retard_renouvellement integer not null default 0,
  add constraint immobilier_paiement_renouvellement_fk
    foreign key(renouvellement_contrat_id,proprietaire_id)
    references public.immobilier_contrats(id,proprietaire_id) on delete restrict,
  add constraint immobilier_paiement_retard_renouvellement_coherent check (
    jours_retard_renouvellement>=0
    and (renouvellement_contrat_id is not null or jours_retard_renouvellement=0));
create index immobilier_paiements_renouvellement_idx
  on public.immobilier_paiements(renouvellement_contrat_id,proprietaire_id)
  where renouvellement_contrat_id is not null;

-- L'ancien créateur renseigne le prédécesseur après l'INSERT. L'associer dès
-- l'INSERT lors d'un renouvellement explicite permet de reconnaître la
-- reconduction de caution, sans supprimer le contrôle des profils clôturés.
create function app_private.associer_renouvellement_explicite_immobilier()
returns trigger language plpgsql security definer set search_path='' as $function$
declare
  v_id uuid:=coalesce(new.contrat_precedent_id,
    nullif(current_setting('app_private.renouvellement_immobilier_precedent',true),'')::uuid);
  v_precedent public.immobilier_contrats%rowtype;
begin
  if v_id is null then return new; end if;
  select * into v_precedent from public.immobilier_contrats
  where id=v_id and not archive for update;
  if auth.uid() is null or not found
    or not app_private.immobilier_peut_gerer(new.proprietaire_id)
    or v_precedent.proprietaire_id<>new.proprietaire_id
    or v_precedent.locataire_id<>new.locataire_id
    or v_precedent.logement_id<>new.logement_id
    or new.date_debut<v_precedent.date_fin
    or new.montant_caution<>v_precedent.montant_caution then
    raise exception using errcode='42501',message='Renouvellement du contrat précédent invalide.';
  end if;
  new.contrat_precedent_id:=v_id;
  new.renouvellement_effectue_le:=(now() at time zone 'Africa/Douala')::date;
  new.renouvellement_fin_precedente:=v_precedent.date_fin;
  return new;
end
$function$;
revoke all on function app_private.associer_renouvellement_explicite_immobilier() from public,anon,authenticated;
create trigger immobilier_00_associer_renouvellement before insert on public.immobilier_contrats
for each row execute function app_private.associer_renouvellement_explicite_immobilier();

create or replace function app_private.verifier_recu_caution_avant_nouveau_contrat()
returns trigger language plpgsql security definer set search_path='' as $function$
declare v_contract uuid;
begin
  if new.contrat_precedent_id is not null and exists(
    select 1 from public.immobilier_contrats c
    join public.immobilier_locataires l on l.id=c.locataire_id and l.proprietaire_id=c.proprietaire_id
    where c.id=new.contrat_precedent_id and not c.archive
      and c.proprietaire_id=new.proprietaire_id and c.locataire_id=new.locataire_id
      and c.logement_id=new.logement_id and c.montant_caution=new.montant_caution
      and l.date_sortie is null and l.statut_profil='ACTIF'
  ) then return new; end if;
  select c.id into v_contract from public.immobilier_contrats c
  where c.locataire_id=new.locataire_id and c.proprietaire_id=new.proprietaire_id and not c.archive
    and (c.statut in ('TERMINE','RESILIE','RUPTURE') or c.date_cloture is not null)
  order by coalesce(c.date_cloture,c.date_fin) desc,c.created_at desc limit 1;
  if v_contract is not null and not exists(select 1 from public.immobilier_recus r
    where r.proprietaire_id=new.proprietaire_id and r.locataire_id=new.locataire_id
      and r.contrat_id=v_contract and r.type='REMBOURSEMENT_CAUTION' and r.statut='VALIDEE') then
    raise exception using errcode='23514',
      message='Créez et faites valider un reçu de remboursement de la caution du contrat précédent avant de créer le nouveau contrat.';
  end if;
  return new;
end
$function$;

-- Conserver exactement la création, les contrôles et la répartition existants.
alter function public.prolonger_contrat_immobilier(uuid,date,date,bigint,text,bigint,date,text,text,text,numeric,numeric,text)
  set schema app_private;
alter function app_private.prolonger_contrat_immobilier(uuid,date,date,bigint,text,bigint,date,text,text,text,numeric,numeric,text)
  rename to prolonger_contrat_immobilier_sans_suivi_retard;
revoke all on function app_private.prolonger_contrat_immobilier_sans_suivi_retard(uuid,date,date,bigint,text,bigint,date,text,text,text,numeric,numeric,text)
  from public,anon,authenticated;

create function app_private.prolonger_contrat_immobilier(
  p_contrat_precedent_id uuid,p_date_fin date,p_premiere_echeance date,
  p_loyer_mensuel bigint,p_frequence text,p_montant_verse bigint,p_date_versement date,
  p_mode_paiement text,p_reference_versement text,p_document_path text,
  p_index_eau numeric,p_index_electricite numeric,p_justificatif_path text default null
)
returns uuid language plpgsql security definer set search_path='' as $function$
declare
  v_precedent public.immobilier_contrats%rowtype;
  v_contrat uuid;
  v_date_renouvellement date:=(now() at time zone 'Africa/Douala')::date;
  v_retard integer;
  v_contexte_precedent text:=current_setting('app_private.renouvellement_immobilier_precedent',true);
begin
  if auth.uid() is null then
    raise exception using errcode='42501',message='Profil connecté requis.';
  end if;
  select c.* into v_precedent from public.immobilier_contrats c
  where c.id=p_contrat_precedent_id and not c.archive for update;
  if not found or not app_private.immobilier_peut_gerer(v_precedent.proprietaire_id) then
    raise exception using errcode='42501',message='Renouvellement réservé au propriétaire ou à l’administrateur.';
  end if;
  perform set_config('app_private.renouvellement_immobilier_precedent',p_contrat_precedent_id::text,true);
  begin
    v_contrat:=app_private.prolonger_contrat_immobilier_sans_suivi_retard(
      p_contrat_precedent_id,p_date_fin,p_premiere_echeance,p_loyer_mensuel,
      p_frequence,p_montant_verse,p_date_versement,p_mode_paiement,p_reference_versement,
      p_document_path,p_index_eau,p_index_electricite,p_justificatif_path);
  exception when others then
    perform set_config('app_private.renouvellement_immobilier_precedent',coalesce(v_contexte_precedent,''),true);
    raise;
  end;
  perform set_config('app_private.renouvellement_immobilier_precedent',coalesce(v_contexte_precedent,''),true);
  update public.immobilier_contrats set
    renouvellement_effectue_le=v_date_renouvellement,
    renouvellement_fin_precedente=v_precedent.date_fin
  where id=v_contrat returning jours_retard_renouvellement into v_retard;

  -- Le renouvellement a déjà créé ce versement : annoter ses lignes, sans
  -- créer un nouveau paiement, une nouvelle facture ou un mouvement de caisse.
  update public.immobilier_paiements p set
    renouvellement_contrat_id=v_contrat,jours_retard_renouvellement=v_retard
  from public.immobilier_echeances e
  where e.id=p.echeance_id and e.contrat_id=v_contrat
    and p.proprietaire_id=v_precedent.proprietaire_id
    and p.locataire_id=v_precedent.locataire_id and p.nature='LOYER' and p.sens='ENTREE';
  update public.immobilier_recus r set jours_retard=greatest(r.jours_retard,v_retard)
  from public.immobilier_paiements p
  where p.renouvellement_contrat_id=v_contrat and r.paiement_id=p.id
    and r.proprietaire_id=p.proprietaire_id and r.locataire_id=p.locataire_id;
  return v_contrat;
end
$function$;
revoke all on function app_private.prolonger_contrat_immobilier(uuid,date,date,bigint,text,bigint,date,text,text,text,numeric,numeric,text)
  from public,anon;
grant execute on function app_private.prolonger_contrat_immobilier(uuid,date,date,bigint,text,bigint,date,text,text,text,numeric,numeric,text)
  to authenticated;

create function public.prolonger_contrat_immobilier(
  p_contrat_precedent_id uuid,p_date_fin date,p_premiere_echeance date,
  p_loyer_mensuel bigint,p_frequence text,p_montant_verse bigint,p_date_versement date,
  p_mode_paiement text,p_reference_versement text,p_document_path text,
  p_index_eau numeric,p_index_electricite numeric,p_justificatif_path text default null
)
returns uuid language sql security invoker set search_path='' as $function$
  select app_private.prolonger_contrat_immobilier(
    p_contrat_precedent_id,p_date_fin,p_premiere_echeance,p_loyer_mensuel,
    p_frequence,p_montant_verse,p_date_versement,p_mode_paiement,p_reference_versement,
    p_document_path,p_index_eau,p_index_electricite,p_justificatif_path);
$function$;
revoke all on function public.prolonger_contrat_immobilier(uuid,date,date,bigint,text,bigint,date,text,text,text,numeric,numeric,text)
  from public,anon;
grant execute on function public.prolonger_contrat_immobilier(uuid,date,date,bigint,text,bigint,date,text,text,text,numeric,numeric,text)
  to authenticated;

-- Ajouter les métadonnées à la vue utilisée par les profils financiers sans
-- changer ses colonnes existantes, ses calculs de montants ou leurs positions.
do $view$
declare v_definition text;
begin
  v_definition:=regexp_replace(pg_get_viewdef('public.immobilier_v_contrats_resume'::regclass,true),';\s*$','');
  execute 'create or replace view public.immobilier_v_contrats_resume with (security_invoker=true) as '
    || 'select existants.*,c.renouvellement_effectue_le,c.renouvellement_fin_precedente,c.jours_retard_renouvellement from ('
    || v_definition || ') existants join public.immobilier_contrats c on c.id=existants.id and c.proprietaire_id=existants.proprietaire_id';
end
$view$;
notify pgrst,'reload schema';
commit;
