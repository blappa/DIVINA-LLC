begin;
-- Rapprocher une aide déjà comptabilisée avec sa facture, sans nouvel
-- encaissement, nouvelle dépense ou écriture de trésorerie.
alter table public.immobilier_factures
  add column depense_reglement_id uuid references public.immobilier_depenses(id) on delete restrict,
  add constraint immobilier_facture_reglement_divina check (
    depense_reglement_id is null or payeur='DIVINA_LLC');
create unique index immobilier_facture_depense_reglement_unique
  on public.immobilier_factures(depense_reglement_id) where depense_reglement_id is not null;

-- Garder les colonnes et les calculs antérieurs. Ajouter la prise en charge
-- validée, puis figer le retard d'une facture payée à sa date réelle.
do $view$
declare v_definition text; v_colonnes text;
begin
  v_definition:=regexp_replace(pg_get_viewdef('public.immobilier_v_factures'::regclass,true),';\s*$','');
  select string_agg(case a.attname
    when 'montant_paye' then 's.montant_regle_calcule as montant_paye'
    when 'montant_restant' then 'greatest(s.montant-s.montant_regle_calcule,0)::bigint as montant_restant'
    when 'jours_retard' then 'case when s.montant_regle_calcule>=s.montant then greatest(coalesce(s.date_reglement_calcule,s.date_limite)-s.date_limite,0) else s.jours_retard end as jours_retard'
    when 'statut' then 'case when s.montant_regle_calcule>=s.montant then ''PAYEE'' when s.echec_le is not null then ''ECHEC'' when s.date_limite<=(now() at time zone ''Africa/Douala'')::date then ''RETARD'' when s.montant_regle_calcule>0 then ''INSUFFISANTE'' else s.statut end as statut'
    else format('s.%I',a.attname) end,',' order by a.attnum)
  into v_colonnes from pg_attribute a
  where a.attrelid='public.immobilier_v_factures'::regclass and a.attnum>0 and not a.attisdropped;
  execute 'create or replace view public.immobilier_v_factures with (security_invoker=true) as '
    || 'with reglements as (select existantes.*,f.depense_reglement_id,'
    || 'case when f.payeur=''DIVINA_LLC'' and d.statut_validation=''VALIDEE'' then d.montant else 0 end::bigint as prise_en_charge,'
    || 'case when f.payeur=''DIVINA_LLC'' and d.statut_validation=''VALIDEE'' then d.date_depense end as date_depense_divina,'
    || '(select max(p.date_paiement) from public.immobilier_paiements p where p.proprietaire_id=f.proprietaire_id and p.sens=''ENTREE'' '
    || 'and (p.facture_id=f.id or (f.echeance_id is not null and p.echeance_id=f.echeance_id))) as dernier_paiement,'
    || '(select max((i.created_at at time zone ''Africa/Douala'')::date) from public.immobilier_imputations_caution i '
    || 'where i.proprietaire_id=f.proprietaire_id and i.facture_id=f.id) as derniere_imputation '
    || 'from ('||v_definition||') existantes join public.immobilier_factures f on f.id=existantes.id and f.proprietaire_id=existantes.proprietaire_id '
    || 'left join public.immobilier_depenses d on d.id=f.depense_reglement_id and d.proprietaire_id=f.proprietaire_id and d.logement_id=f.logement_id),'
    || 'soldes as (select r.*,r.montant_paye+r.prise_en_charge as montant_regle_calcule,'
    || 'case when r.prise_en_charge>=r.montant then r.date_depense_divina else '
    || 'greatest(r.dernier_paiement,r.derniere_imputation,r.date_depense_divina) end as date_reglement_calcule from reglements r) '
    || 'select '||v_colonnes||',s.depense_reglement_id,s.prise_en_charge as montant_pris_en_charge_divina,'
    || 's.date_reglement_calcule as date_paiement from soldes s';
end
$view$;

-- Les corrections de données de production sont exécutées séparément.
notify pgrst,'reload schema';
commit;
