import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/commandes_fournisseur.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:pdf/pdf.dart';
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

class _SelecteurTest extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile.fromData(
    Uint8List.fromList(image.encodeJpg(image.Image(width: 4, height: 4))),
    name: 'photo.jpg',
  );
}

String _textePdf(Uint8List bytes) {
  final source = latin1.decode(bytes);
  final texte = StringBuffer(source);
  final debutFlux = RegExp(r'stream\r?\n');
  for (final match in debutFlux.allMatches(source)) {
    final fin = source.indexOf('endstream', match.end);
    if (fin < 0) continue;
    try {
      texte.write(
        latin1.decode(ZLibDecoder().decodeBytes(bytes.sublist(match.end, fin))),
      );
    } on FormatException {
      // Some streams are not compressed.
    }
  }
  return texte.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final impression = _ImpressionTest();
  final requetes = <Map<String, dynamic>>[];
  final creations = <Map<String, dynamic>>[];
  final modifications = <Map<String, dynamic>>[];
  final paiements = <Map<String, dynamic>>[];
  var bons = <Map<String, dynamic>>[];
  var lignesBon = <Map<String, dynamic>>[];

  setUpAll(() async {
    PrintingPlatform.instance = impression;
    ImagePickerPlatform.instance = _SelecteurTest();
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        Object? result;
        if (request.url.path.startsWith('/storage/v1/object/divina-images/')) {
          return http.Response(
            jsonEncode({
              'Key': request.url.path.substring('/storage/v1/object/'.length),
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        switch (request.url.path) {
          case '/rest/v1/fournisseurs':
            result = [
              {'id': 'cm', 'nom': 'Cameroun', 'localisation': 'CAMEROUN'},
              {'id': 'cn', 'nom': 'Chine', 'localisation': 'ETRANGER'},
              {'id': 'inconnu', 'nom': 'Inconnu', 'localisation': null},
            ];
          case '/rest/v1/rpc/get_taux_change_usd':
            result = 600;
          case '/rest/v1/rpc/get_bons_fournisseurs_devise':
            result = bons;
          case '/rest/v1/rpc/marquer_bon_fournisseur_paye':
            paiements.add(jsonDecode(request.body) as Map<String, dynamic>);
            bons = [
              for (final bon in bons) {...bon, 'payee': true},
            ];
            result = null;
          case '/rest/v1/rpc/modifier_bon_fournisseur':
          case '/rest/v1/rpc/modifier_bon_petite_quantite':
            modifications.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = null;
          case '/rest/v1/rpc/fournisseurs_articles_simulation_devise':
            result = [
              {'code': '001', 'fournisseur_id': 'cm'},
              {'code': '002', 'fournisseur_id': 'cm'},
              {'code': '003', 'fournisseur_id': 'cm'},
            ];
          case '/rest/v1/rpc/creer_bon_fournisseur_devise':
          case '/rest/v1/rpc/creer_bon_fournisseur_simulation':
          case '/rest/v1/rpc/creer_bon_simulation_petite_quantite':
            requetes.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = {
              'id': 'bon',
              'reference': 'CMD-TEST',
              'devise': 'USD',
              'total_devise': 2.468,
            };
          case '/rest/v1/rpc/get_lignes_bon_fournisseur_devise':
            result = lignesBon;
          case '/rest/v1/rpc/creer_article_photo_bon_devise':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            creations.add(params);
            result = {
              'code': '002',
              'nom': params['p_nom'],
              'prix_achat_usd': 2.5,
              'prix_achat': 1500,
              'fournisseur_localisation': params['p_localisation_attendue'],
              'prix_vente': params['p_prix_vente'],
              'quantite': 0,
              'categorie': 'Divers',
              'image_url': params['p_photo'],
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

  setUp(() {
    requetes.clear();
    creations.clear();
    modifications.clear();
    paiements.clear();
    bons = [];
    lignesBon = [
      {
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'prix_devise': 1.234,
      },
    ];
    impression.bytes = null;
    Donnees.produits = [
      Produit('001', 'Article', 2000, 3, 'Divers', 500, prixAchatUsd: 1.234),
    ];
  });

  testWidgets('le propriétaire marque le bon payé', (tester) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 100,
        'devise': 'FCFA',
        'updated_at': '2026-01-01T10:00:00Z',
        'simulation_id': 'simulation',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('NON PAYÉE'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('MARQUER PAYÉ'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('MARQUER PAYÉ'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sera verrouillée'), findsOneWidget);
    await tester.tap(find.text('MARQUER PAYÉ').last);
    await tester.pumpAndSettle();
    expect(paiements.single['p_commande_id'], 'bon');
    expect(find.text('PAYÉE'), findsOneWidget);
    expect(find.text('MARQUER PAYÉ'), findsNothing);
  });

  testWidgets('modifie un bon payé et ajoute un article du fournisseur', (
    tester,
  ) async {
    Donnees.produits.add(
      Produit(
        '002',
        'Autre',
        2000,
        0,
        'Divers',
        1200,
        prixAchatUsd: 2,
        imageUrl: 'https://example.invalid/article.png',
      ),
    );
    lignesBon = [
      {
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'prix_devise': 500,
      },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: ModifierBonCommandePage(
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'fournisseur_id': 'cm',
            'statut': 'EN_ATTENTE',
            'payee': true,
            'devise': 'FCFA',
            'simulation_id': 'simulation',
            'updated_at': '2026-01-01T10:00:00Z',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Ce bon restera payé après modification.'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Le rapport et l’objectif seront recalculés à partir '
        'des quantités commandées et du stock enregistré.',
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée').first,
      '4',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Prix d’achat').first,
      '750',
    );
    await tester.ensureVisible(find.text('Ajouter un article du fournisseur'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajouter un article du fournisseur'));
    await tester.pumpAndSettle();
    expect(find.text('1200 FCFA'), findsOneWidget);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is ArticleImage &&
            widget.chemin == 'https://example.invalid/article.png',
      ),
      findsWidgets,
    );
    await tester.tap(find.text('Autre · 002').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('AJOUTER AU BON'));
    await tester.tap(find.text('AJOUTER AU BON'));
    await tester.pumpAndSettle();
    final articleAjoute = find.ancestor(
      of: find.text('Autre · 002'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: articleAjoute,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is ArticleImage &&
              widget.chemin == 'https://example.invalid/article.png',
        ),
      ),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(modifications, hasLength(1));
    expect(modifications.single['p_version'], '2026-01-01T10:00:00Z');
    final lignes = modifications.single['p_lignes'] as List;
    expect(lignes, [
      {'code': '001', 'quantite': 4, 'prix_devise': '750'},
      {'code': '002', 'quantite': 1, 'prix_devise': '1200'},
    ]);
  });

  testWidgets('affiche les prix USD et signale un prix manquant', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Donnees.produits.add(
      Produit('002', 'Autre', 2000, 0, 'Divers', 1200, prixAchatUsd: 2.5),
    );
    Donnees.produits.add(Produit('003', 'Sans prix', 2000, 0, 'Divers', 1200));
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.7)),
          child: child!,
        ),
        home: const ModifierBonCommandePage(
          commande: {
            'id': 'bon',
            'fournisseur_id': 'cm',
            'statut': 'EN_ATTENTE',
            'devise': 'USD',
            'updated_at': '2026-01-01T10:00:00Z',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Ajouter un article du fournisseur'));
    await tester.tap(find.text('Ajouter un article du fournisseur'));
    await tester.pumpAndSettle();
    expect(find.text('2.50 USD'), findsOneWidget);
    expect(find.text('Prix USD manquant'), findsOneWidget);
    await tester.tap(find.text('Sans prix · 003').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('AJOUTER AU BON'));
    await tester.tap(find.text('AJOUTER AU BON'));
    await tester.pumpAndSettle();
    expect(
      find.text('Renseignez le prix USD de cet article avant de l’ajouter.'),
      findsOneWidget,
    );
  });

  testWidgets('retire uniquement les articles non réceptionnés', (
    tester,
  ) async {
    lignesBon = [
      {
        'code': '001',
        'produit': 'Reçu',
        'qte_commandee': 2,
        'qte_recue': 1,
        'prix_devise': 500,
      },
      {
        'code': '002',
        'produit': 'Non reçu',
        'qte_commandee': 3,
        'qte_recue': 0,
        'prix_devise': 600,
      },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: ModifierBonCommandePage(
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'fournisseur_id': 'cm',
            'statut': 'PARTIELLE',
            'devise': 'FCFA',
            'updated_at': '2026-01-01T10:00:00Z',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final premier = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'RETIRER').first,
    );
    expect(premier.onPressed, isNull);
    final second = find.widgetWithText(TextButton, 'RETIRER').last;
    await tester.ensureVisible(second);
    await tester.pumpAndSettle();
    await tester.tap(second);
    await tester.pumpAndSettle();
    expect(find.text('Non reçu · 002'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect((modifications.single['p_lignes'] as List), hasLength(1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('avertit quand une modification passe sous 100 unités', (
    tester,
  ) async {
    lignesBon = [
      {
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 100,
        'qte_recue': 0,
        'prix_devise': 500,
      },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: ModifierBonCommandePage(
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'fournisseur_id': 'cm',
            'statut': 'EN_ATTENTE',
            'devise': 'FCFA',
            'simulation_id': 'simulation',
            'updated_at': '2026-01-01T10:00:00Z',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée'),
      '99',
    );
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(find.textContaining('99 unités'), findsOneWidget);
    await tester.tap(find.text('CONTINUER À MODIFIER'));
    await tester.pumpAndSettle();
    expect(modifications, isEmpty);
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CHOISIR LA DATE ET VERROUILLER'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(modifications, hasLength(1));
    expect(modifications.single['p_nouveau_debut'], isNotNull);
  });

  testWidgets('avertit sous 100 unités et transmet la nouvelle date', (
    tester,
  ) async {
    Donnees.produits.add(
      Produit('002', 'Autre', 2000, 0, 'Divers', 500, prixAchatUsd: 1.234),
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: NouveauBonCommandePage(
          simulationId: 'simulation',
          initialQuantites: {'001': 40, '002': 59},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LE BON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    expect(find.textContaining('99 unités'), findsOneWidget);
    expect(find.textContaining('200 unités'), findsOneWidget);
    expect(requetes, isEmpty);
    await tester.tap(find.text('CHOISIR LA DATE ET VERROUILLER'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(requetes, hasLength(1));
    expect(requetes.single['p_nouveau_debut'], isNotNull);
    expect(find.text('Bon enregistré'), findsOneWidget);
  });

  testWidgets('ne propose pas le choix à partir de 100 unités', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NouveauBonCommandePage(
          simulationId: 'simulation',
          initialQuantites: {'001': 100},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LE BON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    expect(find.text('Petite quantité à commander'), findsNothing);
    expect(requetes, hasLength(1));
    expect(requetes.single.containsKey('p_nouveau_debut'), isFalse);
  });

  testWidgets('le choix augmenter l’objectif ne crée pas de bon', (
    tester,
  ) async {
    bool? resultat;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                resultat = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const NouveauBonCommandePage(
                      simulationId: 'simulation',
                      initialQuantites: {'001': 99},
                    ),
                  ),
                );
              },
              child: const Text('OUVRIR'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OUVRIR'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LE BON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AUGMENTER L’OBJECTIF'));
    await tester.pumpAndSettle();
    expect(resultat, isFalse);
    expect(requetes, isEmpty);
    expect(find.text('OUVRIR'), findsOneWidget);
  });

  testWidgets('scanne et ajoute un article existant', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NouveauBonCommandePage(ouvrirScanner: (_) async => '001'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('SCANNER'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('SCANNER'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('TOTAL : 740 FCFA'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : 740 FCFA'), findsOneWidget);
  });

  testWidgets('signale un code inconnu', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NouveauBonCommandePage(ouvrirScanner: (_) async => 'inconnu'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('SCANNER'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('SCANNER'));
    await tester.pump();
    expect(
      find.text('Article introuvable pour le code inconnu.'),
      findsOneWidget,
    );
  });

  testWidgets('sélectionne un article existant après choix de photo', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: NouveauBonCommandePage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('AJOUTER PAR PHOTO'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('AJOUTER PAR PHOTO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Code 001').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('TOTAL : 740 FCFA'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : 740 FCFA'), findsOneWidget);
    expect(creations, isEmpty);
  });

  testWidgets('crée un article photo et l’ajoute immédiatement', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: NouveauBonCommandePage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('AJOUTER PAR PHOTO'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('AJOUTER PAR PHOTO'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CRÉER UN NOUVEL ARTICLE'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nom de l’article'),
      'Nouveau',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Prix d’achat FCFA'),
      '1500',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Prix de vente FCFA'),
      '3000',
    );
    await tester.tap(find.text('CRÉER ET AJOUTER'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 50 && creations.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(
      creations,
      isNotEmpty,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .whereType<String>()
          .join(' | '),
    );
    expect(creations.single['p_montant'], '1500');
    expect(creations.single['p_localisation_attendue'], 'CAMEROUN');
    expect(creations.single['p_prix_vente'], 3000);
    expect(Donnees.produits.last.stock, 0);
    await tester.scrollUntilVisible(
      find.text('TOTAL : 1500 FCFA'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : 1500 FCFA'), findsOneWidget);
  });

  for (final afficherPrix in [false, true]) {
    testWidgets(
      'convertit en USD et exporte ${afficherPrix ? "avec" : "sans"} prix',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(
            home: NouveauBonCommandePage(initialQuantites: {'001': 2}),
          ),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('TOTAL : 1480 FCFA'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('TOTAL : 1480 FCFA'), findsOneWidget);
        await tester.ensureVisible(
          find.byType(DropdownButtonFormField<String>).first,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byType(DropdownButtonFormField<String>).first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Chine').last);
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('TOTAL : 2.468 USD'),
          250,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('TOTAL : 2.468 USD'), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('ENREGISTRER LE BON'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text('ENREGISTRER LE BON'));
        await tester.pumpAndSettle();
        expect(requetes.single['p_fournisseur_id'], 'cn');
        expect(requetes.single['p_lignes'], [
          {'code': '001', 'quantite': 2, 'prix_usd': '1.234'},
        ]);
        await tester.tap(find.text('GÉNÉRER LE PDF'));
        await tester.pumpAndSettle();
        expect(find.text('SANS PRIX'), findsOneWidget);
        expect(find.text('AVEC PRIX'), findsOneWidget);
        await tester.tap(find.text(afficherPrix ? 'AVEC PRIX' : 'SANS PRIX'));
        await tester.pumpAndSettle();
        final contenu = _textePdf(impression.bytes!);
        expect(contenu, contains('Article'));
        expect(
          contenu,
          afficherPrix ? contains('1.234') : isNot(contains('1.234')),
        );
        expect(
          contenu,
          afficherPrix ? contains('2.468') : isNot(contains('2.468')),
        );
      },
    );
  }
}
