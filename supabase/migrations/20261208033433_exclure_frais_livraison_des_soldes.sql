create or replace function public.maj_soldes_apres_vente()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ancien_paye boolean := false;
  v_nouveau_paye boolean;
  v_ancien_compte text;
  v_nouveau_compte text;
  v_acteur uuid := auth.uid();
begin
  v_nouveau_paye := new.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
  if tg_op = 'UPDATE' then
    v_ancien_paye := old.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
  end if;
  v_nouveau_compte := case coalesce(new.paiement, 'ESPECES')
    when 'ESPECES' then 'ESPECE'
    when 'MOMO' then 'MOMO'
    when 'ORANGE_MONEY' then 'MOMO'
  end;
  if tg_op = 'UPDATE' then
    v_ancien_compte := case coalesce(old.paiement, 'ESPECES')
      when 'ESPECES' then 'ESPECE'
      when 'MOMO' then 'MOMO'
      when 'ORANGE_MONEY' then 'MOMO'
    end;
  end if;

  if v_ancien_paye and v_nouveau_paye
    and v_ancien_compte = v_nouveau_compte
    and old.montant_marchandise = new.montant_marchandise then
    return new;
  end if;
  if not v_ancien_paye and not v_nouveau_paye then
    return new;
  end if;
  if v_acteur is null then
    raise exception using errcode = '42501',
      message = 'Employé non authentifié pour le mouvement financier';
  end if;
  if (v_ancien_paye and v_ancien_compte is null)
    or (v_nouveau_paye and v_nouveau_compte is null) then
    raise exception using errcode = '22023', message = 'Mode de paiement inconnu';
  end if;

  if not v_ancien_paye and v_nouveau_paye and exists (
    select 1 from public.tresorerie_mouvements
    where reference_vente_id = new.id and type = 'VERSEMENT'
  ) then
    raise exception using errcode = '23505',
      message = 'Cette vente possède déjà un mouvement';
  end if;

  if v_ancien_paye and old.montant_marchandise > 0 then
    update public.tresorerie_comptes
    set solde = solde - old.montant_marchandise, updated_at = now()
    where type = v_ancien_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_ancien_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_source_type, description,
      reference_vente_id, commande_id, numero_commande, cree_par
    ) values (
      'RETRAIT', old.montant_marchandise, v_ancien_compte,
      format('%s %s', case when new.statut = 'RETOURNEE'
        then 'Retour commande' else 'Correction commande' end, new.reference),
      null, new.id, new.reference, v_acteur
    );
  end if;

  if v_nouveau_paye and new.montant_marchandise > 0 then
    update public.tresorerie_comptes
    set solde = solde + new.montant_marchandise, updated_at = now()
    where type = v_nouveau_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_nouveau_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_dest_type, description,
      reference_vente_id, commande_id, numero_commande, cree_par
    ) values (
      'VERSEMENT', new.montant_marchandise, v_nouveau_compte,
      format('Vente commande %s', new.reference),
      case when v_ancien_paye then null else new.id end,
      new.id, new.reference, v_acteur
    );
  end if;
  return new;
end
$$;

do $$
declare
  v_mouvement record;
  v_difference bigint;
begin
  lock table public.commandes_vente, public.tresorerie_mouvements,
    public.tresorerie_comptes in share row exclusive mode;

  for v_mouvement in
    select m.id, m.compte_dest_type, m.montant,
      c.montant_marchandise
    from public.tresorerie_mouvements m
    join public.commandes_vente c
      on c.id = m.commande_id and c.id = m.reference_vente_id
    where m.type = 'VERSEMENT'
      and c.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE')
      and m.montant is distinct from c.montant_marchandise::bigint
    for update of m
  loop
    v_difference := v_mouvement.montant - v_mouvement.montant_marchandise;
    update public.tresorerie_comptes
    set solde = solde - v_difference, updated_at = now()
    where type = v_mouvement.compte_dest_type;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %',
        v_mouvement.compte_dest_type;
    end if;
    update public.tresorerie_mouvements
    set montant = v_mouvement.montant_marchandise
    where id = v_mouvement.id;
  end loop;
end
$$;