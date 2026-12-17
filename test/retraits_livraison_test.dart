import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/retraits_livraison.dart';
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
  var scannes = 0;
  var confirme = false;
  var estLivreur = true;
  var erreurScan = false;
  var appelsConfirmation = 0;
  var retourConfirme = false;
  var appelsRetour = 0;
  final codes = <String>[];

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        final params = request.body.isEmpty || request.body == 'null'
            ? <String, dynamic>{}
            : jsonDecode(request.body) as Map<String, dynamic>;
        if (request.url.path == '/rest/v1/rpc/get_retraits_livraison') {
          return http.Response(
            jsonEncode(
              retourConfirme
                  ? []
                  : [
                      {
                        'type': 'RETOUR',
                        'commande_id': 'commande',
                        'reference': 'CV-TEST',
                        'livreur': 'Livreur Test',
                        'lignes': [
                          {'code': '123', 'produit': 'Article', 'quantite': 2},
                          {'code': '456', 'produit': 'Autre', 'quantite': 1},
                        ],
                      },
                    ],
            ),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.url.path == '/rest/v1/rpc/confirmer_retour_livraison') {
          expect(params['p_commande_id'], 'commande');
          appelsRetour++;
          retourConfirme = true;
          return http.Response(
            '{}',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_retrait_livraison') {
          expect(params['p_commande_id'], 'commande');
          return http.Response(
            jsonEncode({
              'reference': 'CV-TEST',
              'livreur': 'Livreur Test',
              'confirme_le': confirme ? '2026-01-01T10:00:00Z' : null,
              'peut_scanner': estLivreur && !confirme,
              'peut_confirmer': !estLivreur && !confirme,
              'lignes': [
                {
                  'code': '123',
                  'produit': 'Article',
                  'quantite': 2,
                  'scannes': scannes,
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.url.path == '/rest/v1/rpc/scanner_retrait_livraison') {
          codes.add(params['p_code'] as String);
          if (erreurScan) {
            return http.Response(
              jsonEncode({'message': 'Article inconnu', 'code': '22023'}),
              400,
              headers: {'content-type': 'application/json'},
              request: request,
            );
          }
          scannes++;
          return http.Response(
            '{}',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        if (request.url.path == '/rest/v1/rpc/confirmer_retrait_livraison') {
          appelsConfirmation++;
          confirme = true;
          return http.Response(
            '{}',
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }
        throw StateError('Requête inattendue : ${request.url.path}');
      }),
    );
  });

  setUp(() {
    scannes = 0;
    confirme = false;
    estLivreur = true;
    erreurScan = false;
    appelsConfirmation = 0;
    retourConfirme = false;
    appelsRetour = 0;
    codes.clear();
  });

  testWidgets('le livreur scanne chaque exemplaire et voit sa progression', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: RetraitLivraisonPage(
          commandeId: 'commande',
          ouvrirScanner: (_) async => '123',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('0/2 scannés'), findsOneWidget);
    expect(find.text('CONFIRMER LA REMISE AU LIVREUR'), findsNothing);
    await tester.tap(find.text('SCANNER UN ARTICLE'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1/2 scannés'), findsOneWidget);
    await tester.tap(find.text('SCANNER UN ARTICLE'));
    await tester.pumpAndSettle();
    expect(find.textContaining('2/2 scannés'), findsOneWidget);
    expect(codes, ['123', '123']);
    expect(find.textContaining('Un employé de la boutique'), findsOneWidget);
  });

  testWidgets('le livreur voit le stock et le prix de vente actuels', (
    tester,
  ) async {
    Donnees.produits = [Produit('123', 'Article', 120, 5, 'Test', 70)];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(
      const MaterialApp(home: RetraitLivraisonPage(commandeId: 'commande')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Stock : 5 · Vente : 120 FCFA'), findsOneWidget);
    expect(find.textContaining('Achat :'), findsNothing);
  });

  testWidgets('le personnel confirme seulement après tous les scans', (
    tester,
  ) async {
    estLivreur = false;
    await tester.pumpWidget(
      const MaterialApp(home: RetraitLivraisonPage(commandeId: 'commande')),
    );
    await tester.pumpAndSettle();
    final bouton = find.widgetWithText(
      FilledButton,
      'CONFIRMER LA REMISE AU LIVREUR',
    );
    expect(tester.widget<FilledButton>(bouton).onPressed, isNull);
    scannes = 2;
    await tester.tap(find.byTooltip('Actualiser'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(bouton).onPressed, isNotNull);
    await tester.tap(bouton);
    await tester.pumpAndSettle();
    expect(find.textContaining('quatre heures'), findsOneWidget);
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(appelsConfirmation, 1);
    expect(
      find.text('Retrait confirmé : vous pouvez partir livrer.'),
      findsOneWidget,
    );
  });

  testWidgets('une erreur de scan ne modifie pas le compteur', (tester) async {
    erreurScan = true;
    await tester.pumpWidget(
      MaterialApp(
        home: RetraitLivraisonPage(
          commandeId: 'commande',
          ouvrirScanner: (_) async => 'AUTRE',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('SCANNER UN ARTICLE'));
    await tester.pumpAndSettle();
    expect(find.textContaining('0/2 scannés'), findsOneWidget);
    expect(find.textContaining('Scan non confirmé'), findsOneWidget);
  });

  testWidgets('le propriétaire confirme le retour en un clic', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RetraitsLivraisonPage()));
    await tester.pumpAndSettle();
    expect(
      find.text('Article · 2 × 123'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .toList()
          .toString(),
    );
    await tester.tap(find.text('RETOUR CONFIRMÉ'));
    await tester.pumpAndSettle();
    expect(appelsRetour, 1);
    expect(find.text('Aucun retrait en attente.'), findsOneWidget);
  });

  testWidgets('recherche les articles du retour sans changer la confirmation', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: RetraitsLivraisonPage()));
    await tester.pumpAndSettle();
    final recherche = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(recherche, '456');
    await tester.pump();
    expect(find.text('Autre · 1 × 456'), findsOneWidget);
    expect(find.text('Article · 2 × 123'), findsNothing);
    await tester.enterText(recherche, 'inexistant');
    await tester.pump();
    expect(find.text('Aucun article trouvé.'), findsOneWidget);
    await tester.enterText(recherche, '');
    await tester.pump();
    expect(find.text('Article · 2 × 123'), findsOneWidget);
    expect(find.text('Autre · 1 × 456'), findsOneWidget);
    await tester.tap(find.text('RETOUR CONFIRMÉ'));
    await tester.pumpAndSettle();
    expect(appelsRetour, 1);
  });
}
