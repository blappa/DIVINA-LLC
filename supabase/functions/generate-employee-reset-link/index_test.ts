type Scenario = {
  role: string;
  actif: boolean;
};

const originalServe = Deno.serve;
const originalFetch = globalThis.fetch;
const originalUrl = Deno.env.get("SUPABASE_URL");
const originalSecret = Deno.env.get("SUPABASE_SECRET_KEYS");
let handle: (request: Request) => Response | Promise<Response>;
let scenario: Scenario = { role: "ADMINISTRATEUR", actif: true };
let generationCount = 0;
let emailsEnvoyes = 0;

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
globalThis.fetch = async (input, init) => {
  const request = new Request(input, init);
  const url = new URL(request.url);
  if (url.pathname === "/auth/v1/user") return json({ id: "caller" });
  if (url.pathname === "/rest/v1/employes") {
    if (url.searchParams.has("auth_user_id")) return json([scenario]);
    return json([{
      email: "owner@example.invalid",
      auth_user_id: "owner-auth",
      actif: true,
    }]);
  }
  if (url.pathname === "/auth/v1/admin/generate_link") {
    generationCount++;
    const body = await request.json();
    if (body.email !== "owner@example.invalid" || body.type !== "recovery") {
      throw new Error("Compte ou type de lien incorrect");
    }
    return json({
      id: "11111111-1111-4111-8111-111111111111",
      action_link:
        "https://project.invalid/auth/v1/verify?token=abc&type=recovery",
    });
  }
  if (url.pathname === "/auth/v1/recover") {
    emailsEnvoyes++;
    const body = await request.json();
    if (body.email !== "owner@example.invalid") {
      throw new Error("Compte de récupération incorrect");
    }
    return json({});
  }
  throw new Error(`Unexpected request: ${request.method} ${url.pathname}`);
};

await import("./index.ts");
Deno.serve = originalServe;

Deno.test({
  name: "réinitialisation réservée à l’administrateur actif",
  sanitizeOps: false,
  sanitizeResources: false,
  async fn() {
    try {
      for (
        const role of [
          "PROPRIETAIRE",
          "GESTIONNAIRE",
          "VENDEUR",
          "LIVREUR",
          "ADMINISTRATEUR",
        ]
      ) {
        for (
          const actif of role === "ADMINISTRATEUR" ? [false, true] : [true]
        ) {
          scenario = { role, actif };
          for (const mode of ["lien", "email"]) {
            generationCount = 0;
            emailsEnvoyes = 0;
            const response = await handle(
              new Request("https://project.invalid/function", {
                method: "POST",
                headers: {
                  authorization: "Bearer test-token",
                  "content-type": "application/json",
                },
                body: JSON.stringify({ employe_id: "owner", mode }),
              }),
            );
            const autorise = role === "ADMINISTRATEUR" && actif;
            if (
              response.status !== (autorise ? 200 : 403) ||
              generationCount !== (autorise && mode === "lien" ? 1 : 0) ||
              emailsEnvoyes !== (autorise && mode === "email" ? 1 : 0)
            ) {
              throw new Error(
                `Autorisation incorrecte pour ${role}, actif=${actif}, mode=${mode}`,
              );
            }
          }
        }
      }
    } finally {
      globalThis.fetch = originalFetch;
      if (originalUrl === undefined) Deno.env.delete("SUPABASE_URL");
      else Deno.env.set("SUPABASE_URL", originalUrl);
      if (originalSecret === undefined) Deno.env.delete("SUPABASE_SECRET_KEYS");
      else Deno.env.set("SUPABASE_SECRET_KEYS", originalSecret);
    }
  },
});
