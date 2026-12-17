alter function public.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  set schema app_private;
alter function app_private.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  rename to modifier_bon_fournisseur_avant_verrouillage_reception;
revoke all on function app_private.modifier_bon_fournisseur_avant_verrouillage_reception(uuid, timestamptz, jsonb)
  from public, anon, authenticated;

create function public.modifier_bon_fournisseur(
  p_commande_id uuid, p_version timestamptz, p_lignes jsonb
)
returns void language plpgsql security definer set search_path = ''
as $function$
declare
  v_statut text;
begin
  if public.current_employe_id() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;

  select statut into v_statut from public.commandes_fournisseurs
  where id = p_commande_id for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Bon de commande introuvable';
  end if;
  if v_statut = 'RECUE' then
    raise exception using errcode = '55000',
      message = 'Un bon entièrement reçu ne peut plus être modifié';
  end if;

  perform app_private.modifier_bon_fournisseur_avant_verrouillage_reception(
    p_commande_id, p_version, p_lignes
  );
end
$function$;
revoke all on function public.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  from public, anon, authenticated;
grant execute on function public.modifier_bon_fournisseur(uuid, timestamptz, jsonb)
  to authenticated;