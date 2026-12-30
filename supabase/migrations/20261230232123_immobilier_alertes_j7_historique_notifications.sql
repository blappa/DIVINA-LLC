-- Keep imminent rent alerts visible even when the app was not opened on J-7,
-- and expose them in the tenant history and the shared Notification tab.

create or replace function app_private.generer_alertes_echeances_7j(
  p_proprietaire_id uuid
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_rows integer := 0;
begin
  insert into app_private.immobilier_alertes_retards (
    proprietaire_id, groupe_id, echeance_id, locataire_id, employe_id,
    evenement, titre, message
  )
  select d.proprietaire_id, d.groupe_id, d.id, d.locataire_id, e.id,
    'ECHEANCE_7J',
    case
      when d.date_limite = v_today + 7 then 'Échéance de loyer dans 7 jours'
      else 'Échéance de loyer à venir'
    end,
    format('%s %s · échéance du %s · dans %s jour(s) · reste %s FCFA.',
      l.prenom, l.nom, d.date_limite, d.date_limite - v_today,
      d.montant_restant)
  from public.immobilier_v_echeances d
  join public.immobilier_locataires l
    on l.id = d.locataire_id and l.proprietaire_id = d.proprietaire_id
  join public.employes e
    on e.groupe_id = d.groupe_id and e.actif is true
    and e.role in ('PROPRIETAIRE','ADMINISTRATEUR')
  where (p_proprietaire_id is null or d.proprietaire_id = p_proprietaire_id)
    and d.groupe_id is not null
    and d.montant_restant > 0
    and d.date_limite > v_today
    and d.date_limite <= v_today + 7
  on conflict (echeance_id, employe_id, evenement) do nothing;

  get diagnostics v_rows = row_count;
  return v_rows;
end
$function$;
revoke all on function app_private.generer_alertes_echeances_7j(uuid)
  from public, anon, authenticated;

create or replace function public.traiter_retards_immobilier(
  p_proprietaire_id uuid
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_owner uuid := p_proprietaire_id;
  v_employee uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_count integer := 0;
begin
  if auth.uid() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE','ADMINISTRATEUR') then
    raise exception using errcode = '42501',
      message = 'Action réservée au propriétaire ou à l’administrateur.';
  end if;
  if v_role = 'PROPRIETAIRE' and v_owner is null then
    v_owner := v_employee;
  end if;
  if v_owner is null or not app_private.immobilier_peut_gerer(v_owner) then
    raise exception using errcode = '42501', message = 'Accès immobilier refusé.';
  end if;

  v_count := app_private.traiter_retards_immobilier(v_owner);
  return v_count + app_private.generer_alertes_echeances_7j(v_owner);
end
$function$;
revoke all on function public.traiter_retards_immobilier(uuid)
  from public, anon;
grant execute on function public.traiter_retards_immobilier(uuid)
  to authenticated;

create or replace function public.lister_alertes_retards_immobilier()
returns table (
  id uuid,
  proprietaire_id uuid,
  locataire_id uuid,
  locataire_nom text,
  evenement text,
  titre text,
  message text,
  date_cible date,
  created_at timestamptz,
  lue_le timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employee uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employee is null then
    raise exception using errcode = '42501', message = 'Profil employé requis.';
  end if;

  return query
  select al.id, al.proprietaire_id, al.locataire_id,
    concat_ws(' ', l.prenom, l.nom), al.evenement, al.titre, al.message,
    e.date_limite, al.created_at, al.lue_le
  from app_private.immobilier_alertes_retards al
  join public.immobilier_locataires l
    on l.id = al.locataire_id and l.proprietaire_id = al.proprietaire_id
  join public.immobilier_echeances e
    on e.id = al.echeance_id and e.proprietaire_id = al.proprietaire_id
  where al.employe_id = v_employee
    and app_private.immobilier_autorise_proprietaire(al.proprietaire_id)
  order by al.created_at desc, al.id;
end
$function$;
revoke all on function public.lister_alertes_retards_immobilier()
  from public, anon;
grant execute on function public.lister_alertes_retards_immobilier()
  to authenticated;

create or replace function public.immobilier_notifications_locataire(
  p_locataire_id uuid
)
returns table (
  id uuid, proprietaire_id uuid, locataire_id uuid, evenement text,
  type_cible text, cible_id uuid, date_cible date, titre text,
  message text, created_at timestamptz, lue_le timestamptz,
  telephone text, whatsapp text
)
language plpgsql
stable
security definer
set search_path = ''
as $function$
begin
  if auth.uid() is null or p_locataire_id is null then
    raise exception using errcode = '42501', message = 'Profil locataire requis.';
  end if;

  return query
  select n.id, n.proprietaire_id, l.id, n.evenement, n.type_cible,
    n.cible_id, n.date_cible, n.titre, n.message, n.created_at,
    lecture.lue_le, l.telephone, l.whatsapp
  from public.immobilier_notifications n
  left join public.immobilier_echeances e
    on n.type_cible = 'ECHEANCE' and e.id = n.cible_id
      and e.proprietaire_id = n.proprietaire_id
  left join public.immobilier_factures f
    on n.type_cible = 'FACTURE' and f.id = n.cible_id
      and f.proprietaire_id = n.proprietaire_id
  left join public.immobilier_contrats c
    on n.type_cible = 'CONTRAT' and c.id = n.cible_id
      and c.proprietaire_id = n.proprietaire_id
  join public.immobilier_locataires l
    on l.id = coalesce(e.locataire_id, f.locataire_id, c.locataire_id)
    and l.proprietaire_id = n.proprietaire_id
  left join public.immobilier_notifications_lectures lecture
    on lecture.notification_id = n.id
    and lecture.employe_id = public.current_employe_id()
  where l.id = p_locataire_id and n.suspendue is false
    and app_private.immobilier_autorise_proprietaire(n.proprietaire_id)

  union all

  select cible.id, a.proprietaire_id, l.id, 'NOTIFICATION', 'ANNONCE',
    a.id, a.created_at::date, a.libelle, a.description,
    cible.created_at, cible.lue_le, l.telephone, l.whatsapp
  from app_private.immobilier_notifications_locataires cible
  join public.immobilier_annonces a on a.id = cible.annonce_id
  join public.immobilier_locataires l
    on l.id = cible.locataire_id and l.proprietaire_id = cible.proprietaire_id
  where cible.locataire_id = p_locataire_id
    and a.categorie = 'NOTIFICATION'
    and app_private.immobilier_autorise_proprietaire(a.proprietaire_id)

  union all

  select al.id, al.proprietaire_id, l.id, al.evenement, 'ECHEANCE',
    e.id, e.date_limite, al.titre, al.message, al.created_at,
    al.lue_le, l.telephone, l.whatsapp
  from app_private.immobilier_alertes_retards al
  join public.immobilier_locataires l
    on l.id = al.locataire_id and l.proprietaire_id = al.proprietaire_id
  join public.immobilier_echeances e
    on e.id = al.echeance_id and e.proprietaire_id = al.proprietaire_id
  where l.id = p_locataire_id
    and al.employe_id = public.current_employe_id()
    and app_private.immobilier_autorise_proprietaire(al.proprietaire_id)
  order by 10 desc;
end
$function$;
revoke all on function public.immobilier_notifications_locataire(uuid)
  from public, anon;
grant execute on function public.immobilier_notifications_locataire(uuid)
  to authenticated;

create or replace function public.marquer_notification_immobilier_lue(
  p_notification_id uuid
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employee uuid := public.current_employe_id();
  v_owner uuid;
begin
  if auth.uid() is null or v_employee is null then
    raise exception using errcode = '42501', message = 'Profil employé requis.';
  end if;

  select n.proprietaire_id into v_owner
  from public.immobilier_notifications n where n.id = p_notification_id;
  if v_owner is not null then
    if not app_private.immobilier_autorise_proprietaire(v_owner) then
      raise exception using errcode = '42501', message = 'Notification inaccessible.';
    end if;
    insert into public.immobilier_notifications_lectures (
      notification_id, employe_id, lue_le
    ) values (p_notification_id, v_employee, now())
    on conflict (notification_id, employe_id) do update
      set lue_le = excluded.lue_le;
    return;
  end if;

  select al.proprietaire_id into v_owner
  from app_private.immobilier_alertes_retards al
  where al.id = p_notification_id and al.employe_id = v_employee;
  if v_owner is not null then
    if not app_private.immobilier_autorise_proprietaire(v_owner) then
      raise exception using errcode = '42501', message = 'Notification inaccessible.';
    end if;
    update app_private.immobilier_alertes_retards
    set lue_le = now()
    where id = p_notification_id and employe_id = v_employee;
    return;
  end if;

  select cible.proprietaire_id into v_owner
  from app_private.immobilier_notifications_locataires cible
  where cible.id = p_notification_id;
  if v_owner is null or not app_private.immobilier_autorise_proprietaire(v_owner) then
    raise exception using errcode = '42501', message = 'Notification inaccessible.';
  end if;
  update app_private.immobilier_notifications_locataires
  set lue_le = now()
  where id = p_notification_id and locataire_id is not null;
end
$function$;
revoke all on function public.marquer_notification_immobilier_lue(uuid)
  from public, anon;
grant execute on function public.marquer_notification_immobilier_lue(uuid)
  to authenticated;

alter table app_private.immobilier_alertes_retards
  drop constraint immobilier_alertes_retards_evenement_check;
alter table app_private.immobilier_alertes_retards
  add constraint immobilier_alertes_retards_evenement_check
  check (evenement in (
    'ECHEANCE_7J', 'ECHEANCE_JOUR', 'RETARD_7J', 'RETARD_14J',
    'RETARD_15J', 'RETARD_21J', 'RETARD_30J', 'RETARD_37J', 'CLOTURE_AUTO'
  ));

create or replace function app_private.traiter_retards_immobilier(
  p_proprietaire_id uuid default null
)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_today date := (now() at time zone 'Africa/Douala')::date;
  v_due record;
  v_count integer := 0;
  v_rows integer := 0;
begin
  perform app_private.generer_factures_loyer_immobilier(p_proprietaire_id);

  insert into app_private.immobilier_alertes_retards (
    proprietaire_id, groupe_id, echeance_id, locataire_id, employe_id,
    evenement, titre, message
  )
  select d.proprietaire_id, d.groupe_id, d.id, d.locataire_id, e.id,
    case when d.date_limite = v_today + 7
      then 'ECHEANCE_7J' else 'ECHEANCE_JOUR' end,
    case when d.date_limite = v_today + 7
      then 'Échéance de loyer dans 7 jours'
      else 'Échéance de loyer à régler aujourd’hui' end,
    format('%s %s · échéance du %s · reste %s FCFA.',
      l.prenom, l.nom, d.date_limite, d.montant_restant)
  from public.immobilier_v_echeances d
  join public.immobilier_locataires l
    on l.id = d.locataire_id and l.proprietaire_id = d.proprietaire_id
  join public.employes e
    on e.groupe_id = d.groupe_id and e.actif is true
    and e.role in ('PROPRIETAIRE','ADMINISTRATEUR')
  where (p_proprietaire_id is null or d.proprietaire_id = p_proprietaire_id)
    and d.groupe_id is not null and d.montant_restant > 0
    and d.date_limite in (v_today + 7, v_today)
  on conflict (echeance_id, employe_id, evenement) do nothing;
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;

  for v_due in
    select d.* from public.immobilier_v_echeances d
    where (p_proprietaire_id is null or d.proprietaire_id = p_proprietaire_id)
      and d.montant_restant > 0 and d.jours_retard >= 7
  loop
    if v_due.jours_retard = 7 then
      insert into app_private.immobilier_alertes_retards (
        proprietaire_id, groupe_id, echeance_id, locataire_id, employe_id,
        evenement, titre, message
      )
      select v_due.proprietaire_id, v_due.groupe_id, v_due.id,
        v_due.locataire_id, e.id, 'RETARD_7J',
        'Échéance de loyer en retard depuis 7 jours',
        format('%s %s · échéance du %s · 7 jours de retard · reste %s FCFA.',
          l.prenom, l.nom, v_due.date_limite, v_due.montant_restant)
      from public.employes e
      join public.immobilier_locataires l
        on l.id = v_due.locataire_id and l.proprietaire_id = v_due.proprietaire_id
      where e.groupe_id = v_due.groupe_id and e.actif is true
        and e.role in ('PROPRIETAIRE','ADMINISTRATEUR')
      on conflict (echeance_id, employe_id, evenement) do nothing;
      get diagnostics v_rows = row_count;
      v_count := v_count + v_rows;
    end if;

    if v_due.jours_retard >= 15 then
      insert into public.immobilier_documents_locataires (
        proprietaire_id, locataire_id, groupe_id, echeance_id,
        categorie, titre, date_document, contenu, cree_par
      )
      select v_due.proprietaire_id, v_due.locataire_id, v_due.groupe_id,
        v_due.id, 'AVERTISSEMENT', 'Avertissement · retard de loyer', v_today,
        format('AVERTISSEMENT DE PAIEMENT\n\nÀ l’attention de %s %s\n\nVotre échéance de loyer du %s, d’un montant restant de %s FCFA, présente %s jours de retard. Nous vous prions de régulariser votre situation auprès de DIVINA LLC.\n\nFait le %s.',
          l.prenom, l.nom, v_due.date_limite, v_due.montant_restant,
          v_due.jours_retard, v_today), v_due.proprietaire_id
      from public.immobilier_locataires l
      where l.id = v_due.locataire_id and l.proprietaire_id = v_due.proprietaire_id
      on conflict (proprietaire_id, locataire_id, echeance_id, categorie)
        where echeance_id is not null do nothing;

      insert into app_private.immobilier_alertes_retards (
        proprietaire_id, groupe_id, echeance_id, locataire_id, employe_id,
        evenement, titre, message
      )
      select v_due.proprietaire_id, v_due.groupe_id, v_due.id,
        v_due.locataire_id, e.id, 'RETARD_15J',
        'Avertissement prêt à envoyer au locataire',
        format('L’avertissement de %s %s a été ajouté à ses documents après %s jours de retard. Envoyez-le au locataire.',
          l.prenom, l.nom, v_due.jours_retard)
      from public.employes e
      join public.immobilier_locataires l
        on l.id = v_due.locataire_id and l.proprietaire_id = v_due.proprietaire_id
      where e.groupe_id = v_due.groupe_id and e.actif is true
        and e.role in ('PROPRIETAIRE','ADMINISTRATEUR')
      on conflict (echeance_id, employe_id, evenement) do nothing;
      get diagnostics v_rows = row_count;
      v_count := v_count + v_rows;
    end if;

    if v_due.jours_retard >= 21 then
      insert into public.immobilier_documents_locataires (
        proprietaire_id, locataire_id, groupe_id, echeance_id,
        categorie, titre, date_document, contenu, cree_par
      )
      select v_due.proprietaire_id, v_due.locataire_id, v_due.groupe_id,
        v_due.id, 'MISE_EN_DEMEURE', 'Mise en demeure · loyer impayé', v_today,
        format('MISE EN DEMEURE\n\nÀ l’attention de %s %s\n\nMalgré l’avertissement qui vous a été adressé, l’échéance de loyer du %s reste impayée à hauteur de %s FCFA, soit %s jours de retard. Nous vous mettons en demeure de régulariser cette somme dans les meilleurs délais.\n\nFait le %s.\nDIVINA LLC',
          l.prenom, l.nom, v_due.date_limite, v_due.montant_restant,
          v_due.jours_retard, v_today), v_due.proprietaire_id
      from public.immobilier_locataires l
      where l.id = v_due.locataire_id and l.proprietaire_id = v_due.proprietaire_id
      on conflict (proprietaire_id, locataire_id, echeance_id, categorie)
        where echeance_id is not null do nothing;

      insert into app_private.immobilier_alertes_retards (
        proprietaire_id, groupe_id, echeance_id, locataire_id, employe_id,
        evenement, titre, message
      )
      select v_due.proprietaire_id, v_due.groupe_id, v_due.id,
        v_due.locataire_id, e.id, 'RETARD_21J',
        'Mise en demeure prête à envoyer au locataire',
        format('La mise en demeure de %s %s a été ajoutée à ses documents après %s jours de retard. Envoyez-la au locataire.',
          l.prenom, l.nom, v_due.jours_retard)
      from public.employes e
      join public.immobilier_locataires l
        on l.id = v_due.locataire_id and l.proprietaire_id = v_due.proprietaire_id
      where e.groupe_id = v_due.groupe_id and e.actif is true
        and e.role in ('PROPRIETAIRE','ADMINISTRATEUR')
      on conflict (echeance_id, employe_id, evenement) do nothing;
      get diagnostics v_rows = row_count;
      v_count := v_count + v_rows;
    end if;

    if v_due.jours_retard >= 44 then
      insert into public.immobilier_notifications (
        proprietaire_id, evenement, type_cible, cible_id, date_cible, titre, message
      ) values (
        v_due.proprietaire_id, 'RETARD_CLOTURE_AUTO', 'ECHEANCE', v_due.id,
        v_due.date_limite + 44, 'Profil locataire clôturé automatiquement',
        format('Le profil a été clôturé et le contrat rompu après %s jours de retard de paiement. Une régularisation reste nécessaire.',
          v_due.jours_retard)
      ) on conflict (proprietaire_id, evenement, type_cible, cible_id, date_cible)
        do nothing;
    end if;
  end loop;

  update public.immobilier_contrats c set
    statut = 'RUPTURE', date_cloture = v_today, updated_at = now()
  where (p_proprietaire_id is null or c.proprietaire_id = p_proprietaire_id)
    and c.archive is false and c.statut = 'ACTIF'
    and exists (
      select 1 from public.immobilier_v_echeances d
      where d.proprietaire_id = c.proprietaire_id and d.locataire_id = c.locataire_id
        and d.montant_restant > 0 and d.jours_retard >= 44
    );
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;

  update public.immobilier_locataires l set
    statut_profil = 'CLOTURE', date_sortie = v_today, updated_at = now()
  where (p_proprietaire_id is null or l.proprietaire_id = p_proprietaire_id)
    and l.archive is false and l.statut_profil = 'ACTIF'
    and exists (
      select 1 from public.immobilier_v_echeances d
      where d.proprietaire_id = l.proprietaire_id and d.locataire_id = l.id
        and d.montant_restant > 0 and d.jours_retard >= 44
    );
  get diagnostics v_rows = row_count;
  v_count := v_count + v_rows;

  update public.immobilier_logements g set statut = 'DISPONIBLE', updated_at = now()
  where (p_proprietaire_id is null or g.proprietaire_id = p_proprietaire_id)
    and not g.archive
    and exists (
      select 1 from public.immobilier_locataires l
      where l.proprietaire_id = g.proprietaire_id and l.logement_id = g.id
        and l.statut_profil = 'CLOTURE' and l.date_sortie = v_today
    )
    and not exists (
      select 1 from public.immobilier_locataires l
      where l.proprietaire_id = g.proprietaire_id and l.logement_id = g.id
        and l.archive is false and l.date_sortie is null
    );

  update public.immobilier_notifications n set suspendue = true
  where n.suspendue is false and n.evenement <> 'RETARD_CLOTURE_AUTO'
    and (p_proprietaire_id is null or n.proprietaire_id = p_proprietaire_id)
    and (
      (n.type_cible = 'ECHEANCE' and exists (
        select 1 from public.immobilier_echeances e
        join public.immobilier_locataires l on l.id = e.locataire_id
          and l.proprietaire_id = e.proprietaire_id
        where e.id = n.cible_id and e.proprietaire_id = n.proprietaire_id
          and l.statut_profil = 'CLOTURE'
      )) or
      (n.type_cible = 'FACTURE' and exists (
        select 1 from public.immobilier_factures f
        join public.immobilier_locataires l on l.id = f.locataire_id
          and l.proprietaire_id = f.proprietaire_id
        where f.id = n.cible_id and f.proprietaire_id = n.proprietaire_id
          and l.statut_profil = 'CLOTURE'
      ))
    );

  insert into app_private.immobilier_alertes_retards (
    proprietaire_id, groupe_id, echeance_id, locataire_id, employe_id,
    evenement, titre, message
  )
  select distinct on (d.locataire_id, e.id)
    d.proprietaire_id, d.groupe_id, d.id, d.locataire_id, e.id,
    'CLOTURE_AUTO', 'Clôture automatique après 44 jours de retard',
    format('Le profil de %s %s a été clôturé et son contrat rompu après %s jours de retard.',
      l.prenom, l.nom, d.jours_retard)
  from public.immobilier_v_echeances d
  join public.immobilier_locataires l
    on l.id = d.locataire_id and l.proprietaire_id = d.proprietaire_id
  join public.employes e
    on e.groupe_id = d.groupe_id and e.actif is true
    and e.role in ('PROPRIETAIRE','ADMINISTRATEUR')
  where (p_proprietaire_id is null or d.proprietaire_id = p_proprietaire_id)
    and d.montant_restant > 0 and d.jours_retard >= 44
  order by d.locataire_id, e.id, d.jours_retard desc
  on conflict (echeance_id, employe_id, evenement) do nothing;
  get diagnostics v_rows = row_count;
  return v_count + v_rows;
end
$function$;
revoke all on function app_private.traiter_retards_immobilier(uuid)
  from public, anon, authenticated;

notify pgrst, 'reload schema';
