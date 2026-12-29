import 'dart:convert';

import 'package:divina_shopping/supabase_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Storage extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> setItem({required String key, required String value}) async {}
  @override
  Future<void> removeItem({required String key}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        final result = switch (request.url.path) {
          '/rest/v1/immobilier_v_factures' => [
            {'id': 'f1', 'facture_recurrente_id': 's1'},
            {'id': 'f2', 'facture_recurrente_id': 's2'},
            {'id': 'f3', 'facture_recurrente_id': null},
          ],
          '/rest/v1/immobilier_factures_recurrentes' => [
            {'id': 's1', 'frequence': 'CONTRAT'},
            {'id': 's2', 'frequence': 'MENSUELLE'},
          ],
          _ => throw StateError('Requête inattendue : ${request.url}'),
        };
        return http.Response(
          jsonEncode(result),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  test('rattache la fréquence réelle à chaque facture récurrente', () async {
    final factures = await Supa.getImmobilierFactures('owner');
    expect(factures[0]['frequence_recurrence'], 'CONTRAT');
    expect(factures[1]['frequence_recurrence'], 'MENSUELLE');
    expect(factures[2]['frequence_recurrence'], isNull);
  });
}
