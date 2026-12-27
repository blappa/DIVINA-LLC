import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/articles_stock.dart';
import 'package:divina_shopping/galerie_articles.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _SelecteurTest extends ImagePickerPlatform {
  List<XFile> selection = [];

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => selection;
}

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> setItem({required String key, required String value}) async {}
  @override
  Future<void> removeItem({required String key}) async {}
}

Uint8List _photoTest() =>
    Uint8List.fromList(img.encodePng(img.Image(width: 2, height: 2)));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final photos = <String>[];
  final actions = <String>[];
  final televersements = <String>[];
  String? photoPrincipale;
  final selecteur = _SelecteurTest();
  var echecAjout = 0;
  var nombreAjouts = 0;
  var chargementsGalerie = 0;
  setUpAll(() async {
    ImagePickerPlatform.instance = selecteur;
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        Object? response;
        if (request.url.path == '/rest/v1/rpc/get_photos_article') {
          chargementsGalerie++;
          response = photos
              .map(
                (photo) => {
                  'chemin': photo,
                  'principale': photo == photoPrincipale,
                },
              )
              .toList();
        } else if (request.url.path == '/rest/v1/rpc/gerer_photo_article') {
          final data = jsonDecode(request.body) as Map<String, dynamic>;
          actions.add(data['p_action'] as String);
          if (data['p_action'] == 'ajouter') {
            photos.add(data['p_chemin'] as String);
            if (photoPrincipale == null || !photos.contains(photoPrincipale)) {
              photoPrincipale = data['p_chemin'] as String;
            }
            nombreAjouts++;
            if (nombreAjouts == echecAjout) {
              throw http.ClientException('Réponse perdue', request.url);
            }
          }
          if (data['p_action'] == 'retirer') {
            photos.remove(data['p_chemin']);
            if (photoPrincipale == data['p_chemin']) {
              photoPrincipale = photos.firstOrNull;
            }
          }
          if (data['p_action'] == 'principale') {
            photoPrincipale = data['p_chemin'] as String;
          }
          response = photoPrincipale;
        } else if (request.url.path ==
            '/rest/v1/rpc/reordonner_photos_article') {
          final data = jsonDecode(request.body) as Map<String, dynamic>;
          actions.add('reordonner');
          final ordre = List<String>.from(data['p_chemins'] as List);
          photos
            ..clear()
            ..addAll(ordre);
          response = ordre.length;
        } else if (request.url.path.startsWith(
          '/storage/v1/object/divina-images/',
        )) {
          final chemin = request.url.path.substring(
            '/storage/v1/object/divina-images/'.length,
          );
          televersements.add(chemin);
          response = {'Key': 'divina-images/$chemin'};
        } else if (request.url.path.startsWith(
          '/storage/v1/object/sign/divina-images/',
        )) {
          response = {'signedURL': '/image.jpg?token=test'};
        } else if (request.url.path == '/rest/v1/rpc/get_taux_change_usd') {
          response = 600;
        } else if (request.url.path == '/rest/v1/rpc/get_coefficient_vente') {
          response = 3;
        } else if (request.url.path ==
            '/rest/v1/rpc/actualiser_prix_articles_coefficient') {
          final data = jsonDecode(request.body) as Map<String, dynamic>;
          actions.add(
            'taux:${data['p_taux']}, coefficient:${data['p_coefficient']}',
          );
          response = {'modifies': 2, 'sans_usd': 1};
        } else if (request.url.path ==
            '/rest/v1/rpc/get_articles_localisation') {
          response = [];
        } else {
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
    ImagePickerPlatform.instance = selecteur;
    photos
      ..clear()
      ..addAll([
        'https://example.invalid/1.jpg',
        'https://example.invalid/2.jpg',
      ]);
    photoPrincipale = photos.first;
    actions.clear();
    televersements.clear();
    selecteur.selection = [];
    echecAjout = 0;
    nombreAjouts = 0;
    chargementsGalerie = 0;
  });

  testWidgets('la vignette ouvre une galerie consultable sans gestion', (
    tester,
  ) async {
    var parent = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListTile(
            onTap: () => parent = true,
            leading: const ArticleImage(
              chemin: 'https://example.invalid/1.jpg',
              code: '001',
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(ArticleImage));
    await tester.pumpAndSettle();
    expect(parent, isFalse);
    expect(find.byType(InteractiveViewer), findsOneWidget);
    expect(find.text('1 / 2 · Pincez pour zoomer'), findsOneWidget);
    expect(find.text('IMPORTER DES PHOTOS'), findsNothing);
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    expect(find.text('2 / 2 · Pincez pour zoomer'), findsOneWidget);
  });

  testWidgets('ajoute plusieurs photos et permet de choisir la principale', (
    tester,
  ) async {
    selecteur.selection = [
      XFile.fromData(
        _photoTest(),
        mimeType: 'image/jpeg',
        path: 'premiere.jpg',
        name: 'premiere.jpg',
      ),
      XFile.fromData(
        _photoTest(),
        mimeType: 'image/png',
        path: 'deuxieme.png',
        name: 'deuxieme.png',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: GalerieArticlePage(
          code: '001',
          photoInitiale: 'https://example.invalid/1.jpg',
          gestion: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('IMPORTER DES PHOTOS'));
    await tester.pumpAndSettle();
    expect(
      televersements,
      hasLength(2),
      reason: tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(SnackBar),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data)
          .join(),
    );
    expect(actions, ['ajouter', 'ajouter']);
    expect(photos, hasLength(4));
    expect(photos.first, 'https://example.invalid/1.jpg');
    expect(find.text('1 / 4 · Pincez pour zoomer'), findsOneWidget);
    expect(find.text('PHOTO PRINCIPALE'), findsOneWidget);
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DEFINIR PHOTO PRINCIPALE'));
    await tester.pumpAndSettle();
    expect(photoPrincipale, televersements.first);
  });

  testWidgets('signale un ajout partiel et recharge la galerie', (
    tester,
  ) async {
    photos.clear();
    echecAjout = 2;
    final oldProducts = Donnees.produits;
    final produit = Produit('001', 'Article', 900, 2, '', 300);
    Donnees.produits = [produit];
    addTearDown(() => Donnees.produits = oldProducts);
    selecteur.selection = [
      XFile.fromData(
        _photoTest(),
        mimeType: 'image/jpeg',
        path: 'premiere.jpg',
        name: 'premiere.jpg',
      ),
      XFile.fromData(
        _photoTest(),
        mimeType: 'image/jpeg',
        path: 'deuxieme.jpg',
        name: 'deuxieme.jpg',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: GalerieArticlePage(
          code: '001',
          photoInitiale: null,
          gestion: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('IMPORTER DES PHOTOS'));
    await tester.pumpAndSettle();
    expect(find.textContaining('1 photo(s) ajoutée(s).'), findsOneWidget);
    expect(find.textContaining('Vérifiez la galerie'), findsOneWidget);
    expect(find.text('1 / 2 · Pincez pour zoomer'), findsOneWidget);
    expect(produit.imageUrl, photos.first);
  });

  testWidgets('refuse la sélection invalide avant tout téléversement', (
    tester,
  ) async {
    selecteur.selection = [
      XFile.fromData(
        _photoTest(),
        mimeType: 'image/jpeg',
        path: 'image.jpg',
        name: 'image.jpg',
      ),
      XFile.fromData(
        _photoTest(),
        mimeType: 'image/gif',
        path: 'image.gif',
        name: 'image.gif',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: GalerieArticlePage(
          code: '001',
          photoInitiale: null,
          gestion: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('IMPORTER DES PHOTOS'));
    await tester.pumpAndSettle();
    expect(find.textContaining('JPEG, PNG ou WebP'), findsOneWidget);
    expect(televersements, isEmpty);
    expect(actions, isEmpty);
  });

  testWidgets(
    'selectionne plusieurs photos et impose un remplacement avant suppression complete',
    (tester) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      selecteur.selection = [
        XFile.fromData(
          _photoTest(),
          mimeType: 'image/jpeg',
          path: 'remplacement.jpg',
          name: 'remplacement.jpg',
        ),
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: GalerieArticlePage(
            code: '001',
            photoInitiale: 'https://example.invalid/1.jpg',
            gestion: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byType(PageView)));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      await tester.tapAt(tester.getCenter(find.byType(PageView)));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Importez une photo de remplacement'),
        findsOneWidget,
      );
      expect(find.text('SUPPRIMER (2)'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'SUPPRIMER (2)'),
            )
            .onPressed,
        isNull,
      );

      await tester.tap(find.text('IMPORTER DES PHOTOS'));
      await tester.pumpAndSettle();
      expect(find.text('SUPPRIMER (2)'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'SUPPRIMER (2)'),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.text('SUPPRIMER (2)'));
      await tester.pumpAndSettle();

      expect(actions, ['ajouter', 'retirer', 'retirer']);
      expect(photos, hasLength(1));
      expect(photos.single, televersements.single);
      expect(tester.takeException(), isNull);
    },
  );

  for (final (plateforme, scannerVisible) in [
    (TargetPlatform.windows, false),
    (TargetPlatform.android, true),
  ]) {
    testWidgets('scanner articles & stock sur $plateforme', (tester) async {
      final anciennePlateforme = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = plateforme;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = anciennePlateforme;
      });
      await tester.pumpWidget(
        const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byTooltip('Scanner un article'),
        scannerVisible ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('actualise les prix uniquement après un taux valide', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => actualiserPrixArticles(context),
              child: const Text('Actualiser'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Actualiser'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).last, '0');
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(actions, isEmpty);
    expect(find.textContaining('Entrez un taux positif'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).last, '650,5');
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(actions, ['taux:650.5, coefficient:3']);
    expect(find.textContaining('2 article(s) actualisé(s)'), findsOneWidget);
    expect(find.textContaining('1 sans prix USD ignoré(s)'), findsOneWidget);
  });

  testWidgets('une photo retirée ne revient que dans un document historique', (
    tester,
  ) async {
    const ancienne = 'https://example.invalid/ancienne.jpg';
    await tester.pumpWidget(
      const MaterialApp(
        home: GalerieArticlePage(code: '001', photoInitiale: ancienne),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 / 2 · Pincez pour zoomer'), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(
        home: GalerieArticlePage(
          key: ValueKey('historique'),
          code: '001',
          photoInitiale: ancienne,
          conserverPhotoHistorique: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 / 3 · Pincez pour zoomer'), findsOneWidget);
  });

  testWidgets('la galerie publique conserve les choix sans accès interne', (
    tester,
  ) async {
    const premiere = 'photo-1';
    const deuxieme = 'photo-2';
    var selection = <String>[premiere];
    var versionUrl = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                versionUrl++;
                final resultat = await Navigator.push<List<String>>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => GalerieArticlePage(
                      code: null,
                      photoInitiale: premiere,
                      selectionCommande: true,
                      selectionMultipleCommande: true,
                      confirmerSelectionCommande: true,
                      photosPubliques: [
                        PhotoPubliqueGalerie(
                          id: premiere,
                          url:
                              'https://example.invalid/1.jpg?token=$versionUrl',
                        ),
                        PhotoPubliqueGalerie(
                          id: deuxieme,
                          url:
                              'https://example.invalid/2.jpg?token=$versionUrl',
                        ),
                        PhotoPubliqueGalerie(
                          id: premiere,
                          url:
                              'https://example.invalid/1.jpg?token=$versionUrl',
                        ),
                      ],
                      selectionPubliqueInitiale: selection,
                    ),
                  ),
                );
                if (resultat != null) selection = resultat;
              },
              child: const Text('Ouvrir'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    expect(chargementsGalerie, 0);
    expect(
      find.text('1 / 2 · Touchez la photo pour la choisir'),
      findsOneWidget,
    );
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    await tester.tap(find.byType(Checkbox));
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
    await tester.tap(find.byType(Checkbox));
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    expect(selection, [deuxieme]);

    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
    await tester.tap(find.byType(Checkbox));
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    expect(selection, isEmpty);

    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.tap(find.byTooltip('Fermer la galerie'));
    await tester.pumpAndSettle();
    expect(selection, isEmpty);
    expect(chargementsGalerie, 0);
  });

  testWidgets('la galerie publique signale une photo sélectionnée absente', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: GalerieArticlePage(
          code: null,
          photoInitiale: 'photo-1',
          selectionCommande: true,
          selectionMultipleCommande: true,
          confirmerSelectionCommande: true,
          photosPubliques: [
            PhotoPubliqueGalerie(
              id: 'photo-1',
              url: 'https://example.invalid/1.jpg',
            ),
          ],
          selectionPubliqueInitiale: ['photo-supprimee'],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Une photo sélectionnée n’est plus disponible.'),
      findsOneWidget,
    );
    expect(find.text('VALIDER LA SÉLECTION'), findsNothing);
    expect(chargementsGalerie, 0);
  });

  testWidgets('la galerie publique refuse les identifiants ambigus', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: GalerieArticlePage(
          code: null,
          photoInitiale: 'photo-1',
          selectionCommande: true,
          selectionMultipleCommande: true,
          confirmerSelectionCommande: true,
          photosPubliques: [
            PhotoPubliqueGalerie(
              id: 'photo-1',
              url: 'https://example.invalid/1.jpg',
            ),
            PhotoPubliqueGalerie(
              id: 'photo-1',
              url: 'https://example.invalid/2.jpg',
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Photo publique de galerie invalide.'),
      findsOneWidget,
    );
    expect(find.text('VALIDER LA SÉLECTION'), findsNothing);
    expect(chargementsGalerie, 0);
  });

  testWidgets('la galerie publique refuse les chemins de stockage internes', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: GalerieArticlePage(
          code: null,
          photoInitiale: 'photo-1',
          selectionCommande: true,
          selectionMultipleCommande: true,
          confirmerSelectionCommande: true,
          photosPubliques: [
            PhotoPubliqueGalerie(
              id: 'photo-1',
              url: 'articles/prive/photo.jpg',
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Photo publique de galerie invalide.'),
      findsOneWidget,
    );
    expect(find.text('VALIDER LA SÉLECTION'), findsNothing);
    expect(chargementsGalerie, 0);
  });
}
