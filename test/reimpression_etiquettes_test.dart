import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/reimpression_etiquettes.dart';
import 'package:divina_shopping/police_pdf.dart';
import 'package:divina_shopping/etiquettes_pdf.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

class _ImpressionTest extends PrintingPlatform {
  Uint8List? bytes;

  @override
  Future<bool> layoutPdf(
    Printer? printer,
    LayoutCallback onLayout,
    String name,
    PdfPageFormat format,
    bool dynamicLayout,
    bool usePrinterSettings,
    OutputType outputType,
    bool forceCustomPrintPaper,
    bool windowsModernDialog,
  ) async {
    bytes = await onLayout(format);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Produit article(int index) =>
      Produit('$index', 'Article $index', 100, 1, 'Test', 50);

  final demandes = <Map<String, dynamic>>[];
  final suppressions = <Map<String, dynamic>>[];
  final validations = <Map<String, dynamic>>[];
  final photosChargees = <String>[];
  final impression = _ImpressionTest();
  var echecSuppression = false;
  setUpAll(() async {
    PrintingPlatform.instance = impression;
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        if (request.url.path.startsWith('/storage/v1/object/sign/')) {
          return http.Response(
            jsonEncode({'signedURL': '/signed-photo'}),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'GET' &&
            request.url.path.startsWith('/storage/v1/object/divina-images/')) {
          photosChargees.add(request.url.path);
          if (request.url.path.endsWith('invalide.jpg')) {
            return http.Response('image invalide', 200, request: request);
          }
          return http.Response.bytes(
            image.encodeJpg(image.Image(width: 8, height: 8)),
            200,
            request: request,
          );
        }
        Object? result;
        switch (request.url.path) {
          case '/rest/v1/rpc/get_demandes_reimpression_etiquette':
            result = demandes;
          case '/rest/v1/employes':
            result = [];
          case '/rest/v1/rpc/obtenir_groupes_entites':
            result = [];
          case '/rest/v1/rpc/demander_reimpression_etiquette':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            final demande = {
              'id': 'manager-${params['p_code']}',
              'produit': 'Article ${params['p_code']}',
              'code': params['p_code'],
              'statut': 'A_VALIDER',
            };
            demandes.add(demande);
            result = demande;
          case '/rest/v1/format_etiquettes':
            result = [
              {'largeur_mm': null, 'hauteur_mm': null},
            ];
          case '/rest/v1/rpc/valider_demande_reimpression':
            validations.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = null;
          case '/rest/v1/rpc/supprimer_demande_reimpression':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            suppressions.add(params);
            if (echecSuppression) {
              return http.Response(
                jsonEncode({'message': 'Le statut a changé', 'code': 'P0002'}),
                400,
                request: request,
                headers: {'content-type': 'application/json; charset=utf-8'},
              );
            }
            demandes.removeWhere((d) => d['id'] == params['p_demande_id']);
            result = null;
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

  setUp(() {
    demandes.clear();
    suppressions.clear();
    validations.clear();
    photosChargees.clear();
    impression.bytes = null;
    echecSuppression = false;
  });

  for (final (plateforme, scannerVisible) in [
    (TargetPlatform.windows, false),
    (TargetPlatform.android, true),
  ]) {
    testWidgets('scanner réimpression selon plateforme $plateforme', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = plateforme;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CatalogueReimpressionEtiquettes(
              produits: [article(1)],
              proprietaire: true,
              impressionEnCours: false,
              onDemander: (_) {},
              onImprimer:
                  (
                    _, {
                    required formatEtiquette,
                    required afficherPrix,
                    required afficherNom,
                  }) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.byTooltip('Scanner un code-barres'),
        scannerVisible ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  for (final (largeur, proprietaire) in [(320.0, false), (1200.0, true)]) {
    testWidgets('photo dans la recherche réimpression à $largeur px', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      await tester.binding.setSurfaceSize(Size(largeur, 800));
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.binding.setSurfaceSize(null);
      });
      final produit = article(1);
      Produit? demande;
      var photoUtilisee = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CatalogueReimpressionEtiquettes(
              produits: [produit],
              proprietaire: proprietaire,
              impressionEnCours: false,
              rechercherParPhoto: (context, catalogue) async {
                photoUtilisee = true;
                return produit;
              },
              onDemander: (p) => demande = p,
              onImprimer:
                  (
                    _, {
                    required formatEtiquette,
                    required afficherPrix,
                    required afficherNom,
                  }) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final recherche = find.widgetWithText(
        TextField,
        'Rechercher par nom ou code-barres…',
      );
      final photo = find.byTooltip('Rechercher par photo');
      expect(find.descendant(of: recherche, matching: photo), findsOneWidget);
      expect(
        find.descendant(
          of: recherche,
          matching: find.byTooltip('Scanner un code-barres'),
        ),
        findsOneWidget,
      );
      expect(find.text('PHOTO'), findsNothing);
      await tester.tap(photo);
      await tester.pumpAndSettle();
      expect(photoUtilisee, isTrue);
      if (proprietaire) {
        expect(find.text('DEMANDES À IMPRIMER (1)'), findsOneWidget);
      } else {
        expect(demande, produit);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'le gestionnaire voit sa demande en attente et peut l’ouvrir en aperçu',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        debugDefaultTargetPlatformOverride = null;
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      Donnees.produits = [article(1)];

      await tester.pumpWidget(
        const MaterialApp(
          home: ReimpressionEtiquettesPage(role: 'GESTIONNAIRE'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'état initial');
      await tester.tap(find.byKey(const ValueKey('queue-1')));
      await tester.pumpAndSettle();

      expect(find.text('DEMANDES À IMPRIMER (1)'), findsOneWidget);
      expect(find.text('En attente de validation'), findsOneWidget);
      expect(find.byKey(const ValueKey('print-selected')), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('print-selected')))
            .onPressed,
        isNull,
      );
      expect(find.text('100 FCFA'), findsOneWidget);
      final layoutException = tester.takeException();
      expect(
        layoutException,
        isNull,
        reason: layoutException is FlutterError
            ? layoutException.toStringDeep()
            : '$layoutException',
      );
    },
  );

  testWidgets('le propriétaire annule ou supprime après confirmation', (
    tester,
  ) async {
    demandes.addAll([
      {'id': '1', 'produit': 'Attente', 'code': '123', 'statut': 'A_IMPRIMER'},
      {'id': '2', 'produit': 'Terminée', 'code': '456', 'statut': 'TERMINEE'},
    ]);
    await tester.pumpWidget(
      const MaterialApp(home: ReimpressionEtiquettesPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Annuler la demande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RETOUR'));
    await tester.pumpAndSettle();
    expect(suppressions, isEmpty);
    await tester.tap(find.byTooltip('Annuler la demande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ANNULER LA DEMANDE'));
    await tester.pumpAndSettle();
    expect(suppressions.single, {
      'p_demande_id': '1',
      'p_statut': 'A_IMPRIMER',
    });
    expect(find.text('Attente'), findsNothing);
    await tester.tap(find.byTooltip('Supprimer la demande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(suppressions.last, {'p_demande_id': '2', 'p_statut': 'TERMINEE'});
    expect(find.text('Terminée'), findsNothing);
  });

  testWidgets('une erreur de suppression conserve la demande et est affichée', (
    tester,
  ) async {
    demandes.add({
      'id': '1',
      'produit': 'Attente',
      'code': '123',
      'statut': 'A_IMPRIMER',
    });
    echecSuppression = true;
    await tester.pumpWidget(
      const MaterialApp(home: ReimpressionEtiquettesPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Annuler la demande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ANNULER LA DEMANDE'));
    await tester.pumpAndSettle();
    expect(find.text('Attente'), findsOneWidget);
    expect(
      find.textContaining('Le statut a changé'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .toList()
          .toString(),
    );
  });

  testWidgets(
    'le gestionnaire imprime les demandes validées et supprime son historique',
    (tester) async {
      demandes.addAll([
        {
          'id': '1',
          'produit': 'Attente',
          'code': '123',
          'statut': 'A_IMPRIMER',
        },
        {'id': '2', 'produit': 'Terminée', 'code': '456', 'statut': 'TERMINEE'},
      ]);
      await tester.pumpWidget(
        const MaterialApp(
          home: ReimpressionEtiquettesPage(role: 'GESTIONNAIRE'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Imprimer'), findsOneWidget);
      expect(find.byTooltip('Annuler la demande'), findsNothing);
      expect(find.byTooltip('Supprimer la demande'), findsOneWidget);
      expect(find.text('Terminée'), findsOneWidget);
      demandes.clear();
      await tester.tap(find.byTooltip('Imprimer'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Cette demande n’est plus en attente'),
        findsOneWidget,
      );
    },
  );

  testWidgets('le propriétaire valide une demande en conservant le demandeur', (
    tester,
  ) async {
    demandes.add({
      'id': '7',
      'produit': 'Robe',
      'code': '789',
      'statut': 'A_VALIDER',
      'demandeur_nom': 'Awa Diop',
    });
    await tester.pumpWidget(
      const MaterialApp(home: ReimpressionEtiquettesPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Valider la demande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Awa Diop (demandeur)'));
    await tester.pumpAndSettle();
    expect(validations.single, {
      'p_demande_id': '7',
      'p_destinataire_id': null,
    });
  });

  testWidgets('le vendeur attend la validation et ne peut pas imprimer', (
    tester,
  ) async {
    demandes.add({
      'id': '8',
      'produit': 'Robe',
      'code': '789',
      'statut': 'A_VALIDER',
    });
    await tester.pumpWidget(
      const MaterialApp(home: ReimpressionEtiquettesPage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    expect(find.text('EN ATTENTE DE VALIDATION'), findsOneWidget);
    expect(find.byTooltip('Imprimer'), findsNothing);
    expect(find.byTooltip('Valider la demande'), findsNothing);
    expect(find.byTooltip('Annuler la demande'), findsOneWidget);
  });

  test(
    'generates A4 pages for all articles, including the last partial page',
    () async {
      final police = await chargerPolicePdf();
      final document = creerFichierCodesBarres(
        List.generate(22, article),
        police,
      );
      expect(document.document.pdfPageList.pages.length, 2);
      for (final page in document.document.pdfPageList.pages) {
        expect(page.pageFormat.width, PdfPageFormat.a4.width);
        expect(page.pageFormat.height, PdfPageFormat.a4.height);
      }
      expect((await document.save()).length, greaterThan(0));
      expect(() => creerFichierCodesBarres([], police), throwsArgumentError);
    },
  );

  test('generates one custom-sized page per article', () async {
    final police = await chargerPolicePdf();
    for (final dimensions in [(20.0, 40.0), (30.0, 58.0)]) {
      final format = PdfPageFormat(
        dimensions.$1 * PdfPageFormat.mm,
        dimensions.$2 * PdfPageFormat.mm,
      );
      final document = creerFichierCodesBarres(
        List.generate(2, article),
        police,
        formatEtiquette: format,
      );
      expect(document.document.pdfPageList.pages.length, 2);
      for (final page in document.document.pdfPageList.pages) {
        expect(page.pageFormat.width, closeTo(format.width, 0.001));
        expect(page.pageFormat.height, closeTo(format.height, 0.001));
      }
      expect((await document.save()).length, greaterThan(0));
    }
    expect(
      () => creerFichierCodesBarres(
        [article(0)],
        police,
        formatEtiquette: PdfPageFormat(
          2 * PdfPageFormat.mm,
          40 * PdfPageFormat.mm,
        ),
      ),
      throwsArgumentError,
    );
  });

  test('intègre les photos en A4 et en format personnalisé', () async {
    final police = await chargerPolicePdf();
    final photo = pw.MemoryImage(
      Uint8List.fromList(image.encodeJpg(image.Image(width: 8, height: 8))),
    );
    final produits = [
      Produit('0400807570766', 'Article avec photo', 100, 1, 'Test', 50),
      Produit('0459381995151', 'Article sans photo', 100, 1, 'Test', 50),
    ];
    for (final format in [
      null,
      PdfPageFormat(30 * PdfPageFormat.mm, 58 * PdfPageFormat.mm),
    ]) {
      final pdf = creerFichierCodesBarres(
        produits,
        police,
        formatEtiquette: format,
        photos: {'0400807570766': photo},
      );
      expect(pdf.document.pdfPageList.pages.length, format == null ? 1 : 2);
      final bytes = await pdf.save();
      expect(
        RegExp(r'/Subtype\s*/Image').allMatches(latin1.decode(bytes)),
        hasLength(1),
      );
    }
  });

  testWidgets('prints selected articles or the entire catalogue', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final produits = List.generate(3, article);
    List<Produit>? aImprimer;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CatalogueReimpressionEtiquettes(
              produits: produits,
              proprietaire: true,
              impressionEnCours: false,
              onDemander: (_) {},
              onImprimer:
                  (
                    articles, {
                    required formatEtiquette,
                    required afficherPrix,
                    required afficherNom,
                  }) => aImprimer = articles,
            ),
          ),
        ),
      ),
    );
    expect(find.text('IMPRIMER LA SÉLECTION (0)'), findsOneWidget);
    await tester.tap(find.byType(Checkbox).at(0));
    await tester.ensureVisible(find.byType(Checkbox).at(2));
    await tester.tap(find.byType(Checkbox).at(2));
    await tester.pump();
    await tester.ensureVisible(find.text('IMPRIMER LA SÉLECTION (2)'));
    await tester.tap(find.text('IMPRIMER LA SÉLECTION (2)'));
    expect(aImprimer, [produits[0], produits[2]]);
    expect(find.text('IMPRIMER TOUS LES CODES'), findsNothing);
    expect(find.byTooltip('Affecter l’impression'), findsNWidgets(3));
  });

  testWidgets('desktop preview configures copies and print options', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1440, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final produit = Produit(
      '1234567890123',
      'Article de démonstration',
      10000,
      5,
      'Test',
      50,
    );
    final autreProduit = Produit(
      '9876543210987',
      'Deuxième article',
      8500,
      2,
      'Test',
      50,
    );
    List<Produit>? aImprimer;
    PdfPageFormat? formatImpression;
    bool? prixAffiche;
    bool? nomAffiche;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CatalogueReimpressionEtiquettes(
            produits: [produit, autreProduit],
            proprietaire: true,
            impressionEnCours: false,
            onDemander: (_) {},
            onImprimer:
                (
                  articles, {
                  required formatEtiquette,
                  required afficherPrix,
                  required afficherNom,
                }) {
                  aImprimer = articles;
                  formatImpression = formatEtiquette;
                  prixAffiche = afficherPrix;
                  nomAffiche = afficherNom;
                },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('PREVIEW'), findsOneWidget);
    expect(
      find.text(
        'Sélectionnez un article à gauche ou scannez un code-barres pour prévisualiser et imprimer son étiquette.',
      ),
      findsOneWidget,
    );
    expect(find.text('Imprimer les étiquettes (0)'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('print-selected')))
          .onPressed,
      isNull,
    );

    await tester.tap(find.byKey(const ValueKey('queue-1234567890123')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('copies-plus-1234567890123')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('copies-plus-1234567890123')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('copies-minus-1234567890123')));
    await tester.pumpAndSettle();
    expect(
      find.text('Imprimer les étiquettes (2)'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .toList()
          .toString(),
    );
    expect(find.text('Article de démonstration'), findsWidgets);

    await tester.tap(find.byType(DropdownButton<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('40 × 25 mm'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Afficher le prix'));
    await tester.tap(find.text('Afficher le nom'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('print-selected')));

    expect(aImprimer, hasLength(2));
    expect(aImprimer!.every((item) => item.code == produit.code), isTrue);
    expect(formatImpression!.width, closeTo(40 * PdfPageFormat.mm, 0.001));
    expect(formatImpression!.height, closeTo(25 * PdfPageFormat.mm, 0.001));
    expect(prixAffiche, isFalse);
    expect(nomAffiche, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la photo ajoute un article absent du catalogue local', (
    tester,
  ) async {
    final nouveau = article(9);
    List<Produit>? aImprimer;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CatalogueReimpressionEtiquettes(
              produits: [article(1)],
              proprietaire: true,
              impressionEnCours: false,
              rechercherParPhoto: (context, catalogue) async => nouveau,
              onDemander: (_) {},
              onImprimer:
                  (
                    articles, {
                    required formatEtiquette,
                    required afficherPrix,
                    required afficherNom,
                  }) => aImprimer = articles,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('IMPRIMER LA SÉLECTION (1)'));
    await tester.tap(find.text('IMPRIMER LA SÉLECTION (1)'));
    expect(aImprimer, [nouveau]);
  });

  testWidgets('imprime les photos des articles sélectionnés uniquement', (
    tester,
  ) async {
    Donnees.produits = [
      Produit('1', 'Article 1', 100, 1, 'Test', 50, imageUrl: 'un.jpg'),
      Produit('2', 'Article 2', 100, 1, 'Test', 50, imageUrl: 'deux.jpg'),
      Produit('3', 'Article 3', 100, 1, 'Test', 50, imageUrl: 'trois.jpg'),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: ReimpressionEtiquettesPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).at(0));
    await tester.tap(find.byType(Checkbox).at(1));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('IMPRIMER LA SÉLECTION (2)'));
    await tester.tap(find.text('IMPRIMER LA SÉLECTION (2)'));
    await tester.pumpAndSettle();
    expect(
      photosChargees,
      hasLength(2),
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .toList()
          .toString(),
    );
    expect(photosChargees.any((path) => path.endsWith('un.jpg')), isTrue);
    expect(photosChargees.any((path) => path.endsWith('deux.jpg')), isTrue);
    expect(impression.bytes, isNotNull);
    expect(
      RegExp(
        r'/Subtype\s*/Image',
      ).allMatches(latin1.decode(impression.bytes!)).length,
      2,
    );
  });

  testWidgets('signale une photo illisible sans lancer l’impression', (
    tester,
  ) async {
    Donnees.produits = [
      Produit('1', 'Article 1', 100, 1, 'Test', 50, imageUrl: 'invalide.jpg'),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: ReimpressionEtiquettesPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('IMPRIMER LA SÉLECTION (1)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Photo de Article 1'), findsOneWidget);
    expect(impression.bytes, isNull);
  });

  testWidgets('validates and saves the shared owner dimensions', (
    tester,
  ) async {
    final produits = [article(1)];
    var enregistrements = 0;
    PdfPageFormat? format;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: FormulaireFormatEtiquettes(
              formatEnregistre: null,
              onEnregistrerFormat: (pageFormat) async {
                enregistrements++;
                format = pageFormat;
              },
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LE FORMAT POUR TOUS'));
    await tester.pumpAndSettle();
    expect(enregistrements, 0);
    expect(find.text('Entrez une valeur supérieure à 2 mm.'), findsNWidgets(2));
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Largeur (mm)'),
      '20',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Hauteur (mm)'),
      '40,5',
    );
    await tester.tap(find.text('ENREGISTRER LE FORMAT POUR TOUS'));
    await tester.pumpAndSettle();
    expect(enregistrements, 1);
    expect(format!.width, closeTo(20 * PdfPageFormat.mm, 0.001));
    expect(format!.height, closeTo(40.5 * PdfPageFormat.mm, 0.001));
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LE FORMAT POUR TOUS'));
    await tester.pumpAndSettle();
    expect(enregistrements, 2);
    expect(format, isNull);
  });

  test('individual barcode pages use the shared dimensions', () async {
    final document = pw.Document();
    final format = PdfPageFormat(30 * PdfPageFormat.mm, 58 * PdfPageFormat.mm);
    document.addPage(pageCodeBarres('Article', '123456', format));
    expect(
      document.document.pdfPageList.pages.single.pageFormat.width,
      format.width,
    );
    expect(
      document.document.pdfPageList.pages.single.pageFormat.height,
      format.height,
    );
    expect((await document.save()).length, greaterThan(0));
    final defaultDocument = pw.Document();
    defaultDocument.addPage(pageCodeBarres('Article', '123456', null));
    final defaultFormat =
        defaultDocument.document.pdfPageList.pages.single.pageFormat;
    expect(defaultFormat.width, PdfPageFormat.a4.width);
    expect(defaultFormat.height, PdfPageFormat.a4.height);
    expect((await defaultDocument.save()).length, greaterThan(0));
  });
}
