// @ts-ignore Deno resolves URL imports at runtime.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2.49.1";
import { canalPresenceCatalogue } from "./presence.ts";
import { collecterPhotosSignees } from "./photos.ts";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const PUBLIC_ID = /^[A-Za-z0-9]{8}$/;
const CODE = /^\d{4}$/;
const MAX_PHOTO_BYTES = 4 * 1024 * 1024;

const deno = (globalThis as typeof globalThis & {
  Deno: {
    env: { get(name: string): string | undefined };
    serve(handler: (request: Request) => Response | Promise<Response>): void;
  };
}).Deno;

function json(status: number, body: Record<string, unknown>): Response {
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

async function readJson(request: Request): Promise<Record<string, unknown> | null> {
  const reader = request.body?.getReader();
  if (!reader) return null;
  const chunks: Uint8Array[] = [];
  let size = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    size += value.length;
    if (size > 6_000_000) {
      await reader.cancel();
      return null;
    }
    chunks.push(value);
  }
  const bytes = new Uint8Array(size);
  let offset = 0;
  for (const chunk of chunks) {
    bytes.set(chunk, offset);
    offset += chunk.length;
  }
  try {
    return object(JSON.parse(new TextDecoder().decode(bytes)));
  } catch {
    return null;
  }
}

function hex(bytes: Uint8Array): string {
  return [...bytes].map((byte) => byte.toString(16).padStart(2, "0")).join("");
}

async function hashCode(code: string): Promise<string> {
  return hex(new Uint8Array(await crypto.subtle.digest(
    "SHA-256",
    new TextEncoder().encode(code),
  )));
}

function equalHex(left: string, right: string): boolean {
  if (left.length !== right.length) return false;
  let difference = 0;
  for (let index = 0; index < left.length; index++) {
    difference |= left.charCodeAt(index) ^ right.charCodeAt(index);
  }
  return difference === 0;
}

function safePath(value: unknown, supabaseUrl: string): string | null {
  if (typeof value !== "string" || !value || value.length > 1024) return null;
  let path = value;
  if (value.includes("://")) {
    try {
      const url = new URL(value);
      const prefix = /^\/storage\/v1\/object\/(?:public|sign|authenticated)\/divina-images\//;
      if (url.origin !== new URL(supabaseUrl).origin || !prefix.test(url.pathname)) {
        return null;
      }
      path = decodeURIComponent(url.pathname.replace(prefix, ""));
    } catch {
      return null;
    }
  }
  if (path.startsWith("/") || path.includes("..") || path.includes("://")) return null;
  return path;
}

async function chargerArticles(client: ReturnType<typeof createClient>, partageId: string) {
  const articles: Record<string, unknown>[] = [];
  for (let start = 0; start <= 5000; start += 500) {
    const { data, error } = await client
      .from("articles")
      .select("id, code, nom, prix_vente, image_url, photos_articles(id, chemin, created_at, ordre_affichage)")
      .eq("actif", true)
      .order("nom", { ascending: true })
      .range(start, start + 499);
    if (error) throw error;
    const rows = (data ?? []) as Record<string, unknown>[];
    articles.push(...rows);
    if (rows.length < 500) break;
    if (start === 5000) throw new Error("Le catalogue dépasse la limite de partage.");
  }

  const photos = articles.flatMap((article) => {
    const rows = Array.isArray(article.photos_articles)
      ? article.photos_articles as Record<string, unknown>[]
      : [];
    return rows.map((photo) => ({
      article_id: String(article.id),
      id: String(photo.id),
      chemin: photo.chemin,
      ordre_affichage: photo.ordre_affichage,
    }));
  });
  const chemins = [...new Set(photos
    .map((photo) => safePath(photo.chemin, deno.env.get("SUPABASE_URL") ?? ""))
    .filter((path): path is string => path !== null))];
  const signedUrls = new Map<string, string>();
  for (let start = 0; start < chemins.length; start += 100) {
    const lot = chemins.slice(start, start + 100) as string[];
    if (!lot.length) continue;
    const { data, error } = await client.storage.from("divina-images").createSignedUrls(lot, 48 * 60 * 60);
    if (error || !data || data.length !== lot.length) throw new Error("Signature des photos impossible.");
    for (const [path, url] of collecterPhotosSignees(lot, data)) signedUrls.set(path, url);
  }

  const { data: changes, error: changeError } = await client
    .from("catalogue_editeur_modifications")
    .select("article_id, champ")
    .eq("partage_id", partageId);
  if (changeError) throw changeError;
  const fields = new Map<string, Set<string>>();
  for (const change of (changes ?? []) as Record<string, unknown>[]) {
    const id = String(change.article_id);
    const set = fields.get(id) ?? new Set<string>();
    set.add(String(change.champ));
    fields.set(id, set);
  }

  return articles.map((article) => {
    const id = String(article.id);
    return {
      id,
      code_barres: article.code,
      nom: article.nom,
      prix_vente: article.prix_vente,
      photos: photos
        .filter((photo) => photo.article_id === id &&
          signedUrls.has(safePath(photo.chemin, deno.env.get("SUPABASE_URL") ?? "") ?? ""))
        .sort((left, right) => Number(left.ordre_affichage) - Number(right.ordre_affichage))
        .map((photo) => ({
          id: photo.id,
          url: signedUrls.get(safePath(photo.chemin, deno.env.get("SUPABASE_URL") ?? "") ?? "") ?? null,
          principale: photo.chemin === article.image_url,
        })),
      champs_modifies: [...(fields.get(id) ?? new Set<string>())],
    };
  });
}

deno.serve(async (request) => {
  if (request.method === "OPTIONS") return new Response(null, { status: 204, headers: cors });
  if (request.method !== "POST") return json(405, { error: "Méthode non autorisée." });
  const input = await readJson(request);
  if (!input || typeof input.action !== "string") return json(400, { error: "Requête invalide." });

  const url = deno.env.get("SUPABASE_URL");
  const anonKey = deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !anonKey || !serviceKey) return json(500, { error: "Configuration serveur incomplète." });
  const client = createClient(url, serviceKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });

  if (input.action === "creer_lien") {
    const authorization = request.headers.get("Authorization") ?? "";
    const match = authorization.match(/^Bearer\s+(.+)$/i);
    if (!match) return json(401, { error: "Connectez-vous avec un profil propriétaire." });
    const auth = createClient(url, anonKey, {
      auth: { autoRefreshToken: false, persistSession: false },
    });
    const { data: session, error: authError } = await auth.auth.getUser(match[1]);
    if (authError || !session.user) return json(401, { error: "Session propriétaire invalide." });
    const { data: owner, error: ownerError } = await client
      .from("employes")
      .select("id, role, actif")
      .eq("auth_user_id", session.user.id)
      .maybeSingle();
    if (ownerError || !owner || owner.role !== "PROPRIETAIRE" || owner.actif !== true) {
      return json(403, { error: "Seul un propriétaire actif peut partager le catalogue." });
    }
    const random = crypto.getRandomValues(new Uint32Array(1))[0];
    const code = String(1000 + (random % 9000));
    const { data: row, error: revokeError } = await client
      .from("catalogue_liens_editeurs")
      .update({ revoked_at: new Date().toISOString() })
      .eq("proprietaire_id", owner.id)
      .is("revoked_at", null)
      .select("id");
    if (revokeError) return json(500, { error: "Impossible de préparer le nouveau lien." });
    void row;
    const { data: created, error: createError } = await client
      .from("catalogue_liens_editeurs")
      .insert({
        proprietaire_id: owner.id,
        created_by: owner.id,
        code_hash: await hashCode(code),
      })
      .select("id")
      .single();
    if (createError || !created) return json(500, { error: "Impossible de créer le lien public." });
    const { data: partageCourt, error: erreurLienCourt } = await client.rpc(
      "creer_lien_public_court",
      { p_type_lien: "catalogue-edit", p_cible: created.id },
    );
    if (erreurLienCourt || typeof partageCourt !== "string") {
      await client.from("catalogue_liens_editeurs")
        .update({ revoked_at: new Date().toISOString() })
        .eq("id", created.id);
      console.error("Short catalogue link creation failed", erreurLienCourt?.code);
      return json(500, { error: "Impossible de creer le lien public." });
    }
    return json(200, { partage_id: partageCourt, code });
  }

  let partageId = input.partage_id;
  const code = input.code;
  if (typeof partageId !== "string" ||
      (!UUID.test(partageId) && !PUBLIC_ID.test(partageId)) ||
      typeof code !== "string" || !CODE.test(code)) {
    return json(400, { error: "Lien ou code invalide." });
  }
  if (PUBLIC_ID.test(partageId)) {
    const { data: resolved, error: resolveError } = await client.rpc(
      "resoudre_lien_public_court",
      { p_type_lien: "catalogue-edit", p_code: partageId },
    );
    if (resolveError || typeof resolved !== "string" || !UUID.test(resolved)) {
      return json(404, { error: "Lien public invalide." });
    }
    partageId = resolved;
  }
  const codeHash = await hashCode(code);
  const { data: partage, error: partageError } = await client
    .from("catalogue_liens_editeurs")
    .select("id, proprietaire_id, code_hash, expires_at, bloque_jusqua")
    .eq("id", partageId)
    .is("revoked_at", null)
    .maybeSingle();
  if (partageError || !partage ||
      new Date(String(partage.expires_at)).getTime() <= Date.now()) {
    return json(404, { error: "Ce lien ou ce code n’est plus valide." });
  }
  if (partage.bloque_jusqua && new Date(String(partage.bloque_jusqua)).getTime() > Date.now()) {
    return json(429, { error: "Trop d’essais. Réessayez dans 15 minutes." });
  }
  if (!equalHex(String(partage.code_hash), codeHash)) {
    const { data: bloqueJusqua, error: erreurTentative } = await client.rpc(
      "catalogue_public_compter_echec",
      { p_partage_id: partageId },
    );
    if (erreurTentative) console.error("Comptage d’essai de code impossible");
    if (bloqueJusqua) return json(429, { error: "Trop d’essais. Réessayez dans 15 minutes." });
    return json(404, { error: "Ce lien ou ce code n’est plus valide." });
  }
  await client.from("catalogue_liens_editeurs")
    .update({ tentatives_echec: 0, bloque_jusqua: null })
    .eq("id", partageId);
  const { data: owner, error: ownerError } = await client
    .from("employes")
    .select("id")
    .eq("id", partage.proprietaire_id)
    .eq("role", "PROPRIETAIRE")
    .eq("actif", true)
    .maybeSingle();
  if (ownerError || !owner) return json(404, { error: "Ce catalogue n’est plus disponible." });

  const prolonger = async () => {
    const expireLe = new Date(Date.now() + 24 * 60 * 60 * 1000).toISOString();
    const { error } = await client
      .from("catalogue_liens_editeurs")
      .update({ expires_at: expireLe })
      .eq("id", partageId)
      .is("revoked_at", null);
    if (error) throw error;
    return expireLe;
  };
  const marquer = async (articleId: string, champ: "NOM" | "PRIX_VENTE" | "PHOTOS") => {
    const { error } = await client.from("catalogue_editeur_modifications").upsert({
      partage_id: partageId,
      article_id: articleId,
      champ,
      updated_at: new Date().toISOString(),
    }, { onConflict: "partage_id,article_id,champ" });
    if (error) throw error;
  };

  let expireLe: string;
  try {
    expireLe = await prolonger();
  } catch {
    return json(500, { error: "Impossible de prolonger l’accès au catalogue." });
  }

  try {
    if (input.action === "charger") {
      return json(200, {
        articles: await chargerArticles(client, partageId),
        expire_le: expireLe,
        presence_canal: await canalPresenceCatalogue(partageId, serviceKey),
      });
    }
    if (typeof input.article_id !== "string" || !UUID.test(input.article_id)) {
      return json(400, { error: "Article invalide." });
    }
    const { data: article, error: articleError } = await client
      .from("articles")
      .select("id, nom, prix_vente, image_url")
      .eq("id", input.article_id)
      .eq("actif", true)
      .maybeSingle();
    if (articleError || !article) return json(404, { error: "Article indisponible." });

    if (input.action === "definir_photo_principale") {
      if (typeof input.photo_id !== "string" || !UUID.test(input.photo_id)) {
        return json(400, { error: "Photo invalide." });
      }
      const { data: photo, error: photoError } = await client
        .from("photos_articles")
        .select("chemin")
        .eq("id", input.photo_id)
        .eq("article_id", article.id)
        .maybeSingle();
      if (photoError) throw photoError;
      if (!photo) return json(404, { error: "Photo indisponible." });
      if (photo.chemin === article.image_url) {
        return json(200, { modifie: false, expire_le: expireLe });
      }
      const { error } = await client
        .from("articles")
        .update({ image_url: photo.chemin })
        .eq("id", article.id);
      if (error) throw error;
      await marquer(String(article.id), "PHOTOS");
      return json(200, {
        modifie: true,
        champ: "PHOTOS",
        expire_le: expireLe,
      });
    }

    if (input.action === "reordonner_photos") {
      if (!Array.isArray(input.photo_ids) || input.photo_ids.length > 200 ||
          input.photo_ids.some((id) => typeof id !== "string" || !UUID.test(id)) ||
          new Set(input.photo_ids).size !== input.photo_ids.length) {
        return json(400, { error: "Ordre des photos invalide." });
      }
      const { error } = await client.rpc("catalogue_public_reordonner_photos", {
        p_partage_id: partageId,
        p_code_hash: codeHash,
        p_article_id: article.id,
        p_photo_ids: input.photo_ids,
      });
      if (error) {
        if (error.code === "22023") return json(409, { error: "La galerie a changé. Rechargez-la avant de la réordonner." });
        if (error.code === "P0002") return json(404, { error: "Photo ou lien indisponible." });
        throw error;
      }
      await marquer(String(article.id), "PHOTOS");
      return json(200, { modifie: true, champ: "PHOTOS", expire_le: expireLe });
    }

    if (input.action === "modifier_nom") {
      if (typeof input.nom !== "string" || !input.nom.trim() || input.nom.trim().length > 200) {
        return json(400, { error: "Le nom doit contenir entre 1 et 200 caractères." });
      }
      const nom = input.nom.trim();
      if (nom === article.nom) return json(200, { modifie: false, expire_le: expireLe });
      const { error } = await client.from("articles").update({ nom }).eq("id", article.id);
      if (error) throw error;
      await marquer(String(article.id), "NOM");
      return json(200, { modifie: true, champ: "NOM", expire_le: expireLe });
    }
    if (input.action === "modifier_prix") {
      const prix = input.prix_vente;
      if (typeof prix !== "number" || !Number.isSafeInteger(prix) || prix < 0 || prix > 2_000_000_000) {
        return json(400, { error: "Le prix de vente doit être un montant valide." });
      }
      if (prix === article.prix_vente) return json(200, { modifie: false, expire_le: expireLe });
      const { error } = await client.from("articles").update({ prix_vente: prix }).eq("id", article.id);
      if (error) throw error;
      await marquer(String(article.id), "PRIX_VENTE");
      return json(200, { modifie: true, champ: "PRIX_VENTE", expire_le: expireLe });
    }
    if (input.action === "ajouter_photo") {
      const contentType: "image/jpeg" | "image/png" | "image/webp" | null =
        input.type_contenu === "image/jpeg" ? "image/jpeg" :
        input.type_contenu === "image/png" ? "image/png" :
        input.type_contenu === "image/webp" ? "image/webp" : null;
      const ext = contentType === "image/jpeg" ? "jpg" :
        contentType === "image/png" ? "png" :
        contentType === "image/webp" ? "webp" : null;
      const encoded = input.contenu_base64;
      if (!ext || contentType === null || typeof encoded !== "string" || encoded.length > Math.ceil(MAX_PHOTO_BYTES * 4 / 3) + 8 ||
          !/^[A-Za-z0-9+/]*={0,2}$/.test(encoded)) {
        return json(400, { error: "Choisissez une image JPEG, PNG ou WebP de moins de 4 Mo." });
      }
      const binary = atob(encoded);
      if (!binary.length || binary.length > MAX_PHOTO_BYTES) {
        return json(400, { error: "Choisissez une image de moins de 4 Mo." });
      }
      const bytes = Uint8Array.from(binary, (character) => character.charCodeAt(0));
      const path = `articles/galerie/${crypto.randomUUID()}.${ext}`;
      const { error: uploadError } = await client.storage.from("divina-images").upload(path, bytes, {
        contentType,
        upsert: false,
      });
      if (uploadError) throw uploadError;
      const { data: dernierePhoto, error: ordreError } = await client
        .from("photos_articles")
        .select("ordre_affichage")
        .eq("article_id", article.id)
        .order("ordre_affichage", { ascending: false })
        .limit(1)
        .maybeSingle();
      if (ordreError) {
        await client.storage.from("divina-images").remove([path]);
        throw ordreError;
      }
      const { error: photoError } = await client.from("photos_articles").insert({
        article_id: article.id,
        chemin: path,
        ordre_affichage: (Number(dernierePhoto?.ordre_affichage) || 0) + (dernierePhoto ? 1 : 0),
      });
      if (photoError) {
        await client.storage.from("divina-images").remove([path]);
        throw photoError;
      }
      if (!article.image_url) {
        const { error } = await client.from("articles").update({ image_url: path }).eq("id", article.id);
        if (error) throw error;
      }
      await marquer(String(article.id), "PHOTOS");
      return json(200, { modifie: true, champ: "PHOTOS", expire_le: expireLe });
    }
    if (input.action === "retirer_photo") {
      if (typeof input.photo_id !== "string" || !UUID.test(input.photo_id)) {
        return json(400, { error: "Photo invalide." });
      }
      const { data, error } = await client.rpc("catalogue_public_retirer_photo", {
        p_partage_id: partageId,
        p_code_hash: codeHash,
        p_article_id: article.id,
        p_photo_id: input.photo_id,
      });
      if (error) {
        if (error.code === "22023") return json(409, { error: "L’article doit conserver au moins une photo." });
        if (error.code === "P0002") return json(404, { error: "Photo ou lien indisponible." });
        throw error;
      }
      const result = Array.isArray(data) ? data[0] as Record<string, unknown> | undefined : undefined;
      const path = result?.chemin_supprime;
      if (typeof path === "string") {
        const { error: storageError } = await client.storage.from("divina-images").remove([path]);
        if (storageError) console.error("Suppression du fichier photo à reprendre");
      }
      await marquer(String(article.id), "PHOTOS");
      return json(200, { modifie: true, champ: "PHOTOS", expire_le: expireLe });
    }
    return json(400, { error: "Action de catalogue inconnue." });
  } catch (error) {
    console.error("Échec de l’édition publique du catalogue", input.action, error instanceof Error ? error.name : "erreur");
    return json(500, { error: input.action === "charger"
      ? "Impossible d’ouvrir le catalogue pour le moment. Réessayez."
      : "Impossible d’enregistrer cette modification. Réessayez." });
  }
});
