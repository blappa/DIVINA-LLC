grant delete on public.demandes_reimpression_etiquette to authenticated;

create policy demandes_reimpression_suppression_proprietaire
  on public.demandes_reimpression_etiquette for delete to authenticated
  using (
    (select auth.uid()) is not null
    and (select public.current_employe_role()) = 'PROPRIETAIRE'
  );

create function public.supprimer_demande_reimpression(
  p_demande_id uuid,
  p_statut text
)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  if p_statut is null or p_statut not in ('A_IMPRIMER', 'TERMINEE') then
    raise exception using errcode = '22023', message = 'Statut invalide';
  end if;
  delete from public.demandes_reimpression_etiquette
  where id = p_demande_id and statut = p_statut;
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Demande introuvable ou son statut a changé. Actualisez la liste.';
  end if;
end
$function$;

revoke all on function public.supprimer_demande_reimpression(uuid, text)
  from public, anon, authenticated;
grant execute on function public.supprimer_demande_reimpression(uuid, text)
  to authenticated;