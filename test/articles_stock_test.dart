import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:archive/archive.dart';
import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/articles_stock.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/cadre_liste_vide.dart';
import 'package:divina_shopping/export_articles_stock.dart';
import 'package:divina_shopping/galerie_articles.dart';
import 'package:divina_shopping/indicateurs_article.dart';
import 'package:divina_shopping/photo_commande.dart';
import 'package:divina_shopping/supabase_service.dart';
import 'package:divina_shopping/vendeuse.dart' show ScannerPage;
import 'package:divina_shopping/xlsx_export.dart';
import 'package:divina_shopping/xlsx_import.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _PartageTest extends SharePlatform {
  ShareParams? params;

  @override
  Future<ShareResult> share(ShareParams params) async {
    this.params = params;
    return ShareResult.unavailable;
  }
}

class _EnregistreurExcelTest extends FilePickerPlatform {
  String? nom;
  String? mime;
  Uint8List? octets;
  Uri? resultat = Uri.parse('content://downloads/articles-stock.xlsx');
  bool erreur = false;

  @override
  Future<Uri?> saveFile({
    required String fileName,
    required Uint8List bytes,
    required String mimeType,
    String? dialogTitle,
    String? initialDirectory,
    Function(FilePickerStatus)? onFileSaving,
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async {
    nom = fileName;
    mime = mimeType;
    octets = bytes;
    if (erreur) throw StateError('sauvegarde impossible');
    return resultat;
  }
}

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
  ImageSource? source;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    this.source = source;
    return photo;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var archivages = 0;
  var refuserArchivage = false;
  var erreurDemandesCodes = false;
  final infos = <Map<String, dynamic>>[];
  final archives = <Map<String, dynamic>>[];
  final actionsArchives = <String>[];
  final codesRegeneres = <String>[];
  final demandesCodes = <Map<String, dynamic>>[];
  final codesDemandes = <String>[];
  final demandesValidees = <String>[];
  final demandesRefusees = <String>[];
  Uri? requeteCatalogue;
  Uri? requeteStock;
  Uri? requetePromotions;
  setUp(() {
    archivages = 0;
    refuserArchivage = false;
    erreurDemandesCodes = false;
    infos.clear();
    archives.clear();
    actionsArchives.clear();
    codesRegeneres.clear();
    demandesCodes.clear();
    codesDemandes.clear();
    demandesValidees.clear();
    demandesRefusees.clear();
    requeteCatalogue = null;
    requeteStock = null;
    requetePromotions = null;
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
        if (request.url.path ==
            '/rest/v1/rpc/get_demandes_code_barres_articles') {
          if (erreurDemandesCodes) {
            return http.Response(
              jsonEncode({'message': 'Chargement indisponible'}),
              503,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode(demandesCodes),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/demander_nouveau_code_barres') {
          final code =
              (jsonDecode(request.body) as Map<String, dynamic>)['p_code']
                  as String;
          codesDemandes.add(code);
          demandesCodes.add({
            'demande_id': 'demande-test',
            'article_code': code,
            'demandeur_nom': 'Employé test',
          });
          return http.Response(
            jsonEncode('demande-test'),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/valider_demande_code_barres' ||
            request.url.path == '/rest/v1/rpc/refuser_demande_code_barres') {
          final id =
              (jsonDecode(request.body) as Map<String, dynamic>)['p_demande_id']
                  as String;
          final valide = request.url.path.contains('/valider_');
          (valide ? demandesValidees : demandesRefusees).add(id);
          demandesCodes.removeWhere((demande) => demande['demande_id'] == id);
          return http.Response(
            jsonEncode(valide ? '002' : null),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/regenerer_code_barres_article') {
          codesRegeneres.add(
            (jsonDecode(request.body) as Map<String, dynamic>)['p_code_actuel']
                as String,
          );
          return http.Response(
            jsonEncode('002'),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_articles_stock') {
          requeteStock = request.url;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            jsonEncode(body['p_archives'] == true ? archives : infos),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/restaurer_article' ||
            request.url.path ==
                '/rest/v1/rpc/supprimer_article_definitivement') {
          actionsArchives.add(request.url.path.split('/').last);
          return http.Response(
            'null',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_articles_localisation') {
          requeteCatalogue = request.url;
          final code = request.url.queryParameters['code'];
          return http.Response(
            jsonEncode(
              code == null
                  ? infos
                  : infos
                        .where((article) => 'eq.${article['code']}' == code)
                        .toList(),
            ),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/articles' &&
            request.url.queryParameters['select'] == 'id,code,nom,actif') {
          requetePromotions = request.url;
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/archiver_article') {
          archivages++;
          if (refuserArchivage) {
            return http.Response(
              jsonEncode({'message': 'Article lié à une commande en cours'}),
              400,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            'null',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        final response = switch (request.url.path) {
          '/rest/v1/articles' => [
            {
              'code': '001',
              'photos_articles': [
                {'count': 5},
              ],
            },
          ],
          '/rest/v1/rpc/get_photos_article' => [
            for (var i = 1; i <= 5; i++)
              {
                'chemin': 'https://example.invalid/$i.jpg',
                'principale': i == 1,
              },
          ],
          _ => throw StateError('Requête inattendue : ${request.url.path}'),
        };
        return http.Response(
          jsonEncode(response),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  test('exporte les champs choisis et intègre la photo principale', () async {
    final produit = Produit(
      '00123',
      'Article',
      900,
      4,
      'Divers',
      400,
      imageUrl: 'photo',
    );
    final fichier = await creerExcelArticlesStock(
      [produit],
      {
        ChampExportArticle.quantite,
        ChampExportArticle.nom,
        ChampExportArticle.code,
        ChampExportArticle.photo,
      },
      chargerPhoto: (_) async =>
          Uint8List.fromList(img.encodePng(img.Image(width: 2, height: 2))),
    );
    final fichiers = {
      for (final fichier in ZipDecoder().decodeBytes(fichier).files)
        fichier.name: fichier,
    };
    final feuille = utf8.decode(
      fichiers['xl/worksheets/sheet1.xml']!.content as List<int>,
    );
    final classeur = utf8.decode(
      fichiers['xl/workbook.xml']!.content as List<int>,
    );
    expect(feuille, contains('Photo principale'));
    final colonnes = [
      'Photo principale',
      'Code-barres',
      'Nom',
      'Quantité',
    ].map(feuille.indexOf).toList();
    expect(colonnes.every((position) => position >= 0), isTrue);
    expect(colonnes, orderedEquals([...colonnes]..sort()));
    expect(feuille, contains('00123'));
    expect(feuille, contains('<v>4</v>'));
    expect(feuille, contains('Article'));
    expect(feuille, isNot(contains('Prix de vente')));
    expect(fichiers, contains('xl/media/image1.png'));
    expect(classeur, contains('Articles &amp; stock'));
    final articleReimporte = lireProduitsExcel(
      fichier,
      devise: null,
      miseAJour: true,
    ).single;
    expect(articleReimporte.code, '00123');
    expect(articleReimporte.image, isNotNull);
    expect(articleReimporte.identifiantImage, isNull);
    expect(articleReimporte.champs, {'nom': 'Article', 'quantite': 4});
    expect(
      lireProduitsExcel(
        fichier,
        devise: null,
        miseAJour: true,
        lireImages: false,
      ).single.image,
      isNull,
    );

    await expectLater(
      creerExcelArticlesStock(
        [produit],
        {ChampExportArticle.photo},
        chargerPhoto: (_) async => Uint8List(0),
      ),
      throwsA(isA<StateError>()),
    );
  });

  test(
    'conserve l’identifiant de la photo de galerie dans le classeur',
    () async {
      const chemin = 'articles/galerie/photo_123.jpg';
      final fichier = await creerExcelArticlesStock(
        [Produit('001', 'Article', 900, 2, 'Divers', 400, imageUrl: chemin)],
        {ChampExportArticle.photo, ChampExportArticle.code},
        chargerPhoto: (_) async =>
            Uint8List.fromList(img.encodePng(img.Image(width: 2, height: 2))),
      );
      final produit = lireProduitsExcel(
        fichier,
        devise: null,
        miseAJour: true,
      ).single;
      expect(produit.identifiantImage, chemin);
    },
  );

  test('la miniature exportée conserve son empreinte après réimport', () async {
    final original = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 350, height: 300)),
    );
    final fichier = await creerExcelArticlesStock(
      [Produit('001', 'Article', 900, 2, 'Divers', 400, imageUrl: 'photo')],
      {ChampExportArticle.photo, ChampExportArticle.code},
      chargerPhoto: (_) async => original,
    );
    final image = lireProduitsExcel(
      fichier,
      devise: null,
      miseAJour: true,
    ).single.image!;
    final dessin = ZipDecoder()
        .decodeBytes(fichier)
        .files
        .singleWhere((entree) => entree.name == 'xl/drawings/drawing1.xml');
    expect(
      empreintesPhotoCatalogue(image).original,
      empreintesPhotoCatalogue(original).miniature,
    );
    expect(
      utf8.decode(dessin.content as List<int>),
      contains('sha256:${empreintesPhotoCatalogue(original).miniature}'),
    );
  });

  test(
    'ancre les photos exportées sur leur ligne pour les aperçus mobiles',
    () async {
      final fichier = await creerExcelArticlesStock(
        [
          Produit('001', 'Premier', 900, 2, 'Divers', 400, imageUrl: 'photo1'),
          Produit('002', 'Sans photo', 900, 2, 'Divers', 400),
          Produit('003', 'Dernier', 900, 2, 'Divers', 400, imageUrl: 'photo3'),
        ],
        {ChampExportArticle.photo, ChampExportArticle.code},
        chargerPhoto: (_) async =>
            Uint8List.fromList(img.encodePng(img.Image(width: 2, height: 2))),
      );
      final fichiers = {
        for (final entry in ZipDecoder().decodeBytes(fichier).files)
          entry.name: entry,
      };
      final dessin = utf8.decode(
        fichiers['xl/drawings/drawing1.xml']!.content as List<int>,
      );
      final ancres = RegExp(
        r'<xdr:oneCellAnchor>.*?</xdr:oneCellAnchor>',
        dotAll: true,
      ).allMatches(dessin).map((match) => match.group(0)!).toList();
      expect(ancres, hasLength(2));
      expect(ancres[0], contains('<xdr:row>1</xdr:row>'));
      expect(ancres[1], contains('<xdr:row>3</xdr:row>'));
      expect(ancres[0], contains('<xdr:colOff>63500</xdr:colOff>'));
      expect(ancres[0], contains('<xdr:rowOff>63500</xdr:rowOff>'));
      expect(ancres[0], contains('<xdr:ext cx="1016000" cy="635000"/>'));
      expect(ancres[0], isNot(contains('<a:xfrm>')));
      expect(dessin, isNot(contains('<xdr:twoCellAnchor')));

      final articles = lireProduitsExcel(
        fichier,
        devise: null,
        miseAJour: true,
      );
      expect(articles.map((article) => article.code), ['001', '002', '003']);
      expect(articles[0].image, isNotNull);
      expect(articles[1].image, isNull);
      expect(articles[2].image, isNotNull);
    },
  );

  test('réimporte les prix dans la devise de chaque fournisseur', () async {
    final fichier = await creerExcelArticlesStock(
      [
        Produit(
          '001',
          'Local',
          900,
          2,
          'Divers',
          400,
          localisationFournisseur: 'CAMEROUN',
        ),
        Produit(
          '002',
          'Import',
          1800,
          3,
          'Divers',
          750,
          localisationFournisseur: 'ETRANGER',
          prixAchatUsd: 1.25,
        ),
        Produit(
          '003',
          'Sans prix',
          1800,
          3,
          'Divers',
          750,
          localisationFournisseur: 'ETRANGER',
        ),
      ],
      {ChampExportArticle.code, ChampExportArticle.prixAchat},
    );
    final articles = lireProduitsExcel(fichier, devise: null, miseAJour: true);
    expect(articles[0].champs, {'prix_montant': '400', 'devise': 'FCFA'});
    expect(articles[1].champs, {'prix_montant': '1.25', 'devise': 'USD'});
    expect(articles[2].champs, isEmpty);
  });

  test('lit les lignes avec ou sans colonne code-barres', () {
    final sansColonne = creerClasseurExcel(
      headers: ['Nom', 'Quantité'],
      rows: [
        ['Chemise M', 3],
      ],
    );
    final sansCode = lireProduitsExcel(
      sansColonne,
      devise: null,
      miseAJour: true,
    ).single;
    expect(sansCode.code, isEmpty);
    expect(sansCode.champs, {'nom': 'Chemise M', 'quantite': 3});
    final colonneVide = creerClasseurExcel(
      headers: ['Nom', 'Code-barres'],
      rows: [
        ['Chemise L', ''],
      ],
    );
    expect(
      lireProduitsExcel(colonneVide, devise: null, miseAJour: true).single.code,
      isEmpty,
    );
  });

  testWidgets('exporte les articles filtrés avec les champs choisis', (
    tester,
  ) async {
    final anciennePlateforme = SharePlatform.instance;
    final partage = _PartageTest();
    SharePlatform.instance = partage;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      SharePlatform.instance = anciennePlateforme;
      Donnees.produits = anciensProduits;
    });
    Donnees.produits = [
      Produit('00123', 'Article choisi', 900, 4, 'Divers', 400),
      Produit('00456', 'Autre article', 800, 2, 'Divers', 200),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Rechercher un article ou un code-barres'),
      '00123',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Exporter les articles en Excel'));
    await tester.pumpAndSettle();
    expect(find.text('1 article(s) affiché(s).'), findsOneWidget);
    for (final libelle in [
      'Photo principale',
      'Code-barres',
      'Quantité',
      'Nom',
    ]) {
      expect(
        tester
            .widget<CheckboxListTile>(
              find.widgetWithText(CheckboxListTile, libelle),
            )
            .value,
        isTrue,
      );
    }
    expect(find.text('Prix d’achat'), findsOneWidget);
    await tester.tap(find.text('Photo principale'));
    await tester.tap(find.text('EXPORTER'));
    await tester.pumpAndSettle();
    expect(partage.params, isNull);
    await tester.tap(find.text('Partager'));
    await tester.pumpAndSettle();
    final bytes = await partage.params!.files!.single.readAsBytes();
    final fichiers = {
      for (final fichier in ZipDecoder().decodeBytes(bytes).files)
        fichier.name: fichier,
    };
    final feuille = utf8.decode(
      fichiers['xl/worksheets/sheet1.xml']!.content as List<int>,
    );
    expect(feuille, contains('00123'));
    expect(feuille, contains('Article choisi'));
    expect(feuille, isNot(contains('00456')));
    expect(feuille, isNot(contains('Photo principale')));
    expect(fichiers, isNot(contains('xl/media/image1.png')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('enregistre le classeur depuis le choix après export', (
    tester,
  ) async {
    final anciennePlateforme = FilePickerPlatform.instance;
    final enregistreur = _EnregistreurExcelTest();
    FilePickerPlatform.instance = enregistreur;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      FilePickerPlatform.instance = anciennePlateforme;
      Donnees.produits = anciensProduits;
    });
    Donnees.produits = [Produit('001', 'Article', 900, 2, 'Divers', 400)];
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Exporter les articles en Excel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EXPORTER'));
    await tester.pumpAndSettle();
    expect(find.text('Enregistrer'), findsOneWidget);
    expect(find.text('Partager'), findsOneWidget);
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(enregistreur.nom, 'articles-stock.xlsx');
    expect(
      enregistreur.mime,
      'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
    final fichiers = ZipDecoder().decodeBytes(enregistreur.octets!).files;
    expect(
      fichiers.any((fichier) => fichier.name == 'xl/worksheets/sheet1.xml'),
      isTrue,
    );
    expect(find.text('Fichier enregistré'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('annule le choix ou la sauvegarde et signale les erreurs', (
    tester,
  ) async {
    final anciennePlateforme = FilePickerPlatform.instance;
    final enregistreur = _EnregistreurExcelTest()..resultat = null;
    FilePickerPlatform.instance = enregistreur;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      FilePickerPlatform.instance = anciennePlateforme;
      Donnees.produits = anciensProduits;
    });
    Donnees.produits = [Produit('001', 'Article', 900, 2, 'Divers', 400)];
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    Future<void> ouvrirChoix() async {
      await tester.tap(find.byTooltip('Exporter les articles en Excel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('EXPORTER'));
      await tester.pumpAndSettle();
    }

    await ouvrirChoix();
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(enregistreur.octets, isNull);
    await ouvrirChoix();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(enregistreur.octets, isNotNull);
    expect(find.text('Fichier enregistré'), findsNothing);
    enregistreur.erreur = true;
    await ouvrirChoix();
    await tester.tap(find.text('Enregistrer'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Impossible d’exporter les articles'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('réserve import et export au propriétaire', (tester) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('001', 'Article', 900, 2, 'Divers', 400)];
    await tester.pumpWidget(
      MaterialApp(
        home: ArticlesStockPage(
          role: 'GESTIONNAIRE',
          onImportProducts: () async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Exporter les articles en Excel'), findsNothing);
    expect(find.byTooltip('IMPORTER EXCEL'), findsNothing);
    expect(find.text('IMPORTER EXCEL'), findsNothing);
  });

  testWidgets('propose le prix d’achat et impose le code-barres', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('001', 'Article', 900, 2, 'Divers', 400)];
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(
      find.byTooltip('Actualiser les prix avec le taux USD'),
      findsNothing,
    );
    await tester.tap(find.byTooltip('Exporter les articles en Excel'));
    await tester.pumpAndSettle();
    for (final libelle in ['Photo principale', 'Quantité']) {
      await tester.tap(find.text(libelle));
      await tester.pumpAndSettle();
    }
    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, 'Code-barres'),
          )
          .onChanged,
      isNull,
    );
    await tester.ensureVisible(find.text('Prix d’achat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Prix d’achat'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'EXPORTER'))
          .onPressed,
      isNotNull,
    );
  });

  test(
    'les catalogues demandent les articles du plus récent au plus ancien',
    () async {
      infos.addAll([
        {
          'code': 'B',
          'nom': 'Récent',
          'prix_vente': 1000,
          'quantite': 1,
          'prix_achat': 400,
          'created_at': '2026-12-15T10:00:00Z',
          'nombre_photos': 0,
        },
        {
          'code': 'A',
          'nom': 'Ancien',
          'prix_vente': 1000,
          'quantite': 1,
          'prix_achat': 400,
          'created_at': '2026-12-14T10:00:00Z',
          'nombre_photos': 0,
        },
      ]);

      final catalogue = await Supa.getArticles();
      final stock = await Supa.getArticlesStock(archives: false);
      await Supa.getArticlesPourPromotion();

      expect(catalogue.map((article) => article.code), ['B', 'A']);
      expect(stock.map((article) => article.produit.code), ['B', 'A']);
      for (final uri in [requeteCatalogue, requeteStock, requetePromotions]) {
        expect(uri, isNotNull);
        final ordre = uri!.queryParameters['order']!;
        expect(ordre, startsWith('created_at.desc'));
        expect(ordre, contains('code.asc'));
      }
    },
  );

  testWidgets('affiche et actualise l’alerte de stock sous cinq', (
    tester,
  ) async {
    Widget page(int stock, {List<String> alertes = const []}) => MaterialApp(
      home: Scaffold(
        body: AlertesArticle(stock: stock, autresAlertes: alertes),
      ),
    );

    await tester.pumpWidget(page(5));
    expect(find.text('1'), findsNothing);
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Aucune alerte'), findsOneWidget);
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    await tester.pumpWidget(page(4));
    expect(find.text('1'), findsOneWidget);
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Stock faible : 4 article(s)'), findsOneWidget);
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    await tester.pumpWidget(
      page(4, alertes: ['Demande de nouveau code-barres']),
    );
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Stock faible : 4 article(s)'), findsOneWidget);
    expect(find.text('Demande de nouveau code-barres'), findsOneWidget);
    await tester.tapAt(const Offset(700, 500));
    await tester.pumpAndSettle();

    await tester.pumpWidget(page(0));
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Rupture de stock'), findsOneWidget);
  });

  testWidgets('les alertes indiquent une erreur et permettent de réessayer', (
    tester,
  ) async {
    final controleur = ControleurAlertesArticles();
    addTearDown(controleur.dispose);
    erreurDemandesCodes = true;
    await controleur.actualiser();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlertesArticle(
            stock: 5,
            controleur: controleur,
            code: '001',
            role: 'LIVREUR',
          ),
        ),
      ),
    );
    expect(find.text('!'), findsOneWidget);
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Alertes indisponibles — réessayer'), findsOneWidget);
    expect(find.text('Demander un nouveau code-barres'), findsNothing);
    erreurDemandesCodes = false;
    await tester.tap(find.text('Alertes indisponibles — réessayer'));
    await tester.pumpAndSettle();
    expect(find.text('!'), findsNothing);
  });

  testWidgets('actualise le compteur après une nouvelle demande', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('001', 'Article', 900, 5, 'Divers', 400)];
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('1'), findsNothing);
    demandesCodes.add({
      'demande_id': 'nouvelle',
      'article_code': '001',
      'demandeur_nom': 'Collègue',
    });
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(
      find.text('Nouveau code-barres demandé par Collègue'),
      findsOneWidget,
    );
  });

  testWidgets('place les alertes en haut à droite de chaque article', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('001', 'Article faible', 900, 4, 'Divers', 400),
      Produit('002', 'Article disponible', 900, 5, 'Divers', 400),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    for (final code in ['001', '002']) {
      final carte = find.byKey(ValueKey('article-row-$code'));
      final alerte = find.descendant(
        of: carte,
        matching: find.byTooltip('Alertes de l’article'),
      );
      expect(alerte, findsOneWidget);
      expect(
        tester.getTopRight(alerte).dx,
        closeTo(tester.getTopRight(carte).dx, 8),
      );
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'le propriétaire demande un code, seul l’administrateur le régénère',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      Donnees.produits = [Produit('001', 'Article', 900, 2, 'Divers', 400)];
      demandesCodes.add({
        'demande_id': 'demande-autre',
        'article_code': '001',
        'demandeur_nom': 'Autre employé',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ArticlesStockPage(
            role: 'PROPRIETAIRE',
            onEditArticle: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final generer = find.byTooltip('Générer un nouveau code-barres');
      expect(generer, findsNothing);
      expect(find.text('2'), findsOneWidget);
      await tester.tap(find.byTooltip('Alertes de l’article'));
      await tester.pumpAndSettle();
      expect(
        find.text('Nouveau code-barres demandé par Autre employé'),
        findsOneWidget,
      );
      await tester.tap(find.text('Demander un nouveau code-barres'));
      await tester.pumpAndSettle();
      expect(codesDemandes, ['001']);
      expect(find.text('3'), findsOneWidget);

      await tester.pumpWidget(
        const MaterialApp(home: ArticlesStockPage(role: 'ADMINISTRATEUR')),
      );
      await tester.pumpAndSettle();
      expect(generer, findsOneWidget);
      await tester.ensureVisible(generer);
      await tester.pumpAndSettle();
      await tester.tap(generer);
      await tester.pumpAndSettle();
      await tester.tap(find.text('GÉNÉRER'));
      await tester.pumpAndSettle();
      expect(codesRegeneres, ['001']);
      expect(find.text('Code-barres : 002'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('administrateur refuse ou valide une demande depuis la carte', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('001', 'Article', 900, 5, 'Divers', 400)];
    demandesCodes.addAll([
      {'demande_id': 'refus', 'article_code': '001', 'demandeur_nom': 'A'},
      {'demande_id': 'accord', 'article_code': '001', 'demandeur_nom': 'B'},
    ]);
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'ADMINISTRATEUR')),
    );
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nouveau code-barres demandé par A'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('REFUSER'));
    await tester.pumpAndSettle();
    expect(demandesRefusees, ['refus']);
    expect(Donnees.produits.single.code, '001');
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nouveau code-barres demandé par B'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER'));
    await tester.pumpAndSettle();
    expect(demandesValidees, ['accord']);
    expect(Donnees.produits.single.code, '002');
    expect(find.text('Code-barres : 002'), findsOneWidget);
  });

  testWidgets('regroupe les filtres rapides dans Filtres sur téléphone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.produits = anciensProduits;
    });
    Donnees.produits = [
      Produit('001', 'Rupture', 900, 0, 'Divers', 400),
      Produit('002', 'Sans prix', 0, 2, 'Divers', 400),
      Produit('003', 'Rupture sans prix', 0, 0, 'Divers', 400),
    ];
    for (final produit in Donnees.produits) {
      infos.add({
        'code': produit.code,
        'nom': produit.nom,
        'prix_vente': produit.prixVente,
        'quantite': produit.stock,
        'categorie': produit.categorie,
        'prix_achat': produit.prixAchat,
        'prix_achat_usd': null,
        'fournisseur_id': null,
        'fournisseur_nom': null,
        'fournisseur_localisation': null,
        'created_at': '2026-12-01T10:00:00Z',
        'nombre_photos': 0,
      });
    }

    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNothing);

    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip), findsNWidgets(4));
    expect(find.text('Stock vide'), findsNothing);
    expect(find.text('Sans photo dans la galerie'), findsNothing);

    await tester.tap(find.text('En rupture'));
    await tester.pumpAndSettle();
    expect(find.text('Articles enregistrés : 2'), findsOneWidget);

    await tester.tap(find.text('Sans prix de vente (2)'));
    await tester.pumpAndSettle();
    expect(find.text('Articles enregistrés : 1'), findsOneWidget);
    expect(find.text('Rupture sans prix'), findsOneWidget);

    await tester.tap(find.text('Tous'));
    await tester.pumpAndSettle();
    expect(find.text('Articles enregistrés : 2'), findsOneWidget);
  });

  testWidgets('conserve les quatre puces rapides sur écran large', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.produits = anciensProduits;
    });
    Donnees.produits = [Produit('001', 'Article', 900, 2, 'Divers', 400)];

    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();

    expect(find.byType(ChoiceChip), findsNWidgets(4));
  });

  testWidgets('carte lisible sur écran étroit sans modifier les données', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.produits = anciensProduits;
    });
    Donnees.produits = [
      Produit(
        '04593819 95151',
        'Pajamas',
        19149,
        24,
        'Divers',
        0,
        fournisseur: 'Alibaba',
        localisationFournisseur: 'ETRANGER',
        prixAchatUsd: 10.55,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: ArticlesStockPage(
          role: 'PROPRIETAIRE',
          onEditArticle: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Pajamas'), findsOneWidget);
    expect(find.text('Code-barres : 04593819 95151'), findsOneWidget);
    expect(find.text('Fournisseur : Alibaba'), findsOneWidget);
    expect(find.text('Achat : 10.55 USD'), findsOneWidget);
    final prixAchat = tester.widget<Text>(find.text('Achat : 10.55 USD'));
    expect(prixAchat.style?.fontWeight, FontWeight.w700);
    final carte = find.byKey(const ValueKey('article-row-04593819 95151'));
    expect(
      find.descendant(of: carte, matching: find.byIcon(Icons.barcode_reader)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: carte,
        matching: find.byIcon(Icons.inventory_2_outlined),
      ),
      findsOneWidget,
    );
    expect(find.text('Stock : 24'), findsOneWidget);
    expect(find.text('19149 FCFA'), findsOneWidget);
    expect(find.byTooltip('Modifier l’article'), findsOneWidget);
    expect(find.byTooltip('Générer un nouveau code-barres'), findsNothing);
    expect(find.byTooltip('Supprimer l’article'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('carte mobile compacte avec nom et fournisseur longs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.produits = anciensProduits;
    });
    Donnees.produits = [
      Produit(
        '1234567891234',
        'Un article avec un nom suffisamment long pour occuper deux lignes',
        150000,
        2,
        'Divers',
        123456,
        fournisseur: 'Fournisseur avec un nom très long',
        localisationFournisseur: 'CAMEROUN',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    final carte = find.byKey(const ValueKey('article-row-1234567891234'));
    expect(tester.getSize(carte).height, 300);
    expect(find.text('Achat : 123456 FCFA'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('recherche par nom ou code et conserve les filtres', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('001', 'Robe bleue', 900, 0, 'Divers', 400),
      Produit('002', 'Robe rouge', 500, 2, 'Divers', 200),
    ];
    for (final produit in Donnees.produits) {
      infos.add({
        'code': produit.code,
        'nom': produit.nom,
        'prix_vente': produit.prixVente,
        'quantite': produit.stock,
        'categorie': produit.categorie,
        'prix_achat': produit.prixAchat,
        'nombre_photos': 0,
      });
    }
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    final recherche = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(recherche, 'ROBE bleue');
    await tester.pump();
    expect(find.text('Robe bleue'), findsOneWidget);
    expect(find.text('Robe rouge'), findsNothing);
    await tester.enterText(recherche, '002');
    await tester.pump();
    expect(find.text('Robe rouge'), findsOneWidget);
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Stock vide'));
    await tester.tap(find.text('Stock vide'));
    await tester.pumpAndSettle();
    expect(find.text('Robe rouge'), findsNothing);
    expect(
      find.text('Aucun article ne correspond à la recherche ou aux filtres.'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Scanner un article'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(ScannerPage))).pop('002');
    await tester.pumpAndSettle();
    expect(find.text('Robe rouge'), findsNothing);
    await tester.tap(find.byTooltip('Effacer la recherche'));
    await tester.pumpAndSettle();
    expect(find.text('Robe bleue'), findsOneWidget);
    expect(find.text('Robe rouge'), findsNothing);
  });

  testWidgets(
    'le scan recherche le code exact et conserve la recherche si annulé',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      Donnees.produits = [
        Produit('001', 'Premier', 900, 2, 'Divers', 400),
        Produit('0010', 'Second', 500, 2, 'Divers', 200),
      ];
      await tester.pumpWidget(
        const MaterialApp(home: ArticlesStockPage(role: 'GESTIONNAIRE')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Scanner un article'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(ScannerPage))).pop('001');
      await tester.pumpAndSettle();
      expect(find.text('Premier'), findsOneWidget);
      expect(find.text('Second'), findsNothing);
      await tester.tap(find.byTooltip('Scanner un article'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(ScannerPage))).pop();
      await tester.pumpAndSettle();
      expect(find.text('Premier'), findsOneWidget);
      expect(find.text('Second'), findsNothing);
      await tester.tap(find.byTooltip('Scanner un article'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(ScannerPage))).pop('inconnu');
      await tester.pumpAndSettle();
      expect(
        find.text('Article introuvable pour le code inconnu.'),
        findsOneWidget,
      );
      expect(find.text('Premier'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'la recherche photo filtre le code exact et conserve les filtres',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      final anciensProduits = Donnees.produits;
      final ancienSelecteur = ImagePickerPlatform.instance;
      final selecteur = _SelecteurPhotoTest();
      ImagePickerPlatform.instance = selecteur;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        Donnees.produits = anciensProduits;
        ImagePickerPlatform.instance = ancienSelecteur;
      });
      Donnees.produits = [
        Produit('001', 'Premier', 900, 2, 'Divers', 400),
        Produit('0010', 'Second', 500, 0, 'Divers', 200),
      ];
      for (final produit in Donnees.produits) {
        infos.add({
          'code': produit.code,
          'nom': produit.nom,
          'prix_vente': produit.prixVente,
          'quantite': produit.stock,
          'categorie': produit.categorie,
          'prix_achat': produit.prixAchat,
          'nombre_photos': 0,
        });
      }
      selecteur.photo = XFile.fromData(
        photoAvecCodeBarres(
          Uint8List.fromList(img.encodeJpg(img.Image(width: 720, height: 480))),
          '001',
        ),
        name: 'article.jpg',
      );
      await tester.pumpWidget(
        const MaterialApp(home: ArticlesStockPage(role: 'GESTIONNAIRE')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Rechercher par photo'));
      await tester.pumpAndSettle();
      expect(find.text('Prendre une photo'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.text('Choisir dans la galerie'));
        for (var i = 0; i < 120; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          await tester.pump();
          final champ = tester.widget<TextField>(
            find.widgetWithText(
              TextField,
              'Rechercher un article ou un code-barres',
            ),
          );
          if (champ.controller!.text == '001') break;
        }
      });
      await tester.pumpAndSettle();
      expect(selecteur.source, ImageSource.gallery);
      expect(find.text('Premier'), findsOneWidget);
      expect(find.text('Second'), findsNothing);

      selecteur.photo = null;
      await tester.tap(find.byTooltip('Rechercher par photo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Choisir dans la galerie'));
      await tester.pumpAndSettle();
      expect(find.text('Premier'), findsOneWidget);

      await tester.tap(find.text('Filtres'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Stock vide'));
      await tester.tap(find.text('Stock vide'));
      await tester.pumpAndSettle();
      expect(find.text('Premier'), findsNothing);
      expect(
        find.text('Aucun article ne correspond à la recherche ou aux filtres.'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Effacer la recherche'));
      await tester.pumpAndSettle();
      expect(find.text('Second'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'ouvre la galerie de gestion depuis la photo et affiche le nombre',
    (tester) async {
      final oldProducts = Donnees.produits;
      addTearDown(() => Donnees.produits = oldProducts);
      Donnees.produits = [Produit('001', 'Article', 900, 5, 'Divers', 400)];
      expect(await Supa.getNombresPhotosArticles(), {'001': 5});
      await tester.pumpWidget(
        const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();
      expect(find.text('5 photos'), findsOneWidget);
      final badge = find.ancestor(
        of: find.text('5 photos'),
        matching: find.byType(BackdropFilter),
      );
      expect(
        tester.widget<BackdropFilter>(badge).filter,
        ImageFilter.blur(sigmaX: 4, sigmaY: 4),
      );
      expect(
        find.descendant(
          of: badge,
          matching: find.byIcon(Icons.photo_library_outlined),
        ),
        findsOneWidget,
      );
      final fond = find.descendant(
        of: badge,
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is ColoredBox && widget.color == const Color(0xA6000000),
        ),
      );
      expect(fond, findsOneWidget);
      expect(
        tester.widget<Text>(find.text('5 photos')).style?.fontWeight,
        FontWeight.bold,
      );
      expect(find.byTooltip('Gérer les photos'), findsNothing);
      await tester.tap(find.byType(ArticleImage));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<GalerieArticlePage>(find.byType(GalerieArticlePage))
            .gestion,
        isTrue,
      );
      expect(find.text('1 / 5 · Pincez pour zoomer'), findsOneWidget);
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      expect(find.text('2 / 5 · Pincez pour zoomer'), findsOneWidget);
    },
  );

  testWidgets('counts registered articles and refreshes after creation', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [];
    await tester.pumpWidget(
      MaterialApp(
        home: ArticlesStockPage(
          role: 'PROPRIETAIRE',
          onCreateArticle: () async {
            Donnees.produits = [
              Produit('001', 'Article', 900, 12, 'Divers', 400),
              Produit('002', 'Autre', 500, 0, 'Divers', 200),
            ];
          },
        ),
      ),
    );
    expect(find.text('Articles enregistrés : 0'), findsOneWidget);
    expect(find.byType(CadreListeVide), findsOneWidget);
    expect(find.text('Aucun article en stock.'), findsOneWidget);
    await tester.tap(find.text('NOUVEL ARTICLE'));
    await tester.pumpAndSettle();
    expect(find.text('Articles enregistrés : 2'), findsOneWidget);
    expect(find.byType(CadreListeVide), findsNothing);
    expect(find.text('Autre'), findsOneWidget);
  });

  testWidgets('owner can edit a stock article and see updated prices', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    final article = Produit(
      '001',
      'Article',
      900,
      5,
      'Divers',
      400,
      localisationFournisseur: 'CAMEROUN',
    );
    Donnees.produits = [article];
    Produit? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: ArticlesStockPage(
          role: 'PROPRIETAIRE',
          onEditArticle: (produit) async {
            selected = produit;
            Donnees.produits[0] = Produit(
              '001',
              'Article modifié',
              1200,
              5,
              'Divers',
              600,
              prixAchatUsd: 2.5,
              localisationFournisseur: 'ETRANGER',
            );
          },
        ),
      ),
    );
    expect(find.textContaining('Achat : 400 FCFA'), findsOneWidget);
    expect(find.text('Stock : 5'), findsOneWidget);
    expect(find.text('900 FCFA'), findsOneWidget);
    await tester.tap(find.text('Article'));
    await tester.pumpAndSettle();
    expect(selected, same(article));
    expect(find.text('Article modifié'), findsOneWidget);
    expect(find.textContaining('Achat : 2.50 USD'), findsOneWidget);
    expect(find.text('1200 FCFA'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('manager cannot edit or see the purchase price', (tester) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('001', 'Article', 900, 5, 'Divers', 400)];
    var edited = false;
    await tester.pumpWidget(
      MaterialApp(
        home: ArticlesStockPage(
          role: 'GESTIONNAIRE',
          onEditArticle: (_) async => edited = true,
        ),
      ),
    );
    expect(find.text('Stock : 5'), findsOneWidget);
    expect(find.text('900 FCFA'), findsOneWidget);
    expect(find.textContaining('Achat :'), findsNothing);
    expect(find.byTooltip('Modifier l’article'), findsNothing);
    expect(find.byTooltip('Supprimer l’article'), findsNothing);
    await tester.tap(find.text('Article'));
    expect(edited, isFalse);
  });

  testWidgets('confirme avant archivage et actualise la liste', (tester) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('001', 'Article', 900, 0, 'Divers', 400)];
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Supprimer l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Supprimer l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(archivages, 0);
    expect(find.text('Article'), findsOneWidget);

    await tester.tap(find.byTooltip('Supprimer l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(archivages, 1);
    expect(find.text('Articles enregistrés : 0'), findsOneWidget);
    expect(find.text('Article archivé.'), findsOneWidget);
  });

  testWidgets('affiche l’erreur et conserve l’article si l’archivage échoue', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('001', 'Article', 900, 0, 'Divers', 400)];
    refuserArchivage = true;
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Supprimer l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Supprimer l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(find.text('Article'), findsOneWidget);
    expect(
      find.textContaining('Impossible de supprimer l’article'),
      findsOneWidget,
    );
  });

  testWidgets('combine fournisseur, prix USD, stock vide et absence de photo', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [
      Produit('001', 'Photo', 900, 0, 'Divers', 600),
      Produit('002', 'Sans photo', 900, 0, 'Divers', 1200),
      Produit('003', 'Stock', 900, 2, 'Divers', 1800),
      Produit('004', 'Local', 900, 0, 'Divers', 600),
    ];
    for (final produit in Donnees.produits) {
      infos.add({
        'code': produit.code,
        'nom': produit.nom,
        'prix_vente': produit.prixVente,
        'quantite': produit.stock,
        'categorie': produit.categorie,
        'prix_achat': produit.prixAchat,
        'prix_achat_usd': produit.prixAchat / 600,
        'fournisseur_id': produit.code == '004' ? 'f1' : 'f2',
        'fournisseur_nom': produit.code == '004' ? 'Local' : 'Étranger',
        'fournisseur_localisation': produit.code == '004'
            ? 'CAMEROUN'
            : 'ETRANGER',
        'created_at': '2026-12-01T10:00:00Z',
        'nombre_photos': produit.code == '001' ? 1 : 0,
      });
    }
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Étranger').last);
    await tester.pumpAndSettle();
    expect(find.text('Local'), findsNothing);
    await tester.ensureVisible(find.text('Stock vide'));
    await tester.tap(find.text('Stock vide'));
    await tester.pumpAndSettle();
    expect(find.text('Stock'), findsNothing);
    await tester.ensureVisible(find.text('Sans photo dans la galerie'));
    await tester.tap(find.text('Sans photo dans la galerie'));
    await tester.pumpAndSettle();
    expect(find.text('Photo'), findsNothing);
    expect(find.text('Sans photo'), findsOneWidget);
    final min = find.widgetWithText(TextFormField, 'Achat min (USD)');
    await tester.ensureVisible(min);
    await tester.enterText(min, '2,5');
    await tester.ensureVisible(find.text('APPLIQUER LES PRIX'));
    await tester.tap(find.text('APPLIQUER LES PRIX'));
    await tester.pumpAndSettle();
    expect(find.text('Sans photo'), findsNothing);
  });

  testWidgets('archive permet de restaurer ou supprimer après confirmation', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [];
    final article = {
      'code': '001',
      'nom': 'Archivé',
      'prix_vente': 900,
      'quantite': 0,
      'categorie': 'Divers',
      'prix_achat': 400,
      'prix_achat_usd': 1.0,
      'fournisseur_id': 'f1',
      'fournisseur_nom': 'Local',
      'fournisseur_localisation': 'CAMEROUN',
      'created_at': '2026-12-01T10:00:00Z',
      'nombre_photos': 0,
    };
    archives.add(article);
    infos.add(article);
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.tap(find.byTooltip('Archivage'));
    await tester.pumpAndSettle();
    expect(find.text('Archivé'), findsOneWidget);
    await tester.tap(find.byTooltip('Supprimer définitivement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(actionsArchives, isEmpty);
    await tester.tap(find.byTooltip('Réactiver l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RÉACTIVER'));
    await tester.pumpAndSettle();
    expect(actionsArchives, ['restaurer_article']);
    expect(Donnees.produits.single.nom, 'Archivé');
    expect(find.text('Aucun article archivé.'), findsOneWidget);
  });

  testWidgets('recherche les articles archivés par nom et code', (
    tester,
  ) async {
    archives.addAll([
      {
        'code': '001',
        'nom': 'Robe bleue',
        'prix_vente': 900,
        'quantite': 0,
        'categorie': 'Divers',
        'prix_achat': 400,
        'nombre_photos': 0,
      },
      {
        'code': '002',
        'nom': 'Robe rouge',
        'prix_vente': 900,
        'quantite': 0,
        'categorie': 'Divers',
        'prix_achat': 400,
        'nombre_photos': 0,
      },
    ]);
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesArchivesPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    final recherche = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(recherche, '002 ROUGE');
    await tester.pumpAndSettle();
    expect(find.text('Robe rouge'), findsOneWidget);
    expect(find.text('Robe bleue'), findsNothing);
    await tester.enterText(recherche, 'inconnu');
    await tester.pumpAndSettle();
    expect(find.text('Aucun article trouvé.'), findsOneWidget);
    await tester.enterText(recherche, '');
    await tester.pumpAndSettle();
    expect(find.text('Robe bleue'), findsOneWidget);
    expect(find.text('Robe rouge'), findsOneWidget);
  });

  testWidgets('suppression définitive retire uniquement de la vue archive', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [];
    archives.add({
      'code': '001',
      'nom': 'Archivé',
      'prix_vente': 900,
      'quantite': 0,
      'categorie': 'Divers',
      'prix_achat': 400,
      'nombre_photos': 0,
    });
    await tester.pumpWidget(
      const MaterialApp(home: ArticlesStockPage(role: 'PROPRIETAIRE')),
    );
    await tester.tap(find.byTooltip('Archivage'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Supprimer définitivement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER DÉFINITIVEMENT'));
    await tester.pumpAndSettle();
    expect(actionsArchives, ['supprimer_article_definitivement']);
    expect(find.text('Aucun article archivé.'), findsOneWidget);
  });
}
