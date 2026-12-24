type Scenario = {
  ownerGroup?: string;
  existingGroup?: string;
  existing?: boolean;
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
  if (url.pathname === "/rest/v1/groupes") return json([{ id: "group-a" }]);
  if (url.pathname === "/rest/v1/employes" && request.method === "GET") {
    if (url.searchParams.has("auth_user_id")) {
      return json([{
        id: "owner",
        role: "PROPRIETAIRE",
        actif: true,
        groupe_id: scenario.ownerGroup ?? null,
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
        role: "GESTIONNAIRE",
        groupe_id: group,
        ...(current.existing ? { employe_id: "existing" } : {}),
      }),
    }),
  );
  return { status: response.status, body: await response.json() };
}

Deno.test({
  name: "création du gestionnaire : groupe, autorisation et reprise",
  sanitizeOps: false,
  sanitizeResources: false,
  async fn() {
    try {
      let result = await submit({}, null);
      assert(
        result.status === 400 && invitationCount === 0,
        "Groupe obligatoire",
      );

      result = await submit({}, "group-a");
      assert(result.status === 201, `Création globale : ${result.status}`);
      assert(profile?.groupe_id === "group-a", "Groupe non enregistré");
      assert(invitationCount === 1, "Invitation non créée");

      result = await submit({ ownerGroup: "group-a" }, "group-a");
      assert(
        result.status === 403 && invitationCount === 0,
        "Création interdite",
      );

      result = await submit(
        { ownerGroup: "group-a", existing: true, existingGroup: "group-a" },
        "group-a",
      );
      assert(result.status === 201, "Reprise du profil du même groupe");
      assert(profile?.groupe_id === "group-a", "Groupe existant non conservé");

      result = await submit(
        { ownerGroup: "group-a", existing: true, existingGroup: "group-b" },
        "group-a",
      );
      assert(
        result.status === 403 && invitationCount === 0,
        "Autre groupe interdit",
      );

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
