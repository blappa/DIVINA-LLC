-- Add optional client_name field to publicites table
ALTER TABLE publicites
ADD COLUMN IF NOT EXISTS nom_client TEXT DEFAULT NULL;

COMMENT ON COLUMN publicites.nom_client IS 'Optional target client name for this advertisement';
