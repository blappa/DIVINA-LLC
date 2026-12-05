import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/reimpression_etiquettes.dart';
import 'package:divina_shopping/police_pdf.dart';
import 'package:divina_shopping/etiquettes_pdf.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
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
  Produit article(int index) =>
      Produit('$index', 'Article $index', 100, 1, 'Test', 50);

  final demandes = <Map<String, dynamic>>[];
  final suppressions = <Map<String, dynamic>>[];
  final validations = <Map<String, dynamic>>[];
  var echecSuppression = false;
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        Object? result;
        switch (request.url.path) {
          case '/rest/v1/rpc/get_demandes_reimpression_etiquette':
            result = demandes;
          case '/rest/v1/employes':
            result = [];
          case '/rest/v1/format_etiquettes':
            result = {'largeur_mm': null, 'hauteur_mm': null};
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
    echecSuppression = false;
  });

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
              onImprimer: (articles) => aImprimer = articles,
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
