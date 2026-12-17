create table public.evenements_reception_fournisseur (
  commande_id uuid primary key references public.commandes_fournisseurs(id) on delete cascade,
  revision bigint not null default 1
);

alter table public.evenements_reception_fournisseur enable row level security;
revoke all on public.evenements_reception_fournisseur from public, anon, authenticated;
grant select on public.evenements_reception_fournisseur to authenticated;

create policy reception_evenements_lecture on public.evenements_reception_fournisseur
for select to authenticated
using (
  case when (select public.current_employe_role()) in ('PROPRIETAIRE', 'GESTIONNAIRE')
    then public.verifier_acces_reception_fournisseur(commande_id)
    else false
  end
);

create function app_private.signaler_reception_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_commande uuid := case when tg_op = 'DELETE' then old.commande_id else new.commande_id end;
begin
  if exists (select 1 from public.commandes_fournisseurs c where c.id = v_commande) then
    insert into public.evenements_reception_fournisseur(commande_id, revision)
    values (v_commande, 1)
    on conflict (commande_id) do update
      set revision = public.evenements_reception_fournisseur.revision + 1;
  end if;
  return null;
end
$function$;
revoke all on function app_private.signaler_reception_fournisseur() from public, anon, authenticated;

create trigger signaler_reception_fournisseur
after insert or update or delete on public.commandes_fournisseurs_lignes
for each row execute function app_private.signaler_reception_fournisseur();

alter publication supabase_realtime add table public.evenements_reception_fournisseur;