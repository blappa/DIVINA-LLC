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
  final prix = <Map<String, dynamic>>[];
  final coefficients = <Map<String, dynamic>>[];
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
          case '/rest/v1/rpc/actualiser_prix_articles_coefficient':
            prix.add(jsonDecode(request.body) as Map<String, dynamic>);
            response = {'modifies': 1, 'sans_usd': 0};
          case '/rest/v1/rpc/definir_coefficient_vente':
            coefficients.add(jsonDecode(request.body) as Map<String, dynamic>);
            response = null;
          case '/rest/v1/rpc/get_articles_localisation':
            response = [];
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
    prix.clear();
    coefficients.clear();
    employes = [];
  });

  testWidgets('affiche les valeurs enregistrées et ouvre la validation', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: ConfigurationPage()));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(1))
          .controller!
          .text,
      '600',
    );
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(2))
          .controller!
          .text,
      '30',
    );
    expect(find.text('Montant minimum validation'), findsNothing);
    expect(find.text('Autoriser les ventes sans versement'), findsOneWidget);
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
    'affiche les exceptions en grille compacte avec défilement après 168 px',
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
      final liste = find.byKey(const ValueKey('exceptions-employes'));
      final grille = find.descendant(
        of: liste,
        matching: find.byType(GridView),
      );
      expect(tester.getSize(grille).height, lessThanOrEqualTo(168));
      final hauteurQuatre = tester.getSize(grille).height;
      final barreDefilement = find.descendant(
        of: liste,
        matching: find.byType(Scrollbar),
      );
      expect(
        tester.widget<Scrollbar>(barreDefilement).thumbVisibility,
        isFalse,
      );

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
      expect(tester.getSize(grille).height, 168);
      expect(tester.getSize(grille).height, greaterThan(hauteurQuatre));
      expect(tester.widget<Scrollbar>(barreDefilement).thumbVisibility, isTrue);
      await tester.drag(grille, const Offset(0, -350));
      await tester.pumpAndSettle();
      final dernier = find.byKey(const ValueKey('exception-employe-5'));
      expect(dernier, findsOneWidget);
      final interrupteur = find.descendant(
        of: dernier,
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(interrupteur).value, isTrue);
      await tester.tap(interrupteur);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(interrupteur).value, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('prévisualise et actualise les prix avec les valeurs saisies', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: ConfigurationPage()));
    await tester.pumpAndSettle();

    final champs = find.byType(TextFormField);
    await tester.enterText(champs.at(0), '2');
    await tester.enterText(champs.at(1), '600');
    expect(
      find.text('Aperçu : 10 USD × 2 × 600 FCFA = 12 000 FCFA'),
      findsOneWidget,
    );

    final bouton = find.text('ACTUALISER LES PRIX');
    await tester.ensureVisible(bouton);
    await tester.tap(bouton);
    await tester.pumpAndSettle();

    expect(prix.single, {'p_taux': '600', 'p_coefficient': '2'});
    expect(coefficients.single, {'p_coefficient': '2'});
    expect(find.text('Prix des articles actualisés.'), findsOneWidget);
  });

  testWidgets('enregistre le taux sans exiger les autres champs', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: ConfigurationPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), '650,5');
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(taux.single, {'p_taux': '650.5'});
    expect(find.text('Configurations enregistrées avec succès'), findsOne);
  });
}
