import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory;

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/avatar_profil.dart';
import 'package:divina_shopping/approvisionnement.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/articles_stock.dart';
import 'package:divina_shopping/cadre_navigation.dart';
import 'package:divina_shopping/commandes_fournisseur.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/configuration_page.dart';
import 'package:divina_shopping/employes_page.dart';
import 'package:divina_shopping/fournisseurs.dart';
import 'package:divina_shopping/gestionnaire.dart';
import 'package:divina_shopping/groupes.dart';
import 'package:divina_shopping/heure_cameroun.dart';
import 'package:divina_shopping/indicateurs_article.dart';
import 'package:divina_shopping/liste_cinq_elements.dart';
import 'package:divina_shopping/livreur.dart';
import 'package:divina_shopping/notifications_employes.dart';
import 'package:divina_shopping/promotions.dart';
import 'package:divina_shopping/cadre_liste_vide.dart';
import 'package:divina_shopping/proprietaire.dart';
import 'package:divina_shopping/publicites.dart';
import 'package:divina_shopping/reconnaissance_photo.dart';
import 'package:divina_shopping/reimpression_etiquettes.dart';
import 'package:divina_shopping/retraits_livraison.dart';
import 'package:divina_shopping/simulation_objectif.dart';
import 'package:divina_shopping/statistiques.dart';
import 'package:divina_shopping/ventes_directes.dart';
import 'package:divina_shopping/ventes_jour.dart';
import 'package:divina_shopping/vendeuse.dart';
import 'package:divina_shopping/xlsx_export.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;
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

base class _FichierExcelTest extends PlatformFile {
  _FichierExcelTest(this.contenu);
  final Uint8List contenu;
  @override
  String get name => 'articles.xlsx';
  @override
  Uri get uri => Uri.parse('file:///articles.xlsx');
  @override
  XFile get xFile => XFile.fromData(contenu, name: name);
  @override
  int? lengthSync() => contenu.length;
  @override
  Future<int?> length() async => contenu.length;
  @override
  Future<Uint8List> readAsBytes() async => contenu;
  @override
  Stream<Uint8List> readAsByteStream() => Stream.value(contenu);
}

class _SelecteurExcelTest extends FilePickerPlatform {
  _SelecteurExcelTest(this.contenu);
  final Uint8List contenu;
  @override
  Future<PlatformFile?> pickFile({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    AndroidOptions androidOptions = const AndroidOptions(),
    DarwinOptions darwinOptions = const DarwinOptions(),
    WindowsOptions windowsOptions = const WindowsOptions(),
    LinuxOptions linuxOptions = const LinuxOptions(),
    WebOptions webOptions = const WebOptions(),
  }) async => _FichierExcelTest(contenu);
}

class _SelecteurPhotoTest extends ImagePickerPlatform {
  _SelecteurPhotoTest()
    : selection = [
        XFile.fromData(
          Uint8List.fromList(image.encodeJpg(image.Image(width: 4, height: 4))),
          path: 'photo.jpg',
        ),
      ];

  List<XFile> selection;

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => selection;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile.fromData(
    Uint8List.fromList(image.encodeJpg(image.Image(width: 4, height: 4))),
    name: 'photo.jpg',
  );
}

class _ReconnaissanceDoublonsTest extends ReconnaissancePhoto {
  var resultat = Completer<ResultatReconnaissancePhoto>();
  List<Produit> catalogue = [];
  int? limite;
  Uint8List? photo;

  @override
  Future<ResultatReconnaissancePhoto> rechercher(
    Uint8List photo,
    List<Produit> catalogue, {
    void Function(int, int)? progression,
    int? limite = 5,
  }) async {
    this.photo = photo;
    this.catalogue = catalogue;
    this.limite = limite;
    progression?.call(1, 2);
    return resultat.future;
  }
}

Future<void> _ouvrirArticlesDuProprietaire(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Open navigation menu'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Stock').last);
  await tester.pumpAndSettle();
  await tester.tap(find.text('Articles & stock').last);
  await tester.pumpAndSettle();
}

Future<void> _attendreTraitementPhoto(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(seconds: 1)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockStreamHandler(
          const EventChannel('dev.fluttercommunity.plus/connectivity_status'),
          MockStreamHandler.inline(
            onListen: (_, events) => events.success(<String>['wifi']),
          ),
        );
    TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => Directory.systemTemp.path,
        );
  });
  var invitations = 0;
  var invitationIndisponible = false;
  const lienTest =
      'https://example.invalid/auth/v1/verify?token=test&type=invite';
  var invitationManuelle = false;
  var roleInvitation = 'GESTIONNAIRE';
  var groupesIndisponibles = false;
  var affectations = 0;
  final modificationsGroupe = <Map<String, dynamic>>[];
  var echecModificationGroupe = false;
  Map<String, dynamic>? modificationArticle;
  Map<String, dynamic>? importParCode;
  var photoImportDejaPresente = false;
  var echecActualisationImport = false;
  final articlesActifs = <Map<String, dynamic>>[];
  final articlesArchives = <Map<String, dynamic>>[];
  final articlesCrees = <Map<String, dynamic>>[];
  final photosTeleversees = <String>[];
  final photosSupprimees = <String>[];
  final photosAjoutees = <String>[];
  var echecPhotoNumero = 0;
  Map<String, dynamic>? photoModifiee;
  var erreurArticles = false;
  final approvisionnementsAlertes = <Map<String, dynamic>>[];
  var indicateursGroupe = <String, Object>{
    'ventes': <Object>[],
    'depenses': <Object>[],
  };

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        Object? data;
        if (request.url.path.startsWith(
          '/storage/v1/object/avatars-profils/',
        )) {
          return http.Response.bytes(
            image.encodeJpg(image.Image(width: 4, height: 4)),
            200,
            request: request,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        if (request.method == 'POST' &&
            request.url.path.startsWith('/storage/v1/object/divina-images/')) {
          final chemin = request.url.path.substring(
            '/storage/v1/object/divina-images/'.length,
          );
          photosTeleversees.add(chemin);
          return http.Response(
            jsonEncode({'Key': 'divina-images/$chemin'}),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'GET' &&
            request.url.path ==
                '/storage/v1/object/divina-images/articles/galerie/origine.jpg') {
          return http.Response.bytes(
            image.encodePng(image.Image(width: 4, height: 4)),
            200,
            request: request,
            headers: {'content-type': 'image/png'},
          );
        }
        if (request.method == 'DELETE' &&
            request.url.path == '/storage/v1/object/divina-images') {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          photosSupprimees.addAll(List<String>.from(body['prefixes'] as List));
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (echecActualisationImport &&
            importParCode != null &&
            request.url.path == '/rest/v1/rpc/get_articles_localisation') {
          return http.Response(
            '{"message":"Actualisation indisponible"}',
            500,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        switch (request.url.path) {
          case '/rest/v1/rpc/dashboard_gestionnaire_groupe':
            data = indicateursGroupe;
          case '/rest/v1/rpc/get_taux_change_usd':
            data = 600;
          case '/rest/v1/rpc/importer_articles_par_code':
            importParCode = jsonDecode(request.body) as Map<String, dynamic>;
            final articles = importParCode!['p_articles'] as List;
            data = {
              'import_id': 'import-test',
              'crees': 0,
              'modifies': 1,
              'en_attente': 0,
              'photos_a_supprimer': [
                if (photoImportDejaPresente &&
                    articles.first['photo_chemin'] != null)
                  articles.first['photo_chemin'],
              ],
            };
          case '/rest/v1/photos_articles':
            data = [
              if (photoImportDejaPresente)
                {'chemin': 'articles/galerie/origine.jpg'},
            ];
          case '/rest/v1/import_articles_lignes':
            data = [
              if (importParCode != null)
                {
                  'id': 'ligne-test',
                  'import_id': 'import-test',
                  'numero': 1,
                  'donnees': (importParCode!['p_articles'] as List).first,
                  'raison': 'AUCUNE',
                  'statut': 'MIS_A_JOUR',
                  'code_resultat': '00123',
                  'imports_articles': {'created_at': '2026-12-24T09:00:00Z'},
                },
            ];
          case '/rest/v1/rpc/get_articles_stock':
            if (erreurArticles) {
              return http.Response(
                jsonEncode({'message': 'Catalogue indisponible'}),
                500,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            data = body['p_archives'] == true
                ? articlesArchives
                : articlesActifs;
          case '/rest/v1/rpc/creer_article_devise':
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            articlesCrees.add(body);
            data = {
              'code': body['p_code'],
              'nom': body['p_description'],
              'prix_vente': 900,
              'quantite': 0,
              'categorie': 'Divers',
              'prix_achat': 400,
            };
          case '/rest/v1/rpc/modifier_article':
            photoModifiee = jsonDecode(request.body) as Map<String, dynamic>;
            data = {
              'code': photoModifiee!['p_code'],
              'nom': photoModifiee!['p_nom'],
              'prix_vente': photoModifiee!['p_prix_vente'],
              'quantite': 0,
              'categorie': 'Divers',
              'prix_achat': photoModifiee!['p_prix_achat'],
              'image_url': photoModifiee!['p_image_url'],
            };
          case '/rest/v1/rpc/gerer_photo_article':
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            if (echecPhotoNumero == photosAjoutees.length + 1) {
              return http.Response(
                jsonEncode({'message': 'Ajout photo refusé'}),
                500,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            photosAjoutees.add(body['p_chemin'] as String);
            data = photosAjoutees.first;
          case '/rest/v1/fournisseurs':
            data = [
              {'id': 'f1', 'nom': 'Local', 'localisation': 'CAMEROUN'},
              {'id': 'f2', 'nom': 'International', 'localisation': 'ETRANGER'},
            ];
          case '/rest/v1/rpc/fournisseurs_articles_simulation_devise':
            data = [
              {'code': '001', 'fournisseur_id': 'f1'},
            ];
          case '/rest/v1/rpc/demander_approvisionnement':
            approvisionnementsAlertes.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            data = {'reference': 'DEM-1'};
          case '/rest/v1/rpc/enregistrer_approvisionnement_devise':
            approvisionnementsAlertes.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            data = {
              'quantite': 5,
              'prix_achat': 400,
              'prix_vente': 900,
              'fournisseur_localisation': 'CAMEROUN',
            };
          case '/rest/v1/rpc/modifier_article_fournisseur':
            modificationArticle =
                jsonDecode(request.body) as Map<String, dynamic>;
            data = {
              'code': '001',
              'nom': 'Article',
              'quantite': 10,
              'categorie': 'Divers',
              'prix_achat': 1500,
              'prix_achat_usd': 2.5,
              'prix_vente': 900,
              'fournisseur_nom': 'International',
              'fournisseur_localisation': 'ETRANGER',
            };
        }
        if (data != null) {
          return http.Response(
            jsonEncode(data),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/articles') {
          return http.Response(
            jsonEncode([
              {
                'code': '001',
                'photos_articles': [
                  {'count': 5},
                ],
              },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if ((invitationManuelle || invitationIndisponible) &&
            request.url.path == '/rest/v1/groupes') {
          if (groupesIndisponibles) {
            return http.Response(
              '{"message":"Groupes indisponibles"}',
              403,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            '[{"id":"groupe-a","label":"A","description":""}]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (invitationManuelle &&
            request.url.path == '/rest/v1/rpc/definir_groupe_employe') {
          expect(jsonDecode(request.body), {
            'p_employe_id': 'nouveau',
            'p_groupe_id': 'groupe-a',
          });
          affectations++;
          return http.Response(
            affectations == 1 ? '{"message":"Groupe indisponible"}' : 'null',
            affectations == 1 ? 400 : 200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/modifier_employe_et_groupe') {
          modificationsGroupe.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          return http.Response(
            echecModificationGroupe
                ? '{"message":"Modification indisponible"}'
                : 'null',
            echecModificationGroupe ? 400 : 200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/functions/v1/create-employee') {
          invitations++;
          final saisie = jsonDecode(request.body) as Map<String, dynamic>;
          expect(saisie['invitation_mode'], 'manual');
          if (invitationManuelle) {
            expect(saisie['role'], roleInvitation);
            expect(saisie['groupe_id'], 'groupe-a');
            return http.Response(
              jsonEncode({
                'employee': {...saisie, 'id': 'nouveau', 'actif': true},
                'action_link': lienTest,
              }),
              201,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          if (invitationIndisponible && invitations == 1) {
            return http.Response(
              jsonEncode({
                'employee': {
                  ...saisie,
                  'id': 'nouveau-sans-auth',
                  'actif': true,
                },
                'invitation_error':
                    'Employé créé sans authentification. Invitation temporairement indisponible.',
              }),
              201,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          if (invitationIndisponible) {
            return http.Response(
              jsonEncode({
                'employee': {
                  ...saisie,
                  'id': 'nouveau-sans-auth',
                  'actif': true,
                },
                'action_link': lienTest,
              }),
              201,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            jsonEncode({
              'error':
                  'A user with this email address has already been registered',
            }),
            400,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          '[]',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  for (final (role, page) in <(String, Widget)>[
    ('propriétaire', const ProprietairePage()),
    ('gestionnaire', const GestionnairePage()),
    ('vendeur', const VendeusePage()),
    ('livreur', const LivreurPage()),
    ('articles', const ArticlesStockPage(role: 'PROPRIETAIRE')),
    ('articles archivés', const ArticlesArchivesPage(role: 'PROPRIETAIRE')),
    ('approvisionnement', const ApprovisionnementPage(role: 'PROPRIETAIRE')),
    ('bons fournisseurs', const CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    ('nouveau bon fournisseur', const NouveauBonCommandePage()),
    ('commandes de vente', const CommandesVentePage(role: 'PROPRIETAIRE')),
    ('nouvelle vente', const NouvelleCommandeVentePage(role: 'PROPRIETAIRE')),
    ('catalogues de vente', const BrouillonsVentePage(role: 'PROPRIETAIRE')),
    ('configuration', const ConfigurationPage(administrateur: false)),
    ('groupes', const GroupesPage()),
    (
      'utilisateurs',
      PageEmployes(
        administrateur: true,
        employes: () => [],
        libellesGroupes: () => {},
        onNouveau: () async {},
        onModifier: (_) async {},
        onAction: (_, __) async {},
      ),
    ),
    ('fournisseurs', const FournisseursPage(role: 'PROPRIETAIRE')),
    ('notifications', const NotificationsEmployePage(role: 'PROPRIETAIRE')),
    ('promotions', const PromotionsPage(role: 'PROPRIETAIRE')),
    ('publicités', const PublicitesPage()),
    ('éditeur de publicité', const PubliciteEditeurPage()),
    ('réimpressions', const ReimpressionEtiquettesPage(role: 'PROPRIETAIRE')),
    ('retraits', const RetraitsLivraisonPage()),
    ('simulation', const SimulationObjectifPage()),
    ('statistiques', const StatistiquesPage()),
    ('ventes directes', const VentesDirectesPage()),
    ('ventes du jour', const VentesJourPage(role: 'PROPRIETAIRE')),
    ('dépenses du jour', const DepensesJourPage(role: 'PROPRIETAIRE')),
  ]) {
    testWidgets('cadre responsive du menu $role', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1800, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(builder: cadreApplication, home: page),
      );
      await tester.pumpAndSettle();
      if ([
        'propriétaire',
        'gestionnaire',
        'vendeur',
        'livreur',
      ].contains(role)) {
        expect(find.byType(AvatarProfil), findsOneWidget);
        expect(find.byTooltip('Déconnexion'), findsOneWidget);
      }
      final scaffold = find.byType(Scaffold).first;
      expect(tester.getSize(scaffold).width, 1800);
      expect(tester.getTopLeft(scaffold).dx, 0);
      final body = tester.widget<Scaffold>(scaffold).body;
      expect(tester.getSize(find.byWidget(body!)).width, 1800);
      expect(tester.takeException(), isNull);

      tester.view.physicalSize = const Size(375, 812);
      await tester.pumpAndSettle();
      expect(tester.getSize(scaffold).width, 375);
      expect(tester.getTopLeft(scaffold).dx, 0);
      expect(
        tester
            .getSize(find.byWidget(tester.widget<Scaffold>(scaffold).body!))
            .width,
        375,
      );

      expect(tester.takeException(), isNull);
    });
  }

  for (final role in ['PROPRIETAIRE', 'GESTIONNAIRE']) {
    for (final integre in [true, false]) {
      testWidgets(
        'menu tableau de bord revient en haut pour $role, cadre $integre',
        (tester) async {
          tester.view.physicalSize = const Size(375, 700);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final Widget page = integre
              ? pagePourRole(role)
              : role == 'PROPRIETAIRE'
              ? const ProprietairePage()
              : const GestionnairePage();
          await tester.pumpWidget(MaterialApp(home: page));
          await tester.pumpAndSettle();

          final tableau = find.byType(
            role == 'PROPRIETAIRE' ? ProprietairePage : GestionnairePage,
          );
          final defilement = find
              .descendant(
                of: tableau,
                matching: find.byType(SingleChildScrollView),
              )
              .first;
          await tester.drag(defilement, const Offset(0, -500));
          await tester.pumpAndSettle();
          final position = tester
              .state<ScrollableState>(
                find
                    .descendant(
                      of: defilement,
                      matching: find.byType(Scrollable),
                    )
                    .first,
              )
              .position;
          expect(position.pixels, greaterThan(0));

          final menu = integre
              ? find.byTooltip(
                  role == 'PROPRIETAIRE'
                      ? 'Menu propriétaire'
                      : 'Menu gestionnaire',
                )
              : role == 'PROPRIETAIRE'
              ? find.byTooltip('Open navigation menu')
              : find.byTooltip('Menu Gestionnaire');
          await tester.tap(menu);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Tableau de bord').last);
          await tester.pumpAndSettle();

          expect(position.pixels, 0);
          if (integre) {
            await tester.drag(defilement, const Offset(0, -500));
            await tester.pumpAndSettle();
            await tester.tap(menu);
            await tester.pumpAndSettle();
            await tester.tap(find.text('Dépenses').last);
            await tester.pumpAndSettle();
            expect(find.byType(DepensesJourPage), findsOneWidget);

            await tester.tap(menu);
            await tester.pumpAndSettle();
            await tester.tap(find.text('Tableau de bord').last);
            await tester.pumpAndSettle();
            final nouveauDefilement = find
                .descendant(
                  of: tableau,
                  matching: find.byType(SingleChildScrollView),
                )
                .first;
            final nouvellePosition = tester
                .state<ScrollableState>(
                  find
                      .descendant(
                        of: nouveauDefilement,
                        matching: find.byType(Scrollable),
                      )
                      .first,
                )
                .position;
            expect(nouvellePosition.pixels, 0);

            await tester.drag(nouveauDefilement, const Offset(0, -500));
            await tester.pumpAndSettle();
            expect(nouvellePosition.pixels, greaterThan(0));
            await tester.tap(menu);
            await tester.pumpAndSettle();
            await tester.tap(find.text('Tableau de bord').last);
            await tester.pumpAndSettle();
            final positionCourante = tester
                .state<ScrollableState>(
                  find
                      .descendant(
                        of: find
                            .descendant(
                              of: tableau,
                              matching: find.byType(SingleChildScrollView),
                            )
                            .first,
                        matching: find.byType(Scrollable),
                      )
                      .first,
                )
                .position;
            expect(positionCourante.pixels, 0);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('menu permanent et retour aux pages pour $role', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(home: pagePourRole(role)));
      await tester.pumpAndSettle();

      expect(find.byType(CadreNavigation), findsOneWidget);
      expect(
        tester.widget<Scaffold>(find.byType(Scaffold).first).drawer,
        isNotNull,
      );
      final menu = find.byTooltip(
        role == 'PROPRIETAIRE' ? 'Menu propriétaire' : 'Menu gestionnaire',
      );
      expect(menu, findsOneWidget);
      await tester.tap(menu);
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byType(Drawer).last,
          matching: find.text('Statistiques'),
        ),
        role == 'PROPRIETAIRE' ? findsOneWidget : findsNothing,
      );
      await tester.tap(find.text('Dépenses').last);
      await tester.pumpAndSettle();
      expect(find.byType(DepensesJourPage), findsOneWidget);
      expect(menu, findsOneWidget);

      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(DepensesJourPage), findsOneWidget);
      expect(
        tester.state<ScaffoldState>(find.byType(Scaffold).first).isDrawerOpen,
        isFalse,
      );
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Promotions').last);
      await tester.pumpAndSettle();
      expect(find.byType(PromotionsPage), findsOneWidget);
      expect(menu, findsOneWidget);

      await tester.tap(find.byTooltip('Back').last);
      await tester.pumpAndSettle();
      expect(find.byType(DepensesJourPage), findsOneWidget);

      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tableau de bord').last);
      await tester.pumpAndSettle();
      expect(
        find.byType(
          role == 'PROPRIETAIRE' ? ProprietairePage : GestionnairePage,
        ),
        findsOneWidget,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(DepensesJourPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('menu permanent conserve la saisie sur mobile pour $role', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(home: pagePourRole(role)));
      await tester.pumpAndSettle();
      final menu = find.byTooltip(
        role == 'PROPRIETAIRE' ? 'Menu propriétaire' : 'Menu gestionnaire',
      );
      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vente').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Vendre').last);
      await tester.pumpAndSettle();
      final recherche = find.widgetWithText(
        TextField,
        'Rechercher : 001, Dentelle...',
      );
      await tester.enterText(recherche, 'Saisie conservée');
      await tester.pumpAndSettle();

      await tester.tap(menu);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dépenses').last);
      await tester.pumpAndSettle();
      expect(find.byType(DepensesJourPage), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Saisie conservée'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (role, parent, entree, type) in <(String, String?, String, Type)>[
    ('PROPRIETAIRE', 'Vente', 'Commandes de vente', CommandesVentePage),
    (
      'PROPRIETAIRE',
      'Achat',
      'Commandes fournisseurs',
      CommandesFournisseurPage,
    ),
    ('PROPRIETAIRE', 'Achat', 'Fournisseurs', FournisseursPage),
    ('PROPRIETAIRE', 'Stock', 'Articles & stock', ArticlesStockPage),
    ('PROPRIETAIRE', 'Stock', 'Approvisionner le stock', ApprovisionnementPage),
    ('PROPRIETAIRE', null, 'Réimprimer étiquette', ReimpressionEtiquettesPage),
    ('PROPRIETAIRE', null, 'Historique des livraisons', LivreurPage),
    ('PROPRIETAIRE', null, "Simulation d'objectif", SimulationObjectifPage),
    ('PROPRIETAIRE', null, 'Statistiques', StatistiquesPage),
    ('PROPRIETAIRE', null, 'Publicité', PublicitesPage),
    ('GESTIONNAIRE', 'Vente', 'Livraisons à effectuer', CommandesVentePage),
    ('GESTIONNAIRE', 'Achat', 'Commandes en attente', CommandesFournisseurPage),
    ('GESTIONNAIRE', 'Stock', 'Articles & stock', ArticlesStockPage),
    ('GESTIONNAIRE', 'Stock', 'Approvisionner le stock', ApprovisionnementPage),
    ('GESTIONNAIRE', null, 'Réimprimer étiquette', ReimpressionEtiquettesPage),
    ('GESTIONNAIRE', null, 'Publicité', PublicitesPage),
  ]) {
    testWidgets('menu permanent $role ouvre $entree sur mobile', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(320, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(home: pagePourRole(role)));
      await tester.pumpAndSettle();
      final menu = find.byTooltip(
        role == 'PROPRIETAIRE' ? 'Menu propriétaire' : 'Menu gestionnaire',
      );
      await tester.tap(menu);
      await tester.pumpAndSettle();
      final tiroir = find.byType(Drawer).last;
      final premier = find.descendant(
        of: tiroir,
        matching: find.text(parent ?? entree, skipOffstage: false),
      );
      await tester.scrollUntilVisible(
        premier,
        150,
        scrollable: find
            .descendant(of: tiroir, matching: find.byType(Scrollable))
            .first,
      );
      await tester.pumpAndSettle();
      await tester.tap(premier);
      await tester.pumpAndSettle();
      if (parent != null) {
        await tester.tap(find.text(entree).last);
        await tester.pumpAndSettle();
      }
      expect(find.byType(type), findsOneWidget);
      expect(menu, findsOneWidget);
      final exception = tester.takeException();
      expect(exception, isNull);
    });
  }

  testWidgets('le menu permanent ne modifie pas le profil vendeur', (
    tester,
  ) async {
    await tester.pumpWidget(MaterialApp(home: pagePourRole('VENDEUR')));
    await tester.pumpAndSettle();
    expect(find.byType(CadreNavigation), findsNothing);
    expect(find.byTooltip('Menu propriétaire'), findsNothing);
    expect(find.byTooltip('Menu gestionnaire'), findsNothing);
    expect(find.byType(VendeusePage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la configuration reste accessible depuis le menu permanent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: pagePourRole('PROPRIETAIRE')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Menu propriétaire'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Paramètres').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Configuration').last);
    await tester.pumpAndSettle();
    expect(find.byType(ConfigurationPage), findsOneWidget);
    expect(find.byTooltip('Menu propriétaire'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final proprietaire in [true, false]) {
    testWidgets(
      'le menu ${proprietaire ? 'propriétaire' : 'gestionnaire'} ouvre Mes catalogues',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            home: proprietaire
                ? const ProprietairePage()
                : const GestionnairePage(),
          ),
        );
        await tester.pumpAndSettle();
        tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
        await tester.pumpAndSettle();
        await tester.tap(find.text('Vente'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Mes catalogues'));
        await tester.pumpAndSettle();
        expect(find.text('CATALOGUES DE VENTE'), findsOneWidget);
      },
      skip: !const bool.fromEnvironment('BROUILLONS_VENTE'),
    );
    testWidgets(
      'le menu ${proprietaire ? 'propriétaire' : 'gestionnaire'} ouvre une seule entrée Publicité',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(
          MaterialApp(
            home: proprietaire
                ? const ProprietairePage()
                : const GestionnairePage(),
          ),
        );
        await tester.pumpAndSettle();
        tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
        await tester.pumpAndSettle();
        expect(find.text('Publicité'), findsOneWidget);
        await tester.tap(find.text('Publicité'));
        await tester.pumpAndSettle();
        expect(find.byType(PublicitesPage), findsOneWidget);
      },
    );
  }

  testWidgets('affiche un cadre pour chaque section vide', (tester) async {
    final anciensProduits = Donnees.produits;
    final anciennesVentes = Donnees.ventesJour;
    final anciennesDepenses = Donnees.depenses;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      Donnees.ventesJour = anciennesVentes;
      Donnees.depenses = anciennesDepenses;
    });
    Donnees.produits = [];
    Donnees.ventesJour = [];
    Donnees.depenses = [];

    await tester.pumpWidget(const MaterialApp(home: GestionnairePage()));
    await tester.pumpAndSettle();
    for (final message in ['Aucune vente', 'Aucune alerte']) {
      final texte = find.text(message);
      expect(texte, findsOneWidget);
      expect(
        find.ancestor(
          of: texte,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration! as BoxDecoration).color == Colors.white,
          ),
        ),
        findsWidgets,
      );
    }
  });

  testWidgets('dépenses du tableau de bord limitées au jour camerounais', (
    tester,
  ) async {
    final anciennesDepenses = Donnees.depenses;
    final anciennesVentes = Donnees.ventesJour;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      Donnees.depenses = anciennesDepenses;
      Donnees.ventesJour = anciennesVentes;
      Donnees.produits = anciensProduits;
    });
    final debut = debutJourCameroun(DateTime.now());
    Donnees.ventesJour = [];
    Donnees.produits = [];
    Donnees.depenses = [
      {
        'libelle': 'Dépense hier',
        'montant': 100,
        'created_at': debut
            .subtract(const Duration(seconds: 1))
            .toIso8601String(),
      },
      {
        'libelle': 'Dépense aujourd’hui',
        'montant': 200,
        'created_at': debut.toIso8601String(),
      },
      {
        'libelle': 'Dépense demain',
        'montant': 300,
        'created_at': debut.add(const Duration(days: 1)).toIso8601String(),
      },
      {
        'libelle': 'Date comptable hier',
        'montant': 400,
        'date_depense': heureCameroun(
          debut.subtract(const Duration(seconds: 1)),
        ).toIso8601String().substring(0, 10),
        'created_at': debut.toIso8601String(),
      },
    ];

    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    expect(find.text('Dépense aujourd’hui'), findsOneWidget);
    expect(find.text('Dépense hier'), findsNothing);
    expect(find.text('Dépense demain'), findsNothing);
    expect(find.text('Date comptable hier'), findsNothing);
    expect(find.text('200 FCFA'), findsWidgets);

    Donnees.depenses = [Donnees.depenses.first];
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text('Dépense aujourd’hui'), findsNothing);
    expect(find.text('Dépense hier'), findsNothing);
    expect(find.text('Aucune dépense enregistrée aujourd’hui'), findsOneWidget);
  });

  testWidgets('dashboard propriétaire modernisé sans bouton flottant', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    final anciennesDepenses = Donnees.depenses;
    final anciennesVentes = Donnees.ventesJour;
    final anciensProduits = Donnees.produits;
    final anciensEmployes = GestionEmployes.liste;
    Donnees.depenses = [];
    Donnees.ventesJour = [];
    Donnees.produits = [];
    GestionEmployes.liste = [];
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.depenses = anciennesDepenses;
      Donnees.ventesJour = anciennesVentes;
      Donnees.produits = anciensProduits;
      GestionEmployes.liste = anciensEmployes;
    });

    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();

    for (final section in [
      'Actions rapides',
      'Analyse & Objectifs',
      'AUJOURD’HUI',
      'Ventes Jour',
      'Dépenses Jour',
      'Profit Jour',
      'Marge',
      'BÉNÉFICE NET DU JOUR',
      'CHIFFRE D’AFFAIRES DU MOIS',
      'Dépenses du jour',
      'Ventes par vendeur',
      'Alertes Stock',
    ]) {
      expect(find.text(section), findsOneWidget);
    }
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dashboard gestionnaire adapté aux droits et au mobile', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    final anciennesDepenses = Donnees.depenses;
    final anciennesVentes = Donnees.ventesJour;
    final anciensProduits = Donnees.produits;
    Donnees.depenses = [];
    Donnees.ventesJour = [];
    Donnees.produits = [];
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.depenses = anciennesDepenses;
      Donnees.ventesJour = anciennesVentes;
      Donnees.produits = anciensProduits;
    });

    await tester.pumpWidget(const MaterialApp(home: GestionnairePage()));
    await tester.pumpAndSettle();

    for (final section in [
      'AUJOURD’HUI',
      'Ventes Jour',
      'Dépenses Jour',
      'Articles en stock',
      'Alertes stock',
      'Actions rapides',
      'Créer une commande',
      'Ventes par vendeur',
      'Alertes rupture',
    ]) {
      expect(find.text(section), findsOneWidget);
    }
    expect(find.text('Employés'), findsNothing);
    expect(find.text('Statistiques'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.takeException(), isNull);
    expect(
      tester.getTopLeft(find.text('Créer une commande')).dy,
      lessThan(tester.getTopLeft(find.text('Promotions')).dy),
    );
    await tester.ensureVisible(find.text('Promotions'));
    await tester.tap(find.text('Promotions'));
    await tester.pumpAndSettle();
    expect(find.byType(PromotionsPage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Créer une commande'), findsOneWidget);

    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('dashboard vendeur conserve uniquement ses actions autorisées', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    final anciennesVentes = Donnees.ventesJour;
    final anciensProduits = Donnees.produits;
    Donnees.ventesJour = [];
    Donnees.produits = [
      Produit(
        '123',
        'Article avec un nom long pour vérifier la carte de vente desktop',
        500,
        10,
        'Divers',
        200,
      ),
    ];
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      Donnees.produits = anciensProduits;
    });

    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Menu').last);
    await tester.pumpAndSettle();

    for (final section in [
      'AUJOURD’HUI',
      'Livraisons confirmées',
      'Actions rapides',
      'PLACER UNE COMMANDE',
      'Dépenses du jour',
      'Livraisons à effectuer',
      'Étiquettes à imprimer',
      'Réimprimer étiquette',
    ]) {
      expect(find.text(section), findsOneWidget);
    }
    expect(find.text('Ventes du jour'), findsNWidgets(2));
    expect(find.text('Employés'), findsNothing);
    expect(find.text('Statistiques'), findsNothing);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(320, 800);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('le dashboard affiche seulement les montants reçus du groupe', (
    tester,
  ) async {
    final anciennesVentes = Donnees.ventesJour;
    final anciennesDepenses = Donnees.depenses;
    indicateursGroupe = {
      'ventes': [
        {'vendeuse': 'Alice', 'total': 6000},
        {'vendeuse': 'Bob', 'total': 4000},
      ],
      'depenses': [
        {'montant': 3000},
      ],
    };
    Donnees.ventesJour = [
      {'vendeuse': 'Autre groupe', 'total': 90000},
    ];
    Donnees.depenses = [
      {'montant': 90000, 'montant_recompense': 5000, 'recompensee': true},
    ];
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      Donnees.depenses = anciennesDepenses;
      indicateursGroupe = {'ventes': <Object>[], 'depenses': <Object>[]};
    });
    await tester.pumpWidget(const MaterialApp(home: GestionnairePage()));
    await tester.pumpAndSettle();
    expect(find.text('10000 FCFA'), findsOneWidget);
    expect(find.text('3000 FCFA'), findsOneWidget);
    expect(find.text('90000 FCFA'), findsNothing);
    expect(find.text('Autre groupe'), findsNothing);
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Bob'), findsOneWidget);
    final dynamic etat = tester.state(find.byType(GestionnairePage));
    etat.voirRapport();
    await tester.pumpAndSettle();
    expect(
      find.text('Ventes : 10000 FCFA\nDepenses : 3000 FCFA\nSolde : 7000 FCFA'),
      findsOneWidget,
    );
    expect(find.textContaining('Récompenses'), findsNothing);
  });

  testWidgets('conserve les listes quand elles contiennent des données', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final anciennesVentes = Donnees.ventesJour;
    final anciennesDepenses = Donnees.depenses;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      Donnees.ventesJour = anciennesVentes;
      Donnees.depenses = anciennesDepenses;
    });
    final date = DateTime.now().toIso8601String();
    Donnees.produits = [Produit('001', 'Article', 900, 2, 'Divers', 400)];
    Donnees.ventesJour = [
      {
        'vendeuse': 'Alice',
        'produit': 'Article',
        'total': 900,
        'created_at': date,
      },
    ];
    Donnees.depenses = [
      {'libelle': 'Transport', 'montant': 100, 'created_at': date},
    ];
    indicateursGroupe = {
      'ventes': [
        {'vendeuse': 'Alice', 'total': 900},
      ],
      'depenses': [
        {'montant': 100},
      ],
    };
    addTearDown(() {
      indicateursGroupe = {'ventes': <Object>[], 'depenses': <Object>[]};
    });

    await tester.pumpWidget(const MaterialApp(home: GestionnairePage()));
    await tester.pumpAndSettle();
    expect(find.text('Alice'), findsOneWidget);
    expect(find.text('Article'), findsOneWidget);
    expect(find.text('Code : 001'), findsOneWidget);
    expect(find.textContaining('Stock : 2'), findsOneWidget);
    expect(find.text('Transport'), findsNothing);
    expect(find.text('DEPENSES DU JOUR'), findsNothing);
    expect(find.text('Depenses du jour'), findsNothing);
    expect(find.text('Aucune vente'), findsNothing);
    expect(find.text('Aucune alerte'), findsNothing);
    expect(find.text('Aucune dépense.'), findsNothing);
    tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dépenses'));
    await tester.pumpAndSettle();
    expect(find.byType(DepensesJourPage), findsOneWidget);
  });

  for (final largeur in [320.0, 1200.0]) {
    testWidgets('alertes rupture : stock et prix de vente à ${largeur}px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(largeur, 800);
      tester.view.devicePixelRatio = 1;
      final anciensProduits = Donnees.produits;
      Donnees.produits = [
        Produit(
          '001',
          'Article avec un nom assez long',
          900,
          2,
          'Divers',
          400,
          localisationFournisseur: largeur == 320 ? 'CAMEROUN' : 'ETRANGER',
          prixAchatUsd: 2.5,
        ),
        Produit('002', 'Article disponible', 500, 4, 'Divers', 200),
      ];
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        Donnees.produits = anciensProduits;
      });

      await tester.pumpWidget(const MaterialApp(home: GestionnairePage()));
      await tester.pumpAndSettle();
      ScaffoldMessenger.of(
        tester.element(find.byType(GestionnairePage)),
      ).clearSnackBars();
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Article avec un nom assez long'));
      await tester.pumpAndSettle();

      final stock = find.descendant(
        of: find.byType(BadgeStockArticle),
        matching: find.text('Stock : 2'),
      );
      final prix = find.text('Vente : 900 FCFA');
      expect(stock, findsOneWidget);
      expect(prix, findsOneWidget);
      expect(find.textContaining('Achat :'), findsNothing);
      expect(find.textContaining('2.50 USD'), findsNothing);
      expect(find.text('Achat : 400 FCFA'), findsNothing);
      expect(tester.widget<Text>(stock).style?.fontWeight, FontWeight.w700);
      expect(find.byType(BadgePrixVenteArticle), findsNothing);
      expect(find.text('Article disponible - Code 002'), findsNothing);
      expect(tester.takeException(), isNull);

      final recherche = find.widgetWithText(
        TextField,
        'Rechercher un article ou un code-barres',
      );
      await tester.ensureVisible(recherche);
      await tester.enterText(recherche, 'inconnu');
      await tester.pumpAndSettle();
      expect(find.text('Aucun article trouvé.'), findsOneWidget);
      await tester.enterText(recherche, '001');
      await tester.pumpAndSettle();
      expect(find.text('Article avec un nom assez long'), findsOneWidget);
      tester.testTextInput.hide();

      final boutonAppro = find.widgetWithText(TextButton, 'Appro.');
      await Scrollable.ensureVisible(
        tester.element(boutonAppro),
        alignment: 0.2,
      );
      await tester.pumpAndSettle();
      await tester.tap(boutonAppro);
      await tester.pumpAndSettle();
      expect(find.byType(ApprovisionnementPage), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final proprietaire in [false, true]) {
    for (final enregistrer in [false, true]) {
      testWidgets(
        'alerte mobile ${proprietaire ? "propriétaire" : "gestionnaire"} : '
        '${enregistrer ? "enregistrer" : "fermer"} revient au dashboard',
        (tester) async {
          tester.view.physicalSize = const Size(390, 844);
          tester.view.devicePixelRatio = 1;
          final anciensProduits = Donnees.produits;
          final anciensApprovisionnements = Donnees.approvisionnements;
          Donnees.produits = [
            Produit(
              '001',
              'Article alerte',
              900,
              2,
              'Divers',
              400,
              localisationFournisseur: 'CAMEROUN',
            ),
          ];
          Donnees.approvisionnements = [];
          approvisionnementsAlertes.clear();
          addTearDown(() {
            tester.view.resetPhysicalSize();
            tester.view.resetDevicePixelRatio();
            Donnees.produits = anciensProduits;
            Donnees.approvisionnements = anciensApprovisionnements;
            approvisionnementsAlertes.clear();
          });
          await tester.pumpWidget(
            MaterialApp(
              home: proprietaire
                  ? const ProprietairePage()
                  : const GestionnairePage(),
            ),
          );
          await tester.pumpAndSettle();
          ScaffoldMessenger.of(
            tester.element(
              find.byType(proprietaire ? ProprietairePage : GestionnairePage),
            ),
          ).clearSnackBars();
          await tester.pumpAndSettle();
          final bouton = proprietaire
              ? find.widgetWithText(OutlinedButton, 'Approvisionner')
              : find.widgetWithText(TextButton, 'Appro.');
          await tester.ensureVisible(bouton);
          await tester.pumpAndSettle();
          await tester.tap(bouton);
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsOneWidget);
          if (enregistrer) {
            await tester.enterText(
              find.widgetWithText(TextField, 'Quantité reçue *'),
              '3',
            );
            await tester.ensureVisible(find.text('VALIDER APPROVISIONNEMENT'));
            await tester.tap(find.text('VALIDER APPROVISIONNEMENT'));
          } else {
            await tester.tap(find.byTooltip('Fermer la saisie'));
          }
          await tester.pumpAndSettle();
          expect(find.byType(Dialog), findsNothing);
          expect(find.byType(ApprovisionnementPage), findsNothing);
          expect(
            find.byType(proprietaire ? ProprietairePage : GestionnairePage),
            findsOneWidget,
          );
          expect(approvisionnementsAlertes, hasLength(enregistrer ? 1 : 0));
          if (enregistrer) {
            expect(approvisionnementsAlertes.single['p_code'], '001');
            expect(approvisionnementsAlertes.single['p_quantite'], 3);
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('alertes stock : scanner mobile et recherche exacte', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    final anciensProduits = Donnees.produits;
    Donnees.produits = [
      Produit('A', 'Article A', 100, 1, '', 50),
      Produit('AB', 'Article AB', 100, 1, '', 50),
      Produit('C', 'Article disponible', 100, 10, '', 50),
    ];
    String? code = 'A';
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.produits = anciensProduits;
    });
    await tester.pumpWidget(
      MaterialApp(home: ProprietairePage(ouvrirScanner: (_) async => code)),
    );
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(
      tester.element(find.byType(ProprietairePage)),
    ).clearSnackBars();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Alertes Stock'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Rechercher par photo'), findsWidgets);
    await tester.tap(find.byTooltip('Scanner un article').last);
    await tester.pumpAndSettle();
    expect(find.text('Article A'), findsOneWidget);
    expect(find.text('Article AB'), findsNothing);
    final recherche = find.byKey(const ValueKey('dashboard-stock-search'));
    expect(tester.widget<TextField>(recherche).controller!.text, 'A');

    code = null;
    await tester.tap(find.byTooltip('Scanner un article').last);
    await tester.pumpAndSettle();
    expect(find.text('Article A'), findsOneWidget);
    code = 'C';
    await tester.tap(find.byTooltip('Scanner un article').last);
    await tester.pumpAndSettle();
    expect(find.text('Aucun article trouvé.'), findsOneWidget);
    await tester.enterText(recherche, 'AB');
    await tester.pumpAndSettle();
    expect(find.text('Article AB'), findsOneWidget);
  });

  testWidgets('alertes stock : recherche par photo sur mobile', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    const connectivity = MethodChannel(
      'dev.fluttercommunity.plus/connectivity_status',
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    final anciensProduits = Donnees.produits;
    final ancienSelecteur = ImagePickerPlatform.instance;
    final reconnaissance = _ReconnaissanceDoublonsTest();
    Donnees.produits = [
      Produit('A', 'Article A', 100, 1, '', 50),
      Produit('AB', 'Article AB', 100, 1, '', 50),
    ];
    ImagePickerPlatform.instance = _SelecteurPhotoTest();
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      ImagePickerPlatform.instance = ancienSelecteur;
      Donnees.produits = anciensProduits;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });
    await tester.pumpWidget(
      MaterialApp(home: ProprietairePage(reconnaissance: reconnaissance)),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Alertes Stock'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rechercher par photo').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choisir dans la galerie'));
    for (var i = 0; i < 80 && reconnaissance.photo == null; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
    reconnaissance.resultat.complete(
      ResultatReconnaissancePhoto([
        PropositionPhoto(Donnees.produits.first, 0.9),
      ], 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article A').last);
    await tester.pumpAndSettle();
    expect(find.text('Article A'), findsOneWidget);
    expect(find.text('Article AB'), findsNothing);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('dashboard-stock-search')),
          )
          .controller!
          .text,
      'A',
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 250)),
    );
  });

  testWidgets('alertes stock : pas de caméra sur ordinateur', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Alertes Stock'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Scanner un article'), findsNothing);
    expect(find.byTooltip('Rechercher par photo'), findsNothing);
  });

  for (final largeur in [320.0, 1200.0]) {
    testWidgets('alertes stock du propriétaire : indicateurs à ${largeur}px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(largeur, 800);
      tester.view.devicePixelRatio = 1;
      final anciensProduits = Donnees.produits;
      Donnees.produits = [
        Produit(
          '001',
          'Article avec un nom assez long',
          900,
          2,
          'Divers',
          400,
          localisationFournisseur: 'CAMEROUN',
        ),
      ];
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        Donnees.produits = anciensProduits;
      });

      await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Alertes Stock'));
      await tester.pumpAndSettle();

      expect(find.text('Stock : 2'), findsWidgets);
      expect(find.text('900 FCFA'), findsNothing);
      expect(find.text('Achat : 400 FCFA'), findsNothing);
      expect(find.text('ARTICLES EN STOCK'), findsNothing);
      expect(tester.takeException(), isNull);
      final recherche = find.byKey(const ValueKey('dashboard-stock-search'));
      await tester.ensureVisible(recherche);
      await tester.enterText(recherche, 'inconnu');
      await tester.pumpAndSettle();
      expect(find.text('Aucun article trouvé.'), findsOneWidget);
      await tester.enterText(recherche, '001');
      await tester.pumpAndSettle();
      expect(find.text('Article avec un nom assez long'), findsOneWidget);
    });
  }

  testWidgets(
    'Analyse & Objectifs précède Alertes Stock et son catalogue défile',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      final anciensProduits = Donnees.produits;
      Donnees.produits = [
        for (var index = 0; index < 24; index++)
          Produit(
            'RUP-$index',
            'Article en rupture $index',
            900,
            0,
            'Divers',
            400,
          ),
      ];
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        Donnees.produits = anciensProduits;
      });

      await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
      await tester.pumpAndSettle();

      final analyse = find.text('Analyse & Objectifs');
      final alertes = find.text('Alertes Stock').first;
      expect(
        tester.getTopLeft(analyse).dy,
        lessThan(tester.getTopLeft(alertes).dy),
      );

      final scrollDashboard = find.byKey(
        const ValueKey('owner-dashboard-scroll'),
      );
      final controleurDashboard = tester
          .widget<SingleChildScrollView>(scrollDashboard)
          .controller!;
      var analyseVisible = false;
      for (var tentative = 0; tentative < 20 && !analyseVisible; tentative++) {
        final zoneDefilement = tester.getRect(scrollDashboard);
        analyseVisible = zoneDefilement.overlaps(tester.getRect(analyse));
        if (!analyseVisible) {
          final decalagePrecedent = controleurDashboard.offset;
          await tester.dragFrom(
            Offset(zoneDefilement.left + 4, zoneDefilement.center.dy),
            const Offset(0, -250),
          );
          await tester.pumpAndSettle();
          expect(
            controleurDashboard.offset,
            greaterThanOrEqualTo(decalagePrecedent),
          );
        }
      }
      expect(analyseVisible, isTrue);

      await tester.ensureVisible(alertes);
      await tester.pumpAndSettle();
      final listeAlertes = find.byKey(
        const ValueKey('dashboard-stock-alerts-list'),
      );
      final controleurAlertes = tester
          .widget<ListView>(listeAlertes)
          .controller!;
      await tester.drag(listeAlertes, const Offset(0, -1000));
      await tester.pumpAndSettle();

      expect(controleurAlertes.offset, greaterThan(0));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('approvisionne une alerte dans le panneau laptop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    final anciensProduits = Donnees.produits;
    Donnees.produits = [Produit('B01', 'Alerte bureau', 900, 1, 'Test', 400)];
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.produits = anciensProduits;
    });
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Alertes Stock').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approvisionner').last);
    await tester.pumpAndSettle();
    expect(find.byType(ProprietairePage), findsOneWidget);
    expect(find.text('SAISIE D’APPROVISIONNEMENT'), findsOneWidget);
    expect(find.text('Alerte bureau'), findsWidgets);
    expect(
      tester.getTopLeft(find.text('Alertes Stock').first).dx,
      lessThan(tester.getTopLeft(find.text('SAISIE D’APPROVISIONNEMENT')).dx),
    );
    expect(tester.takeException(), isNull);
  });

  for (final scenario in [
    'ignoree',
    'ajoutee',
    'existante',
    'sans identifiant',
    'existante sans identifiant',
    'actualisation impossible',
  ]) {
    testWidgets('import Excel : photo $scenario', (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1;
      final ancienSelecteur = FilePickerPlatform.instance;
      final anciensProduits = Donnees.produits;
      final photo = Uint8List.fromList(
        image.encodePng(image.Image(width: 4, height: 4)),
      );
      FilePickerPlatform.instance = _SelecteurExcelTest(
        creerClasseurExcel(
          headers: const ['Photo principale', 'Code-barres', 'Quantité'],
          rows: const [
            ['', '00123', 7],
          ],
          images: [
            XlsxEmbeddedImage(
              rowIndex: 0,
              bytes: photo,
              extension: 'png',
              identifiant: scenario.contains('sans identifiant')
                  ? null
                  : 'articles/galerie/origine.jpg',
            ),
          ],
          nomFeuille: 'Articles & stock',
        ),
      );
      importParCode = null;
      photosTeleversees.clear();
      photosSupprimees.clear();
      photoImportDejaPresente = scenario.startsWith('existante');
      echecActualisationImport = scenario == 'actualisation impossible';
      Donnees.produits = [Produit('00123', 'Existant', 900, 2, 'Divers', 400)];
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        FilePickerPlatform.instance = ancienSelecteur;
        Donnees.produits = anciensProduits;
        photosTeleversees.clear();
        photosSupprimees.clear();
        photoImportDejaPresente = false;
        echecActualisationImport = false;
      });
      await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
      await tester.pumpAndSettle();
      await _ouvrirArticlesDuProprietaire(tester);
      await tester.tap(find.text('IMPORTER EXCEL'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('quantités renseignées remplacent'),
        findsOneWidget,
      );
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        false,
      );
      if (scenario != 'ignoree' && scenario != 'actualisation impossible') {
        await tester.tap(find.byType(CheckboxListTile));
      }
      await tester.tap(find.text('IMPORTER').last);
      for (var i = 0; i < 20 && importParCode == null; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      final lignes = importParCode!['p_articles'] as List;
      expect(lignes, hasLength(1));
      expect(lignes.single['code'], '00123');
      expect(lignes.single['quantite'], 7);
      expect(lignes.single['nom_fichier_import'], 'articles.xlsx');
      expect(lignes.single, isNot(contains('nom')));
      if (scenario == 'ajoutee' || scenario == 'sans identifiant') {
        expect(lignes.single['photo_chemin'], startsWith('articles/galerie/'));
        expect(
          lignes.single['photo_identifiant'],
          lignes.single['photo_chemin'],
        );
        expect(photosTeleversees, hasLength(1));
        expect(photosSupprimees, isEmpty);
      } else if (scenario.startsWith('existante')) {
        expect(
          lignes.single['photo_correspondante'],
          'articles/galerie/origine.jpg',
        );
        expect(lignes.single.containsKey('photo_chemin'), false);
        expect(photosTeleversees, isEmpty);
      } else {
        expect(photosTeleversees, isEmpty);
        expect(lignes.single.containsKey('photo_chemin'), false);
        expect(lignes.single.containsKey('photo_correspondante'), false);
      }
      if (scenario == 'actualisation impossible') {
        expect(find.text('Rapport d’import'), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('le tableau propriétaire n’affiche pas les dépenses anciennes', (
    tester,
  ) async {
    final anciennesDepenses = Donnees.depenses;
    addTearDown(() => Donnees.depenses = anciennesDepenses);
    final hier = DateTime.now().subtract(const Duration(days: 1));
    final avantHier = hier.subtract(const Duration(days: 1));
    String date(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    Donnees.depenses = [
      {
        'libelle': 'Transport ancien',
        'montant': 100,
        'created_at': hier.toIso8601String(),
      },
      {
        'libelle': 'Fournitures anciennes',
        'montant': 50,
        'created_at': hier.toIso8601String(),
      },
      {
        'libelle': 'Loyer ancien',
        'montant': 200,
        'created_at': avantHier.toIso8601String(),
      },
    ];

    for (final page in [const ProprietairePage()]) {
      await tester.pumpWidget(MaterialApp(home: page));
      await tester.pumpAndSettle();
      expect(find.text('Transport ancien'), findsNothing);
      expect(find.text('Fournitures anciennes'), findsNothing);
      expect(find.text('Loyer ancien'), findsNothing);
      expect(find.text(date(hier)), findsNothing);
      expect(find.text(date(avantHier)), findsNothing);
      expect(find.textContaining('Total: 150'), findsNothing);
      expect(find.textContaining('Total: 200'), findsNothing);
    }
  });

  testWidgets(
    'le bénéfice propriétaire tient compte de la compensation réelle',
    (tester) async {
      final anciennesDepenses = Donnees.depenses;
      final anciennesVentes = Donnees.ventesJour;
      addTearDown(() {
        Donnees.depenses = anciennesDepenses;
        Donnees.ventesJour = anciennesVentes;
      });
      final maintenant = DateTime.now().toUtc().toIso8601String();
      Donnees.ventesJour = [
        {'total': 1000, 'cout': 800, 'created_at': maintenant},
      ];
      Donnees.depenses = [
        {
          'libelle': 'Dépense récompensée',
          'montant': 1500,
          'montant_recompense': 1200,
          'recompensee': true,
          'statut_validation': 'VALIDEE',
          'created_at': maintenant,
        },
        {
          'libelle': 'Dépense normale',
          'montant': 100,
          'statut_validation': 'VALIDEE',
          'created_at': maintenant,
        },
      ];
      await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
      await tester.pumpAndSettle();
      expect(find.text('-200 FCFA'), findsOneWidget);
    },
  );

  testWidgets('carte mensuelle calcule le bénéfice sur le CA des ventes', (
    tester,
  ) async {
    final anciennesVentes = Donnees.ventesJour;
    final anciennesDepenses = Donnees.depenses;
    final ancienCa = Donnees.caMois;
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      Donnees.depenses = anciennesDepenses;
      Donnees.caMois = ancienCa;
    });
    final maintenant = DateTime.now().toUtc().toIso8601String();
    Donnees.ventesJour = [
      {'total': 1000, 'cout': 400, 'date_comptable': maintenant},
    ];
    Donnees.depenses = [
      {
        'montant': 150,
        'statut_validation': 'VALIDEE',
        'date_depense': maintenant,
      },
    ];
    Donnees.caMois = [
      {'ca': 9000},
    ];

    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();

    final ca = find
        .ancestor(of: find.text('CA Mois'), matching: find.byType(Column))
        .first;
    final benefice = find
        .ancestor(
          of: find.text('Bénéfice Net Mois'),
          matching: find.byType(Column),
        )
        .first;
    expect(
      find.descendant(of: ca, matching: find.text('1 000 FCFA')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: benefice, matching: find.text('450 FCFA')),
      findsOneWidget,
    );
    expect(find.text('9 000 FCFA'), findsNothing);

    Donnees.depenses.first['montant'] = -150;
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('Calcul mensuel indisponible'), findsOneWidget);
  });

  testWidgets('les dépenses supplémentaires défilent chez le propriétaire', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciennesDepenses = Donnees.depenses;
    final anciennesVentes = Donnees.ventesJour;
    final anciensEmployes = GestionEmployes.liste;
    addTearDown(() {
      Donnees.depenses = anciennesDepenses;
      Donnees.ventesJour = anciennesVentes;
      GestionEmployes.liste = anciensEmployes;
    });
    Donnees.ventesJour = [];
    GestionEmployes.liste = [];
    Donnees.depenses = [
      for (var i = 1; i <= 6; i++)
        {
          'libelle': 'Dépense $i',
          'montant': i,
          'created_at': DateTime.now().toIso8601String(),
        },
    ];
    for (final page in [const ProprietairePage()]) {
      await tester.pumpWidget(MaterialApp(home: page));
      await tester.pumpAndSettle();
      final liste = find.byType(ListeCinqElements);
      await tester.ensureVisible(liste);
      await tester.pumpAndSettle();
      expect(tester.widget<ListeCinqElements>(liste).elements, hasLength(6));
      final defilement = find.descendant(
        of: liste,
        matching: find.byType(ListView),
      );
      await tester.ensureVisible(defilement);
      await tester.pumpAndSettle();
      final rect = tester.getRect(defilement);
      final y = (rect.top + 80).clamp(120.0, 650.0);
      await tester.dragFrom(Offset(rect.left + 40, y), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(
        tester.widget<ListView>(defilement).controller!.offset,
        greaterThan(0),
      );
      expect(find.text('Dépense 6'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('les vendeurs supplémentaires défilent dans les deux tableaux', (
    tester,
  ) async {
    final anciennesVentes = Donnees.ventesJour;
    final anciennesDepenses = Donnees.depenses;
    final anciensEmployes = GestionEmployes.liste;
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      Donnees.depenses = anciennesDepenses;
      GestionEmployes.liste = anciensEmployes;
    });
    Donnees.depenses = [];
    GestionEmployes.liste = [
      for (var i = 1; i <= 6; i++)
        Employe(
          id: '$i',
          prenom: 'Vendeur $i',
          nom: 'Test',
          email: 'test$i@example.invalid',
          role: 'VENDEUR',
          actif: true,
          dateEntree: '',
        ),
      Employe(
        id: '7',
        prenom: 'Sans vente',
        nom: 'Test',
        email: 'test7@example.invalid',
        role: 'VENDEUR',
        actif: true,
        dateEntree: '',
      ),
    ];
    Donnees.ventesJour = [
      for (var i = 1; i <= 6; i++)
        {
          'vendeuse': 'Vendeur $i',
          'total': 100,
          'created_at': DateTime.now().toIso8601String(),
        },
    ];
    for (final page in [const GestionnairePage(), const ProprietairePage()]) {
      await tester.pumpWidget(MaterialApp(home: page));
      await tester.pumpAndSettle();
      final liste = find.byType(ListeCinqElements);
      expect(tester.widget<ListeCinqElements>(liste).elements, hasLength(6));
      final defilement = find.descendant(
        of: liste,
        matching: find.byType(ListView),
      );
      await tester.ensureVisible(defilement);
      await tester.pumpAndSettle();
      final rect = tester.getRect(defilement);
      await tester.dragFrom(
        Offset(rect.left + 40, (rect.top + 80).clamp(120.0, 500.0)),
        const Offset(0, -250),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<ListView>(defilement).controller!.offset,
        greaterThan(0),
      );
      expect(
        find.descendant(of: defilement, matching: find.text('Vendeur 6')),
        findsOneWidget,
      );
    }
  });

  testWidgets('les vendeurs sans vente ne remplissent pas la liste', (
    tester,
  ) async {
    final anciennesVentes = Donnees.ventesJour;
    final anciensEmployes = GestionEmployes.liste;
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      GestionEmployes.liste = anciensEmployes;
    });
    Donnees.ventesJour = [];
    GestionEmployes.liste = [
      Employe(
        id: '1',
        prenom: 'Vendeur',
        nom: 'Test',
        email: 'test@example.invalid',
        role: 'VENDEUR',
        actif: true,
        dateEntree: '',
      ),
    ];
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    expect(find.text('Aucune vente enregistrée aujourd’hui'), findsOneWidget);
    expect(find.text('0 ventes'), findsNothing);
  });

  testWidgets('modification employé : affiche sa photo', (tester) async {
    final personne = Employe(
      id: 'employe-test',
      prenom: 'Alice',
      nom: 'Martin',
      email: 'alice@example.invalid',
      role: 'VENDEUR',
      actif: true,
      dateEntree: '',
    );
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    final dynamic proprietaire = tester.state(find.byType(ProprietairePage));
    unawaited(proprietaire.employe(personne) as Future<void>);
    await tester.pumpAndSettle();
    final avatar = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(AvatarEmploye),
    );
    expect(tester.widget<AvatarEmploye>(avatar).employeId, personne.id);
    expect(
      tester
          .widget<CircleAvatar>(
            find.descendant(of: avatar, matching: find.byType(CircleAvatar)),
          )
          .foregroundImage,
      isA<MemoryImage>(),
    );
  });

  testWidgets('le propriétaire voit aussi les cadres des listes vides', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final anciennesVentes = Donnees.ventesJour;
    final anciennesDepenses = Donnees.depenses;
    final anciensEmployes = GestionEmployes.liste;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      Donnees.ventesJour = anciennesVentes;
      Donnees.depenses = anciennesDepenses;
      GestionEmployes.liste = anciensEmployes;
    });
    Donnees.produits = [];
    Donnees.ventesJour = [];
    Donnees.depenses = [];
    GestionEmployes.liste = [];
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    expect(find.text('Aucune dépense enregistrée aujourd’hui'), findsOneWidget);
    expect(find.text('Aucune vente enregistrée aujourd’hui'), findsOneWidget);
    expect(
      find.ancestor(
        of: find.text('Aucune alerte'),
        matching: find.byType(CadreListeVide),
      ),
      findsOneWidget,
    );
    expect(find.text('Aucun employé trouvé.'), findsNothing);
  });

  testWidgets('le tableau de bord propriétaire affiche le compteur de photos', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('001', 'Article', 900, 2, 'Divers', 400)];
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    final image = find.byWidgetPredicate(
      (widget) => widget is ArticleImage && widget.code == '001',
    );
    expect(image, findsOneWidget);
    await tester.ensureVisible(image);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: image, matching: find.text('5 photos')),
      findsOneWidget,
    );
  });

  testWidgets('modifie le fournisseur et saisit le prix dans sa devise', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    modificationArticle = null;
    Donnees.produits = [
      Produit(
        '001',
        'Article',
        900,
        10,
        'Divers',
        400,
        fournisseur: 'Local',
        localisationFournisseur: 'CAMEROUN',
      ),
    ];
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    await _ouvrirArticlesDuProprietaire(tester);
    final bouton = find.byTooltip('Modifier l’article');
    await tester.ensureVisible(bouton);
    await tester.tap(bouton);
    await tester.pumpAndSettle();
    expect(find.text('Prix d’achat (FCFA)'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('International').last);
    await tester.pumpAndSettle();
    final prix = find.widgetWithText(TextFormField, 'Prix d’achat (USD)');
    expect(prix, findsOneWidget);
    expect(tester.widget<TextFormField>(prix).controller!.text, isEmpty);
    await tester.enterText(prix, '2,5');
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(modificationArticle?['p_fournisseur_id'], 'f2');
    expect(modificationArticle?['p_fournisseur_id_attendu'], 'f1');
    expect(modificationArticle?['p_localisation_attendue'], 'ETRANGER');
    expect(modificationArticle?['p_montant'], '2.5');
    expect(Donnees.produits.single.fournisseur, 'International');
    expect(Donnees.produits.single.prixAchat, 1500);
  });

  testWidgets('la création vérifie les doublons actifs et archivés', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.produits = anciensProduits;
      articlesActifs.clear();
      articlesArchives.clear();
      articlesCrees.clear();
    });
    Donnees.produits = [];
    articlesActifs.add({
      'code': 'A',
      'nom': 'Robe bleue',
      'prix_vente': 900,
      'quantite': 3,
      'nombre_photos': 0,
    });
    articlesArchives.add({
      'code': 'B',
      'nom': 'Robe bleue',
      'prix_vente': 900,
      'quantite': 0,
      'nombre_photos': 0,
    });

    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    await _ouvrirArticlesDuProprietaire(tester);

    Future<void> remplirFormulaire() async {
      await tester.ensureVisible(find.text('NOUVEL ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NOUVEL ARTICLE'));
      await tester.pumpAndSettle();
      expect(find.text('International'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Code-barres'),
        'NOUVEAU',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Description de l’article'),
        'Robe bleu',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Prix d’achat (USD)'),
        '400',
      );
      await tester.tap(find.text('ENREGISTRER'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
    }

    await remplirFormulaire();
    expect(find.text('Articles similaires détectés'), findsOneWidget);
    expect(find.textContaining('Réf. A'), findsOneWidget);
    expect(find.textContaining('Stock : 3'), findsOneWidget);
    expect(find.textContaining('Réf. B · Archivé'), findsOneWidget);
    expect(find.textContaining('Stock : 0'), findsOneWidget);
    await tester.tap(find.text('ANNULER LA CRÉATION'));
    await tester.pumpAndSettle();
    expect(articlesCrees, isEmpty);
    expect(Donnees.produits, isEmpty);

    await remplirFormulaire();
    await tester.tap(find.text('IGNORER ET CONTINUER'));
    await tester.pumpAndSettle();
    expect(articlesCrees.single['p_description'], 'Robe bleu');
    expect(articlesCrees.single['p_code'], 'NOUVEAU');
    expect(Donnees.produits.single.code, 'NOUVEAU');
  });

  testWidgets('ne crée pas un article si la recherche de doublons échoue', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      Donnees.produits = anciensProduits;
      erreurArticles = false;
      articlesCrees.clear();
    });
    Donnees.produits = [];
    erreurArticles = true;
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    await _ouvrirArticlesDuProprietaire(tester);
    await tester.ensureVisible(find.text('NOUVEL ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('NOUVEL ARTICLE'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Description de l’article'),
      'Robe bleue',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Prix d’achat (USD)'),
      '400',
    );
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Impossible de vérifier les doublons'),
      findsOneWidget,
    );
    expect(articlesCrees, isEmpty);
    expect(Donnees.produits, isEmpty);
  });

  testWidgets(
    'compare la photo aux articles actifs et archivés avant création',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1000);
      tester.view.devicePixelRatio = 1;
      final anciensProduits = Donnees.produits;
      final ancienSelecteur = ImagePickerPlatform.instance;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        ImagePickerPlatform.instance = ancienSelecteur;
        Donnees.produits = anciensProduits;
        articlesActifs.clear();
        articlesArchives.clear();
        articlesCrees.clear();
        photosTeleversees.clear();
        photosAjoutees.clear();
        photoModifiee = null;
      });
      ImagePickerPlatform.instance = _SelecteurPhotoTest();
      Donnees.produits = [];
      articlesActifs.add({
        'code': 'A',
        'nom': 'Article existant',
        'prix_vente': 900,
        'quantite': 3,
        'image_url': 'https://example.invalid/a.jpg',
        'nombre_photos': 1,
      });
      articlesArchives.add({
        'code': 'B',
        'nom': 'Autre article',
        'prix_vente': 900,
        'quantite': 0,
        'image_url': 'https://example.invalid/b.jpg',
        'nombre_photos': 1,
      });
      final reconnaissance = _ReconnaissanceDoublonsTest();
      await tester.pumpWidget(
        MaterialApp(
          home: ProprietairePage(
            reconnaissance: reconnaissance,
            traiterPhotoCatalogue: (photo) async => photo,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final dynamic proprietaire = tester.state(find.byType(ProprietairePage));
      unawaited(proprietaire.creerArticle() as Future<void>);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Photo (facultative)'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Code-barres'),
        'NOUVEAU',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Description de l’article'),
        'Produit différent',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Prix d’achat (USD)'),
        '400',
      );
      await tester.tap(find.text('ENREGISTRER'));
      await tester.pump();
      expect(reconnaissance.photo, isNotNull);
      expect(reconnaissance.catalogue.map((p) => p.code), ['A', 'B']);
      expect(reconnaissance.limite, isNull);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.5,
      );
      reconnaissance.resultat.completeError(StateError('Modèle indisponible'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Impossible de vérifier les doublons'),
        findsOneWidget,
      );
      expect(articlesCrees, isEmpty);
      reconnaissance.resultat = Completer<ResultatReconnaissancePhoto>();
      await tester.tap(find.text('ENREGISTRER'));
      await tester.pump();
      reconnaissance.resultat.complete(
        ResultatReconnaissancePhoto([
          PropositionPhoto(reconnaissance.catalogue.last, 0.91),
        ], 1),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Articles similaires détectés'), findsOneWidget);
      expect(find.textContaining('Réf. B · Archivé'), findsOneWidget);
      expect(find.textContaining('Stock : 0'), findsOneWidget);
      expect(find.textContaining('Photo 91 %'), findsOneWidget);
      expect(find.text('1 article(s) sans photo comparable.'), findsOneWidget);
      await tester.tap(find.text('ANNULER LA CRÉATION'));
      await tester.pumpAndSettle();
      expect(articlesCrees, isEmpty);
      expect(Donnees.produits, isEmpty);

      reconnaissance.resultat = Completer<ResultatReconnaissancePhoto>();
      unawaited(proprietaire.creerArticle() as Future<void>);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Photo (facultative)'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Code-barres'),
        'NOUVEAU',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Description de l’article'),
        'Produit différent',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Prix d’achat (USD)'),
        '400',
      );
      await tester.tap(find.text('ENREGISTRER'));
      await tester.pump();
      reconnaissance.resultat.complete(
        ResultatReconnaissancePhoto([
          PropositionPhoto(reconnaissance.catalogue.last, 0.91),
        ], 0),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('IGNORER ET CONTINUER'));
      await _attendreTraitementPhoto(tester);
      await tester.pumpAndSettle();
      expect(articlesCrees.single['p_code'], 'NOUVEAU');
      expect(photosTeleversees.single, startsWith('articles/galerie/'));
      expect(photosAjoutees.single, photosTeleversees.single);
      expect(Donnees.produits.single.imageUrl, photosTeleversees.single);
    },
  );

  for (final echec in [false, true]) {
    testWidgets(
      'création avec plusieurs photos ${echec ? 'signale un échec partiel' : 'enregistre la galerie'}',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1000);
        tester.view.devicePixelRatio = 1;
        final anciensProduits = Donnees.produits;
        final ancienSelecteur = ImagePickerPlatform.instance;
        final selecteur = _SelecteurPhotoTest();
        final octets = Uint8List.fromList(
          image.encodeJpg(image.Image(width: 4, height: 4)),
        );
        selecteur.selection = [
          XFile.fromData(octets, path: 'premiere.jpg'),
          XFile.fromData(octets, path: 'retirer.jpg'),
          XFile.fromData(octets, path: 'derniere.jpg'),
        ];
        ImagePickerPlatform.instance = selecteur;
        Donnees.produits = [];
        photosAjoutees.clear();
        photosTeleversees.clear();
        articlesCrees.clear();
        echecPhotoNumero = echec ? 2 : 0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          Donnees.produits = anciensProduits;
          ImagePickerPlatform.instance = ancienSelecteur;
          photosAjoutees.clear();
          photosTeleversees.clear();
          articlesCrees.clear();
          echecPhotoNumero = 0;
        });
        await tester.pumpWidget(
          MaterialApp(
            home: ProprietairePage(
              traiterPhotoCatalogue: (photo) async => photo,
            ),
          ),
        );
        await tester.pumpAndSettle();
        final dynamic proprietaire = tester.state(
          find.byType(ProprietairePage),
        );
        unawaited(proprietaire.creerArticle() as Future<void>);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Photo (facultative)'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('3 photo(s) sélectionnée(s)'),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip('Retirer la photo 2'));
        await tester.pumpAndSettle();
        expect(
          find.textContaining('2 photo(s) sélectionnée(s)'),
          findsOneWidget,
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Code-barres'),
          'NOUVEAU',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Description de l’article'),
          'Nouvel article',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Prix d’achat (USD)'),
          '10',
        );
        await tester.tap(find.text('ENREGISTRER'));
        await _attendreTraitementPhoto(tester);
        await tester.pump();
        if (echec) {
          for (var i = 0; i < 80; i++) {
            await tester.pump(const Duration(milliseconds: 100));
            if (find
                .textContaining('1/2 photo(s) confirmée(s)')
                .evaluate()
                .isNotEmpty) {
              break;
            }
          }
        } else {
          await tester.pumpAndSettle();
        }
        expect(articlesCrees, hasLength(1));
        expect(photosTeleversees, hasLength(2));
        expect(photosAjoutees, hasLength(echec ? 1 : 2));
        expect(Donnees.produits.single.imageUrl, photosAjoutees.first);
        if (echec) {
          expect(
            find.textContaining('1/2 photo(s) confirmée(s)'),
            findsOneWidget,
          );
          expect(find.textContaining('Vérifiez la galerie'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  Future<void> ouvrirFormulaireEmploye(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger).first)
        .clearSnackBars();
    final dynamic proprietaire = tester.state(find.byType(ProprietairePage));
    unawaited(proprietaire.employe(null) as Future<void>);
    await tester.pumpAndSettle();
  }

  testWidgets('signale une erreur de chargement des groupes pour un employé', (
    tester,
  ) async {
    invitationManuelle = true;
    groupesIndisponibles = true;
    addTearDown(() {
      invitationManuelle = false;
      groupesIndisponibles = false;
    });
    await ouvrirFormulaireEmploye(tester);
    for (
      var i = 0;
      i < 50 &&
          find
              .textContaining('Impossible de charger les groupes')
              .evaluate()
              .isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(
      find.textContaining('Impossible de charger les groupes'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .whereType<String>()
          .join(' | '),
    );
    expect(find.text('Nouvel Employé'), findsNothing);
  });

  testWidgets(
    'garde le profil sans authentification et ferme après copie du lien',
    (tester) async {
      invitations = 0;
      invitationIndisponible = true;
      String? copie;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copie = call.arguments['text'];
        return null;
      });
      addTearDown(() {
        invitationIndisponible = false;
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        GestionEmployes.liste.removeWhere((e) => e.id == 'nouveau-sans-auth');
      });
      await ouvrirFormulaireEmploye(tester);
      await tester.tap(find.text('ENREGISTRER'));
      await tester.pumpAndSettle();
      expect(find.text('Prénom, nom et e-mail sont requis.'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Prénom'), 'Alice');
      await tester.enterText(find.widgetWithText(TextField, 'Nom'), 'Martin');
      await tester.enterText(
        find.widgetWithText(TextField, 'E-mail'),
        'alice@example.invalid',
      );
      await tester.tap(find.byKey(const Key('employe-groupe')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('A').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ENREGISTRER'));
      final erreurInvitation = find.textContaining(
        'Employé créé sans authentification',
      );
      for (var i = 0; i < 150 && erreurInvitation.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(invitations, 1);
      expect(
        erreurInvitation,
        findsOneWidget,
        reason: tester
            .widgetList<Text>(
              find.descendant(
                of: find.byType(AlertDialog),
                matching: find.byType(Text),
              ),
            )
            .map((text) => text.data)
            .join(' | '),
      );
      expect(find.text('Nouvel Employé'), findsOneWidget);
      final prenom = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Prénom'),
      );
      expect(prenom.readOnly, isTrue);
      expect(find.text('RÉESSAYER L’INVITATION'), findsOneWidget);
      await tester.tap(find.text('RÉESSAYER L’INVITATION'));
      for (
        var i = 0;
        i < 150 && find.text('COPIER LE LIEN').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(invitations, 2);
      expect(find.text('COPIER LE LIEN'), findsOneWidget);
      await tester.tap(find.text('COPIER LE LIEN'));
      await tester.pumpAndSettle();
      expect(copie, lienTest);
      expect(find.text('Lien d’invitation'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 250)),
      );
    },
  );

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE', 'LIVREUR']) {
    testWidgets(
      'invitation manuelle $role exige un groupe et permet la copie',
      (tester) async {
        invitationManuelle = true;
        roleInvitation = role;
        invitations = affectations = 0;
        String? copie;
        final messenger = tester.binding.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData')
            copie = call.arguments['text'];
          return null;
        });
        addTearDown(() {
          invitationManuelle = false;
          GestionEmployes.liste.removeWhere((e) => e.id == 'nouveau');
          messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        });
        await ouvrirFormulaireEmploye(tester);
        await tester.enterText(
          find.widgetWithText(TextField, 'Prénom'),
          'Alice',
        );
        await tester.enterText(find.widgetWithText(TextField, 'Nom'), 'Martin');
        await tester.enterText(
          find.widgetWithText(TextField, 'E-mail'),
          'test@example.invalid',
        );
        if (role != 'VENDEUR') {
          await tester.tap(find.text('VENDEUR').last);
          await tester.pumpAndSettle();
          await tester.tap(find.text(role).last);
          await tester.pumpAndSettle();
        }
        await tester.tap(find.text('ENREGISTRER'));
        await tester.pumpAndSettle();
        expect(
          find.text('Un groupe est obligatoire pour cet employé.'),
          findsOneWidget,
        );
        expect(invitations, 0);
        await tester.tap(find.byKey(const Key('employe-groupe')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('A').last);
        await tester.pumpAndSettle();
        Future<void> attendre(String libelle) async {
          for (
            var i = 0;
            i < 100 && find.text(libelle).evaluate().isEmpty;
            i++
          ) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 30)),
            );
            await tester.pump(const Duration(milliseconds: 50));
          }
          await tester.pumpAndSettle();
          expect(find.text(libelle), findsOneWidget);
        }

        await tester.tap(find.text('ENREGISTRER'));
        await attendre('COPIER LE LIEN');
        expect(invitations, 1);
        expect(affectations, 0);
        expect(
          GestionEmployes.liste.singleWhere((e) => e.id == 'nouveau').groupeId,
          'groupe-a',
        );
        expect(copie, isNull);
        expect(find.text(lienTest), findsNothing);
        await tester.tap(find.text('COPIER LE LIEN'));
        await tester.pumpAndSettle();
        expect(copie, lienTest);
        expect(find.text('Lien d’invitation'), findsNothing);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  testWidgets('modifie le rôle et le groupe ensemble et permet de réessayer', (
    tester,
  ) async {
    invitationManuelle = true;
    echecModificationGroupe = true;
    modificationsGroupe.clear();
    final employe = Employe(
      id: 'existant',
      prenom: 'Alice',
      nom: 'Martin',
      email: 'test@example.invalid',
      role: 'VENDEUR',
      actif: true,
      dateEntree: '2026-01-01',
    );
    addTearDown(() {
      invitationManuelle = false;
      echecModificationGroupe = false;
      modificationsGroupe.clear();
    });
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    final dynamic proprietaire = tester.state(find.byType(ProprietairePage));
    unawaited(proprietaire.employe(employe) as Future<void>);
    await tester.pumpAndSettle();
    await tester.tap(find.text('VENDEUR').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('GESTIONNAIRE').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('employe-groupe')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Impossible d’enregistrer'), findsOneWidget);
    expect(employe.role, 'VENDEUR');
    expect(employe.groupeId, isNull);
    expect(modificationsGroupe, hasLength(1));
    expect(modificationsGroupe.single['p_role'], 'GESTIONNAIRE');
    expect(modificationsGroupe.single['p_groupe_id'], 'groupe-a');

    echecModificationGroupe = false;
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(modificationsGroupe, hasLength(2));
    expect(employe.role, 'GESTIONNAIRE');
    expect(employe.groupeId, 'groupe-a');
    expect(find.text('Modifier Alice'), findsNothing);
  });
}
