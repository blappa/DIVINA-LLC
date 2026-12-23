import 'dart:convert';

import 'package:divina_shopping/avatar_profil.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/cadre_navigation.dart';
import 'package:divina_shopping/livreur.dart';
import 'package:divina_shopping/messages_erreur.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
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
  var avecHistorique = false;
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
                'total': 3100,
                'total': 1100,
                'statut': 'EN_COURS',
                'acceptee_le': '2026-12-02T14:00:00Z',
                'livrer_avant': retraitConfirme ? '2026-12-02T18:00:00Z' : null,
                'lignes': [
                  {
                    'code': '123',
                    'produit': 'Article choisi',
                    'quantite': 2,
                    'image_url': 'photo-choisie.jpg',
                  },
                ],
              },
            ];
          case '/rest/v1/rpc/get_historique_livraisons':
            result = avecHistorique
                ? [
                    {
                      'commande_id': 'ancienne',
                      'reference': 'CV-ANCIENNE',
                      'client': 'Ancien client',
                      'frais_livraison': 100,
                      'livree_le': '2026-12-01T10:00:00Z',
                    },
                  ]
                : [];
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

  testWidgets('le cadre global évite le doublon dans la page Livraisons', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: CadreNavigation(
          barre: AppBar(
            actions: [
              const AvatarProfil(),
              IconButton(
                tooltip: 'Déconnexion',
                onPressed: () {},
                icon: const Icon(Icons.logout),
              ),
            ],
          ),
          pageInitiale: (_) => const LivreurPage(role: 'PROPRIETAIRE'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AvatarProfil), findsOneWidget);
    expect(find.byTooltip('Déconnexion'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('le livreur ne peut pas imprimer le reçu de sa livraison', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: LivreurPage()));
    await tester.pumpAndSettle();
    expect(find.text('IMPRIMER LE REÇU PDF'), findsNothing);
  });

  testWidgets('le livreur voit les frais et ouvre les articles sans total', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: LivreurPage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('Total de la commande'), findsNothing);
    expect(
      find.textContaining('Frais de livraison : 100 FCFA'),
      findsOneWidget,
    );
    expect(find.textContaining('accepter de 6 h à 15 h'), findsOneWidget);
    expect(find.textContaining('Article choisi · 2'), findsNothing);
    final bouton = find.text('Voir les articles');
    await tester.ensureVisible(bouton);
    await tester.tap(bouton);
    await tester.pumpAndSettle();
    expect(find.textContaining('Article choisi · 2'), findsOneWidget);
    expect(find.textContaining('1100 FCFA'), findsNothing);
    final photo = tester.widget<ArticleImage>(find.byType(ArticleImage).last);
    expect(photo.chemin, 'photo-choisie.jpg');
    expect(find.text('123'), findsNothing);
    await tester.tap(find.byType(ArticleImage).last);
    await tester.pumpAndSettle();
    expect(find.text('Articles de la commande'), findsOneWidget);
    expect(find.textContaining('Article choisi · 2'), findsOneWidget);
  });

  testWidgets('le livreur recherche et scanne une commande visible', (
    tester,
  ) async {
    avecHistorique = true;
    addTearDown(() => avecHistorique = false);
    await tester.pumpWidget(const MaterialApp(home: LivreurPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'cv-test');
    await tester.pumpAndSettle();
    expect(find.textContaining('CV-TEST'), findsOneWidget);
    expect(find.text('CV-ANCIENNE'), findsNothing);
    await tester.tap(find.byTooltip('Scanner un reçu'));
    await tester.pumpAndSettle();
    tester.widget<MobileScanner>(find.byType(MobileScanner)).onDetect!(
      BarcodeCapture(barcodes: [Barcode(rawValue: 'CV-ANCIENNE')]),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('CV-TEST'), findsNothing);
    final ancienne = find.descendant(
      of: find.byType(ListTile),
      matching: find.text('CV-ANCIENNE'),
    );
    await tester.scrollUntilVisible(
      ancienne,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(ancienne, findsOneWidget);
    expect(find.text('3 100 FCFA'), findsNothing);
  });

  testWidgets('explique une panne DNS et permet de réessayer', (tester) async {
    dnsIndisponible = true;
    retraitConfirme = false;
    addTearDown(() => dnsIndisponible = false);
    await tester.pumpWidget(const MaterialApp(home: LivreurPage()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Vérifiez votre connexion Internet'),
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

  test('explique une panne DNS même lorsque l’erreur est encapsulée', () {
    for (final erreur in [
      Exception("SocketException: Failed host lookup: 'example.invalid'"),
      StateError(
        "Erreur RPC: ClientException with SocketException: Failed host lookup: 'example.invalid'",
      ),
    ]) {
      final message = texteErreur(erreur);
      expect(message, contains('Vérifiez votre connexion Internet'));
      expect(message, isNot(contains('example.invalid')));
      expect(message, isNot(contains('Exception')));
    }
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
    expect(
      find.text('Retrait à confirmer avant : 02/12 17:00'),
      findsOneWidget,
    );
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
    await tester.pumpAndSettle();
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
