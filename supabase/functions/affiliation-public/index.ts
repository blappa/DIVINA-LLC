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
      typeof input.jeton !== "string" ||
      !/^(?:[0-9a-f]{64}|[A-Za-z0-9]{8})$/.test(input.jeton) ||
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
  const typeLien = input.action === "inscrire"
    ? "affiliation"
    : input.action === "commission" || input.action === "lien_public"
    ? "commission"
    : "boutique-affilie";
  const { data: jetonInterne, error: erreurResolution } = await client.rpc(
    "resoudre_lien_public_court",
    { p_type_lien: typeLien, p_code: input.jeton },
  );
  if (erreurResolution || typeof jetonInterne !== "string" ||
      !/^[0-9a-f]{64}$/.test(jetonInterne)) {
    if (erreurResolution?.code === "P0002") {
      return response(404, { error: "Lien ou espace affilie indisponible." });
    }
    console.error("Resolution du lien affilie impossible", erreurResolution?.code);
    return response(400, { error: "Lien invalide." });
  }
  const { data, error } = input.action === "commission"
    ? await client.rpc("dashboard_commission_affiliation", {
      p_jeton: jetonInterne,
    })
    : await client.rpc("action_affiliation_public", {
      p_action: input.action,
      p_jeton: jetonInterne,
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
  if (input.action === "inscrire") {
    for (const [field, type] of [
      ["jeton_acces", "commission"],
      ["jeton_public", "recu"],
    ] as const) {
      const target = result[field];
      if (typeof target !== "string") continue;
      const { data: code, error: codeError } = await client.rpc(
        "creer_lien_public_court",
        { p_type_lien: type, p_cible: target },
      );
      if (codeError || typeof code !== "string") {
        console.error("Short affiliate link creation failed", codeError?.code);
        return response(500, { error: "Impossible de preparer l'acces affilie." });
      }
      result[field] = code;
    }
  } else if (input.action === "lien_public" && typeof result.jeton === "string") {
    const { data: code, error: codeError } = await client.rpc(
      "creer_lien_public_court",
      { p_type_lien: "boutique-affilie", p_cible: result.jeton },
    );
    if (codeError || typeof code !== "string") {
      console.error("Affiliate shop link creation failed", codeError?.code);
      return response(500, { error: "Impossible de preparer le lien boutique." });
    }
    result.jeton = code;
  } else if (input.action === "boutique" && typeof result.jeton_public === "string") {
    const { data: code, error: codeError } = await client.rpc(
      "creer_lien_public_court",
      { p_type_lien: "recu", p_cible: result.jeton_public },
    );
    if (codeError || typeof code !== "string") {
      console.error("Affiliate receipt link creation failed", codeError?.code);
      return response(500, { error: "Impossible de preparer la boutique." });
    }
    result.jeton_public = code;
  }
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
