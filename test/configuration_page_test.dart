import 'dart:convert';

import 'package:divina_shopping/configuration_page.dart';
import 'package:divina_shopping/liste_cinq_elements.dart';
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
            response = [format];
          case '/rest/v1/rpc/get_taux_change_usd':
            response = 600;
          case '/rest/v1/rpc/definir_taux_change_usd':
            taux.add(jsonDecode(request.body) as Map<String, dynamic>);
            response = null;
          case '/rest/v1/parametres_ventes_directes':
            response = [
              {'autorisees': false},
            ];
          case '/rest/v1/ventes_directes_exclusions':
            response = [];
          case '/rest/v1/employes':
            response = employes;
          case '/rest/v1/rpc/obtenir_groupes_entites':
            response = [];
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
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Ex: 655.5'),
          )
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

  testWidgets(
    'limite les exceptions à quatre employés et permet le défilement',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      employes = [
        for (var i = 1; i <= 4; i++)
          {
            'id': '$i',
            'prenom': 'Employé $i',
            'nom': 'Test',
            'role': 'VENDEUR',
            'actif': true,
          },
      ];
      await tester.pumpWidget(const MaterialApp(home: ConfigurationPage()));
      await tester.pumpAndSettle();
      final liste = find.byType(ListeCinqElements);
      expect(
        find.descendant(of: liste, matching: find.byType(Scrollbar)),
        findsNothing,
      );
      final hauteurQuatre = tester.getSize(liste).height;

      employes = [
        ...employes,
        {
          'id': '5',
          'prenom': 'Employé 5',
          'nom': 'Test',
          'role': 'GESTIONNAIRE',
          'actif': true,
        },
      ];
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(const MaterialApp(home: ConfigurationPage()));
      await tester.pumpAndSettle();
      expect(tester.getSize(liste).height, hauteurQuatre);
      expect(
        find.descendant(of: liste, matching: find.byType(Scrollbar)),
        findsOneWidget,
      );
      await tester.ensureVisible(liste);
      await tester.pumpAndSettle();
      await tester.drag(
        find.descendant(of: liste, matching: find.byType(ListView)),
        const Offset(0, -350),
      );
      await tester.pumpAndSettle();
      final dernier = find.widgetWithText(SwitchListTile, 'Employé 5 Test');
      expect(dernier, findsOneWidget);
      expect(tester.widget<SwitchListTile>(dernier).value, isTrue);
      await tester.tap(dernier);
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(dernier).value, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('enregistre le taux sans exiger les autres champs', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: ConfigurationPage()));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Ex: 655.5'),
      '650,5',
    );
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(taux.single, {'p_taux': '650.5'});
    expect(find.text('Configurations enregistrées avec succès'), findsOne);
  });
}
