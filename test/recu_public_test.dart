import 'dart:convert';

import 'package:divina_shopping/recu_public.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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
  var type = 'publicite';
  var photos = <Map<String, String>>[
    {'id': 'p1', 'url': 'https://example.invalid/p1.jpg'},
    {'id': 'p2', 'url': 'https://example.invalid/p2.jpg'},
  ];

  setUp(() {
    type = 'publicite';
    photos = [
      {'id': 'p1', 'url': 'https://example.invalid/p1.jpg'},
      {'id': 'p2', 'url': 'https://example.invalid/p2.jpg'},
    ];
  });

  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _StockageTest(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        if (request.url.path != '/functions/v1/recu-public') {
          throw StateError('Requête inattendue : ${request.url.path}');
        }
        return http.Response(
          jsonEncode({
            'recu': {
              'type': type,
              'lignes': [],
              'reference': 'R1',
              'statut': 'EN_ATTENTE',
              'cree_le': '2026-01-01',
              'frais_livraison': 0,
              'total_reel_encaisse': 0,
            },
            'client': {'nom': 'Alice', 'telephone': '699123456'},
            'articles': [
              {
                'id': 'article',
                'nom': 'Robe',
                'prix_vente': 900,
                'prix_initial': 1000,
                'remise_pourcentage': 10,
                'photos': photos,
              },
            ],
            'plus': false,
            'promotion_active': true,
          }),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  Future<void> afficher(WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: RecuPublicPage(jeton: 'jeton-test')),
    );
    for (var i = 0; i < 10; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      if (find.textContaining('Merci').evaluate().isNotEmpty ||
          find.textContaining('Bienvenue').evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pump();
  }

  testWidgets('affiche la vitrine publicitaire et ses commandes compactes', (
    tester,
  ) async {
    type = 'publicite';
    await afficher(tester);
    expect(
      find.text('Choisissez vos styles et transmettez-nous vos envies.'),
      findsOneWidget,
    );
    expect(find.text('OFFRE SPÉCIALE -10%'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.byTooltip('Photo suivante'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('-10%'), findsOneWidget);
    final fleche = tester.getSize(find.byTooltip('Photo suivante'));
    expect(fleche.height, lessThanOrEqualTo(48));
    final checkbox = find.byType(Checkbox).first;
    await tester.tap(checkbox);
    await tester.pump();
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);
  });

  testWidgets('adapte le message pour un reçu client', (tester) async {
    type = 'recu';
    await afficher(tester);
    expect(
      find.text(
        "Voici le récapitulatif de votre facture. Découvrez également notre catalogue d'articles juste en bas !",
      ),
      findsOneWidget,
    );
  });

  testWidgets('garde le catalogue utilisable quand un article est sans photo', (
    tester,
  ) async {
    photos = [];
    await afficher(tester);

    expect(find.text('Robe'), findsWidgets);
    expect(find.text('Aucune photo disponible'), findsOneWidget);
    expect(find.text('900 FCFA'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ignore les photos manquantes sans invalider le catalogue', (
    tester,
  ) async {
    photos = [
      {'id': 'sans-url', 'url': ''},
      {'id': 'p1', 'url': 'https://example.invalid/p1.jpg'},
    ];
    await afficher(tester);

    expect(find.text('Robe'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
