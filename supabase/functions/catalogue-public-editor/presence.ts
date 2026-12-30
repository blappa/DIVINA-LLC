// Le nom du salon n'est transmis qu'après validation du lien et du code.
// Il ne révèle ni le code d'accès ni son empreinte.
export async function canalPresenceCatalogue(
  partageId: string,
  secretServeur: string,
): Promise<string> {
  const encoder = new TextEncoder();
  const key = await crypto.subtle.importKey(
    "raw",
    encoder.encode(secretServeur),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const signature = new Uint8Array(await crypto.subtle.sign(
    "HMAC",
    key,
    encoder.encode(`catalogue-presence:v1:${partageId}`),
  ));
  return "catalogue-presence-" + [...signature]
    .map((byte) => byte.toString(16).padStart(2, "0")).join("");
}
