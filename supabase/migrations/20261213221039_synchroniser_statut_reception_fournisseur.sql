create function app_private.signaler_statut_reception_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
begin
  insert into public.evenements_reception_fournisseur(commande_id, revision)
  values (new.id, 1)
  on conflict (commande_id) do update
    set revision = public.evenements_reception_fournisseur.revision + 1;
  return null;
end
$function$;
revoke all on function app_private.signaler_statut_reception_fournisseur()
  from public, anon, authenticated;

create trigger signaler_statut_reception_fournisseur
after update of statut, payee, reception_gestionnaire_autorisee
on public.commandes_fournisseurs
for each row when (
  new.statut is distinct from old.statut
  or new.payee is distinct from old.payee
  or new.reception_gestionnaire_autorisee is distinct from old.reception_gestionnaire_autorisee
)
execute function app_private.signaler_statut_reception_fournisseur();