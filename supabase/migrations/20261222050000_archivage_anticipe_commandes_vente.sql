alter table public.commandes_vente
  add column if not exists archive_le timestamptz;
create index if not exists commandes_vente_archive_le_idx
  on public.commandes_vente (archive_le desc)
  where archive_le is not null;
grant select (archive_le) on public.commandes_vente to authenticated;
create or replace function public.archiver_commande_vente(p_commande_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_role text := public.current_employe_role();
  v_employe_id uuid := public.current_employe_id();
  v_createur uuid;
  v_assigne uuid;
begin
  if auth.uid() is null or v_employe_id is null
    or v_role not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using
      errcode = '42501', message = 'Employé non autorisé';
  end if;

  select c.cree_par, c.assigne_a
  into v_createur, v_assigne
  from public.commandes_vente as c
  where c.id = p_commande_id
    and app_private.groupe_vente_visible(c.id, v_employe_id);

  if not found then
    raise exception using errcode = 'P0002', message = 'Commande introuvable';
  end if;

  if v_role = 'VENDEUR'
    and not coalesce(
      v_createur = v_employe_id
      or v_assigne = v_employe_id
      or exists (
        select 1
        from public.commandes_vente_assignees as a
        where a.commande_id = p_commande_id
          and a.employe_id = v_employe_id
      ),
      false
    ) then
    raise exception using
      errcode = '42501', message = 'Cette commande ne vous est pas attribuée';
  end if;

  update public.commandes_vente
  set archive_le = coalesce(archive_le, clock_timestamp())
  where id = p_commande_id;
end
$function$;
revoke all on function public.archiver_commande_vente(uuid)
  from public, anon, authenticated;
grant execute on function public.archiver_commande_vente(uuid)
  to authenticated;
notify pgrst, 'reload schema';
