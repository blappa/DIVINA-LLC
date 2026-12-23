-- Un prix saisi identique au tarif de référence ne constitue pas une proposition.
create or replace function app_private.definir_prix_recu_commande()
returns trigger
language plpgsql
set search_path = ''
as $function$
begin
  if new.prix_propose = new.prix_unitaire then
    new.prix_propose := null;
  end if;
  if new.prix_propose is not null then
    new.prix_recu_client := new.prix_propose;
  elsif new.prix_recu_client = 0 then
    new.prix_recu_client := new.prix_unitaire;
  end if;
  return new;
end
$function$;
revoke all on function app_private.definir_prix_recu_commande()
  from public, anon, authenticated;
-- La remise catalogue détermine aussi le tarif normal présenté à l'employé.
create or replace function app_private.appliquer_remises_nouvelles_lignes(
  p_commande_id uuid, p_lignes_existantes uuid[]
)
returns void language plpgsql security invoker set search_path = ''
as $function$
declare
  v_ligne public.commandes_vente_lignes%rowtype;
  v_remise numeric;
  v_prix integer;
  v_total bigint;
begin
  for v_ligne in
    select * from public.commandes_vente_lignes
    where commande_id = p_commande_id and not (id = any(p_lignes_existantes))
    for update
  loop
    v_remise := app_private.remise_article(v_ligne.article_id);
    if v_remise > 0 then
      v_prix := round(v_ligne.prix_unitaire::numeric * (100 - v_remise) / 100)::integer;
      update public.commandes_vente_lignes
      set prix_unitaire = v_prix,
          prix_propose = case when prix_propose = v_prix then null else prix_propose end,
          prix_recu_client = case
            when prix_propose is null or prix_propose = v_prix then v_prix
            else prix_propose
          end,
          prix_a_valider = round(v_ligne.prix_a_valider::numeric * (100 - v_remise) / 100)::integer,
          total = (v_prix::bigint * quantite)::integer
      where id = v_ligne.id;
    end if;
  end loop;
  select coalesce(sum(total), 0) into v_total
  from public.commandes_vente_lignes where commande_id = p_commande_id;
  update public.commandes_vente
  set montant_marchandise = v_total::integer,
      total = (v_total + frais_livraison)::integer
  where id = p_commande_id;
end
$function$;
