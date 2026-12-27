type Scenario = {
  callerRole?: string;
  callerInactive?: boolean;
  role?: string;
  existingGroup?: string;
  existing?: boolean;
  inactiveGroup?: boolean;
  groupBecomesInactive?: boolean;
  invitationFails?: boolean;
  profileFails?: boolean;
};

const originalServe = Deno.serve;
const originalFetch = globalThis.fetch;
const originalUrl = Deno.env.get("SUPABASE_URL");
const originalSecret = Deno.env.get("SUPABASE_SECRET_KEYS");
const originalLegacySecret = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
let handle: (request: Request) => Response | Promise<Response>;
let scenario: Scenario = {};
let invitationCount = 0;
let deletionCount = 0;
let profile: Record<string, unknown> | undefined;

function json(data: unknown, status = 200): Response {
  return new Response(JSON.stringify(data), {
    status,
    headers: { "content-type": "application/json" },
  });
}

Deno.serve = ((handler: typeof handle) => {
  handle = handler;
  return {} as Deno.HttpServer<Deno.NetAddr>;
}) as typeof Deno.serve;
Deno.env.set("SUPABASE_URL", "https://project.invalid");
Deno.env.set("SUPABASE_SECRET_KEYS", '{"default":"test-key"}');
Deno.env.delete("SUPABASE_SERVICE_ROLE_KEY");
globalThis.fetch = async (input, init) => {
  const request = new Request(input, init);
  const url = new URL(request.url);
  if (url.pathname === "/auth/v1/user") return json({ id: "owner-auth" });
  if (url.pathname === "/auth/v1/admin/generate_link") {
    invitationCount++;
    return scenario.invitationFails
      ? json({ msg: "Indisponible" }, 500)
      : json({
        id: "11111111-1111-4111-8111-111111111111",
        action_link:
          "https://project.invalid/auth/v1/verify?token=abc&type=invite",
      });
  }
  if (
    url.pathname === "/auth/v1/admin/users/11111111-1111-4111-8111-111111111111"
  ) {
    if (request.method === "DELETE") deletionCount++;
    return json({});
  }
  if (url.pathname === "/rest/v1/groupes") {
    const id = url.searchParams.get("id")?.replace(/^eq\./, "");
    return json(
      id === "group-a" || id === "group-b"
        ? [{ id, actif: !scenario.inactiveGroup }]
        : [],
    );
  }
  if (url.pathname === "/rest/v1/employes" && request.method === "GET") {
    if (url.searchParams.has("auth_user_id")) {
      return json([{
        id: "owner",
        role: scenario.callerRole ?? "ADMINISTRATEUR",
        actif: !scenario.callerInactive,
        groupe_id: null,
      }]);
    }
    if (url.searchParams.has("email")) return json([]);
    if (url.searchParams.get("id")?.startsWith("neq.")) return json([]);
    if (url.searchParams.has("nom") || url.searchParams.has("id")) {
      return json(
        scenario.existing
          ? [{
            id: "existing",
            auth_user_id: null,
            groupe_id: scenario.existingGroup,
          }]
          : [],
      );
    }
  }
  if (
    url.pathname === "/rest/v1/employes" &&
    (request.method === "POST" || request.method === "PATCH")
  ) {
    profile = await request.json();
    if (scenario.groupBecomesInactive) {
      return json({
        code: "55000",
        message: "Ce groupe est désactivé : affectation impossible",
      }, 400);
    }
    return scenario.profileFails
      ? json({ code: "23514", message: "Profil invalide" }, 400)
      : json({ id: scenario.existing ? "existing" : "new", ...profile });
  }
  throw new Error(`Unexpected request: ${request.method} ${url.pathname}`);
};

await import("./index.ts");
Deno.serve = originalServe;

function assert(condition: boolean, message: string): void {
  if (!condition) throw new Error(message);
}

async function submit(current: Scenario, group: string | null) {
  scenario = current;
  invitationCount = deletionCount = 0;
  profile = undefined;
  const response = await handle(
    new Request("https://project.invalid/function", {
      method: "POST",
      headers: {
        authorization: "Bearer test-token",
        "content-type": "application/json",
      },
      body: JSON.stringify({
        prenom: "Alice",
        nom: "Martin",
        email: "alice@example.invalid",
        role: current.role ?? "GESTIONNAIRE",
        groupe_id: group,
        ...(current.existing ? { employe_id: "existing" } : {}),
      }),
    }),
  );
  return { status: response.status, body: await response.json() };
}

Deno.test({
  name: "création par administrateur : accès sans groupe en consultation",
  sanitizeOps: false,
  sanitizeResources: false,
  async fn() {
    try {
      for (
        const role of ["VENDEUR", "GESTIONNAIRE", "PROPRIETAIRE", "LIVREUR"]
      ) {
        let result = await submit({ role }, null);
        assert(
          result.status === 201 && profile?.groupe_id === null &&
            profile?.lecture_seule === true,
          `Profil sans groupe en lecture seule : ${role}`,
        );
        result = await submit({ role }, "group-a");
        assert(result.status === 201, `Création ${role} : ${result.status}`);
        assert(
          profile?.groupe_id === "group-a" && profile?.lecture_seule === false,
          `Groupe non enregistré : ${role}`,
        );
        assert(invitationCount === 1, `Invitation non créée : ${role}`);
      }

      for (
        const callerRole of [
          "PROPRIETAIRE",
          "GESTIONNAIRE",
          "VENDEUR",
          "LIVREUR",
        ]
      ) {
        const result = await submit({ callerRole }, "group-a");
        assert(
          result.status === 403 && invitationCount === 0,
          `Création interdite : ${callerRole}`,
        );
      }
      let result = await submit({ callerInactive: true }, "group-a");
      assert(
        result.status === 403 && invitationCount === 0,
        "Administrateur inactif interdit",
      );
      result = await submit({}, "group-missing");
      assert(
        result.status === 400 && invitationCount === 0,
        "Groupe inexistant interdit",
      );
      result = await submit({ inactiveGroup: true }, "group-a");
      assert(
        result.status === 409 && invitationCount === 0,
        "Nouvelle affectation dans un groupe désactivé interdite",
      );
      result = await submit(
        { existing: true, existingGroup: "group-a", inactiveGroup: true },
        "group-a",
      );
      assert(
        result.status === 201,
        "Compte existant conservé dans son groupe désactivé",
      );
      result = await submit(
        { existing: true, existingGroup: "group-a", inactiveGroup: true },
        "group-b",
      );
      assert(
        result.status === 409 && invitationCount === 0,
        "Transfert vers un groupe désactivé interdit",
      );
      result = await submit({ groupBecomesInactive: true }, "group-a");
      assert(
        result.status === 409 && deletionCount === 1,
        "Désactivation concurrente : invitation annulée",
      );
      result = await submit(
        { invitationFails: true, groupBecomesInactive: true },
        "group-a",
      );
      assert(
        result.status === 409,
        "Désactivation concurrente sans invitation : profil refusé",
      );
      result = await submit(
        { existing: true, existingGroup: "group-a" },
        "group-b",
      );
      assert(result.status === 201, "Reprise du profil existant");
      assert(profile?.groupe_id === "group-b", "Nouveau groupe non enregistré");

      result = await submit({ invitationFails: true }, "group-a");
      assert(
        result.status === 201 && result.body.invitation_error,
        "Échec visible",
      );
      assert(profile?.groupe_id === "group-a", "Profil de reprise sans groupe");

      result = await submit({ profileFails: true }, "group-a");
      assert(
        result.status === 500 && deletionCount === 1,
        `Invitation orpheline : status=${result.status}, suppressions=${deletionCount}`,
      );
    } finally {
      globalThis.fetch = originalFetch;
      if (originalUrl === undefined) Deno.env.delete("SUPABASE_URL");
      else Deno.env.set("SUPABASE_URL", originalUrl);
      if (originalSecret === undefined) Deno.env.delete("SUPABASE_SECRET_KEYS");
      else Deno.env.set("SUPABASE_SECRET_KEYS", originalSecret);
      if (originalLegacySecret === undefined) {
        Deno.env.delete("SUPABASE_SERVICE_ROLE_KEY");
      } else Deno.env.set("SUPABASE_SERVICE_ROLE_KEY", originalLegacySecret);
    }
  },
});
