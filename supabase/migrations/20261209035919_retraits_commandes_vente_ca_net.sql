alter table public.commandes_vente
  add column retrait_a_la_livraison boolean not null default false;

alter table public.tresorerie_mouvements
  add column retrait_automatique_commande boolean not null default false;

create function app_private.proteger_retrait_commande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.retrait_a_la_livraison is distinct from old.retrait_a_la_livraison then
    if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
      raise exception using errcode = '42501', message = 'Réservé au propriétaire';
    end if;
    if old.statut not in ('A_VALIDER', 'EN_ATTENTE', 'EN_LIVRAISON') then
      raise exception using errcode = '55000',
        message = 'Le retrait ne peut plus être modifié après la livraison';
    end if;
  end if;
  return new;
end
$$;
revoke all on function app_private.proteger_retrait_commande() from public, anon, authenticated;

create trigger proteger_retrait_commande
before update of retrait_a_la_livraison on public.commandes_vente
for each row execute function app_private.proteger_retrait_commande();

create function app_private.maj_retrait_commande()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ancien_paye boolean := old.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
  v_nouveau_paye boolean := new.statut in ('LIVREE', 'RETOUR_DEMANDE', 'IMPRESSION_CODE_BARRE');
  v_ancien_compte text := case coalesce(old.paiement, 'ESPECES')
    when 'ESPECES' then 'ESPECE' when 'MOMO' then 'MOMO'
    when 'ORANGE_MONEY' then 'MOMO' end;
  v_nouveau_compte text := case coalesce(new.paiement, 'ESPECES')
    when 'ESPECES' then 'ESPECE' when 'MOMO' then 'MOMO'
    when 'ORANGE_MONEY' then 'MOMO' end;
begin
  if not new.retrait_a_la_livraison then
    return new;
  end if;
  if v_ancien_paye = v_nouveau_paye
    and (not v_nouveau_paye or (v_ancien_compte = v_nouveau_compte
      and old.montant_marchandise = new.montant_marchandise)) then
    return new;
  end if;
  if auth.uid() is null then
    raise exception using errcode = '42501', message = 'Employé non authentifié';
  end if;
  if (v_ancien_paye and v_ancien_compte is null)
    or (v_nouveau_paye and v_nouveau_compte is null) then
    raise exception using errcode = '22023', message = 'Mode de paiement inconnu';
  end if;

  if v_ancien_paye and old.montant_marchandise > 0 then
    update public.tresorerie_comptes
    set solde = solde + old.montant_marchandise, updated_at = now()
    where type = v_ancien_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_ancien_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_dest_type, description, commande_id,
      numero_commande, cree_par, retrait_automatique_commande
    ) values (
      'VERSEMENT', old.montant_marchandise, v_ancien_compte,
      format('Annulation du retrait commande %s', new.reference), new.id,
      new.reference, auth.uid(), true
    );
  end if;

  if v_nouveau_paye and new.montant_marchandise > 0 then
    update public.tresorerie_comptes
    set solde = solde - new.montant_marchandise, updated_at = now()
    where type = v_nouveau_compte;
    if not found then
      raise exception 'Compte de trésorerie introuvable : %', v_nouveau_compte;
    end if;
    insert into public.tresorerie_mouvements (
      type, montant, compte_source_type, description, commande_id,
      numero_commande, cree_par, retrait_automatique_commande
    ) values (
      'RETRAIT', new.montant_marchandise, v_nouveau_compte,
      format('Retrait commande %s', new.reference), new.id,
      new.reference, auth.uid(), true
    );
  end if;
  return new;
end
$$;
revoke all on function app_private.maj_retrait_commande() from public, anon, authenticated;

create trigger maj_retrait_commande
after update of statut, paiement, montant_marchandise on public.commandes_vente
for each row execute function app_private.maj_retrait_commande();

create function public.valider_commande_avec_retrait(
  p_commande_id uuid, p_frais_livraison integer, p_lignes jsonb,
  p_assignees uuid[], p_paiement text
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_resultat jsonb;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  v_resultat := public.valider_commande_avec_paiement(
    p_commande_id, p_frais_livraison, p_lignes, p_assignees, p_paiement
  );
  update public.commandes_vente set retrait_a_la_livraison = true
  where id = p_commande_id;
  return v_resultat;
end
$$;
revoke all on function public.valider_commande_avec_retrait(uuid, integer, jsonb, uuid[], text)
  from public, anon, authenticated;
grant execute on function public.valider_commande_avec_retrait(uuid, integer, jsonb, uuid[], text)
  to authenticated;

create function public.creer_commande_avec_retrait(
  p_client text, p_client_telephone text, p_adresse_livraison text,
  p_frais_livraison integer, p_lignes jsonb, p_assignees uuid[],
  p_paiement text, p_publicite_id uuid, p_photos jsonb
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_resultat jsonb;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  v_resultat := public.creer_commande_avec_paiement(
    p_client, p_client_telephone, p_adresse_livraison, p_frais_livraison,
    p_lignes, p_assignees, p_paiement, p_publicite_id, p_photos
  );
  update public.commandes_vente set retrait_a_la_livraison = true
  where id = (v_resultat ->> 'id')::uuid;
  return v_resultat;
end
$$;
revoke all on function public.creer_commande_avec_retrait(text, text, text, integer, jsonb, uuid[], text, uuid, jsonb)
  from public, anon, authenticated;
grant execute on function public.creer_commande_avec_retrait(text, text, text, integer, jsonb, uuid[], text, uuid, jsonb)
  to authenticated;

create function public.soumettre_brouillon_avec_retrait(
  p_id uuid, p_version integer, p_photos jsonb, p_paiement text, p_publicite_id uuid
)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_resultat jsonb;
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  v_resultat := public.soumettre_brouillon_avec_paiement(
    p_id, p_version, p_photos, p_paiement, p_publicite_id
  );
  update public.commandes_vente set retrait_a_la_livraison = true
  where id = (v_resultat ->> 'id')::uuid;
  return v_resultat;
end
$$;
revoke all on function public.soumettre_brouillon_avec_retrait(uuid, integer, jsonb, text, uuid)
  from public, anon, authenticated;
grant execute on function public.soumettre_brouillon_avec_retrait(uuid, integer, jsonb, text, uuid)
  to authenticated;

create function public.obtenir_mouvements_ca()
returns table (id uuid, created_at timestamptz, total bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
    select m.id, m.created_at at time zone 'UTC',
      case m.type when 'VERSEMENT' then m.montant else -m.montant end
    from public.tresorerie_mouvements m
    where m.type in ('VERSEMENT', 'RETRAIT')
    union all
    select v.id, v.created_at, v.total::bigint
    from public.ventes v
    where v.annulee_le is null
      and (v.commande_vente_id is null or not exists (
        select 1 from public.tresorerie_mouvements m
        where m.commande_id = v.commande_vente_id and m.type = 'VERSEMENT'
      ));
end
$$;
revoke all on function public.obtenir_mouvements_ca() from public, anon, authenticated;
grant execute on function public.obtenir_mouvements_ca() to authenticated;

create function public.obtenir_retraits_commandes()
returns table (
  mouvement_id uuid, commande_id uuid, reference text, quantite bigint,
  total_vente bigint, date_commande timestamptz, date_retrait timestamptz,
  montant_retrait bigint, compte text, description text, statut text
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null or public.current_employe_role() is distinct from 'PROPRIETAIRE' then
    raise exception using errcode = '42501', message = 'Réservé au propriétaire';
  end if;
  return query
    select m.id, c.id, c.reference,
      coalesce((select sum(l.quantite)::bigint from public.commandes_vente_lignes l
                where l.commande_id = c.id), 0::bigint),
      c.montant_marchandise::bigint, c.cree_le,
      m.created_at at time zone 'UTC', m.montant, m.compte_source_type,
      m.description, c.statut
    from public.tresorerie_mouvements m
    join public.commandes_vente c on c.id = m.commande_id
    where m.type = 'RETRAIT';
end
$$;
revoke all on function public.obtenir_retraits_commandes() from public, anon, authenticated;
grant execute on function public.obtenir_retraits_commandes() to authenticated;

notify pgrst, 'reload schema';