begin;

lock table public.commandes_fournisseurs in share row exclusive mode;

do $controle$
begin
  if exists (
    select 1 from public.commandes_fournisseurs enfant
    left join public.commandes_fournisseurs parent on parent.id = enfant.bon_principal_id
    where enfant.bon_principal_id is not null
      and (parent.id is null or parent.bon_principal_id is not null)
  ) or (
    select count(*) from public.commandes_fournisseurs where bon_principal_id is null
  ) > 9999999999999 or exists (
    select 1 from public.commandes_fournisseurs
    where bon_principal_id is not null
    group by bon_principal_id having count(*) > 999
  ) then
    raise exception 'Numérotation fournisseur existante ou famille de bons invalide';
  end if;
end
$controle$;

create table app_private.compteur_bons_fournisseurs (
  id boolean primary key default true check (id),
  dernier_numero bigint not null check (dernier_numero between 0 and 9999999999999)
);

create table app_private.compteurs_sous_bons_fournisseurs (
  bon_principal_id uuid primary key
    references public.commandes_fournisseurs(id) on delete cascade,
  dernier_numero integer not null check (dernier_numero between 0 and 999)
);

revoke all on app_private.compteur_bons_fournisseurs,
  app_private.compteurs_sous_bons_fournisseurs from public, anon, authenticated;

create temporary table nouvelles_references_bons (
  id uuid primary key,
  ancienne_reference text not null,
  nouvelle_reference text not null
) on commit drop;

insert into nouvelles_references_bons
select id, reference,
  'CF-' || lpad((numero / 10000000)::text, 6, '0')
    || '-' || lpad((numero % 10000000)::text, 7, '0')
from (
  select id, reference, row_number() over (
    order by (archive_le is not null or supprime_le is not null or statut = 'ANNULEE'),
      created_at, id
  ) as numero
  from public.commandes_fournisseurs
  where bon_principal_id is null
) parents;

insert into nouvelles_references_bons
select enfant.id, enfant.reference,
  parent.nouvelle_reference || '/' || lpad(
    (row_number() over (
      partition by enfant.bon_principal_id order by enfant.created_at, enfant.id
    ))::text, 3, '0'
  )
from public.commandes_fournisseurs enfant
join nouvelles_references_bons parent on parent.id = enfant.bon_principal_id;

insert into app_private.compteur_bons_fournisseurs(id, dernier_numero)
select true, count(*) from public.commandes_fournisseurs where bon_principal_id is null;

insert into app_private.compteurs_sous_bons_fournisseurs(bon_principal_id, dernier_numero)
select bon_principal_id, count(*)::integer
from public.commandes_fournisseurs
where bon_principal_id is not null
group by bon_principal_id;

alter table public.commandes_fournisseurs disable trigger proteger_bon_fournisseur_archive;
alter table public.commandes_fournisseurs disable trigger proteger_sous_bon_paye;
update public.commandes_fournisseurs bon
set reference = '__migration_cf_' || bon.id::text
from nouvelles_references_bons reference
where bon.id = reference.id
  and reference.ancienne_reference <> reference.nouvelle_reference;

update public.commandes_fournisseurs bon
set reference = reference.nouvelle_reference
from nouvelles_references_bons reference
where bon.id = reference.id
  and reference.ancienne_reference <> reference.nouvelle_reference;
alter table public.commandes_fournisseurs enable trigger proteger_sous_bon_paye;
alter table public.commandes_fournisseurs enable trigger proteger_bon_fournisseur_archive;

update public.tresorerie_mouvements mouvement
set reference_transaction = case
      when mouvement.reference_transaction = reference.ancienne_reference
        then reference.nouvelle_reference
      else mouvement.reference_transaction
    end,
    description = case
      when mouvement.description = 'Paiement fournisseur ' || reference.ancienne_reference
        then 'Paiement fournisseur ' || reference.nouvelle_reference
      when mouvement.description = 'Remboursement fournisseur ' || reference.ancienne_reference
        then 'Remboursement fournisseur ' || reference.nouvelle_reference
      else mouvement.description
    end
from app_private.paiements_fournisseurs paiement
join nouvelles_references_bons reference on reference.id = paiement.bon_id
where mouvement.id = paiement.mouvement_id;

create function app_private.attribuer_reference_bon_fournisseur()
returns trigger language plpgsql security definer set search_path = ''
as $function$
declare
  v_numero bigint;
  v_reference_parent text;
begin
  if new.bon_principal_id is null then
    update app_private.compteur_bons_fournisseurs
    set dernier_numero = dernier_numero + 1
    where id and dernier_numero < 9999999999999
    returning dernier_numero into v_numero;
    if v_numero is null then
      raise exception using errcode = '22003',
        message = 'Compteur de bons fournisseur indisponible ou épuisé';
    end if;
    new.reference := 'CF-' || lpad((v_numero / 10000000)::text, 6, '0')
      || '-' || lpad((v_numero % 10000000)::text, 7, '0');
  else
    select reference into v_reference_parent
    from public.commandes_fournisseurs
    where id = new.bon_principal_id and bon_principal_id is null
    for update;
    if not found then
      raise exception using errcode = '23503', message = 'Bon parent introuvable';
    end if;
    insert into app_private.compteurs_sous_bons_fournisseurs(bon_principal_id, dernier_numero)
    values (new.bon_principal_id, 0)
    on conflict (bon_principal_id) do nothing;
    update app_private.compteurs_sous_bons_fournisseurs
    set dernier_numero = dernier_numero + 1
    where bon_principal_id = new.bon_principal_id and dernier_numero < 999
    returning dernier_numero into v_numero;
    if v_numero is null then
      raise exception using errcode = '22003',
        message = 'Compteur de sous-bons fournisseur épuisé';
    end if;
    new.reference := v_reference_parent || '/' || lpad(v_numero::text, 3, '0');
  end if;
  return new;
end
$function$;
revoke all on function app_private.attribuer_reference_bon_fournisseur()
  from public, anon, authenticated;

create trigger attribuer_reference_bon_fournisseur
before insert on public.commandes_fournisseurs
for each row execute function app_private.attribuer_reference_bon_fournisseur();

alter function app_private.creer_commande_fournisseur(uuid, date, jsonb)
  rename to creer_commande_fournisseur_avant_numerotation;
revoke all on function app_private.creer_commande_fournisseur_avant_numerotation(uuid, date, jsonb)
  from public, anon, authenticated;
create function app_private.creer_commande_fournisseur(
  p_fournisseur_id uuid, p_date_prevue date, p_lignes jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_resultat jsonb;
  v_reference text;
begin
  v_resultat := app_private.creer_commande_fournisseur_avant_numerotation(
    p_fournisseur_id, p_date_prevue, p_lignes
  );
  select reference into strict v_reference from public.commandes_fournisseurs
  where id = (v_resultat ->> 'id')::uuid;
  return jsonb_set(v_resultat, '{reference}', to_jsonb(v_reference));
end
$function$;
revoke all on function app_private.creer_commande_fournisseur(uuid, date, jsonb)
  from public, anon, authenticated;

alter function app_private.creer_sous_bon_fournisseur(uuid, uuid, jsonb)
  rename to creer_sous_bon_fournisseur_avant_numerotation;
revoke all on function app_private.creer_sous_bon_fournisseur_avant_numerotation(uuid, uuid, jsonb)
  from public, anon, authenticated;
create function app_private.creer_sous_bon_fournisseur(
  p_bon_id uuid, p_cle_operation uuid, p_lignes jsonb
)
returns jsonb language plpgsql security definer set search_path = ''
as $function$
declare
  v_resultat jsonb;
  v_reference text;
begin
  v_resultat := app_private.creer_sous_bon_fournisseur_avant_numerotation(
    p_bon_id, p_cle_operation, p_lignes
  );
  select reference into strict v_reference from public.commandes_fournisseurs
  where id = (v_resultat ->> 'id')::uuid;
  return jsonb_set(v_resultat, '{reference}', to_jsonb(v_reference));
end
$function$;
revoke all on function app_private.creer_sous_bon_fournisseur(uuid, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function app_private.creer_sous_bon_fournisseur(uuid, uuid, jsonb)
  to authenticated;

commit;