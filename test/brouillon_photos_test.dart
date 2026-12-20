import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/elements_import_manquants.dart';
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
    int? limite = 5,
  }) async {
    if (echec) throw Exception('Modèle indisponible');
    return ResultatReconnaissancePhoto([
      PropositionPhoto(catalogue[2], 0.9),
      PropositionPhoto(catalogue[0], 0.8),
    ], 1);
  }
}

class _ReconnaissanceSelectionTest extends ReconnaissancePhoto {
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
      PropositionPhoto(catalogue.first, 0.9),
    ], 0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = '00000000-0000-4000-8000-000000000101';
  final selecteur = _SelecteurTest();
  final partage = _PartageTest();
  final objets = <String, Uint8List>{};
  final objetsPublicite = <String, Uint8List>{};
  Map<String, dynamic>? enregistrement;
  final sauvegardes = <Map<String, dynamic>>[];
  final soumissions = <Map<String, dynamic>>[];
  final creations = <Map<String, dynamic>>[];
  final photosCatalogue = <String, Uint8List>{};
  final photosParArticle = <String, List<({String chemin, bool principale})>>{};
  final photosTeleversees = <String>[];
  final contenusTeleverses = <String, Uint8List>{};
  var lectureCatalogueRefusee = false;
  var televersementCatalogueRefuse = false;
  var reponseCreationPerdue = false;
  bool echecSoumission = false;
  bool perteReponseSauvegarde = false;
  bool accesPhotoRefuse = false;
  bool accesPhotoPubliciteRefuse = false;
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
        if (request.url.path == '/rest/v1/rpc/rechercher_article_scan_vente') {
          final code = (jsonDecode(request.body) as Map)['p_code'];
          return http.Response(
            jsonEncode([
              for (final produit in Donnees.produits)
                if (code == produit.code)
                  {
                    'code': produit.code,
                    'nom': produit.nom,
                    'prix_vente': produit.prixVente,
                    'quantite': produit.stock,
                    'categorie': produit.categorie,
                    'actif': true,
                    'supprime_definitivement': false,
                  },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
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
        if (request.url.path == '/rest/v1/articles') {
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_remises_articles') {
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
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
          final code = (jsonDecode(request.body) as Map)['p_code'] as String;
          return http.Response(
            jsonEncode([
              for (final photo
                  in photosParArticle[code] ??
                      photosCatalogue.keys.map(
                        (chemin) => (chemin: chemin, principale: false),
                      ))
                {'chemin': photo.chemin, 'principale': photo.principale},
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
        if (request.url.path == '/rest/v1/rpc/creer_commande_avec_paiement' ||
            request.url.path ==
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
        const prefixPublicite = '/storage/v1/object/photos-publicites-import/';
        if (request.url.path.startsWith(prefixPublicite)) {
          final chemin = request.url.path.substring(prefixPublicite.length);
          if (accesPhotoPubliciteRefuse) {
            return http.Response('{"message":"refusé"}', 403, request: request);
          }
          final contenu = objetsPublicite[chemin];
          if (contenu == null) {
            return http.Response(
              '{"message":"introuvable"}',
              404,
              request: request,
            );
          }
          return http.Response.bytes(contenu, 200, request: request);
        }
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
        if (request.url.path == '/rest/v1/rpc/get_suivi_commandes_vente' ||
            request.url.path == '/rest/v1/commandes_vente_modifications') {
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
          return http.Response(
            jsonEncode([brouillon]),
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
          '/rest/v1/rpc/soumettre_brouillon_avec_paiement',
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
    objetsPublicite.clear();
    enregistrement = null;
    sauvegardes.clear();
    soumissions.clear();
    creations.clear();
    photosCatalogue.clear();
    photosParArticle.clear();
    photosTeleversees.clear();
    contenusTeleverses.clear();
    lectureCatalogueRefusee = false;
    televersementCatalogueRefuse = false;
    reponseCreationPerdue = false;
    echecSoumission = false;
    perteReponseSauvegarde = false;
    accesPhotoRefuse = false;
    accesPhotoPubliciteRefuse = false;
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

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets('photo de commande conservée dans le brouillon pour $role', (
      tester,
    ) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      Donnees.produits = [
        Produit(
          '123',
          'Premier',
          500,
          10,
          'Divers',
          200,
          imageUrl: 'https://example.invalid/principale.jpg',
        ),
        Produit('456', 'Second', 300, 10, 'Divers', 100),
      ];
      photosParArticle['123'] = [
        (chemin: 'https://example.invalid/principale.jpg', principale: true),
        (chemin: 'https://example.invalid/autre.jpg', principale: false),
      ];
      if (role == 'PROPRIETAIRE') {
        (brouillon['donnees'] as Map)['mode_paiement'] = 'ESPECES';
      }
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(role: role, brouillon: brouillon),
        ),
      );
      await tester.pumpAndSettle();
      final selection = find.byType(ArticleImage).first;
      await tester.ensureVisible(selection);
      await tester.tap(selection);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PageView));
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER LA SÉLECTION'));
      await tester.pumpAndSettle();
      expect(
        Donnees.produits.first.imageUrl,
        'https://example.invalid/principale.jpg',
      );
      final enregistrer = find.text('ENREGISTRER EN BROUILLON');
      await tester.scrollUntilVisible(
        enregistrer,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(enregistrer);
      await tester.pumpAndSettle();
      await tester.tap(enregistrer);
      await tester.pumpAndSettle();
      final donnees = enregistrement!['p_donnees'] as Map;
      final ligne = (donnees['lignes'] as List).first as Map;
      expect(ligne['photo_commande'], 'https://example.invalid/autre.jpg');
      expect(photosTeleversees, isEmpty);

      brouillon['donnees'] = donnees;
      brouillon['version'] = 2;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(role: role, brouillon: brouillon),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester
            .widgetList<ArticleImage>(find.byType(ArticleImage))
            .any(
              (image) => image.chemin == 'https://example.invalid/autre.jpg',
            ),
        isTrue,
      );
    });
  }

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
        await tester.pump(const Duration(milliseconds: 20));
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

  testWidgets('imports confirmed client selection from an existing draft', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit(
        '456',
        'Second',
        300,
        10,
        'Divers',
        100,
        imageUrl: 'https://example.invalid/second.jpg',
      ),
    ];
    objets['$id/offre.jpg'] = photoAvecCodeBarres(photo(), '123');
    objets['$id/originale.jpg'] = photo();
    (brouillon['donnees'] as Map)['lignes'] = [
      {
        'code': '123',
        'quantite': 2,
        'photo_proposition': '$id/offre.jpg',
        'photo_catalogue_source': '$id/originale.jpg',
      },
      {'code': '456', 'quantite': 2},
    ];
    final retour = photoAvecCodeBarres(photo(), '123');
    selecteur.selection = [XFile.fromData(retour, name: 'retour.jpg')];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
    expect(objets.length, 2);
    expect(lireCodeBarresPhoto(objets.values.first), '123');
    expect(find.text('Changer la photo proposée'), findsNothing);
    expect(find.text('Ajouter une photo proposée'), findsNothing);

    await tester.scrollUntilVisible(
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('IMPORTER LES PHOTOS DU CLIENT'));
    await tester.pumpAndSettle();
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
      () => enregistrement != null,
    );
    expect(objets.length, 3);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1000));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsWidgets);
    expect(find.text('Article absent des photos importées'), findsOneWidget);
    final confirmation = find.text('Article confirmé par le client');
    expect(confirmation, findsOneWidget);
    final ligneConfirmee = find
        .ancestor(of: confirmation, matching: find.byType(Row))
        .first;
    expect(
      tester
          .widget<Icon>(
            find.descendant(
              of: ligneConfirmee,
              matching: find.byIcon(Icons.check_circle),
            ),
          )
          .color,
      vertC,
    );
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
    final imageAbsente = tester.widget<ArticleImage>(
      find.descendant(of: carteAbsente, matching: find.byType(ArticleImage)),
    );
    expect(imageAbsente.code, '456');
    expect(imageAbsente.chemin, 'https://example.invalid/second.jpg');
    final associer = find.descendant(
      of: carteAbsente,
      matching: find.byTooltip('Associer manuellement'),
    );
    await tester.ensureVisible(associer);
    await tester.pumpAndSettle();
    await tester.tap(associer);
    await tester.pumpAndSettle();
    expect(find.text('Article absent des photos importées'), findsOneWidget);
    expect(
      find.text(
        'Associez une photo non associée à cet article pour le confirmer.',
      ),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    final photosAssociees = find.text('Photos associé');
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 1000));
    await tester.pumpAndSettle();
    await tester.ensureVisible(photosAssociees);
    await tester.pumpAndSettle();
    await tester.tap(photosAssociees);
    await tester.pumpAndSettle();
    expect(find.text('Photo confirmée par le client'), findsOneWidget);
    expect(find.byType(Image), findsWidgets);
    await tester.tap(find.text('FERMER'));
    await tester.pumpAndSettle();
    final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
    final lignes = donnees['lignes'] as List;
    expect(lignes.length, 2);
    final premiere = lignes.firstWhere((ligne) => ligne['code'] == '123');
    expect(premiere['quantite'], 2);
    expect(donnees['selection_client_confirmee'], false);
    expect(objets.keys, contains(premiere['photo_proposition']));
    expect(objets.keys, contains(premiere['photo_selection_client']));
    expect(objets.keys, contains(premiere['photo_catalogue_source']));
    expect(
      (donnees['elements_import_manquants'] as List).single['code'],
      '456',
    );
    expect(
      (donnees['elements_import_manquants'] as List).single['quantite'],
      2,
    );
    brouillon['donnees'] = donnees;
    brouillon['version'] = 2;
    enregistrement = null;
    selecteur.selection = [
      XFile.fromData(photoAvecCodeBarres(photo(), '456'), name: 'second.jpg'),
    ];
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Code 456'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('IMPORTER LES PHOTOS DU CLIENT'));
    await tester.pumpAndSettle();
    await agirEtAttendre(
      tester,
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      () => find.text('CONFIRMER LA SÉLECTION').evaluate().isNotEmpty,
    );
    await agirEtAttendre(
      tester,
      find.text('CONFIRMER LA SÉLECTION'),
      () => enregistrement != null,
    );
    final actualisees = enregistrement!['p_donnees'] as Map<String, dynamic>;
    expect(actualisees['elements_import_manquants'], isEmpty);
    final seconde = (actualisees['lignes'] as List).firstWhere(
      (ligne) => ligne['code'] == '456',
    );
    expect(seconde['quantite'], 2);
    expect(objets.keys, contains(seconde['photo_selection_client']));
  });

  testWidgets('un nouvel import préserve une photo de publicité en attente', (
    tester,
  ) async {
    const publiciteId = '00000000-0000-4000-8000-000000000202';
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    objetsPublicite['$publiciteId/premiere.jpg'] = photo();
    (brouillon['donnees'] as Map)
      ..['publicite_id'] = publiciteId
      ..['photos_client_publicite_en_attente'] = [
        {'code': '123', 'photo': '$publiciteId/premiere.jpg'},
      ];
    selecteur.selection = [
      XFile.fromData(photoAvecCodeBarres(photo(), '456'), name: 'second.jpg'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await agirEtAttendre(
      tester,
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      () => find.text('CONFIRMER LA SÉLECTION').evaluate().isNotEmpty,
    );
    await agirEtAttendre(
      tester,
      find.text('CONFIRMER LA SÉLECTION'),
      () => enregistrement != null,
    );
    final donnees = enregistrement!['p_donnees'] as Map;
    expect(donnees['elements_import_manquants'], isEmpty);
    for (final ligne in donnees['lignes'] as List) {
      expect(objets.containsKey(ligne['photo_selection_client']), isTrue);
    }
    expect(find.text('Article absent des photos importées'), findsNothing);
  });

  testWidgets('conserve un nouvel import si la copie de publicité échoue', (
    tester,
  ) async {
    const publiciteId = '00000000-0000-4000-8000-000000000202';
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    objetsPublicite['$publiciteId/premiere.jpg'] = photo();
    accesPhotoPubliciteRefuse = true;
    (brouillon['donnees'] as Map)
      ..['publicite_id'] = publiciteId
      ..['photos_client_publicite_en_attente'] = [
        {'code': '123', 'photo': '$publiciteId/premiere.jpg'},
      ];
    selecteur.selection = [
      XFile.fromData(photoAvecCodeBarres(photo(), '456'), name: 'second.jpg'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await agirEtAttendre(
      tester,
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      () => find.text('CONFIRMER LA SÉLECTION').evaluate().isNotEmpty,
    );
    await agirEtAttendre(
      tester,
      find.text('CONFIRMER LA SÉLECTION'),
      () => find
          .textContaining('Impossible d’importer la sélection')
          .evaluate()
          .isNotEmpty,
    );
    final donnees = enregistrement!['p_donnees'] as Map;
    expect(donnees['elements_import_manquants'], isEmpty);
    expect(
      (donnees['photos_client_publicite_en_attente'] as List).single['photo'],
      '$publiciteId/premiere.jpg',
    );
    final ligne = (donnees['lignes'] as List).singleWhere(
      (ligne) => ligne['code'] == '456',
    );
    expect(objets.containsKey(ligne['photo_selection_client']), isTrue);
    brouillon['donnees'] = donnees;
    brouillon['version'] = 2;
    accesPhotoPubliciteRefuse = false;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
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
    final recuperees = enregistrement!['p_donnees'] as Map;
    expect(recuperees.containsKey('photos_client_publicite_en_attente'), false);
    expect(recuperees['elements_import_manquants'], isEmpty);
    expect(
      (recuperees['lignes'] as List).every(
        (ligne) => objets.containsKey(ligne['photo_selection_client']),
      ),
      isTrue,
    );
  });

  testWidgets('affiche photo et code détecté pour une sélection non associée', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('456', 'Second', 300, 10, 'Divers', 100)];
    (brouillon['donnees'] as Map)['lignes'] = [
      {'code': '456', 'quantite': 1},
    ];
    final reconnaissance = _ReconnaissanceSelectionTest();
    selecteur.selection = [
      XFile.fromData(photoAvecCodeBarres(photo(), '123'), name: 'client.jpg'),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          brouillon: brouillon,
          reconnaissancePhoto: reconnaissance,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await agirEtAttendre(
      tester,
      find.text('IMPORTER LES PHOTOS DU CLIENT'),
      () => find.text('CONFIRMER LA SÉLECTION').evaluate().isNotEmpty,
    );
    expect(reconnaissance.appels, 0);
    await agirEtAttendre(
      tester,
      find.text('CONFIRMER LA SÉLECTION'),
      () => enregistrement != null,
    );
    final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
    final element = (donnees['elements_import_manquants'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((element) => element['type'] == 'photoNonAssociee');
    expect(element['code_barres'], '123');
    expect(objets.keys, contains(element['photo']));
    await agirEtAttendre(
      tester,
      find.text('Code-barres : 123'),
      () => find.text('Code-barres : 123').evaluate().isNotEmpty,
    );
    expect(find.byType(Image), findsWidgets);
  });

  for (final echoue in [false, true]) {
    testWidgets(
      'conserve les articles absents si la soumission ${echoue ? 'échoue' : 'réussit'}',
      (tester) async {
        echecSoumission = echoue;
        final anciensProduits = Donnees.produits;
        addTearDown(() => Donnees.produits = anciensProduits);
        Donnees.produits = [
          Produit('123', 'Premier', 500, 10, 'Divers', 200),
          Produit('456', 'Second', 300, 10, 'Divers', 100),
        ];
        (brouillon['donnees'] as Map)['elements_import_manquants'] = [
          {
            'id': 'absent-456',
            'type': 'articleAbsentSelection',
            'libelle': 'Second',
            'code': '456',
          },
        ];
        await tester.pumpWidget(
          MaterialApp(
            home: NouvelleCommandeVentePage(
              role: 'VENDEUR',
              brouillon: brouillon,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Code 123'), findsOneWidget);
        expect(find.text('Code 456'), findsNothing);
        final scroll = find.byType(Scrollable).first;
        await tester.scrollUntilVisible(
          find.text('Autoriser la commande malgré les éléments non importés'),
          200,
          scrollable: scroll,
        );
        await tester.ensureVisible(
          find.text('Autoriser la commande malgré les éléments non importés'),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.text('Autoriser la commande malgré les éléments non importés'),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('SOUMETTRE LA COMMANDE'),
          200,
          scrollable: scroll,
        );
        await tester.ensureVisible(find.text('SOUMETTRE LA COMMANDE'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Premier · 123 × 2'), findsOneWidget);
        expect(find.textContaining('Second · 456'), findsNothing);
        await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
        await tester.pumpAndSettle();
        expect(soumissions, hasLength(1));
        final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
        final lignes = donnees['lignes'] as List;
        expect(lignes, hasLength(2));
        expect(
          lignes.map((ligne) => ligne['code']),
          containsAll(['123', '456']),
        );
        expect(
          (donnees['elements_import_manquants'] as List).single['quantite'],
          2,
        );
        expect(donnees['autoriser_elements_manquants'], isTrue);
        if (echoue) {
          expect(
            find.textContaining('Soumission non confirmée'),
            findsOneWidget,
          );
        }
      },
    );
  }

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets('$role importe une photo client sans code ni photo proposée', (
      tester,
    ) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      Donnees.produits = [
        Produit('123', 'Premier', 500, 10, 'Divers', 200),
        Produit('456', 'Second', 300, 10, 'Divers', 100),
      ];
      final reconnaissance = _ReconnaissanceSelectionTest();
      if (role == 'PROPRIETAIRE') {
        (brouillon['donnees'] as Map)['mode_paiement'] = 'ESPECES';
      }
      selecteur.selection = [XFile.fromData(photo(), name: 'client.jpg')];
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: role,
            brouillon: brouillon,
            reconnaissancePhoto: reconnaissance,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('IMPORTER LES PHOTOS DU CLIENT'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await agirEtAttendre(
        tester,
        find.text('IMPORTER LES PHOTOS DU CLIENT'),
        () => find
            .text('Vérifiez la photo et choisissez l’article correspondant.')
            .evaluate()
            .isNotEmpty,
      );
      expect(reconnaissance.appels, 1);
      await agirEtAttendre(
        tester,
        find.text('Code 123').last,
        () =>
            find.text('Vérifier la sélection du client').evaluate().isNotEmpty,
      );
      await agirEtAttendre(
        tester,
        find.text('CONFIRMER LA SÉLECTION'),
        () => enregistrement != null,
      );
      final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
      final ligne =
          (donnees['lignes'] as List).firstWhere(
                (ligne) => ligne['code'] == '123',
              )
              as Map;
      expect(ligne['code'], '123');
      expect(ligne.containsKey('photo_proposition'), isFalse);
      expect(objets.keys, contains(ligne['photo_selection_client']));
      expect(donnees['selection_client_confirmee'], isFalse);
      expect(
        (donnees['elements_import_manquants'] as List).single['code'],
        '456',
      );
    });
  }

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets('$role shares current photos of draft articles only', (
      tester,
    ) async {
      final imageActuelle = photo();
      photosCatalogue['articles/actuelle.jpg'] = imageActuelle;
      photosCatalogue['articles/seconde.jpg'] = photo();
      photosCatalogue['articles/autre.jpg'] = photoAvecCodeBarres(
        photo(),
        '123',
      );
      photosCatalogue['articles/non-selectionne.jpg'] = photo();
      photosParArticle['123'] = [
        (chemin: 'articles/autre.jpg', principale: false),
        (chemin: 'articles/actuelle.jpg', principale: true),
      ];
      photosParArticle['456'] = [
        (chemin: 'articles/seconde.jpg', principale: true),
      ];
      photosParArticle['789'] = [];
      (brouillon['donnees'] as Map)['lignes'] = [
        {'code': '123', 'quantite': 1, 'photo_proposition': '$id/obsolete.jpg'},
        {'code': '456', 'quantite': 2},
        {'code': '789', 'quantite': 1},
      ];
      await tester.pumpWidget(
        MaterialApp(home: BrouillonsVentePage(role: role)),
      );
      await tester.pumpAndSettle();
      await agirEtAttendre(
        tester,
        find.byTooltip('Partager le catalogue'),
        () => find.text('Partager le catalogue').evaluate().isNotEmpty,
      );
      expect(find.text('Partager le catalogue'), findsOneWidget);
      await agirEtAttendre(
        tester,
        find.text('PARTAGER'),
        () => partage.params != null,
      );
      expect(partage.params!.fileNameOverrides, [
        'article_1.jpg',
        'article_2.jpg',
      ]);
      expect(partage.params!.downloadFallbackEnabled, isTrue);
      expect(partage.params!.files, hasLength(2));
      final premiere = await partage.params!.files![0].readAsBytes();
      final seconde = await partage.params!.files![1].readAsBytes();
      expect(premiere, photoAvecCodeBarres(imageActuelle, '123'));
      expect(lireCodeBarresPhoto(premiere), '123');
      expect(lireCodeBarresPhoto(seconde), '456');
      expect(lecturesPhotos, 0);
    });
  }

  testWidgets('partage le résumé et les photos disponibles uniquement', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
    photosParArticle['123'] = [(chemin: 'articles/123.jpg', principale: true)];
    photosParArticle['456'] = [];
    photosCatalogue['articles/123.jpg'] = photo();
    (brouillon['donnees'] as Map)['lignes'] = [
      {'code': '123', 'quantite': 2, 'photo_proposition': '$id/offre.jpg'},
      {'code': '456', 'quantite': 3},
    ];
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await agirEtAttendre(
      tester,
      find.byTooltip('Partager le catalogue'),
      () => find.text('Partager le catalogue').evaluate().isNotEmpty,
    );
    await agirEtAttendre(
      tester,
      find.text('PARTAGER'),
      () => partage.params != null,
    );
    expect(partage.params!.text, contains('Premier (123) × 2'));
    expect(partage.params!.text, contains('456 × 3'));
    expect(partage.params!.files, hasLength(1));
    final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
    final manquants = donnees['elements_import_manquants'] as List;
    expect(manquants, hasLength(1));
    expect(manquants.single['type'], 'photoNonExportee');
    expect(manquants.single['code'], '456');
    expect(donnees['autoriser_elements_manquants'], false);
  });

  testWidgets('partage un brouillon sans photo sous forme de texte', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager le catalogue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PARTAGER'));
    await tester.pumpAndSettle();
    expect(partage.params!.text, contains('BR-TEST'));
    expect(partage.params!.text, contains('123 × 2'));
    expect(partage.params!.text, contains('456 × 2'));
    expect(partage.params!.files, isNull);
    expect(lecturesPhotos, 0);
  });

  testWidgets('signale une photo enregistrée inaccessible', (tester) async {
    lectureCatalogueRefusee = true;
    photosParArticle['123'] = [(chemin: 'articles/123.jpg', principale: true)];
    (brouillon['donnees'] as Map)['lignes'] = [
      {'code': '123', 'quantite': 1, 'photo_proposition': '$id/offre.jpg'},
    ];
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager le catalogue'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('1 article(s) sans photo exportable'),
      findsOneWidget,
    );
    await tester.tap(find.text('PARTAGER'));
    await tester.pumpAndSettle();
    final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
    final manquant = (donnees['elements_import_manquants'] as List).single;
    expect(manquant['type'], 'photoNonExportee');
    expect(manquant['code'], '123');
    expect(partage.params, isNotNull);
  });

  testWidgets(
    'ne partage pas si les erreurs ne peuvent pas être enregistrées',
    (tester) async {
      perteReponseSauvegarde = true;
      await tester.pumpWidget(
        const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Partager le catalogue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('PARTAGER'));
      await tester.pumpAndSettle();
      expect(partage.params, isNull);
      expect(
        find.textContaining('Impossible de partager le catalogue'),
        findsOneWidget,
      );
    },
  );

  testWidgets('annuler le partage ne modifie pas le catalogue', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager le catalogue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(enregistrement, isNull);
    expect(partage.params, isNull);
  });

  testWidgets(
    'un export incomplet rechargé bloque la commande sauf autorisation',
    (tester) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
      (brouillon['donnees'] as Map)
        ..['lignes'] = [
          {'code': '123', 'quantite': 1},
        ]
        ..['elements_import_manquants'] = [
          {
            'id': 'export-123',
            'type': 'photoNonExportee',
            'libelle': 'Premier',
            'code': '123',
          },
        ];
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: 'VENDEUR',
            brouillon: brouillon,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Photo non exportée'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('SOUMETTRE LA COMMANDE'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('SOUMETTRE LA COMMANDE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
      await tester.pumpAndSettle();
      expect(soumissions, isEmpty);
      expect(find.text('Confirmer la commande'), findsNothing);
      expect(
        find.textContaining('Résolvez ou supprimez les éléments'),
        findsWidgets,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.ensureVisible(
        find.text('Autoriser la commande malgré les éléments non importés'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.text('Autoriser la commande malgré les éléments non importés'),
      );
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
      await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
      await tester.pumpAndSettle();
      expect(soumissions, hasLength(1));
      expect(
        (enregistrement!['p_donnees'] as Map)['autoriser_elements_manquants'],
        true,
      );
    },
  );

  testWidgets(
    'enregistre le catalogue sans quitter ni perdre les éléments rouges',
    (tester) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      Donnees.produits = [
        Produit('123', 'Premier', 500, 10, 'Divers', 200),
        Produit('456', 'Second', 300, 10, 'Divers', 100),
      ];
      (brouillon['donnees'] as Map)['elements_import_manquants'] = [
        {
          'id': 'absent-456',
          'type': 'articleAbsentSelection',
          'libelle': 'Second',
          'code': '456',
        },
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: 'VENDEUR',
            brouillon: brouillon,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final autoriser = find.text(
        'Autoriser la commande malgré les éléments non importés',
      );
      await tester.ensureVisible(autoriser);
      await tester.pumpAndSettle();
      await tester.tap(autoriser);
      await tester.pumpAndSettle();
      final enregistrer = find.text('ENREGISTRER EN BROUILLON');
      await tester.scrollUntilVisible(
        enregistrer,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(enregistrer);
      await tester.pumpAndSettle();
      await tester.tap(enregistrer);
      await tester.pumpAndSettle();
      expect(find.byType(NouvelleCommandeVentePage), findsOneWidget);
      expect((enregistrement!['p_donnees'] as Map)['client'], 'Client');
      await tester.ensureVisible(
        find.text('Article absent des photos importées'),
      );
      await tester.pumpAndSettle();
      expect(find.text('Article absent des photos importées'), findsOneWidget);
      expect(
        (enregistrement!['p_donnees'] as Map)['autoriser_elements_manquants'],
        true,
      );
    },
  );

  testWidgets('enregistre un catalogue sans article associé si autorisé', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
    (brouillon['donnees'] as Map)
      ..['lignes'] = [
        {'code': '123', 'quantite': 2},
      ]
      ..['elements_import_manquants'] = [
        {
          'id': 'absent-123',
          'type': 'articleAbsentSelection',
          'libelle': 'Premier',
          'code': '123',
        },
      ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
    final autoriser = find.text(
      'Autoriser la commande malgré les éléments non importés',
    );
    await tester.ensureVisible(autoriser);
    await tester.pumpAndSettle();
    await tester.tap(autoriser);
    await tester.pumpAndSettle();
    final enregistrer = find.text('ENREGISTRER EN BROUILLON');
    await tester.scrollUntilVisible(
      enregistrer,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(enregistrer);
    await tester.pumpAndSettle();
    await tester.tap(enregistrer);
    await tester.pumpAndSettle();
    expect(sauvegardes, hasLength(1));
    expect(find.byType(NouvelleCommandeVentePage), findsOneWidget);
    expect(
      ((enregistrement!['p_donnees'] as Map)['elements_import_manquants']
              as List)
          .single['quantite'],
      2,
    );
  });

  testWidgets('soumet le catalogue créé depuis une nouvelle commande', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
    await tester.pumpWidget(
      const MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          clientInitial: 'Client',
          quantitesInitiales: {'123': 2},
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Adresse de livraison *'),
      'Adresse',
    );
    final enregistrer = find.text('ENREGISTRER EN BROUILLON');
    await tester.scrollUntilVisible(
      enregistrer,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(enregistrer);
    await tester.pumpAndSettle();
    expect(sauvegardes, hasLength(1));
    expect(find.text('SOUMETTRE LA COMMANDE'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.ensureVisible(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
    await tester.pumpAndSettle();
    expect(sauvegardes.last['p_id'], id);
    expect(soumissions.single['p_id'], id);
    expect(creations, isEmpty);
  });

  testWidgets('copie et conserve les photos client et les photos rouges', (
    tester,
  ) async {
    const publiciteId = '00000000-0000-4000-8000-000000000202';
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
    for (final nom in ['une', 'deux', 'rouge']) {
      objetsPublicite['$publiciteId/$nom.jpg'] = photo();
    }
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          clientInitial: 'Client',
          publiciteId: publiciteId,
          quantitesInitiales: const {'123': 2},
          photosClientInitiales: const [
            PhotoClientAssociee(code: '123', photo: '$publiciteId/une.jpg'),
            PhotoClientAssociee(code: '123', photo: '$publiciteId/deux.jpg'),
          ],
          elementsManquantsInitiaux: const [
            ElementImportManquant(
              id: 'rouge',
              type: TypeElementManquant.photoNonAssociee,
              libelle: 'Photo non associée',
              photo: '$publiciteId/rouge.jpg',
              photoBucket: 'photos-publicites-import',
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Adresse de livraison *'),
      'Adresse',
    );
    final autoriser = find.text(
      'Autoriser la commande malgré les éléments non importés',
    );
    await tester.ensureVisible(autoriser);
    await tester.pumpAndSettle();
    await tester.tap(autoriser);
    await tester.pumpAndSettle();
    final enregistrer = find.text('ENREGISTRER EN BROUILLON');
    await tester.scrollUntilVisible(
      enregistrer,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(enregistrer);
    await tester.pumpAndSettle();
    await tester.tap(enregistrer);
    await tester.pumpAndSettle();
    expect(sauvegardes, hasLength(2));
    final initial = sauvegardes.first['p_donnees'] as Map;
    expect(
      (initial['elements_import_manquants'] as List)
          .single['photo_source_publicite'],
      '$publiciteId/rouge.jpg',
    );
    final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
    final ligne = (donnees['lignes'] as List).single as Map;
    final chemins = [
      ligne['photo_selection_client'] as String,
      ...(ligne['photos_selection_client_supplementaires'] as List)
          .cast<String>(),
    ];
    expect(chemins, hasLength(2));
    expect(chemins.every((chemin) => chemin.startsWith('$id/')), isTrue);
    expect(chemins.every(objets.containsKey), isTrue);
    final rouge = (donnees['elements_import_manquants'] as List).single as Map;
    expect(rouge['photo_bucket'], 'brouillons-vente');
    expect(objets.containsKey(rouge['photo']), isTrue);
    expect(donnees['autoriser_elements_manquants'], isTrue);
    brouillon['donnees'] = donnees;
    brouillon['version'] = 2;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Photos associé'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Photos associé'));
    await tester.pumpAndSettle();
    expect(find.text('Photo confirmée par le client'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(Image),
      ),
      findsNWidgets(2),
    );
  });

  testWidgets('associe une seconde photo sans désactiver l’autorisation', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [
      Produit('123', 'Premier', 500, 10, 'Divers', 200),
      Produit('456', 'Second', 300, 10, 'Divers', 100),
    ];
    objets['$id/une.jpg'] = photo();
    objets['$id/deux.jpg'] = photo();
    (brouillon['donnees'] as Map)
      ..['lignes'] = [
        {'code': '123', 'quantite': 1, 'photo_selection_client': '$id/une.jpg'},
        {'code': '456', 'quantite': 1},
      ]
      ..['elements_import_manquants'] = [
        {
          'id': 'doublon',
          'type': 'photoNonAssociee',
          'libelle': 'article déjà associé',
          'code_barres': '123',
          'photo': '$id/deux.jpg',
        },
        {
          'id': 'absent',
          'type': 'articleAbsentSelection',
          'libelle': 'Second',
          'code': '456',
        },
      ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
    final autoriser = find.text(
      'Autoriser la commande malgré les éléments non importés',
    );
    await tester.ensureVisible(autoriser);
    await tester.pumpAndSettle();
    await tester.tap(autoriser);
    await tester.pumpAndSettle();
    final cartePhoto = find.ancestor(
      of: find.text('Photo non associée à un article'),
      matching: find.byType(Card),
    );
    final associer = find.descendant(
      of: cartePhoto,
      matching: find.byTooltip('Associer manuellement'),
    );
    await tester.ensureVisible(associer);
    await tester.pumpAndSettle();
    await tester.tap(associer);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Premier').last);
    await tester.pumpAndSettle();
    expect(find.text('Article absent des photos importées'), findsOneWidget);
    final caseAutorisation = tester.widget<CheckboxListTile>(
      find.widgetWithText(
        CheckboxListTile,
        'Autoriser la commande malgré les éléments non importés',
      ),
    );
    expect(caseAutorisation.value, isTrue);
    final enregistrer = find.text('ENREGISTRER EN BROUILLON');
    await tester.scrollUntilVisible(
      enregistrer,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(enregistrer);
    await tester.pumpAndSettle();
    final donnees = enregistrement!['p_donnees'] as Map;
    final ligne = (donnees['lignes'] as List).first as Map;
    expect(ligne['photo_selection_client'], '$id/une.jpg');
    expect(ligne['photos_selection_client_supplementaires'], ['$id/deux.jpg']);
    expect(donnees['autoriser_elements_manquants'], isTrue);
  });

  testWidgets('supprimer une photo rouge conserve son article associé', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
    (brouillon['donnees'] as Map)
      ..['lignes'] = [
        {'code': '123', 'quantite': 1},
      ]
      ..['elements_import_manquants'] = [
        {
          'id': 'photo-rouge',
          'type': 'photoNonAssociee',
          'libelle': 'Photo',
          'code': '123',
        },
      ];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
    final supprimer = find.byTooltip('Supprimer l’élément non importé');
    await tester.ensureVisible(supprimer);
    await tester.pumpAndSettle();
    await tester.tap(supprimer);
    await tester.pumpAndSettle();
    expect(find.text('Photo non associée à un article'), findsNothing);
    expect(find.text('Code 123'), findsOneWidget);
  });

  testWidgets('soumet une commande de publicité avec ses photos copiées', (
    tester,
  ) async {
    const publiciteId = '00000000-0000-4000-8000-000000000202';
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
    objetsPublicite['$publiciteId/une.jpg'] = photo();
    await tester.pumpWidget(
      const MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          clientInitial: 'Client',
          publiciteId: publiciteId,
          quantitesInitiales: {'123': 1},
          photosClientInitiales: [
            PhotoClientAssociee(code: '123', photo: '$publiciteId/une.jpg'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Adresse de livraison *'),
      'Adresse',
    );
    final soumettre = find.text('SOUMETTRE POUR VALIDATION');
    await tester.scrollUntilVisible(
      soumettre,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(soumettre);
    await tester.pumpAndSettle();
    await tester.tap(soumettre);
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
    await tester.pumpAndSettle();
    expect(sauvegardes, hasLength(2));
    final donnees = enregistrement!['p_donnees'] as Map;
    final ligne = (donnees['lignes'] as List).single as Map;
    expect(objets.containsKey(ligne['photo_selection_client']), isTrue);
    expect(soumissions.single['p_publicite_id'], publiciteId);
    expect(creations, isEmpty);
  });

  testWidgets('signale une photo de publicité inaccessible sans soumettre', (
    tester,
  ) async {
    const publiciteId = '00000000-0000-4000-8000-000000000202';
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('123', 'Premier', 500, 10, 'Divers', 200)];
    objetsPublicite['$publiciteId/absente.jpg'] = photo();
    accesPhotoPubliciteRefuse = true;
    await tester.pumpWidget(
      const MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          clientInitial: 'Client',
          publiciteId: publiciteId,
          quantitesInitiales: {'123': 1},
          photosClientInitiales: [
            PhotoClientAssociee(code: '123', photo: '$publiciteId/absente.jpg'),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Adresse de livraison *'),
      'Adresse',
    );
    final enregistrer = find.text('ENREGISTRER EN BROUILLON');
    await tester.scrollUntilVisible(
      enregistrer,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(enregistrer);
    await tester.pumpAndSettle();
    expect(find.textContaining('Enregistrement non confirmé'), findsOneWidget);
    expect(soumissions, isEmpty);
    expect(objets, isEmpty);
    final donnees = sauvegardes.single['p_donnees'] as Map<String, dynamic>;
    expect(
      (donnees['photos_client_publicite_en_attente'] as List).single['photo'],
      '$publiciteId/absente.jpg',
    );
    brouillon['donnees'] = donnees;
    brouillon['version'] = 1;
    accesPhotoPubliciteRefuse = false;
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER EN BROUILLON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    final recuperees = enregistrement!['p_donnees'] as Map;
    expect(recuperees.containsKey('photos_client_publicite_en_attente'), false);
    expect(
      objets.containsKey(
        (recuperees['lignes'] as List).single['photo_selection_client'],
      ),
      isTrue,
    );
  });

  testWidgets('adds an article from a photo only after manual selection', (
    tester,
  ) async {
    final reconnaissance = _ReconnaissanceTest()..echec = true;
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
          reconnaissancePhoto: reconnaissance,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await agirEtAttendre(
      tester,
      find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
      () => find
          .textContaining('Reconnaissance indisponible')
          .evaluate()
          .isNotEmpty,
    );
    expect(objets, isEmpty);
    await agirEtAttendre(
      tester,
      find.text('Troisième').last,
      () =>
          objets.isNotEmpty ||
          find
              .textContaining('Impossible d’ajouter la photo')
              .evaluate()
              .isNotEmpty,
    );
    expect(find.textContaining('Impossible d’ajouter la photo'), findsNothing);
    expect(lireCodeBarresPhoto(objets.values.first), '789');
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER EN BROUILLON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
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
      await tester.pumpAndSettle();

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
      );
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
              find.byType(DropdownButtonFormField<String>),
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.tap(find.byType(DropdownButtonFormField<String>));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Espèces').last);
            await tester.pumpAndSettle();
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
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await agirEtAttendre(
      tester,
      find.text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
      () => find
          .textContaining('Reconnaissance indisponible')
          .evaluate()
          .isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Reconnaissance indisponible'), findsOneWidget);
    await agirEtAttendre(
      tester,
      find.text('Troisième').last,
      () => objets.isNotEmpty,
    );
    expect(lireCodeBarresPhoto(objets.values.first), '789');
  }, skip: !const bool.fromEnvironment('RECONNAISSANCE_PHOTO'));

  testWidgets('signale les photos dont le code est absent du catalogue', (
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
    expect(
      lireCodeBarresPhoto(await selecteur.selection!.single.readAsBytes()),
      '999',
    );
    expect(
      detecterCodeSurPhoto(await selecteur.selection!.single.readAsBytes()),
      '999',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(role: 'VENDEUR', brouillon: brouillon),
      ),
    );
    await tester.pumpAndSettle();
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
    expect(
      find.text('1 photo(s) n’ont pas pu être associées.'),
      findsOneWidget,
    );
    await agirEtAttendre(
      tester,
      find.text('CONFIRMER LA SÉLECTION'),
      () => enregistrement != null,
    );
    final donnees = enregistrement!['p_donnees'] as Map<String, dynamic>;
    final elements = donnees['elements_import_manquants'] as List;
    expect(elements, hasLength(3));
    final photoManquante = elements.firstWhere(
      (element) => element['type'] == 'photoNonAssociee',
    );
    expect(objets.keys, contains(photoManquante['photo']));
    await tester.drag(find.byType(Scrollable).first, const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(find.textContaining('Quantité : 2 · Stock : 10'), findsWidgets);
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
      expect(soumissions.single, {
        'p_id': id,
        'p_version': 2,
        'p_photos': [],
        'p_paiement': null,
        'p_publicite_id': null,
      });
      expect(find.textContaining('Soumission non confirmée'), findsOneWidget);

      echecSoumission = false;
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SOUMETTRE LA COMMANDE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
      await tester.pumpAndSettle();
      expect(enregistrement!['p_version'], 2);
      expect(soumissions.last, {
        'p_id': id,
        'p_version': 3,
        'p_photos': [],
        'p_paiement': null,
        'p_publicite_id': null,
      });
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
    await tester.pumpAndSettle();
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
    await tester.tap(find.text('CONFIRMER ET SOUMETTRE'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Enregistrement non confirmé'), findsOneWidget);
    expect(
      find.textContaining('actualisez la liste des catalogues'),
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
