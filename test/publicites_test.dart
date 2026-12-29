import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/elements_import_manquants.dart';
import 'package:divina_shopping/galerie_articles.dart';
import 'package:divina_shopping/photo_commande.dart';
import 'package:divina_shopping/publicites.dart';
import 'package:divina_shopping/supabase_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

class _SelecteurPhotosTest extends ImagePickerPlatform {
  _SelecteurPhotosTest(this.photos);
  final List<XFile> photos;

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => photos;
}

class _EnregistreurPhotosTest extends FilePickerPlatform {
  final nomsFichiers = <String>[];
  final typesMimes = <String>[];
  final photos = <Uint8List>[];
  bool retournerNull = false;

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
    nomsFichiers.add(fileName);
    typesMimes.add(mimeType);
    photos.add(bytes);
    return retournerNull ? null : Uri.parse('file:///downloads/$fileName');
  }
}

class _PartagePubliciteTest extends SharePlatform {
  ShareParams? params;

  @override
  Future<ShareResult> share(ShareParams params) async {
    this.params = params;
    return ShareResult.unavailable;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final partage = _PartagePubliciteTest();
  late SharePlatform anciennePlateforme;
  final photoPubliciteTest = img.Image(width: 64, height: 64);
  img.fill(photoPubliciteTest, color: img.ColorRgb8(90, 120, 160));
  final octetsPhotoPubliciteTest = Uint8List.fromList(
    img.encodeJpg(photoPubliciteTest),
  );
  var role = 'PROPRIETAIRE';
  var supprimee = false;
  var autoriserSuppression = true;
  final assignations = <Map<String, dynamic>>[];
  final creations = <Map<String, dynamic>>[];
  final enregistrements = <Map<String, dynamic>>[];
  final photosImportees = <String>[];
  final demandesCodes = <Map<String, dynamic>>[];
  var refuserEnregistrement = false;
  var nombreCommandes = 7;
  var refuserComptage = false;
  var codesPublicite = ['A'];
  const utilisateur = '00000000-0000-4000-8000-000000000101';
  const employeId = '00000000-0000-4000-8000-000000000201';
  String? assignee = employeId;
  var createurId = employeId;
  var nomGestionnaire = 'Test';
  var elementsManquants = <Map<String, dynamic>>[];
  String? cheminPhotoSelectionneePublicite;
  var lienPublicActif = false;
  final employe = {
    'id': employeId,
    'prenom': 'Alice',
    'nom': 'Test',
    'email': 'test@example.invalid',
    'role': role,
    'actif': true,
    'date_entree': '',
  };

  setUpAll(() async {
    anciennePlateforme = SharePlatform.instance;
    SharePlatform.instance = partage;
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
            '/storage/v1/object/divina-images/photo-publicite-test.jpg') {
          return http.Response.bytes(
            octetsPhotoPubliciteTest,
            200,
            request: request,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_articles_localisation') {
          final code = request.url.queryParameters['code'];
          return http.Response(
            jsonEncode([
              for (final produit in Donnees.produits)
                if (code == 'eq.${produit.code}')
                  {
                    'code': produit.code,
                    'nom': produit.nom,
                    'prix_vente': produit.prixVente,
                    'quantite': produit.stock,
                    'categorie': produit.categorie,
                    'prix_achat': produit.prixAchat,
                  },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        const prefix = '/storage/v1/object/photos-publicites-import/';
        if (request.url.path.startsWith(prefix) && request.method == 'POST') {
          final chemin = request.url.path.substring(prefix.length);
          photosImportees.add(chemin);
          return http.Response(
            jsonEncode({'Key': 'photos-publicites-import/$chemin'}),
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
        Object? response;
        switch (request.url.path) {
          case '/rest/v1/rpc/rechercher_article_scan_vente':
            final code = (jsonDecode(request.body) as Map)['p_code'];
            response = [
              for (final produit in Donnees.produits)
                if (produit.code == code)
                  {
                    'code': produit.code,
                    'nom': produit.nom,
                    'prix_vente': produit.prixVente,
                    'quantite': produit.stock,
                    'categorie': produit.categorie,
                    'actif': true,
                    'supprime_definitivement': false,
                  },
            ];
          case '/rest/v1/rpc/obtenir_groupes_entites':
            response = [];
          case '/rest/v1/rpc/get_remises_articles':
            response = [];
          case '/rest/v1/rpc/get_demandes_code_barres_articles':
            response = demandesCodes;
          case '/rest/v1/rpc/get_photos_article':
            response = [
              {'chemin': 'https://example.invalid/1.jpg', 'principale': true},
              {'chemin': 'https://example.invalid/2.jpg', 'principale': false},
            ];
          case '/rest/v1/articles':
            response = [
              {
                'code': 'A',
                'photos_articles': [
                  {'count': 12},
                ],
              },
            ];
          case '/auth/v1/token':
            final payload = base64Url
                .encode(
                  utf8.encode(
                    jsonEncode({
                      'sub': utilisateur,
                      'exp':
                          DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                    }),
                  ),
                )
                .replaceAll('=', '');
            response = {
              'access_token': 'eyJhbGciOiJub25lIn0.$payload.test',
              'refresh_token': 'refresh-token',
              'token_type': 'bearer',
              'expires_in': 3600,
              'user': {
                'id': utilisateur,
                'aud': 'authenticated',
                'role': 'authenticated',
                'app_metadata': <String, dynamic>{},
                'user_metadata': <String, dynamic>{},
                'created_at': '2026-01-01T00:00:00Z',
              },
            };
          case '/rest/v1/employes':
            employe['role'] = role;
            response = request.url.queryParameters.containsKey('auth_user_id')
                ? employe
                : [
                    employe,
                    {
                      ...employe,
                      'id': '00000000-0000-4000-8000-000000000202',
                      'nom': 'Test',
                      'prenom': 'Bob',
                      'role': 'GESTIONNAIRE',
                    },
                  ];
          case '/rest/v1/rpc/get_gestionnaires_pour_commande':
            response = [
              {'id': employeId, 'prenom': 'Alice', 'nom': 'Test'},
              {
                'id': '00000000-0000-4000-8000-000000000202',
                'prenom': 'Bob',
                'nom': 'Test',
              },
            ];
          case '/rest/v1/publicites':
            if (request.method == 'DELETE') {
              supprimee = autoriserSuppression;
              response = supprimee
                  ? [
                      {'id': 'pub1'},
                    ]
                  : [];
            } else {
              response = supprimee
                  ? []
                  : [
                      {
                        'id': 'pub1',
                        'nom': 'Publicité test',
                        'nom_client': 'Client publicité',
                        'cree_par': createurId,
                        'assigned_to': assignee,
                        'elements_import_manquants': elementsManquants,
                        'employes': {'prenom': 'Alice', 'nom': 'Test'},
                        'publicite_articles': [
                          for (
                            var index = 0;
                            index < codesPublicite.length;
                            index++
                          )
                            {
                              'article_code': codesPublicite[index],
                              'selection_order': index,
                              if (cheminPhotoSelectionneePublicite != null)
                                'photo_publicite':
                                    cheminPhotoSelectionneePublicite,
                            },
                        ],
                      },
                    ];
            }
          case '/rest/v1/rpc/get_noms_gestionnaires_publicites':
            response = assignee == null
                ? []
                : [
                    {
                      'publicite_id': 'pub1',
                      'nom': nomGestionnaire,
                      'prenom': assignee == employeId ? 'Alice' : 'Bob',
                    },
                  ];
          case '/rest/v1/rpc/assigner_publicite':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            assignations.add(params);
            assignee = params['p_gestionnaire_id'] as String;
            response = null;
          case '/rest/v1/rpc/marquer_publicite_exportee':
            response = null;
          case '/rest/v1/rpc/get_lien_publicite_recu':
            response = lienPublicActif
                ? {'actif': true, 'jeton': 'a' * 64}
                : null;
          case '/rest/v1/rpc/resume_demandes_publicites':
            response = [];
          case '/rest/v1/rpc/enregistrer_publicite':
            enregistrements.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            if (refuserEnregistrement) {
              return http.Response(
                '{"message":"Enregistrement refusé"}',
                400,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            response = 'pub1';
          case '/rest/v1/rpc/creer_commande_avec_paiement':
            creations.add(jsonDecode(request.body) as Map<String, dynamic>);
            response = {
              'id': 'commande',
              'reference': 'CV-TEST',
              'statut': 'EN_ATTENTE',
            };
          case '/rest/v1/rpc/count_commandes_vente_by_publicite':
            if (refuserComptage) {
              return http.Response(
                '{"message":"Comptage indisponible"}',
                400,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            response = nombreCommandes;
          case '/rest/v1/rpc/get_commandes_vente_by_publicite':
            response = [
              for (final (id, statut) in [
                ('cmd-a', 'EN_ATTENTE'),
                ('cmd-b', 'LIVREE'),
                ('cmd-c', 'ANNULEE'),
                ('cmd-d', 'REJETEE'),
                ('cmd-e', 'EN_PREPARATION'),
                ('cmd-f', 'RETOURNEE'),
                ('cmd-g', 'EN_LIVRAISON'),
              ])
                {
                  'id': id,
                  'reference': id,
                  'statut': statut,
                  'client_nom': 'Client publicité',
                  'total': 900,
                  'cree_le': '2026-01-01T10:00:00Z',
                },
            ];
          case '/rest/v1/commandes_vente':
            final id = request.url.queryParameters['id']!.substring(3);
            response = {
              'id': id,
              'reference': id,
              'client': 'Client publicité',
              'statut': switch (id) {
                'cmd-a' => 'EN_ATTENTE',
                'cmd-b' => 'LIVREE',
                'cmd-g' => 'EN_LIVRAISON',
                'cmd-paiement' => 'A_VALIDER',
                _ => 'ANNULEE',
              },
              if (id == 'cmd-paiement' &&
                  (request.url.queryParameters['select'] ?? '')
                      .split(',')
                      .map((v) => v.trim())
                      .contains('paiement'))
                'paiement': 'MOMO',
              'total': 900,
            };
          case '/rest/v1/commandes_vente_lignes':
            response = [];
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
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'test@example.invalid',
      password: 'test-password',
    );
  });

  setUp(() {
    partage.params = null;
    photosImportees.clear();
    demandesCodes.clear();
    role = 'PROPRIETAIRE';
    supprimee = false;
    autoriserSuppression = true;
    assignee = employeId;
    createurId = employeId;
    nomGestionnaire = 'Test';
    elementsManquants = [];
    assignations.clear();
    creations.clear();
    enregistrements.clear();
    refuserEnregistrement = false;
    nombreCommandes = 7;
    refuserComptage = false;
    codesPublicite = ['A'];
    cheminPhotoSelectionneePublicite = null;
    lienPublicActif = false;
    GestionEmployes.liste = [];
  });

  tearDownAll(() => SharePlatform.instance = anciennePlateforme);

  testWidgets('éditeur publicitaire reste visible avec le clavier ouvert', (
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
      const MaterialApp(home: PubliciteEditeurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();

    final champNom = find.byType(TextField).first;
    await tester.tap(champNom);
    await tester.pump();
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    await tester.pumpAndSettle();

    expect(tester.getRect(champNom).bottom, lessThan(530));
    expect(find.text('ENREGISTRER'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les articles publicitaires affichent leurs alertes', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    demandesCodes.add({
      'article_code': 'A',
      'demande_id': 'demande-1',
      'demandeur_nom': 'Alice',
    });

    await tester.pumpWidget(
      const MaterialApp(home: PubliciteEditeurPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Stock faible : 2 article(s)'), findsOneWidget);
    expect(find.text('Nouveau code-barres demandé par Alice'), findsOneWidget);
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
  });

  testWidgets('le bon publicitaire affiche les alertes des articles', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    demandesCodes.add({
      'article_code': 'A',
      'demande_id': 'demande-1',
      'demandeur_nom': 'Alice',
    });

    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commande'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Stock faible : 2 article(s)'), findsOneWidget);
    expect(find.text('Nouveau code-barres demandé par Alice'), findsOneWidget);
  });

  testWidgets('la commande reçoit les éléments non importés de la publicité', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    elementsManquants = [
      {
        'id': 'export-A',
        'type': 'photoNonExportee',
        'libelle': 'Article test',
        'code': 'A',
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CRÉER COMMANDE'));
    await tester.pumpAndSettle();
    final formulaire = tester.widget<NouvelleCommandeVentePage>(
      find.byType(NouvelleCommandeVentePage),
    );
    expect(formulaire.elementsManquantsInitiaux.single.code, 'A');
    expect(find.text('Photo non exportée'), findsOneWidget);
    expect(
      find.text('Autoriser la commande malgré les éléments non importés'),
      findsOneWidget,
    );
    final scroll = find
        .descendant(
          of: find.byType(NouvelleCommandeVentePage),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('CRÉER ET ENVOYER POUR LIVRAISON'),
      200,
      scrollable: scroll,
    );
    await tester.tap(find.text('CRÉER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    expect(creations, isEmpty);
    expect(
      find.textContaining('Résolvez ou supprimez les éléments en rouge'),
      findsWidgets,
    );
    await tester.scrollUntilVisible(
      find.text('Autoriser la commande malgré les éléments non importés'),
      -200,
      scrollable: scroll,
    );
    await tester.drag(scroll, const Offset(0, 100));
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Autoriser la commande malgré les éléments non importés'),
    );
    await tester.pumpAndSettle();
    final confirmation = tester.widget<CheckboxListTile>(
      find.widgetWithText(
        CheckboxListTile,
        'Autoriser la commande malgré les éléments non importés',
      ),
    );
    expect(confirmation.value, isTrue);
  });

  testWidgets('une publicité ne transfère pas ses articles absents', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('A', 'Premier', 900, 10, 'Divers', 400),
      Produit('B', 'Second', 500, 10, 'Divers', 200),
    ];
    codesPublicite = ['A', 'B'];
    elementsManquants = [
      {
        'id': 'absent-B',
        'type': 'articleAbsentSelection',
        'libelle': 'Second',
        'code': 'B',
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CRÉER COMMANDE'));
    await tester.pumpAndSettle();
    expect(find.text('Code A'), findsOneWidget);
    expect(find.text('Code B'), findsNothing);
    expect(find.text('Article absent des photos importées'), findsOneWidget);
  });

  for (final associer in [false, true]) {
    testWidgets(
      associer
          ? 'un article absent reste exclu sans association de photo'
          : 'la commande autorisée exclut les articles absents des photos',
      (tester) async {
        final anciensProduits = Donnees.produits;
        addTearDown(() => Donnees.produits = anciensProduits);
        Donnees.produits = [
          Produit('A', 'Premier', 900, 10, 'Divers', 400),
          Produit('B', 'Second', 500, 10, 'Divers', 200),
        ];
        await tester.pumpWidget(
          const MaterialApp(
            home: NouvelleCommandeVentePage(
              role: 'VENDEUR',
              quantitesInitiales: {'A': 2, 'B': 3},
              elementsManquantsInitiaux: [
                ElementImportManquant(
                  id: 'absent-B',
                  type: TypeElementManquant.articleAbsentSelection,
                  libelle: 'Second',
                  code: 'B',
                ),
              ],
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Code A'), findsOneWidget);
        expect(find.text('Code B'), findsNothing);

        final scroll = find.byType(Scrollable).first;
        if (!associer) {
          await tester.scrollUntilVisible(
            find.text('SOUMETTRE POUR VALIDATION'),
            200,
            scrollable: scroll,
          );
          await tester.ensureVisible(find.text('SOUMETTRE POUR VALIDATION'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('SOUMETTRE POUR VALIDATION'));
          await tester.pumpAndSettle();
          expect(creations, isEmpty);
          expect(find.textContaining('Résolvez ou supprimez'), findsWidgets);
          ScaffoldMessenger.of(
            tester.element(find.byType(NouvelleCommandeVentePage)),
          ).hideCurrentSnackBar();
          await tester.pumpAndSettle();
        }
        await tester.scrollUntilVisible(
          find.text('TOTAL FIXE'),
          associer ? 200 : -200,
          scrollable: scroll,
        );
        expect(find.text('1800 FCFA'), findsWidgets);
        await tester.scrollUntilVisible(
          find.text('Article absent des photos importées'),
          -200,
          scrollable: scroll,
        );
        if (associer) {
          await tester.tap(find.byTooltip('Associer manuellement'));
          await tester.pumpAndSettle();
          expect(
            find.text('Article absent des photos importées'),
            findsOneWidget,
          );
          expect(
            find.text(
              'Associez une photo non associée à cet article pour le confirmer.',
            ),
            findsWidgets,
          );
          ScaffoldMessenger.of(
            tester.element(find.byType(NouvelleCommandeVentePage)),
          ).hideCurrentSnackBar();
        }
        await tester.tap(
          find.text('Autoriser la commande malgré les éléments non importés'),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('Nom du client *'),
          -200,
          scrollable: scroll,
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Nom du client *'),
          'Client test',
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Adresse de livraison *'),
          'Adresse test',
        );
        await tester.scrollUntilVisible(
          find.text('SOUMETTRE POUR VALIDATION'),
          200,
          scrollable: scroll,
        );
        await tester.ensureVisible(find.text('SOUMETTRE POUR VALIDATION'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('SOUMETTRE POUR VALIDATION'));
        await tester.pumpAndSettle();
        expect(creations, hasLength(1));
        final lignes = (creations.single['p_lignes'] as List)
            .cast<Map<String, dynamic>>();
        expect(lignes.map((ligne) => ligne['code']), ['A']);
      },
    );
  }

  testWidgets('conserve le paiement choisi après création de commande', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Premier', 900, 10, 'Divers', 400)];
    await tester.pumpWidget(
      const MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'PROPRIETAIRE',
          quantitesInitiales: {'A': 1},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Nom du client *'),
      200,
      scrollable: scroll,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nom du client *'),
      'Client',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Adresse de livraison *'),
      'Adresse',
    );
    await tester.scrollUntilVisible(
      find.text('Mode de paiement'),
      200,
      scrollable: scroll,
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mobile Money').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Bob Test'),
      200,
      scrollable: scroll,
    );
    await tester.tap(find.text('Bob Test'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('CRÉER ET ENVOYER POUR LIVRAISON'),
      200,
      scrollable: scroll,
    );
    await tester.tap(find.text('CRÉER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    expect(creations, hasLength(1));
    expect(creations.single['p_paiement'], 'MOMO');
    final detail = tester.widget<DetailCommandeVentePage>(
      find.byType(DetailCommandeVentePage),
    );
    expect(detail.commande['paiement'], 'MOMO');
    await tester.scrollUntilVisible(
      find.text('Mode de paiement : Mobile Money'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Mode de paiement : Mobile Money'), findsOneWidget);
  });

  testWidgets('préremplit le paiement enregistré à la réouverture', (
    tester,
  ) async {
    final commande = await Supa.getCommandeVente('cmd-paiement');
    expect(commande['paiement'], 'MOMO');
    await tester.pumpWidget(
      MaterialApp(
        home: DetailCommandeVentePage(commande: commande, role: 'PROPRIETAIRE'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Mode de paiement *'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.widgetWithText(
              DropdownButtonFormField<String>,
              'Mode de paiement *',
            ),
          )
          .initialValue,
      'MOMO',
    );
  });

  testWidgets('refuse une commande ne contenant que des articles absents', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('B', 'Second', 500, 10, 'Divers', 200)];
    await tester.pumpWidget(
      const MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          clientInitial: 'Client',
          quantitesInitiales: {'B': 1},
          elementsManquantsInitiaux: [
            ElementImportManquant(
              id: 'absent-B',
              type: TypeElementManquant.articleAbsentSelection,
              libelle: 'Second',
              code: 'B',
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Code B'), findsNothing);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Adresse de livraison *'),
      'Adresse test',
    );
    final scroll = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Autoriser la commande malgré les éléments non importés'),
      200,
      scrollable: scroll,
    );
    await tester.tap(
      find.text('Autoriser la commande malgré les éléments non importés'),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('SOUMETTRE POUR VALIDATION'),
      200,
      scrollable: scroll,
    );
    await tester.ensureVisible(find.text('SOUMETTRE POUR VALIDATION'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOUMETTRE POUR VALIDATION'));
    await tester.pumpAndSettle();
    expect(creations, isEmpty);
    expect(find.textContaining('Ajoutez un article'), findsWidgets);
  });

  testWidgets('la publicité montre la photo et le code des articles absents', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit(
        'A',
        'Article test',
        900,
        2,
        'Divers',
        400,
        imageUrl: 'https://example.invalid/article.jpg',
      ),
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: PubliciteEditeurPage(
          elementsInitiaux: [
            ElementImportManquant(
              id: 'absent-A',
              type: TypeElementManquant.articleAbsentSelection,
              libelle: 'Article test',
              code: 'A',
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final carteAbsente = find.ancestor(
      of: find.text('Article absent des photos importées'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(of: carteAbsente, matching: find.text('Code-barres : A')),
      findsOneWidget,
    );
    final imageAbsente = tester.widget<ArticleImage>(
      find.descendant(of: carteAbsente, matching: find.byType(ArticleImage)),
    );
    expect(imageAbsente.code, 'A');
    expect(imageAbsente.chemin, 'https://example.invalid/article.jpg');
    final indicateur = tester.widget<Icon>(
      find.descendant(of: carteAbsente, matching: find.byIcon(Icons.cancel)),
    );
    expect(indicateur.color, Colors.red.shade800);
    await tester.tap(find.byTooltip('Associer manuellement'));
    await tester.pumpAndSettle();
    expect(find.text('Article absent des photos importées'), findsOneWidget);
    expect(
      find.text(
        'Associez une photo non associée à cet article pour le confirmer.',
      ),
      findsOneWidget,
    );
    ScaffoldMessenger.of(
      tester.element(find.byType(PubliciteEditeurPage)),
    ).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Article test'));
    await tester.pumpAndSettle();
    expect(find.text('Article absent des photos importées'), findsOneWidget);
  });

  testWidgets('un article déjà sélectionné et reconnu ne devient pas absent', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final ancienSelecteur = ImagePickerPlatform.instance;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      ImagePickerPlatform.instance = ancienSelecteur;
    });
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    final photo = photoAvecCodeBarres(
      Uint8List.fromList(img.encodeJpg(image)),
      '123',
    );
    ImagePickerPlatform.instance = _SelecteurPhotosTest([
      XFile.fromData(photo, name: 'client.jpg'),
      XFile.fromData(photo, name: 'client-2.jpg'),
    ]);
    await tester.pumpWidget(
      const MaterialApp(
        home: PubliciteEditeurPage(codesInitiaux: ['123', '456']),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Importer plusieurs photos'));
      for (var essai = 0; essai < 120; essai++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 20));
        if (find.text('Code-barres : 456').evaluate().isNotEmpty) return;
      }
      throw StateError('Le traitement photo ne s’est pas terminé.');
    });
    await tester.pumpAndSettle();
    expect(find.text('Code-barres : 123'), findsOneWidget);
    expect(find.text('Article absent des photos importées'), findsOneWidget);
    final carteAbsente = find.ancestor(
      of: find.text('Article absent des photos importées'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: carteAbsente,
        matching: find.text('Code-barres : 456'),
      ),
      findsOneWidget,
    );
    expect(find.text('Photo non associée à un article'), findsOneWidget);
    await tester.tap(find.byTooltip('Associer manuellement').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Premier').last);
    await tester.pumpAndSettle();
    expect(find.text('Photo non associée à un article'), findsNothing);
    await tester.tap(find.text('ENREGISTRER').first);
    await tester.pumpAndSettle();
    expect(photosImportees, hasLength(2));
    expect(
      (enregistrements.first['p_elements_import_manquants'] as List).any(
        (element) =>
            element['type'] == 'articleAbsentSelection' &&
            element['code'] == '123',
      ),
      isTrue,
    );
    final photos = enregistrements.last['p_photos_client_associees'] as List;
    expect(photos, hasLength(2));
    expect(photos.every((photo) => photo['code'] == '123'), isTrue);
    expect(
      photos.map((photo) => photo['photo']).toSet(),
      photosImportees.toSet(),
    );
  });

  testWidgets('un nouvel import conserve les associations précédentes', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final ancienSelecteur = ImagePickerPlatform.instance;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      ImagePickerPlatform.instance = ancienSelecteur;
    });
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    final photo = photoAvecCodeBarres(
      Uint8List.fromList(img.encodeJpg(image)),
      '456',
    );
    ImagePickerPlatform.instance = _SelecteurPhotosTest([
      XFile.fromData(photo, name: 'client.jpg'),
    ]);
    await tester.pumpWidget(
      const MaterialApp(
        home: PubliciteEditeurPage(
          codesInitiaux: ['123', '456'],
          photosClientInitiales: [
            PhotoClientAssociee(code: '123', photo: 'pub/ancienne.jpg'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Importer plusieurs photos'));
      for (var essai = 0; essai < 120; essai++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        await tester.pump(const Duration(milliseconds: 20));
        if (tester
                .widget<IconButton>(
                  find.ancestor(
                    of: find.byTooltip('Importer plusieurs photos'),
                    matching: find.byType(IconButton),
                  ),
                )
                .onPressed !=
            null) {
          return;
        }
      }
      throw StateError('Le traitement photo ne s’est pas terminé.');
    });
    await tester.pumpAndSettle();
    expect(find.text('Article absent des photos importées'), findsNothing);
  });

  testWidgets('un article absent du catalogue garde son code et un aperçu', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeElementsImportManquants(
            catalogue: const [],
            elements: const [
              ElementImportManquant(
                id: 'absent-B',
                type: TypeElementManquant.articleAbsentSelection,
                libelle: 'Article indisponible',
                code: 'B',
              ),
            ],
            onSupprimer: (_) {},
            onAssocier: (_) {},
            onScanner: (_) {},
          ),
        ),
      ),
    );
    expect(find.text('Code-barres : B'), findsOneWidget);
    final image = tester.widget<ArticleImage>(find.byType(ArticleImage));
    expect(image.code, 'B');
    expect(image.chemin, isNull);
  });

  testWidgets('la publicité transmet le client et le rôle au formulaire', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    for (final profil in ['PROPRIETAIRE', 'GESTIONNAIRE']) {
      role = profil;
      await tester.pumpWidget(
        MaterialApp(key: UniqueKey(), home: const PublicitesPage()),
      );
      await tester.pumpAndSettle();
      expect(find.text('Créée par Alice Test'), findsOneWidget);
      expect(find.text('Assignée à : Test Alice'), findsOneWidget);
      await tester.tap(find.byTooltip('Plus d’actions'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Commande'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CRÉER COMMANDE'));
      await tester.pumpAndSettle();
      final formulaire = tester.widget<NouvelleCommandeVentePage>(
        find.byType(NouvelleCommandeVentePage),
      );
      expect(formulaire.role, profil);
      expect(formulaire.clientInitial, 'Client publicité');
      expect(formulaire.quantitesInitiales, {'A': 1});
      final defilementFormulaire = find
          .descendant(
            of: find.byType(NouvelleCommandeVentePage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Adresse de livraison *'),
        'Adresse test',
      );
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      if (profil == 'PROPRIETAIRE') {
        await tester.scrollUntilVisible(
          find.text('Mode de paiement'),
          250,
          scrollable: defilementFormulaire,
        );
        final champ = tester.widget<DropdownButtonFormField<String>>(
          find.byType(DropdownButtonFormField<String>),
        );
        expect(champ.onChanged, isNotNull);
      } else {
        expect(find.text('Mode de paiement'), findsNothing);
      }
      if (profil == 'GESTIONNAIRE') {
        await tester.scrollUntilVisible(
          find.text('Alice Test'),
          250,
          scrollable: defilementFormulaire,
        );
        await tester.ensureVisible(find.text('Alice Test'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Alice Test'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Bob Test'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Bob Test'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('SOUMETTRE POUR VALIDATION'),
          250,
          scrollable: defilementFormulaire,
        );
        await tester.ensureVisible(find.text('SOUMETTRE POUR VALIDATION'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('SOUMETTRE POUR VALIDATION'));
        await tester.pumpAndSettle();
        expect(creations.single['p_publicite_id'], 'pub1');
        expect(creations.single['p_paiement'], isNull);
        expect(creations.single['p_assignees'], [
          '00000000-0000-4000-8000-000000000202',
        ]);
        expect((creations.single['p_lignes'] as List).single['code'], 'A');
      }
    }
  });

  testWidgets('affiche et assigne le nom complet sans perdre son identité', (
    tester,
  ) async {
    assignee = null;
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    expect(find.text('Assignée à : Non assignée'), findsOneWidget);
    await tester.tap(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Assigner'));
    await tester.pumpAndSettle();
    expect(find.text('Test Bob'), findsOneWidget);
    await tester.tap(find.text('Test Bob'));
    await tester.pumpAndSettle();
    expect(
      assignations.single['p_gestionnaire_id'],
      '00000000-0000-4000-8000-000000000202',
    );
    expect(find.text('Assignée à : Test Bob'), findsOneWidget);
    await tester.tap(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    expect(find.text('Désassigner'), findsOneWidget);
  });

  testWidgets('supprime réellement et recharge la liste', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(supprimee, isTrue);
    expect(find.text('Publicité test'), findsNothing);
    await tester.pumpWidget(
      MaterialApp(key: UniqueKey(), home: const PublicitesPage()),
    );
    await tester.pumpAndSettle();
    expect(find.text('Publicité test'), findsNothing);
  });

  testWidgets('garde le nom complet lisible sur mobile', (tester) async {
    nomGestionnaire = 'Gestionnaire Avec Un Nom Vraiment Très Long';
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    final texte = tester.widget<Text>(
      find.text('Assignée à : $nomGestionnaire Alice'),
    );
    expect(texte.maxLines, isNull);
    expect(texte.overflow, isNot(TextOverflow.ellipsis));
  });

  testWidgets('ne propose pas de supprimer une publicité seulement assignée', (
    tester,
  ) async {
    role = 'GESTIONNAIRE';
    createurId = 'un-autre-createur';
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    expect(find.text('Commande'), findsOneWidget);
    expect(find.text('Assigner'), findsNothing);
    expect(find.text('Désassigner'), findsNothing);
    expect(find.text('Supprimer'), findsNothing);
  });

  testWidgets('propose Publier dans la page de modification', (tester) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voir / Modifier'));
    await tester.pumpAndSettle();
    expect(find.text('PUBLIER (1)'), findsOneWidget);
    expect(find.textContaining('EXPORTER ('), findsNothing);
    await tester.tap(find.text('PUBLIER (1)'));
    await tester.pumpAndSettle();
    expect(find.text('Le lien public'), findsOneWidget);
    await tester.tap(find.text('Les photos de la publicité'));
    await tester.pumpAndSettle();
    expect(find.text('Enregistrer les photos'), findsOneWidget);
    expect(find.text('Partager les photos'), findsOneWidget);
  });

  testWidgets('enregistre avant de proposer la publication', (tester) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Créer une publicité'));
    await tester.pumpAndSettle();
    expect(find.text('ENREGISTRER'), findsOneWidget);
    expect(find.textContaining('PUBLIER ('), findsNothing);
    await tester.tap(find.text('Article test'));
    await tester.pumpAndSettle();

    refuserEnregistrement = true;
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Action impossible'), findsOneWidget);
    expect(find.textContaining('PUBLIER ('), findsNothing);

    ScaffoldMessenger.of(
      tester.element(find.byType(PubliciteEditeurPage)),
    ).hideCurrentSnackBar();
    await tester.pumpAndSettle();
    refuserEnregistrement = false;
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(enregistrements, hasLength(2));
    expect(enregistrements.last['p_id'], isNull);
    expect(enregistrements.last['p_codes'], ['A']);
    expect(enregistrements.last['p_exportee'], isFalse);
    expect(find.byType(PublicitesPage), findsOneWidget);
    expect(find.text('Publier'), findsOneWidget);
  });

  testWidgets('partage les photos sélectionnées ou le lien séparément', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final ancienSelecteur = FilePickerPlatform.instance;
    final enregistreur = _EnregistreurPhotosTest();
    Donnees.produits = [
      Produit('A', 'Article A', 900, 2, 'Divers', 400),
      Produit('B', 'Article B', 900, 2, 'Divers', 400),
      Produit('C', 'Article hors publicité', 900, 2, 'Divers', 400),
    ];
    codesPublicite = ['A', 'B'];
    cheminPhotoSelectionneePublicite = 'photo-publicite-test.jpg';
    lienPublicActif = true;
    FilePickerPlatform.instance = enregistreur;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      FilePickerPlatform.instance = ancienSelecteur;
    });

    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager'));
    await tester.pumpAndSettle();
    expect(find.text('Enregistrer les photos'), findsOneWidget);
    expect(find.text('Partager les photos'), findsOneWidget);
    expect(find.text('Partager le lien public'), findsOneWidget);
    await tester.tap(find.text('Enregistrer les photos'));
    await tester.pumpAndSettle();
    expect(enregistreur.nomsFichiers, ['A.jpg', 'B.jpg']);
    expect(enregistreur.typesMimes, ['image/jpeg', 'image/jpeg']);
    expect(enregistreur.photos, [
      photoPubliciteAvecCodeBarres(octetsPhotoPubliciteTest, 'A'),
      photoPubliciteAvecCodeBarres(octetsPhotoPubliciteTest, 'B'),
    ]);

    await tester.tap(find.byTooltip('Partager'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Partager les photos'));
    await tester.pumpAndSettle();
    expect(partage.params?.fileNameOverrides, ['A.jpg', 'B.jpg']);
    expect(partage.params?.files, hasLength(2));

    await tester.tap(find.byTooltip('Partager'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Partager le lien public'));
    await tester.pumpAndSettle();
    expect(partage.params?.text, contains('a' * 64));
    expect(partage.params?.files, isNull);
  });

  testWidgets('désactive le partage du lien non publié', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager'));
    await tester.pumpAndSettle();
    final option = tester.widget<ListTile>(
      find.ancestor(
        of: find.text('Partager le lien public'),
        matching: find.byType(ListTile),
      ),
    );
    expect(option.enabled, isFalse);
    expect(
      find.text('Publiez la publicité pour activer le lien'),
      findsOneWidget,
    );
  });

  testWidgets('poste le lien avec un message modifiable', (tester) async {
    lienPublicActif = true;

    await tester.pumpWidget(
      const MaterialApp(
        home: PubliciteEditeurPage(
          id: 'pub1',
          nomInitial: 'Sélection',
          role: 'PROPRIETAIRE',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Poster'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField),
      'Découvrez nos nouveautés !',
    );
    await tester.tap(find.text('Choisir une application'));
    await tester.pumpAndSettle();
    expect(partage.params?.text, contains('Découvrez nos nouveautés !'));
    expect(partage.params?.text, contains('a' * 64));
    expect(partage.params?.files, isNull);
  });

  testWidgets('enregistre séparément les photos avec codes-barres', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final ancienSelecteur = FilePickerPlatform.instance;
    final enregistreur = _EnregistreurPhotosTest();
    Donnees.produits = [
      Produit('A', 'Article test A', 900, 2, 'Divers', 400),
      Produit('B', 'Article test B', 900, 2, 'Divers', 400),
    ];
    codesPublicite = ['A', 'B'];
    cheminPhotoSelectionneePublicite = 'photo-publicite-test.jpg';
    FilePickerPlatform.instance = enregistreur;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      cheminPhotoSelectionneePublicite = null;
      FilePickerPlatform.instance = ancienSelecteur;
    });

    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager'));
    await tester.pumpAndSettle();
    expect(find.text('Partager les photos'), findsOneWidget);
    await tester.tap(find.text('Enregistrer les photos'));
    await tester.pumpAndSettle();

    expect(enregistreur.nomsFichiers, ['A.jpg', 'B.jpg']);
    expect(enregistreur.typesMimes, ['image/jpeg', 'image/jpeg']);
    expect(enregistreur.photos, hasLength(2));
    expect(
      enregistreur.photos[0],
      photoPubliciteAvecCodeBarres(octetsPhotoPubliciteTest, 'A'),
    );
    expect(
      enregistreur.photos[1],
      photoPubliciteAvecCodeBarres(octetsPhotoPubliciteTest, 'B'),
    );
    expect(find.textContaining('Photos enregistrées : 2.'), findsOneWidget);
    expect(find.text('Jamais exportée'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('partage les photos avec codes-barres', (tester) async {
    final anciensProduits = Donnees.produits;
    Donnees.produits = [Produit('A', 'Article test A', 900, 2, 'Divers', 400)];
    cheminPhotoSelectionneePublicite = 'photo-publicite-test.jpg';
    addTearDown(() {
      Donnees.produits = anciensProduits;
      cheminPhotoSelectionneePublicite = null;
    });

    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Partager les photos'));
    await tester.pumpAndSettle();

    expect(partage.params?.fileNameOverrides, ['A.jpg']);
    expect(
      await partage.params!.files!.single.readAsBytes(),
      photoPubliciteAvecCodeBarres(octetsPhotoPubliciteTest, 'A'),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('enregistre les photos depuis la page de modification', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final ancienSelecteur = FilePickerPlatform.instance;
    final enregistreur = _EnregistreurPhotosTest();
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    cheminPhotoSelectionneePublicite = 'photo-publicite-test.jpg';
    FilePickerPlatform.instance = enregistreur;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      cheminPhotoSelectionneePublicite = null;
      FilePickerPlatform.instance = ancienSelecteur;
    });

    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Modifier'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer les photos'));
    await tester.pumpAndSettle();

    expect(enregistreur.nomsFichiers, ['A.jpg']);
    expect(
      enregistreur.photos.single,
      photoPubliciteAvecCodeBarres(octetsPhotoPubliciteTest, 'A'),
    );
    expect(enregistrements, isEmpty);
    expect(find.byType(PubliciteEditeurPage), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sur le web un téléchargement sans URI est pris en compte', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final ancienSelecteur = FilePickerPlatform.instance;
    final enregistreur = _EnregistreurPhotosTest()..retournerNull = true;
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    cheminPhotoSelectionneePublicite = 'photo-publicite-test.jpg';
    FilePickerPlatform.instance = enregistreur;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      cheminPhotoSelectionneePublicite = null;
      FilePickerPlatform.instance = ancienSelecteur;
    });

    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Modifier'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enregistrer les photos'));
    await tester.pumpAndSettle();

    expect(enregistreur.nomsFichiers, ['A.jpg']);
    expect(enregistrements, isEmpty);
    expect(find.byType(PubliciteEditeurPage), findsOneWidget);
    expect(find.textContaining('Téléchargement lancé : 1.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, skip: !kIsWeb);

  testWidgets('propose Publier dans la liste des publicités', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    expect(find.text('ACTIONS'), findsNothing);
    expect(find.text('Modifier'), findsOneWidget);
    expect(find.text('Publier'), findsOneWidget);
    expect(find.byTooltip('Publier à nouveau'), findsOneWidget);
    expect(find.text('Commande'), findsNothing);
    expect(find.text('Supprimer'), findsNothing);
    expect(find.text('Exporter'), findsNothing);
    await tester.ensureVisible(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    expect(find.text('Désassigner'), findsOneWidget);
    expect(find.text('Commande'), findsOneWidget);
    expect(find.text('Supprimer'), findsOneWidget);
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    expect(find.text('Supprimer la publicité ?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('carte historique adaptée au desktop et au mobile', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1600, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    nombreCommandes = 0;
    await tester.pumpWidget(
      const MaterialApp(builder: cadreApplication, home: PublicitesPage()),
    );
    await tester.pumpAndSettle();

    final card = find.byType(Card).first;
    final cardRect = tester.getRect(card);
    expect(cardRect.width, greaterThan(1500));
    expect(cardRect.center.dx, closeTo(800, 1));
    final titre = tester.getRect(find.text('Publicité test'));
    final badge = tester.getRect(find.text('Assignée à : Test Alice'));
    expect(titre.top, closeTo(badge.top, 12));
    expect(badge.left, greaterThan(titre.right));
    expect(find.text('Commandes associées (0)'), findsOneWidget);
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(
      tester.getTopLeft(find.text('Créer une publicité')).dy,
      lessThan(cardRect.top),
    );
    expect(
      tester.getSize(find.byTooltip('Plus d’actions')).width,
      lessThan(80),
    );

    tester.view.physicalSize = const Size(375, 812);
    await tester.pumpAndSettle();
    expect(find.byType(FloatingActionButton), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Assignée à : Test Alice')).dy,
      greaterThan(tester.getTopLeft(find.text('Publicité test')).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('signale un comptage indisponible sans masquer les commandes', (
    tester,
  ) async {
    refuserComptage = true;
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    expect(find.text('Commandes associées (indisponible)'), findsOneWidget);
    await tester.tap(find.text('Commandes associées (indisponible)'));
    await tester.pumpAndSettle();
    expect(find.text('Commandes associées (7)'), findsOneWidget);
    expect(find.text('cmd-a'), findsOneWidget);
  });

  testWidgets('ouvre et parcourt la galerie sans sélectionner l’article', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    await tester.pumpWidget(const MaterialApp(home: PubliciteEditeurPage()));
    await tester.pumpAndSettle();
    expect(find.text('12 photos'), findsOneWidget);
    await tester.tap(find.byType(ArticleImage));
    await tester.pumpAndSettle();
    expect(
      tester.widget<GalerieArticlePage>(find.byType(GalerieArticlePage)).code,
      'A',
    );
    expect(
      find.text('1 / 2 · Touchez la photo pour la choisir'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    expect(
      find.text('2 / 2 · Touchez la photo pour la choisir'),
      findsOneWidget,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('ENREGISTRER'), findsOneWidget);
    expect(find.textContaining('PUBLIER ('), findsNothing);
    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, 'Article test'),
          )
          .value,
      isFalse,
    );
    await tester.tap(find.text('Article test'));
    await tester.pumpAndSettle();
    expect(find.text('ENREGISTRER'), findsOneWidget);
    expect(find.textContaining('PUBLIER ('), findsNothing);
  });

  testWidgets('enregistre la photo choisie dans la galerie pour la publicité', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    await tester.pumpWidget(const MaterialApp(home: PubliciteEditeurPage()));
    await tester.pumpAndSettle();

    await tester.tap(find.byType(ArticleImage));
    await tester.pumpAndSettle();
    expect(find.text('Choisir la photo publicitaire'), findsOneWidget);
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UTILISER CETTE PHOTO'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, 'Article test'),
          )
          .value,
      isTrue,
    );
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();

    expect(enregistrements.single['p_photos_publicite'], {
      'A': 'https://example.invalid/2.jpg',
    });
  });

  testWidgets('réinitialise la photo publicitaire avant enregistrement', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('A', 'Article test', 900, 2, 'Divers', 400)];
    await tester.pumpWidget(
      const MaterialApp(
        home: PubliciteEditeurPage(
          photosPubliciteInitiales: {'A': 'https://example.invalid/2.jpg'},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Utiliser la photo principale'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();

    expect(enregistrements.single['p_photos_publicite'], isEmpty);
  });

  testWidgets('signale une suppression non autorisée', (tester) async {
    autoriserSuppression = false;
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Plus d’actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(find.text('Publicité test'), findsOneWidget);
    expect(find.textContaining('suppression non autorisée'), findsOneWidget);
  });

  testWidgets('ouvre la commande associée quel que soit son statut', (
    tester,
  ) async {
    role = 'PROPRIETAIRE';
    await tester.pumpWidget(const MaterialApp(home: PublicitesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Commandes associées (7)'));
    await tester.pumpAndSettle();
    for (final id in ['cmd-a', 'cmd-b', 'cmd-c', 'cmd-g']) {
      await tester.ensureVisible(find.text(id));
      await tester.tap(find.text(id));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<DetailCommandeVentePage>(
              find.byType(DetailCommandeVentePage),
            )
            .commande['id'],
        id,
      );
      Navigator.of(
        tester.element(find.byType(DetailCommandeVentePage)),
      ).pop(true);
      await tester.pumpAndSettle();
    }
  });
}
