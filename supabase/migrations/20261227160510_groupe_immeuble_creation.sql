-- Preserve an administrator's explicit building group and inherit that group
-- for housing, expenses and other records attached to a building.
create or replace function app_private.definir_groupe_immobilier_ligne()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_data jsonb := to_jsonb(new);
  v_immeuble uuid := nullif(v_data ->> 'immeuble_id', '')::uuid;
  v_logement uuid := nullif(v_data ->> 'logement_id', '')::uuid;
  v_contrat uuid := nullif(v_data ->> 'contrat_id', '')::uuid;
  v_locataire uuid := nullif(v_data ->> 'locataire_id', '')::uuid;
  v_cible uuid := nullif(v_data ->> 'cible_id', '')::uuid;
  v_type_cible text := v_data ->> 'type_cible';
  v_groupe uuid;
  v_role text := public.current_employe_role();
begin
  if tg_table_name = 'immobilier_immeubles' then
    if auth.uid() is not null and v_role is distinct from 'ADMINISTRATEUR' then
      v_groupe := app_private.mon_groupe();
      if new.groupe_id is not null and new.groupe_id is distinct from v_groupe then
        raise exception using errcode='42501', message='Vous ne pouvez créer un immeuble que dans votre groupe.';
      end if;
    else
      v_groupe := new.groupe_id;
    end if;
  else
    if v_logement is null and v_contrat is not null then
      select c.logement_id into v_logement from public.immobilier_contrats c where c.id=v_contrat;
    end if;
    if v_logement is null and v_type_cible = 'ECHEANCE' then
      select e.logement_id into v_logement from public.immobilier_echeances e where e.id=v_cible;
    elsif v_logement is null and v_type_cible = 'FACTURE' then
      select f.logement_id into v_logement from public.immobilier_factures f where f.id=v_cible;
    elsif v_logement is null and v_type_cible = 'CONTRAT' then
      select c.logement_id into v_logement from public.immobilier_contrats c where c.id=v_cible;
    end if;
    if v_logement is not null then
      select l.groupe_id into v_groupe from public.immobilier_logements l where l.id=v_logement;
    elsif v_immeuble is not null then
      select i.groupe_id into v_groupe from public.immobilier_immeubles i where i.id=v_immeuble;
    elsif v_locataire is not null then
      select l.groupe_id into v_groupe from public.immobilier_locataires l where l.id=v_locataire;
    end if;
  end if;
  if v_groupe is null then
    select e.groupe_id into v_groupe from public.employes e where e.id=new.proprietaire_id;
  end if;
  if tg_table_name = 'immobilier_immeubles' and not exists (
    select 1 from public.groupes g where g.id=v_groupe and g.actif
  ) then
    raise exception using errcode='22023', message='Choisissez un groupe actif pour l’immeuble.';
  end if;
  new.groupe_id := v_groupe;
  return new;
end
$function$;
