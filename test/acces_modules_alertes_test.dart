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
  var commerce = false;
  var immobilier = true;
  var accessible = true;
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        final Object data = switch (request.url.path) {
          '/rest/v1/rpc/droits_modules_profils' => [
            {'actif': true, 'commerce': commerce, 'immobilier': immobilier},
          ],
          '/rest/v1/rpc/immobilier_proprietaires_accessibles' =>
            accessible
                ? [
                    {'proprietaire_id': 'owner'},
                  ]
                : [],
          _ => throw StateError('Unexpected ${request.url.path}'),
        };
        return http.Response(
          jsonEncode(data),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  test('les droits des alertes suivent les modules accessibles', () async {
    expect(await Supa.accesModulesAlertes('GESTIONNAIRE'), (
      commerce: false,
      immobilier: true,
    ));
    commerce = true;
    immobilier = false;
    expect(await Supa.accesModulesAlertes('GESTIONNAIRE'), (
      commerce: true,
      immobilier: false,
    ));
    immobilier = true;
    accessible = false;
    expect(await Supa.accesModulesAlertes('PROPRIETAIRE'), (
      commerce: true,
      immobilier: false,
    ));
    expect(await Supa.accesModulesAlertes('ADMINISTRATEUR'), (
      commerce: true,
      immobilier: true,
    ));
    expect(await Supa.accesModulesAlertes('VENDEUR'), (
      commerce: true,
      immobilier: false,
    ));
  });
}
