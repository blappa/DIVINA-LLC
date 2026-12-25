import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/approvisionnement.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/police_pdf.dart';
import 'package:divina_shopping/photo_commande.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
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

class _SelecteurPhotoTest extends ImagePickerPlatform {
  _SelecteurPhotoTest(this.photo);
  final XFile photo;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => photo;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final receptions = <Map<String, dynamic>>[];
  final associations = <Map<String, dynamic>>[];
  final demandes = <Map<String, dynamic>>[];
  final demandesCodes = <Map<String, dynamic>>[];
  final demandesEnvoyees = <Map<String, dynamic>>[];
  final archives = <Map<String, dynamic>>[];
  final actionsDemandes = <String>[];
  setUp(() {
    associations.clear();
    demandes.clear();
    demandesCodes.clear();
    demandesEnvoyees.clear();
    archives.clear();
    actionsDemandes.clear();
  });
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        Object? response;
        switch (request.url.path) {
          case '/rest/v1/rpc/get_demandes_code_barres_articles':
            response = demandesCodes;
          case '/rest/v1/fournisseurs':
            response = [
              {'id': 'f1', 'nom': 'Local', 'localisation': 'CAMEROUN'},
              {'id': 'f2', 'nom': 'International', 'localisation': 'ETRANGER'},
            ];
          case '/rest/v1/rpc/get_taux_change_usd':
            response = 600;
          case '/rest/v1/rpc/get_articles_localisation':
            response = [
              for (final produit in Donnees.produits)
                if (request.url.queryParameters['code'] == 'eq.${produit.code}')
                  {
                    'code': produit.code,
                    'nom': produit.nom,
                    'prix_vente': produit.prixVente,
                    'quantite': produit.stock,
                    'categorie': produit.categorie,
                    'prix_achat': produit.prixAchat,
                  },
            ];
          case '/rest/v1/rpc/get_demandes_approvisionnement':
            response = demandes;
          case '/rest/v1/rpc/demander_approvisionnement':
            demandesEnvoyees.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            response = {'reference': 'DEM-1'};
          case '/rest/v1/rpc/get_demandes_approvisionnement_archivees':
            response = archives;
          case '/rest/v1/rpc/archiver_demande_approvisionnement':
            actionsDemandes.add('archiver');
            final id =
                (jsonDecode(request.body)
                    as Map<String, dynamic>)['p_demande_id'];
            final demande = demandes.firstWhere((item) => item['id'] == id);
            demandes.remove(demande);
            archives.add(demande);
            response = null;
          case '/rest/v1/rpc/supprimer_demande_approvisionnement_archivee':
            actionsDemandes.add('supprimer');
            final id =
                (jsonDecode(request.body)
                    as Map<String, dynamic>)['p_demande_id'];
            archives.removeWhere((item) => item['id'] == id);
            response = null;
          case '/rest/v1/rpc/get_commandes_fournisseurs':
            response = [];
          case '/rest/v1/rpc/fournisseurs_articles_simulation_devise':
            response = associations;
          case '/rest/v1/rpc/enregistrer_approvisionnement_devise':
            receptions.add(jsonDecode(request.body) as Map<String, dynamic>);
            final achat =
                receptions.last['p_localisation_attendue'] == 'ETRANGER'
                ? (double.parse(receptions.last['p_montant'] as String) * 600)
                      .round()
                : int.parse(receptions.last['p_montant'] as String);
            response = {
              'quantite': 5,
              'prix_achat': achat,
              'prix_achat_usd': achat / 600,
              'fournisseur_localisation':
                  receptions.last['p_localisation_attendue'],
              'prix_vente': 900,
            };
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

  for (final (plateforme, scannerVisible) in [
    (TargetPlatform.windows, false),
    (TargetPlatform.android, true),
  ]) {
    testWidgets('scanner approvisionnement selon plateforme $plateforme', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = plateforme;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      await tester.pumpWidget(
        const MaterialApp(home: ApprovisionnementPage(role: 'Gestionnaire')),
      );
      await tester.pumpAndSettle();

      expect(
        find.byTooltip('Scanner un code-barres'),
        scannerVisible ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('affiche la saisie propriétaire à côté du catalogue sur laptop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.produits = anciensProduits;
    });
    Donnees.produits = [Produit('B01', 'Article bureau', 900, 2, 'Test', 400)];
    demandesCodes.add({
      'demande_id': 'demande',
      'article_code': 'B01',
      'demandeur_nom': 'Collègue',
    });
    await tester.pumpWidget(
      const MaterialApp(home: ApprovisionnementPage(role: 'Propriétaire')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Aucun article sélectionné'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Article bureau').first,
      200,
      scrollable: find
          .descendant(
            of: find.byType(CustomScrollView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Stock faible : 2 article(s)'), findsOneWidget);
    expect(
      find.text('Nouveau code-barres demandé par Collègue'),
      findsOneWidget,
    );
    expect(find.text('Demander un nouveau code-barres'), findsOneWidget);
    Navigator.of(
      tester.element(find.text('Stock faible : 2 article(s)')),
    ).pop();
    await tester.pumpAndSettle();
    expect(find.text('Aucun article sélectionné'), findsOneWidget);
    await tester.tap(find.text('Article bureau').first);
    await tester.pumpAndSettle();
    expect(find.text('Article bureau'), findsNWidgets(2));
    expect(find.text('SAISIE D’APPROVISIONNEMENT'), findsOneWidget);
    expect(find.text('Fournisseur'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Article bureau').first).dx,
      lessThan(tester.getTopLeft(find.text('SAISIE D’APPROVISIONNEMENT')).dx),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('ouvre la saisie propriétaire en popup sur téléphone', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('B01', 'Article mobile', 900, 2, 'Test', 400)];
    await tester.pumpWidget(
      const MaterialApp(home: ApprovisionnementPage(role: 'Propriétaire')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Article mobile'));
    await tester.tap(find.text('Article mobile'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    expect(
      tester.widget<Dialog>(find.byType(Dialog)).backgroundColor,
      Colors.white,
    );
    expect(find.widgetWithText(TextField, 'Quantité reçue *'), findsOneWidget);
    expect(find.text('Fournisseur'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer la saisie'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(ApprovisionnementPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la photo sélectionne le code trouvé pour l’approvisionnement', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final ancienSelecteur = ImagePickerPlatform.instance;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      ImagePickerPlatform.instance = ancienSelecteur;
    });
    Donnees.produits = [Produit('001', 'Article photo', 900, 2, 'Test', 750)];
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    ImagePickerPlatform.instance = _SelecteurPhotoTest(
      XFile.fromData(
        photoAvecCodeBarres(Uint8List.fromList(img.encodeJpg(image)), '001'),
        name: 'article.jpg',
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(home: ApprovisionnementPage(role: 'Propriétaire')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('RECHERCHER PAR PHOTO'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Choisir dans la galerie'));
      for (var i = 0; i < 120; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump();
        if (find
            .widgetWithText(TextField, 'Quantité reçue *')
            .evaluate()
            .isNotEmpty) {
          return;
        }
      }
      throw StateError('La recherche photo ne s’est pas terminée.');
    });
    expect(find.widgetWithText(TextField, 'Quantité reçue *'), findsOneWidget);
  });

  testWidgets('records the purchase price without changing the sale price', (
    tester,
  ) async {
    receptions.clear();
    final oldReceptions = Donnees.approvisionnements;
    Donnees.approvisionnements = [];
    addTearDown(() => Donnees.approvisionnements = oldReceptions);
    final article = Produit('00123', 'Article', 900, 2, 'Test', 400);
    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Propriétaire',
          produitInitial: article,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('International'), findsOneWidget);
    await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local').last);
    await tester.pumpAndSettle();
    final prix = find.widgetWithText(TextField, 'Prix d’achat (FCFA)');
    expect(find.text('Prix de vente'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextField, 'Quantité reçue *'),
      '3',
    );
    await tester.enterText(prix, '500');
    await tester.ensureVisible(find.text('VALIDER APPROVISIONNEMENT'));
    await tester.tap(find.text('VALIDER APPROVISIONNEMENT'));
    await tester.pumpAndSettle();
    expect(receptions, hasLength(1));
    expect(receptions.single['p_montant'], '500');
    expect(receptions.single['p_localisation_attendue'], 'CAMEROUN');
    expect(receptions.single['p_taux_attendu'], '600');
    expect(article.prixAchat, 500);
    expect(article.prixVente, 900);
  });

  testWidgets('rejects an invalid purchase price', (tester) async {
    receptions.clear();
    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Propriétaire',
          produitInitial: Produit('001', 'Article', 900, 2, 'Test', 400),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('International'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, 'Quantité reçue *'),
      '3',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Prix d’achat (USD)'),
      '-1',
    );
    await tester.ensureVisible(find.text('VALIDER APPROVISIONNEMENT'));
    await tester.tap(find.text('VALIDER APPROVISIONNEMENT'));
    await tester.pumpAndSettle();
    expect(find.text('Prix d’achat invalide.'), findsOneWidget);
    expect(receptions, isEmpty);
  });

  testWidgets('changing supplier clears the amount before entering USD', (
    tester,
  ) async {
    receptions.clear();
    final oldReceptions = Donnees.approvisionnements;
    Donnees.approvisionnements = [];
    addTearDown(() => Donnees.approvisionnements = oldReceptions);
    final article = Produit('001', 'Article', 900, 2, 'Test', 400);
    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Propriétaire',
          produitInitial: article,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byType(DropdownButtonFormField<String>));
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Prix d’achat (FCFA)'),
      '500',
    );
    await tester.tap(find.text('Local').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('International').last);
    await tester.pumpAndSettle();
    final prix = find.widgetWithText(TextField, 'Prix d’achat (USD)');
    expect(tester.widget<TextField>(prix).controller!.text, isEmpty);
    await tester.enterText(prix, '1,25');
    await tester.enterText(
      find.widgetWithText(TextField, 'Quantité reçue *'),
      '3',
    );
    await tester.ensureVisible(find.text('VALIDER APPROVISIONNEMENT'));
    await tester.tap(find.text('VALIDER APPROVISIONNEMENT'));
    await tester.pumpAndSettle();
    expect(receptions.single['p_montant'], '1.25');
    expect(receptions.single['p_localisation_attendue'], 'ETRANGER');
    expect(article.prixAchat, 750);
  });

  testWidgets('archives puis supprime définitivement une demande refusée', (
    tester,
  ) async {
    demandes.add({
      'id': 'demande-1',
      'reference': 'APP-TEST',
      'code': '001',
      'produit': 'Article refusé',
      'quantite': 2,
      'statut': 'REFUSEE',
      'demandeur': 'Employé',
      'created_at': '2026-01-01T10:00:00Z',
    });
    await tester.pumpWidget(
      const MaterialApp(home: ApprovisionnementPage(role: 'Propriétaire')),
    );
    await tester.pumpAndSettle();
    expect(find.text('001 · Article refusé'), findsOneWidget);
    await tester.tap(find.byTooltip('Actions de la demande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archiver'));
    await tester.pumpAndSettle();
    expect(actionsDemandes, ['archiver']);
    await tester.tap(find.text('Archives'));
    await tester.pumpAndSettle();
    expect(find.text('001 · Article refusé'), findsOneWidget);
    await tester.tap(find.byTooltip('Actions de la demande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer définitivement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(actionsDemandes, ['archiver', 'supprimer']);
    expect(find.text('Aucune demande archivée.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('prefills the supplier and price and keeps them editable', (
    tester,
  ) async {
    receptions.clear();
    associations.add({'code': '001', 'fournisseur_id': 'f2'});
    final oldProducts = Donnees.produits;
    final oldReceptions = Donnees.approvisionnements;
    addTearDown(() {
      Donnees.produits = oldProducts;
      Donnees.approvisionnements = oldReceptions;
    });
    final article = Produit(
      '001',
      'Article',
      900,
      2,
      'Test',
      750,
      localisationFournisseur: 'ETRANGER',
      prixAchatUsd: 1.25,
    );
    Donnees.produits = [article];
    Donnees.approvisionnements = [];

    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Propriétaire',
          produitInitial: article,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('International'), findsOneWidget);
    final prixUsd = find.widgetWithText(TextField, 'Prix d’achat (USD)');
    expect(tester.widget<TextField>(prixUsd).controller!.text, '1.25');
    expect(tester.widget<TextField>(prixUsd).enabled, isTrue);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'Quantité reçue *'))
          .controller!
          .text,
      isEmpty,
    );

    await tester.ensureVisible(find.text('Fournisseur'));
    await tester.tap(find.text('International'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Local').last);
    await tester.pumpAndSettle();
    final prixFcfa = find.widgetWithText(TextField, 'Prix d’achat (FCFA)');
    expect(tester.widget<TextField>(prixFcfa).controller!.text, isEmpty);
    await tester.enterText(prixFcfa, '500');
    await tester.enterText(
      find.widgetWithText(TextField, 'Quantité reçue *'),
      '3',
    );
    await tester.ensureVisible(find.text('VALIDER APPROVISIONNEMENT'));
    await tester.tap(find.text('VALIDER APPROVISIONNEMENT'));
    await tester.pumpAndSettle();
    expect(receptions.single['p_fournisseur_id'], 'f1');
    expect(receptions.single['p_montant'], '500');

    await tester.tap(find.text('Article'));
    await tester.pumpAndSettle();
    expect(find.text('Local'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.widgetWithText(TextField, 'Prix d’achat (FCFA)'),
          )
          .controller!
          .text,
      '500',
    );
  });

  testWidgets('leaves a missing foreign purchase price empty and editable', (
    tester,
  ) async {
    associations.add({'code': '002', 'fournisseur_id': 'f2'});
    final article = Produit(
      '002',
      'Article',
      900,
      2,
      'Test',
      400,
      localisationFournisseur: 'ETRANGER',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Propriétaire',
          produitInitial: article,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('International'), findsOneWidget);
    final prix = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Prix d’achat (USD)'),
    );
    expect(prix.controller!.text, isEmpty);
    expect(prix.enabled, isTrue);
  });

  testWidgets('prefills the supplier and price for a scanned article', (
    tester,
  ) async {
    associations.add({'code': '00123', 'fournisseur_id': 'f1'});
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [
      Produit(
        '00123',
        'Article scanné',
        900,
        2,
        'Test',
        400,
        localisationFournisseur: 'CAMEROUN',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: ApprovisionnementPage(role: 'Propriétaire')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Scanner un code-barres'));
    tester.state<NavigatorState>(find.byType(Navigator)).pop('00123');
    await tester.pumpAndSettle();
    expect(find.text('Local'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(
            find.widgetWithText(TextField, 'Prix d’achat (FCFA)'),
          )
          .controller!
          .text,
      '400',
    );
  });

  testWidgets('preselects the alert article for quantity entry', (
    tester,
  ) async {
    final article = Produit('00123', 'Article en rupture', 900, 0, 'Test', 400);

    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Gestionnaire',
          produitInitial: article,
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.text('Article en rupture'), findsOneWidget);
    expect(find.text('IMPRIMER L’ÉTIQUETTE'), findsOneWidget);
    expect(find.text('Code 00123'), findsNothing);
    final quantityField = tester.widget<TextField>(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Quantité reçue *',
      ),
    );
    expect(quantityField.focusNode?.hasFocus, isTrue);
  });

  for (final action in ['Fermer la saisie', 'CHANGER']) {
    testWidgets('approvisionnement $action ferme le dialogue imbriqué', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      final article = Produit('001', 'Article', 900, 2, 'Test', 400);
      Donnees.produits = [article];
      await tester.pumpWidget(
        MaterialApp(
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => ApprovisionnementPage(
                role: 'Gestionnaire',
                produitInitial: article,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      await tester.tap(
        action == 'CHANGER' ? find.text(action).first : find.byTooltip(action),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(ApprovisionnementPage), findsOneWidget);
      expect(find.text('Article'), findsOneWidget);
      await tester.tap(find.text('Article'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final largeur in [320.0, 1200.0]) {
    testWidgets('approvisionnement quantité et aperçu à $largeur px', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(largeur, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: ApprovisionnementPage(
            role: 'Gestionnaire',
            produitInitial: Produit('001', 'Article', 900, 2, 'Test', 400),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final champ = find.widgetWithText(TextField, 'Quantité reçue *');
      expect(
        find.byType(Dialog),
        largeur < 1000 ? findsOneWidget : findsNothing,
      );
      expect(champ, findsOneWidget);
      final diminuer = find.descendant(
        of: champ,
        matching: find.byTooltip('Diminuer la quantité'),
      );
      final augmenter = find.descendant(
        of: champ,
        matching: find.byTooltip('Augmenter la quantité'),
      );
      await tester.tap(diminuer);
      await tester.pump();
      expect(tester.widget<TextField>(champ).controller!.text, '0');
      await tester.enterText(champ, '4');
      await tester.pump();
      expect(find.text('Nouveau stock estimé : 6'), findsOneWidget);
      await tester.tap(augmenter);
      await tester.pump();
      expect(tester.widget<TextField>(champ).controller!.text, '5');
      expect(find.text('Nouveau stock estimé : 7'), findsOneWidget);
      await tester.tap(diminuer);
      await tester.pump();
      expect(find.text('Nouveau stock estimé : 6'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('la saisie reste unique après agrandissement de la fenêtre', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Gestionnaire',
          produitInitial: Produit('001', 'Article', 900, 2, 'Test', 400),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Quantité reçue *'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer la saisie'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(find.widgetWithText(TextField, 'Quantité reçue *'), findsOneWidget);
  });

  testWidgets('approvisionnement changer la date actualise le dialogue', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Gestionnaire',
          produitInitial: Produit('001', 'Article', 900, 2, 'Test', 400),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final ancienneDate = tester
        .widget<Text>(find.textContaining('Date :'))
        .data;
    await tester.ensureVisible(find.text('CHANGER').last);
    await tester.tap(find.text('CHANGER').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('15').last);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Date : 15/'), findsOneWidget);
    if (!ancienneDate!.contains('Date : 15/')) {
      expect(find.text(ancienneDate), findsNothing);
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('approvisionnement mobile soumet et ferme le bon dialogue', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Navigator(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => ApprovisionnementPage(
              role: 'Gestionnaire',
              produitInitial: Produit('001', 'Article', 900, 2, 'Test', 400),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Quantité reçue *'),
      '3',
    );
    await tester.tap(find.text('VALIDER APPROVISIONNEMENT'));
    await tester.pumpAndSettle();
    expect(demandesEnvoyees.single['p_quantite'], 3);
    expect(demandesEnvoyees.single['p_code'], '001');
    expect(find.byType(Dialog), findsNothing);
    expect(find.byType(ApprovisionnementPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows purchase prices in supplier currency only to the owner', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [
      Produit(
        '0428103101682',
        'Local',
        900,
        2,
        'Test',
        400,
        localisationFournisseur: 'CAMEROUN',
      ),
      Produit(
        '002',
        'Import',
        1800,
        2,
        'Test',
        750,
        localisationFournisseur: 'ETRANGER',
        prixAchatUsd: 1.25,
      ),
      Produit(
        '003',
        'Sans prix USD',
        2400,
        2,
        'Test',
        800,
        localisationFournisseur: 'ETRANGER',
      ),
    ];

    await tester.pumpWidget(
      const MaterialApp(home: ApprovisionnementPage(role: 'Propriétaire')),
    );
    await tester.pumpAndSettle();
    expect(find.text('PRIX D’ACHAT'), findsNWidgets(3));
    expect(find.text('400 FCFA'), findsOneWidget);
    expect(find.text('1.25 USD'), findsOneWidget);
    expect(find.text('Prix USD manquant'), findsOneWidget);
    expect(find.text('Code 0428103101682'), findsOneWidget);
    expect(find.text('Stock : 2'), findsNWidgets(3));
    expect(find.textContaining('Achat :'), findsNothing);
    expect(find.text('900 FCFA'), findsOneWidget);

    await tester.pumpWidget(
      const MaterialApp(home: ApprovisionnementPage(role: 'Gestionnaire')),
    );
    await tester.pumpAndSettle();
    expect(find.text('PRIX D’ACHAT'), findsNothing);
    expect(find.text('400 FCFA'), findsNothing);
    expect(find.text('Stock : 2'), findsNWidgets(3));
    expect(find.text('900 FCFA'), findsOneWidget);
  });

  testWidgets('shows the image for listed and scanned articles', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [
      Produit(
        '00123',
        'Article',
        900,
        2,
        'Test',
        400,
        imageUrl: 'https://example.com/article.png',
      ),
    ];

    await tester.pumpWidget(
      const MaterialApp(home: ApprovisionnementPage(role: 'Gestionnaire')),
    );
    expect(
      tester.widget<ArticleImage>(find.byType(ArticleImage)).chemin,
      'https://example.com/article.png',
    );
    await tester.tap(find.byTooltip('Scanner un code-barres'));
    tester.state<NavigatorState>(find.byType(Navigator)).pop('00123');
    await tester.pumpAndSettle();
    expect(find.text('Article'), findsWidgets);
    expect(find.text('IMPRIMER L’ÉTIQUETTE'), findsOneWidget);
    expect(
      find
          .byType(ArticleImage)
          .evaluate()
          .map((element) => (element.widget as ArticleImage).chemin)
          .every((chemin) => chemin == 'https://example.com/article.png'),
      isTrue,
    );
  });

  testWidgets('reports missing photo instead of printing an incomplete label', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Gestionnaire',
          produitInitial: Produit('001', 'Article', 900, 2, 'Test', 400),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('IMPRIMER L’ÉTIQUETTE'));
    await tester.pump();
    expect(find.textContaining('ne possède pas de photo'), findsOneWidget);
  });

  test('builds a photo label PDF', () async {
    final image = pw.MemoryImage(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGP4'
        'z8AAAAMBAQDJ/pLvAAAAAElFTkSuQmCC',
      ),
    );
    final document = creerEtiquetteApprovisionnement(
      Produit('00123', 'Article', 900, 2, 'Test', 400),
      image,
      await chargerPolicePdf(),
    );
    expect(document.document.pdfPageList.pages.length, 1);
    final format = document.document.pdfPageList.pages.single.pageFormat;
    expect(format.width, PdfPageFormat.a4.width);
    expect(format.height, PdfPageFormat.a4.height);
    expect((await document.save()).length, greaterThan(0));
    final customFormat = PdfPageFormat(
      20 * PdfPageFormat.mm,
      40 * PdfPageFormat.mm,
    );
    final custom = creerEtiquetteApprovisionnement(
      Produit('00123', 'Article', 900, 2, 'Test', 400),
      image,
      await chargerPolicePdf(),
      formatEtiquette: customFormat,
    );
    expect(
      custom.document.pdfPageList.pages.single.pageFormat.width,
      customFormat.width,
    );
    expect(
      custom.document.pdfPageList.pages.single.pageFormat.height,
      customFormat.height,
    );
    expect((await custom.save()).length, greaterThan(0));
  });
}
