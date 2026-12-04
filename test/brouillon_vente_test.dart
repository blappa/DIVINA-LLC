import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/supabase_service.dart';
import 'package:divina_shopping/vendeuse.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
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
  var conflit = true;
  final requetes = <Map<String, dynamic>>[];
  var lectures = 0;
  var nombreBrouillons = 0;
  var erreurComptage = false;
  var roleCreation = 'VENDEUR';
  var suppressionEnCours = false;
  var erreurSuppressionPhotos = false;
  final etapesSuppression = <String>[];
  final photosASupprimer = <String>[];

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        if (request.url.path == '/rest/v1/rpc/supprimer_brouillon_vente') {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          expect(params['p_id'], 'draft-id');
          etapesSuppression.add(
            params['p_finaliser'] == true ? 'fin' : 'début',
          );
          suppressionEnCours = true;
          return http.Response('', 204, request: request);
        }
        if (request.url.path == '/storage/v1/object/list/brouillons-vente') {
          expect(jsonDecode(request.body)['prefix'], 'draft-id');
          etapesSuppression.add('liste');
          return http.Response(
            jsonEncode([
              for (final nom in photosASupprimer) {'id': nom, 'name': nom},
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/storage/v1/object/brouillons-vente' &&
            request.method == 'DELETE') {
          etapesSuppression.add('photos');
          if (erreurSuppressionPhotos) {
            return http.Response('{"message":"refusé"}', 403, request: request);
          }
          expect(jsonDecode(request.body)['prefixes'], [
            for (final nom in photosASupprimer) 'draft-id/$nom',
          ]);
          final reponse = [
            for (final nom in photosASupprimer) {'id': nom, 'name': nom},
          ];
          photosASupprimer.clear();
          return http.Response(
            jsonEncode(reponse),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/commandes_vente' ||
            request.url.path == '/rest/v1/rpc/get_suivi_commandes_vente' ||
            request.url.path ==
                '/rest/v1/rpc/get_notifications_approvisionnement' ||
            request.url.path == '/rest/v1/rpc/get_notifications_employe') {
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path ==
            '/storage/v1/object/brouillons-vente/draft-id/photo.jpg') {
          if (request.method == 'POST') {
            expect(
              request.headers['content-type'],
              startsWith('multipart/form-data;'),
            );
            expect(request.headers['x-upsert'], 'false');
            expect(request.body, contains('content-type: image/jpeg'));
            expect(request.body, contains(String.fromCharCodes([1, 2, 3])));
            return http.Response(
              jsonEncode({'Key': 'brouillons-vente/draft-id/photo.jpg'}),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          expect(request.method, 'GET');
          return http.Response.bytes(
            [1, 2, 3],
            200,
            request: request,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        if (request.url.path == '/rest/v1/brouillons_vente') {
          if (request.method == 'HEAD') {
            expect(request.url.queryParameters['commande_id'], 'is.null');
            expect(request.headers['prefer'], contains('count=exact'));
            if (erreurComptage) {
              return http.Response('', 403, request: request);
            }
            return http.Response(
              '',
              200,
              request: request,
              headers: {'content-range': '*/$nombreBrouillons'},
            );
          }
          lectures++;
          return http.Response(
            jsonEncode([
              {
                'id': 'draft-id',
                'version': lectures,
                'reference': 'BR-TEST',
                'role_creation': roleCreation,
                'suppression_en_cours': suppressionEnCours,
                'modifie_le': '2026-12-01T10:00:00Z',
                'donnees': {
                  'client': 'Client',
                  'telephone': '',
                  'adresse': 'Adresse',
                  'frais_livraison': 0,
                  'assignees': [],
                  'lignes': [
                    {'code': '123', 'quantite': 1},
                  ],
                },
              },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.url.path, '/rest/v1/rpc/sauver_brouillon_vente');
        requetes.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (conflit) {
          return http.Response(
            jsonEncode({
              'code': '40001',
              'message': 'Le brouillon a été modifié. Actualisez-le',
            }),
            409,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (requetes.last['p_id'] == null) nombreBrouillons++;
        return http.Response(
          jsonEncode({
            'id': 'draft-id',
            'reference': 'BR-TEST',
            'version': ((requetes.last['p_version'] as int?) ?? 0) + 1,
          }),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  testWidgets('saving a draft preserves owner prices and reports a conflict', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    final brouillon = {
      'id': 'draft-id',
      'version': 2,
      'role_creation': 'PROPRIETAIRE',
      'donnees': {
        'client': 'Client',
        'telephone': '',
        'adresse': 'Adresse',
        'frais_livraison': 50,
        'assignees': ['employee-id'],
        'lignes': [
          {
            'code': '123',
            'quantite': 2,
            'prix_unitaire': 600,
            'photo_proposition': 'draft-id/offre.jpg',
            'photo_selection_client': 'draft-id/retour.jpg',
          },
        ],
      },
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (_) => NouvelleCommandeVentePage(
                    role: 'GESTIONNAIRE',
                    brouillon: brouillon,
                  ),
                ),
              ),
              child: const Text('Ouvrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajouter une unité'));
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER EN BROUILLON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Le brouillon a été modifié'), findsOneWidget);
    expect(find.text('MODIFIER LE BROUILLON'), findsOneWidget);
    expect(requetes.single['p_id'], 'draft-id');
    expect(requetes.single['p_version'], 2);
    final donnees = requetes.single['p_donnees'] as Map<String, dynamic>;
    expect(donnees['assignees'], ['employee-id']);
    expect(donnees['lignes'], [
      {
        'code': '123',
        'quantite': 3,
        'prix_unitaire': 600,
        'photo_proposition': 'draft-id/offre.jpg',
        'photo_selection_client': 'draft-id/retour.jpg',
      },
    ]);
    expect(donnees['selection_client_confirmee'], false);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    brouillon['version'] = 3;
    conflit = false;
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER EN BROUILLON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    expect(find.text('Ouvrir'), findsOneWidget);
    expect(requetes.length, 2);
    expect(requetes.last['p_version'], 3);
  });

  testWidgets('refreshes the draft list after returning from the editor', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    expect(lectures, 1);
    await tester.tap(find.text('BR-TEST · Client'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(lectures, 2);
  });

  testWidgets(
    'shows the draft count and keeps an unbadged envelope when empty',
    (tester) async {
      nombreBrouillons = 2;
      erreurComptage = false;
      await tester.pumpWidget(
        const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();
      var badge = tester.widget<Badge>(find.byType(Badge));
      expect(badge.isLabelVisible, isTrue);
      expect(badge.backgroundColor, Colors.red);
      expect(find.text('2'), findsOneWidget);

      await tester.tap(find.byTooltip('Brouillons'));
      await tester.pumpAndSettle();
      nombreBrouillons = 0;
      await tester.pageBack();
      await tester.pumpAndSettle();
      badge = tester.widget<Badge>(find.byType(Badge));
      expect(badge.isLabelVisible, isFalse);
      expect(find.byIcon(Icons.drafts_outlined), findsOneWidget);

      nombreBrouillons = 1;
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('1'), findsOneWidget);

      erreurComptage = true;
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('!'), findsOneWidget);
      expect(
        find.byTooltip('Brouillons : nombre indisponible'),
        findsOneWidget,
      );
      erreurComptage = false;
    },
    skip: !const bool.fromEnvironment('BROUILLONS_VENTE'),
  );

  testWidgets(
    'new order shows the personal draft notification and opens drafts',
    (tester) async {
      nombreBrouillons = 1;
      erreurComptage = false;
      await tester.pumpWidget(
        const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Brouillons'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      await tester.tap(find.byTooltip('Brouillons'));
      await tester.pumpAndSettle();
      expect(find.text('BR-TEST · Client'), findsOneWidget);
      nombreBrouillons = 0;
      await tester.pageBack();
      await tester.pumpAndSettle();
      final badge = tester.widget<Badge>(find.byType(Badge));
      expect(badge.isLabelVisible, isFalse);
    },
    skip: !const bool.fromEnvironment('BROUILLONS_VENTE'),
  );

  testWidgets('seller menu opens a newly saved draft and refreshes its count', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const connectivity = MethodChannel(
      'dev.fluttercommunity.plus/connectivity_status',
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    final oldProducts = Donnees.produits;
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    nombreBrouillons = 0;
    erreurComptage = false;
    conflit = false;
    addTearDown(() {
      Donnees.produits = oldProducts;
      conflit = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });

    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Menu').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Mes brouillons'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Mes brouillons'), findsOneWidget);
    expect(find.text('0'), findsNothing);

    await tester.tap(find.text('PLACER UNE COMMANDE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Client');
    await tester.enterText(find.byType(TextFormField).at(2), 'Adresse');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article test').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER EN BROUILLON'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(NouvelleCommandeVentePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    expect(find.text('Mes brouillons'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.text('Mes brouillons'));
    await tester.pumpAndSettle();
    expect(find.text('BR-TEST · Client'), findsOneWidget);
    nombreBrouillons = 0;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('1'), findsNothing);
    erreurComptage = true;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('Nombre indisponible'), findsOneWidget);
    expect(find.text('!'), findsOneWidget);
    erreurComptage = false;
    expect(tester.takeException(), isNull);
  }, skip: !const bool.fromEnvironment('BROUILLONS_VENTE'));

  test(
    'deletes draft photos before finalizing and can retry a failure',
    () async {
      etapesSuppression.clear();
      photosASupprimer.addAll(['offre.jpg', 'retour.jpg']);
      erreurSuppressionPhotos = true;
      await expectLater(
        Supa.supprimerBrouillonVente(id: 'draft-id', version: 1),
        throwsA(isA<StorageException>()),
      );
      expect(etapesSuppression, ['début', 'liste', 'photos']);
      expect(suppressionEnCours, isTrue);
      erreurSuppressionPhotos = false;
      etapesSuppression.clear();
      await Supa.supprimerBrouillonVente(id: 'draft-id', version: 1);
      expect(etapesSuppression, ['début', 'liste', 'photos', 'liste', 'fin']);
      expect(photosASupprimer, isEmpty);
      suppressionEnCours = false;
    },
  );

  testWidgets('creator can delete an old draft after a role change', (
    tester,
  ) async {
    roleCreation = 'PROPRIETAIRE';
    addTearDown(() => roleCreation = 'VENDEUR');
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('BR-TEST · Client'), findsOneWidget);
    expect(find.byTooltip('Supprimer le brouillon'), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Supprimer le brouillon'), findsOneWidget);
    etapesSuppression.clear();
    await tester.tap(find.byTooltip('Supprimer le brouillon'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Les photos du catalogue'), findsOneWidget);
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(etapesSuppression, isEmpty);
    await tester.tap(find.byTooltip('Supprimer le brouillon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(etapesSuppression, ['début', 'liste', 'fin']);
    expect(find.text('Brouillon supprimé.'), findsOneWidget);
    suppressionEnCours = false;
  });

  testWidgets('interrupted deletion can be retried without opening the draft', (
    tester,
  ) async {
    suppressionEnCours = true;
    addTearDown(() => suppressionEnCours = false);
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Suppression incomplète : réessayez.'), findsOneWidget);
    expect(find.byTooltip('Supprimer le brouillon'), findsOneWidget);
    await tester.tap(find.text('BR-TEST · Client'));
    await tester.pumpAndSettle();
    expect(find.byType(NouvelleCommandeVentePage), findsNothing);
  });

  test('uploads and downloads draft photos from the private bucket', () async {
    final uploaded = await Supa.televerserPhotoBrouillon(
      chemin: 'draft-id/photo.jpg',
      contenu: Uint8List.fromList([1, 2, 3]),
    );
    expect(uploaded, 'brouillons-vente/draft-id/photo.jpg');
    expect(await Supa.telechargerPhotoBrouillon('draft-id/photo.jpg'), [
      1,
      2,
      3,
    ]);
  });
}
