import 'dart:convert';

import 'package:divina_shopping/configuration_page.dart';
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
  var format = <String, dynamic>{};
  final taux = <Map<String, dynamic>>[];
  var employes = <Map<String, dynamic>>[];

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        Object? response;
        switch (request.url.path) {
          case '/rest/v1/format_etiquettes':
            if (request.method == 'PATCH') {
              format = jsonDecode(request.body) as Map<String, dynamic>;
            }
            response = format;
          case '/rest/v1/rpc/get_taux_change_usd':
            response = 600;
          case '/rest/v1/rpc/definir_taux_change_usd':
            taux.add(jsonDecode(request.body) as Map<String, dynamic>);
            response = null;
          case '/rest/v1/parametres_ventes_directes':
            response = {'autorisees': false};
          case '/rest/v1/ventes_directes_exclusions':
            response = [];
          case '/rest/v1/employes':
            response = employes;
          default:
            return http.Response('Unexpected request', 500, request: request);
        }
        return http.Response(
          jsonEncode(response),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    format = {'largeur_mm': 30, 'hauteur_mm': 50};
    taux.clear();
    employes = [];
  });

  testWidgets('affiche les valeurs enregistrées et ouvre la validation', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: ConfigurationPage()));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.widgetWithText(TextFormField, 'Taux USD'))
          .controller!
          .text,
      '600',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Largeur (mm)'),
          )
          .controller!
          .text,
      '30',
    );
    expect(find.text('Montant minimum validation'), findsNothing);
    expect(find.text('Autoriser les ventes sans validation'), findsOneWidget);
    expect(find.text('ENREGISTRER'), findsOneWidget);
  });

  testWidgets('affiche les exceptions employés dans la configuration', (
    tester,
  ) async {
    employes = [
      {
        'id': '1',
        'prenom': 'Alice',
        'nom': 'Test',
        'role': 'VENDEUR',
        'actif': true,
      },
    ];

    await tester.pumpWidget(const MaterialApp(home: ConfigurationPage()));
    await tester.pumpAndSettle();

    expect(find.text('Alice Test'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('enregistre le taux sans exiger les autres champs', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: ConfigurationPage()));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Taux USD'),
      '650,5',
    );
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(taux.single, {'p_taux': '650.5'});
    expect(find.text('Configurations enregistrées avec succès'), findsOne);
  });
}
