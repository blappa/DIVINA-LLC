create table app_private.recus_publics_instantanes (
  commande_id uuid primary key references public.commandes_vente(id) on delete cascade,
  reference text not null check (btrim(reference) <> ''),
  cree_le timestamptz not null,
  montant_reel_encaisse integer not null check (montant_reel_encaisse >= 0),
  frais_livraison integer not null check (frais_livraison >= 0),
  total_reel_encaisse integer not null check (
    total_reel_encaisse::bigint = montant_reel_encaisse::bigint + frais_livraison
  ),
  lignes jsonb not null check (
    case when jsonb_typeof(lignes) = 'array'
      then jsonb_array_length(lignes) > 0
      else false
    end
  ),
  enregistre_le timestamptz not null default now()
);

alter table app_private.recus_publics_instantanes enable row level security;
revoke all on app_private.recus_publics_instantanes from public, anon, authenticated;

create function app_private.proteger_instantane_recu_public()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $function$
begin
  raise exception using errcode = '55000',
    message = 'Un reçu enregistré ne peut pas être modifié.';
end
$function$;
revoke all on function app_private.proteger_instantane_recu_public()
  from public, anon, authenticated;
create trigger proteger_instantane_recu_public
before update on app_private.recus_publics_instantanes
for each row execute function app_private.proteger_instantane_recu_public();

create function app_private.creer_instantane_recu_public(p_commande_id uuid)
returns void
language plpgsql
security invoker
set search_path = ''
as $function$
declare
  v_commande public.commandes_vente%rowtype;
  v_lignes jsonb;
  v_montant bigint;
begin
  select * into v_commande
  from public.commandes_vente
  where id = p_commande_id
  for update;
  if not found then
    raise exception using errcode = 'P0002', message = 'Commande introuvable.';
  end if;

  if exists (
    select 1 from app_private.recus_publics_instantanes
    where commande_id = p_commande_id
  ) then
    return;
  end if;

  perform 1
  from public.commandes_vente_lignes
  where commande_id = p_commande_id
  for update;

  if exists (
    select 1 from public.commandes_vente_lignes
    where commande_id = p_commande_id
      and (quantite is null or quantite <= 0
        or prix_recu_client is null or prix_recu_client < 0
        or produit is null or btrim(produit) = '')
  ) then
    raise exception using errcode = '22023', message = 'Ligne de reçu invalide.';
  end if;

  select sum(l.prix_recu_client::bigint * l.quantite),
    jsonb_agg(
      jsonb_build_object(
        'produit', l.produit,
        'quantite', l.quantite,
        'prix_recu_client', l.prix_recu_client,
        'total_recu_client', l.prix_recu_client::bigint * l.quantite,
        'image_produit_url', l.image_produit_url
      ) order by l.produit, l.id
    )
  into v_montant, v_lignes
  from public.commandes_vente_lignes l
  where l.commande_id = p_commande_id;

  if v_lignes is null then
    raise exception using errcode = '22023', message = 'La commande est vide.';
  end if;
  if v_commande.frais_livraison is null or v_commande.frais_livraison < 0
     or v_montant + v_commande.frais_livraison > 2147483647 then
    raise exception using errcode = '22003', message = 'Total de reçu invalide.';
  end if;

  insert into app_private.recus_publics_instantanes (
    commande_id, reference, cree_le, montant_reel_encaisse,
    frais_livraison, total_reel_encaisse, lignes
  ) values (
    p_commande_id, v_commande.reference, v_commande.cree_le, v_montant::integer,
    v_commande.frais_livraison, (v_montant + v_commande.frais_livraison)::integer,
    v_lignes
  );
end
$function$;

revoke all on function app_private.creer_instantane_recu_public(uuid)
  from public, anon, authenticated;