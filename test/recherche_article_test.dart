import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/photo_commande.dart';
import 'package:divina_shopping/recherche_article.dart';
import 'package:divina_shopping/reconnaissance_photo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

class _ReconnaissanceInversee extends ReconnaissancePhoto {
  int appels = 0;

  @override
  Future<ResultatReconnaissancePhoto> rechercher(
    Uint8List photo,
    List<Produit> catalogue, {
    void Function(int, int)? progression,
    int? limite = 5,
  }) async {
    appels++;
    return ResultatReconnaissancePhoto([
      PropositionPhoto(catalogue.last, 0.99),
      PropositionPhoto(catalogue.first, 0.8),
    ], 0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requetes = <String>[];
  var echecBase = false;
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
        expect(request.url.path, '/rest/v1/rpc/get_articles_localisation');
        final filtre = request.url.queryParameters['code']!;
        requetes.add(filtre);
        if (echecBase) {
          return http.Response(
            '{"message":"base indisponible"}',
            500,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          jsonEncode(
            filtre == 'eq.ART-123'
                ? [
                    {
                      'code': 'ART-123',
                      'nom': 'Article trouvé',
                      'prix_vente': 100,
                      'quantite': 1,
                      'categorie': '',
                      'prix_achat': 50,
                    },
                  ]
                : [],
          ),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });
  setUp(() {
    requetes.clear();
    echecBase = false;
  });

  test('recherche le code en base et distingue absence et erreur', () async {
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    final presente = photoAvecCodeBarres(photo, 'ART-123');
    final absente = photoAvecCodeBarres(photo, 'ART-INCONNU');

    final trouve = await analyserCodeArticlePhoto(presente);
    expect(trouve.produit?.code, 'ART-123');
    expect(requetes, ['eq.ART-123']);
    requetes.clear();
    final inconnu = await analyserCodeArticlePhoto(absente);
    expect(inconnu.code, 'ART-INCONNU');
    expect(inconnu.produit, isNull);
    expect(requetes, ['eq.ART-INCONNU']);
    requetes.clear();
    final sansCode = await analyserCodeArticlePhoto(photo);
    expect(sansCode.code, isNull);
    expect(sansCode.produit, isNull);
    expect(requetes, isEmpty);
    echecBase = true;
    await expectLater(analyserCodeArticlePhoto(presente), throwsException);
  });

  test('cherche les autres codes si le premier est inconnu', () async {
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(180, 180, 180));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    final inconnu = img.decodeJpg(photoAvecCodeBarres(photo, 'ART-INCONNU'))!;
    final connu = img.decodeJpg(photoAvecCodeBarres(photo, 'ART-123'))!;
    final ensemble = img.Image(
      width: inconnu.width + connu.width,
      height: inconnu.height,
    );
    img.compositeImage(ensemble, inconnu);
    img.compositeImage(ensemble, connu, dstX: inconnu.width);
    final fichier = Uint8List.fromList(img.encodeJpg(ensemble));
    expect(detecterCodeSurPhoto(fichier), 'ART-INCONNU');
    final analyse = await analyserCodeArticlePhoto(fichier);
    expect(analyse.produit?.code, 'ART-123');
    expect(requetes, ['eq.ART-INCONNU', 'eq.ART-123']);
  });

  testWidgets('le code trouvé évite la reconnaissance visuelle', (
    tester,
  ) async {
    final catalogue = [Produit('ART-123', 'Article', 100, 1, '', 50)];
    final reconnaissance = _ReconnaissanceInversee();
    Produit? selection;
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    final photo = photoAvecCodeBarres(
      Uint8List.fromList(img.encodeJpg(image)),
      'ART-123',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selection = await choisirArticleSurPhoto(
                  context,
                  photo,
                  catalogue,
                  reconnaissance: reconnaissance,
                );
              },
              child: const Text('Rechercher'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Rechercher'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    await tester.pumpAndSettle();
    expect(selection?.code, 'ART-123');
    expect(reconnaissance.appels, 0);
    expect(requetes, ['eq.ART-123']);
  });

  testWidgets('un code inconnu déclenche la recherche visuelle', (
    tester,
  ) async {
    final catalogue = [
      Produit('A', 'Article A', 100, 1, '', 50),
      Produit('B', 'Article B', 100, 1, '', 50),
    ];
    final reconnaissance = _ReconnaissanceInversee();
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    final photo = photoAvecCodeBarres(
      Uint8List.fromList(img.encodeJpg(image)),
      'ART-INCONNU',
    );
    final analyse = await tester.runAsync(
      () => analyserCodeArticlePhoto(photo),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => choisirArticleSurPhoto(
                context,
                photo,
                catalogue,
                reconnaissance: reconnaissance,
                analyseCode: analyse,
              ),
              child: const Text('Rechercher'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Rechercher'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pumpAndSettle();
    expect(requetes, ['eq.ART-INCONNU']);
    expect(reconnaissance.appels, 1);
    expect(find.text('Article A'), findsOneWidget);
  });

  testWidgets('un catalogue restreint refuse un article hors périmètre', (
    tester,
  ) async {
    final reconnaissance = _ReconnaissanceInversee();
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    final photo = photoAvecCodeBarres(
      Uint8List.fromList(img.encodeJpg(image)),
      'ART-123',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => choisirArticleSurPhoto(
                context,
                photo,
                [Produit('B', 'Article B', 100, 1, '', 50)],
                reconnaissance: reconnaissance,
                catalogueRestreint: true,
              ),
              child: const Text('Rechercher'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Rechercher'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 2)),
    );
    await tester.pumpAndSettle();
    expect(
      find.textContaining('non disponible dans ce catalogue'),
      findsOneWidget,
    );
    expect(reconnaissance.appels, 0);
  });

  testWidgets('les résultats photo suivent l’ordre récent du catalogue', (
    tester,
  ) async {
    final catalogue = [
      Produit('B', 'Article récent', 100, 1, '', 50),
      Produit('A', 'Article ancien', 100, 1, '', 50),
    ];
    final image = img.Image(width: 128, height: 128);
    img.fill(image, color: img.ColorRgb8(180, 110, 150));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => choisirArticleSurPhoto(
                context,
                photo,
                catalogue,
                reconnaissance: _ReconnaissanceInversee(),
              ),
              child: const Text('Rechercher'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Rechercher'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Article récent'), findsOneWidget);
    expect(find.text('Article ancien'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Article récent')).dy,
      lessThan(tester.getTopLeft(find.text('Article ancien')).dy),
    );
    await tester.tap(find.text('Article récent'));
    await tester.pumpAndSettle();
  });

  testWidgets('la recherche conserve les valeurs et la validation masquées', (
    tester,
  ) async {
    final formulaire = GlobalKey<FormState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Form(
            key: formulaire,
            child: SingleChildScrollView(
              child: ListeArticlesFiltrable<String>(
                articles: const ['Robe bleue 001', 'Robe rouge 002'],
                texteRecherche: (article) => article,
                construire: (context, article) => TextFormField(
                  key: ValueKey(article),
                  initialValue: article,
                  validator: (valeur) =>
                      valeur == null || valeur.isEmpty ? 'Obligatoire' : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final recherche = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(find.byKey(const ValueKey('Robe rouge 002')), '');
    await tester.enterText(recherche, '001 BLEUE');
    await tester.pump();
    expect(find.byKey(const ValueKey('Robe rouge 002')), findsNothing);
    expect(formulaire.currentState!.validate(), isFalse);
    await tester.enterText(recherche, '');
    await tester.pump();
    expect(
      tester
          .state<FormFieldState<String>>(
            find.byKey(const ValueKey('Robe rouge 002')),
          )
          .value,
      isEmpty,
    );
    await tester.enterText(recherche, 'inexistant');
    await tester.pump();
    expect(find.text('Aucun article trouvé.'), findsOneWidget);
  });

  testWidgets('les résultats ont une barre visible au-delà de cinq', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Widget liste(int nombre) => MaterialApp(
      home: Scaffold(
        body: ListeArticlesFiltrable<String>(
          articles: [for (var i = 1; i <= nombre; i++) 'Article $i'],
          hauteurMaxResultats: 180,
          texteRecherche: (article) => article,
          construire: (context, article) =>
              SizedBox(height: 60, child: Text(article)),
        ),
      ),
    );

    await tester.pumpWidget(liste(6));
    expect(find.byType(Scrollbar), findsOneWidget);
    expect(
      tester.widget<Scrollbar>(find.byType(Scrollbar)).thumbVisibility,
      isTrue,
    );
    final defilement = find.descendant(
      of: find.byType(Scrollbar),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('Article 6'),
      100,
      scrollable: defilement.first,
    );

    await tester.pumpWidget(liste(5));
    expect(find.byType(Scrollbar), findsNothing);
  });
}
