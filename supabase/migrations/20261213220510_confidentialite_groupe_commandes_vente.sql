create function app_private.groupe_vente_visible(
  p_commande_id uuid,
  p_vendeuse_id uuid
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select app_private.groupe_visible(coalesce(
    (select c.groupe_id from public.commandes_vente c where c.id = p_commande_id),
    app_private.groupe_employe(p_vendeuse_id)
  ))
$function$;
revoke all on function app_private.groupe_vente_visible(uuid, uuid)
  from public, anon, authenticated;
grant execute on function app_private.groupe_vente_visible(uuid, uuid)
  to authenticated;

drop policy isolation_groupe on public.ventes;
create policy isolation_groupe on public.ventes
as restrictive for select to authenticated
using (
  public.current_employe_role() = 'LIVREUR'
  or case
    when exists (
      select 1 from public.commandes_vente c
      where c.id = ventes.commande_vente_id
    ) then app_private.groupe_vente_visible(commande_vente_id, vendeuse_id)
    else app_private.groupe_visible(app_private.groupe_employe(vendeuse_id))
  end
);

-- Toute nouvelle colonne lisible devra recevoir explicitement son droit SELECT.
revoke select on public.commandes_vente from authenticated;
do $grant$
declare
  v_colonnes text;
begin
  select string_agg(quote_ident(a.attname), ', ' order by a.attnum)
  into v_colonnes
  from pg_catalog.pg_attribute a
  where a.attrelid = 'public.commandes_vente'::regclass
    and a.attnum > 0 and not a.attisdropped and a.attname <> 'groupe_id';
  execute format('grant select (%s) on public.commandes_vente to authenticated', v_colonnes);
end
$grant$;