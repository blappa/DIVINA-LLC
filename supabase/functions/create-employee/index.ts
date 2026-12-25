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
      "Content-Type": "application/json",
      "Cache-Control": "no-store",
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
    if (secretKeysJson) {
      const secretKeys: unknown = JSON.parse(secretKeysJson);
      if (secretKeys && typeof secretKeys === "object") {
        const keys = secretKeys as Record<string, unknown>;
        const defaultKey = keys.default ?? keys.service_role;
        if (typeof defaultKey === "string") serviceRoleKey = defaultKey;
      }
    }
  } catch (error) {
    console.error("Could not parse Supabase secret keys:", error);
    return jsonResponse(500, { error: "Configuration serveur invalide" });
  }
  serviceRoleKey ??= deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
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

  const { data: administrator, error: administratorError } = await adminClient
    .from("employes")
    .select("id, role, actif, groupe_id")
    .eq("auth_user_id", caller.id)
    .maybeSingle();
  if (administratorError) {
    console.error(
      "Could not verify employee role:",
      administratorError.message,
    );
    return jsonResponse(500, { error: "Vérification du rôle impossible" });
  }
  if (
    administrator?.role !== "ADMINISTRATEUR" || administrator.actif !== true
  ) {
    return jsonResponse(403, {
      error: "Action réservée à l’administrateur actif",
    });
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
  const nom = typeof input.nom === "string" ? input.nom.trim() : "";
  const employeeId = typeof input.employe_id === "string"
    ? input.employe_id.trim()
    : "";
  const email = typeof input.email === "string"
    ? input.email.trim().toLowerCase()
    : "";
  const role = typeof input.role === "string" ? input.role.trim() : "";
  const dateEntree = typeof input.date_entree === "string"
    ? input.date_entree
    : "";
  const groupeId = typeof input.groupe_id === "string"
    ? input.groupe_id.trim()
    : "";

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
  if (!groupeId) {
    return jsonResponse(400, {
      error: "Un groupe est obligatoire pour cet employé",
    });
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
  if (duplicateEmail && duplicateEmail.id !== employeeId) {
    return jsonResponse(409, {
      error: "Cette adresse e-mail est déjà utilisée",
    });
  }

  const employeeLookup = adminClient
    .from("employes")
    .select("id, auth_user_id, groupe_id");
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
  const { data: groupe, error: groupeError } = await adminClient
    .from("groupes")
    .select("id, actif")
    .eq("id", groupeId)
    .maybeSingle();
  if (groupeError) {
    console.error("Could not verify group:", groupeError.code);
    return groupeError.code === "22P02"
      ? jsonResponse(400, { error: "Groupe invalide" })
      : jsonResponse(500, { error: "Vérification du groupe impossible" });
  }
  if (!groupe) {
    return jsonResponse(400, { error: "Groupe introuvable" });
  }
  const groupeDesactiveMessage =
    "Ce groupe est désactivé : affectation impossible";
  if (groupe.actif !== true && existingEmployee?.groupe_id !== groupeId) {
    return jsonResponse(409, { error: groupeDesactiveMessage });
  }

  const groupWasDeactivated = (
    error: { code?: string; message?: string } | null,
  ) => error?.code === "55000" && error.message === groupeDesactiveMessage;

  const createProfileWithoutAuthentication = async () => {
    const result = existingEmployee
      ? await adminClient
        .from("employes")
        .update({
          email,
          prenom,
          nom,
          role,
          actif: true,
          groupe_id: groupeId,
        })
        .eq("id", existingEmployee.id)
        .select("id, prenom, nom, role, actif, date_entree, email, groupe_id")
        .single()
      : await adminClient
        .from("employes")
        .insert({
          auth_user_id: null,
          email,
          prenom,
          nom,
          role,
          groupe_id: groupeId,
          actif: true,
          date_entree: dateEntree || new Date().toISOString().slice(0, 10),
          code: null,
        })
        .select("id, prenom, nom, role, actif, date_entree, email, groupe_id")
        .single();
    if (result.error || !result.data) {
      if (groupWasDeactivated(result.error)) {
        return jsonResponse(409, { error: groupeDesactiveMessage });
      }
      console.error(
        "Could not create employee without authentication:",
        result.error?.code,
      );
      return jsonResponse(500, {
        error: "Création du profil employé impossible",
      });
    }
    return jsonResponse(201, {
      employee: result.data,
      invitation_error:
        "Employé créé sans authentification, car l’invitation est temporairement indisponible.",
    });
  };

  const { data: invite, error: inviteError } = await adminClient.auth.admin
    .generateLink({
      type: "invite",
      email,
      options: { data: { prenom, nom, role, password_set: false } },
    });
  if (inviteError || !invite.user) {
    console.error("Could not generate invitation:", inviteError?.code);
    return await createProfileWithoutAuthentication();
  }

  const invitedUserId = invite.user.id;
  const rollbackInvitation = async () => {
    const { error } = await adminClient.auth.admin.deleteUser(invitedUserId);
    if (error) {
      console.error("Could not remove orphaned invited user:", error.code);
    }
  };
  const actionLink = invite.properties?.action_link;
  const url = actionLink && URL.canParse(actionLink)
    ? new URL(actionLink)
    : null;
  if (
    !url || url.origin !== new URL(supabaseUrl).origin ||
    url.searchParams.get("type") !== "invite" || !url.searchParams.get("token")
  ) {
    await rollbackInvitation();
    return await createProfileWithoutAuthentication();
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
        groupe_id: groupeId,
        actif: true,
      })
      .eq("id", existingEmployee.id)
      .select("id, prenom, nom, role, actif, date_entree, email, groupe_id")
      .single()
    : await adminClient.from("employes").insert({
      auth_user_id: invite.user.id,
      email,
      prenom,
      nom,
      role,
      groupe_id: groupeId,
      actif: true,
      date_entree: dateEntree || new Date().toISOString().slice(0, 10),
      code: null,
    })
      .select("id, prenom, nom, role, actif, date_entree, email, groupe_id")
      .single();
  const { data: employee, error: insertError } = profileResult;

  if (insertError) {
    await rollbackInvitation();
    if (groupWasDeactivated(insertError)) {
      return jsonResponse(409, { error: groupeDesactiveMessage });
    }
    console.error("Could not create employee profile:", insertError.code);
    return jsonResponse(500, {
      error: "Création du profil employé impossible",
    });
  }

  return jsonResponse(201, { employee, action_link: actionLink });
});
