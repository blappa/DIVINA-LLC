create or replace function app_private.contact_archive_modifiable(p_commande_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $function$
  select app_private.contact_commande_accessible(p_commande_id)
    and exists (
      select 1
      from public.commandes_vente c
      join public.employes e on e.auth_user_id = auth.uid()
      where c.id = p_commande_id and e.actif is true
        and e.role in ('PROPRIETAIRE', 'ADMINISTRATEUR')
        and (c.livree_le is not null or c.statut in (
          'LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'RETOURNEE'
        ))
    )
$function$;

alter function public.modifier_contact_commande_vente(uuid, text) set schema app_private;
alter function app_private.modifier_contact_commande_vente(uuid, text)
  rename to modifier_contact_commande_vente_interne;
revoke all on function app_private.modifier_contact_commande_vente_interne(uuid, text)
  from public, anon, authenticated;

create function public.modifier_contact_commande_vente(
  p_commande_id uuid, p_telephone text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_payee boolean;
  v_role text;
begin
  if not app_private.contact_commande_accessible(p_commande_id) then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  select c.livree_le is not null or c.statut in (
    'LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'RETOURNEE'
  ) into v_payee
  from public.commandes_vente c
  where c.id = p_commande_id
  for update;
  if not found then
    raise exception using errcode = '42501', message = 'Commande inaccessible.';
  end if;
  select e.role into v_role from public.employes e
  where e.auth_user_id = auth.uid() and e.actif is true;
  if v_payee and v_role not in ('PROPRIETAIRE', 'ADMINISTRATEUR') then
    raise exception using errcode = '42501',
      message = 'Seul le propriétaire ou l’administrateur peut modifier le contact d’une commande payée.';
  end if;
  perform app_private.modifier_contact_commande_vente_interne(p_commande_id, p_telephone);
end
$function$;
revoke all on function public.modifier_contact_commande_vente(uuid, text)
  from public, anon, authenticated;
grant execute on function public.modifier_contact_commande_vente(uuid, text)
  to authenticated;

create function app_private.verrouiller_contenu_commande_payee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
begin
  if (old.livree_le is not null or old.statut in (
    'LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'RETOURNEE'
  )) and (
    new.client is distinct from old.client
    or new.adresse_livraison is distinct from old.adresse_livraison
    or new.frais_livraison is distinct from old.frais_livraison
    or new.paiement is distinct from old.paiement
    -- La suppression d'une publicité détache la commande (on delete set null).
    or (new.publicite_id is distinct from old.publicite_id and (
      new.publicite_id is not null or exists (
        select 1 from public.publicites p where p.id = old.publicite_id
      )
    ))
    or new.montant_marchandise is distinct from old.montant_marchandise
    or new.total is distinct from old.total
  ) then
    raise exception using errcode = '55000',
      message = 'Seul le contact client peut être modifié sur une commande payée.';
  end if;
  return new;
end
$function$;
revoke all on function app_private.verrouiller_contenu_commande_payee()
  from public, anon, authenticated;
create trigger verrouiller_contenu_commande_payee
before update on public.commandes_vente
for each row execute function app_private.verrouiller_contenu_commande_payee();

create function app_private.verrouiller_ligne_commande_payee()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_commande uuid := case when tg_op = 'INSERT' then new.commande_id else old.commande_id end;
begin
  if tg_op = 'UPDATE' and new.commande_id is distinct from old.commande_id
    and exists (
      select 1 from public.commandes_vente c
      where c.id = new.commande_id and (
        c.livree_le is not null or c.statut in (
          'LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'RETOURNEE'
        )
      )
      for update
    ) then
    raise exception using errcode = '55000',
      message = 'Les articles d’une commande payée ne peuvent pas être modifiés.';
  end if;
  if exists (
    select 1 from public.commandes_vente c
    where c.id = v_commande and (
      c.livree_le is not null or c.statut in (
        'LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE', 'RETOURNEE'
      )
    )
    for update
  ) and (
    tg_op <> 'UPDATE'
    or new.commande_id is distinct from old.commande_id
    or new.article_id is distinct from old.article_id
    or new.produit is distinct from old.produit
    or new.quantite is distinct from old.quantite
    or (
      (
        new.prix_unitaire is distinct from old.prix_unitaire
        or new.prix_recu_client is distinct from old.prix_recu_client
        or new.prix_propose is distinct from old.prix_propose
        or new.prix_a_valider is distinct from old.prix_a_valider
        or new.total is distinct from old.total
      ) and not (
        new.prix_recu_client is not distinct from old.prix_recu_client
        and new.total::bigint = new.prix_recu_client::bigint * new.quantite
        and (
          (
            new.prix_unitaire is not distinct from old.prix_unitaire
            and new.prix_propose is not distinct from old.prix_propose
            and new.prix_a_valider is not distinct from old.prix_a_valider
          ) or (
            new.prix_unitaire is not distinct from old.prix_recu_client
            and new.prix_propose is not distinct from coalesce(old.prix_propose, old.prix_recu_client)
            and new.prix_a_valider is null
          )
        )
      )
    )
    or new.image_produit_url is distinct from old.image_produit_url
  ) then
    raise exception using errcode = '55000',
      message = 'Les articles d’une commande payée ne peuvent pas être modifiés.';
  end if;
  return case when tg_op = 'DELETE' then old else new end;
end
$function$;
revoke all on function app_private.verrouiller_ligne_commande_payee()
  from public, anon, authenticated;
create trigger verrouiller_ligne_commande_payee
before insert or update or delete on public.commandes_vente_lignes
for each row execute function app_private.verrouiller_ligne_commande_payee();