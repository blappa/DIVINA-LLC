create or replace function app_private.proteger_ligne_bon_payee()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_principal uuid;
  v_bon_paye boolean;
  v_global_paye boolean;
  v_regle numeric;
  v_prix numeric;
  v_modification boolean;
begin
  select coalesce(b.bon_principal_id, b.id), b.payee
  into v_principal, v_bon_paye
  from public.commandes_fournisseurs b where b.id = old.commande_id;
  select b.payee into v_global_paye
  from public.commandes_fournisseurs b where b.id = v_principal for update;
  v_modification := tg_op = 'DELETE' or (
    (to_jsonb(new) - array['qte_recue', 'dernier_scan_par', 'dernier_scan_le'])
      is distinct from
    (to_jsonb(old) - array['qte_recue', 'dernier_scan_par', 'dernier_scan_le'])
    or (new.qte_recue <= old.qte_recue and
      (new.dernier_scan_par is distinct from old.dernier_scan_par
        or new.dernier_scan_le is distinct from old.dernier_scan_le))
  );
  if (v_global_paye or v_bon_paye) and v_modification then
    raise exception using errcode = '55000',
      message = 'Le bon payé est verrouillé; retournez le règlement avant toute modification';
  end if;
  v_regle := app_private.montant_regle_ligne(old.id);
  v_prix := coalesce(old.prix_devise, old.prix_achat);
  if v_prix > 0 and v_regle >= old.qte_commandee::numeric * v_prix
    and v_modification then
    raise exception using errcode = '55000',
      message = 'Cette ligne est entièrement payée; retournez son règlement avant toute modification';
  end if;
  if v_regle > 0 then
    if tg_op = 'DELETE' then
      raise exception using errcode = '55000', message = 'Une ligne payée ne peut pas être supprimée';
    end if;
    if new.commande_id is distinct from old.commande_id
      or new.code is distinct from old.code
      or new.prix_devise is distinct from old.prix_devise
      or new.prix_achat is distinct from old.prix_achat
      or new.qte_commandee::numeric * v_prix < v_regle then
      raise exception using errcode = '55000',
        message = 'Les quantités et prix déjà payés sont protégés';
    end if;
  end if;
  if v_modification then
    delete from app_private.livraisons_lignes_fournisseurs where ligne_id = old.id;
    delete from app_private.livraisons_bons_fournisseurs where bon_id = old.commande_id;
  end if;
  if tg_op = 'DELETE' then return old; end if;
  return new;
end
$function$;

create or replace function app_private.marquer_scan_reception_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  if new.qte_recue is distinct from old.qte_recue and auth.uid() is not null
    and app_private.peut_consulter_reception_collaborative(new.commande_id) is not true then
    raise exception using errcode = '42501', message = 'Commande inaccessible';
  end if;
  if new.qte_recue > old.qte_recue and auth.uid() is not null then
    new.dernier_scan_par := public.current_employe_id();
    new.dernier_scan_le := clock_timestamp();
  end if;
  return new;
end
$function$;