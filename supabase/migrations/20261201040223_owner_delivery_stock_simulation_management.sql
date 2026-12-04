drop policy if exists fournisseurs_read_active on public.fournisseurs;
create policy fournisseurs_read_active
  on public.fournisseurs for select to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE');