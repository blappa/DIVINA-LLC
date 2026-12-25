create function app_private.calculer_total_commande_vente_a_valider()
returns trigger
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_montant bigint;
begin
  if new.statut = 'A_VALIDER' then
    select coalesce(sum(coalesce(
      l.prix_a_valider,
      case when l.prix_propose is not null then l.prix_recu_client end,
      l.prix_unitaire
    )::bigint * l.quantite), 0)
    into v_montant
    from public.commandes_vente_lignes l
    where l.commande_id = new.id;
    if v_montant > 2147483647
      or v_montant + new.frais_livraison::bigint > 2147483647 then
      raise exception using errcode = '22003', message = 'Total de commande trop élevé';
    end if;
    new.montant_marchandise := v_montant::integer;
    new.total := (v_montant + new.frais_livraison)::integer;
  end if;
  return new;
end
$function$;
revoke all on function app_private.calculer_total_commande_vente_a_valider()
  from public, anon, authenticated;

create trigger calculer_total_commande_vente_a_valider
before update of montant_marchandise, total, frais_livraison, statut
on public.commandes_vente
for each row execute function app_private.calculer_total_commande_vente_a_valider();

create or replace function app_private.appliquer_remises_nouvelles_lignes(
  p_commande_id uuid, p_lignes_existantes uuid[]
)
returns void
language plpgsql
security invoker
set search_path = ''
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
          prix_recu_client = case
            when v_ligne.prix_propose is null then v_prix
            else round(v_ligne.prix_propose::numeric * (100 - v_remise) / 100)::integer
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