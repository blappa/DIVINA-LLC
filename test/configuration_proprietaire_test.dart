import 'dart:convert';

import 'package:divina_shopping/configuration_proprietaire.dart';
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
  var actualisation = <String, dynamic>{};
  var erreurFormat = false;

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
            if (erreurFormat) {
              return http.Response(
                'Erreur de chargement',
                500,
                request: request,
              );
            }
            if (request.method == 'PATCH') {
              format = jsonDecode(request.body) as Map<String, dynamic>;
            }
            response = format;
          case '/rest/v1/rpc/get_taux_change_usd':
            response = 600;
          case '/rest/v1/rpc/actualiser_prix_articles_coefficient':
            actualisation = jsonDecode(request.body) as Map<String, dynamic>;
            response = {'modifies': 2, 'sans_usd': 1};
          case '/rest/v1/parametres_ventes_directes':
            response = {'autorisees': false};
          case '/rest/v1/ventes_directes_exclusions':
          case '/rest/v1/employes':
          case '/rest/v1/rpc/get_articles_localisation':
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
    format = {'largeur_mm': null, 'hauteur_mm': null};
    actualisation = {};
    erreurFormat = false;
  });

  testWidgets('regroupe les actions et ouvre la validation des ventes', (
    tester,
  ) async {
    var synchronisations = 0;
    var profils = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ConfigurationProprietairePage(
          onSynchroniser: () async => synchronisations++,
          onCreerProfil: () => profils++,
          onPrixActualises: () {},
        ),
      ),
    );
    await tester.tap(find.text('Synchronisation des données'));
    await tester.pumpAndSettle();
    expect(synchronisations, 1);
    await tester.tap(find.text('Créer un profil / Utilisateurs'));
    expect(profils, 1);
    await tester.tap(find.text('Validation des ventes'));
    await tester.pumpAndSettle();
    expect(find.text('Autoriser les ventes sans validation'), findsOneWidget);
  });

  testWidgets('actualise le taux et le coefficient depuis la configuration', (
    tester,
  ) async {
    var rechargements = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: ConfigurationProprietairePage(
          onSynchroniser: () async {},
          onCreerProfil: () {},
          onPrixActualises: () => rechargements++,
        ),
      ),
    );
    await tester.tap(find.text('Taux USD et coefficient de vente'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Coefficient de vente'),
      '4',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Taux : 1 USD en FCFA'),
      '650,5',
    );
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(actualisation, {'p_taux': '650.5', 'p_coefficient': '4'});
    expect(rechargements, 1);
    expect(find.textContaining('2 article(s) actualisé(s)'), findsOneWidget);
  });

  testWidgets('enregistre et recharge les dimensions partagées', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ConfigurationProprietairePage(
          onSynchroniser: () async {},
          onCreerProfil: () {},
          onPrixActualises: () {},
        ),
      ),
    );
    await tester.tap(find.text('Dimensions d’impression des étiquettes'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Largeur (mm)'),
      '30',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Hauteur (mm)'),
      '40,5',
    );
    await tester.tap(find.text('ENREGISTRER LE FORMAT POUR TOUS'));
    await tester.pumpAndSettle();
    expect(format, {'largeur_mm': 30.0, 'hauteur_mm': 40.5});
    expect(
      find.text('Format des étiquettes enregistré pour tous.'),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dimensions d’impression des étiquettes'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Largeur (mm)'),
          )
          .controller!
          .text,
      '30',
    );
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Hauteur (mm)'),
          )
          .controller!
          .text,
      '40.5',
    );
  });

  testWidgets('affiche une erreur et permet de recharger les dimensions', (
    tester,
  ) async {
    erreurFormat = true;
    await tester.pumpWidget(
      MaterialApp(
        home: ConfigurationProprietairePage(
          onSynchroniser: () async {},
          onCreerProfil: () {},
          onPrixActualises: () {},
        ),
      ),
    );
    await tester.tap(find.text('Dimensions d’impression des étiquettes'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Impossible de charger le format'),
      findsOneWidget,
    );
    erreurFormat = false;
    await tester.tap(find.text('RÉESSAYER'));
    await tester.pumpAndSettle();
    expect(find.text('Format d’étiquette personnalisé'), findsOneWidget);
  });
}
