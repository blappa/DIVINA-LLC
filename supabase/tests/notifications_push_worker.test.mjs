import { test } from 'node:test';
import assert from 'node:assert/strict';
import { traiterRequete } from '../functions/notifications-push/worker.ts';

const secret = 'a'.repeat(40);
const env = (values) => (name) => values[name];
const request = (key = secret) => new Request('https://example.invalid', {
  method: 'POST',
  headers: { 'x-push-secret': key },
});

test('refuse une requête sans secret valide', async () => {
  const result = await traiterRequete(request('incorrect'), env({ PUSH_DISPATCH_SECRET: secret }));
  assert.equal(result.status, 403);
});

test('confirme les envois et retire les jetons invalides', async () => {
  const keys = await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048,
      publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true, ['sign', 'verify'],
  );
  const key = Buffer.from(await crypto.subtle.exportKey('pkcs8', keys.privateKey)).toString('base64');
  const values = {
    PUSH_DISPATCH_SECRET: secret,
    SUPABASE_URL: 'https://db.example.invalid',
    SUPABASE_SECRET_KEYS: JSON.stringify({ default: 'service-test' }),
    FIREBASE_SERVICE_ACCOUNT: JSON.stringify({
      project_id: 'project-test', client_email: 'test@example.invalid',
      private_key: `-----BEGIN PRIVATE KEY-----\n${key}\n-----END PRIVATE KEY-----`,
    }),
  };
  const event = {
    id: 'queue', verrou: 'lock', jeton: 'device-token',
    type: 'commande', element_id: 'order', evenement_id: 'event', alerte: null, ttl: 3600,
  };
  const confirmations = [];
  const messages = [];
  const envoyer = async (url, options) => {
    if (url === 'https://oauth2.googleapis.com/token') {
      return Response.json({ access_token: 'oauth-test' });
    }
    if (url.endsWith('/reserver_envois_push')) {
      return Response.json([event, {
        ...event, id: 'expired', jeton: 'invalid-token', type: 'livraison',
        alerte: 'A_ACCEPTER', ttl: 400,
      }, {
        ...event, id: 'temporary', jeton: 'temporary-token',
      }]);
    }
    if (url.includes('fcm.googleapis.com')) {
      const message = JSON.parse(options.body).message;
      messages.push(message);
      if (message.token === 'invalid-token') {
        return Response.json(
          { error: { details: [{ errorCode: 'UNREGISTERED' }] } },
          { status: 404 },
        );
      }
      if (message.token === 'temporary-token') {
        return Response.json({ error: {} }, { status: 503 });
      }
      return Response.json({ name: 'sent' });
    }
    if (url.endsWith('/terminer_envoi_push')) {
      confirmations.push(JSON.parse(options.body));
      return Response.json(null);
    }
    throw new Error('URL inattendue');
  };
  const result = await traiterRequete(request(), env(values), envoyer);
  assert.equal(result.status, 200);
  assert.deepEqual(await result.json(), { traites: 3, echoues: 2 });
  const message = messages.find((m) => m.token === 'device-token');
  assert.equal(message.token, 'device-token');
  assert.deepEqual(message.data, { envoi_id: 'queue', evenement_id: 'event' });
  assert.equal(message.android.notification.tag, 'event');
  const confirme = confirmations.find((c) => c.p_id === 'queue');
  assert.equal(confirme.p_envoye, true);
  assert.equal(confirme.p_verrou, 'lock');
  const invalide = confirmations.find((c) => c.p_id === 'expired');
  assert.equal(invalide.p_envoye, false);
  assert.equal(invalide.p_jeton_invalide, true);
  const temporaire = confirmations.find((c) => c.p_id === 'temporary');
  assert.equal(temporaire.p_envoye, false);
  assert.equal(temporaire.p_jeton_invalide, false);
  assert.equal(temporaire.p_erreur, 'FCM HTTP 503');
  const livraison = messages.find((m) => m.token === 'invalid-token');
  assert.equal(livraison.android.ttl, '400s');
  assert.match(livraison.notification.body, /10 minutes/);
});
