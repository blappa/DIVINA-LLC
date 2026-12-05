-- Fonction pour créer une commande de vente à partir d'une publicité
-- Elle sera créée comme brouillon et peut être validée ultérieurement

create or replace function public.creer_commande_vente_de_publicite(
  p_publicite_id uuid,
  p_lignes jsonb,
  p_remarque text default ''
)
returns table (
  id uuid,
  statut text,
  total integer
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_commande_id uuid;
  v_total integer := 0;
  v_ligne jsonb;
begin
  if (select role from auth.users where id = auth.uid()) not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception 'Accès refusé';
  end if;

  if p_lignes is null or jsonb_array_length(p_lignes) = 0 then
    raise exception 'Au moins une ligne est requise';
  end if;

  -- Calculer le total
  for v_ligne in select jsonb_array_elements(p_lignes)
  loop
    v_total := v_total + 
      ((v_ligne->>'quantite')::integer * (v_ligne->>'prix_unitaire')::integer);
  end loop;

  -- Créer la commande de vente
  insert into commandes_vente (
    client_nom,
    client_telephone,
    adresse_livraison,
    frais_livraison,
    total,
    validee,
    brouillon,
    remarque,
    cree_par
  ) values (
    'De publicité: ' || (select nom from publicites where id = p_publicite_id),
    '',
    '',
    0,
    v_total,
    false,
    true,
    p_remarque,
    auth.uid()
  ) returning commandes_vente.id into v_commande_id;

  -- Insérer les lignes de commande
  insert into commande_vente_articles (
    commande_id,
    article_code,
    quantite,
    prix_unitaire
  )
  select
    v_commande_id,
    ligne->>'article_code',
    (ligne->>'quantite')::integer,
    (ligne->>'prix_unitaire')::integer
  from jsonb_array_elements(p_lignes) as ligne;

  return query
  select v_commande_id, 'BROUILLON'::text, v_total;
end;
$$;

revoke all on function public.creer_commande_vente_de_publicite(uuid, jsonb, text)
  from public, anon, authenticated;
grant execute on function public.creer_commande_vente_de_publicite(uuid, jsonb, text)
  to authenticated;
