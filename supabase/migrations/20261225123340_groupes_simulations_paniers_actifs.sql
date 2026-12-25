create function app_private.verifier_groupe_nouvelle_operation(p_groupe_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_actif boolean;
begin
  if p_groupe_id is null then
    return;
  end if;
  select g.actif into v_actif
  from public.groupes g
  where g.id = p_groupe_id
  for share;
  if not found then
    raise exception using errcode = '23503', message = 'Groupe introuvable';
  end if;
  if not v_actif then
    raise exception using errcode = '55000',
      message = 'Ce groupe est désactivé : nouvelle opération interdite';
  end if;
end
$function$;
revoke all on function app_private.verifier_groupe_nouvelle_operation(uuid)
  from public, anon, authenticated;

create function app_private.verifier_groupe_nouvelle_simulation()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_groupe_createur uuid;
begin
  if public.current_employe_id() is distinct from new.cree_par then
    perform app_private.verifier_groupe_operation_employe(public.current_employe_id());
  end if;
  perform app_private.verifier_groupe_operation_employe(new.cree_par);
  if new.groupe_id is null then
    select e.groupe_id into v_groupe_createur
    from public.employes e where e.id = new.cree_par;
    new.groupe_id := v_groupe_createur;
  end if;
  perform app_private.verifier_groupe_nouvelle_operation(new.groupe_id);
  return new;
end
$function$;
revoke all on function app_private.verifier_groupe_nouvelle_simulation()
  from public, anon, authenticated;

create trigger verifier_groupe_nouvelle_simulation
before insert on public.simulations_objectif
for each row execute function app_private.verifier_groupe_nouvelle_simulation();

create function app_private.verifier_groupe_nouveau_panier()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if public.current_employe_id() is distinct from new.createur then
    perform app_private.verifier_groupe_operation_employe(public.current_employe_id());
  end if;
  perform app_private.verifier_groupe_operation_employe(new.createur);
  perform app_private.verifier_groupe_nouvelle_operation(new.groupe_id);
  return new;
end
$function$;
revoke all on function app_private.verifier_groupe_nouveau_panier()
  from public, anon, authenticated;

create trigger verifier_groupe_nouveau_panier
before insert on app_private.paniers_partages
for each row execute function app_private.verifier_groupe_nouveau_panier();

create or replace function public.enregistrer_simulation_avec_groupe(
  p_objectif_id uuid, p_montant_cible integer, p_debut date, p_fin date,
  p_cout_achat_total bigint, p_revenu_prevu_total bigint,
  p_quantite_totale integer, p_lignes jsonb, p_criteres jsonb, p_groupe_id uuid,
  p_frequence text, p_suivre boolean
)
returns uuid language plpgsql security definer set search_path = ''
as $function$
declare
  v_id uuid;
  v_objectif_id uuid := p_objectif_id;
  v_employe uuid := public.current_employe_id();
begin
  if auth.uid() is null or v_employe is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE'
    or not exists (
      select 1 from public.employes e
      where e.id = v_employe and e.auth_user_id = auth.uid() and e.actif is true
    ) then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire actif';
  end if;
  perform app_private.verifier_groupe_operation_employe(v_employe);
  if p_groupe_id is not null then
    if app_private.mon_groupe() is not null
      and p_groupe_id is distinct from app_private.mon_groupe() then
      raise exception using errcode = '42501', message = 'Groupe non autorisé';
    end if;
    perform app_private.verifier_groupe_nouvelle_operation(p_groupe_id);
  end if;
  if v_objectif_id is null then
    v_objectif_id := (public.creer_objectif_ca(
      p_montant_cible, p_debut, p_fin, p_frequence, p_suivre
    ) ->> 'id')::uuid;
  end if;
  if p_criteres is null then
    v_id := public.enregistrer_simulation_objectif(
      v_objectif_id, p_montant_cible, p_debut, p_fin, p_cout_achat_total,
      p_revenu_prevu_total, p_quantite_totale, p_lignes
    );
  else
    v_id := public.enregistrer_simulation_avec_criteres(
      v_objectif_id, p_montant_cible, p_debut, p_fin, p_cout_achat_total,
      p_revenu_prevu_total, p_quantite_totale, p_lignes, p_criteres
    );
  end if;
  if p_groupe_id is not null then
    perform public.definir_groupe_simulation(v_id, p_groupe_id);
  end if;
  return v_id;
end
$function$;
revoke all on function public.enregistrer_simulation_avec_groupe(
  uuid, integer, date, date, bigint, bigint, integer, jsonb, jsonb, uuid, text, boolean
) from public, anon, authenticated;
grant execute on function public.enregistrer_simulation_avec_groupe(
  uuid, integer, date, date, bigint, bigint, integer, jsonb, jsonb, uuid, text, boolean
) to authenticated;