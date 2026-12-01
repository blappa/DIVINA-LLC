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
    headers: { ...corsHeaders, "Content-Type": "application/json" },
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

  let input: Record<string, unknown>;
  try {
    const body: unknown = await request.json();
    if (!body || typeof body !== "object" || Array.isArray(body)) {
      return jsonResponse(400, { error: "Corps JSON invalide" });
    }
    input = body as Record<string, unknown>;
  } catch {
    return jsonResponse(400, { error: "Corps JSON invalide" });
  }

  const prenom = typeof input.prenom === "string" ? input.prenom.trim() : "";
  const nom =
    typeof input.nom === "string" ? input.nom.trim() : "";
  const employeeId =
    typeof input.employe_id === "string" ? input.employe_id.trim() : "";
  const email =
    typeof input.email === "string" ? input.email.trim().toLowerCase() : "";
  const role = typeof input.role === "string" ? input.role.trim() : "";
  const dateEntree =
    typeof input.date_entree === "string" ? input.date_entree : "";

  if (!prenom || !nom || !email) {
    return jsonResponse(400, {
      error: "Prénom, nom et e-mail sont requis",
    });
  }
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) {
    return jsonResponse(400, { error: "Adresse e-mail invalide" });
  }
  if (!["VENDEUR", "GESTIONNAIRE", "PROPRIETAIRE", "LIVREUR"].includes(role)) {
    return jsonResponse(400, { error: "Rôle invalide" });
  }

  const { data: duplicateEmail, error: emailCheckError } = await adminClient
    .from("employes")
    .select("id")
    .ilike("email", email)
    .maybeSingle();
  if (emailCheckError) {
    console.error("Could not check employee email:", emailCheckError.message);
    return jsonResponse(500, { error: "Vérification de l’e-mail impossible" });
  }
  if (duplicateEmail) {
    return jsonResponse(409, { error: "Cette adresse e-mail est déjà utilisée" });
  }

  const employeeLookup = adminClient
    .from("employes")
    .select("id, auth_user_id");
  const { data: existingEmployee, error: identifierCheckError } = employeeId
    ? await employeeLookup.eq("id", employeeId).maybeSingle()
    : await employeeLookup.eq("nom", nom).maybeSingle();
  if (identifierCheckError) {
    console.error(
      "Could not check employee name:",
      identifierCheckError.message,
    );
    return jsonResponse(500, {
      error: "Vérification du nom impossible",
    });
  }
  if (employeeId && !existingEmployee) {
    return jsonResponse(404, { error: "Employé introuvable" });
  }
  if (employeeId) {
    const { data: duplicateIdentifier, error: duplicateIdentifierError } =
      await adminClient
        .from("employes")
        .select("id")
        .eq("nom", nom)
        .neq("id", employeeId)
        .maybeSingle();
    if (duplicateIdentifierError) {
      console.error(
        "Could not check employee name:",
        duplicateIdentifierError.message,
      );
      return jsonResponse(500, {
        error: "Vérification du nom impossible",
      });
    }
    if (duplicateIdentifier) {
      return jsonResponse(409, { error: "Ce nom est déjà utilisé" });
    }
  }
  if (existingEmployee?.auth_user_id) {
    return jsonResponse(409, { error: "Ce nom est déjà associé à un compte" });
  }

  const { data: invite, error: inviteError } =
    await adminClient.auth.admin.inviteUserByEmail(email, {
      data: { prenom, nom, role, password_set: false },
    });
  if (inviteError || !invite.user) {
    console.error("Could not invite employee:", inviteError?.message);
    return jsonResponse(400, {
      error: inviteError?.message ?? "Invitation impossible",
    });
  }

  const profileResult = existingEmployee
    ? await adminClient
        .from("employes")
        .update({
          auth_user_id: invite.user.id,
          email,
          prenom,
          nom,
          role,
          actif: true,
        })
        .eq("id", existingEmployee.id)
        .select("id, prenom, nom, role, actif, date_entree, email")
        .single()
    : await adminClient.from("employes").insert({
        auth_user_id: invite.user.id,
        email,
        prenom,
        nom,
        role,
        actif: true,
        date_entree: dateEntree || new Date().toISOString().slice(0, 10),
        code: null,
      })
        .select("id, prenom, nom, role, actif, date_entree, email")
        .single();
  const { data: employee, error: insertError } = profileResult;

  if (insertError) {
    const { error: rollbackError } =
      await adminClient.auth.admin.deleteUser(invite.user.id);
    if (rollbackError) {
      console.error("Could not remove orphaned invited user:", rollbackError.message);
    }
    console.error("Could not create employee profile:", insertError.message);
    return jsonResponse(500, { error: "Création du profil employé impossible" });
  }

  return jsonResponse(201, { employee });
});
