type PhotoSignee = {
  path?: string | null;
  signedUrl?: string | null;
  error?: unknown;
};

/** Une photo absente ne doit pas empêcher l'ouverture des autres articles. */
export function collecterPhotosSignees(
  chemins: readonly string[],
  resultats: readonly PhotoSignee[],
): Map<string, string> {
  const autorises = new Set(chemins);
  const urls = new Map<string, string>();
  for (let index = 0; index < resultats.length; index++) {
    const resultat = resultats[index];
    const chemin = resultat.path ?? chemins[index];
    if (chemin && autorises.has(chemin) &&
        typeof resultat.signedUrl === "string" && resultat.signedUrl && !resultat.error) {
      urls.set(chemin, resultat.signedUrl);
    }
  }
  return urls;
}
