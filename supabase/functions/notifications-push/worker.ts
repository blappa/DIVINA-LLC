type Envoi = {
  id: string;
  verrou: string;
  jeton: string;
  type: string;
  element_id: string;
  evenement_id: string;
  alerte: string | null;
  ttl: number;
};

type CompteFirebase = {
  project_id: string;
  client_email: string;
  private_key: string;
};

type Env = (name: string) => string | undefined;
type Fetch = typeof fetch;

const encode = (value: string | Uint8Array): string => {
  const bytes = typeof value === "string" ? new TextEncoder().encode(value) : value;
  let binary = "";
  for (const byte of bytes) binary += String.fromCharCode(byte);
  return btoa(binary).replaceAll("+", "-").replaceAll("/", "_").replaceAll("=", "");
};

const secretIdentique = (a: string, b: string): boolean => {
  const aa = new TextEncoder().encode(a);
  const bb = new TextEncoder().encode(b);
  let difference = aa.length ^ bb.length;
  for (let i = 0; i < Math.max(aa.length, bb.length); i++) {
    difference |= (aa[i] ?? 0) ^ (bb[i] ?? 0);
  }
  return difference === 0;
};

async function jetonGoogle(compte: CompteFirebase, envoyer: Fetch): Promise<string> {
  const pem = compte.private_key.replace(/-----BEGIN PRIVATE KEY-----|-----END PRIVATE KEY-----|\s/g, "");
  const cle = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey(
    "pkcs8", cle, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"],
  );
  const now = Math.floor(Date.now() / 1000);
  const header = encode(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const payload = encode(JSON.stringify({
    iss: compte.client_email,
    scope: "https://www.googleapis.com/auth/firebase.messaging",
    aud: "https://oauth2.googleapis.com/token",
    iat: now,
    exp: now + 3600,
  }));
  const unsigned = `${header}.${payload}`;
  const signature = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(unsigned));
  const response = await envoyer("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({
      grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
      assertion: `${unsigned}.${encode(new Uint8Array(signature))}`,
    }),
    signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Error(`OAuth Firebase : HTTP ${response.status}`);
  const json: unknown = await response.json();
  if (!json || typeof json !== "object" || !("access_token" in json) ||
      typeof json.access_token !== "string" || !json.access_token) {
    throw new Error("Réponse OAuth Firebase invalide");
  }
  return json.access_token;
}

async function rpc(
  url: string, cle: string, nom: string, params: object, envoyer: Fetch,
): Promise<unknown> {
  const response = await envoyer(`${url}/rest/v1/rpc/${nom}`, {
    method: "POST",
    headers: { apikey: cle, "content-type": "application/json" },
    body: JSON.stringify(params),
    signal: AbortSignal.timeout(10000),
  });
  if (!response.ok) throw new Error(`RPC ${nom} : HTTP ${response.status}`);
  return await response.json();
}

export async function traiterRequete(
  request: Request,
  env: Env,
  envoyer: Fetch = fetch,
): Promise<Response> {
  if (request.method !== "POST") return Response.json({ error: "Méthode non autorisée" }, { status: 405 });
  const secret = env("PUSH_DISPATCH_SECRET");
  if (!secret || secret.length < 32) return Response.json({ error: "Configuration serveur incomplète" }, { status: 500 });
  if (!secretIdentique(request.headers.get("x-push-secret") ?? "", secret)) {
    return Response.json({ error: "Accès refusé" }, { status: 403 });
  }
  try {
    const url = env("SUPABASE_URL");
    const cles = JSON.parse(env("SUPABASE_SECRET_KEYS") ?? "{}");
    const cle = cles.default;
    const compte: CompteFirebase = JSON.parse(env("FIREBASE_SERVICE_ACCOUNT") ?? "{}");
    if (!url || typeof cle !== "string" || !cle || !compte.project_id ||
        !compte.client_email || !compte.private_key) {
      throw new Error("Configuration serveur incomplète");
    }
    const accessToken = await jetonGoogle(compte, envoyer);
    const resultat = await rpc(url, cle, "reserver_envois_push", { p_limite: 50 }, envoyer);
    if (!Array.isArray(resultat)) throw new Error("File push invalide");
    const envois: Envoi[] = resultat;
    let echoues = 0;
    for (let i = 0; i < envois.length; i += 5) {
      await Promise.all(envois.slice(i, i + 5).map(async (envoi) => {
        let envoye = false;
        let invalide = false;
        let erreur: string | null = null;
        try {
          const response = await envoyer(
            `https://fcm.googleapis.com/v1/projects/${encodeURIComponent(compte.project_id)}/messages:send`,
            {
              method: "POST",
              headers: { authorization: `Bearer ${accessToken}`, "content-type": "application/json" },
              body: JSON.stringify({
                message: {
                  token: envoi.jeton,
                  notification: {
                    title: "DIVINA LLC",
                    body: envoi.alerte === "A_ACCEPTER"
                      ? "Une livraison est proposée : acceptez-la sous 10 minutes."
                      : envoi.alerte === "DEMANDE_PUBLICITAIRE"
                      ? "Une nouvelle demande client vous attend."
                      : "Une nouvelle notification vous attend.",
                  },
                  data: { envoi_id: envoi.id, evenement_id: envoi.evenement_id },
                  android: {
                    priority: "HIGH",
                    ttl: `${envoi.ttl}s`,
                    notification: { channel_id: "divina_suivi", tag: envoi.evenement_id },
                  },
                },
              }),
              signal: AbortSignal.timeout(10000),
            },
          );
          envoye = response.ok;
          if (!envoye) {
            erreur = `FCM HTTP ${response.status}`;
            const body: unknown = await response.json();
            if (body && typeof body === "object" && "error" in body &&
                body.error && typeof body.error === "object" && "details" in body.error &&
                Array.isArray(body.error.details)) {
              invalide = body.error.details.some((d: { errorCode?: string }) => d.errorCode === "UNREGISTERED");
            }
          }
        } catch {
          erreur = "Connexion FCM ou réponse invalide";
        }
        if (!envoye) echoues++;
        await rpc(url, cle, "terminer_envoi_push", {
          p_id: envoi.id, p_verrou: envoi.verrou, p_envoye: envoye,
          p_jeton_invalide: invalide, p_erreur: erreur,
        }, envoyer);
      }));
    }
    return Response.json({ traites: envois.length, echoues });
  } catch (error) {
    console.error("Échec du traitement des notifications push", error instanceof Error ? error.name : "erreur");
    return Response.json({ error: "Traitement push indisponible" }, { status: 500 });
  }
}
