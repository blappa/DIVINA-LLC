drop policy if exists groupes_lecture on public.groupes;

create policy groupes_lecture on public.groupes
for select to authenticated
using (
  (select public.current_employe_id()) is not null
  and (select public.current_employe_role()) = 'PROPRIETAIRE'
);