create or replace view public.immobilier_v_factures
with (security_invoker = true)
as
select f.id, f.proprietaire_id, f.locataire_id, f.logement_id, f.nature,
  f.libelle, f.periode_debut, f.periode_fin, f.date_limite, f.montant,
  f.document_path,
  (coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0))::bigint
    as montant_paye,
  greatest(f.montant - coalesce(p.montant_paye, 0)
    - coalesce(c.montant_impute, 0), 0)::bigint as montant_restant,
  greatest(((now() at time zone 'Africa/Douala')::date - f.date_limite), 0)
    as jours_retard,
  case
    when f.montant <= coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0)
      then 'PAYEE'
    when coalesce(p.montant_paye, 0) + coalesce(c.montant_impute, 0) > 0
      then 'INSUFFISANTE'
    when f.date_limite < (now() at time zone 'Africa/Douala')::date
      then 'RETARD'
    when f.date_limite <= (now() at time zone 'Africa/Douala')::date + 7
      then 'EN_ATTENTE'
    else 'OUVERTE'
  end as statut,
  f.archive, f.created_at, f.updated_at,
  f.facture_recurrente_id, f.date_occurrence,
  coalesce(c.montant_impute, 0)::bigint as montant_caution_impute,
  f.reference, f.facture_precedente_id, f.type_contrat, f.contrat_facture_id,
  f.echeance_id
from public.immobilier_factures f
left join lateral (
  select coalesce(sum(case p.sens when 'ENTREE' then p.montant else -p.montant end), 0)::bigint
    as montant_paye
  from public.immobilier_paiements p
  where p.proprietaire_id = f.proprietaire_id
    and (p.facture_id = f.id or
      (f.echeance_id is not null and p.echeance_id = f.echeance_id))
) p on true
left join lateral (
  select coalesce(sum(i.montant), 0)::bigint as montant_impute
  from public.immobilier_imputations_caution i
  where i.facture_id = f.id and i.proprietaire_id = f.proprietaire_id
) c on true;
revoke all on public.immobilier_v_factures from public, anon;
grant select on public.immobilier_v_factures to authenticated;

create or replace function app_private.generer_factures_loyer_immobilier(
  p_proprietaire_id uuid default null
)
returns integer
language plpgsql security definer set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_due record;
  v_facture_id uuid;
  v_created integer := 0;
begin
  for v_due in
    select e.* from public.immobilier_echeances e
    join public.immobilier_contrats c
      on c.id = e.contrat_id and c.proprietaire_id = e.proprietaire_id
    join public.immobilier_locataires l
      on l.id = e.locataire_id and l.proprietaire_id = e.proprietaire_id
    where (p_proprietaire_id is null or e.proprietaire_id = p_proprietaire_id)
      and e.date_limite <= v_today + 7
      and c.archive is false and l.archive is false
    order by e.date_limite, e.id
  loop
    perform pg_advisory_xact_lock(hashtext(v_due.proprietaire_id::text || ':' || v_due.id::text));
    v_facture_id := null;
    select f.id into v_facture_id
    from public.immobilier_factures f
    where f.proprietaire_id = v_due.proprietaire_id
      and (f.echeance_id = v_due.id or (
        f.echeance_id is null and f.locataire_id = v_due.locataire_id
        and f.logement_id = v_due.logement_id and f.nature = 'LOYER'
        and f.periode_debut = v_due.periode_debut and f.periode_fin = v_due.periode_fin
      ))
    order by (f.echeance_id = v_due.id) desc, f.created_at
    limit 1 for update;
    if v_facture_id is null then
      insert into public.immobilier_factures (
        proprietaire_id, locataire_id, logement_id, nature, libelle,
        periode_debut, periode_fin, date_limite, montant, echeance_id
      ) values (
        v_due.proprietaire_id, v_due.locataire_id, v_due.logement_id, 'LOYER',
        format('Règlement de l''échéance du %s', v_due.date_limite),
        v_due.periode_debut, v_due.periode_fin, v_due.date_limite,
        v_due.montant_attendu, v_due.id
      ) returning id into v_facture_id;
      v_created := v_created + 1;
    else
      update public.immobilier_factures f set echeance_id = v_due.id
      where f.id = v_facture_id and f.echeance_id is null;
    end if;
    perform app_private.generer_recu_facture_reglee(v_facture_id, v_due.proprietaire_id);
  end loop;
  return v_created;
end
$function$;
revoke all on function app_private.generer_factures_loyer_immobilier(uuid)
  from public, anon, authenticated;

create or replace function public.modifier_facture_immobiliere(
  p_facture_id uuid,
  p_libelle text,
  p_montant bigint,
  p_date_limite date,
  p_periode_debut date,
  p_periode_fin date
)
returns void
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_facture public.immobilier_factures%rowtype;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501', message = 'Modification de facture refusée.';
  end if;
  if p_facture_id is null or nullif(btrim(p_libelle), '') is null
    or p_montant is null or p_montant <= 0 or p_date_limite is null
    or (p_periode_debut is null) <> (p_periode_fin is null)
    or (p_periode_debut is not null and p_periode_fin < p_periode_debut) then
    raise exception using errcode = '22023', message = 'Informations de facture invalides.';
  end if;
  select f.* into v_facture
  from public.immobilier_factures f
  where f.id = p_facture_id and f.archive is false
  for update;
  if not found or not app_private.immobilier_peut_facturer(v_facture.proprietaire_id) then
    raise exception using errcode = '42501', message = 'Facture inaccessible.';
  end if;
  if v_facture.type_contrat or v_facture.echeance_id is not null then
    raise exception using errcode = '42501',
      message = 'Une facture liée à un contrat ou à une échéance ne peut pas être modifiée ici.';
  end if;
  if exists (
    select 1 from public.immobilier_paiements p
    where p.proprietaire_id = v_facture.proprietaire_id
      and p.facture_id = v_facture.id
  ) or exists (
    select 1 from public.immobilier_recus r
    where r.proprietaire_id = v_facture.proprietaire_id
      and r.facture_id = v_facture.id
  ) then
    raise exception using errcode = '22023',
      message = 'Une facture déjà réglée ne peut plus être modifiée.';
  end if;
  update public.immobilier_factures
  set libelle = btrim(p_libelle), montant = p_montant,
      date_limite = p_date_limite, periode_debut = p_periode_debut,
      periode_fin = p_periode_fin, updated_at = now()
  where id = v_facture.id and proprietaire_id = v_facture.proprietaire_id;
end
$function$;
revoke all on function public.modifier_facture_immobiliere(
  uuid, text, bigint, date, date, date
) from public, anon;
grant execute on function public.modifier_facture_immobiliere(
  uuid, text, bigint, date, date, date
) to authenticated;

create or replace function public.creer_facture_echeance_immobiliere(
  p_echeance_id uuid,
  p_libelle text,
  p_document_path text default null,
  p_justificatif_path text default null,
  p_montant_recu bigint default 0,
  p_date_paiement date default null,
  p_mode_paiement text default 'ESPECE',
  p_observations text default null
)
returns uuid
language plpgsql security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_due public.immobilier_echeances%rowtype;
  v_facture_id uuid;
  v_restant bigint;
begin
  if auth.uid() is null or coalesce(v_role, '') not in
    ('PROPRIETAIRE','GESTIONNAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501',
      message = 'Accès immobilier requis pour créer cette facture.';
  end if;
  if p_echeance_id is null or nullif(btrim(p_libelle), '') is null
    or coalesce(p_montant_recu, 0) < 0 then
    raise exception using errcode = '22023', message = 'Informations de facture invalides.';
  end if;
  select e.* into v_due
  from public.immobilier_echeances e
  join public.immobilier_contrats c
    on c.id = e.contrat_id and c.proprietaire_id = e.proprietaire_id
  join public.immobilier_locataires l
    on l.id = e.locataire_id and l.proprietaire_id = e.proprietaire_id
  where e.id = p_echeance_id and c.archive is false and l.archive is false
    and app_private.immobilier_peut_facturer(e.proprietaire_id)
  for update of e;
  if not found then
    raise exception using errcode = '23503', message = 'Échéance introuvable.';
  end if;
  if p_document_path is not null
    and split_part(p_document_path, '/', 1) <> v_due.proprietaire_id::text then
    raise exception using errcode = '42501', message = 'Document de facture invalide.';
  end if;
  if p_justificatif_path is not null
    and split_part(p_justificatif_path, '/', 1) <> v_due.proprietaire_id::text then
    raise exception using errcode = '42501', message = 'Justificatif de paiement invalide.';
  end if;

  perform pg_advisory_xact_lock(
    hashtext(v_due.proprietaire_id::text || ':' || v_due.id::text)
  );
  select f.id into v_facture_id
  from public.immobilier_factures f
  where f.proprietaire_id = v_due.proprietaire_id
    and f.echeance_id = v_due.id and f.archive is false
  for update;
  if v_facture_id is null then
    insert into public.immobilier_factures (
      proprietaire_id, locataire_id, logement_id, nature, libelle,
      periode_debut, periode_fin, date_limite, montant, document_path,
      echeance_id
    ) values (
      v_due.proprietaire_id, v_due.locataire_id, v_due.logement_id, 'LOYER',
      btrim(p_libelle), v_due.periode_debut, v_due.periode_fin,
      v_due.date_limite, v_due.montant_attendu, p_document_path, v_due.id
    ) returning id into v_facture_id;
  end if;

  select greatest(v.montant_restant, 0)::bigint into v_restant
  from public.immobilier_v_factures v
  where v.id = v_facture_id and v.proprietaire_id = v_due.proprietaire_id;
  if coalesce(p_montant_recu, 0) > coalesce(v_restant, 0) then
    raise exception using errcode = '22023',
      message = 'Le versement dépasse le solde de cette échéance.';
  end if;
  if coalesce(p_montant_recu, 0) > 0 then
    if p_date_paiement is null or p_mode_paiement is null
      or p_mode_paiement not in ('ESPECE','MOMO') then
      raise exception using errcode = '22023',
        message = 'La date et le mode du règlement sont requis.';
    end if;
    perform public.enregistrer_paiement_immobilier(
      gen_random_uuid(), v_due.proprietaire_id, v_due.locataire_id,
      v_due.logement_id, null, v_facture_id, 'LOYER', 'ENTREE',
      p_montant_recu, p_date_paiement, v_due.periode_debut,
      v_due.periode_fin, p_mode_paiement, null, p_justificatif_path,
      p_observations, null
    );
  elsif p_justificatif_path is not null then
    raise exception using errcode = '22023',
      message = 'Un justificatif doit accompagner un règlement.';
  end if;
  return v_facture_id;
end
$function$;
revoke all on function public.creer_facture_echeance_immobiliere(
  uuid, text, text, text, bigint, date, text, text
) from public, anon;
grant execute on function public.creer_facture_echeance_immobiliere(
  uuid, text, text, text, bigint, date, text, text
) to authenticated;

create or replace function app_private.lier_facture_action_echeance()
returns trigger
language plpgsql security definer set search_path = ''
as $function$
declare
  v_echeance_id uuid;
  v_echeance public.immobilier_echeances%rowtype;
  v_facture_id uuid;
begin
  if old.statut = 'VALIDEE' or new.statut <> 'VALIDEE'
    or new.type_action <> 'FACTURE_CREER'
    or nullif(new.donnees->>'echeance_id', '') is null then
    return new;
  end if;
  v_echeance_id := (new.donnees->>'echeance_id')::uuid;
  select e.* into v_echeance
  from public.immobilier_echeances e
  where e.id = v_echeance_id
    and e.proprietaire_id = new.proprietaire_id
    and e.locataire_id = (new.donnees->>'locataire_id')::uuid
    and e.logement_id = (new.donnees->>'logement_id')::uuid;
  if not found then
    raise exception using errcode = '23503',
      message = 'L’échéance choisie n’appartient pas à ce locataire.';
  end if;
  select f.id into v_facture_id
  from public.immobilier_factures f
  where f.proprietaire_id = new.proprietaire_id
    and f.locataire_id = v_echeance.locataire_id
    and f.logement_id = v_echeance.logement_id
    and f.nature = 'LOYER'
    and f.libelle = btrim(new.donnees->>'libelle')
    and f.montant = v_echeance.montant_attendu
    and f.date_limite = v_echeance.date_limite
    and f.periode_debut = v_echeance.periode_debut
    and f.periode_fin = v_echeance.periode_fin
    and f.echeance_id is null and f.archive is false
  order by f.created_at desc
  limit 1 for update;
  if v_facture_id is null then
    raise exception using errcode = '23503',
      message = 'La facture créée pour cette échéance est introuvable.';
  end if;
  update public.immobilier_factures
  set echeance_id = v_echeance.id, updated_at = now()
  where id = v_facture_id and proprietaire_id = new.proprietaire_id;
  return new;
end
$function$;
revoke all on function app_private.lier_facture_action_echeance()
  from public, anon, authenticated;
drop trigger if exists immobilier_lier_facture_action_echeance
  on public.immobilier_actions_gestionnaires;
create trigger immobilier_lier_facture_action_echeance
after update of statut on public.immobilier_actions_gestionnaires
for each row execute function app_private.lier_facture_action_echeance();

notify pgrst, 'reload schema';
