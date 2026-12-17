alter table public.depenses
  add column recompensee boolean not null default false;

alter table public.tresorerie_mouvements
  add column depense_reference uuid,
  add column reference_transaction text,
  add column recompense_depense boolean not null default false;

create unique index tresorerie_recompense_depense_unique
  on public.tresorerie_mouvements (depense_reference)
  where recompense_depense and depense_reference is not null;

create table app_private.depenses_recompensees (
  depense_id uuid primary key,
  numero_depense text not null,
  libelle text not null,
  montant integer not null check (montant > 0),
  date_depense date not null,
  employe_id uuid,
  employe_nom text,
  groupe_id uuid,
  groupe_label text,
  compte text not null
);
revoke all on app_private.depenses_recompensees from public, anon, authenticated;

create function app_private.verifier_depense_recompensee()
returns trigger language plpgsql set search_path = ''
as $function$
begin
  if new.recompensee and (
    auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE'
  ) then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire peut créer une dépense récompensée';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_depense_recompensee()
  from public, anon, authenticated;
create trigger verifier_depense_recompensee
  before insert on public.depenses
  for each row execute function app_private.verifier_depense_recompensee();

create or replace function public.enregistrer_mouvement_depense_validee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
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
    type, montant, compte_source_type, description, depense_id, cree_par,
    depense_reference, reference_transaction
  ) values (
    'RETRAIT', new.montant, v_compte,
    format('Dépense %s : %s', new.numero_depense, new.libelle),
    new.id, v_acteur, new.id, new.numero_depense
  );

  if new.recompensee then
    insert into app_private.depenses_recompensees (
      depense_id, numero_depense, libelle, montant, date_depense,
      employe_id, employe_nom, groupe_id, groupe_label, compte
    )
    select new.id, new.numero_depense, new.libelle, new.montant, new.date_depense,
      e.id, nullif(btrim(concat_ws(' ', e.prenom, e.nom)), ''),
      e.groupe_id, g.label, v_compte
    from public.employes e
    left join public.groupes g on g.id = e.groupe_id
    where e.id = new.cree_par;
    if not found then
      raise exception using errcode = 'P0002', message = 'Auteur de la dépense introuvable';
    end if;
    update public.tresorerie_comptes
    set solde = solde + new.montant, updated_at = now()
    where type = v_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_dest_type, description, cree_par,
      depense_reference, reference_transaction, recompense_depense
    ) values (
      'VERSEMENT', new.montant, v_compte,
      format('Récompense dépense %s : %s', new.numero_depense, new.libelle),
      v_acteur, new.id, new.numero_depense, true
    );
  end if;
  return new;
end
$function$;

create or replace function public.obtenir_historique_mouvements(p_limite integer default 50)
returns table (
  id uuid, type text, montant bigint, compte_source_type text,
  compte_dest_type text, description text, created_at timestamp without time zone,
  numero_commande text, numero_depense text
)
language plpgsql security definer set search_path = ''
as $function$
begin
  if public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Seul le propriétaire peut voir l’historique';
  end if;
  if p_limite is null or p_limite < 1 then
    raise exception using errcode = '22023', message = 'Limite invalide';
  end if;
  return query
  select m.id, m.type, m.montant, m.compte_source_type, m.compte_dest_type,
    m.description, m.created_at, m.numero_commande,
    coalesce(d.numero_depense, m.reference_transaction)
  from public.tresorerie_mouvements m
  left join public.depenses d on d.id = m.depense_id
  order by m.created_at desc, m.id desc
  limit p_limite;
end
$function$;

create function public.obtenir_depenses_recompensees()
returns table (
  depense_id uuid, numero_depense text, libelle text, montant integer,
  date_depense date, employe_id uuid, employe_nom text,
  groupe_id uuid, groupe_label text, compte text, montant_recompense bigint
)
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
  select d.depense_id, d.numero_depense, d.libelle, d.montant, d.date_depense,
    d.employe_id, d.employe_nom, d.groupe_id, d.groupe_label, d.compte,
    coalesce(sum(m.montant), 0)::bigint
  from app_private.depenses_recompensees d
  left join public.tresorerie_mouvements m
    on m.depense_reference = d.depense_id
    and m.recompense_depense and m.type = 'VERSEMENT'
  group by d.depense_id
  order by d.date_depense desc, d.depense_id;
end
$function$;
revoke all on function public.obtenir_depenses_recompensees() from public, anon, authenticated;
grant execute on function public.obtenir_depenses_recompensees() to authenticated;

notify pgrst, 'reload schema';