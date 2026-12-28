create table app_private.droits_modules (
  employe_id uuid primary key references public.employes(id) on delete cascade,
  commerce boolean not null default true,
  immobilier_gestionnaire boolean not null default false,
  desactive_sans_module boolean not null default false
);
alter table app_private.droits_modules enable row level security;
revoke all on app_private.droits_modules from public, anon, authenticated;

insert into app_private.droits_modules(employe_id, immobilier_gestionnaire)
select distinct g.gestionnaire_id, true from public.immobilier_acces_gestionnaires g
join public.employes m on m.id=g.gestionnaire_id and m.role='GESTIONNAIRE'
join public.employes p on p.id=g.proprietaire_id and p.groupe_id=m.groupe_id
where g.actif;

create function app_private.modules_profils()
returns table(id uuid, nom text, role text, actif boolean, commerce boolean, immobilier boolean)
language sql stable security definer set search_path='' as $$
  select e.id, concat_ws(' ', e.prenom,e.nom), e.role::text, e.actif,
    coalesce(d.commerce,true),
    case when e.role='PROPRIETAIRE' then coalesce(a.actif,false)
         else coalesce(d.immobilier_gestionnaire,false) end
  from public.employes e left join app_private.droits_modules d on d.employe_id=e.id
  left join public.immobilier_acces_proprietaires a on a.proprietaire_id=e.id
  where e.role in ('PROPRIETAIRE','GESTIONNAIRE')
    and (e.auth_user_id=auth.uid() or app_private.est_administrateur_actif())
  order by (e.role='PROPRIETAIRE') desc, e.prenom,e.nom,e.id
$$;
create function public.droits_modules_profils()
returns table(id uuid, nom text, role text, actif boolean, commerce boolean, immobilier boolean)
language sql stable security invoker set search_path='' as $$
  select * from app_private.modules_profils()
$$;

create or replace function app_private.immobilier_autorise_proprietaire(p_proprietaire_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select app_private.est_administrateur_actif() or exists (
    select 1 from public.employes e
    join public.employes p on p.id=p_proprietaire_id and p.role='PROPRIETAIRE'
      and e.groupe_id=p.groupe_id
    left join public.immobilier_acces_proprietaires a on a.proprietaire_id=e.id
    left join app_private.droits_modules d on d.employe_id=e.id
    where e.auth_user_id=auth.uid() and e.actif and not e.lecture_seule
      and ((e.role='PROPRIETAIRE' and a.actif)
        or (e.role='GESTIONNAIRE' and d.immobilier_gestionnaire))
  )
$$;
create or replace function app_private.immobilier_peut_gerer(p_proprietaire_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select app_private.est_administrateur_actif() or
    (public.current_employe_role()='PROPRIETAIRE' and app_private.immobilier_autorise_proprietaire(p_proprietaire_id))
$$;

create function app_private.changer_droit_module(p_id uuid, p_module text, p_actif boolean)
returns void language plpgsql security definer set search_path='' as $$
declare
  cible public.employes%rowtype;
  admin boolean := app_private.est_administrateur_actif();
  droits app_private.droits_modules%rowtype;
  acces_immo boolean;
begin
  if auth.uid() is null or p_actif is null or p_module is null or p_module not in ('commerce','immobilier') then
    raise exception 'Modification non autorisée' using errcode='42501';
  end if;
  select * into strict cible from public.employes where id=p_id for update;
  if cible.role not in ('PROPRIETAIRE','GESTIONNAIRE') or (not admin and not (
    cible.actif and cible.role='GESTIONNAIRE' and p_module='immobilier' and exists (
      select 1 from public.employes e join public.immobilier_acces_proprietaires a on a.proprietaire_id=e.id and a.actif
      where e.auth_user_id=auth.uid() and e.actif and e.role='PROPRIETAIRE' and e.groupe_id=cible.groupe_id
    ))) then raise exception 'Modification non autorisée' using errcode='42501'; end if;
  insert into app_private.droits_modules(employe_id) values (p_id) on conflict do nothing;
  if p_module='commerce' then
    update app_private.droits_modules set commerce=p_actif where employe_id=p_id;
  elsif cible.role='GESTIONNAIRE' then
    update app_private.droits_modules set immobilier_gestionnaire=p_actif where employe_id=p_id;
  else
    insert into public.immobilier_acces_proprietaires(proprietaire_id,actif,modifie_par)
    values(p_id,p_actif,auth.uid()) on conflict(proprietaire_id) do update
      set actif=excluded.actif,modifie_par=excluded.modifie_par,updated_at=now();
  end if;
  select * into strict droits from app_private.droits_modules where employe_id=p_id;
  acces_immo := case when cible.role='PROPRIETAIRE' then exists (
    select 1 from public.immobilier_acces_proprietaires where proprietaire_id=p_id and actif)
    else droits.immobilier_gestionnaire end;
  if not droits.commerce and not acces_immo then
    update app_private.droits_modules set desactive_sans_module=true where employe_id=p_id;
    update public.employes set actif=false where id=p_id and actif;
  elsif admin and p_actif and droits.desactive_sans_module then
    update app_private.droits_modules set desactive_sans_module=false where employe_id=p_id;
    update public.employes set actif=true where id=p_id;
  end if;
end
$$;
create function public.configurer_droit_module(p_id uuid,p_module text,p_actif boolean)
returns void language sql security invoker set search_path='' as $$
  select app_private.changer_droit_module(p_id,p_module,p_actif)
$$;
create or replace function public.definir_acces_immobilier(p_proprietaire_id uuid,p_actif boolean)
returns void language sql security invoker set search_path='' as $$
  select public.configurer_droit_module(p_proprietaire_id,'immobilier',p_actif)
$$;
create or replace function public.definir_acces_immobilier_gestionnaire(p_gestionnaire_id uuid,p_actif boolean)
returns void language sql security invoker set search_path='' as $$
  select public.configurer_droit_module(p_gestionnaire_id,'immobilier',p_actif)
$$;
create or replace function public.immobilier_gestionnaires_accessibles()
returns table(gestionnaire_id uuid,prenom text,nom text,email text,actif boolean)
language sql stable security definer set search_path='' as $$
  select m.id,m.prenom,m.nom,m.email,coalesce(d.immobilier_gestionnaire,false)
  from public.employes p join public.employes m on m.groupe_id=p.groupe_id and m.role='GESTIONNAIRE' and m.actif
  left join app_private.droits_modules d on d.employe_id=m.id
  where p.auth_user_id=auth.uid() and p.role='PROPRIETAIRE' and p.actif
  order by m.prenom,m.nom,m.id
$$;
create function app_private.verifier_reactivation_module() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if new.actif and not old.actif and exists (select 1 from app_private.droits_modules
    where employe_id=new.id and desactive_sans_module) then
    raise exception 'L’administrateur doit attribuer un module pour réactiver ce profil.' using errcode='42501';
  end if;
  return new;
end
$$;
create trigger verifier_reactivation_module before update of actif on public.employes
for each row execute function app_private.verifier_reactivation_module();
revoke all on function app_private.verifier_reactivation_module() from public,anon,authenticated;
revoke all on function app_private.modules_profils(),public.droits_modules_profils(),
  app_private.changer_droit_module(uuid,text,boolean),public.configurer_droit_module(uuid,text,boolean) from public,anon;
grant execute on function app_private.modules_profils(),public.droits_modules_profils(),
  app_private.changer_droit_module(uuid,text,boolean),public.configurer_droit_module(uuid,text,boolean) to authenticated;
revoke insert, update on public.immobilier_acces_proprietaires from authenticated;

-- Enforce module selection for authenticated PostgREST clients, including older apps.
create function public.verifier_modules_requete() returns void language plpgsql stable security definer set search_path='' as $$
declare
  route text := trim(both '/' from current_setting('request.path',true));
  profil record;
begin
  if auth.uid() is null then return; end if;
  select e.role,e.actif,d.commerce,d.desactive_sans_module into profil from public.employes e
    left join app_private.droits_modules d on d.employe_id=e.id where e.auth_user_id=auth.uid();
  if not found or profil.role not in ('PROPRIETAIRE','GESTIONNAIRE') then return; end if;
  if route='rpc/droits_modules_profils' then return; end if;
  if profil.desactive_sans_module then raise exception 'Profil désactivé.' using errcode='42501'; end if;
  if profil.commerce is false and not (
    route ~ '^(rpc/[a-z_]*immobili(er|ere)[a-z_]*|immobilier_[a-z_]+)$'
    or (route in ('employes','groupes') and current_setting('request.method',true) in ('GET','HEAD'))
  ) then raise exception 'Accès Commerce désactivé.' using errcode='42501'; end if;
end
$$;
revoke all on function public.verifier_modules_requete() from public;
grant execute on function public.verifier_modules_requete() to anon,authenticated,service_role;
alter role authenticator set pgrst.db_pre_request='public.verifier_modules_requete';
notify pgrst,'reload config';
notify pgrst,'reload schema';
