create table app_private.reports_livraison_fournisseur (
  bon_id uuid primary key references public.commandes_fournisseurs(id) on delete cascade,
  reporte_le timestamptz not null default clock_timestamp()
);

alter table app_private.reports_livraison_fournisseur enable row level security;
revoke all on app_private.reports_livraison_fournisseur from public, anon, authenticated;

create function app_private.signaler_report_livraison()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.date_prevue > old.date_prevue
    and exists (
      select 1 from public.commandes_fournisseurs_lignes l
      join public.commandes_fournisseurs b on b.id = l.commande_id
      where (b.id = new.id or (new.bon_principal_id is null and b.bon_principal_id = new.id))
        and b.statut <> 'ANNULEE' and b.supprime_le is null
    )
    and not exists (
      select 1 from public.commandes_fournisseurs_lignes l
      join public.commandes_fournisseurs b on b.id = l.commande_id
      where (b.id = new.id or (new.bon_principal_id is null and b.bon_principal_id = new.id))
        and b.statut <> 'ANNULEE' and b.supprime_le is null
        and app_private.ligne_fournisseur_receptionnable(l.id) is distinct from true
    ) then
    insert into app_private.reports_livraison_fournisseur (bon_id)
    values (new.id)
    on conflict (bon_id) do update set reporte_le = clock_timestamp();
  end if;
  return new;
end
$function$;
revoke all on function app_private.signaler_report_livraison() from public, anon, authenticated;

create trigger signaler_report_livraison
after update of date_prevue on public.commandes_fournisseurs
for each row execute function app_private.signaler_report_livraison();

create function app_private.terminer_report_apres_livraison()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon_id uuid;
begin
  if tg_table_name = 'livraisons_bons_fournisseurs' then
    v_bon_id := new.bon_id;
  else
    select commande_id into v_bon_id
    from public.commandes_fournisseurs_lignes where id = new.ligne_id;
  end if;
  delete from app_private.reports_livraison_fournisseur report
  using public.commandes_fournisseurs parent, public.commandes_fournisseurs bon
  where bon.id = v_bon_id and parent.id = report.bon_id
    and (parent.id = bon.id or parent.id = bon.bon_principal_id)
    and exists (
      select 1 from public.commandes_fournisseurs_lignes l
      join public.commandes_fournisseurs membre on membre.id = l.commande_id
      where (membre.id = parent.id or
        (parent.bon_principal_id is null and membre.bon_principal_id = parent.id))
        and membre.statut <> 'ANNULEE' and membre.supprime_le is null
    )
    and not exists (
      select 1 from public.commandes_fournisseurs_lignes l
      join public.commandes_fournisseurs membre on membre.id = l.commande_id
      where (membre.id = parent.id or
        (parent.bon_principal_id is null and membre.bon_principal_id = parent.id))
        and membre.statut <> 'ANNULEE' and membre.supprime_le is null
        and app_private.ligne_fournisseur_receptionnable(l.id) is distinct from true
    );
  return new;
end
$function$;
revoke all on function app_private.terminer_report_apres_livraison() from public, anon, authenticated;

create trigger terminer_report_apres_livraison_bon
after insert on app_private.livraisons_bons_fournisseurs
for each row execute function app_private.terminer_report_apres_livraison();

create trigger terminer_report_apres_livraison_ligne
after insert on app_private.livraisons_lignes_fournisseurs
for each row execute function app_private.terminer_report_apres_livraison();

alter function app_private.get_bons_avec_compteurs() rename to get_bons_avant_report_livraison;
revoke all on function app_private.get_bons_avant_report_livraison() from public, anon, authenticated;

create function app_private.get_bons_avec_compteurs()
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select bon.valeur || jsonb_build_object(
    'livraison_reportee', report.bon_id is not null
  )
  from app_private.get_bons_avant_report_livraison() with ordinality as bon(valeur, rang)
  left join app_private.reports_livraison_fournisseur report
    on report.bon_id = (bon.valeur ->> 'id')::uuid
  order by bon.rang
$function$;
revoke all on function app_private.get_bons_avec_compteurs() from public, anon, authenticated;
grant execute on function app_private.get_bons_avec_compteurs() to authenticated;

create function public.confirmer_livraison_fournisseur_reportee(p_bon_id uuid)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_bon jsonb;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  perform 1 from public.commandes_fournisseurs where id = p_bon_id for update;
  select valeur into v_bon from app_private.get_bons_avant_report_livraison() valeur
  where valeur ->> 'id' = p_bon_id::text;
  if v_bon is null or v_bon ->> 'statut' not in ('EN_ATTENTE', 'PARTIELLE')
    or v_bon ->> 'statut_paiement' is distinct from 'PAYE'
    or (v_bon ->> 'livraison_complete')::boolean is distinct from true then
    raise exception using errcode = '55000',
      message = 'Le bon doit être payé et livré avant confirmation';
  end if;
  delete from app_private.reports_livraison_fournisseur where bon_id = p_bon_id;
  if not found then
    raise exception using errcode = '55000', message = 'Aucun report à confirmer';
  end if;
end
$function$;
revoke all on function public.confirmer_livraison_fournisseur_reportee(uuid)
  from public, anon, authenticated;
grant execute on function public.confirmer_livraison_fournisseur_reportee(uuid) to authenticated;