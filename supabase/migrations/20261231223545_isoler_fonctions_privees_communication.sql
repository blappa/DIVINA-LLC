begin;
-- Les RPC publiques restent invoker ; les contrôles et opérations privilégiées
-- résident dans un schéma non exposé à la Data API.
alter function public.contexte_communication() set schema app_private;
alter function public.lister_communications(text,text,uuid) set schema app_private;
alter function public.enregistrer_communication(uuid,jsonb) set schema app_private;
alter function public.supprimer_communication(uuid) set schema app_private;
alter function public.lire_communication(uuid,text) set schema app_private;

create function public.contexte_communication()
returns jsonb language sql stable security invoker set search_path='' as $function$
  select app_private.contexte_communication();
$function$;
create function public.lister_communications(p_categorie text,p_module text default null,p_groupe_id uuid default null)
returns table(id uuid,groupe_id uuid,groupe text,proprietaire_id uuid,categorie text,module text,
  libelle text,description text,document_path text,document_bucket text,cree_par uuid,
  created_at timestamptz,source text,lue boolean,peut_modifier boolean,type_notification text,
  immeuble_id uuid,locataire_ids uuid[])
language sql stable security invoker set search_path='' as $function$
  select * from app_private.lister_communications(p_categorie,p_module,p_groupe_id);
$function$;
create function public.enregistrer_communication(p_id uuid,p_donnees jsonb)
returns uuid language sql security invoker set search_path='' as $function$
  select app_private.enregistrer_communication(p_id,p_donnees);
$function$;
create function public.supprimer_communication(p_id uuid)
returns void language sql security invoker set search_path='' as $function$
  select app_private.supprimer_communication(p_id);
$function$;
create function public.lire_communication(p_id uuid,p_source text)
returns void language sql security invoker set search_path='' as $function$
  select app_private.lire_communication(p_id,p_source);
$function$;

revoke all on function public.contexte_communication(),public.lister_communications(text,text,uuid),
  public.enregistrer_communication(uuid,jsonb),public.supprimer_communication(uuid),
  public.lire_communication(uuid,text) from public,anon;
grant execute on function public.contexte_communication(),public.lister_communications(text,text,uuid),
  public.enregistrer_communication(uuid,jsonb),public.supprimer_communication(uuid),
  public.lire_communication(uuid,text) to authenticated;
commit;
