create function public.get_etat_demandes_code_barres()
returns table (
  demande_id uuid,
  article_code text,
  demandeur_nom text,
  statut text,
  a_moi boolean,
  cree_le timestamptz
)
language sql
stable
security definer
set search_path = ''
as $function$
  select d.id, a.code, btrim(concat_ws(' ', e.prenom, e.nom)), d.statut,
    d.demandeur_id = public.current_employe_id(), d.cree_le
  from public.demandes_code_barres_articles d
  join public.articles a on a.id = d.article_id
  join public.employes e on e.id = d.demandeur_id
  where auth.uid() is not null
    and public.current_employe_id() is not null
    and a.actif is true
    and a.supprime_definitivement is false
    and (
      d.statut = 'A_VALIDER'
      or (d.traite_le > now() - interval '1 month' and (
        d.demandeur_id = public.current_employe_id()
        or public.current_employe_role() = 'ADMINISTRATEUR'
      ))
    )
  order by d.cree_le, d.id
$function$;

revoke all on function public.get_etat_demandes_code_barres()
  from public, anon, authenticated;
grant execute on function public.get_etat_demandes_code_barres()
  to authenticated;

create or replace function public.demander_nouveau_code_barres(p_code text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_demandeur uuid := public.current_employe_id();
  v_article public.articles%rowtype;
  v_demande uuid;
begin
  if auth.uid() is null or v_demandeur is null
    or coalesce(public.current_employe_role(), '') not in
      ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Demande non autorisée';
  end if;

  select * into v_article from public.articles
  where code = btrim(p_code) and actif is true
    and supprime_definitivement is false
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Article introuvable';
  end if;
  if exists (
    select 1 from public.demandes_code_barres_articles
    where article_id = v_article.id and statut = 'A_VALIDER'
  ) then
    raise exception using errcode = '23505',
      message = 'Une demande est déjà en attente pour cet article';
  end if;

  insert into public.demandes_code_barres_articles
    (article_id, demandeur_id, ancien_code)
  values (v_article.id, v_demandeur, v_article.code)
  returning id into v_demande;

  insert into public.notifications_demandes_code_barres (demande_id, employe_id)
  select v_demande, e.id from public.employes e where e.actif is true;

  return v_demande;
end
$function$;

-- Les demandes traitées et leurs notifications disparaissent après un mois.
select cron.schedule(
  'divina-purger-demandes-code-barres',
  '30 1 * * *',
  $$delete from public.demandes_code_barres_articles
    where statut <> 'A_VALIDER' and traite_le < now() - interval '1 month'$$
);

notify pgrst, 'reload schema';
