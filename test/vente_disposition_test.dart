import 'dart:async';
import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/avatar_profil.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/cadre_navigation.dart';
import 'package:divina_shopping/cadre_liste_vide.dart';
import 'package:divina_shopping/indicateurs_article.dart';
import 'package:divina_shopping/photo_commande.dart';
import 'package:divina_shopping/vendeuse.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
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

class _SelecteurPhotoTest extends ImagePickerPlatform {
  _SelecteurPhotoTest(this.photo);

  final Uint8List photo;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile.fromData(photo, name: 'article.jpg');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var quantitePartagee = 0;
  var revisionPartagee = 1;
  var panierFerme = false;
  var createurPanierPartage = true;
  String? panierRejoint;
  var perdreReponse = false;
  final demandesCodes = <Map<String, dynamic>>[];
  final operationsPartagees = <String>{};
  Map<String, dynamic> etatPanier() => {
    'revision': revisionPartagee,
    'ferme': panierFerme,
    'createur': createurPanierPartage,
    'lignes': [
      if (quantitePartagee > 0)
        {
          'code': '001',
          'nom': 'Article test',
          'prix_vente': 500,
          'quantite_stock': 10,
          'quantite': quantitePartagee,
          'categorie': 'Divers',
          'archive_confirme': false,
        },
    ],
  };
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
        final chemin = request.url.path;
        if (chemin.endsWith('/get_demandes_code_barres_articles')) {
          return http.Response(
            jsonEncode(demandesCodes),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (chemin.endsWith('/creer_panier_partage')) {
          return http.Response(
            jsonEncode({
              'id': 'panier-test',
              'invitation': '1234',
              'cle_fermeture': 'cle-test',
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (chemin.endsWith('/rejoindre_panier_partage')) {
          return http.Response(
            jsonEncode(panierRejoint),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (chemin.endsWith('/lire_panier_partage')) {
          return http.Response(
            jsonEncode(etatPanier()),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (chemin.endsWith('/modifier_panier_partage')) {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          if (operationsPartagees.add(params['p_operation'] as String)) {
            if (params['p_action'] == 'AJOUTER' ||
                params['p_action'] == 'AJOUTER_UNIQUE') {
              quantitePartagee++;
            } else if (params['p_action'] == 'RETIRER') {
              quantitePartagee--;
            } else {
              quantitePartagee = 0;
            }
            revisionPartagee++;
          }
          if (perdreReponse) {
            perdreReponse = false;
            throw http.ClientException('Connexion interrompue');
          }
          return http.Response(
            jsonEncode(etatPanier()),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/articles') {
          return http.Response(
            jsonEncode([
              {
                'code': '0',
                'photos_articles': [
                  {'count': 3},
                ],
              },
              {
                'code': '1',
                'photos_articles': [
                  {'count': 1},
                ],
              },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/rechercher_article_scan_vente')) {
          final code = (jsonDecode(request.body) as Map)['p_code'];
          final rows = code == '001' || code == '999'
              ? [
                  {
                    'code': code,
                    'nom': code == '001'
                        ? 'Article test'
                        : 'Article archivé test',
                    'prix_vente': 500,
                    'quantite': code == '001' ? 10 : 0,
                    'categorie': 'Divers',
                    'image_url': null,
                    'actif': code == '001',
                    'supprime_definitivement': code == '999',
                  },
                ]
              : [];
          return http.Response(
            jsonEncode(rows),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.endsWith('/get_articles_localisation')) {
          final code = request.url.queryParameters['code'];
          return http.Response(
            jsonEncode(
              code == 'eq.001'
                  ? [
                      {
                        'code': '001',
                        'nom': 'Article test',
                        'prix_vente': 500,
                        'quantite': 10,
                        'categorie': 'Divers',
                        'prix_achat': 200,
                      },
                    ]
                  : [],
            ),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode([]),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  const connectivity = MethodChannel(
    'dev.fluttercommunity.plus/connectivity_status',
  );

  testWidgets('affiche les alertes sur une carte article du vendeur', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    demandesCodes.add({
      'demande_id': 'demande-collegue',
      'article_code': '001',
      'demandeur_nom': 'Collègue',
    });
    Donnees.produits = [Produit('001', 'Article test', 500, 4, 'Divers', 200)];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = anciensProduits;
      demandesCodes.clear();
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });

    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Alertes de l’article'), findsOneWidget);
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Stock faible : 4 article(s)'), findsOneWidget);
    expect(
      find.text('Nouveau code-barres demandé par Collègue'),
      findsOneWidget,
    );
    expect(find.text('Demander un nouveau code-barres'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('le cadre global évite le doublon dans la page Vendre', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });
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
          pageInitiale: (_) => const VendeusePage(role: 'PROPRIETAIRE'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AvatarProfil), findsOneWidget);
    expect(find.byTooltip('Déconnexion'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la recherche reste visible sans scanner sur ordinateur', (
    tester,
  ) async {
    final anciennePlateforme = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = anciennePlateforme;
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });

    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();

    expect(find.text('SCANNER'), findsNothing);
    expect(find.text('SCANNER L ARTICLE'), findsNothing);
    expect(find.text('MANUEL'), findsNothing);
    expect(find.text('Code ou nom'), findsNothing);
    expect(
      find.widgetWithText(TextField, 'Rechercher : 001, Dentelle...'),
      findsOneWidget,
    );
  });

  testWidgets('le bouton scanner reste sans sélecteur sur mobile', (
    tester,
  ) async {
    final anciennePlateforme = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() {
      debugDefaultTargetPlatformOverride = anciennePlateforme;
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });

    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();

    expect(find.text('SCANNER'), findsNothing);
    expect(find.text('MANUEL'), findsNothing);
    expect(find.text('Code ou nom'), findsNothing);
    expect(find.text('SCANNER L ARTICLE'), findsOneWidget);
    expect(
      find.widgetWithText(TextField, 'Rechercher : 001, Dentelle...'),
      findsOneWidget,
    );
  });

  testWidgets('la recherche photo filtre les articles sans remplir le panier', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final ancienSelecteur = ImagePickerPlatform.instance;
    Donnees.produits = [
      Produit('001', 'Article test', 500, 10, 'Divers', 200),
      Produit('002', 'Autre article', 500, 10, 'Divers', 200),
    ];
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    ImagePickerPlatform.instance = _SelecteurPhotoTest(
      photoAvecCodeBarres(Uint8List.fromList(img.encodeJpg(image)), '001'),
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = anciensProduits;
      ImagePickerPlatform.instance = ancienSelecteur;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });
    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Choisir dans la galerie'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Article test'), findsOneWidget);
    expect(find.text('Autre article'), findsNothing);
    expect(find.text('001'), findsOneWidget);
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Votre panier est vide.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('panier partagé actualisé et scan rejoué sans doublon', (
    tester,
  ) async {
    quantitePartagee = 0;
    revisionPartagee = 1;
    panierFerme = false;
    createurPanierPartage = true;
    panierRejoint = null;
    perdreReponse = false;
    operationsPartagees.clear();
    final evenements = StreamController<void>.broadcast();
    addTearDown(evenements.close);
    final anciensProduits = Donnees.produits;
    Donnees.produits = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = anciensProduits;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        home: VendeusePage(
          ouvrirScanner: (_) async => '001',
          suivrePanier: (_) => evenements.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager le panier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CRÉER'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      '1234',
    );
    await tester.tap(find.text('FERMER'));
    await tester.pumpAndSettle();
    quantitePartagee = 1;
    revisionPartagee++;
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Article test x1'), findsOneWidget);
    expect(find.text('TOTAL : 500 FCFA'), findsOneWidget);
    evenements.addError(StateError('Connexion interrompue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Connexion interrompue'), findsWidgets);
    quantitePartagee = 2;
    revisionPartagee++;
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Article test x2'), findsOneWidget);
    expect(find.text('TOTAL : 1000 FCFA'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer le panier'));
    await tester.pumpAndSettle();
    perdreReponse = true;
    await tester.tap(find.text('SCANNER L ARTICLE'));
    await tester.pumpAndSettle();
    expect(quantitePartagee, 3);
    expect(operationsPartagees.length, 1);
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(quantitePartagee, 3);
    expect(operationsPartagees.length, 1);
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Article test x3'), findsOneWidget);
    expect(find.textContaining('VALIDER LA VENTE'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(1200, 800), const Size(320, 700)]) {
    testWidgets(
      'le participant ne voit pas le bouton de validation à ${size.width}px',
      (tester) async {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        final anciensProduits = Donnees.produits;
        final ancienCreateur = createurPanierPartage;
        final ancienPanierRejoint = panierRejoint;
        Donnees.produits = [];
        quantitePartagee = 1;
        revisionPartagee = 1;
        panierFerme = false;
        createurPanierPartage = false;
        panierRejoint = 'panier-test';
        final evenements = StreamController<void>.broadcast();
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          connectivity,
          (_) async => null,
        );
        addTearDown(() async {
          await evenements.close();
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          Donnees.produits = anciensProduits;
          createurPanierPartage = ancienCreateur;
          panierRejoint = ancienPanierRejoint;
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            connectivity,
            null,
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: VendeusePage(suivrePanier: (_) => evenements.stream),
          ),
        );
        await tester.pumpAndSettle();
        if (size.width < 900) {
          await tester.tap(find.byTooltip('Ouvrir le panier'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('Partager le panier'));
        await tester.pumpAndSettle();
        final champInvitation = find.descendant(
          of: find.byType(AlertDialog),
          matching: find.byType(TextField),
        );
        await tester.enterText(champInvitation, '1234');
        await tester.tap(find.text('REJOINDRE'));
        await tester.pumpAndSettle();

        expect(find.byTooltip('Quitter le panier partagé'), findsOneWidget);
        expect(find.textContaining('VALIDER LA VENTE'), findsNothing);
        if (size.width < 900) {
          expect(find.text('Panier partagé · participant'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('code de panier invalide affiche une erreur claire', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    Donnees.produits = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = oldProducts;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });

    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager le panier'));
    await tester.pumpAndSettle();

    final champInvitation = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(champInvitation, '1234');
    await tester.tap(find.text('REJOINDRE'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Code invalide, expiré ou trop de tentatives'),
      findsOneWidget,
    );
  });

  testWidgets('le catalogue vide affiche un cadre sans onglet recherche', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    Donnees.produits = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = oldProducts;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });
    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(CadreListeVide),
        matching: find.text('Aucun article trouvé.'),
      ),
      findsOneWidget,
    );
    expect(find.text('Recherche'), findsNothing);
  });

  for (final size in [const Size(1200, 800), const Size(320, 700)]) {
    testWidgets('cart checkout and product scrolling at ${size.width}px', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final oldProducts = Donnees.produits;
      Donnees.produits = List.generate(
        15,
        (i) => Produit(
          '$i',
          'Article $i',
          500,
          10,
          'Divers',
          200,
          imageUrl: i < 2 ? 'https://example.invalid/$i.jpg' : null,
        ),
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        (_) async => null,
      );
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        Donnees.produits = oldProducts;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          connectivity,
          null,
        );
      });

      await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
      await tester.pump();
      ScaffoldMessenger.of(
        tester.element(find.byType(VendeusePage)),
      ).clearSnackBars();
      await tester.pumpAndSettle();

      final articles = find.byKey(const ValueKey('liste-articles-vente'));
      if (size.width >= 900) {
        expect(find.text('Panier'), findsOneWidget);
        expect(find.byType(GridView), findsOneWidget);
      }
      final articleScroll = find.descendant(
        of: articles,
        matching: find.byType(Scrollable),
      );
      expect(find.text('3 photos'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('1 photo'),
        100,
        scrollable: articleScroll,
      );
      expect(find.text('1 photo'), findsOneWidget);
      await tester.drag(articles, const Offset(0, 1000));
      await tester.pumpAndSettle();
      final stock = tester.widget<Text>(find.text('Stock : 10').first);
      expect(stock.style?.fontWeight, FontWeight.w700);
      expect(stock.style?.color, bleuNuit);
      expect(find.text('PRIX DE VENTE'), findsWidgets);
      final prix = tester.widget<Text>(find.text('500 FCFA').first);
      expect(prix.style?.fontWeight, FontWeight.w900);
      expect(prix.style?.color, bleuNuit);
      final cartButton = find.byTooltip('Ouvrir le panier');
      await tester.tap(cartButton);
      await tester.pumpAndSettle();
      expect(find.text('Votre panier est vide.'), findsOneWidget);
      expect(
        tester
            .widget<ElevatedButton>(find.byType(ElevatedButton).last)
            .onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip('Fermer le panier'));
      await tester.pumpAndSettle();

      expect(
        find.ancestor(of: articles, matching: find.byType(Scrollbar)),
        findsWidgets,
      );
      final titrePosition = tester.getTopLeft(
        find.text('Produits disponibles'),
      );
      await tester.drag(articles, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(articleScroll).position.pixels,
        greaterThan(0),
      );
      expect(
        tester.getTopLeft(find.text('Produits disponibles')),
        titrePosition,
      );
      await tester.drag(articles, const Offset(0, 1000));
      await tester.pumpAndSettle();

      for (final index in [0, 1]) {
        await tester.scrollUntilVisible(
          find.text('Article $index'),
          100,
          scrollable: articleScroll,
        );
        final product = find
            .ancestor(
              of: find.text('Article $index'),
              matching: find.byType(CarteArticle),
            )
            .first;
        final add = find.descendant(
          of: product,
          matching: find.text('Ajouter au panier'),
        );
        expect(
          tester
              .widget<ArticleImage>(
                find.descendant(
                  of: product,
                  matching: find.byType(ArticleImage),
                ),
              )
              .chemin,
          'https://example.invalid/$index.jpg',
        );
        await Scrollable.ensureVisible(tester.element(add), alignment: 0.5);
        await tester.pumpAndSettle();
        await tester.tap(add);
        await tester.pump();
        if (index == 0) {
          final dejaDansPanier = find.descendant(
            of: product,
            matching: find.text('Déjà dans le panier'),
          );
          expect(dejaDansPanier, findsOneWidget);
          await tester.tap(dejaDansPanier);
          await tester.pump();
          expect(
            find.text(
              'Article 0 est déjà dans le panier. '
              'Ouvrez le panier pour modifier la quantité.',
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: cartButton, matching: find.text('1')),
            findsOneWidget,
          );
          ScaffoldMessenger.of(
            tester.element(find.byType(VendeusePage)),
          ).clearSnackBars();
          await tester.pumpAndSettle();
        }
      }
      expect(
        find.descendant(of: cartButton, matching: find.text('2')),
        findsOneWidget,
      );
      expect(find.text('Mon panier'), findsNothing);

      await tester.tap(cartButton);
      await tester.pumpAndSettle();
      expect(find.text('Mon panier'), findsOneWidget);
      expect(find.text('Code-barres : 0'), findsOneWidget);
      expect(find.text('TOTAL : 1000 FCFA'), findsOneWidget);
      final panier = find.byKey(const ValueKey('panier-vente'));
      Iterable<String?> cartImages() => tester
          .widgetList<ArticleImage>(
            find.descendant(of: panier, matching: find.byType(ArticleImage)),
          )
          .map((image) => image.chemin);
      expect(cartImages(), contains('https://example.invalid/0.jpg'));
      await tester.scrollUntilVisible(
        find.text('Code-barres : 1'),
        100,
        scrollable: find.descendant(
          of: panier,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Code-barres : 1'), findsOneWidget);
      expect(cartImages(), contains('https://example.invalid/1.jpg'));
      await tester.scrollUntilVisible(
        find.text('Article 0 x1'),
        -100,
        scrollable: find.descendant(
          of: panier,
          matching: find.byType(Scrollable),
        ),
      );
      final incrementer = find
          .descendant(of: panier, matching: find.byTooltip('Ajouter une unité'))
          .first;
      await Scrollable.ensureVisible(
        tester.element(incrementer),
        alignment: 0.3,
      );
      await tester.pumpAndSettle();
      await tester.tap(incrementer);
      await tester.pump();
      expect(find.text('Article 0 x2'), findsOneWidget);
      expect(find.text('TOTAL : 1500 FCFA'), findsOneWidget);
      await tester.drag(panier, const Offset(0, -1000));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.byTooltip('Supprimer l’article').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Supprimer l’article').last);
      await tester.pump();
      expect(find.text('Code-barres : 1'), findsNothing);
      expect(find.text('TOTAL : 1000 FCFA'), findsOneWidget);

      await tester.tap(find.byTooltip('Fermer le panier'));
      await tester.pumpAndSettle();
      expect(find.text('Ajouter au panier'), findsWidgets);
      expect(
        find.descendant(of: cartButton, matching: find.text('2')),
        findsOneWidget,
      );
      await tester.tap(cartButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER LA VENTE - 1000 FCFA'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Quantité : 2'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Article 0 x2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('la recherche de vente bloque le doublon et le scan incrémente', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    Donnees.produits = [Produit('001', 'Article test', 500, 10, 'Divers', 200)];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = oldProducts;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });
    await tester.pumpWidget(
      MaterialApp(home: VendeusePage(ouvrirScanner: (_) async => '001')),
    );
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(
      tester.element(find.byType(VendeusePage)),
    ).clearSnackBars();
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextField, 'Rechercher : 001, Dentelle...'),
      findsOneWidget,
    );
    await tester.tap(find.text('Ajouter au panier'));
    await tester.pump();
    await tester.enterText(find.byType(TextField), '001');
    await tester.pumpAndSettle();
    expect(find.textContaining('Déjà dans le panier'), findsOneWidget);
    await tester.tap(find.text('Déjà dans le panier'));
    await tester.pump();
    expect(
      find.text(
        'Article test est déjà dans le panier. '
        'Ouvrez le panier pour modifier la quantité.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Article test x1'), findsOneWidget);
    final recherchePanier = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(recherchePanier, 'inconnu');
    await tester.pumpAndSettle();
    expect(find.text('Article test x1'), findsNothing);
    await tester.enterText(recherchePanier, '001');
    await tester.pumpAndSettle();
    expect(find.text('Article test x1'), findsOneWidget);
    tester.testTextInput.hide();
    await tester.tap(find.byTooltip('Fermer le panier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SCANNER L ARTICLE'));
    await tester.pumpAndSettle();
    expect(
      find.text('Article test ajouté au panier (quantité : 2).'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Article test x2'), findsOneWidget);
    await tester.tap(find.byTooltip('Supprimer l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Fermer le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Ajouter au panier'), findsOneWidget);
    await tester.tap(find.text('Ajouter au panier'));
    await tester.pumpAndSettle();
    expect(find.text('Déjà dans le panier'), findsOneWidget);
  });

  testWidgets('le lecteur USB recherche sans clic et ajoute au panier ouvert', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    Donnees.produits = [Produit('001', 'Article test', 500, 10, 'Divers', 200)];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = oldProducts;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });

    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();
    const touches = {
      '0': LogicalKeyboardKey.digit0,
      '1': LogicalKeyboardKey.digit1,
      '2': LogicalKeyboardKey.digit2,
      '3': LogicalKeyboardKey.digit3,
      '4': LogicalKeyboardKey.digit4,
      '5': LogicalKeyboardKey.digit5,
      '6': LogicalKeyboardKey.digit6,
      '7': LogicalKeyboardKey.digit7,
      '8': LogicalKeyboardKey.digit8,
      '9': LogicalKeyboardKey.digit9,
    };
    Future<void> scanner(String code) async {
      for (final chiffre in code.split('')) {
        await tester.sendKeyEvent(touches[chiffre]!, character: chiffre);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
    }

    await scanner('001');
    expect(find.text('Article test'), findsOneWidget);
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Votre panier est vide.'), findsOneWidget);

    await scanner('001');
    expect(find.text('Article test x1'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer le panier'));
    await tester.pumpAndSettle();
    await scanner('001');
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Article test x2'), findsOneWidget);

    await scanner('404');
    expect(
      find.text(
        'Article introuvable. Recherchez-le manuellement ou consultez l’inventaire.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('article archivé et épuisé confirmé reste dans la commande', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    Donnees.produits = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = oldProducts;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });
    await tester.pumpWidget(
      MaterialApp(home: VendeusePage(ouvrirScanner: (_) async => '999')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('SCANNER L ARTICLE'));
    await tester.pumpAndSettle();
    expect(find.text('Article archivé'), findsOneWidget);
    await tester.tap(find.text('Ajouter'));
    await tester.pumpAndSettle();
    expect(find.textContaining('stock insuffisant'), findsOneWidget);
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Article archivé'), findsOneWidget);
    expect(find.textContaining('Stock insuffisant'), findsOneWidget);
    await tester.tap(find.text('VALIDER LA VENTE - 500 FCFA'));
    await tester.pumpAndSettle();
    expect(find.text('Article archivé test'), findsOneWidget);
    expect(find.text('Article archivé'), findsOneWidget);
    expect(find.textContaining('Stock insuffisant'), findsOneWidget);
  });

  testWidgets(
    'deux scans séparés ferment le scanner et augmentent la quantité',
    (tester) async {
      const canauxScanner = [
        MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
        MethodChannel('dev.steenbakker.mobile_scanner/scanner/event'),
        MethodChannel(
          'dev.steenbakker.mobile_scanner/scanner/deviceOrientation',
        ),
      ];
      for (final canal in canauxScanner) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          canal,
          (appel) async => appel.method == 'state'
              ? 0
              : (appel.method == 'request' ? false : null),
        );
      }
      final oldProducts = Donnees.produits;
      Donnees.produits = [];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        (_) async => null,
      );
      addTearDown(() {
        Donnees.produits = oldProducts;
        for (final canal in canauxScanner) {
          tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
            canal,
            null,
          );
        }
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          connectivity,
          null,
        );
      });
      await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SCANNER L ARTICLE'));
      await tester.pumpAndSettle();
      final scanner = tester.widget<MobileScanner>(find.byType(MobileScanner));
      expect(scanner.scanWindow, isNotNull);
      scanner.onDetect!(
        BarcodeCapture(barcodes: [Barcode(rawValue: 'inconnu')]),
      );
      await tester.runAsync(() async {
        for (var i = 0; i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump(const Duration(milliseconds: 20));
          if (find
              .textContaining('Article introuvable')
              .evaluate()
              .isNotEmpty) {
            return;
          }
        }
        throw StateError('Le résultat du scan inconnu est absent.');
      });
      expect(find.byType(ScannerPage), findsOneWidget);
      scanner.onDetect!(BarcodeCapture(barcodes: [Barcode(rawValue: '001')]));
      scanner.onDetect!(BarcodeCapture(barcodes: [Barcode(rawValue: '001')]));
      await tester.runAsync(() async {
        for (var i = 0; i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byType(ScannerPage).evaluate().isEmpty) return;
        }
        throw StateError('Le scanner du panier est resté ouvert.');
      });
      expect(find.byType(ScannerPage), findsNothing);
      expect(find.textContaining('quantité : 1'), findsOneWidget);
      await tester.tap(find.text('SCANNER L ARTICLE'));
      await tester.pumpAndSettle();
      final secondScanner = tester.widget<MobileScanner>(
        find.byType(MobileScanner),
      );
      secondScanner.onDetect!(
        BarcodeCapture(barcodes: [Barcode(rawValue: '001')]),
      );
      secondScanner.onDetect!(
        BarcodeCapture(barcodes: [Barcode(rawValue: '001')]),
      );
      await tester.runAsync(() async {
        for (var i = 0; i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump(const Duration(milliseconds: 20));
          if (find.byType(ScannerPage).evaluate().isEmpty) return;
        }
        throw StateError('Le second scanner du panier est resté ouvert.');
      });
      expect(find.byType(ScannerPage), findsNothing);
      expect(find.textContaining('quantité : 2'), findsOneWidget);
      await tester.tap(find.byTooltip('Ouvrir le panier'));
      await tester.pumpAndSettle();
      expect(find.text('Article test x2'), findsOneWidget);
      expect(find.text('TOTAL : 1000 FCFA'), findsOneWidget);
    },
  );

  testWidgets('les scans clavier rapides sont traités sans perte', (
    tester,
  ) async {
    final attente = Completer<void>();
    final codes = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ScannerPage(
          clavierPhysique: true,
          fileScansClavier: true,
          traiterCode: (code) async {
            codes.add(code);
            if (code == 'A') await attente.future;
            return ResultatScanCaisse(code, emettreSignal: false, succes: true);
          },
        ),
      ),
    );
    await tester.pump();
    Future<void> envoyer(LogicalKeyboardKey touche, String caractere) async {
      await tester.sendKeyEvent(touche, character: caractere);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
    }

    await envoyer(LogicalKeyboardKey.keyA, 'A');
    await envoyer(LogicalKeyboardKey.keyA, 'A');
    await envoyer(LogicalKeyboardKey.keyB, 'B');
    await envoyer(LogicalKeyboardKey.keyC, 'C');
    expect(codes, ['A']);
    attente.complete();
    await tester.pumpAndSettle();
    expect(codes, ['A', 'A', 'B', 'C']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'le scanner continu réarme un code retiré sans répéter un code présent',
    (tester) async {
      final codes = <String>[];
      final signaux = <String>[];
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'SystemSound.play')
            signaux.add(call.arguments as String);
          return null;
        },
      );
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ScannerPage(
            traiterCode: (code) async {
              codes.add(code);
              return ResultatScanCaisse(
                code,
                alerte: code == 'B',
                emettreSignal: code != 'C',
              );
            },
          ),
        ),
      );
      await tester.pump();
      void detecter(String code) {
        tester.widget<MobileScanner>(find.byType(MobileScanner)).onDetect!(
          BarcodeCapture(barcodes: [Barcode(rawValue: code)]),
        );
      }

      detecter('A');
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 500));
      detecter('A');
      await tester.pump(const Duration(seconds: 1));
      detecter('A');
      await tester.pump();
      expect(codes, ['A']);
      detecter('B');
      await tester.pumpAndSettle();
      expect(codes, ['A', 'B']);
      await tester.pump(const Duration(milliseconds: 1501));
      detecter('B');
      await tester.pumpAndSettle();
      expect(codes, ['A', 'B', 'B']);
      expect(signaux, [
        'SystemSoundType.click',
        'SystemSoundType.alert',
        'SystemSoundType.alert',
      ]);
      detecter('C');
      await tester.pumpAndSettle();
      expect(codes, ['A', 'B', 'B', 'C']);
      expect(signaux, hasLength(3));
      await tester.pumpWidget(const SizedBox());
    },
  );
}
