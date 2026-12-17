alter table public.commandes_fournisseurs
  alter column date_commande set default ((now() at time zone 'Africa/Douala')::date);
alter table public.depenses
  alter column date_depense set default ((now() at time zone 'Africa/Douala')::date);
alter table public.employes
  alter column date_entree set default ((now() at time zone 'Africa/Douala')::date);
alter table public.notifications_objectif
  alter column periode set default ((now() at time zone 'Africa/Douala')::date);

alter function app_private.creer_commande_fournisseur(uuid, date, jsonb)
  set timezone to 'Africa/Douala';
alter function public.decider_demande_approvisionnement(uuid, boolean, text, text)
  set timezone to 'Africa/Douala';
alter function public.enregistrer_notification_objectif(uuid, text, text, date)
  set timezone to 'Africa/Douala';