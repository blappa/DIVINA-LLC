alter table public.commandes_fournisseurs
  add column reception_gestionnaire_autorisee boolean not null default false;

create or replace function public.get_bons_fournisseurs_devise()
returns setof jsonb language sql stable security definer set search_path = ''
as $function$
  select to_jsonb(b) || jsonb_build_object(
    'devise', c.devise,
    'taux_usd', case when public.current_employe_role() = 'PROPRIETAIRE' then c.taux_usd end,
    'total_devise', case when public.current_employe_role() = 'PROPRIETAIRE'
      then coalesce(c.total_devise, c.total) end,
    'payee', case when public.current_employe_role() = 'PROPRIETAIRE' then c.payee end,
    'updated_at', c.updated_at,
    'simulation_id', case when public.current_employe_role() = 'PROPRIETAIRE' then c.simulation_id end,
    'simulation_numero', s.numero,
    'issue_de_simulation', c.simulation_id is not null,
    'reception_gestionnaire_autorisee', c.reception_gestionnaire_autorisee)
  from public.get_commandes_fournisseurs() as b
  join public.commandes_fournisseurs as c on c.id = b.id
  left join public.simulations_objectif as s on s.id = c.simulation_id
  order by c.created_at desc
$function$;

create function public.definir_acces_reception_fournisseur(p_commande_id uuid, p_autorise boolean)
returns void language plpgsql security definer set search_path = ''
as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_autorise is null then
    raise exception using errcode = '22023', message = 'Autorisation invalide';
  end if;
  update public.commandes_fournisseurs
    set reception_gestionnaire_autorisee = p_autorise
    where id = p_commande_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
end
$function$;
revoke all on function public.definir_acces_reception_fournisseur(uuid, boolean)
  from public, anon, authenticated;
grant execute on function public.definir_acces_reception_fournisseur(uuid, boolean) to authenticated;

create function public.verifier_acces_reception_fournisseur(p_commande_id uuid)
returns boolean language plpgsql stable security definer set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_autorise boolean;
begin
  if auth.uid() is null or public.current_employe_id() is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  select c.reception_gestionnaire_autorisee into v_autorise
  from public.commandes_fournisseurs c where c.id = p_commande_id;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  return v_role = 'PROPRIETAIRE' or v_autorise;
end
$function$;
revoke all on function public.verifier_acces_reception_fournisseur(uuid)
  from public, anon, authenticated;
grant execute on function public.verifier_acces_reception_fournisseur(uuid) to authenticated;

create function app_private.proteger_reception_gestionnaire()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_autorise boolean;
  v_commande uuid;
begin
  if public.current_employe_role() is distinct from 'GESTIONNAIRE' then
    return new;
  end if;
  if tg_table_name = 'commandes_fournisseurs' then
    v_commande := new.id;
  else
    v_commande := new.commande_id;
  end if;
  select c.reception_gestionnaire_autorisee into v_autorise
  from public.commandes_fournisseurs c where c.id = v_commande for update;
  if v_autorise is distinct from true then
    raise exception using errcode = '42501',
      message = 'Réception non autorisée par le propriétaire';
  end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_reception_gestionnaire() from public, anon, authenticated;

create trigger proteger_reception_ligne_gestionnaire
  before update of qte_recue on public.commandes_fournisseurs_lignes
  for each row when (new.qte_recue is distinct from old.qte_recue)
  execute function app_private.proteger_reception_gestionnaire();
create trigger proteger_reception_statut_gestionnaire
  before update of statut on public.commandes_fournisseurs
  for each row when (new.statut is distinct from old.statut and new.statut in ('PARTIELLE', 'RECUE'))
  execute function app_private.proteger_reception_gestionnaire();

notify pgrst, 'reload schema';