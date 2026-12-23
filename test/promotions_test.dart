import 'dart:convert';

import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/galerie_articles.dart';
import 'package:divina_shopping/heure_cameroun.dart';
import 'package:divina_shopping/photo_commande.dart';
import 'package:divina_shopping/promotions.dart';
import 'package:divina_shopping/vendeuse.dart' show ScannerPage;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

class _SelecteurPhotoTest extends ImagePickerPlatform {
  XFile? photo;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => photo;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enregistrements = <Map<String, dynamic>>[];
  var avecPromotions = false;
  var prixVenteCatalogue = 1000;
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _StockageTest(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        Object? response;
        switch (request.url.path) {
          case '/rest/v1/promotions':
            if (!(request.url.queryParameters['select'] ?? '').contains(
              'article:articles!promotions_article_id_fkey(nom)',
            )) {
              return http.Response(
                jsonEncode({
                  'code': 'PGRST201',
                  'message': 'Relation articles ambiguë',
                }),
                300,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            response = avecPromotions
                ? [
                    {
                      'id': 'simple',
                      'article_id': 'id-a',
                      'titre': 'Promotion individuelle',
                      'actif': true,
                      'remise_pourcentage': 10,
                      'article': {'nom': 'Article A'},
                      'promotion_articles': [
                        {
                          'article_id': 'id-a',
                          'article': {'nom': 'Article A'},
                        },
                      ],
                    },
                    {
                      'id': 'groupe',
                      'article_id': 'id-a',
                      'titre': 'Promotion groupée',
                      'actif': true,
                      'remise_pourcentage': 20,
                      'article': {'nom': 'Article A'},
                      'promotion_articles': [
                        {
                          'article_id': 'id-a',
                          'article': {'nom': 'Article A'},
                        },
                        {
                          'article_id': 'id-b',
                          'article': {'nom': 'Article B'},
                        },
                      ],
                    },
                    {
                      'id': 'globale',
                      'article_id': null,
                      'titre': 'Promotion globale',
                      'actif': true,
                      'remise_pourcentage': 5,
                      'article': null,
                      'promotion_articles': [],
                    },
                  ]
                : [];
          case '/rest/v1/articles':
            response = [
              {'id': 'id-a', 'code': 'A', 'nom': 'Article A', 'actif': true},
              {'id': 'id-b', 'code': 'B', 'nom': 'Article B', 'actif': true},
              {'id': 'id-c', 'code': 'C', 'nom': 'Article C', 'actif': true},
            ];
          case '/rest/v1/rpc/get_articles_localisation':
            response = [
              for (final (code, nom) in [
                ('A', 'Article A'),
                ('B', 'Article B'),
                ('C', 'Article C'),
              ])
                if (request.url.queryParameters['code'] == null ||
                    request.url.queryParameters['code'] == 'eq.$code')
                  {
                    'code': code,
                    'nom': nom,
                    'prix_vente': prixVenteCatalogue,
                    'prix_achat': 400,
                    'quantite': 5,
                    'categorie': 'Divers',
                    'fournisseur_localisation': 'CAMEROUN',
                    'image_url': 'https://example.invalid/$code.jpg',
                  },
            ];
          case '/rest/v1/rpc/get_photos_article':
            response = [
              {'chemin': 'https://example.invalid/1.jpg', 'principale': true},
              {'chemin': 'https://example.invalid/2.jpg', 'principale': false},
            ];
          case '/rest/v1/rpc/enregistrer_promotion_articles':
            enregistrements.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            response = 'promotion-id';
          default:
            throw StateError('Requête inattendue : ${request.url.path}');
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

  testWidgets('charge les promotions individuelles, groupées et globales', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecPromotions = true;
    addTearDown(() => avecPromotions = false);
    await tester.pumpWidget(
      const MaterialApp(home: PromotionsPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Promotion individuelle'), findsOneWidget);
    expect(find.text('Article A'), findsOneWidget);
    expect(find.text('2 articles'), findsOneWidget);
    expect(find.text('Tous les articles'), findsOneWidget);
    expect(find.textContaining('Impossible de charger'), findsNothing);
  });

  testWidgets('ferme la fenêtre depuis un navigateur imbriqué', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecPromotions = true;
    addTearDown(() => avecPromotions = false);
    await tester.pumpWidget(
      MaterialApp(
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => const PromotionsPage(role: 'GESTIONNAIRE'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 articles'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tap(find.byTooltip('FERMER'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(PromotionsPage), findsOneWidget);
    await tester.tap(find.text('2 articles'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('affiche la remise calculée et garde le prix zéro sûr', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecPromotions = true;
    addTearDown(() {
      avecPromotions = false;
      prixVenteCatalogue = 1000;
    });
    await tester.pumpWidget(
      const MaterialApp(home: PromotionsPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 articles'));
    await tester.pumpAndSettle();
    expect(find.text('800 FCFA'), findsNWidgets(2));
    expect(find.text('-20%'), findsNWidgets(2));
    await tester.tap(find.byTooltip('FERMER'));
    await tester.pumpAndSettle();
    prixVenteCatalogue = 0;
    await tester.tap(find.byTooltip('Actualiser'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 articles'));
    await tester.pumpAndSettle();
    expect(find.text('0 FCFA'), findsWidgets);
    expect(find.text('-20%'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('ferme le panneau des promotions sur ordinateur', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecPromotions = true;
    addTearDown(() => avecPromotions = false);
    await tester.pumpWidget(
      const MaterialApp(home: PromotionsPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 articles'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('FERMER'));
    await tester.pumpAndSettle();
    expect(find.text('Aucune promotion sélectionnée.'), findsOneWidget);
    expect(find.byType(PromotionsPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final role in ['PROPRIETAIRE', 'GESTIONNAIRE']) {
    testWidgets(
      'consulte les articles de la promotion en lecture seule ($role)',
      (tester) async {
        tester.view.physicalSize = const Size(320, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        avecPromotions = true;
        addTearDown(() => avecPromotions = false);
        await tester.pumpWidget(MaterialApp(home: PromotionsPage(role: role)));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('2 articles'));
        await tester.tap(find.text('2 articles'));
        await tester.pumpAndSettle();
        final dialogue = find.byKey(const ValueKey('groupe'));
        expect(find.byType(Dialog), findsOneWidget);
        expect(
          find.descendant(of: dialogue, matching: find.text('Article A')),
          findsOneWidget,
        );
        await tester.drag(
          find.descendant(of: dialogue, matching: find.byType(ListView)),
          const Offset(0, -180),
        );
        await tester.pumpAndSettle();
        expect(
          find.descendant(of: dialogue, matching: find.text('Article B')),
          findsOneWidget,
        );
        expect(
          find.descendant(of: dialogue, matching: find.text('Article C')),
          findsNothing,
        );
        expect(
          find.descendant(
            of: dialogue,
            matching: find.byType(CheckboxListTile),
          ),
          findsNothing,
        );
        final recherche = find.widgetWithText(
          TextField,
          'Rechercher par nom ou code',
        );
        await tester.enterText(recherche, 'article b');
        await tester.pump();
        expect(
          find.descendant(of: dialogue, matching: find.text('Article A')),
          findsNothing,
        );
        expect(
          find.descendant(of: dialogue, matching: find.text('Article B')),
          findsOneWidget,
        );
        await tester.enterText(recherche, 'introuvable');
        await tester.pump();
        expect(find.text('Aucun article trouvé.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('ouvre les promotions individuelles et globales', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecPromotions = true;
    addTearDown(() => avecPromotions = false);
    await tester.pumpWidget(
      const MaterialApp(home: PromotionsPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article A'));
    await tester.pumpAndSettle();
    var dialogue = find.byKey(const ValueKey('simple'));
    expect(find.byType(Dialog), findsOneWidget);
    expect(
      find.descendant(of: dialogue, matching: find.text('Article A')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialogue, matching: find.text('Article B')),
      findsNothing,
    );
    await tester.tap(find.byTooltip('FERMER'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tous les articles'));
    await tester.pumpAndSettle();
    dialogue = find.byKey(const ValueKey('globale'));
    expect(
      find.descendant(of: dialogue, matching: find.text('Article A')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialogue, matching: find.text('Article B')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialogue, matching: find.text('Article C')),
      findsOneWidget,
    );
  });

  testWidgets('le scan et la photo cherchent seulement dans la promotion', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecPromotions = true;
    addTearDown(() => avecPromotions = false);
    final ancienSelecteur = ImagePickerPlatform.instance;
    final selecteur = _SelecteurPhotoTest();
    const canauxScanner = [
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/event'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/deviceOrientation'),
    ];
    for (final canal in canauxScanner) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        canal,
        (appel) async => appel.method == 'state'
            ? 0
            : (appel.method == 'request' ? false : null),
      );
    }
    addTearDown(() {
      for (final canal in canauxScanner) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          canal,
          null,
        );
      }
    });
    ImagePickerPlatform.instance = selecteur;
    addTearDown(() => ImagePickerPlatform.instance = ancienSelecteur);
    await tester.pumpWidget(
      const MaterialApp(home: PromotionsPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 articles'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Scanner un code-barres'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(ScannerPage))).pop('C');
    await tester.pumpAndSettle();
    expect(find.text('Article introuvable pour le code C.'), findsOneWidget);
    await tester.tap(find.byTooltip('Scanner un code-barres'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(ScannerPage))).pop('B');
    await tester.pumpAndSettle();
    final dialogue = find.byKey(const ValueKey('groupe'));
    expect(find.byType(Dialog), findsOneWidget);
    expect(
      find.descendant(of: dialogue, matching: find.text('Article A')),
      findsNothing,
    );
    expect(
      find.descendant(of: dialogue, matching: find.text('Article B')),
      findsOneWidget,
    );
    selecteur.photo = XFile.fromData(
      photoAvecCodeBarres(
        Uint8List.fromList(img.encodeJpg(img.Image(width: 720, height: 480))),
        'A',
      ),
      name: 'article.jpg',
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Choisir dans la galerie'));
      for (var i = 0; i < 120; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
        final champ = tester.widget<TextField>(
          find.widgetWithText(TextField, 'Rechercher par nom ou code'),
        );
        if (champ.controller!.text == 'A') break;
      }
    });
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: dialogue, matching: find.text('Article A')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialogue, matching: find.text('Article B')),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 5));
    selecteur.photo = XFile.fromData(
      photoAvecCodeBarres(
        Uint8List.fromList(img.encodeJpg(img.Image(width: 720, height: 480))),
        'C',
      ),
      name: 'hors-promotion.jpg',
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Choisir dans la galerie'));
      for (var i = 0; i < 120; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
        if (find
            .text('Article C non disponible dans ce catalogue.')
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
    });
    await tester.pumpAndSettle();
    expect(
      find.text('Article C non disponible dans ce catalogue.'),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialogue, matching: find.text('Article A')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'sélectionne plusieurs articles et expose les modes de recherche',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(home: PromotionsPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('NOUVELLE PROMOTION'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Titre de la promotion'),
        'Promotion groupée',
      );
      await tester.tap(find.text('Tous les articles'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Achat : 400 FCFA'), findsWidgets);
      expect(find.textContaining('Vente : 1000 FCFA'), findsWidgets);
      expect(find.textContaining('Disponible : 5'), findsWidgets);
      expect(find.byTooltip('Scanner un code-barres'), findsOneWidget);
      await tester.tap(find.byTooltip('Rechercher par photo'));
      await tester.pumpAndSettle();
      expect(find.text('Prendre une photo'), findsOneWidget);
      expect(find.text('Choisir dans la galerie'), findsOneWidget);
      Navigator.of(tester.element(find.text('Prendre une photo'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Article A'));
      await tester.tap(find.text('Article B'));
      await tester.pumpAndSettle();
      expect(find.text('2 article(s) sélectionné(s)'), findsOneWidget);
      await tester.ensureVisible(find.text('ENREGISTRER'));
      await tester.tap(find.text('ENREGISTRER'));
      await tester.pumpAndSettle();
      expect(enregistrements.single['p_article_ids'], ['id-a', 'id-b']);
      expect(
        DateTime.parse(enregistrements.single['p_debut'] as String),
        debutJourCameroun(DateTime.now()),
      );
      expect(
        DateTime.parse(enregistrements.single['p_fin'] as String),
        debutJourCameroun(
          DateTime.now(),
        ).add(const Duration(days: 8) - const Duration(seconds: 1)),
      );
    },
  );

  testWidgets('le sélecteur reste utilisable sur un téléphone', (tester) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: PromotionsPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('NOUVELLE PROMOTION'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Tous les articles'));
    await tester.tap(find.text('Tous les articles'));
    await tester.pumpAndSettle();
    expect(find.text('Article A'), findsOneWidget);
    expect(find.byTooltip('Rechercher par photo'), findsOneWidget);
  });

  testWidgets(
    'la liste est visible et la photo ouvre la galerie sans sélectionner',
    (tester) async {
      tester.view.physicalSize = const Size(460, 493);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(home: PromotionsPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('NOUVELLE PROMOTION'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tous les articles'));
      await tester.pumpAndSettle();
      final article = find.text('Article A');
      expect(article, findsOneWidget);
      expect(tester.getCenter(article).dy, lessThan(400));
      await tester.tap(find.byType(ArticleImage).first);
      await tester.pumpAndSettle();
      expect(find.byType(GalerieArticlePage), findsOneWidget);
      expect(find.text('1 / 2 · Pincez pour zoomer'), findsOneWidget);
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 2 · Pincez pour zoomer'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('0 article(s) sélectionné(s)'), findsOneWidget);
      await tester.tap(article);
      await tester.pumpAndSettle();
      expect(find.text('1 article(s) sélectionné(s)'), findsOneWidget);
    },
  );
}
