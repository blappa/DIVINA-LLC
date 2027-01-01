begin;
-- Conserver les identifiants et les destinataires des annonces immobilières.
alter table public.immobilier_annonces
  add column module text not null default 'IMMOBILIER' check(module in ('COMMERCE','IMMOBILIER')),
  add column groupe_id uuid references public.groupes(id) on delete restrict,
  add column document_bucket text not null default 'immobilier-documents'
    check(document_bucket in ('immobilier-documents','communications-documents')),
  add column archive boolean not null default false,
  add column updated_at timestamptz not null default now();
update public.immobilier_annonces a set groupe_id=e.groupe_id
from public.employes e where e.id=a.proprietaire_id;
alter table public.immobilier_annonces alter column groupe_id set not null;
create index communications_groupe_module_date_idx
  on public.immobilier_annonces(groupe_id,module,categorie,created_at desc) where not archive;

create function app_private.communication_autorise_groupe(p_groupe_id uuid,p_ecriture boolean default false)
returns boolean language sql stable security definer set search_path='' as $function$
  select auth.uid() is not null and exists (
    select 1 from public.employes e join public.groupes g on g.id=p_groupe_id
    where e.auth_user_id=auth.uid() and e.actif
      and (e.role='ADMINISTRATEUR' or e.groupe_id=g.id)
      and e.role in ('PROPRIETAIRE','ADMINISTRATEUR','GESTIONNAIRE')
      and (not p_ecriture or (e.role in ('PROPRIETAIRE','ADMINISTRATEUR') and not e.lecture_seule))
  );
$function$;
revoke all on function app_private.communication_autorise_groupe(uuid,boolean) from public,anon;
grant execute on function app_private.communication_autorise_groupe(uuid,boolean) to authenticated;

create function app_private.communication_autorise_module(p_module text)
returns boolean language sql stable security definer set search_path='' as $function$
  select auth.uid() is not null and p_module in ('COMMERCE','IMMOBILIER')
    and (public.current_employe_role()='ADMINISTRATEUR'
    or exists(select 1 from public.droits_modules_profils() d
      where d.id=public.current_employe_id() and d.actif
        and case p_module when 'COMMERCE' then d.commerce when 'IMMOBILIER' then d.immobilier else false end));
$function$;
revoke all on function app_private.communication_autorise_module(text) from public,anon;
grant execute on function app_private.communication_autorise_module(text) to authenticated;

create function app_private.definir_groupe_communication()
returns trigger language plpgsql security definer set search_path='' as $function$
begin
  if new.groupe_id is null then
    select e.groupe_id into new.groupe_id from public.employes e where e.id=new.proprietaire_id;
  end if;
  if new.groupe_id is null or not app_private.communication_autorise_groupe(new.groupe_id,true)
    or not app_private.communication_autorise_module(new.module) then
    raise exception using errcode='42501',message='Communication réservée au propriétaire ou à l’administrateur du groupe.';
  end if;
  new.updated_at:=now();
  return new;
end
$function$;
revoke all on function app_private.definir_groupe_communication() from public,anon,authenticated;
create trigger communication_groupe_biu before insert or update on public.immobilier_annonces
for each row execute function app_private.definir_groupe_communication();
create policy communications_groupe_select on public.immobilier_annonces for select to authenticated
using (not archive and app_private.communication_autorise_groupe(groupe_id,false)
  and app_private.communication_autorise_module(module));
grant select on public.immobilier_annonces to authenticated;

create table app_private.communication_lectures (
  source text not null,element_id uuid not null,
  employe_id uuid not null references public.employes(id) on delete cascade,
  lue_le timestamptz not null default now(),primary key(source,element_id,employe_id)
);
alter table app_private.communication_lectures enable row level security;
revoke all on app_private.communication_lectures from public,anon,authenticated;

-- Vue privée : aucune lecture directe, chaque RPC vérifie le groupe connecté.
create view app_private.communication_flux as
select a.id,a.groupe_id,a.proprietaire_id,a.categorie,a.module,a.libelle,a.description,
  a.document_path,a.document_bucket,a.cree_par,a.created_at,'COMMUNICATION'::text source,
  a.type_notification,a.notification_immeuble_id immeuble_id
from public.immobilier_annonces a where not a.archive
union all
select n.id,n.groupe_id,n.proprietaire_id,'NOTIFICATION','IMMOBILIER',n.titre,n.message,
  null,'immobilier-documents',n.employe_id,n.created_at,'IMMOBILIER_RETARD',null,null
from app_private.immobilier_alertes_retards n
union all
select n.id,n.groupe_id,n.proprietaire_id,'NOTIFICATION','IMMOBILIER',n.titre,n.message,
  null,'immobilier-documents',n.proprietaire_id,n.created_at,'IMMOBILIER_NOTIFICATION',null,null
from public.immobilier_notifications n where not n.suspendue
union all
select distinct n.recu_id,e.groupe_id,r.proprietaire_id,'NOTIFICATION','IMMOBILIER',
  'Reçu en attente de validation',r.description,null,'immobilier-documents',r.cree_par,r.created_at,
  'IMMOBILIER_RECU',null,null::uuid
from app_private.immobilier_alertes_recus n
join public.immobilier_recus r on r.id=n.recu_id
join public.employes e on e.id=r.proprietaire_id where r.statut='EN_ATTENTE_PROPRIETAIRE'
union all
select n.id,a.groupe_id,null,'NOTIFICATION','COMMERCE','Mise à jour d’un article',n.message,
  null,'communications-documents',n.employe_id,n.created_at,'COMMERCE_ARTICLE',null,null
from public.notifications_employes n join public.articles a on a.id=n.article_id where a.actif
union all
select n.id,a.groupe_id,null,'NOTIFICATION','COMMERCE','Approvisionnement',n.message,
  null,'communications-documents',n.employe_id,n.created_at,'COMMERCE_APPROVISIONNEMENT',null,null
from public.notifications_approvisionnement n
join public.demandes_approvisionnement d on d.id=n.demande_id
join public.articles a on a.id=d.article_id
union all
select n.id,c.groupe_id,null,'NOTIFICATION','COMMERCE','Commande de vente · '||n.type,n.message,
  null,'communications-documents',n.employe_id,n.created_at,'COMMERCE_COMMANDE',null,null
from public.notifications_commandes_vente n join public.commandes_vente c on c.id=n.commande_vente_id
union all
select n.id,e.groupe_id,null,'NOTIFICATION','COMMERCE','Dépense · '||n.type,n.message,
  null,'communications-documents',n.employe_id,n.created_at,'COMMERCE_DEPENSE',null,null
from public.notifications_depenses n join public.depenses d on d.id=n.depense_id
join public.employes e on e.id=d.cree_par
union all
select n.id,c.groupe_id,null,'NOTIFICATION','COMMERCE','Livraison · '||n.type,n.message,
  null,'communications-documents',n.employe_id,n.created_at,'COMMERCE_LIVRAISON',null,null
from public.notifications_livraisons n join public.commandes_vente c on c.id=n.commande_id
union all
select n.id,coalesce(n.groupe_id,e.groupe_id),null,'NOTIFICATION','COMMERCE','Publicité · '||n.type,n.message,
  null,'communications-documents',n.employe_id,n.cree_le,'COMMERCE_PUBLICITE',null,null
from public.notifications_demandes_publicitaires n join public.employes e on e.id=n.employe_id
union all
select n.id,a.groupe_id,null,'NOTIFICATION','COMMERCE','Demande de code-barres',
  'Une demande de code-barres est disponible.',null,'communications-documents',n.employe_id,n.cree_le,
  'COMMERCE_CODE_BARRES',null,null
from public.notifications_demandes_code_barres n
join public.demandes_code_barres_articles d on d.id=n.demande_id
join public.articles a on a.id=d.article_id
union all
select n.id,e.groupe_id,o.cree_par,'NOTIFICATION','COMMERCE','Objectif · '||n.type,n.message,
  null,'communications-documents',o.cree_par,n.envoyee_le,'COMMERCE_OBJECTIF',null,null
from public.notifications_objectif n join public.objectifs_ca o on o.id=n.objectif_id
join public.employes e on e.id=o.cree_par;
revoke all on app_private.communication_flux from public,anon,authenticated;

create function public.contexte_communication()
returns jsonb language plpgsql stable security definer set search_path='' as $function$
begin
  if auth.uid() is null or public.current_employe_role() not in ('PROPRIETAIRE','ADMINISTRATEUR','GESTIONNAIRE') then
    raise exception using errcode='42501',message='Accès à la communication refusé.';
  end if;
  return jsonb_build_object(
    'peut_creer',exists(select 1 from public.groupes g where app_private.communication_autorise_groupe(g.id,true)),
    'modules',jsonb_build_object('COMMERCE',app_private.communication_autorise_module('COMMERCE'),
      'IMMOBILIER',app_private.communication_autorise_module('IMMOBILIER')),
    'groupes',(select coalesce(jsonb_agg(jsonb_build_object('id',g.id,'label',g.label) order by g.label),'[]'::jsonb)
      from public.groupes g where app_private.communication_autorise_groupe(g.id,false)),
    'proprietaires',(select coalesce(jsonb_agg(jsonb_build_object('id',e.id,'groupe_id',e.groupe_id,
      'nom',concat_ws(' ',e.prenom,e.nom))),'[]'::jsonb) from public.employes e
      where e.role='PROPRIETAIRE' and e.actif and app_private.communication_autorise_groupe(e.groupe_id,true)),
    'immeubles',(select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'groupe_id',i.groupe_id,
      'proprietaire_id',i.proprietaire_id,'nom',i.nom)),'[]'::jsonb) from public.immobilier_immeubles i
      where not i.archive and app_private.communication_autorise_groupe(i.groupe_id,true)
        and app_private.communication_autorise_module('IMMOBILIER')),
    'locataires',(select coalesce(jsonb_agg(jsonb_build_object('id',l.id,'groupe_id',l.groupe_id,
      'proprietaire_id',l.proprietaire_id,'nom',concat_ws(' ',l.prenom,l.nom),'immeuble_id',lg.immeuble_id)),'[]'::jsonb)
      from public.immobilier_locataires l join public.immobilier_logements lg on lg.id=l.logement_id
      where not l.archive and l.date_sortie is null and app_private.communication_autorise_groupe(l.groupe_id,true)
        and app_private.communication_autorise_module('IMMOBILIER'))
  );
end
$function$;
revoke all on function public.contexte_communication() from public,anon;
grant execute on function public.contexte_communication() to authenticated;

create function public.lister_communications(p_categorie text,p_module text default null,p_groupe_id uuid default null)
returns table(id uuid,groupe_id uuid,groupe text,proprietaire_id uuid,categorie text,module text,
  libelle text,description text,document_path text,document_bucket text,cree_par uuid,
  created_at timestamptz,source text,lue boolean,peut_modifier boolean,type_notification text,
  immeuble_id uuid,locataire_ids uuid[])
language plpgsql stable security definer set search_path='' as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null then
    raise exception using errcode='42501',message='Profil connecté requis.';
  end if;
  if p_categorie not in ('ANNONCE','NOTIFICATION','AUTRE')
    or (p_module is not null and p_module not in ('COMMERCE','IMMOBILIER')) then
    raise exception using errcode='22023',message='Filtre de communication invalide.';
  end if;
  return query select f.id,f.groupe_id,g.label,f.proprietaire_id,f.categorie,f.module,
    f.libelle,f.description,f.document_path,f.document_bucket,f.cree_par,f.created_at,f.source,
    case when f.source='COMMUNICATION' then exists(select 1 from app_private.immobilier_annonces_lectures r
      where r.annonce_id=f.id and r.employe_id=public.current_employe_id())
    else exists(select 1 from app_private.communication_lectures r where r.source=f.source
      and r.element_id=f.id and r.employe_id=public.current_employe_id()) end,
    f.source='COMMUNICATION' and app_private.communication_autorise_groupe(f.groupe_id,true),
    f.type_notification,f.immeuble_id,
    case when f.source='COMMUNICATION' then array(select c.locataire_id
      from app_private.immobilier_notifications_locataires c where c.annonce_id=f.id) else '{}'::uuid[] end
  from app_private.communication_flux f join public.groupes g on g.id=f.groupe_id
  where app_private.communication_autorise_groupe(f.groupe_id,false)
    and app_private.communication_autorise_module(f.module)
    and f.categorie=p_categorie and (p_module is null or f.module=p_module)
    and (p_groupe_id is null or f.groupe_id=p_groupe_id)
  order by f.created_at desc,f.id;
end
$function$;
revoke all on function public.lister_communications(text,text,uuid) from public,anon;
grant execute on function public.lister_communications(text,text,uuid) to authenticated;

create function public.enregistrer_communication(p_id uuid,p_donnees jsonb)
returns uuid language plpgsql security definer set search_path='' as $function$
declare
  v_groupe uuid:=nullif(p_donnees->>'groupe_id','')::uuid;
  v_owner uuid:=nullif(p_donnees->>'proprietaire_id','')::uuid;
  v_id uuid:=p_id;
  v_type text:=p_donnees->>'type_notification';
  v_immeuble uuid:=nullif(p_donnees->>'immeuble_id','')::uuid;
  v_locataires uuid[]:=array(select value::uuid from jsonb_array_elements_text(coalesce(p_donnees->'locataire_ids','[]'::jsonb)));
  v_module text:=p_donnees->>'module';
  v_bucket text:=coalesce(nullif(p_donnees->>'document_bucket',''),'communications-documents');
  v_path text:=nullif(p_donnees->>'document_path','');
  v_existing public.immobilier_annonces%rowtype;
begin
  if v_module is null then
    if app_private.communication_autorise_module('COMMERCE')
      and not app_private.communication_autorise_module('IMMOBILIER') then v_module:='COMMERCE';
    elsif app_private.communication_autorise_module('IMMOBILIER')
      and not app_private.communication_autorise_module('COMMERCE') then v_module:='IMMOBILIER';
    else raise exception using errcode='22023',message='Choisissez le module de la communication.';
    end if;
  end if;
  if auth.uid() is null or not app_private.communication_autorise_groupe(v_groupe,true) then
    raise exception using errcode='42501',message='Communication en lecture seule pour ce profil.';
  end if;
  if not app_private.communication_autorise_module(v_module) then
    raise exception using errcode='42501',message='Module inaccessible pour ce profil.';
  end if;
  if p_donnees->>'categorie' not in ('ANNONCE','NOTIFICATION','AUTRE')
    or v_module not in ('COMMERCE','IMMOBILIER')
    or length(btrim(coalesce(p_donnees->>'libelle',''))) not between 1 and 200
    or v_bucket not in ('immobilier-documents','communications-documents') then
    raise exception using errcode='22023',message='Communication invalide.';
  end if;
  if v_owner is null then
    select e.id into v_owner from public.employes e
    where e.groupe_id=v_groupe and e.role='PROPRIETAIRE' and e.actif
    order by (e.id=public.current_employe_id()) desc,e.created_at limit 1;
    v_owner:=coalesce(v_owner,public.current_employe_id());
  end if;
  if not exists(select 1 from public.employes e where e.id=v_owner
    and (e.groupe_id=v_groupe or (e.id=public.current_employe_id() and e.role='ADMINISTRATEUR'))) then
    raise exception using errcode='42501',message='Propriétaire hors du groupe sélectionné.';
  end if;
  if v_id is not null then
    select * into v_existing from public.immobilier_annonces where id=v_id and not archive for update;
    if not found or not app_private.communication_autorise_groupe(v_existing.groupe_id,true)
      or not app_private.communication_autorise_module(v_existing.module)
      or v_existing.groupe_id<>v_groupe then
      raise exception using errcode='42501',message='Communication inaccessible.';
    end if;
  end if;
  if v_path is not null and (
      (v_bucket='communications-documents' and (split_part(v_path,'/',1)<>v_groupe::text
        or split_part(v_path,'/',2)<>v_module))
      or (v_bucket='immobilier-documents' and not exists(select 1 from public.immobilier_annonces a
        where a.document_path=v_path and a.document_bucket=v_bucket and a.groupe_id=v_groupe))
    ) then
    raise exception using errcode='42501',message='Document hors du groupe sélectionné.';
  end if;
  if v_id is null then
    insert into public.immobilier_annonces(proprietaire_id,groupe_id,module,categorie,libelle,
      description,document_path,document_bucket,cree_par)
    values(v_owner,v_groupe,v_module,p_donnees->>'categorie',btrim(p_donnees->>'libelle'),
      coalesce(p_donnees->>'description',''),v_path,v_bucket,public.current_employe_id()) returning id into v_id;
  else
    update public.immobilier_annonces set proprietaire_id=v_owner,module=v_module,
      categorie=p_donnees->>'categorie',libelle=btrim(p_donnees->>'libelle'),
      description=coalesce(p_donnees->>'description',''),document_path=v_path,document_bucket=v_bucket,
      type_notification=null,notification_immeuble_id=null where id=v_id;
  end if;
  delete from app_private.immobilier_notifications_locataires where annonce_id=v_id;
  if v_module='IMMOBILIER' and p_donnees->>'categorie'='NOTIFICATION'
    and v_type in ('LOCATAIRE','GLOBALE') then
    if v_type='LOCATAIRE' and (cardinality(v_locataires)=0 or exists(
      select 1 from unnest(v_locataires) selected(id) where not exists(select 1 from public.immobilier_locataires l
        where l.id=selected.id and l.proprietaire_id=v_owner and l.groupe_id=v_groupe and not l.archive))) then
      raise exception using errcode='22023',message='Sélection de locataires invalide.';
    end if;
    if v_type='GLOBALE' and not exists(select 1 from public.immobilier_immeubles i
      where i.id=v_immeuble and i.proprietaire_id=v_owner and i.groupe_id=v_groupe and not i.archive) then
      raise exception using errcode='22023',message='Immeuble invalide.';
    end if;
    insert into app_private.immobilier_notifications_locataires(annonce_id,proprietaire_id,locataire_id)
    select v_id,v_owner,l.id from public.immobilier_locataires l
    join public.immobilier_logements lg on lg.id=l.logement_id
    where l.proprietaire_id=v_owner and l.groupe_id=v_groupe and not l.archive
      and ((v_type='LOCATAIRE' and l.id=any(v_locataires))
        or (v_type='GLOBALE' and lg.immeuble_id=v_immeuble and l.date_sortie is null));
    if not found then raise exception using errcode='22023',message='Aucun locataire destinataire.'; end if;
    update public.immobilier_annonces set type_notification=v_type,
      notification_immeuble_id=case when v_type='GLOBALE' then v_immeuble else null end where id=v_id;
  end if;
  return v_id;
end
$function$;
revoke all on function public.enregistrer_communication(uuid,jsonb) from public,anon;
grant execute on function public.enregistrer_communication(uuid,jsonb) to authenticated;

create function public.supprimer_communication(p_id uuid)
returns void language plpgsql security definer set search_path='' as $function$
declare v_groupe uuid; v_module text;
begin
  select groupe_id,module into v_groupe,v_module from public.immobilier_annonces where id=p_id and not archive for update;
  if auth.uid() is null or v_groupe is null or not app_private.communication_autorise_groupe(v_groupe,true)
    or not app_private.communication_autorise_module(v_module) then
    raise exception using errcode='42501',message='Suppression réservée au propriétaire ou à l’administrateur du groupe.';
  end if;
  update public.immobilier_annonces set archive=true where id=p_id;
  delete from app_private.immobilier_notifications_locataires where annonce_id=p_id;
end
$function$;
revoke all on function public.supprimer_communication(uuid) from public,anon;
grant execute on function public.supprimer_communication(uuid) to authenticated;

create function public.lire_communication(p_id uuid,p_source text)
returns void language plpgsql security definer set search_path='' as $function$
begin
  if auth.uid() is null or not exists(select 1 from app_private.communication_flux f
    where f.id=p_id and f.source=p_source and app_private.communication_autorise_groupe(f.groupe_id,false)
      and app_private.communication_autorise_module(f.module)) then
    raise exception using errcode='42501',message='Communication inaccessible.';
  end if;
  if p_source='COMMUNICATION' then
    insert into app_private.immobilier_annonces_lectures(annonce_id,employe_id,lue_le)
    values(p_id,public.current_employe_id(),now()) on conflict(annonce_id,employe_id) do update set lue_le=excluded.lue_le;
  else
    insert into app_private.communication_lectures(source,element_id,employe_id)
    values(p_source,p_id,public.current_employe_id()) on conflict do nothing;
  end if;
end
$function$;
revoke all on function public.lire_communication(uuid,text) from public,anon;
grant execute on function public.lire_communication(uuid,text) to authenticated;

-- Compatibilité des anciennes versions : ne pas mêler le Commerce à leurs
-- listes immobilières, ni réafficher un élément supprimé depuis la nouvelle page.
create or replace function public.lister_annonces_immobilier(p_proprietaire_id uuid)
returns table(id uuid,proprietaire_id uuid,categorie text,libelle text,description text,
  document_path text,cree_par uuid,created_at timestamptz,lue boolean,peut_marquer boolean,
  type_notification text,immeuble_id uuid,nombre_destinataires bigint)
language plpgsql stable security definer set search_path='' as $function$
begin
  if auth.uid() is null or public.current_employe_id() is null
    or not app_private.immobilier_autorise_proprietaire(p_proprietaire_id)
    or not app_private.communication_autorise_module('IMMOBILIER') then
    raise exception using errcode='42501',message='Accès immobilier refusé.';
  end if;
  return query select a.id,a.proprietaire_id,a.categorie,a.libelle,a.description,
    a.document_path,a.cree_par,a.created_at,(r.annonce_id is not null),true,
    a.type_notification,a.notification_immeuble_id,count(c.id)
  from public.immobilier_annonces a
  left join app_private.immobilier_annonces_lectures r on r.annonce_id=a.id
    and r.employe_id=public.current_employe_id()
  left join app_private.immobilier_notifications_locataires c on c.annonce_id=a.id
  where a.proprietaire_id=p_proprietaire_id and a.module='IMMOBILIER' and not a.archive
    and app_private.communication_autorise_groupe(a.groupe_id,false)
  group by a.id,r.annonce_id order by a.created_at desc,a.id desc;
end
$function$;

create function app_private.interdire_creation_communication_gestionnaire()
returns trigger language plpgsql set search_path='' as $function$
begin
  if new.type_action='ANNONCE_CREER' and public.current_employe_role()='GESTIONNAIRE' then
    raise exception using errcode='42501',message='Les communications sont en lecture seule pour le gestionnaire.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.interdire_creation_communication_gestionnaire() from public,anon,authenticated;
create trigger communication_gestionnaire_lecture_seule before insert on public.immobilier_actions_gestionnaires
for each row execute function app_private.interdire_creation_communication_gestionnaire();

insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('communications-documents','communications-documents',false,20971520,
  array['application/pdf','image/jpeg','image/png','image/webp']) on conflict(id) do nothing;
create policy communication_documents_lecture on storage.objects for select to authenticated using (
  bucket_id='communications-documents' and exists(select 1 from public.groupes g
    where g.id::text=(storage.foldername(name))[1] and app_private.communication_autorise_groupe(g.id,false)
      and app_private.communication_autorise_module((storage.foldername(name))[2]))
);
create policy communication_documents_creation on storage.objects for insert to authenticated with check (
  bucket_id='communications-documents' and exists(select 1 from public.groupes g
    where g.id::text=(storage.foldername(name))[1] and app_private.communication_autorise_groupe(g.id,true)
      and app_private.communication_autorise_module((storage.foldername(name))[2]))
);
create policy communication_documents_anciens_lecture on storage.objects for select to authenticated using (
  bucket_id='immobilier-documents' and exists(select 1 from public.immobilier_annonces a
    where a.document_path=name and a.document_bucket='immobilier-documents' and not a.archive
      and app_private.communication_autorise_groupe(a.groupe_id,false)
      and app_private.communication_autorise_module(a.module))
);
commit;
