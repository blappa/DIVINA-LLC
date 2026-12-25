begin;

lock table public.employes in share row exclusive mode;

do $bascule$
declare
  v_administrateur uuid;
  v_proprietaire uuid;
  v_groupe_a uuid;
  -- Les identités ne sont pas versionnées : les définir avant la migration avec
  -- set divina.email_administrateur / divina.email_proprietaire.
  v_email_administrateur text :=
    lower(nullif(current_setting('divina.email_administrateur', true), ''));
  v_email_proprietaire text :=
    lower(nullif(current_setting('divina.email_proprietaire', true), ''));
begin
  alter table public.employes drop constraint employes_role_check;
  alter table public.employes add constraint employes_role_check
    check (role in ('ADMINISTRATEUR', 'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR'));

  if v_email_administrateur is not null or v_email_proprietaire is not null then
    select e.id into strict v_administrateur
    from public.employes e
    join auth.users u on u.id = e.auth_user_id
    where lower(u.email) = v_email_administrateur
      and e.role = 'PROPRIETAIRE' and e.actif is true
      and e.groupe_id is null;

    select e.id into strict v_proprietaire
    from public.employes e
    join auth.users u on u.id = e.auth_user_id
    where lower(u.email) = v_email_proprietaire
      and e.role = 'PROPRIETAIRE' and e.actif is true;

    select g.id into strict v_groupe_a
    from public.groupes g
    where lower(g.label) = 'a' and g.actif is true
    for share;

    if v_administrateur = v_proprietaire then
      raise exception using errcode = '23514',
        message = 'Les comptes administrateur et propriétaire doivent être distincts.';
    end if;

    alter table public.employes disable trigger proteger_gestion_profils;
    update public.employes set role = 'ADMINISTRATEUR'
    where id = v_administrateur;
    update public.employes set groupe_id = v_groupe_a
    where id = v_proprietaire;
    alter table public.employes enable trigger proteger_gestion_profils;
  end if;

  if exists (
    select 1 from public.employes
    where (role = 'ADMINISTRATEUR' and groupe_id is not null)
       or (role <> 'ADMINISTRATEUR' and groupe_id is null)
  ) then
    raise exception using errcode = '23514',
      message = 'Des profils doivent être rattachés à un groupe avant la bascule.';
  end if;

  alter table public.employes add constraint employes_role_groupe_check
    check ((role = 'ADMINISTRATEUR') = (groupe_id is null));
end
$bascule$;

commit;