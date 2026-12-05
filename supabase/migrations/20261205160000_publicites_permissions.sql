-- Amélioration des permissions sur les publicités
-- Ajouter colonne assigned_to pour permettre au propriétaire d'assigner une publicité à un gestionnaire

alter table public.publicites 
  add column if not exists assigned_to uuid references public.employes (id) on delete set null;

-- Remplacer les policies pour gérer les permissions correctement
-- DROP old policies - vérifier et drop toutes les policies existantes
drop policy if exists publicites_gestion on public.publicites;
drop policy if exists publicite_articles_gestion on public.publicite_articles;
drop policy if exists publicites_proprietaire_view on public.publicites;
drop policy if exists publicites_gestionnaire_view on public.publicites;
drop policy if exists publicites_proprietaire_create on public.publicites;
drop policy if exists publicites_gestionnaire_create on public.publicites;
drop policy if exists publicites_proprietaire_update on public.publicites;
drop policy if exists publicites_gestionnaire_update on public.publicites;
drop policy if exists publicites_proprietaire_delete on public.publicites;
drop policy if exists publicites_gestionnaire_delete on public.publicites;
drop policy if exists publicite_articles_proprietaire_view on public.publicite_articles;
drop policy if exists publicite_articles_gestionnaire_view on public.publicite_articles;
drop policy if exists publicite_articles_proprietaire_write on public.publicite_articles;
drop policy if exists publicite_articles_gestionnaire_write on public.publicite_articles;

-- NEW POLICIES FOR publicites

-- Le propriétaire voit toutes les publicités
create policy publicites_proprietaire_view on public.publicites
  for select to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE');

-- Le gestionnaire voit ses propres publicités (créées par lui ou assignées à lui)
create policy publicites_gestionnaire_view on public.publicites
  for select to authenticated
  using (
    public.current_employe_role() = 'GESTIONNAIRE'
    and (cree_par = public.current_employe_id() or assigned_to = public.current_employe_id())
  );

-- Le propriétaire peut créer des publicités
create policy publicites_proprietaire_create on public.publicites
  for insert to authenticated
  with check (
    public.current_employe_role() = 'PROPRIETAIRE'
    and cree_par = public.current_employe_id()
  );

-- Le gestionnaire peut créer des publicités
create policy publicites_gestionnaire_create on public.publicites
  for insert to authenticated
  with check (
    public.current_employe_role() = 'GESTIONNAIRE'
    and cree_par = public.current_employe_id()
  );

-- Le propriétaire peut modifier toutes les publicités (notamment assigner)
create policy publicites_proprietaire_update on public.publicites
  for update to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE')
  with check (public.current_employe_role() = 'PROPRIETAIRE');

-- Le gestionnaire ne peut modifier que ses propres publicités (celles qu'il a créées)
create policy publicites_gestionnaire_update on public.publicites
  for update to authenticated
  using (
    public.current_employe_role() = 'GESTIONNAIRE'
    and cree_par = public.current_employe_id()
  )
  with check (
    public.current_employe_role() = 'GESTIONNAIRE'
    and cree_par = public.current_employe_id()
  );

-- Le propriétaire peut supprimer toutes les publicités (sauf celles qu'il a créées, contrôlé par application)
-- Remarque: Le propriétaire CRÉE des publicités, les gestionnaires les reçoivent assignées
-- Donc on empêche la suppression des publicités créées par le propriétaire
create policy publicites_proprietaire_delete on public.publicites
  for delete to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    and cree_par != public.current_employe_id()
  );

-- Le gestionnaire peut supprimer ses propres publicités (celles qu'il a créées, pas celles assignées)
create policy publicites_gestionnaire_delete on public.publicites
  for delete to authenticated
  using (
    public.current_employe_role() = 'GESTIONNAIRE'
    and cree_par = public.current_employe_id()
  );

-- NEW POLICIES FOR publicite_articles

-- Le propriétaire voit tous les articles des publicités
create policy publicite_articles_proprietaire_view on public.publicite_articles
  for select to authenticated
  using (
    public.current_employe_role() = 'PROPRIETAIRE'
    or exists (
      select 1 from public.publicites p
      where p.id = publicite_articles.publicite_id
        and (p.cree_par = public.current_employe_id()
             or p.assigned_to = public.current_employe_id())
    )
  );

-- Le gestionnaire voit les articles de ses publicités
create policy publicite_articles_gestionnaire_view on public.publicite_articles
  for select to authenticated
  using (
    public.current_employe_role() = 'GESTIONNAIRE'
    and exists (
      select 1 from public.publicites p
      where p.id = publicite_articles.publicite_id
        and (p.cree_par = public.current_employe_id()
             or p.assigned_to = public.current_employe_id())
    )
  );

-- Le propriétaire peut modifier les articles
create policy publicite_articles_proprietaire_write on public.publicite_articles
  for all to authenticated
  using (public.current_employe_role() = 'PROPRIETAIRE')
  with check (public.current_employe_role() = 'PROPRIETAIRE');

-- Le gestionnaire peut modifier les articles de ses publicités (créées par lui)
create policy publicite_articles_gestionnaire_write on public.publicite_articles
  for all to authenticated
  using (
    public.current_employe_role() = 'GESTIONNAIRE'
    and exists (
      select 1 from public.publicites p
      where p.id = publicite_articles.publicite_id
        and p.cree_par = public.current_employe_id()
    )
  )
  with check (
    public.current_employe_role() = 'GESTIONNAIRE'
    and exists (
      select 1 from public.publicites p
      where p.id = publicite_articles.publicite_id
        and p.cree_par = public.current_employe_id()
    )
  );

-- Fonction pour assigner une publicité à un gestionnaire (réservée au propriétaire)
create or replace function public.assigner_publicite(
  p_publicite_id uuid,
  p_gestionnaire_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.current_employe_role() != 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  
  update public.publicites
  set assigned_to = p_gestionnaire_id,
      updated_at = now()
  where id = p_publicite_id;
  
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Publicité introuvable';
  end if;
end;
$$;

-- Fonction pour désassigner une publicité (réservée au propriétaire)
create or replace function public.desassigner_publicite(
  p_publicite_id uuid
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if public.current_employe_role() != 'PROPRIETAIRE' then
    raise exception using errcode = '42501',
      message = 'Réservé au propriétaire';
  end if;
  
  update public.publicites
  set assigned_to = null,
      updated_at = now()
  where id = p_publicite_id;
  
  if not found then
    raise exception using errcode = 'P0002',
      message = 'Publicité introuvable';
  end if;
end;
$$;

-- Grant permissions
revoke all on function public.assigner_publicite(uuid, uuid) from public, anon;
revoke all on function public.desassigner_publicite(uuid) from public, anon;
grant execute on function public.assigner_publicite(uuid, uuid) to authenticated;
grant execute on function public.desassigner_publicite(uuid) to authenticated;
