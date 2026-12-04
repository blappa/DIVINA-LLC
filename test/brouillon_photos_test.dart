import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/photo_commande.dart';
import 'package:divina_shopping/reconnaissance_photo.dart';
import 'package:divina_shopping/supabase_service.dart';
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

class _SelecteurTest extends ImagePickerPlatform {
  XFile? proposition;
  List<XFile> selection = [];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => proposition;

  @override
  Future<List<XFile>> getMultiImageWithOptions({
    MultiImagePickerOptions options = const MultiImagePickerOptions(),
  }) async => selection;
}

class _PartageTest extends SharePlatform {
  ShareParams? params;
  @override
  Future<ShareResult> share(ShareParams params) async {
    this.params = params;
    return ShareResult.unavailable;
  }
}

class _ReconnaissanceTest extends ReconnaissancePhoto {
  bool echec = false;

  @override
  Future<ResultatReconnaissancePhoto> rechercher(
    Uint8List photo,
    List<Produit> catalogue, {
    void Function(int, int)? progression,
  }) async {
    if (echec) throw Exception('Modèle indisponible');
    return ResultatReconnaissancePhoto([
      PropositionPhoto(catalogue[2], 0.9),
      PropositionPhoto(catalogue[0], 0.8),
    ], 1);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = '00000000-0000-4000-8000-000000000101';
  final selecteur = _SelecteurTest();
  final partage = _PartageTest();
  final objets = <String, Uint8List>{};
  Map<String, dynamic>? enregistrement;
  final sauvegardes = <Map<String, dynamic>>[];
  final soumissions = <Map<String, dynamic>>[];
  final creations = <Map<String, dynamic>>[];
  final photosCatalogue = <String, Uint8List>{};
  final photosTeleversees = <String>[];
  final contenusTeleverses = <String, Uint8List>{};
  var lectureCatalogueRefusee = false;
  var televersementCatalogueRefuse = false;
  var reponseCreationPerdue = false;
  bool echecSoumission = false;
  bool perteReponseSauvegarde = false;
  bool accesPhotoRefuse = false;
  int lecturesPhotos = 0;
  String? colonnesLignes;
  late Map<String, dynamic> brouillon;

  setUpAll(() async {
    ImagePickerPlatform.instance = selecteur;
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
        if (request.url.path == '/auth/v1/token') {
          final payload = base64Url
              .encode(
                utf8.encode(
                  jsonEncode({
                    'sub': id,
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
                'id': id,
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
        if (request.url.path == '/rest/v1/rpc/get_photos_article') {
          return http.Response(
            jsonEncode([
              for (final chemin in photosCatalogue.keys)
                {'chemin': chemin, 'principale': false},
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path.startsWith('/storage/v1/object/divina-images/')) {
          final chemin = request.url.path.substring(
            '/storage/v1/object/divina-images/'.length,
          );
          if (request.method == 'POST') {
            if (televersementCatalogueRefuse) {
              return http.Response(
                '{"message":"refusé"}',
                403,
                request: request,
              );
            }
            photosTeleversees.add(chemin);
            final body = request.bodyBytes;
            var debut = -1;
            var fin = -1;
            for (var i = 0; i + 1 < body.length; i++) {
              if (debut < 0 && body[i] == 0xff && body[i + 1] == 0xd8) {
                debut = i;
              }
              if (debut >= 0 && body[i] == 0xff && body[i + 1] == 0xd9) {
                fin = i + 2;
              }
            }
            if (debut < 0 || fin < 0) throw StateError('JPEG absent');
            contenusTeleverses[chemin] = Uint8List.fromList(
              body.sublist(debut, fin),
            );
            return http.Response(
              jsonEncode({'Key': 'divina-images/$chemin'}),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          if (lectureCatalogueRefusee) {
            return http.Response('{"message":"refusé"}', 403, request: request);
          }
          return http.Response.bytes(
            photosCatalogue[chemin]!,
            200,
            request: request,
          );
        }
        if (request.url.path.startsWith(
          '/storage/v1/object/authenticated/divina-images/',
        )) {
          if (lectureCatalogueRefusee) {
            return http.Response('{"message":"refusé"}', 403, request: request);
          }
          final chemin = request.url.path.substring(
            '/storage/v1/object/authenticated/divina-images/'.length,
          );
          return http.Response.bytes(
            photosCatalogue[chemin]!,
            200,
            request: request,
          );
        }
        if (request.url.path ==
                '/rest/v1/rpc/creer_commande_vente_avec_photos' ||
            request.url.path == '/rest/v1/rpc/creer_commande_vente') {
          creations.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (reponseCreationPerdue) {
            throw http.ClientException('Réponse perdue', request.url);
          }
          return http.Response(
            jsonEncode({
              'id': 'commande-id',
              'reference': 'CV-TEST',
              'statut': 'A_VALIDER',
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        const prefix = '/storage/v1/object/brouillons-vente/';
        if (request.url.path.startsWith(prefix)) {
          final chemin = request.url.path.substring(prefix.length);
          if (request.method == 'POST') {
            final body = request.bodyBytes;
            var debut = -1;
            var fin = -1;
            for (var i = 0; i + 1 < body.length; i++) {
              if (debut < 0 && body[i] == 0xff && body[i + 1] == 0xd8) {
                debut = i;
              }
              if (debut >= 0 && body[i] == 0xff && body[i + 1] == 0xd9) {
                fin = i + 2;
              }
            }
            if (debut < 0 || fin < 0) throw StateError('JPEG absent');
            objets[chemin] = Uint8List.fromList(body.sublist(debut, fin));
            return http.Response(
              jsonEncode({'Key': 'brouillons-vente/$chemin'}),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          lecturesPhotos++;
          if (accesPhotoRefuse) {
            return http.Response(
              jsonEncode({'statusCode': '403', 'message': 'Accès refusé'}),
              403,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response.bytes(
            objets[chemin]!,
            200,
            request: request,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        if (request.url.path == '/rest/v1/commandes_vente_lignes') {
          colonnesLignes = request.url.queryParameters['select'];
          return http.Response(
            jsonEncode([
              {
                'id': 'ligne-id',
                'code': '123',
                'produit': 'Premier',
                'quantite': 1,
                'prix_unitaire': 500,
                'photo_proposition_url': '$id/offre.jpg',
                'photo_selection_client_url': '$id/retour.jpg',
              },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_livraison_commande_vente') {
          return http.Response(
            'null',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_suivi_commandes_vente') {
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/employes') {
          return http.Response(
            jsonEncode(
              request.url.queryParameters.containsKey('auth_user_id')
                  ? []
                  : [
                      {
                        'id': 'employee-id',
                        'prenom': 'Test',
                        'nom': 'Vendeur',
                        'email': 'test@example.invalid',
                        'role': 'VENDEUR',
                        'actif': true,
                        'date_entree': '',
                      },
                    ],
            ),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/brouillons_vente') {
          if (request.method == 'HEAD') {
            return http.Response(
              '',
              200,
              request: request,
              headers: {'content-range': '0-0/1'},
            );
          }
          final isSingle = request.url.queryParameters.containsKey('id');
          return http.Response(
            jsonEncode(isSingle ? brouillon : [brouillon]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/sauver_brouillon_vente') {
          enregistrement = jsonDecode(request.body) as Map<String, dynamic>;
          sauvegardes.add(enregistrement!);
          if (perteReponseSauvegarde) {
            throw http.ClientException('Connexion interrompue');
          }
          return http.Response(
            jsonEncode({
              'id': id,
              'reference': 'BR-TEST',
              'version': ((enregistrement!['p_version'] as int?) ?? 0) + 1,
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(
          request.url.path,
          anyOf(
            '/rest/v1/rpc/soumettre_brouillon_vente',
            '/rest/v1/rpc/soumettre_brouillon_avec_photos',
          ),
        );
        soumissions.add(jsonDecode(request.body) as Map<String, dynamic>);
        return http.Response(
          jsonEncode(
            echecSoumission
                ? {'code': 'P0001', 'message': 'Erreur de soumission'}
                : {
                    'id': 'commande-id',
                    'reference': 'CV-TEST',
                    'statut': 'A_VALIDER',
                  },
          ),
          echecSoumission ? 400 : 200,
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
    objets.clear();
    enregistrement = null;
    sauvegardes.clear();
    soumissions.clear();
    creations.clear();
    photosCatalogue.clear();
    photosTeleversees.clear();
    contenusTeleverses.clear();
    lectureCatalogueRefusee = false;
    televersementCatalogueRefuse = false;
    reponseCreationPerdue = false;
    echecSoumission = false;
    perteReponseSauvegarde = false;
    accesPhotoRefuse = false;
    lecturesPhotos = 0;
    colonnesLignes = null;
    partage.params = null;
    brouillon = {
      'id': id,
      'version': 1,
      'reference': 'BR-TEST',
      'role_creation': 'VENDEUR',
      'modifie_le': '2026-12-01T10:00:00Z',
      'donnees': {
        'client': 'Client',
        'telephone': '',
        'adresse': 'Adresse',
        'frais_livraison': 0,
        'assignees': <String>[],
        'lignes': [
          {'code': '123', 'quantite': 2},
          {'code': '456', 'quantite': 2},
        ],
      },
    };
  });

  Uint8List photo() {
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    return Uint8List.fromList(img.encodeJpg(image));
  }

  test('does not request experimental columns by default', () async {
    await Supa.getLignesCommandeVente('commande-id');
    expect(colonnesLignes, isNot(contains('photo_proposition_url')));
    expect(colonnesLignes, isNot(contains('photo_selection_client_url')));
  });

  Future<void> agirEtAttendre(
    WidgetTester tester,
    Finder bouton,
    bool Function() termine, {
    bool stabiliser = true,
  }) async {
    await tester.runAsync(() async {
      await tester.tap(bouton);
      for (var essai = 0; essai < 120; essai++) {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        await tester.pump();
        if (termine()) return;
      }
      throw StateError('Le traitement photo ne s’est pas terminé.');
    });
    if (stabiliser) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump(const Duration(milliseconds: 500));
    }
  }

  testWidgets('attaches marked photo and imports confirmed client selection', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    selecteur.proposition = XFile.fromData(photo(), name: 'photo.jpg');
    final retour = photoAvecCodeBarres(photo(), '123');
    selecteur.selection = [XFile.fromData(retour, name: 'retour.jpg')];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await agirEtAttendre(
      tester,
      find.text('Ajouter une photo proposée').first,
      () => objets.length == 2,
    );
    expect(objets.length, 2);
    expect(lireCodeBarresPhoto(objets.values.first), '123');
    expect(find.text('Changer la photo proposée'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await agirEtAttendre(
      tester,
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      () => find.text('Vérifier la sélection du client').evaluate().isNotEmpty,
    );
    expect(find.text('Vérifier la sélection du client'), findsOneWidget);
    expect(find.text('Code 123'), findsWidgets);
    await agirEtAttendre(
      tester,
      find.text('CONFIRMER LA SÉLECTION'),
      () => objets.length == 3,
    );
    expect(objets.length, 3);
    expect(find.text('Second'), findsNothing);
    expect(find.text('Quantité : 1'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER EN BROUILLON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
    final lignes = donnees['lignes'] as List;
    expect(lignes.length, 1);
    expect(lignes.single['code'], '123');
    expect(lignes.single['quantite'], 1);
    expect(donnees['selection_client_confirmee'], true);
    expect(objets.keys, contains(lignes.single['photo_proposition']));
    expect(objets.keys, contains(lignes.single['photo_selection_client']));
    expect(objets.keys, contains(lignes.single['photo_catalogue_source']));
  });

  testWidgets('shares the saved photos through the native share interface', (
    tester,
  ) async {
    final marquee = photoAvecCodeBarres(photo(), '123');
    objets['$id/offre.jpg'] = marquee;
    (brouillon['donnees'] as Map)['lignes'] = [
      {'code': '123', 'quantite': 1, 'photo_proposition': '$id/offre.jpg'},
    ];
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager les photos'));
    await tester.pumpAndSettle();
    expect(find.text('Partager les photos'), findsOneWidget);
    await tester.tap(find.text('PARTAGER'));
    await tester.pumpAndSettle();
    expect(partage.params!.fileNameOverrides, ['article_1.jpg']);
    expect(partage.params!.downloadFallbackEnabled, isTrue);
    expect(await partage.params!.files!.single.readAsBytes(), marquee);
  });

  testWidgets('adds an article from a photo only after manual selection', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
      Produit('789', 'Troisième', 700, 10, 'Divers', 200),
    ];
    selecteur.proposition = XFile.fromData(photo(), name: 'produit.jpg');
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'));
    await tester.pumpAndSettle();
    expect(find.textContaining('reconnaissance automatique'), findsOneWidget);
    expect(objets, isEmpty);
    await tester.tapAt(const Offset(20, 20));
    await tester.pumpAndSettle();
    expect(objets, isEmpty);
    await tester.tap(find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'));
    await tester.pumpAndSettle();
    await agirEtAttendre(
      tester,
      find.text('Troisième').last,
      () => objets.isNotEmpty,
    );
    expect(lireCodeBarresPhoto(objets.values.first), '789');
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER EN BROUILLON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
    final ligne = (donnees['lignes'] as List).singleWhere(
      (ligne) => ligne['code'] == '789',
    );
    expect(ligne['quantite'], 1);
    expect(objets.keys, contains(ligne['photo_proposition']));
    expect(objets.keys, contains(ligne['photo_catalogue_source']));
    expect(donnees['selection_client_confirmee'], false);
  }, skip: const bool.fromEnvironment('RECONNAISSANCE_PHOTO'));

  testWidgets(
    'requires confirmation of visual suggestions and permits no match',
    (tester) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      Donnees.produits = [
        Produit('123', 'Premier', 500, 10, 'Divers', 200),
        Produit('456', 'Second', 300, 10, 'Divers', 100),
        Produit('789', 'Troisième', 700, 10, 'Divers', 200),
      ];
      selecteur.proposition = XFile.fromData(photo(), name: 'produit.jpg');
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: 'VENDEUR',
            brouillon: brouillon,
            reconnaissancePhoto: _ReconnaissanceTest(),
          ),
        ),
      );

      await tester.scrollUntilVisible(
        find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Propositions expérimentales'),
        findsOneWidget,
      );
      expect(find.textContaining('1 photo(s)'), findsOneWidget);
      expect(objets, isEmpty);
      await tester.tap(
        find.text('AUCUNE CORRESPONDANCE — CHOISIR MANUELLEMENT'),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Aucune correspondance confirmée'),
        findsOneWidget,
      );
      await agirEtAttendre(
        tester,
        find.text('Troisième').last,
        () => objets.isNotEmpty,
      );
      expect(lireCodeBarresPhoto(objets.values.first), '789');
    },
    skip: !const bool.fromEnvironment('RECONNAISSANCE_PHOTO'),
  );

  testWidgets(
    'saves a photo selected in a new order into its draft',
    (tester) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      Donnees.produits = [
        Produit('123', 'Premier', 500, 10, 'Divers', 200),
        Produit('456', 'Second', 300, 10, 'Divers', 100),
        Produit('789', 'Troisième', 700, 10, 'Divers', 200),
      ];
      selecteur.proposition = XFile.fromData(photo(), name: 'produit.jpg');
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: 'VENDEUR',
            reconnaissancePhoto: _ReconnaissanceTest(),
          ),
        ),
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
        find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await agirEtAttendre(
        tester,
        find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
        () => find
            .textContaining('Propositions expérimentales')
            .evaluate()
            .isNotEmpty,
        stabiliser: false,
      );
      await agirEtAttendre(
        tester,
        find.text('Troisième').last,
        () => find.text('Photo prête à enregistrer').evaluate().isNotEmpty,
      );
      expect(objets, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      expect(sauvegardes, isEmpty);
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('ENREGISTRER EN BROUILLON'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('ENREGISTRER EN BROUILLON'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ENREGISTRER EN BROUILLON'));
      await tester.pumpAndSettle();
      expect(sauvegardes.length, 2);
      expect(sauvegardes.first['p_id'], isNull);
      expect(sauvegardes.last['p_id'], id);
      expect(sauvegardes.last['p_version'], 1);
      final lignes = (sauvegardes.last['p_donnees'] as Map)['lignes'] as List;
      expect(lignes.single['code'], '789');
      expect(objets.keys, contains(lignes.single['photo_proposition']));
      expect(objets.keys, contains(lignes.single['photo_catalogue_source']));
      expect(
        lireCodeBarresPhoto(objets[lignes.single['photo_proposition']]!),
        '789',
      );
    },
    skip:
        !const bool.fromEnvironment('BROUILLONS_VENTE') ||
        !const bool.fromEnvironment('RECONNAISSANCE_PHOTO'),
  );

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    for (final similaire in [false, true]) {
      testWidgets(
        '$role soumet une commande photo sans brouillon (similaire : $similaire)',
        (tester) async {
          final anciensProduits = Donnees.produits;
          addTearDown(() => Donnees.produits = anciensProduits);
          Donnees.produits = [
            Produit('123', 'Premier', 500, 10, 'Divers', 200),
            Produit('456', 'Second', 300, 10, 'Divers', 100),
            Produit('789', 'Troisième', 700, 10, 'Divers', 200),
          ];
          selecteur.proposition = XFile.fromData(photo(), name: 'produit.jpg');
          if (similaire) photosCatalogue['articles/existante.jpg'] = photo();
          await tester.pumpWidget(
            MaterialApp(
              home: NouvelleCommandeVentePage(
                role: role,
                reconnaissancePhoto: _ReconnaissanceTest(),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Nom du client *'),
            'Client',
          );
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Adresse de livraison *'),
            'Adresse',
          );
          await tester.scrollUntilVisible(
            find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await agirEtAttendre(
            tester,
            find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
            () => find
                .textContaining('Propositions expérimentales')
                .evaluate()
                .isNotEmpty,
            stabiliser: false,
          );
          await agirEtAttendre(
            tester,
            find.text('Troisième').last,
            () => find.text('Photo prête à enregistrer').evaluate().isNotEmpty,
          );
          await tester.pump(const Duration(seconds: 5));
          await tester.pumpAndSettle();
          if (role == 'PROPRIETAIRE') {
            await tester.scrollUntilVisible(
              find.text('Test Vendeur'),
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.tap(find.text('Test Vendeur'));
            await tester.pumpAndSettle();
          }
          final libelle = role == 'PROPRIETAIRE'
              ? 'CRÉER ET ENVOYER POUR LIVRAISON'
              : 'SOUMETTRE POUR VALIDATION';
          await tester.scrollUntilVisible(
            find.text(libelle),
            200,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.ensureVisible(find.text(libelle));
          await tester.pumpAndSettle();
          await agirEtAttendre(
            tester,
            find.text(libelle),
            () => creations.isNotEmpty,
          );
          expect(sauvegardes, isEmpty);
          expect(creations, hasLength(1));
          expect(photosTeleversees, hasLength(similaire ? 0 : 1));
          if (!similaire) {
            final photos = creations.single['p_photos'] as List;
            expect(photos.single['code'], '789');
            expect(photos.single['chemin'], photosTeleversees.single);
            expect(
              contenusTeleverses[photosTeleversees.single],
              preparerPhotoCatalogue(photo()),
            );
          }
        },
        skip:
            !const bool.fromEnvironment('BROUILLONS_VENTE') ||
            !const bool.fromEnvironment('RECONNAISSANCE_PHOTO'),
      );
    }
  }

  for (final panne in ['lecture', 'envoi', 'réponse perdue']) {
    testWidgets(
      'signale une erreur de commande photo : $panne',
      (tester) async {
        final anciensProduits = Donnees.produits;
        addTearDown(() => Donnees.produits = anciensProduits);
        Donnees.produits = [
          Produit('123', 'Premier', 500, 10, 'Divers', 200),
          Produit('456', 'Second', 300, 10, 'Divers', 100),
          Produit('789', 'Troisième', 700, 10, 'Divers', 200),
        ];
        selecteur.proposition = XFile.fromData(photo(), name: 'produit.jpg');
        if (panne == 'lecture') {
          photosCatalogue['articles/existante.jpg'] = photo();
          lectureCatalogueRefusee = true;
        }
        televersementCatalogueRefuse = panne == 'envoi';
        reponseCreationPerdue = panne == 'réponse perdue';
        await tester.pumpWidget(
          MaterialApp(
            home: NouvelleCommandeVentePage(
              role: 'VENDEUR',
              reconnaissancePhoto: _ReconnaissanceTest(),
            ),
          ),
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
          find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await agirEtAttendre(
          tester,
          find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
          () => find
              .textContaining('Propositions expérimentales')
              .evaluate()
              .isNotEmpty,
          stabiliser: false,
        );
        await agirEtAttendre(
          tester,
          find.text('Troisième').last,
          () => find.text('Photo prête à enregistrer').evaluate().isNotEmpty,
        );
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('SOUMETTRE POUR VALIDATION'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('SOUMETTRE POUR VALIDATION'));
        await tester.pumpAndSettle();
        await agirEtAttendre(
          tester,
          find.text('SOUMETTRE POUR VALIDATION'),
          () => find
              .textContaining('Création non confirmée')
              .evaluate()
              .isNotEmpty,
        );
        expect(
          find.textContaining('Vérifiez la liste des commandes'),
          findsOneWidget,
        );
        expect(sauvegardes, isEmpty);
        expect(creations, hasLength(panne == 'réponse perdue' ? 1 : 0));
      },
      skip:
          !const bool.fromEnvironment('BROUILLONS_VENTE') ||
          !const bool.fromEnvironment('RECONNAISSANCE_PHOTO'),
    );
  }

  testWidgets('allows manual selection if recognition fails', (tester) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
      Produit('789', 'Troisième', 700, 10, 'Divers', 200),
    ];
    selecteur.proposition = XFile.fromData(photo(), name: 'produit.jpg');
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          brouillon: brouillon,
          reconnaissancePhoto: _ReconnaissanceTest()..echec = true,
        ),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reconnaissance indisponible'), findsOneWidget);
    await agirEtAttendre(
      tester,
      find.text('Troisième').last,
      () => objets.isNotEmpty,
    );
    expect(lireCodeBarresPhoto(objets.values.first), '789');
  }, skip: !const bool.fromEnvironment('RECONNAISSANCE_PHOTO'));

  testWidgets('rejects returned photos whose codes are not in the draft', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    selecteur.selection = [
      XFile.fromData(photoAvecCodeBarres(photo(), '999'), name: 'autre.jpg'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await agirEtAttendre(
      tester,
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      () => find
          .textContaining('ne figure pas dans le brouillon')
          .evaluate()
          .isNotEmpty,
    );
    expect(
      find.textContaining('ne figure pas dans le brouillon'),
      findsWidgets,
    );
    expect(find.text('Vérifier la sélection du client'), findsNothing);
    expect(objets, isEmpty);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.text('Quantité : 2'), findsWidgets);
  });

  testWidgets(
    'saves before submission and retains the new version after error',
    (tester) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
      (brouillon['donnees'] as Map)
        ..['selection_client_confirmee'] = true
        ..['lignes'] = [
          {
            'code': '123',
            'quantite': 2,
            'photo_proposition': '$id/offre.jpg',
            'photo_selection_client': '$id/retour.jpg',
          },
        ];
      echecSoumission = true;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => NouvelleCommandeVentePage(
                      role: 'GESTIONNAIRE',
                      brouillon: brouillon,
                    ),
                  ),
                ),
                child: const Text('Ouvrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Ouvrir'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('SOUMETTRE LA COMMANDE'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('SOUMETTRE LA COMMANDE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
      await tester.pumpAndSettle();
      expect(find.text('Confirmer la commande'), findsOneWidget);
      await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
      await tester.pumpAndSettle();
      expect(enregistrement!['p_version'], 1);
      expect(
        (enregistrement!['p_donnees'] as Map)['selection_client_confirmee'],
        true,
      );
      expect(soumissions.single, {'p_id': id, 'p_version': 2});
      expect(find.textContaining('Soumission non confirmée'), findsOneWidget);

      echecSoumission = false;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
      await tester.pumpAndSettle();
      expect(enregistrement!['p_version'], 2);
      expect(soumissions.last, {'p_id': id, 'p_version': 3});
      expect(find.text('Ouvrir'), findsOneWidget);
    },
  );

  testWidgets('submits a draft without a confirmed client selection', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('SOUMETTRE LA COMMANDE'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    expect(find.text('Confirmer la commande'), findsOneWidget);
    await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
    await tester.pumpAndSettle();
    expect(enregistrement, isNotNull);
    expect(soumissions, hasLength(1));
  });

  testWidgets('submits a reloaded draft with its original catalogue photo', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    final source = preparerPhotoCatalogue(photo());
    objets['$id/originale.jpg'] = source;
    ((brouillon['donnees'] as Map)['lignes'] as List)
            .first['photo_catalogue_source'] =
        '$id/originale.jpg';
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('SOUMETTRE LA COMMANDE'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    await agirEtAttendre(
      tester,
      find.text('CONFIRMER ET SOUMETTRE'),
      () => soumissions.isNotEmpty,
    );
    final photos = soumissions.single['p_photos'] as List;
    expect(photos.single['code'], '123');
    expect(contenusTeleverses[photos.single['chemin']], source);
    expect(photos.single['empreinte'], hasLength(64));
  });

  testWidgets('adding a different article invalidates the client selection', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    (brouillon['donnees'] as Map)
      ..['selection_client_confirmee'] = true
      ..['lignes'] = [
        {
          'code': '123',
          'quantite': 1,
          'photo_proposition': '$id/offre.jpg',
          'photo_selection_client': '$id/retour.jpg',
        },
      ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    expect(
      find.textContaining('Importez et confirmez les photos'),
      findsNothing,
    );
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Second'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('SOUMETTRE LA COMMANDE'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    expect(find.text('Confirmer la commande'), findsOneWidget);
    await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
    await tester.pumpAndSettle();
    expect(
      (enregistrement!['p_donnees'] as Map)['selection_client_confirmee'],
      false,
    );
  });

  testWidgets('warns when the save response is lost before submission', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
    (brouillon['donnees'] as Map)
      ..['selection_client_confirmee'] = true
      ..['lignes'] = [
        {
          'code': '123',
          'quantite': 1,
          'photo_proposition': '$id/offre.jpg',
          'photo_selection_client': '$id/retour.jpg',
        },
      ];
    perteReponseSauvegarde = true;
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.scrollUntilVisible(
      find.text('SOUMETTRE LA COMMANDE'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enregistrement non confirmé'), findsOneWidget);
    expect(
      find.textContaining('actualisez la liste des brouillons'),
      findsOneWidget,
    );
    expect(enregistrement, isNotNull);
    expect(soumissions, isEmpty);
  });

  testWidgets('shows submitted photos on demand and reports access errors', (
    tester,
  ) async {
    objets['$id/offre.jpg'] = photo();
    objets['$id/retour.jpg'] = photo();
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'VENDEUR',
          commande: {
            'id': 'commande-id',
            'reference': 'CV-TEST',
            'client': 'Client',
            'adresse_livraison': 'Adresse',
            'statut': 'A_VALIDER',
            'montant_marchandise': 500,
            'frais_livraison': 0,
            'total': 500,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(colonnesLignes, contains('photo_proposition_url'));
    expect(colonnesLignes, contains('photo_selection_client_url'));
    expect(lecturesPhotos, 0);
    expect(find.text('Premier'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Voir la photo du client'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Voir la photo du client'));
    await tester.pumpAndSettle();
    expect(find.text('Photo confirmée par le client'), findsOneWidget);
    expect(find.byType(Image), findsOneWidget);
    expect(lecturesPhotos, 1);
    await tester.tap(find.text('FERMER'));
    await tester.pumpAndSettle();
    accesPhotoRefuse = true;
    await tester.tap(find.text('Voir la photo proposée'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Impossible de charger la photo'),
      findsOneWidget,
    );
    expect(lecturesPhotos, 2);
  }, skip: !const bool.fromEnvironment('BROUILLONS_VENTE'));
}
