create or replace function app_private.proteger_ligne_bon_payee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_principal uuid;
  v_bon_paye boolean;
  v_global_paye boolean;
  v_regle numeric;
  v_prix numeric;
begin
  select coalesce(b.bon_principal_id, b.id), b.payee
  into v_principal, v_bon_paye
  from public.commandes_fournisseurs b where b.id = old.commande_id;
  select b.payee into v_global_paye
  from public.commandes_fournisseurs b where b.id = v_principal for update;
  if (v_global_paye or v_bon_paye) and (
    tg_op = 'DELETE' or
    (to_jsonb(new) - 'qte_recue') is distinct from
      (to_jsonb(old) - 'qte_recue')
  ) then
    raise exception using errcode = '55000',
      message = 'Le bon payé est verrouillé; retournez le règlement avant toute modification';
  end if;
  v_regle := app_private.montant_regle_ligne(old.id);
  if v_regle > 0 then
    if tg_op = 'DELETE' then
      raise exception using errcode = '55000',
        message = 'Une ligne payée ne peut pas être supprimée';
    end if;
    v_prix := coalesce(old.prix_devise, old.prix_achat);
    if new.commande_id is distinct from old.commande_id
      or new.code is distinct from old.code
      or new.prix_devise is distinct from old.prix_devise
      or new.prix_achat is distinct from old.prix_achat
      or new.qte_commandee::numeric * v_prix < v_regle then
      raise exception using errcode = '55000',
        message = 'Les quantités et prix déjà payés sont protégés';
    end if;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_ligne_bon_payee()
  from public, anon, authenticated;

create or replace function app_private.verifier_prix_famille_bons()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_principal uuid;
  v_simulation uuid;
  v_devise text;
  v_payee boolean;
  v_bon_payee boolean;
begin
  select coalesce(b.bon_principal_id, b.id), b.payee
  into v_principal, v_bon_payee
  from public.commandes_fournisseurs b where b.id = new.commande_id;
  select b.simulation_id, b.devise, b.payee
  into v_simulation, v_devise, v_payee
  from public.commandes_fournisseurs b where b.id = v_principal for update;
  if tg_op = 'INSERT' and (v_payee or v_bon_payee) then
    raise exception using errcode = '55000',
      message = 'Le bon payé est verrouillé; retournez le règlement avant toute modification';
  end if;
  if v_simulation is not null and exists (
    select 1
    from public.commandes_fournisseurs_lignes l
    join public.commandes_fournisseurs b on b.id = l.commande_id
    where (b.id = v_principal or b.bon_principal_id = v_principal)
      and l.id is distinct from new.id
      and l.code = new.code
      and (case when v_devise = 'USD' then l.prix_devise
                else coalesce(l.prix_devise, l.prix_achat) end)
        is distinct from
          (case when v_devise = 'USD' then new.prix_devise
                else coalesce(new.prix_devise, new.prix_achat) end)
  ) then
    raise exception using errcode = '22023',
      message = 'Un article de simulation doit conserver le même prix dans tous ses bons';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verifier_prix_famille_bons()
  from public, anon, authenticated;

create function app_private.proteger_sous_bon_paye()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if old.bon_principal_id is not null
    and old.payee
    and (to_jsonb(new) - array[
      'payee', 'updated_at', 'statut', 'archive_le', 'supprime_le'
    ]) is distinct from (to_jsonb(old) - array[
      'payee', 'updated_at', 'statut', 'archive_le', 'supprime_le'
    ]) then
    raise exception using errcode = '55000',
      message = 'Le sous-bon est entièrement payé; retournez un règlement avant toute modification';
  end if;
  return new;
end
$function$;
revoke all on function app_private.proteger_sous_bon_paye()
  from public, anon, authenticated;
create trigger proteger_sous_bon_paye
before update on public.commandes_fournisseurs
for each row execute function app_private.proteger_sous_bon_paye();