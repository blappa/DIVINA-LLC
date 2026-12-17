alter table public.commandes_vente
  add column commentaire text
  constraint commandes_vente_commentaire_longueur
    check (commentaire is null or char_length(commentaire) between 1 and 500);

create function public.definir_commentaire_commande_vente(
  p_commande_id uuid,
  p_commentaire text
)
returns void
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_commentaire text := nullif(btrim(p_commentaire), '');
  v_modifiees integer;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;
  if v_commentaire is not null and char_length(v_commentaire) > 500 then
    raise exception using errcode = '22023', message = 'Commentaire trop long';
  end if;
  update public.commandes_vente
  set commentaire = v_commentaire
  where id = p_commande_id
    and (v_role in ('PROPRIETAIRE', 'GESTIONNAIRE') or cree_par = v_employe);
  get diagnostics v_modifiees = row_count;
  if v_modifiees = 0 then
    raise exception using errcode = '42501', message = 'Commande inaccessible';
  end if;
end
$function$;

revoke all on function public.definir_commentaire_commande_vente(uuid, text)
  from public, anon, authenticated;
grant execute on function public.definir_commentaire_commande_vente(uuid, text)
  to authenticated;

create function public.memoriser_prix_vente_articles(p_prix jsonb)
returns integer
language plpgsql
security definer
set search_path = ''
as $function$
declare
  v_ligne jsonb;
  v_code text;
  v_prix integer;
  v_total integer := 0;
  v_modifiees integer;
begin
  if auth.uid() is null
    or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  if p_prix is null or jsonb_typeof(p_prix) is distinct from 'array'
    or jsonb_array_length(p_prix) > 200 then
    raise exception using errcode = '22023', message = 'Prix invalides';
  end if;
  for v_ligne in select value from jsonb_array_elements(p_prix) loop
    if jsonb_typeof(v_ligne) is distinct from 'object'
      or jsonb_typeof(v_ligne -> 'code') is distinct from 'string'
      or jsonb_typeof(v_ligne -> 'prix') is distinct from 'number'
      or (v_ligne ->> 'prix') !~ '^[0-9]{1,9}$' then
      raise exception using errcode = '22023', message = 'Prix invalide';
    end if;
    v_code := v_ligne ->> 'code';
    v_prix := (v_ligne ->> 'prix')::integer;
    update public.articles
    set prix_vente = v_prix, updated_at = now()
    where code = v_code and prix_vente is distinct from v_prix;
    get diagnostics v_modifiees = row_count;
    v_total := v_total + v_modifiees;
  end loop;
  return v_total;
end
$function$;

revoke all on function public.memoriser_prix_vente_articles(jsonb)
  from public, anon, authenticated;
grant execute on function public.memoriser_prix_vente_articles(jsonb)
  to authenticated;

create or replace function public.get_facture_commande_vente(p_commande_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $function$
declare
  v_employe uuid := public.current_employe_id();
  v_role text := public.current_employe_role();
  v_facture jsonb;
begin
  if auth.uid() is null or v_employe is null
    or coalesce(v_role, '') not in ('PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR') then
    raise exception using errcode = '42501', message = 'Employé non autorisé';
  end if;

  select jsonb_build_object(
    'commande', jsonb_build_object(
      'reference', c.reference,
      'client', c.client,
      'client_telephone', c.client_telephone,
      'adresse_livraison', c.adresse_livraison,
      'cree_le', c.cree_le,
      'paiement', c.paiement,
      'montant_marchandise', c.montant_marchandise,
      'frais_livraison', c.frais_livraison,
      'total', c.total
    ),
    'lignes', coalesce((
      select jsonb_agg(jsonb_build_object(
        'produit', l.produit,
        'code', l.code,
        'quantite', l.quantite,
        'prix_unitaire', l.prix_unitaire,
        'total', l.total
      ) order by l.produit, l.id)
      from public.commandes_vente_lignes as l
      where l.commande_id = c.id
    ), '[]'::jsonb)
  ) into v_facture
  from public.commandes_vente as c
  where c.id = p_commande_id
    and c.statut in ('EN_ATTENTE', 'EN_LIVRAISON', 'LIVREE')
    and (
      v_role in ('PROPRIETAIRE', 'GESTIONNAIRE')
      or (
        v_role = 'VENDEUR' and (
          c.cree_par = v_employe or c.assigne_a = v_employe
          or exists (
            select 1 from public.commandes_vente_assignees as a
            where a.commande_id = c.id and a.employe_id = v_employe
          )
        )
      )
    );
  if v_facture is null then
    raise exception using errcode = '42501',
      message = 'Commande inaccessible ou reçu indisponible';
  end if;
  return v_facture;
end
$function$;

revoke all on function public.get_facture_commande_vente(uuid) from public, anon, authenticated;
grant execute on function public.get_facture_commande_vente(uuid) to authenticated;
