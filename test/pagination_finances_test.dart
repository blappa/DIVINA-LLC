import 'dart:convert';

import 'package:divina_shopping/supabase_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requetes = <String, List<int>>{};
  var montantsVenteManquants = false;

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _StockageTest(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path == '/auth/v1/token') {
          final payload = base64Url
              .encode(
                utf8.encode(
                  jsonEncode({
                    'sub': '00000000-0000-4000-8000-000000000101',
                    'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                  }),
                ),
              )
              .replaceAll('=', '');
          return http.Response(
            jsonEncode({
              'access_token': 'eyJhbGciOiJub25lIn0.$payload.test',
              'refresh_token': 'test',
              'token_type': 'bearer',
              'expires_in': 3600,
              'user': {
                'id': '00000000-0000-4000-8000-000000000101',
                'aud': 'authenticated',
                'role': 'authenticated',
                'app_metadata': <String, dynamic>{},
                'user_metadata': <String, dynamic>{},
                'created_at': '2026-01-01T00:00:00Z',
              },
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/employes') {
          return http.Response(
            jsonEncode({
              'id': 'owner',
              'prenom': 'Test',
              'nom': 'Test',
              'role': 'PROPRIETAIRE',
              'actif': true,
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        final table = request.url.pathSegments.last;
        final offset = int.parse(request.url.queryParameters['offset'] ?? '0');
        requetes.putIfAbsent(table, () => []).add(offset);
        final fin = offset + 500 < 501 ? offset + 500 : 501;
        final lignes = [
          for (var i = offset; i < fin; i++)
            {
              'id': '$i',
              'qte': 1,
              'total': table == 'ventes' && montantsVenteManquants ? null : 100,
              'cout': table == 'ventes' && montantsVenteManquants ? null : 50,
              if (table == 'obtenir_ventes_comptables')
                'date_comptable': '2026-12-10T12:00:00Z',
            },
        ];
        return http.Response(
          jsonEncode(lignes),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'test@example.invalid',
      password: 'test-password',
    );
  });

  test('charge toutes les pages de dépenses', () async {
    final depenses = await Supa.getDepenses();
    expect(depenses.length, 501);
    expect(requetes['depenses'], [0, 500]);
  });

  test('charge toutes les pages de ventes', () async {
    final ventes = await Supa.getVentes();
    expect(ventes.length, 501);
    expect(requetes['ventes'], [0, 500]);
    expect(requetes['obtenir_ventes_comptables'], [0, 500]);
    expect(ventes.first['date_comptable'], '2026-12-10T12:00:00Z');
  });

  test('conserve les montants de vente manquants', () async {
    montantsVenteManquants = true;
    addTearDown(() => montantsVenteManquants = false);
    final ventes = await Supa.getVentes();
    expect(ventes.first['total'], isNull);
    expect(ventes.first['cout'], isNull);
  });

  test('charge tous les mouvements de CA', () async {
    final mouvements = await Supa.getMouvementsCa();
    expect(mouvements.length, 501);
    expect(requetes['obtenir_mouvements_ca'], [0, 500]);
  });

  test('charge tous les retraits associés aux commandes', () async {
    final retraits = await Supa.getRetraitsCommandes();
    expect(retraits.length, 501);
    expect(requetes['obtenir_retraits_commandes_employes'], [0, 500]);
  });
}
