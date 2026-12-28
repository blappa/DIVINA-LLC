-- Ces opérations de session et de notification ne dépendent d'aucun module.
create or replace function public.verifier_modules_requete()
returns void language plpgsql stable security definer set search_path = '' as $$
declare
  route text := trim(both '/' from current_setting('request.path', true));
  profil record;
begin
  if auth.uid() is null then return; end if;
  select e.role, e.actif, d.commerce, d.desactive_sans_module into profil
  from public.employes e
  left join app_private.droits_modules d on d.employe_id = e.id
  where e.auth_user_id = auth.uid();
  if not found or profil.role not in ('PROPRIETAIRE', 'GESTIONNAIRE') then return; end if;
  if route in ('rpc/droits_modules_profils', 'rpc/retirer_appareil_push') then return; end if;
  if profil.desactive_sans_module then
    raise exception 'Profil désactivé.' using errcode = '42501';
  end if;
  if profil.commerce is false and not (
    route ~ '^(rpc/[a-z_]*immobili(er|ere)[a-z_]*|immobilier_[a-z_]+)$'
    or route in ('rpc/enregistrer_appareil_push', 'rpc/notification_couverte_par_push', 'rpc/resoudre_notification_push')
    or (route in ('employes', 'groupes') and current_setting('request.method', true) in ('GET', 'HEAD'))
  ) then
    raise exception 'Accès Commerce désactivé.' using errcode = '42501';
  end if;
end
$$;
notify pgrst, 'reload config';
notify pgrst, 'reload schema';
