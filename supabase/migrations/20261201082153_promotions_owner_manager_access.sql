grant insert, update, delete on public.promotions to authenticated;
grant select (id, nom, actif) on public.articles to authenticated;

drop policy if exists promotions_read_gestionnaire on public.promotions;
create policy promotions_read_gestionnaire
  on public.promotions for select to authenticated
  using ((select public.current_employe_role()) = 'GESTIONNAIRE');