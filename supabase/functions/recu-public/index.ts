// @ts-ignore Deno resolves URL imports at runtime.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const deno = (globalThis as typeof globalThis & {
  Deno: {
    env: { get(name: string): string | undefined };
    serve(handler: (request: Request) => Response | Promise<Response>): void;
  };
}).Deno;

function response(status: number, body: Record<string, unknown>): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      ...cors,
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow, noarchive",
      "Referrer-Policy": "no-referrer",
    },
  });
}

function object(value: unknown): Record<string, unknown> | null {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown>
    : null;
}

function cheminHistorique(value: unknown, supabaseUrl: string): string | null {
  if (typeof value !== "string" || !value) return null;
  let chemin = value;
  if (value.includes("://")) {
    try {
      const adresse = new URL(value);
      if (adresse.origin !== new URL(supabaseUrl).origin) return null;
      const prefixe = /^\/storage\/v1\/object\/(?:public|sign|authenticated)\/divina-images\//;
      if (!prefixe.test(adresse.pathname)) return null;
      chemin = decodeURIComponent(adresse.pathname.replace(prefixe, ""));
    } catch {
      return null;
    }
  }
  if (chemin.length > 1024 || chemin.startsWith("/") ||
      chemin.includes("..") || chemin.includes("://")) return null;
  return chemin;
}

async function lireCorps(request: Request): Promise<unknown> {
  const reader = request.body?.getReader();
  if (!reader) throw new Error("Corps requis");
  const chunks: Uint8Array[] = [];
  let taille = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    taille += value.length;
    if (taille > 32768) {
      await reader.cancel();
      throw new Error("Corps trop volumineux");
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(taille);
  let position = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, position);
    position += chunk.length;
  }
  return JSON.parse(new TextDecoder().decode(bytes));
}

deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: cors });
  }
  if (request.method !== "POST") {
    return response(405, { error: "Méthode non autorisée." });
  }

  let input: Record<string, unknown> | null;
  try {
    input = object(await lireCorps(request));
  } catch {
    return response(400, { error: "Requête invalide ou trop volumineuse." });
  }
  if (!input || typeof input.jeton !== "string" ||
      !/^(?:[0-9a-f]{64}|[A-Za-z0-9]{8})$/.test(input.jeton)) {
    return response(400, { error: "Lien invalide." });
  }

  const url = deno.env.get("SUPABASE_URL");
  let key = deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const secretKeys = deno.env.get("SUPABASE_SECRET_KEYS");
  if (secretKeys) {
    try {
      const secrets = object(JSON.parse(secretKeys));
      const serviceRoleKey = secrets?.service_role;
      const defaultKey = secrets?.default;
      if (typeof serviceRoleKey === "string" && serviceRoleKey) {
        key = serviceRoleKey;
      } else if (!key && typeof defaultKey === "string" && defaultKey) {
        key = defaultKey;
      }
    } catch {
      console.error("Configuration des clés Supabase invalide");
      return response(500, { error: "Configuration serveur invalide." });
    }
  }
  if (!url || !key) {
    console.error("Configuration Supabase manquante");
    return response(500, { error: "Configuration serveur incomplète." });
  }
  const client = createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  let jetonRecu: string;
  if (/^[0-9a-f]{64}$/.test(input.jeton)) {
    jetonRecu = input.jeton;
  } else {
    const { data, error } = await client.rpc(
      "resoudre_lien_public_court",
      { p_type_lien: "recu", p_code: input.jeton },
    );
    if (error || typeof data !== "string" || !/^[0-9a-f]{64}$/.test(data)) {
      if (error?.code === "P0002") {
        return response(404, { error: "Lien indisponible." });
      }
      console.error(
        "Resolution du lien de recu impossible",
        error?.code,
        error?.message,
      );
      return response(400, { error: "Lien invalide." });
    }
    jetonRecu = data;
  }
  let jetonCommission: string | null = null;
  if (input.jeton_acces_affiliation !== undefined) {
    if (typeof input.jeton_acces_affiliation !== "string" ||
        !/^(?:[0-9a-f]{64}|[A-Za-z0-9]{8})$/.test(input.jeton_acces_affiliation)) {
      return response(400, { error: "Acces affilie invalide." });
    }
    if (/^[0-9a-f]{64}$/.test(input.jeton_acces_affiliation)) {
      jetonCommission = input.jeton_acces_affiliation;
    } else {
      const { data: cibleCommission, error: erreurCommission } = await client.rpc(
        "resoudre_lien_public_court",
        { p_type_lien: "commission", p_code: input.jeton_acces_affiliation },
      );
      if (erreurCommission || typeof cibleCommission !== "string" ||
          !/^[0-9a-f]{64}$/.test(cibleCommission)) {
        return response(404, { error: "Acces affilie indisponible." });
      }
      jetonCommission = cibleCommission;
    }
  }

  if (input.action === "envoyer") {
    if (input.code_affiliation !== undefined &&
        (typeof input.code_affiliation !== "string" ||
          !/^[A-F0-9]{10}$/.test(input.code_affiliation))) {
      return response(400, { error: "Code d’affiliation invalide." });
    }
    if (input.jeton_acces_affiliation !== undefined &&
        (typeof input.jeton_acces_affiliation !== "string" ||
          !/^(?:[0-9a-f]{64}|[A-Za-z0-9]{8})$/.test(input.jeton_acces_affiliation))) {
      return response(400, { error: "Accès affilié invalide." });
    }
    if (input.commission_montant !== undefined &&
        (!Number.isInteger(input.commission_montant) ||
          (input.commission_montant as number) < 0 ||
          (input.commission_montant as number) > 2147483647)) {
      return response(400, { error: "Montant de commission invalide." });
    }
    if (typeof input.cle_soumission !== "string" || !Array.isArray(input.lignes) ||
        (input.client !== undefined && typeof input.client !== "string") ||
        (input.telephone !== undefined && typeof input.telephone !== "string") ||
        (input.note !== undefined && typeof input.note !== "string")) {
      return response(400, { error: "Sélection invalide." });
    }
    const { data, error } = await client.rpc("envoyer_demande_publicitaire_affilie", {
      p_jeton: jetonRecu,
      p_cle_soumission: input.cle_soumission,
      p_lignes: input.lignes,
      p_client: input.client ?? null,
      p_telephone: input.telephone ?? null,
      p_note: input.note ?? null,
      p_code_affiliation: typeof input.code_affiliation === "string"
        ? input.code_affiliation
        : null,
      p_jeton_acces_affiliation: jetonCommission,
      p_commission_montant:
        typeof input.commission_montant === "number"
          ? input.commission_montant
          : 0,
    });
    if (error) {
      if (error.code === "P0002") return response(404, { error: "Lien ou article indisponible." });
      if (error.code === "P0001") return response(429, { error: "Veuillez patienter avant un nouvel envoi." });
      if (error.code === "22023" || error.code === "22P02") {
        return response(400, { error: "Sélection invalide." });
      }
      if (error.code === "55000" || error.code === "22003") {
        return response(409, { error: error.message });
      }
      console.error("Échec d'enregistrement de la demande", error.code);
      return response(500, { error: "Impossible de transmettre la sélection." });
    }
    const result = object(data);
    if (!result) return response(500, { error: "Réponse serveur invalide." });
    return response(200, result);
  }

  if (input.action !== "consulter" || !Number.isInteger(input.page) ||
      typeof input.page !== "number" || input.page < 0 || input.page > 500) {
    return response(400, { error: "Requête invalide." });
  }
  const { data, error } = await client.rpc("get_donnees_recu_public", {
    p_jeton: jetonRecu,
    p_page: input.page,
  });
  if (error) {
    if (error.code === "P0002") return response(404, { error: "Lien indisponible." });
    if (error.code === "P0001") return response(429, { error: "Veuillez patienter avant de réessayer." });
    console.error("Échec de lecture du reçu", error.code);
    return response(500, { error: "Impossible de charger le reçu." });
  }
  const result = object(data);
  const recu = object(result?.recu);
  if (!result || !recu || !Array.isArray(recu.lignes) || !Array.isArray(result.articles)) {
    return response(500, { error: "Données du reçu invalides." });
  }

  const lignes = recu.lignes.map(object);
  const articles = result.articles.map(object);
  if (lignes.some((ligne) => !ligne) || articles.some((article) => !article) ||
      articles.some((article) => article?.photos != null && !Array.isArray(article.photos))) {
    return response(500, { error: "Données des articles invalides." });
  }
  const articleIds = articles.map((article) => String(article!.id));
  const codesParArticle = new Map<string, string>();
  if (articleIds.length) {
    const { data: codes, error: codesError } = await client
      .from("articles")
      .select("id, code")
      .in("id", articleIds);
    if (codesError || !codes) {
      console.error("Échec de lecture des codes-barres publics");
      return response(500, { error: "Impossible de préparer les photos." });
    }
    for (const row of codes as Record<string, unknown>[]) {
      if (typeof row.id === "string" && typeof row.code === "string" && row.code) {
        codesParArticle.set(row.id, row.code);
      }
    }
  }
  for (const article of articles) {
    article!.code_barres = codesParArticle.get(String(article!.id));
  }
  const photos = articles.flatMap((article) =>
    (Array.isArray(article!.photos) ? article!.photos as unknown[] : []).map(object)
  );
  if (photos.some((photo) => !photo)) {
    return response(500, { error: "Données des photos invalides." });
  }
  const chemins = new Set<string>();
  const cheminsHistoriques = new Set<string>();
  let photosHistoriquesIndisponibles = 0;
  for (const ligne of lignes) {
    const valeur = ligne!.image_produit_url;
    const chemin = cheminHistorique(valeur, url);
    if (valeur && !chemin) photosHistoriquesIndisponibles++;
    ligne!.image_produit_url = chemin;
  }
  for (const chemin of [
    ...lignes.map((ligne) => ligne!.image_produit_url),
    ...photos.map((photo) => photo!.chemin),
  ]) {
    if (chemin === null || chemin === undefined || chemin === "") continue;
    if (typeof chemin !== "string" || chemin.length > 1024 ||
        chemin.startsWith("/") || chemin.includes("..") || chemin.includes("://")) {
      return response(409, { error: "Une photo du reçu ne peut pas être affichée." });
    }
    chemins.add(chemin);
  }
  for (const ligne of lignes) {
    if (typeof ligne!.image_produit_url === "string" && ligne!.image_produit_url) {
      cheminsHistoriques.add(ligne!.image_produit_url);
    }
  }
  if (chemins.size > 1000) {
    return response(409, { error: "Trop de photos à afficher sur cette page." });
  }

  const urls = new Map<string, string>();
  if (chemins.size > 0) {
    const cheminsDemandes = [...chemins];
    const { data: signed, error: signedError } = await client.storage
      .from("divina-images").createSignedUrls(cheminsDemandes, 300);
    if (signedError || !signed || signed.length !== cheminsDemandes.length) {
      console.warn("Certaines photos publiques ne peuvent pas être signées");
    }
    for (let i = 0; i < cheminsDemandes.length; i++) {
      const item = signed?.[i];
      const chemin = cheminsDemandes[i];
      if (!item?.signedUrl || item.error) {
        if (cheminsHistoriques.has(chemin)) photosHistoriquesIndisponibles++;
      } else {
        urls.set(chemin, item.signedUrl);
      }
    }
  }

  if (photosHistoriquesIndisponibles) {
    console.warn("Certaines photos historiques du reçu sont indisponibles");
  }
  recu.photos_historiques_indisponibles = photosHistoriquesIndisponibles;
  for (const ligne of lignes) {
    const chemin = ligne!.image_produit_url;
    ligne!.image_produit_url = typeof chemin === "string" && chemin
      ? urls.get(chemin) ?? null
      : null;
  }
  for (const photo of photos) {
    const chemin = photo!.chemin;
    photo!.url = typeof chemin === "string" && chemin ? urls.get(chemin) : null;
    delete photo!.chemin;
  }
  return response(200, result);
});
