-- Update enregistrer_publicite function to support nom_client parameter
CREATE OR REPLACE FUNCTION public.enregistrer_publicite(
  p_id uuid,
  p_nom text,
  p_codes text[],
  p_exportee boolean default false,
  p_nom_client text default null
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_id uuid := p_id;
BEGIN
  IF COALESCE(array_length(p_codes, 1), 0) = 0 THEN
    RAISE EXCEPTION USING ERRCODE = '22023',
      MESSAGE = 'Sélectionnez au moins un article';
  END IF;

  IF v_id IS NULL THEN
    INSERT INTO public.publicites (nom, nom_client, cree_par, derniere_exportation)
    VALUES (
      COALESCE(p_nom, ''),
      p_nom_client,
      public.current_employe_id(),
      CASE WHEN p_exportee THEN NOW() END
    )
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.publicites
    SET nom = COALESCE(p_nom, ''),
        nom_client = p_nom_client,
        updated_at = NOW(),
        derniere_exportation = CASE
          WHEN p_exportee THEN NOW() ELSE derniere_exportation END
    WHERE id = v_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION USING ERRCODE = 'P0002',
        MESSAGE = 'Publicité introuvable';
    END IF;
    DELETE FROM public.publicite_articles WHERE publicite_id = v_id;
  END IF;

  INSERT INTO public.publicite_articles (publicite_id, article_code, position)
  SELECT v_id, code, MIN(ordre)
  FROM UNNEST(p_codes) WITH ORDINALITY AS t(code, ordre)
  GROUP BY code;

  RETURN v_id;
END
$function$;

-- Update grants for new signature
REVOKE ALL ON FUNCTION public.enregistrer_publicite(uuid, text, text[], boolean, text)
  FROM public, anon;
GRANT EXECUTE ON FUNCTION public.enregistrer_publicite(uuid, text, text[], boolean, text)
  TO authenticated;
