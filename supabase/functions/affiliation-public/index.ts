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

async function lireCorps(request: Request): Promise<unknown> {
  const reader = request.body?.getReader();
  if (!reader) throw new Error("Corps requis");
  const chunks: Uint8Array[] = [];
  let taille = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    taille += value.length;
    if (taille > 4096) {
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
    return response(400, { error: "Requête invalide." });
  }
  if (!input || !["inscrire", "commission", "lien_public", "boutique"].includes(String(input.action)) ||
      typeof input.jeton !== "string" || !/^[0-9a-f]{64}$/.test(input.jeton) ||
      (input.telephone !== undefined && typeof input.telephone !== "string")) {
    return response(400, { error: "Requête invalide." });
  }
  if (input.action === "inscrire" && typeof input.telephone !== "string") {
    return response(400, { error: "Saisissez un numéro de téléphone." });
  }

  const url = deno.env.get("SUPABASE_URL");
  let key = deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const secretKeys = deno.env.get("SUPABASE_SECRET_KEYS");
  if (secretKeys) {
    try {
      const secrets = object(JSON.parse(secretKeys));
      const selected = secrets?.default ?? secrets?.service_role;
      if (typeof selected === "string" && selected) key = selected;
    } catch {
      return response(500, { error: "Configuration serveur invalide." });
    }
  }
  if (!url || !key) return response(500, { error: "Configuration serveur incomplète." });

  const client = createClient(url, key, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const { data, error } = input.action === "commission"
    ? await client.rpc("dashboard_commission_affiliation", {
      p_jeton: input.jeton,
    })
    : await client.rpc("action_affiliation_public", {
      p_action: input.action,
      p_jeton: input.jeton,
      p_telephone: input.telephone ?? null,
    });
  if (error) {
    if (error.code === "P0002") return response(404, { error: error.message });
    if (error.code === "22023") return response(400, { error: error.message });
    if (error.code === "55000") return response(409, { error: error.message });
    console.error("Échec de la requête d’affiliation", error.code);
    return response(500, { error: "Impossible de charger l’espace affilié." });
  }
  const result = object(data);
  if (!result) return response(500, { error: "Réponse serveur invalide." });
  if (Array.isArray(result.commandes)) {
    result.commandes = await Promise.all(result.commandes.map(async (value) => {
      const commande = object(value);
      if (!commande || !Array.isArray(commande.articles)) return commande;
      commande.articles = await Promise.all(commande.articles.map(async (articleValue) => {
        const article = object(articleValue);
        if (!article || typeof article.photo_chemin !== "string") return article;
        const { data: photo } = await client.storage
          .from("divina-images")
          .createSignedUrl(article.photo_chemin, 3600);
        const { photo_chemin: _, ...sansChemin } = article;
        return { ...sansChemin, photo_url: photo?.signedUrl ?? null };
      }));
      return commande;
    }));
  }
  return response(200, result);
});
