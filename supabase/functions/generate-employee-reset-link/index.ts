// @ts-ignore Deno resolves URL imports at runtime.
import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const jsonResponse = (status: number, body: Record<string, unknown>) =>
  new Response(JSON.stringify(body), {
    status,
    headers: {
      ...corsHeaders,
      "Cache-Control": "no-store",
      "Content-Type": "application/json",
    },
  });

const deno = (globalThis as typeof globalThis & {
  Deno: {
    env: { get(name: string): string | undefined };
    serve(handler: (request: Request) => Response | Promise<Response>): void;
  };
}).Deno;

deno.serve(async (request) => {
  if (request.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }
  if (request.method !== "POST") {
    return jsonResponse(405, { error: "Méthode non autorisée" });
  }

  const authorization = request.headers.get("Authorization");
  if (!authorization?.startsWith("Bearer ")) {
    return jsonResponse(401, { error: "Authentification requise" });
  }

  const supabaseUrl = deno.env.get("SUPABASE_URL");
  const secretKeysJson = deno.env.get("SUPABASE_SECRET_KEYS");
  let serviceRoleKey: string | undefined;
  try {
    serviceRoleKey = secretKeysJson
      ? JSON.parse(secretKeysJson).default
      : undefined;
  } catch (error) {
    console.error("Could not parse Supabase secret keys:", error);
    return jsonResponse(500, { error: "Configuration serveur invalide" });
  }
  if (!supabaseUrl || !serviceRoleKey) {
    console.error("Missing Supabase URL or injected secret API key");
    return jsonResponse(500, { error: "Configuration serveur incomplète" });
  }

  const adminClient = createClient(supabaseUrl, serviceRoleKey, {
    auth: { autoRefreshToken: false, persistSession: false },
  });
  const {
    data: { user: caller },
    error: callerError,
  } = await adminClient.auth.getUser(authorization.slice("Bearer ".length));
  if (callerError || !caller) {
    return jsonResponse(401, { error: "Session invalide" });
  }

  const { data: owner, error: ownerError } = await adminClient
    .from("employes")
    .select("role, actif")
    .eq("auth_user_id", caller.id)
    .maybeSingle();
  if (ownerError) {
    console.error("Could not verify employee role:", ownerError.message);
    return jsonResponse(500, { error: "Vérification du rôle impossible" });
  }
  if (owner?.role !== "PROPRIETAIRE" || owner.actif !== true) {
    return jsonResponse(403, { error: "Action réservée au propriétaire" });
  }

  let body: unknown;
  try {
    body = await request.json();
  } catch {
    return jsonResponse(400, { error: "Corps JSON invalide" });
  }
  if (!body || typeof body !== "object" || Array.isArray(body)) {
    return jsonResponse(400, { error: "Corps JSON invalide" });
  }
  const employeId = (body as Record<string, unknown>).employe_id;
  if (typeof employeId !== "string" || employeId.trim().length === 0) {
    return jsonResponse(400, { error: "Identifiant employé invalide" });
  }

  const { data: employe, error: employeError } = await adminClient
    .from("employes")
    .select("email, auth_user_id, actif")
    .eq("id", employeId.trim())
    .maybeSingle();
  if (employeError) {
    console.error("Could not load employee account:", employeError.message);
    return jsonResponse(500, { error: "Chargement du compte impossible" });
  }
  if (!employe || employe.actif !== true) {
    return jsonResponse(404, { error: "Employé actif introuvable" });
  }
  if (
    typeof employe.email !== "string" ||
    !employe.email.trim() ||
    typeof employe.auth_user_id !== "string" ||
    !employe.auth_user_id
  ) {
    return jsonResponse(409, {
      error: "Cet employé n’a pas encore de compte de connexion actif",
    });
  }

  const { data: recovery, error: recoveryError } =
    await adminClient.auth.admin.generateLink({
      type: "recovery",
      email: employe.email.trim().toLowerCase(),
    });
  if (recoveryError) {
    console.error("Could not generate recovery link:", recoveryError.message);
    return jsonResponse(500, {
      error: "Génération du lien de réinitialisation impossible",
    });
  }
  const actionLink = recovery.properties?.action_link;
  if (typeof actionLink !== "string" || !actionLink) {
    console.error("Supabase returned no recovery action link");
    return jsonResponse(500, {
      error: "Lien de réinitialisation indisponible",
    });
  }

  return jsonResponse(200, { action_link: actionLink });
});
