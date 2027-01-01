begin;
-- Le payeur identifie l'origine du règlement ; aucune écriture financière
-- n'est ajoutée ou inversée par cette migration.
alter table public.immobilier_factures add column payeur text not null default 'LOCATAIRE'
  check(payeur in ('LOCATAIRE','DIVINA_LLC'));
alter table public.immobilier_factures_recurrentes add column payeur text not null default 'LOCATAIRE'
  check(payeur in ('LOCATAIRE','DIVINA_LLC'));

create function app_private.definir_payeur_facture_immobiliere()
returns trigger language plpgsql security definer set search_path='' as $function$
declare
  v_payeur text:=nullif(current_setting('app_private.facture_immobiliere_payeur',true),'');
  v_recurrence uuid:=nullif(to_jsonb(new)->>'facture_recurrente_id','')::uuid;
begin
  if tg_table_name='immobilier_factures' and v_recurrence is not null then
    select f.payeur into v_payeur from public.immobilier_factures_recurrentes f
    where f.id=v_recurrence and f.proprietaire_id=new.proprietaire_id;
  end if;
  if v_payeur is not null then new.payeur:=v_payeur; end if;
  return new;
end
$function$;
revoke all on function app_private.definir_payeur_facture_immobiliere() from public,anon,authenticated;
create trigger immobilier_00_payeur_facture before insert on public.immobilier_factures
for each row execute function app_private.definir_payeur_facture_immobiliere();
create trigger immobilier_00_payeur_facture_recurrente before insert on public.immobilier_factures_recurrentes
for each row execute function app_private.definir_payeur_facture_immobiliere();

do $view$
declare v_definition text;
begin
  v_definition:=regexp_replace(pg_get_viewdef('public.immobilier_v_factures'::regclass,true),';\s*$','');
  execute 'create or replace view public.immobilier_v_factures with (security_invoker=true) as '
    || 'select existantes.*,f.payeur from ('||v_definition||') existantes '
    || 'join public.immobilier_factures f on f.id=existantes.id and f.proprietaire_id=existantes.proprietaire_id';
end
$view$;

create function app_private.creer_facture_echeance_immobiliere_avec_payeur(p_echeance_id uuid, p_libelle text, p_document_path text, p_justificatif_path text, p_montant_recu bigint, p_date_paiement date, p_mode_paiement text, p_observations text, p_payeur text)
returns uuid language plpgsql security definer set search_path='' as $function$
declare v_id uuid; v_contexte text:=current_setting('app_private.facture_immobiliere_payeur',true);
begin
  if p_payeur is null or p_payeur not in ('LOCATAIRE','DIVINA_LLC') then
    raise exception using errcode='22023',message='Payeur invalide.';
  end if;
  perform set_config('app_private.facture_immobiliere_payeur',p_payeur,true);
  begin
    v_id:=public.creer_facture_echeance_immobiliere(p_echeance_id,p_libelle,p_document_path,p_justificatif_path,p_montant_recu,p_date_paiement,p_mode_paiement,p_observations);
    update public.immobilier_factures set payeur=p_payeur where id=v_id;
  exception when others then
    perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
    raise;
  end;
  perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
  return v_id;
end
$function$;
create function public.creer_facture_echeance_immobiliere(p_echeance_id uuid, p_libelle text, p_document_path text, p_justificatif_path text, p_montant_recu bigint, p_date_paiement date, p_mode_paiement text, p_observations text, p_payeur text)
returns uuid language sql security invoker set search_path='' as $function$
  select app_private.creer_facture_echeance_immobiliere_avec_payeur(p_echeance_id,p_libelle,p_document_path,p_justificatif_path,p_montant_recu,p_date_paiement,p_mode_paiement,p_observations,p_payeur);
$function$;
revoke all on function app_private.creer_facture_echeance_immobiliere_avec_payeur(uuid,text,text,text,bigint,date,text,text,text),public.creer_facture_echeance_immobiliere(uuid,text,text,text,bigint,date,text,text,text) from public,anon;
grant execute on function app_private.creer_facture_echeance_immobiliere_avec_payeur(uuid,text,text,text,bigint,date,text,text,text),public.creer_facture_echeance_immobiliere(uuid,text,text,text,bigint,date,text,text,text) to authenticated;
create function app_private.creer_facture_immobiliere_avec_encaissement_avec_payeur(p_proprietaire_id uuid, p_locataire_id uuid, p_logement_id uuid, p_nature text, p_libelle text, p_date_limite date, p_montant bigint, p_periode_debut date, p_periode_fin date, p_document_path text, p_montant_recu bigint, p_date_paiement date, p_mode_paiement text, p_observations text, p_payeur text)
returns uuid language plpgsql security definer set search_path='' as $function$
declare v_id uuid; v_contexte text:=current_setting('app_private.facture_immobiliere_payeur',true);
begin
  if p_payeur is null or p_payeur not in ('LOCATAIRE','DIVINA_LLC') then
    raise exception using errcode='22023',message='Payeur invalide.';
  end if;
  perform set_config('app_private.facture_immobiliere_payeur',p_payeur,true);
  begin
    v_id:=public.creer_facture_immobiliere_avec_encaissement(p_proprietaire_id,p_locataire_id,p_logement_id,p_nature,p_libelle,p_date_limite,p_montant,p_periode_debut,p_periode_fin,p_document_path,p_montant_recu,p_date_paiement,p_mode_paiement,p_observations);
    update public.immobilier_factures set payeur=p_payeur where id=v_id;
  exception when others then
    perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
    raise;
  end;
  perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
  return v_id;
end
$function$;
create function public.creer_facture_immobiliere_avec_encaissement(p_proprietaire_id uuid, p_locataire_id uuid, p_logement_id uuid, p_nature text, p_libelle text, p_date_limite date, p_montant bigint, p_periode_debut date, p_periode_fin date, p_document_path text, p_montant_recu bigint, p_date_paiement date, p_mode_paiement text, p_observations text, p_payeur text)
returns uuid language sql security invoker set search_path='' as $function$
  select app_private.creer_facture_immobiliere_avec_encaissement_avec_payeur(p_proprietaire_id,p_locataire_id,p_logement_id,p_nature,p_libelle,p_date_limite,p_montant,p_periode_debut,p_periode_fin,p_document_path,p_montant_recu,p_date_paiement,p_mode_paiement,p_observations,p_payeur);
$function$;
revoke all on function app_private.creer_facture_immobiliere_avec_encaissement_avec_payeur(uuid,uuid,uuid,text,text,date,bigint,date,date,text,bigint,date,text,text,text),public.creer_facture_immobiliere_avec_encaissement(uuid,uuid,uuid,text,text,date,bigint,date,date,text,bigint,date,text,text,text) from public,anon;
grant execute on function app_private.creer_facture_immobiliere_avec_encaissement_avec_payeur(uuid,uuid,uuid,text,text,date,bigint,date,date,text,bigint,date,text,text,text),public.creer_facture_immobiliere_avec_encaissement(uuid,uuid,uuid,text,text,date,bigint,date,date,text,bigint,date,text,text,text) to authenticated;
create function app_private.creer_facture_immobiliere_avec_encaissement_avec_payeur(p_proprietaire_id uuid, p_locataire_id uuid, p_logement_id uuid, p_nature text, p_libelle text, p_date_limite date, p_montant bigint, p_periode_debut date, p_periode_fin date, p_document_path text, p_justificatif_path text, p_montant_recu bigint, p_date_paiement date, p_mode_paiement text, p_observations text, p_payeur text)
returns uuid language plpgsql security definer set search_path='' as $function$
declare v_id uuid; v_contexte text:=current_setting('app_private.facture_immobiliere_payeur',true);
begin
  if p_payeur is null or p_payeur not in ('LOCATAIRE','DIVINA_LLC') then
    raise exception using errcode='22023',message='Payeur invalide.';
  end if;
  perform set_config('app_private.facture_immobiliere_payeur',p_payeur,true);
  begin
    v_id:=public.creer_facture_immobiliere_avec_encaissement(p_proprietaire_id,p_locataire_id,p_logement_id,p_nature,p_libelle,p_date_limite,p_montant,p_periode_debut,p_periode_fin,p_document_path,p_justificatif_path,p_montant_recu,p_date_paiement,p_mode_paiement,p_observations);
    update public.immobilier_factures set payeur=p_payeur where id=v_id;
  exception when others then
    perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
    raise;
  end;
  perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
  return v_id;
end
$function$;
create function public.creer_facture_immobiliere_avec_encaissement(p_proprietaire_id uuid, p_locataire_id uuid, p_logement_id uuid, p_nature text, p_libelle text, p_date_limite date, p_montant bigint, p_periode_debut date, p_periode_fin date, p_document_path text, p_justificatif_path text, p_montant_recu bigint, p_date_paiement date, p_mode_paiement text, p_observations text, p_payeur text)
returns uuid language sql security invoker set search_path='' as $function$
  select app_private.creer_facture_immobiliere_avec_encaissement_avec_payeur(p_proprietaire_id,p_locataire_id,p_logement_id,p_nature,p_libelle,p_date_limite,p_montant,p_periode_debut,p_periode_fin,p_document_path,p_justificatif_path,p_montant_recu,p_date_paiement,p_mode_paiement,p_observations,p_payeur);
$function$;
revoke all on function app_private.creer_facture_immobiliere_avec_encaissement_avec_payeur(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text,text),public.creer_facture_immobiliere_avec_encaissement(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text,text) from public,anon;
grant execute on function app_private.creer_facture_immobiliere_avec_encaissement_avec_payeur(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text,text),public.creer_facture_immobiliere_avec_encaissement(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text,text) to authenticated;
create function app_private.creer_facture_recurrente_immobiliere_avec_payeur(p_proprietaire_id uuid, p_locataire_id uuid, p_logement_id uuid, p_contrat_id uuid, p_nature text, p_libelle text, p_premiere_occurrence date, p_montant bigint, p_frequence text, p_document_path text, p_payeur text)
returns uuid language plpgsql security definer set search_path='' as $function$
declare v_id uuid; v_contexte text:=current_setting('app_private.facture_immobiliere_payeur',true);
begin
  if p_payeur is null or p_payeur not in ('LOCATAIRE','DIVINA_LLC') then
    raise exception using errcode='22023',message='Payeur invalide.';
  end if;
  perform set_config('app_private.facture_immobiliere_payeur',p_payeur,true);
  begin
    v_id:=public.creer_facture_recurrente_immobiliere(p_proprietaire_id,p_locataire_id,p_logement_id,p_contrat_id,p_nature,p_libelle,p_premiere_occurrence,p_montant,p_frequence,p_document_path);
    update public.immobilier_factures_recurrentes set payeur=p_payeur where id=v_id;
  exception when others then
    perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
    raise;
  end;
  perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
  return v_id;
end
$function$;
create function public.creer_facture_recurrente_immobiliere(p_proprietaire_id uuid, p_locataire_id uuid, p_logement_id uuid, p_contrat_id uuid, p_nature text, p_libelle text, p_premiere_occurrence date, p_montant bigint, p_frequence text, p_document_path text, p_payeur text)
returns uuid language sql security invoker set search_path='' as $function$
  select app_private.creer_facture_recurrente_immobiliere_avec_payeur(p_proprietaire_id,p_locataire_id,p_logement_id,p_contrat_id,p_nature,p_libelle,p_premiere_occurrence,p_montant,p_frequence,p_document_path,p_payeur);
$function$;
revoke all on function app_private.creer_facture_recurrente_immobiliere_avec_payeur(uuid,uuid,uuid,uuid,text,text,date,bigint,text,text,text),public.creer_facture_recurrente_immobiliere(uuid,uuid,uuid,uuid,text,text,date,bigint,text,text,text) from public,anon;
grant execute on function app_private.creer_facture_recurrente_immobiliere_avec_payeur(uuid,uuid,uuid,uuid,text,text,date,bigint,text,text,text),public.creer_facture_recurrente_immobiliere(uuid,uuid,uuid,uuid,text,text,date,bigint,text,text,text) to authenticated;
create function app_private.creer_facture_type_contrat_immobiliere_avec_payeur(p_proprietaire_id uuid, p_locataire_id uuid, p_logement_id uuid, p_nature text, p_libelle text, p_date_limite date, p_montant bigint, p_periode_debut date, p_periode_fin date, p_document_path text, p_justificatif_path text, p_montant_recu bigint, p_date_paiement date, p_mode_paiement text, p_observations text, p_payeur text)
returns uuid language plpgsql security definer set search_path='' as $function$
declare v_id uuid; v_contexte text:=current_setting('app_private.facture_immobiliere_payeur',true);
begin
  if p_payeur is null or p_payeur not in ('LOCATAIRE','DIVINA_LLC') then
    raise exception using errcode='22023',message='Payeur invalide.';
  end if;
  perform set_config('app_private.facture_immobiliere_payeur',p_payeur,true);
  begin
    v_id:=public.creer_facture_type_contrat_immobiliere(p_proprietaire_id,p_locataire_id,p_logement_id,p_nature,p_libelle,p_date_limite,p_montant,p_periode_debut,p_periode_fin,p_document_path,p_justificatif_path,p_montant_recu,p_date_paiement,p_mode_paiement,p_observations);
    update public.immobilier_factures set payeur=p_payeur where id=v_id;
  exception when others then
    perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
    raise;
  end;
  perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
  return v_id;
end
$function$;
create function public.creer_facture_type_contrat_immobiliere(p_proprietaire_id uuid, p_locataire_id uuid, p_logement_id uuid, p_nature text, p_libelle text, p_date_limite date, p_montant bigint, p_periode_debut date, p_periode_fin date, p_document_path text, p_justificatif_path text, p_montant_recu bigint, p_date_paiement date, p_mode_paiement text, p_observations text, p_payeur text)
returns uuid language sql security invoker set search_path='' as $function$
  select app_private.creer_facture_type_contrat_immobiliere_avec_payeur(p_proprietaire_id,p_locataire_id,p_logement_id,p_nature,p_libelle,p_date_limite,p_montant,p_periode_debut,p_periode_fin,p_document_path,p_justificatif_path,p_montant_recu,p_date_paiement,p_mode_paiement,p_observations,p_payeur);
$function$;
revoke all on function app_private.creer_facture_type_contrat_immobiliere_avec_payeur(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text,text),public.creer_facture_type_contrat_immobiliere(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text,text) from public,anon;
grant execute on function app_private.creer_facture_type_contrat_immobiliere_avec_payeur(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text,text),public.creer_facture_type_contrat_immobiliere(uuid,uuid,uuid,text,text,date,bigint,date,date,text,text,bigint,date,text,text,text) to authenticated;

-- Transmettre le choix enregistré dans une demande du gestionnaire seulement
-- lors de sa validation. L'autorisation reste contrôlée par l'ancien circuit.
alter function public.traiter_action_immobilier_gestionnaire(uuid,boolean,text,bigint) set schema app_private;
alter function app_private.traiter_action_immobilier_gestionnaire(uuid,boolean,text,bigint)
  rename to traiter_action_immobilier_gestionnaire_avant_payeur;
revoke all on function app_private.traiter_action_immobilier_gestionnaire_avant_payeur(uuid,boolean,text,bigint)
  from public,anon,authenticated;
create function app_private.traiter_action_immobilier_gestionnaire_avec_payeur(
  p_action_id uuid,p_accepter boolean,p_motif text default null,p_montant_remboursement bigint default null
)
returns void language plpgsql security definer set search_path='' as $function$
declare
  v_payeur text;
  v_contexte text:=current_setting('app_private.facture_immobiliere_payeur',true);
begin
  select coalesce(a.donnees->>'payeur','LOCATAIRE') into v_payeur
  from public.immobilier_actions_gestionnaires a where a.id=p_action_id
    and a.type_action in ('FACTURE_CREER','FACTURE_RECURRENTE_CREER');
  if p_accepter and v_payeur is not null then
    if v_payeur not in ('LOCATAIRE','DIVINA_LLC') then
      raise exception using errcode='22023',message='Payeur invalide.';
    end if;
    perform set_config('app_private.facture_immobiliere_payeur',v_payeur,true);
  end if;
  begin
    perform app_private.traiter_action_immobilier_gestionnaire_avant_payeur(
      p_action_id,p_accepter,p_motif,p_montant_remboursement);
  exception when others then
    perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
    raise;
  end;
  perform set_config('app_private.facture_immobiliere_payeur',coalesce(v_contexte,''),true);
end
$function$;
create function public.traiter_action_immobilier_gestionnaire(
  p_action_id uuid,p_accepter boolean,p_motif text default null,p_montant_remboursement bigint default null
)
returns void language sql security invoker set search_path='' as $function$
  select app_private.traiter_action_immobilier_gestionnaire_avec_payeur(
    p_action_id,p_accepter,p_motif,p_montant_remboursement);
$function$;
revoke all on function app_private.traiter_action_immobilier_gestionnaire_avec_payeur(uuid,boolean,text,bigint),
  public.traiter_action_immobilier_gestionnaire(uuid,boolean,text,bigint) from public,anon;
grant execute on function app_private.traiter_action_immobilier_gestionnaire_avec_payeur(uuid,boolean,text,bigint),
  public.traiter_action_immobilier_gestionnaire(uuid,boolean,text,bigint) to authenticated;

-- Correction ciblée de la seule facture bonus demandée, même si elle est
-- archivée. Ne pas recréer l'aide ni rétablir une dette locataire.
-- Les corrections de données de production sont exécutées séparément.
notify pgrst,'reload schema';
commit;
