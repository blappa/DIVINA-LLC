import 'dart:convert';
import 'dart:io' show Directory;
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/choix_ligne_scan.dart';
import 'package:divina_shopping/reconnaissance_photo.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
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

Finder _champsPrixVente() => find.byWidgetPredicate((widget) {
  if (widget is! TextFormField) return false;
  final cle = widget.key;
  return cle is ObjectKey ||
      (cle is ValueKey<String> && cle.value.startsWith('prix-recu-'));
});

class _SelecteurPhotoTest extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    final image = img.Image(width: 128, height: 128);
    img.fill(image, color: img.ColorRgb8(180, 110, 150));
    return XFile.fromData(
      Uint8List.fromList(img.encodeJpg(image)),
      name: 'test.jpg',
    );
  }
}

class _ReconnaissancePhotoTest extends ReconnaissancePhoto {
  @override
  Future<ResultatReconnaissancePhoto> rechercher(
    Uint8List photo,
    List<Produit> catalogue, {
    void Function(int, int)? progression,
    int? limite = 5,
  }) async =>
      ResultatReconnaissancePhoto([PropositionPhoto(catalogue.first, 0.9)], 0);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const utilisateurId = '00000000-0000-4000-8000-000000000101';
  const proprietaire = {
    'id': 'proprietaire-test',
    'prenom': 'Test',
    'nom': 'Proprietaire',
    'email': 'test@example.invalid',
    'role': 'PROPRIETAIRE',
    'actif': true,
    'date_entree': '2026-01-01',
    'auth_user_id': utilisateurId,
    'groupe_id': null,
  };
  final stocks = <String, int>{};
  final remises = <Map<String, dynamic>>[];
  Map<String, dynamic>? modification;
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => Directory.systemTemp.path,
        );
    stocks.clear();
    remises.clear();
    modification = null;
  });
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
        if (request.url.path == '/auth/v1/token') {
          final payload = base64Url
              .encode(
                utf8.encode(
                  jsonEncode({
                    'sub': utilisateurId,
                    'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                  }),
                ),
              )
              .replaceAll('=', '');
          return http.Response(
            jsonEncode({
              'access_token': 'eyJhbGciOiJub25lIn0.$payload.test',
              'refresh_token': 'refresh-token',
              'token_type': 'bearer',
              'expires_in': 3600,
              'user': {
                'id': utilisateurId,
                'aud': 'authenticated',
                'role': 'authenticated',
                'app_metadata': <String, dynamic>{},
                'user_metadata': <String, dynamic>{},
                'created_at': '2026-01-01T00:00:00Z',
              },
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path ==
            '/rest/v1/rpc/modifier_commande_vente_en_attente') {
          modification = Map<String, dynamic>.from(
            jsonDecode(request.body) as Map,
          );
          return http.Response(
            'null',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/rechercher_article_scan_vente') {
          final code = (jsonDecode(request.body) as Map)['p_code'];
          final produit = Donnees.produits
              .where((p) => p.code == code)
              .firstOrNull;
          return http.Response(
            jsonEncode(
              produit == null
                  ? []
                  : [
                      {
                        'code': produit.code,
                        'nom': produit.nom,
                        'prix_vente': produit.prixVente,
                        'quantite': stocks[produit.code] ?? produit.stock,
                        'categorie': produit.categorie,
                        'image_url': produit.imageUrl,
                        'actif': true,
                        'supprime_definitivement': false,
                      },
                    ],
            ),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_photos_article') {
          return http.Response(
            jsonEncode([
              {'chemin': 'https://example.com/a.jpg', 'principale': true},
              {'chemin': 'https://example.com/b.jpg', 'principale': false},
              {'chemin': 'https://example.com/c.jpg', 'principale': false},
              {'chemin': 'https://example.com/d.jpg', 'principale': false},
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/articles') {
          return http.Response(
            jsonEncode([
              {
                'code': '123',
                'photos_articles': [
                  {'count': 3},
                ],
              },
              {
                'code': '456',
                'photos_articles': [
                  {'count': 0},
                ],
              },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/brouillons_vente') {
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/0',
            },
          );
        }
        if (request.url.path == '/rest/v1/employes') {
          return http.Response(
            jsonEncode([proprietaire]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/obtenir_groupes_entites') {
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/droits_modules_profils') {
          return http.Response(
            jsonEncode([
              {'id': 'proprietaire-test', 'commerce': true},
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_remises_articles' ||
            request.url.path == '/rest/v1/rpc/count_brouillons_vente') {
          return http.Response(
            jsonEncode(
              request.url.path.endsWith('get_remises_articles') ? remises : 0,
            ),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        throw StateError('Requête inattendue : ${request.url.path}');
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'test@example.invalid',
      password: 'test-password',
    );
  });

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets('$role shows photo counts in selection and order', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final oldProducts = Donnees.produits;
      addTearDown(() => Donnees.produits = oldProducts);
      Donnees.produits = [
        Produit(
          '123',
          'Article test',
          500,
          10,
          'Divers',
          200,
          imageUrl: 'https://example.com/article.jpg',
        ),
        Produit('456', 'Sans photo', 300, 3, 'Divers', 100),
      ];
      await tester.pumpWidget(
        MaterialApp(home: NouvelleCommandeVentePage(role: role)),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      expect(find.text('Choisir un article'), findsOneWidget);
      final images = tester.widgetList<ArticleImage>(find.byType(ArticleImage));
      expect(images.map((image) => image.chemin), [
        'https://example.com/article.jpg',
        null,
      ]);
      expect(images.map((image) => image.nombrePhotos), [3, 0]);
      expect(find.text('3 photos'), findsOneWidget);
      await tester.tap(find.byType(ArticleImage).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(InteractiveViewer));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER LA SÉLECTION'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Quantité : 1'), findsOneWidget);
      expect(find.text('3 photos'), findsOneWidget);
      expect(_champsPrixVente(), findsOneWidget);
    });
  }

  testWidgets('commande mobile garde les champs lisibles avec le clavier', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 850);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];

    await tester.pumpWidget(
      const MaterialApp(home: NouvelleCommandeVentePage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();

    final champs = find.byType(TextFormField);
    expect(champs, findsAtLeastNWidgets(3));
    await tester.tap(champs.first);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();

    final telephone = tester.getRect(champs.at(1));
    final adresse = tester.getRect(champs.at(2));
    expect(telephone.bottom, lessThanOrEqualTo(adresse.top));
    expect(adresse.bottom, lessThan(530));
    expect(tester.takeException(), isNull);
  });

  testWidgets('photo search lets the user choose the order photo', (
    tester,
  ) async {
    final ancienSelecteur = ImagePickerPlatform.instance;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      ImagePickerPlatform.instance = ancienSelecteur;
      Donnees.produits = anciensProduits;
    });
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    ImagePickerPlatform.instance = _SelecteurPhotoTest();
    Donnees.produits = [
      Produit(
        '123',
        'Article test',
        500,
        10,
        'Divers',
        200,
        imageUrl: 'https://example.com/a.jpg',
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          reconnaissancePhoto: _ReconnaissancePhotoTest(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RECHERCHER PAR PHOTO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir dans la galerie'));
    await tester.pumpAndSettle();
    final choix = find.text(
      'Vérifiez la photo et choisissez l’article correspondant.',
    );
    for (var i = 0; i < 80 && choix.evaluate().isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('Impossible de traiter la photo'), findsNothing);
    expect(choix, findsOneWidget);
    await tester.tap(find.byType(ArticleImage).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quantité : 1'), findsOneWidget);
    expect(
      tester.widget<ArticleImage>(find.byType(ArticleImage).first).chemin,
      'https://example.com/b.jpg',
    );
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RECHERCHER PAR PHOTO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir dans la galerie'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article test').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Quantité : 1'), findsNWidgets(2));
    expect(
      tester
          .widgetList<ArticleImage>(find.byType(ArticleImage))
          .map((image) => image.chemin),
      ['https://example.com/b.jpg', 'https://example.com/a.jpg'],
    );
  });

  testWidgets('direct selection and alternative photos share live stock', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    await tester.binding.setSurfaceSize(const Size(800, 1100));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Donnees.produits = [
      Produit(
        '123',
        'Article test',
        500,
        10,
        'Divers',
        200,
        imageUrl: 'https://example.com/a.jpg',
      ),
    ];
    stocks['123'] = 3;
    await tester.pumpWidget(
      const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    Finder totalArticles() => find
        .ancestor(
          of: find.text('Nombre d’articles'),
          matching: find.byType(Row),
        )
        .first;
    expect(
      find.descendant(of: totalArticles(), matching: find.text('0')),
      findsOneWidget,
    );
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Article test').last);
      await tester.pumpAndSettle();
    }
    expect(find.textContaining('Quantité : 2'), findsOneWidget);
    expect(
      find.descendant(of: totalArticles(), matching: find.text('2')),
      findsOneWidget,
    );
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ArticleImage).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quantité : 1'), findsOneWidget);
    expect(find.textContaining('Quantité : 2'), findsOneWidget);
    expect(
      find.descendant(of: totalArticles(), matching: find.text('3')),
      findsOneWidget,
    );
    final ajouterUnite = find.byTooltip('Ajouter une unité').last;
    await tester.ensureVisible(ajouterUnite);
    await tester.pumpAndSettle();
    await tester.tap(ajouterUnite);
    await tester.pumpAndSettle();
    expect(find.text('Stock épuisé pour cet article'), findsOneWidget);
    expect(
      find.descendant(of: totalArticles(), matching: find.text('3')),
      findsOneWidget,
    );
    expect(find.textContaining('Quantité : 1'), findsOneWidget);
    expect(stocks['123'], 3);
    expect(
      tester
          .widgetList<ArticleImage>(find.byType(ArticleImage))
          .map((image) => image.chemin),
      ['https://example.com/a.jpg', 'https://example.com/b.jpg'],
    );
  });

  testWidgets('multiple photo selection refuses quantities above stock', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Donnees.produits = [
      Produit(
        '123',
        'Article test',
        500,
        10,
        'Divers',
        200,
        imageUrl: 'https://example.com/a.jpg',
      ),
    ];
    stocks['123'] = 1;
    await tester.pumpWidget(
      const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ArticleImage).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    expect(
      find.text('Stock insuffisant. Quantité disponible : 1'),
      findsOneWidget,
    );
    expect(find.textContaining('Quantité :'), findsNothing);
  });

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets('$role edits order photos against the same stock', (
      tester,
    ) async {
      final oldProducts = Donnees.produits;
      addTearDown(() => Donnees.produits = oldProducts);
      await tester.binding.setSurfaceSize(const Size(1500, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Donnees.produits = [
        Produit(
          '123',
          'Article test',
          500,
          10,
          'Divers',
          200,
          imageUrl: 'https://example.com/a.jpg',
        ),
      ];
      stocks['123'] = 2;
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: role,
            commandeExistante: const {
              'statut': 'A_VALIDER',
              'id': 'order-id',
              'updated_at': '2026-12-15T00:00:00Z',
              'client': 'Client',
              'adresse_livraison': 'Adresse',
              'frais_livraison': 0,
            },
            lignesExistantes: const [
              {
                'id': 'line-id',
                'code': '123',
                'produit': 'Article test',
                'quantite': 1,
                'prix_unitaire': 500,
                'image_produit_url': 'https://example.com/a.jpg',
              },
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ArticleImage).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(InteractiveViewer));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER LA SÉLECTION'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Quantité : 1'), findsNWidgets(2));
      final total = find.ancestor(
        of: find.text('Nombre d’articles'),
        matching: find.byType(Row),
      );
      expect(
        find.descendant(of: total, matching: find.text('2')),
        findsOneWidget,
      );
      final prices = _champsPrixVente();
      expect(prices, findsNWidgets(2));
      final ajouterUnite = find.byTooltip('Ajouter une unité').last;
      await tester.ensureVisible(ajouterUnite);
      await tester.pumpAndSettle();
      await tester.tap(ajouterUnite);
      await tester.pumpAndSettle();
      expect(find.text('Stock épuisé pour cet article'), findsOneWidget);
      expect(find.textContaining('Quantité : 1'), findsNWidgets(2));
    });
  }

  testWidgets(
    'photo lines: different photos split and identical photos merge',
    (tester) async {
      final oldProducts = Donnees.produits;
      addTearDown(() => Donnees.produits = oldProducts);
      await tester.binding.setSurfaceSize(const Size(1000, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Donnees.produits = [
        Produit(
          '123',
          'Article test',
          500,
          10,
          'Divers',
          200,
          imageUrl: 'https://example.com/a.jpg',
        ),
      ];
      await tester.pumpWidget(
        const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();

      Future<void> ajouterPhoto({required bool suivante}) async {
        await tester.tap(find.text('ARTICLE'));
        await tester.pumpAndSettle();
        await tester.tap(find.byType(ArticleImage).last);
        await tester.pumpAndSettle();
        if (suivante) {
          await tester.tap(find.byTooltip('Photo suivante'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byType(InteractiveViewer));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.check_circle), findsOneWidget);
        await tester.tap(find.text('VALIDER LA SÉLECTION'));
        await tester.pumpAndSettle();
        expect(find.text('Choisir un article'), findsNothing);
      }

      await ajouterPhoto(suivante: false);
      await ajouterPhoto(suivante: true);
      expect(find.textContaining('Quantité : 1'), findsNWidgets(2));
      expect(
        tester
            .widgetList<ArticleImage>(find.byType(ArticleImage))
            .map((image) => image.chemin),
        ['https://example.com/a.jpg', 'https://example.com/b.jpg'],
      );

      await ajouterPhoto(suivante: true);
      expect(find.textContaining('Quantité : 1'), findsOneWidget);
      expect(find.textContaining('Quantité : 2'), findsOneWidget);
      expect(find.text('1500 FCFA'), findsWidgets);
    },
  );

  for (final role in ['GESTIONNAIRE', 'VENDEUR']) {
    testWidgets('$role cannot choose a price when merging lines', (
      tester,
    ) async {
      final oldProducts = Donnees.produits;
      addTearDown(() => Donnees.produits = oldProducts);
      await tester.binding.setSurfaceSize(const Size(1500, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Donnees.produits = [
        Produit(
          '123',
          'Article test',
          500,
          10,
          'Divers',
          200,
          imageUrl: 'https://example.com/a.jpg',
        ),
      ];
      remises.add({'code': '123', 'remise': 20});
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: role,
            commandeExistante: const {
              'id': 'order-id',
              'updated_at': '2026-12-15T00:00:00Z',
              'client': 'Client',
              'adresse_livraison': 'Adresse',
              'frais_livraison': 0,
            },
            lignesExistantes: const [
              {
                'id': 'line-id',
                'code': '123',
                'produit': 'Article test',
                'quantite': 1,
                'prix_unitaire': 500,
                'image_produit_url': 'https://example.com/a.jpg',
              },
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ArticleImage).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(InteractiveViewer));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER LA SÉLECTION'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ArticleImage).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(InteractiveViewer));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER LA SÉLECTION'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OUI, FUSIONNER'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Seul le propriétaire peut choisir le prix pour fusionner ces lignes.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Quantité : 1'), findsNWidgets(2));
      expect(find.bySemanticsLabel('Prix de vente'), findsNothing);
    });
  }

  for (final taille in [const Size(390, 844), const Size(1200, 900)]) {
    testWidgets('photo lines: multiple selection at $taille', (tester) async {
      final oldProducts = Donnees.produits;
      addTearDown(() => Donnees.produits = oldProducts);
      await tester.binding.setSurfaceSize(taille);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Donnees.produits = [
        Produit(
          '123',
          'Article test',
          500,
          10,
          'Divers',
          200,
          imageUrl: 'https://example.com/a.jpg',
        ),
      ];
      await tester.pumpWidget(
        const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ArticleImage).last);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'VALIDER LA SÉLECTION'),
            )
            .onPressed,
        isNull,
      );
      for (var index = 0; index < 4; index++) {
        await tester.tap(find.byType(InteractiveViewer));
        await tester.pumpAndSettle();
        expect(find.byIcon(Icons.check_circle), findsOneWidget);
        if (index < 3) {
          await tester.tap(find.byTooltip('Photo suivante'));
          await tester.pumpAndSettle();
        }
      }
      await tester.tap(find.text('VALIDER LA SÉLECTION'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Quantité : 1'), findsNWidgets(4));
      expect(
        tester
            .widgetList<ArticleImage>(find.byType(ArticleImage))
            .map((image) => image.chemin),
        [
          'https://example.com/a.jpg',
          'https://example.com/b.jpg',
          'https://example.com/c.jpg',
          'https://example.com/d.jpg',
        ],
      );
    });
  }

  testWidgets('photo lines: changing a photo merges quantities', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    await tester.binding.setSurfaceSize(const Size(1000, 1300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Donnees.produits = [
      Produit(
        '123',
        'Article test',
        500,
        10,
        'Divers',
        200,
        imageUrl: 'https://example.com/a.jpg',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ArticleImage).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    final ajouterUnite = find.byTooltip('Ajouter une unité').first;
    await tester.ensureVisible(ajouterUnite);
    await tester.pumpAndSettle();
    await tester.tap(ajouterUnite);
    await tester.pumpAndSettle();
    final ajouterDeuxiemeUnite = find.byTooltip('Ajouter une unité').last;
    await tester.ensureVisible(ajouterDeuxiemeUnite);
    await tester.pumpAndSettle();
    await tester.tap(ajouterDeuxiemeUnite);
    await tester.pumpAndSettle();
    final articleTest = find.text('Article test').first;
    await tester.ensureVisible(articleTest);
    await tester.pumpAndSettle();
    await tester.tap(articleTest);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    expect(find.text('Photo déjà utilisée'), findsOneWidget);
    await tester.tap(find.text('OUI, FUSIONNER'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quantité : 4'), findsOneWidget);
    expect(
      tester.widget<ArticleImage>(find.byType(ArticleImage)).chemin,
      'https://example.com/b.jpg',
    );
    expect(find.text('2000 FCFA'), findsWidgets);
  });

  testWidgets('photo lines: refusing a merge keeps both lines', (tester) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Donnees.produits = [
      Produit(
        '123',
        'Article test',
        500,
        10,
        'Divers',
        200,
        imageUrl: 'https://example.com/a.jpg',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ArticleImage).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ajouter une unité').first);
    await tester.pumpAndSettle();
    List<Key?> clesLignes() => [
      for (var i = 0; i < 2; i++)
        tester
            .widget<Card>(
              find
                  .ancestor(
                    of: find.byType(ArticleImage).at(i),
                    matching: find.byType(Card),
                  )
                  .first,
            )
            .key,
    ];
    final clesInitiales = clesLignes();
    expect(clesInitiales[0], isNotNull);
    expect(clesInitiales[0], isNot(clesInitiales[1]));
    await tester.tap(find.byType(ArticleImage).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    expect(find.text('Photo déjà utilisée'), findsOneWidget);
    await tester.tap(find.text('NON, CONSERVER'));
    await tester.pumpAndSettle();
    expect(clesLignes(), clesInitiales);
    expect(find.textContaining('Quantité : 2'), findsOneWidget);
    expect(find.textContaining('Quantité : 1'), findsOneWidget);
    expect(
      tester
          .widgetList<ArticleImage>(find.byType(ArticleImage))
          .map((image) => image.chemin),
      ['https://example.com/b.jpg', 'https://example.com/b.jpg'],
    );
  });

  testWidgets('owner chooses the price when merging photo lines', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    await tester.binding.setSurfaceSize(const Size(1500, 1400));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Donnees.produits = [
      Produit(
        '123',
        'Article test',
        500,
        10,
        'Divers',
        200,
        imageUrl: 'https://example.com/a.jpg',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: NouvelleCommandeVentePage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ArticleImage).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    final prices = _champsPrixVente();
    await tester.enterText(prices.first, '700');
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ArticleImage).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OUI, FUSIONNER'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prix de cette ligne : 700 FCFA'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quantité : 2'), findsOneWidget);
    expect(find.text('1000 FCFA'), findsWidgets);
    expect(find.byType(ArticleImage), findsOneWidget);
  });

  testWidgets(
    'merging a promoted new line preserves the chosen effective price',
    (tester) async {
      final oldProducts = Donnees.produits;
      addTearDown(() => Donnees.produits = oldProducts);
      await tester.binding.setSurfaceSize(const Size(1500, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Donnees.produits = [
        Produit(
          '123',
          'Article test',
          500,
          10,
          'Divers',
          200,
          imageUrl: 'https://example.com/a.jpg',
        ),
      ];
      remises.add({'code': '123', 'remise': 20});
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: 'PROPRIETAIRE',
            commandeExistante: const {
              'statut': 'A_VALIDER',
              'id': 'order-id',
              'updated_at': '2026-12-15T00:00:00Z',
              'client': 'Client',
              'adresse_livraison': 'Adresse',
              'frais_livraison': 0,
            },
            lignesExistantes: const [
              {
                'id': 'line-id',
                'code': '123',
                'produit': 'Article test',
                'quantite': 1,
                'prix_unitaire': 500,
                'image_produit_url': 'https://example.com/a.jpg',
              },
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ArticleImage).last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(InteractiveViewer));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER LA SÉLECTION'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ArticleImage).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(InteractiveViewer));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER LA SÉLECTION'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OUI, FUSIONNER'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Prix de l’autre ligne : 400 FCFA'));
      await tester.pumpAndSettle();
      expect(find.text('1000 FCFA'), findsWidgets);
      await tester.ensureVisible(find.text('ENREGISTRER LES MODIFICATIONS'));
      await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
      await tester.pumpAndSettle();
      expect(modification?['p_lignes'], [
        {
          'id': 'line-id',
          'code': '123',
          'quantite': 2,
          'prix_unitaire': 400,
          'photo_commande': 'https://example.com/b.jpg',
        },
      ]);
    },
  );

  testWidgets('photo lines: scan choice uses the default photo when missing', (
    tester,
  ) async {
    String? selection;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              selection = await choisirLigneScannee(
                context,
                lignes: [
                  {
                    'id': 'first',
                    'code': '123',
                    'produit': 'Article test',
                    'photo': null,
                    'traite': 0,
                    'quantite': 2,
                  },
                  {
                    'id': 'second',
                    'code': '123',
                    'produit': 'Article test',
                    'photo': 'https://example.com/b.jpg',
                    'traite': 1,
                    'quantite': 3,
                  },
                ],
                champPhoto: 'photo',
                champTraite: 'traite',
                champQuantite: 'quantite',
                photoParDefaut: 'https://example.com/a.jpg',
              );
            },
            child: const Text('Choisir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choisir'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<ArticleImage>(find.byType(ArticleImage))
          .map((image) => image.chemin),
      ['https://example.com/a.jpg', 'https://example.com/b.jpg'],
    );
    await tester.tap(find.text('1/3 traité(s)'));
    await tester.pumpAndSettle();
    expect(selection, 'second');
  });

  testWidgets('photo lines: restoring a missing article preserves its lines', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          brouillon: {
            'id': 'draft-id',
            'version': 1,
            'role_creation': 'VENDEUR',
            'donnees': {
              'client': 'Client',
              'telephone': '',
              'adresse': 'Adresse',
              'frais_livraison': 0,
              'assignees': <String>[],
              'lignes': [
                {
                  'code': '123',
                  'quantite': 2,
                  'photo_commande': 'https://example.com/a.jpg',
                },
                {
                  'code': '123',
                  'quantite': 3,
                  'photo_commande': 'https://example.com/b.jpg',
                },
              ],
              'elements_import_manquants': [
                {
                  'id': 'missing-123',
                  'type': 'articleAbsentSelection',
                  'libelle': 'Article test',
                  'code': '123',
                },
              ],
            },
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Code 123'), findsNothing);
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ArticleImage).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(InteractiveViewer));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA SÉLECTION'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quantité : 2'), findsOneWidget);
    expect(find.textContaining('Quantité : 3'), findsOneWidget);
    expect(
      tester
          .widgetList<ArticleImage>(find.byType(ArticleImage))
          .map((image) => image.chemin),
      ['https://example.com/a.jpg', 'https://example.com/b.jpg'],
    );
    expect(find.text('2500 FCFA'), findsWidgets);
  });

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets(
      'total de la commande $role avec prix proposé, remise et livraison',
      (tester) async {
        final produits = Donnees.produits;
        addTearDown(() => Donnees.produits = produits);
        await tester.binding.setSurfaceSize(const Size(1200, 1200));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        Donnees.produits = [
          Produit('123', 'Article test', 500, 10, 'Divers', 200),
        ];
        remises.add({'code': '123', 'remise': 20});
        await tester.pumpWidget(
          MaterialApp(
            home: NouvelleCommandeVentePage(
              role: role,
              quantitesInitiales: const {'123': 2},
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Téléphone (facultatif)'),
          '612345678',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Coût de la livraison (FCFA) *'),
          '1200',
        );
        await tester.pump();
        expect(find.text('2000 FCFA'), findsOneWidget);
        await tester.enterText(_champsPrixVente(), '450');
        await tester.pump();
        expect(
          find.text(role == 'PROPRIETAIRE' ? '2000 FCFA' : '1920 FCFA'),
          findsOneWidget,
        );
        await tester.enterText(_champsPrixVente(), '375');
        await tester.pump();
        expect(
          find.text(role == 'PROPRIETAIRE' ? '2000 FCFA' : '1800 FCFA'),
          findsOneWidget,
        );
      },
    );
  }

  testWidgets('prefills the order from the cart and lets it be edited', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    final cart = {'123': 2};
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          quantitesInitiales: cart,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Article test'), findsOneWidget);
    expect(find.textContaining('Quantité : 2'), findsOneWidget);
    expect(find.text('1000 FCFA'), findsWidgets);
    final prixClient = find.byWidgetPredicate(
      (widget) =>
          widget is TextFormField &&
          widget.key is ValueKey<String> &&
          (widget.key as ValueKey<String>).value.startsWith('prix-recu-'),
    );
    expect(prixClient, findsOneWidget);
    expect(tester.widget<TextFormField>(_champsPrixVente()).initialValue, '');
    expect(
      tester
          .widget<InputDecorator>(
            find.descendant(
              of: prixClient,
              matching: find.byType(InputDecorator),
            ),
          )
          .decoration
          .labelText,
      isNull,
    );
    expect(find.byTooltip('Valider le prix saisi'), findsOneWidget);
    expect(find.byTooltip('Annuler la modification du prix'), findsOneWidget);
    await tester.enterText(prixClient, '450');
    await tester.pump();
    expect(find.text('450'), findsOneWidget);
    expect(find.text('900 FCFA'), findsWidgets);
    await tester.enterText(prixClient, '0');
    await tester.pump();
    expect(
      find.descendant(of: prixClient, matching: find.text('0')),
      findsOneWidget,
    );

    expect(find.text('0 FCFA'), findsWidgets);
    await tester.enterText(prixClient, '');
    await tester.pump();
    expect(find.text('1000 FCFA'), findsWidgets);
    final ajouterUnite = find.byTooltip('Ajouter une unité');
    await tester.ensureVisible(ajouterUnite);
    await tester.pumpAndSettle();
    await tester.tap(ajouterUnite);
    await tester.pumpAndSettle();
    expect(find.textContaining('Quantité : 3'), findsOneWidget);
    expect(find.text('1500 FCFA'), findsWidgets);
    expect(cart['123'], 2);

    final supprimerArticle = find.byTooltip('Supprimer l’article');
    await tester.ensureVisible(supprimerArticle);
    await tester.pumpAndSettle();
    await tester.tap(supprimerArticle);
    await tester.pumpAndSettle();
    expect(find.text('Ajoutez les articles de la commande.'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('SOUMETTRE POUR VALIDATION'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(NouvelleCommandeVentePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('SOUMETTRE POUR VALIDATION'), findsOneWidget);
  });

  testWidgets('hides the camera scanner for desktop article selection', (
    tester,
  ) async {
    final anciennePlateforme = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = anciennePlateforme;
    });
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('00123', 'Article test', 500, 10, 'Divers', 200),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();

    expect(find.text('Choisir un article'), findsOneWidget);
    expect(find.text('SCANNER UN ARTICLE'), findsNothing);
  });

  testWidgets(
    'scans an article, reports unknown codes and preserves quantity',
    (tester) async {
      final anciennePlateforme = debugDefaultTargetPlatformOverride;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = anciennePlateforme;
      });
      await tester.binding.setSurfaceSize(const Size(1000, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final oldProducts = Donnees.produits;
      addTearDown(() => Donnees.produits = oldProducts);
      Donnees.produits = [
        Produit('00123', 'Article test', 500, 10, 'Divers', 200),
      ];
      await tester.pumpWidget(
        const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Scanner un code-barres').last);
      tester.state<NavigatorState>(find.byType(Navigator)).pop('inconnu');
      await tester.pumpAndSettle();
      expect(
        find.text('Article introuvable pour le code inconnu.'),
        findsOneWidget,
      );
      expect(find.text('Choisir un article'), findsOneWidget);

      await tester.tap(find.byTooltip('Scanner un code-barres').last);
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Choisir un article'), findsOneWidget);

      await tester.tap(find.byTooltip('Scanner un code-barres').last);
      tester.state<NavigatorState>(find.byType(Navigator)).pop(' 00123 ');
      await tester.pumpAndSettle();
      expect(find.text('Choisir un article'), findsNothing);
      expect(find.textContaining('Quantité : 1'), findsOneWidget);
      expect(find.text('500 FCFA'), findsWidgets);

      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Scanner un code-barres').last);
      tester.state<NavigatorState>(find.byType(Navigator)).pop('00123');
      await tester.pumpAndSettle();
      expect(find.textContaining('Quantité : 2'), findsOneWidget);
      expect(find.text('1000 FCFA'), findsWidgets);
      stocks['00123'] = 2;
      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Scanner un code-barres').last);
      tester.state<NavigatorState>(find.byType(Navigator)).pop('00123');
      await tester.pumpAndSettle();
      expect(find.text('Stock épuisé pour cet article'), findsOneWidget);
      expect(find.textContaining('Quantité : 2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reopens an owner draft for a manager without changing prices', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'GESTIONNAIRE',
          brouillon: {
            'id': 'draft-id',
            'version': 2,
            'role_creation': 'PROPRIETAIRE',
            'donnees': {
              'client': 'Client',
              'telephone': '010203',
              'adresse': 'Adresse',
              'frais_livraison': 50,
              'assignees': ['employee-id'],
              'lignes': [
                {'code': '123', 'quantite': 2, 'prix_unitaire': 600},
              ],
            },
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE CATALOGUE'), findsOneWidget);
    expect(tester.widget<TextFormField>(_champsPrixVente()).initialValue, '');
    await tester.ensureVisible(find.text('1200 FCFA').first);
    await tester.pumpAndSettle();
    expect(find.text('1200 FCFA'), findsWidgets);
    expect(_champsPrixVente(), findsOneWidget);
    expect(find.text('SOUMETTRE POUR VALIDATION'), findsNothing);
  });

  testWidgets('refuses to open a draft with an unavailable article', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          brouillon: {
            'id': 'draft-id',
            'version': 1,
            'role_creation': 'VENDEUR',
            'donnees': {
              'client': 'Client',
              'telephone': '',
              'adresse': 'Adresse',
              'frais_livraison': 0,
              'assignees': <String>[],
              'lignes': [
                {'code': 'INCONNU', 'quantite': 1},
              ],
            },
          },
        ),
      ),
    );
    expect(find.textContaining('L’article INCONNU'), findsOneWidget);
    expect(find.text('ENREGISTRER EN BROUILLON'), findsNothing);
  });
}
