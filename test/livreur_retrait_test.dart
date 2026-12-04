import 'dart:convert';

import 'package:divina_shopping/livreur.dart';
import 'package:divina_shopping/messages_erreur.dart';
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
  var retraitConfirme = false;
  var rejetSuspendu = false;
  var dnsIndisponible = false;
  final nonLivrees = <Map<String, dynamic>>[];
  final rejets = <Map<String, dynamic>>[];

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        if (dnsIndisponible &&
            request.url.path == '/rest/v1/rpc/get_notifications_livraisons') {
          throw http.ClientException(
            "Failed host lookup: 'example.invalid'",
            request.url,
          );
        }
        Object result;
        switch (request.url.path) {
          case '/rest/v1/rpc/get_mes_livraisons':
            result = [
              {
                'commande_id': 'commande',
                'reference': 'CV-TEST',
                'client': 'Client',
                'adresse_livraison': 'Adresse',
                'frais_livraison': 100,
                'total': 1100,
                'statut': 'EN_COURS',
                'acceptee_le': '2026-12-02T14:00:00Z',
                'livrer_avant': retraitConfirme ? '2026-12-02T18:00:00Z' : null,
                'lignes': [
                  {'code': '123', 'produit': 'Article', 'quantite': 2},
                ],
              },
            ];
          case '/rest/v1/rpc/get_historique_livraisons':
          case '/rest/v1/rpc/get_notifications_livraisons':
            result = [];
          case '/rest/v1/rpc/terminer_livraison_commande_vente':
            nonLivrees.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = {};
          case '/rest/v1/rpc/rejeter_livraison_commande_vente':
            rejets.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = {
              'retour_a_confirmer': retraitConfirme,
              'suspendu': rejetSuspendu,
            };
          default:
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

  testWidgets('explique une panne DNS et permet de réessayer', (tester) async {
    dnsIndisponible = true;
    retraitConfirme = false;
    addTearDown(() => dnsIndisponible = false);
    await tester.pumpWidget(const MaterialApp(home: LivreurPage()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining(
        'Vérifiez la connexion Internet ou les paramètres DNS',
      ),
      findsWidgets,
    );
    expect(find.textContaining('Failed host lookup'), findsNothing);
    dnsIndisponible = false;
    await tester.tap(find.text('RÉESSAYER'));
    await tester.pumpAndSettle();
    expect(find.text('RÉESSAYER'), findsNothing);
    expect(find.text('SCANNER LE RETRAIT'), findsOneWidget);
  });

  test('ne masque pas les autres erreurs HTTP', () {
    expect(
      texteErreur(http.ClientException('Réponse inattendue')),
      contains('Réponse inattendue'),
    );
  });

  test(
    'explique une connexion interrompue sans afficher l’adresse technique',
    () {
      final message = texteErreur(
        http.ClientException(
          'Software caused connection abort',
          Uri.parse('https://example.invalid/rest/v1/rpc/test'),
        ),
      );
      expect(message, contains('connexion au serveur a été interrompue'));
      expect(message, contains('Vérifiez votre connexion Internet'));
      expect(message, isNot(contains('example.invalid')));
      expect(message, isNot(contains('ClientException')));
    },
  );

  testWidgets('la livraison reste bloquée jusqu’à la confirmation du retrait', (
    tester,
  ) async {
    retraitConfirme = false;
    await tester.pumpWidget(const MaterialApp(home: LivreurPage()));
    await tester.pumpAndSettle();
    expect(find.text('SCANNER LE RETRAIT'), findsOneWidget);
    expect(find.text('Retrait à vérifier'), findsOneWidget);
    expect(find.textContaining('Retrait à confirmer avant :'), findsOneWidget);
    expect(find.text('NON LIVRÉE'), findsNothing);
    expect(find.text('REJETER LA LIVRAISON'), findsOneWidget);
    final livree = find.widgetWithText(FilledButton, 'MARQUER COMME LIVRÉE');
    expect(tester.widget<FilledButton>(livree).onPressed, isNull);
    retraitConfirme = true;
    await tester.tap(find.byTooltip('Actualiser'));
    await tester.pumpAndSettle();
    expect(find.text('SCANNER LE RETRAIT'), findsNothing);
    expect(find.text('NON LIVRÉE'), findsOneWidget);
    expect(tester.widget<FilledButton>(livree).onPressed, isNotNull);
    expect(find.textContaining('À livrer avant :'), findsOneWidget);
  });

  testWidgets('une non-livraison peut être signalée après le retrait', (
    tester,
  ) async {
    retraitConfirme = true;
    nonLivrees.clear();
    await tester.pumpWidget(const MaterialApp(home: LivreurPage()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('NON LIVRÉE'));
    await tester.tap(find.text('NON LIVRÉE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Article manquant');
    await tester.tap(find.text('ENVOYER'));
    await tester.pumpAndSettle();
    expect(nonLivrees, [
      {
        'p_commande_id': 'commande',
        'p_livree': false,
        'p_motif': 'Article manquant',
      },
    ]);
  });

  testWidgets(
    'un rejet après retrait demande le retour et signale la suspension',
    (tester) async {
      retraitConfirme = true;
      rejetSuspendu = true;
      rejets.clear();
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home: LivreurPage()));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('REJETER LA LIVRAISON'));
      await tester.tap(find.text('REJETER LA LIVRAISON'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Rapportez tous les articles'),
        findsOneWidget,
      );
      await tester.tap(find.text('REJETER'));
      await tester.pumpAndSettle();
      expect(rejets, [
        {'p_commande_id': 'commande'},
      ]);
      expect(
        find.textContaining('Votre accès aux livraisons est suspendu'),
        findsOneWidget,
      );
    },
  );
}
