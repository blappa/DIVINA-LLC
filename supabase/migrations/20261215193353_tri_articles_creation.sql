drop function public.get_articles_localisation();

create function public.get_articles_localisation()
returns table (
  code text, nom text, prix_vente integer, quantite integer, categorie text,
  prix_achat integer, prix_achat_usd numeric, image_url text,
  fournisseur_localisation text, fournisseur_nom text, created_at timestamptz
)
language sql stable security definer set search_path = ''
as $$
  select a.code, a.nom, a.prix_vente, a.quantite, a.categorie,
    a.prix_achat, a.prix_achat_usd, a.image_url,
    case
      when f.id is null then null
      when f.localisation = 'CAMEROUN' then 'CAMEROUN'
      else 'ETRANGER'
    end::text,
    f.nom, a.created_at
  from public.articles a
  left join public.fournisseurs f on a.fournisseur_id = f.id
  where a.actif is true
  order by a.created_at desc nulls last, a.code;
$$;

revoke all on function public.get_articles_localisation() from public, anon, authenticated;
grant execute on function public.get_articles_localisation() to authenticated;

notify pgrst, 'reload schema';