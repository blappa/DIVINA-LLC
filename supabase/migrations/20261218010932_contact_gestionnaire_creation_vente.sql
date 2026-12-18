create or replace function app_private.proteger_contact_commande_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
begin
  if tg_op = 'INSERT' then
    if auth.uid() is not null and v_role <> 'PROPRIETAIRE'
       and new.contact_gestionnaire_autorise then
      raise exception using errcode = '42501', message = 'Seul le propriétaire peut autoriser le contact.';
    end if;
    if auth.uid() is not null and v_role is distinct from 'PROPRIETAIRE'
       and v_role is distinct from 'GESTIONNAIRE'
       and nullif(btrim(coalesce(new.client_telephone, '')), '') is not null then
      raise exception using errcode = '42501', message = 'Le numéro doit être validé par le propriétaire.';
    end if;
    return new;
  end if;

  if new.client_telephone is distinct from old.client_telephone then
    if auth.uid() is not null and v_role is distinct from 'PROPRIETAIRE' then
      raise exception using errcode = '42501', message = 'Le numéro doit être validé par le propriétaire.';
    end if;
    new.contact_gestionnaire_autorise := false;
    delete from app_private.demandes_contact_commande_vente where commande_id = old.id;
    delete from public.notifications_commandes_vente
    where commande_vente_id = old.id and type = 'CONTACT_CLIENT_A_VALIDER';
  elsif auth.uid() is not null and v_role is distinct from 'PROPRIETAIRE'
        and new.contact_gestionnaire_autorise is distinct from old.contact_gestionnaire_autorise then
    raise exception using errcode = '42501', message = 'Seul le propriétaire peut autoriser le contact.';
  end if;
  if new.contact_gestionnaire_autorise
     and nullif(btrim(coalesce(new.client_telephone, '')), '') is null then
    raise exception using errcode = '22023', message = 'Le numéro du client est requis.';
  end if;
  return new;
end
$function$;