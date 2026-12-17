-- Fix: Enregistrer mouvement trésorerie pour dépenses (sans commande)
-- Le bug 7 montre que les dépenses ne mettent pas à jour les soldes de trésorerie
-- La fonction enregistrer_mouvement_tresorerie doit fonctionner aussi pour les dépenses

-- Recréer la fonction pour accepter commande_id nullable
create or replace function public.enregistrer_mouvement_tresorerie_v2(
  p_commande_id uuid,
  p_compte_id uuid,
  p_montant numeric,
  p_type text,
  p_description text
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_numero_commande text;
  v_mouvement_id uuid;
begin
  -- Get the order reference number if commande_id is provided
  if p_commande_id is not null then
    select cv.reference into v_numero_commande
    from public.commandes_vente cv
    where cv.id = p_commande_id;
  end if;

  -- Insert into tresorerie_mouvements with optional numero_commande
  insert into public.tresorerie_mouvements (
    compte_id,
    type,
    montant,
    description,
    numero_commande,
    commande_id,
    created_at,
    updated_at
  )
  values (
    p_compte_id,
    p_type,
    p_montant,
    p_description,
    v_numero_commande,
    p_commande_id,
    now(),
    now()
  );
end
$function$;

grant execute on function public.enregistrer_mouvement_tresorerie_v2(uuid, uuid, numeric, text, text)
  to authenticated;

-- Direct function to record expense movement without commande_id
create or replace function public.enregistrer_depense_mouvement(
  p_montant numeric,
  p_mode_retrait text,
  p_description text
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
begin
  -- Insert into tresorerie_mouvements 
  insert into public.tresorerie_mouvements (
    type,
    montant,
    description,
    created_at,
    updated_at
  )
  values (
    'RETRAIT',
    p_montant,
    p_description,
    now(),
    now()
  );
  
  -- Update the balance of the account
  if p_mode_retrait in ('ESPECE', 'MOMO') then
    update public.tresorerie_comptes
    set solde = solde - p_montant, updated_at = now()
    where type = p_mode_retrait;
  end if;
end
$function$;

grant execute on function public.enregistrer_depense_mouvement(numeric, text, text)
  to authenticated;
