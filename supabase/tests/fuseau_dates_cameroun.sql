begin;
set local time zone 'Etc/GMT+12';

do $test$
declare
  v_colonne record;
  v_date date;
  v_fonction regprocedure;
begin
  for v_colonne in
    select c.column_default, c.table_name, c.column_name
    from information_schema.columns c
    where c.table_schema = 'public'
      and (c.table_name, c.column_name) in (
        ('commandes_fournisseurs', 'date_commande'),
        ('depenses', 'date_depense'),
        ('employes', 'date_entree'),
        ('notifications_objectif', 'periode')
      )
  loop
    execute 'select ' || v_colonne.column_default into v_date;
    if v_date is distinct from (now() at time zone 'Africa/Douala')::date then
      raise exception 'Date incorrecte : %.%', v_colonne.table_name, v_colonne.column_name;
    end if;
  end loop;
  if not found then
    raise exception 'Dates par défaut introuvables';
  end if;

  foreach v_fonction in array array[
    'app_private.creer_commande_fournisseur(uuid,date,jsonb)'::regprocedure,
    'public.decider_demande_approvisionnement(uuid,boolean,text,text)'::regprocedure,
    'public.enregistrer_notification_objectif(uuid,text,text,date)'::regprocedure
  ] loop
    if not exists (
      select 1 from pg_proc
      where oid = v_fonction and 'TimeZone=Africa/Douala' = any(proconfig)
    ) then
      raise exception 'Fuseau manquant : %', v_fonction;
    end if;
  end loop;
end
$test$;
rollback;
