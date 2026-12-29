-- Consultation des bons par l'administrateur, avec les mêmes restrictions
-- d'écriture qu'avant l'ajout du menu.
create function public.consulter_bons_fournisseurs_administrateur()
returns setof jsonb
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not app_private.est_administrateur_actif() then
    raise exception using errcode = '42501', message = 'Administrateur actif requis.';
  end if;
  return query
  select jsonb_build_object(
    'id', b.id, 'reference', b.reference, 'statut', b.statut,
    'date_commande', b.date_commande, 'date_prevue', b.date_prevue,
    'created_at', b.created_at, 'updated_at', b.updated_at,
    'fournisseur_id', b.fournisseur_id, 'fournisseur_nom', f.nom,
    'groupe_id', b.groupe_id, 'devise', b.devise, 'payee', b.payee,
    'total_devise', case when b.devise = 'USD' then b.total_devise
      else coalesce(b.total_devise, b.total) end,
    'archive', b.archive_le is not null or b.statut = 'ANNULEE',
    'bon_principal_id', b.bon_principal_id, 'reference_bon_principal', parent.reference,
    'nombre_articles', (select count(*) from public.commandes_fournisseurs_lignes l
      where l.commande_id = b.id),
    'nombre_sous_bons', (select count(*) from public.commandes_fournisseurs enfant
      where enfant.bon_principal_id = b.id and enfant.supprime_le is null)
  )
  from public.commandes_fournisseurs b
  join public.fournisseurs f on f.id = b.fournisseur_id
  left join public.commandes_fournisseurs parent on parent.id = b.bon_principal_id
  where b.supprime_le is null and (parent.id is null or parent.supprime_le is null)
  order by b.created_at desc, b.id;
end
$function$;

create function public.consulter_lignes_bon_fournisseur_administrateur(p_commande_id uuid)
returns setof jsonb
language plpgsql stable security definer set search_path = ''
as $function$
begin
  if not app_private.est_administrateur_actif() then
    raise exception using errcode = '42501', message = 'Administrateur actif requis.';
  end if;
  return query
  select jsonb_build_object(
    'id', l.id, 'commande_id', l.commande_id, 'article_id', l.article_id,
    'code', l.code, 'produit', l.produit,
    'qte_commandee', l.qte_commandee, 'qte_recue', l.qte_recue,
    'prix_devise', case when b.devise = 'USD' then l.prix_devise
      else coalesce(l.prix_devise, l.prix_achat) end,
    'photo_commande_url', l.photo_commande_url,
    'est_payee', app_private.ligne_fournisseur_payee(l.id),
    'est_livree', exists (
      select 1 from app_private.livraisons_lignes_fournisseurs v where v.ligne_id = l.id
    ) or exists (
      select 1 from app_private.livraisons_bons_fournisseurs v where v.bon_id = b.id
    )
  )
  from public.commandes_fournisseurs_lignes l
  join public.commandes_fournisseurs b on b.id = l.commande_id
  left join public.commandes_fournisseurs parent on parent.id = b.bon_principal_id
  where b.id = p_commande_id and b.supprime_le is null
    and (parent.id is null or parent.supprime_le is null)
  order by l.produit, l.id;
end
$function$;

revoke all on function public.consulter_bons_fournisseurs_administrateur(),
  public.consulter_lignes_bon_fournisseur_administrateur(uuid) from public, anon, authenticated;
grant execute on function public.consulter_bons_fournisseurs_administrateur(),
  public.consulter_lignes_bon_fournisseur_administrateur(uuid) to authenticated;
