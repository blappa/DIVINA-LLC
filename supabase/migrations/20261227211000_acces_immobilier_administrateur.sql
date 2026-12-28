create or replace function public.immobilier_proprietaires_accessibles()
returns table(proprietaire_id uuid, nom text, actif_module boolean, groupe_id uuid)
language sql stable security definer set search_path = ''
as $fonction$
  select e.id, concat_ws(' ', e.prenom, e.nom), coalesce(a.actif, false),
         case when app_private.est_administrateur_actif() then e.groupe_id
              else app_private.mon_groupe() end
  from public.employes e
  left join public.immobilier_acces_proprietaires a on a.proprietaire_id = e.id
  where e.role = 'PROPRIETAIRE' and (
    app_private.est_administrateur_actif()
    or app_private.immobilier_autorise_proprietaire(e.id)
  )
  order by (e.id = public.current_employe_id()) desc, e.actif desc, e.prenom, e.nom, e.id
$fonction$;
notify pgrst, 'reload schema';
