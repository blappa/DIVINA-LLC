-- ============================================================================
-- Migration: Corriger la fonction get_ca_par_periode
-- Date: 2026-12-05
-- Description: Remplacer le check auth.users par public.current_employe_role()
-- ============================================================================

CREATE OR REPLACE FUNCTION public.get_ca_par_periode(
  p_type text,
  p_debut date DEFAULT NULL,
  p_fin date DEFAULT NULL
)
RETURNS TABLE (
  periode text,
  date_debut date,
  date_fin date,
  chiffre_affaires bigint
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_debut_calc date;
  v_fin_calc date;
BEGIN
  IF public.current_employe_role() IS DISTINCT FROM 'PROPRIETAIRE' THEN
    RAISE EXCEPTION 'Seul le propriétaire peut voir les statistiques';
  END IF;

  IF p_type = 'SEMAINE' THEN
    v_debut_calc := COALESCE(p_debut, (NOW()::date - ((NOW()::date)::integer % 7)));
    v_fin_calc := COALESCE(p_fin, v_debut_calc + 6);
    
    RETURN QUERY
    WITH jours AS (
      SELECT (v_debut_calc + i)::date AS jour
      FROM generate_series(0, (v_fin_calc - v_debut_calc)::integer) i
    )
    SELECT 
      to_char(jour, 'Dy DD/MM')::text,
      jour::date,
      jour::date,
      COALESCE(SUM((cj.total)::bigint), 0)
    FROM jours j
    LEFT JOIN commandes_vente cj ON DATE(cj.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'Africa/Kinshasa') = j.jour
      AND cj.validee = TRUE
      AND cj.is_delivery_fee = FALSE
    GROUP BY jour
    ORDER BY jour;

  ELSIF p_type = 'MOIS' THEN
    v_debut_calc := COALESCE(p_debut, DATE_TRUNC('month', NOW()::date)::date);
    v_fin_calc := COALESCE(p_fin, (DATE_TRUNC('month', NOW()::date) + INTERVAL '1 month' - INTERVAL '1 day')::date);
    
    RETURN QUERY
    WITH jours AS (
      SELECT (v_debut_calc + i)::date AS jour
      FROM generate_series(0, (v_fin_calc - v_debut_calc)::integer) i
    )
    SELECT 
      to_char(jour, 'DD/MM')::text,
      jour::date,
      jour::date,
      COALESCE(SUM((cj.total)::bigint), 0)
    FROM jours j
    LEFT JOIN commandes_vente cj ON DATE(cj.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'Africa/Kinshasa') = j.jour
      AND cj.validee = TRUE
      AND cj.is_delivery_fee = FALSE
    GROUP BY jour
    ORDER BY jour;

  ELSIF p_type = 'PERIODE' AND p_debut IS NOT NULL AND p_fin IS NOT NULL THEN
    RETURN QUERY
    SELECT 
      CONCAT(to_char(p_debut, 'DD/MM'), ' - ', to_char(p_fin, 'DD/MM'))::text,
      p_debut::date,
      p_fin::date,
      COALESCE(SUM((cj.total)::bigint), 0)
    FROM commandes_vente cj
    WHERE DATE(cj.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'Africa/Kinshasa') >= p_debut
      AND DATE(cj.created_at AT TIME ZONE 'UTC' AT TIME ZONE 'Africa/Kinshasa') <= p_fin
      AND cj.validee = TRUE
      AND cj.is_delivery_fee = FALSE;
  END IF;
END;
$$;
