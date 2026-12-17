-- ============================================================================
-- Bug 2: Display supplier on each article in article inventory page
-- ============================================================================

-- Update get_articles_localisation function to return fournisseur_nom
DROP FUNCTION IF EXISTS public.get_articles_localisation();

CREATE FUNCTION public.get_articles_localisation()
RETURNS TABLE (
  code TEXT,
  nom TEXT,
  prix_vente INTEGER,
  quantite INTEGER,
  categorie TEXT,
  prix_achat INTEGER,
  prix_achat_usd NUMERIC,
  image_url TEXT,
  fournisseur_localisation TEXT,
  fournisseur_nom TEXT
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
SELECT
  a.code,
  a.nom,
  a.prix_vente,
  a.quantite,
  a.categorie,
  a.prix_achat,
  a.prix_achat_usd,
  a.image_url,
  CASE
    WHEN f.id IS NULL THEN NULL
    WHEN f.localisation = 'CAMEROUN' THEN 'CAMEROUN'
    ELSE 'ETRANGER'
  END::TEXT as fournisseur_localisation,
  f.nom as fournisseur_nom
FROM public.articles a
LEFT JOIN public.fournisseurs f ON a.fournisseur_id = f.id
WHERE a.actif IS TRUE
ORDER BY a.code;
$function$;

-- Grant execution to authenticated users
REVOKE ALL ON FUNCTION public.get_articles_localisation() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.get_articles_localisation() TO authenticated;
