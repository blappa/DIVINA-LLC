import 'dart:convert';

import 'package:divina_shopping/ventes_directes.dart';
import 'package:flutter/material.dart';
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
  var autorisees = false;
  var erreur = false;
  final exclusions = <String>{};

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        Object result;
        if (request.url.path == '/rest/v1/parametres_ventes_directes') {
          if (request.method == 'PATCH') {
            if (erreur) {
              return http.Response(
                jsonEncode({'message': 'Accès refusé', 'code': '42501'}),
                403,
                request: request,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            autorisees =
                (jsonDecode(request.body) as Map)['autorisees'] as bool;
            result = [
              {'id': true},
            ];
          } else {
            result = [
              {'autorisees': autorisees},
            ];
          }
        } else if (request.url.path == '/rest/v1/ventes_directes_exclusions') {
          if (request.method == 'POST') {
            exclusions.add(
              (jsonDecode(request.body) as Map)['employe_id'] as String,
            );
            result = {};
          } else if (request.method == 'DELETE') {
            final id = request.url.queryParameters['employe_id']!.substring(3);
            exclusions.remove(id);
            result = {'employe_id': id};
          } else {
            result = [
              for (final id in exclusions) {'employe_id': id},
            ];
          }
        } else if (request.url.path == '/rest/v1/rpc/obtenir_groupes_entites') {
          result = [];
        } else if (request.url.path == '/rest/v1/employes') {
          result = [
            {
              'id': '1',
              'prenom': 'Alice',
              'nom': 'Test',
              'role': 'VENDEUR',
              'actif': true,
            },
            {
              'id': '2',
              'prenom': 'Bob',
              'nom': 'Test',
              'role': 'GESTIONNAIRE',
              'actif': true,
            },
          ];
        } else {
          throw StateError('Requête inattendue : ${request.url.path}');
        }
        return http.Response(
          jsonEncode(result),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    autorisees = false;
    erreur = false;
    exclusions.clear();
  });

  testWidgets('règle la permission générale et les exceptions indépendamment', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: VentesDirectesPage()));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile).first).value,
      false,
    );
    await tester.tap(find.text('Autoriser les ventes sans validation'));
    await tester.pumpAndSettle();
    expect(autorisees, true);
    await tester.tap(find.text('Alice Test'));
    await tester.pumpAndSettle();
    expect(exclusions, {'1'});
    await tester.tap(find.text('Autoriser les ventes sans validation'));
    await tester.pumpAndSettle();
    expect(autorisees, false);
    expect(exclusions, {'1'});
    await tester.tap(find.text('Alice Test'));
    await tester.pumpAndSettle();
    expect(exclusions, isEmpty);
  });

  testWidgets('signale un échec et conserve la valeur enregistrée', (
    tester,
  ) async {
    erreur = true;
    await tester.pumpWidget(const MaterialApp(home: VentesDirectesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Autoriser les ventes sans validation'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Accès refusé'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .toList()
          .toString(),
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile).first).value,
      false,
    );
  });
}
