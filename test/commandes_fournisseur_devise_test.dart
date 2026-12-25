import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/commandes_fournisseur.dart';
import 'package:divina_shopping/groupes.dart';
import 'package:divina_shopping/photo_commande.dart';
import 'package:divina_shopping/reconnaissance_photo.dart';
import 'package:divina_shopping/reception_collaborative.dart';
import 'package:divina_shopping/supabase_service.dart';
import 'package:divina_shopping/vendeuse.dart' show ScannerPage;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart'
    show FlutterSecureStorage;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';
import 'package:printing/src/raster.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Stream<void> _pasDeSuivi(String _) => const Stream<void>.empty();

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

class _ImpressionTest extends PrintingPlatform {
  int appels = 0;
  Uint8List? bytes;
  PdfPageFormat? format;
  String? nom;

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
    appels++;
    nom = name;
    this.format = format;
    bytes = await onLayout(format);
    return true;
  }

  @override
  Stream<PdfRaster> raster(Uint8List document, List<int>? pages, double dpi) =>
      Stream.value(_RasterTest());

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _RasterTest extends PdfRaster {
  _RasterTest() : super(1, 1, Uint8List.fromList([0, 0, 0, 255]));

  @override
  Future<Uint8List> toPng() async =>
      Uint8List.fromList(image.encodePng(image.Image(width: 1, height: 1)));
}

class _PartageTest extends SharePlatform {
  ShareParams? params;

  @override
  Future<ShareResult> share(ShareParams params) async {
    this.params = params;
    return ShareResult.unavailable;
  }
}

class _SelecteurTest extends ImagePickerPlatform {
  Uint8List? contenu;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile.fromData(
    contenu ??
        Uint8List.fromList(image.encodeJpg(image.Image(width: 4, height: 4))),
    name: 'photo.jpg',
  );
}

base class _FichierRecuTest extends PlatformFile {
  _FichierRecuTest(this.contenu);
  final Uint8List contenu;
  @override
  String get name => 'recu.pdf';
  @override
  Uri get uri => Uri.parse('file:///recu.pdf');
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

class _SelecteurRecuTest extends FilePickerPlatform {
  Uint8List contenu = Uint8List.fromList('%PDF-test'.codeUnits);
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
  }) async => _FichierRecuTest(contenu);
}

class _ReconnaissanceTest extends ReconnaissancePhoto {
  List<String> codesAnalyses = [];
  Completer<ResultatReconnaissancePhoto>? attente;
  void Function(int, int)? rapporter;

  @override
  Future<ResultatReconnaissancePhoto> rechercher(
    Uint8List photo,
    List<Produit> catalogue, {
    void Function(int, int)? progression,
    int? limite = 5,
  }) async {
    codesAnalyses = catalogue.map((produit) => produit.code).toList();
    rapporter = progression;
    if (attente != null) return attente!.future;
    return ResultatReconnaissancePhoto([
      for (final produit in catalogue) PropositionPhoto(produit, 0.9),
    ], 0);
  }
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
  Future<void> activerModeReception(WidgetTester tester) async {
    final bouton = find.byTooltip('Passer en mode réception');
    await tester.ensureVisible(bouton);
    await tester.pumpAndSettle();
    await tester.tap(bouton);
    await tester.pumpAndSettle();
  }

  Future<void> choisirStatutBon(WidgetTester tester, String statut) async {
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filtre-statut-bon')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(statut).last);
    await tester.pumpAndSettle();
  }

  Future<void> choisirGroupe(WidgetTester tester) async {
    final groupe = find.byKey(const ValueKey('groupe-null'));
    await tester.ensureVisible(groupe);
    await tester.pumpAndSettle();
    await tester.tap(groupe);
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.pumpAndSettle();
  }

  Future<void> ouvrirHistoriqueDepuisDetails(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Voir le bon de commande').first);
    await tester.pumpAndSettle();
    final historique = find.text('HISTORIQUE DES RÈGLEMENTS');
    await tester.scrollUntilVisible(
      historique,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> attendreFeuillePhoto(WidgetTester tester) async {
    await tester.runAsync(() async {
      await tester.tap(find.text('Choisir dans la galerie'));
      for (var i = 0; i < 120; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 20));
        if (find
            .text('AUCUNE CORRESPONDANCE — CHOISIR MANUELLEMENT')
            .evaluate()
            .isNotEmpty) {
          return;
        }
      }
      throw StateError('La recherche visuelle ne s’est pas ouverte.');
    });
    await tester.pump(const Duration(milliseconds: 350));
  }

  final impression = _ImpressionTest();
  final partage = _PartageTest();
  final selecteur = _SelecteurTest();
  final selecteurRecu = _SelecteurRecuTest();
  final recusTeleverses = <String>[];
  final recusSupprimes = <String>[];
  final requetes = <Map<String, dynamic>>[];
  final creations = <Map<String, dynamic>>[];
  final modifications = <Map<String, dynamic>>[];
  final modificationsPhotosBon = <Map<String, dynamic>>[];
  final paiements = <Map<String, dynamic>>[];
  final retoursIntegrals = <Map<String, dynamic>>[];
  var bons = <Map<String, dynamic>>[];
  var lignesBon = <Map<String, dynamic>>[];
  var lignesParBon = <String, List<Map<String, dynamic>>>{};
  var erreurLignesBon = false;
  var reglementsFournisseur = <Map<String, dynamic>>[
    {
      'reference': 'CMD-TEST',
      'type': 'PAIEMENT',
      'montant': 100,
      'devise': 'FCFA',
      'created_at': '2026-01-01',
      'origine': 'INTERNE',
      'compte': 'ESPECE',
      'mode': 'ESPECE',
      'auteur': 'Test',
    },
    {
      'reference': 'CMD-TEST',
      'type': 'HISTORIQUE',
      'montant': 200,
      'devise': 'FCFA',
    },
  ];
  var fournisseurArticle = 'cm';
  var fournisseurEtrangerDisponible = false;
  var formatEtiquettes = <String, dynamic>{};
  var receptionEchoue = false;
  var receptionTermineeAutomatiquement = false;
  var quantiteRecue = 0;
  var employePresent = false;
  var accesReception = false;
  var lecturesGroupes = 0;
  var erreurGroupes = false;
  var erreurImportRecu = false;
  var reponsePaiementPerdue = false;
  var reponseSousBonPerdue = false;
  Completer<bool>? verificationDifferee;

  setUpAll(() async {
    PrintingPlatform.instance = impression;
    SharePlatform.instance = partage;
    ImagePickerPlatform.instance = selecteur;
    FilePickerPlatform.instance = selecteurRecu;
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _StockageTest(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        Object? result;
        if (request.url.path == '/auth/v1/token') {
          final payload = base64Url
              .encode(
                utf8.encode(
                  jsonEncode({
                    'sub': '00000000-0000-4000-8000-000000000101',
                    'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                  }),
                ),
              )
              .replaceAll('=', '');
          result = {
            'access_token': 'eyJhbGciOiJub25lIn0.$payload.test',
            'refresh_token': 'test',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': '00000000-0000-4000-8000-000000000101',
              'aud': 'authenticated',
              'role': 'authenticated',
              'app_metadata': <String, dynamic>{},
              'user_metadata': <String, dynamic>{},
              'created_at': '2026-01-01T00:00:00Z',
            },
          };
          return http.Response(
            jsonEncode(result),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path ==
            '/storage/v1/object/list/recus-bons-fournisseurs') {
          return http.Response(
            jsonEncode([
              {'name': 'recu-test.pdf'},
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'DELETE' &&
            request.url.path == '/storage/v1/object/recus-bons-fournisseurs') {
          final prefixes =
              (jsonDecode(request.body) as Map)['prefixes'] as List;
          recusSupprimes.addAll(prefixes.cast<String>());
          return http.Response(
            jsonEncode([
              for (final chemin in prefixes) {'name': chemin},
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'POST' &&
            request.url.path.startsWith(
              '/storage/v1/object/sign/recus-bons-fournisseurs/',
            )) {
          return http.Response(
            jsonEncode({
              'signedURL':
                  '/object/sign/recus-bons-fournisseurs/bon/recu-test.pdf?token=test',
            }),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'GET' &&
            request.url.path.startsWith(
              '/storage/v1/object/recus-bons-fournisseurs/',
            )) {
          return http.Response.bytes(
            Uint8List.fromList('%PDF-test'.codeUnits),
            200,
            request: request,
          );
        }
        if (request.url.path.startsWith(
          '/storage/v1/object/recus-bons-fournisseurs/',
        )) {
          if (erreurImportRecu) {
            return http.Response(
              jsonEncode({'message': 'Stockage indisponible'}),
              500,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          recusTeleverses.add(request.url.path);
          return http.Response(
            jsonEncode({'Key': request.url.path}),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.method == 'GET' &&
            request.url.path.startsWith('/storage/v1/object/divina-images/')) {
          return http.Response.bytes(
            image.encodeJpg(image.Image(width: 8, height: 8)),
            200,
            request: request,
          );
        }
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
          case '/rest/v1/employes':
            result = employePresent
                ? {
                    'id': 'employe-test',
                    'prenom': 'Marie',
                    'nom': 'Kouam',
                    'role': 'PROPRIETAIRE',
                    'actif': true,
                  }
                : null;
          case '/rest/v1/groupes':
            lecturesGroupes++;
            if (erreurGroupes) {
              return http.Response(
                jsonEncode({'message': 'Groupes indisponibles'}),
                500,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            result = [
              {'id': 'groupe-a', 'label': 'A'},
            ];
          case '/rest/v1/rpc/obtenir_groupes_entites':
            lecturesGroupes++;
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            final ids = params['p_ids'] as List<dynamic>?;
            result = [
              for (final id in ids ?? <dynamic>[])
                {'id': id, 'groupe_id': 'groupe-a'},
              if (ids == null)
                for (final bon in bons)
                  if (bon['groupe_id'] != null)
                    {'id': bon['id'], 'groupe_id': bon['groupe_id']},
            ];
          case '/rest/v1/articles':
            result = [
              {
                'code': '001',
                'photos_articles': [
                  {'count': 12},
                ],
              },
              {
                'code': '002',
                'photos_articles': [
                  {'count': 2},
                ],
              },
            ];
          case '/rest/v1/rpc/get_format_etiquettes_groupe':
            result = formatEtiquettes;
          case '/rest/v1/rpc/get_photos_article':
            result = [
              {'chemin': 'https://example.invalid/1.jpg', 'principale': true},
              {'chemin': 'https://example.invalid/2.jpg', 'principale': false},
            ];
          case '/rest/v1/fournisseurs':
            result = [
              {'id': 'cm', 'nom': 'Cameroun', 'localisation': 'CAMEROUN'},
              if (fournisseurEtrangerDisponible)
                {'id': 'cn', 'nom': 'Chine', 'localisation': 'ETRANGER'},
              {'id': 'inconnu', 'nom': 'Inconnu', 'localisation': null},
            ];
          case '/rest/v1/rpc/get_taux_change_usd':
            result = 600;
          case '/rest/v1/rpc/get_bons_fournisseurs_devise':
            result = bons;
          case '/rest/v1/rpc/obtenir_soldes_comptes':
            result = [
              {'type': 'ESPECE', 'solde': 10000},
              {'type': 'MOMO', 'solde': 5000},
            ];
          case '/rest/v1/rpc/archiver_bon_fournisseur':
            final id =
                (jsonDecode(request.body)
                    as Map<String, dynamic>)['p_commande_id'];
            bons = [
              for (final bon in bons)
                if (bon['id'] == id) {...bon, 'archive': true} else bon,
            ];
            result = null;
          case '/rest/v1/rpc/annuler_bon_fournisseur':
            final id =
                (jsonDecode(request.body)
                    as Map<String, dynamic>)['p_commande_id'];
            bons = [
              for (final bon in bons)
                if (bon['id'] == id)
                  {...bon, 'statut': 'ANNULEE', 'archive': true}
                else
                  bon,
            ];
            result = null;
          case '/rest/v1/rpc/restaurer_bon_fournisseur':
            final id =
                (jsonDecode(request.body)
                    as Map<String, dynamic>)['p_commande_id'];
            bons = [
              for (final bon in bons)
                if (bon['id'] == id)
                  {
                    ...bon,
                    'archive': false,
                    'statut': bon['statut'] == 'ANNULEE'
                        ? 'EN_ATTENTE'
                        : bon['statut'],
                  }
                else
                  bon,
            ];
            result = null;
          case '/rest/v1/rpc/supprimer_bon_fournisseur_archive':
            final id =
                (jsonDecode(request.body)
                    as Map<String, dynamic>)['p_commande_id'];
            bons = [
              for (final bon in bons)
                if (bon['id'] != id) bon,
            ];
            result = null;
          case '/rest/v1/rpc/verifier_acces_reception_fournisseur':
            final attente = verificationDifferee;
            verificationDifferee = null;
            result = attente == null ? accesReception : await attente.future;
          case '/rest/v1/rpc/definir_acces_reception_fournisseur':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            accesReception = params['p_autorise'] as bool;
            result = null;
          case '/rest/v1/rpc/marquer_bon_fournisseur_paye':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            paiements.add(params);
            bons = [
              for (final bon in bons)
                if (bon['id'] == params['p_commande_id'])
                  {...bon, 'payee': true, 'statut_paiement': 'PAYE'}
                else
                  bon,
            ];
            result = null;
          case '/rest/v1/rpc/marquer_ligne_fournisseur_livree':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            requetes.add(params);
            lignesBon = [
              for (final ligne in lignesBon)
                if (ligne['id'] == params['p_ligne_id'])
                  {...ligne, 'est_livree': true, 'receptionnable': true}
                else
                  ligne,
            ];
            result = null;
          case '/rest/v1/rpc/confirmer_livraison_fournisseur_reportee':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            requetes.add(params);
            bons = [
              for (final bon in bons)
                if (bon['id'] == params['p_bon_id'])
                  {...bon, 'livraison_reportee': false}
                else
                  bon,
            ];
            result = null;
          case '/rest/v1/rpc/modifier_bon_fournisseur':
          case '/rest/v1/rpc/modifier_bon_petite_quantite':
          case '/rest/v1/rpc/modifier_sous_bon_fournisseur':
            modifications.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = null;
          case '/rest/v1/rpc/modifier_photos_bon_fournisseur':
            modificationsPhotosBon.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            result = null;
          case '/rest/v1/rpc/fournisseurs_articles_simulation_devise':
            result = [
              {'code': '001', 'fournisseur_id': fournisseurArticle},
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
            if (erreurLignesBon) throw StateError('Lignes indisponibles');
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            result =
                lignesParBon[params['p_commande_id']?.toString()] ?? lignesBon;
          case '/rest/v1/rpc/creer_sous_bon_fournisseur':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            requetes.add(params);
            if (reponseSousBonPerdue) {
              reponseSousBonPerdue = false;
              throw http.ClientException('Réponse perdue');
            }
            final parentId = params['p_bon_id']?.toString();
            final parent = bons
                .where((bon) => bon['id']?.toString() == parentId)
                .firstOrNull;
            result = {'id': 'sous-bon', 'reference': 'CMD-SOUS'};
            if (!bons.any((bon) => bon['id'] == 'sous-bon')) {
              bons = [
                ...bons,
                {
                  'id': 'sous-bon',
                  'reference': 'CMD-SOUS',
                  'bon_principal_id': parentId,
                  'fournisseur_id': parent?['fournisseur_id'],
                  'statut': 'EN_ATTENTE',
                  'payee': false,
                  'total_devise': 200,
                  'devise': parent?['devise'] ?? 'FCFA',
                  'updated_at': '2026-01-01T10:00:00Z',
                },
              ];
            }
          case '/rest/v1/rpc/enregistrer_reglement_fournisseur':
            paiements.add(jsonDecode(request.body) as Map<String, dynamic>);
            if (reponsePaiementPerdue) {
              reponsePaiementPerdue = false;
              reponseSousBonPerdue = false;
              throw http.ClientException('Réponse perdue');
            }
            result = {'id': 'paiement'};
          case '/rest/v1/rpc/rembourser_reglement_fournisseur':
            paiements.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = {'id': 'remboursement'};
          case '/rest/v1/rpc/retourner_reglement_fournisseur':
            retoursIntegrals.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            result = {'id': 'retour-integral'};
          case '/rest/v1/rpc/get_reglements_fournisseur':
            result = reglementsFournisseur;
          case '/rest/v1/rpc/get_articles_localisation':
            final filtre = request.url.queryParameters['code'];
            result = filtre == null
                ? [
                    {
                      'code': '001',
                      'nom': 'Article',
                      'prix_vente': 2000,
                      'quantite': 4,
                      'categorie': 'Divers',
                      'prix_achat': 500,
                    },
                  ]
                : [
                    for (final produit in Donnees.produits)
                      if (filtre == 'eq.${produit.code}')
                        {
                          'code': produit.code,
                          'nom': produit.nom,
                          'prix_vente': produit.prixVente,
                          'quantite': produit.stock,
                          'categorie': produit.categorie,
                          'prix_achat': produit.prixAchat,
                        },
                  ];
          case '/rest/v1/rpc/receptionner_ligne_commande':
          case '/rest/v1/rpc/receptionner_commande_fournisseur_ligne':
            if (receptionEchoue) {
              return http.Response(
                jsonEncode({'message': 'Code inconnu'}),
                400,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            quantiteRecue++;
            final donneesReception =
                jsonDecode(request.body) as Map<String, dynamic>;
            final code = donneesReception['p_code'] as String;
            final index = lignesBon.indexWhere(
              (ligne) =>
                  ligne['code'] == code &&
                  (donneesReception['p_ligne_id'] == null ||
                      ligne['id'] == donneesReception['p_ligne_id']),
            );
            if (index >= 0) {
              lignesBon[index]['qte_recue'] =
                  (lignesBon[index]['qte_recue'] as int) + 1;
            }
            result = {
              if (index >= 0) 'ligne_id': lignesBon[index]['id'],
              'code': code,
              'produit': code == '002' ? 'Autre' : 'Article',
              'qte_recue': index < 0 ? 1 : lignesBon[index]['qte_recue'],
              'qte_commandee': 3,
              'stock': 3 + quantiteRecue,
              if (receptionTermineeAutomatiquement) 'statut': 'RECUE',
            };
          case '/rest/v1/rpc/annuler_reception_ligne_fournisseur':
            final parametresAnnulation =
                jsonDecode(request.body) as Map<String, dynamic>;
            final ligneAnnulee = lignesBon.firstWhere(
              (ligne) => ligne['id'] == parametresAnnulation['p_ligne_id'],
            );
            ligneAnnulee['qte_recue'] = (ligneAnnulee['qte_recue'] as int) - 1;
            quantiteRecue--;
            result = {
              'ligne_id': ligneAnnulee['id'],
              'code': ligneAnnulee['code'],
              'produit': ligneAnnulee['produit'],
              'qte_recue': ligneAnnulee['qte_recue'],
              'qte_commandee': ligneAnnulee['qte_commandee'],
              'stock': 3 + quantiteRecue,
            };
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
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'test@example.invalid',
      password: 'test-password',
    );
  });

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    erreurImportRecu = false;
    reponsePaiementPerdue = false;
    recusSupprimes.clear();
    requetes.clear();
    creations.clear();
    modifications.clear();
    modificationsPhotosBon.clear();
    paiements.clear();
    retoursIntegrals.clear();
    fournisseurArticle = 'cm';
    fournisseurEtrangerDisponible = false;
    receptionEchoue = false;
    receptionTermineeAutomatiquement = false;
    quantiteRecue = 0;
    employePresent = false;
    accesReception = false;
    lecturesGroupes = 0;
    erreurGroupes = false;
    verificationDifferee = null;
    bons = [];
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'prix_devise': 1.234,
      },
    ];
    lignesParBon = {};
    erreurLignesBon = false;
    reglementsFournisseur = [
      {
        'reference': 'CMD-TEST',
        'type': 'PAIEMENT',
        'montant': 100,
        'devise': 'FCFA',
        'created_at': '2026-01-01',
        'origine': 'INTERNE',
        'compte': 'ESPECE',
        'mode': 'ESPECE',
        'auteur': 'Test',
      },
      {
        'reference': 'CMD-TEST',
        'type': 'HISTORIQUE',
        'montant': 200,
        'devise': 'FCFA',
      },
    ];
    impression.bytes = null;
    impression.format = null;
    impression.appels = 0;
    partage.params = null;
    formatEtiquettes = {'largeur_mm': null, 'hauteur_mm': null};
    Donnees.produits = [
      Produit('001', 'Article', 2000, 3, 'Divers', 500, prixAchatUsd: 1.234),
    ];
  });

  testWidgets('le tableau fournisseur remplit la largeur disponible', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'date_prevue': '2026-12-26',
        'total_devise': 573.2,
        'fournisseur_id': 'fournisseur',
      },
    ];

    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();

    final dataTable = find.byType(DataTable);
    expect(dataTable, findsOneWidget);
    final scrollView = find
        .ancestor(of: dataTable, matching: find.byType(SingleChildScrollView))
        .first;
    final table = find.descendant(of: dataTable, matching: find.byType(Table));
    final largeurTable = tester.getSize(table).width;
    final largeurVisible = tester.getSize(scrollView).width;
    expect(largeurTable, greaterThanOrEqualTo(largeurVisible));
    expect(largeurTable - largeurVisible, lessThanOrEqualTo(16));
    expect(find.byType(Scrollbar), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('seul le propriétaire charge et voit le filtre de groupe', (
    tester,
  ) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'groupe_id': 'groupe-a',
      },
      {
        'id': 'bon-sans-groupe',
        'reference': 'CMD-SANS-GROUPE',
        'statut': 'EN_ATTENTE',
        'payee': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('filtre-groupe')), findsNothing);
    expect(find.textContaining('Groupe :'), findsNothing);
    expect(lecturesGroupes, 0);

    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesFournisseurPage(
          key: ValueKey('proprietaire'),
          role: 'PROPRIETAIRE',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('filtre-groupe')), findsOneWidget);
    expect(find.textContaining('Groupe : A'), findsOneWidget);
    expect(lecturesGroupes, greaterThan(0));
    await tester.tap(find.byKey(const ValueKey('filtre-groupe')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.pumpAndSettle();
    expect(find.text('CMD-TEST'), findsOneWidget);
    expect(find.text('CMD-SANS-GROUPE'), findsNothing);
  });

  testWidgets('un filtre de groupe masqué ne charge aucune donnée', (
    tester,
  ) async {
    Widget filtre(bool visible) => MaterialApp(
      home: Scaffold(
        body: FiltreGroupe(valeur: null, onChanged: (_) {}, visible: visible),
      ),
    );
    await tester.pumpWidget(filtre(false));
    await tester.pumpAndSettle();
    expect(lecturesGroupes, 0);
    expect(find.byKey(const ValueKey('filtre-groupe')), findsNothing);
    await tester.pumpWidget(filtre(true));
    await tester.pumpAndSettle();
    expect(lecturesGroupes, 1);
    expect(find.byKey(const ValueKey('filtre-groupe')), findsOneWidget);
    await tester.pumpWidget(filtre(false));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('filtre-groupe')), findsNothing);
  });

  testWidgets('signale une erreur de chargement des groupes du bon', (
    tester,
  ) async {
    erreurGroupes = true;
    await tester.pumpWidget(const MaterialApp(home: NouveauBonCommandePage()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Impossible de charger les groupes'),
      findsOneWidget,
    );
  });

  testWidgets('le bouton Réception reste dans la recherche sur téléphone', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(320, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'PARTIELLE',
        'payee': true,
        'ligne_livree': true,
      },
    ];
    lignesBon = [
      {
        'id': 'l1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: ReceptionCommandePage(
          suivreReception: _pasDeSuivi,
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'PARTIELLE',
            'payee': true,
            'ligne_livree': true,
          },
          role: 'PROPRIETAIRE',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final recherche = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    final bouton = find.byTooltip('Passer en mode réception');
    await tester.scrollUntilVisible(
      bouton,
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(find.descendant(of: recherche, matching: bouton), findsOneWidget);
    expect(
      find.descendant(
        of: recherche,
        matching: find.byTooltip('Scanner un code-barres'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: bouton, matching: find.text('Réception')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: bouton,
        matching: find.byKey(const ValueKey('icone-mode-reception')),
      ),
      findsOneWidget,
    );
    await tester.tap(bouton);
    await tester.pumpAndSettle();
    expect(find.text('Réception · code-barres'), findsOneWidget);
    await tester.tap(find.byTooltip('Revenir à la recherche'));
    await tester.pumpAndSettle();
    expect(find.text('Réception'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('réception continue sans doublons de lecture', (tester) async {
    const canauxScanner = [
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/event'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/deviceOrientation'),
    ];
    for (final canal in canauxScanner) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        canal,
        (appel) async => appel.method == 'state'
            ? 0
            : (appel.method == 'request' ? false : null),
      );
    }
    addTearDown(() {
      for (final canal in canauxScanner) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          canal,
          null,
        );
      }
    });
    lignesBon = [
      {
        'id': 'l1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': true,
      },
      {
        'id': 'l2',
        'code': '002',
        'produit': 'Autre',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: ReceptionCommandePage(
          suivreReception: _pasDeSuivi,
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'PARTIELLE',
            'payee': true,
            'ligne_livree': true,
          },
          role: 'PROPRIETAIRE',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await activerModeReception(tester);
    await tester.tap(find.byTooltip('Scanner pour réceptionner'));
    await tester.pumpAndSettle();
    expect(find.text('Article'), findsOneWidget);
    expect(find.text('Autre'), findsOneWidget);
    expect(
      tester.widget<MobileScanner>(find.byType(MobileScanner)).scanWindow,
      isNotNull,
    );
    void detecter(String code) {
      tester.widget<MobileScanner>(find.byType(MobileScanner)).onDetect!(
        BarcodeCapture(barcodes: [Barcode(rawValue: code)]),
      );
    }

    Future<void> attendreMessage(String message) async {
      await tester.runAsync(() async {
        for (var i = 0; i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          await tester.pump(const Duration(milliseconds: 20));
          if (find.textContaining(message).evaluate().isNotEmpty) return;
        }
        throw StateError('Message de scan absent : $message');
      });
    }

    detecter('001');
    await attendreMessage('Article (001)');
    expect(quantiteRecue, 1);
    expect(find.byType(ScannerPage), findsOneWidget);
    expect(find.textContaining('Article (001)'), findsOneWidget);
    detecter('001');
    await tester.pumpAndSettle();
    expect(quantiteRecue, 1);
    detecter('002');
    await tester.pump();
    expect(quantiteRecue, 1);
    await tester.pump(const Duration(seconds: 5));
    detecter('002');
    await attendreMessage('Autre (002)');
    expect(quantiteRecue, 2);
    expect(find.textContaining('Autre (002)'), findsOneWidget);
    expect(find.byType(ScannerPage), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Autre')).dy,
      lessThan(tester.getTopLeft(find.text('Article')).dy),
    );
    await tester.pump(const Duration(seconds: 5));
    detecter('inconnu');
    await attendreMessage('Article introuvable dans ce bon');
    expect(quantiteRecue, 2);
    expect(find.byType(ScannerPage), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0, character: '0');
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0, character: '0');
    await tester.sendKeyEvent(LogicalKeyboardKey.digit1, character: '1');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await attendreMessage('Article (001)');
    expect(quantiteRecue, 3);
    await tester.enterText(
      find.widgetWithText(TextField, 'Réception · code-barres'),
      '002',
    );
    await tester.ensureVisible(find.byTooltip('Réceptionner le code saisi'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Réceptionner le code saisi'));
    await attendreMessage('Autre (002)');
    expect(quantiteRecue, 4);
    expect(find.byType(ScannerPage), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer le scanner de réception'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Reçu : 2 / 2'), findsWidgets);
  });

  testWidgets('ferme le scanner après la dernière unité reçue', (tester) async {
    const canauxScanner = [
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/event'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/deviceOrientation'),
    ];
    for (final canal in canauxScanner) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        canal,
        (appel) async => appel.method == 'state'
            ? 0
            : (appel.method == 'request' ? false : null),
      );
    }
    addTearDown(() {
      for (final canal in canauxScanner) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          canal,
          null,
        );
      }
    });
    receptionTermineeAutomatiquement = true;
    lignesBon = [
      {
        'id': 'l1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 1,
        'qte_recue': 0,
        'receptionnable': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: ReceptionCommandePage(
          suivreReception: _pasDeSuivi,
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'PARTIELLE',
            'payee': true,
            'ligne_livree': true,
          },
          role: 'PROPRIETAIRE',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await activerModeReception(tester);
    await tester.tap(find.byTooltip('Scanner pour réceptionner'));
    await tester.pumpAndSettle();
    expect(find.byType(ScannerPage), findsOneWidget);
    await tester.tap(find.byTooltip('Réceptionner cet article'));
    await tester.pumpAndSettle();
    expect(find.byType(ScannerPage), findsNothing);
    expect(find.text('REÇUE'), findsOneWidget);
    expect(find.byTooltip('Passer en mode réception'), findsNothing);
    expect(find.byTooltip('Réceptionner cet article'), findsNothing);
    expect(find.text('TERMINER LA RÉCEPTION'), findsNothing);
    expect(
      find.text('Rechercher un article ou un code-barres'),
      findsOneWidget,
    );
  });

  testWidgets('actualise la réception à chaque événement et reconnexion', (
    tester,
  ) async {
    final evenements = StreamController<void>.broadcast();
    addTearDown(evenements.close);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'PARTIELLE',
        'payee': true,
      },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: ReceptionCommandePage(
          commande: const {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'PARTIELLE',
            'payee': true,
          },
          role: 'PROPRIETAIRE',
          suivreReception: (_) => evenements.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Reçu : 0 / 2'), findsNWidgets(2));
    lignesBon = [
      {
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 1,
        'prix_devise': 1.234,
      },
    ];
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Reçu : 1 / 2'), findsNWidgets(2));
    evenements.addError(StateError('Connexion perdue'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Synchronisation en temps réel indisponible'),
      findsOneWidget,
    );
    expect(find.byTooltip('Scanner pour réceptionner'), findsNothing);
    lignesBon[0]['qte_recue'] = 2;
    bons[0]['statut'] = 'RECUE';
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Synchronisation en temps réel indisponible'),
      findsNothing,
    );
    expect(find.text('Reçu : 2 / 2'), findsNWidgets(2));
    expect(find.text('REÇUE'), findsOneWidget);
    expect(find.byTooltip('Scanner pour réceptionner'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('filtre les lignes complètes après une réception distante', (
    tester,
  ) async {
    final evenements = StreamController<void>.broadcast();
    addTearDown(evenements.close);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'PARTIELLE',
        'payee': true,
        'ligne_livree': true,
      },
    ];
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article distant',
        'qte_commandee': 2,
        'qte_recue': 1,
        'receptionnable': true,
      },
      {
        'id': 'ligne-2',
        'code': '002',
        'produit': 'Article en attente',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': true,
      },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: ReceptionCommandePage(
          commande: Map.of(bons.single),
          role: 'PROPRIETAIRE',
          suivreReception: (_) => evenements.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('À recevoir').first);
    await tester.tap(find.text('À recevoir').first);
    await tester.pumpAndSettle();
    expect(find.text('Article distant'), findsOneWidget);
    lignesBon.first['qte_recue'] = 2;
    lignesBon.first['dernier_scan_initiales'] = 'MK';
    lignesBon.first['dernier_scan_le'] = DateTime.now().toIso8601String();
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Article distant'), findsNothing);
    expect(find.text('Article en attente'), findsOneWidget);
    await tester.tap(find.text('Complets'));
    await tester.pumpAndSettle();
    expect(find.text('Article distant'), findsOneWidget);
    expect(find.textContaining('Dernier scan : MK'), findsOneWidget);
    expect(find.text('✓ Vérifié / Complet'), findsOneWidget);
    expect(find.text('Article en attente'), findsNothing);
  });

  testWidgets('synchronise aussi la réception en lecture seule', (
    tester,
  ) async {
    final evenements = StreamController<void>.broadcast();
    addTearDown(evenements.close);
    final bon = {
      'id': 'bon',
      'reference': 'CMD-TEST',
      'statut': 'PARTIELLE',
      'payee': true,
      'ligne_livree': true,
    };
    bons = [bon];
    await tester.pumpWidget(
      MaterialApp(
        home: ReceptionCommandePage(
          commande: bon,
          role: 'PROPRIETAIRE',
          lectureSeule: true,
          suivreReception: (_) => evenements.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();
    lignesBon.first['qte_recue'] = 1;
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(find.text('Reçu : 1 / 2'), findsNWidgets(2));
    expect(find.byTooltip('Réceptionner cet article'), findsNothing);
  });

  test('rétablit la présence après une page superposée', () async {
    employePresent = true;
    final presence = PresenceReception('presence-test');
    await presence.demarrer();
    final premier = Supa.client.getChannels().lastWhere(
      (canal) => canal.topic.endsWith('reception-presence-presence-test'),
    );
    presence.definirVisible(false);
    presence.definirVisible(true);
    final suivant = Supa.client.getChannels().lastWhere(
      (canal) => canal.topic.endsWith('reception-presence-presence-test'),
    );
    expect(identical(premier, suivant), isFalse);
    presence.dispose();
    await Supa.client.realtime.disconnect();
  });

  test('garde les suivis du même bon indépendants', () async {
    final premier = Supa.suivreReceptionFournisseur(
      'suivi-test',
    ).listen((_) {}, onError: (Object _) {});
    final second = Supa.suivreReceptionFournisseur(
      'suivi-test',
    ).listen((_) {}, onError: (Object _) {});
    final canaux = Supa.client
        .getChannels()
        .where(
          (canal) => canal.topic.contains('reception-fournisseur-suivi-test-'),
        )
        .toList();
    expect(canaux, hasLength(2));
    expect(canaux.first.topic, isNot(canaux.last.topic));
    await premier.cancel();
    await second.cancel();
    await Supa.client.realtime.disconnect();
  });

  testWidgets(
    'affiche la collaboration seulement pendant une réception prête',
    (tester) async {
      final evenements = StreamController<void>.broadcast();
      addTearDown(evenements.close);
      final bon = <String, dynamic>{
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'livre': false,
      };
      bons = [bon];
      await tester.pumpWidget(
        MaterialApp(
          home: ReceptionCommandePage(
            commande: Map.of(bon),
            role: 'PROPRIETAIRE',
            suivreReception: (_) => evenements.stream,
          ),
        ),
      );
      await tester.pumpAndSettle();
      void verifier(bool visible) {
        expect(find.byTooltip('Rejoindre / partager le code'), findsNothing);
        expect(
          find.byType(AvatarsReception),
          visible ? findsOneWidget : findsNothing,
        );
      }

      verifier(false);
      bon['livre'] = true;
      evenements.add(null);
      await tester.pumpAndSettle();
      verifier(true);
      bon['statut'] = 'PARTIELLE';
      evenements.add(null);
      await tester.pumpAndSettle();
      verifier(true);
      bon['statut'] = 'RECUE';
      evenements.add(null);
      await tester.pumpAndSettle();
      verifier(false);
    },
  );

  testWidgets('conserve la position lors d’un scan distant', (tester) async {
    final evenements = StreamController<void>.broadcast();
    addTearDown(evenements.close);
    final bon = {
      'id': 'bon',
      'reference': 'CMD-TEST',
      'statut': 'PARTIELLE',
      'payee': true,
      'ligne_livree': true,
    };
    bons = [bon];
    lignesBon = List.generate(
      12,
      (i) => {
        'id': 'ligne-$i',
        'code': 'code-$i',
        'produit': 'Article $i',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': true,
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ReceptionCommandePage(
          commande: bon,
          role: 'PROPRIETAIRE',
          suivreReception: (_) => evenements.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();
    final liste = find.byType(ListView).first;
    await tester.drag(liste, const Offset(0, -900));
    await tester.pumpAndSettle();
    final defilement = tester.state<ScrollableState>(
      find.descendant(of: liste, matching: find.byType(Scrollable)).first,
    );
    final position = defilement.position.pixels;
    expect(position, greaterThan(0));
    lignesBon.first['qte_recue'] = 1;
    lignesBon.first['dernier_scan_initiales'] = 'JD';
    lignesBon.first['dernier_scan_le'] = DateTime.now().toIso8601String();
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(defilement.position.pixels, position);
  });

  testWidgets('suit les scans distants par ordre pendant la réception', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final evenements = StreamController<void>.broadcast();
    addTearDown(evenements.close);
    final bon = {
      'id': 'bon',
      'reference': 'CMD-TEST',
      'statut': 'PARTIELLE',
      'payee': true,
      'ligne_livree': true,
    };
    bons = [bon];
    lignesBon = List.generate(
      12,
      (i) => {
        'id': 'ligne-$i',
        'code': 'code-$i',
        'produit': 'Article $i',
        'qte_commandee': 3,
        'qte_recue': 0,
        'receptionnable': true,
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: ReceptionCommandePage(
          commande: bon,
          role: 'PROPRIETAIRE',
          suivreReception: (_) => evenements.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Passer en mode réception'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await activerModeReception(tester);
    final liste = find.byType(ListView).first;
    await tester.drag(liste, const Offset(0, -1200));
    await tester.pumpAndSettle();
    lignesBon[4]['qte_recue'] = 1;
    lignesBon[4]['dernier_scan_le'] = '2026-12-24T00:00:00Z';
    lignesBon[9]['qte_recue'] = 1;
    lignesBon[9]['dernier_scan_le'] = '2026-12-24T00:00:01Z';
    evenements.add(null);
    await tester.pumpAndSettle();
    final dernier = tester.getRect(find.text('Article 9'));
    final precedent = tester.getRect(find.text('Article 4'));
    final zone = tester.getRect(liste);
    expect(dernier.top, greaterThanOrEqualTo(zone.top));
    expect(dernier.bottom, lessThanOrEqualTo(zone.bottom));
    expect(dernier.top, lessThan(precedent.top));
  });

  testWidgets('suspend et reprend la réception lors de l’archivage', (
    tester,
  ) async {
    final evenements = StreamController<void>.broadcast();
    addTearDown(evenements.close);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'PARTIELLE',
        'payee': true,
        'ligne_livree': true,
        'archive': false,
      },
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: ReceptionCommandePage(
          commande: Map.of(bons.single),
          role: 'PROPRIETAIRE',
          suivreReception: (_) => evenements.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await activerModeReception(tester);
    expect(find.byTooltip('Scanner pour réceptionner'), findsOneWidget);
    bons.single['archive'] = true;
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Scanner pour réceptionner'), findsNothing);
    bons.single['archive'] = false;
    evenements.add(null);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Passer en mode réception'), findsOneWidget);
  });

  testWidgets('anime seulement la ligne reçue et redémarre au scan suivant', (
    tester,
  ) async {
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 4,
        'qte_recue': 0,
        'receptionnable': true,
      },
      {
        'id': 'ligne-2',
        'code': '002',
        'produit': 'Autre',
        'qte_commandee': 3,
        'qte_recue': 0,
        'receptionnable': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: ReceptionCommandePage(
          suivreReception: _pasDeSuivi,
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'EN_ATTENTE',
            'payee': true,
            'ligne_livree': true,
          },
          role: 'PROPRIETAIRE',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await activerModeReception(tester);
    final articleCard = find
        .ancestor(of: find.text('Article'), matching: find.byType(Card))
        .first;
    final autreCard = find
        .ancestor(of: find.text('Autre'), matching: find.byType(Card))
        .first;

    Future<void> saisir() async {
      final recherche = find.widgetWithText(
        TextField,
        'Réception · code-barres',
      );
      await tester.enterText(recherche, '001');
      await tester.tap(find.byTooltip('Réceptionner le code saisi'));
      await tester.enterText(recherche, '');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      await tester.pump(const Duration(milliseconds: 100));
    }

    await saisir();
    final premiereCouleur = tester.widget<Card>(articleCard).color;
    expect(premiereCouleur, isNot(Colors.white));
    expect(tester.widget<Card>(autreCard).color, Colors.white);
    final dynamic etat = tester.state(find.byType(ReceptionCommandePage));
    await etat.receptionner('001');
    await tester.pump();
    expect(tester.widget<Card>(articleCard).color, isNot(Colors.white));
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.widget<Card>(articleCard).color, isNot(premiereCouleur));
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.widget<Card>(articleCard).color, Colors.white);
    await saisir();
    expect(tester.widget<Card>(articleCard).color, isNot(Colors.white));
    await tester.pump(const Duration(milliseconds: 700));
    expect(tester.widget<Card>(articleCard).color, Colors.white);
    receptionEchoue = true;
    await saisir();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.widget<Card>(articleCard).color, Colors.white);
    expect(find.textContaining('Réception impossible'), findsOneWidget);
  });

  for (final role in ['PROPRIETAIRE', 'GESTIONNAIRE']) {
    testWidgets('$role conserve la réception avec sa palette', (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      lignesBon = [
        {
          'id': 'l1',
          'code': '001',
          'produit': 'Article partiel',
          'qte_commandee': 4,
          'qte_recue': 1,
          'receptionnable': true,
        },
        {
          'id': 'l2',
          'code': '002',
          'produit': 'Article complet',
          'qte_commandee': 2,
          'qte_recue': 2,
          'receptionnable': true,
        },
      ];
      accesReception = true;
      await tester.pumpWidget(
        MaterialApp(
          home: ReceptionCommandePage(
            suivreReception: _pasDeSuivi,
            role: role,
            commande: const {
              'id': 'bon',
              'reference': 'CF-1',
              'statut': 'PARTIELLE',
              'payee': true,
              'ligne_livree': true,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Progression globale : 50%'), findsOneWidget);
      expect(find.text(' (2)'), findsOneWidget);
      expect(find.text(' (1)'), findsNWidgets(2));
      expect(find.byTooltip('Passer en mode réception'), findsOneWidget);
      expect(
        tester
            .widget<Icon>(
              find.descendant(
                of: find.byTooltip('Réception en attente'),
                matching: find.byType(Icon),
              ),
            )
            .icon,
        Icons.info_outline,
      );
      expect(
        tester
            .widget<Icon>(
              find.descendant(
                of: find.byTooltip('Réception complète'),
                matching: find.byType(Icon),
              ),
            )
            .icon,
        Icons.info_outline,
      );
      expect(
        find.textContaining('Achat total :'),
        role == 'PROPRIETAIRE' ? findsOneWidget : findsNothing,
      );
      expect(
        find.textContaining('Fournisseur :'),
        role == 'PROPRIETAIRE' ? findsOneWidget : findsNothing,
      );
      final progression = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator).first,
      );
      expect(
        progression.color,
        role == 'PROPRIETAIRE'
            ? const Color(0xFF0F172A)
            : const Color(0xFF15803D),
      );
      final terminer = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'TERMINER LA RÉCEPTION'),
      );
      expect(
        terminer.style!.backgroundColor!.resolve({}),
        role == 'PROPRIETAIRE'
            ? const Color(0xFFB91C1C)
            : const Color(0xFF15803D),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('$role réceptionne et annule une unité avec les boutons', (
      tester,
    ) async {
      tester.view.physicalSize = Size(role == 'PROPRIETAIRE' ? 360 : 1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      lignesBon.single['receptionnable'] = true;
      accesReception = true;
      await tester.pumpWidget(
        MaterialApp(
          home: ReceptionCommandePage(
            suivreReception: _pasDeSuivi,
            role: role,
            commande: const {
              'id': 'bon',
              'reference': 'CMD-TEST',
              'statut': 'EN_ATTENTE',
              'payee': true,
              'ligne_livree': true,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('IMPRIMER LA FICHE CODES-BARRES'), findsOneWidget);
      await tester.ensureVisible(find.byTooltip('Réceptionner cet article'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Réceptionner cet article'));
      await tester.pumpAndSettle();
      expect(quantiteRecue, 1);
      expect(find.text('Reçu : 1 / 2'), findsWidgets);
      await tester.tap(find.byTooltip('Annuler une unité réceptionnée'));
      await tester.pumpAndSettle();
      expect(quantiteRecue, 0);
      expect(find.text('Reçu : 0 / 2'), findsWidgets);
      expect(find.byTooltip('Annuler une unité réceptionnée'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('$role recherche les articles du bon fournisseur', (
      tester,
    ) async {
      lignesBon = [
        {
          'code': '001',
          'produit': 'Article bleu',
          'qte_commandee': 3,
          'qte_recue': 0,
        },
        {
          'code': '002',
          'produit': 'Article rouge',
          'qte_commandee': 3,
          'qte_recue': 0,
        },
      ];
      accesReception = true;
      await tester.pumpWidget(
        MaterialApp(
          home: ReceptionCommandePage(
            suivreReception: _pasDeSuivi,
            commande: const {
              'id': 'bon',
              'reference': 'CMD-TEST',
              'statut': 'EN_ATTENTE',
              'payee': true,
              'ligne_livree': true,
            },
            role: role,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final recherche = find.widgetWithText(
        TextField,
        'Rechercher un article ou un code-barres',
      );
      await tester.enterText(recherche, '002 ROUGE');
      await tester.pumpAndSettle();
      expect(find.text('Article rouge'), findsOneWidget);
      expect(find.text('Article bleu'), findsNothing);
      await tester.enterText(recherche, '');
      await tester.pumpAndSettle();
      expect(find.text('Article bleu'), findsOneWidget);
    });
  }

  for (final largeur in [320.0, 1200.0]) {
    testWidgets('barre de recherche et réception sur $largeur pixels', (
      tester,
    ) async {
      tester.view.physicalSize = Size(largeur, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(
          home: ReceptionCommandePage(
            suivreReception: _pasDeSuivi,
            role: 'PROPRIETAIRE',
            commande: {
              'id': 'bon',
              'reference': 'CMD-TEST',
              'statut': 'EN_ATTENTE',
              'ligne_livree': true,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await activerModeReception(tester);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byTooltip('Réceptionner le code saisi'), findsOneWidget);
      expect(find.byTooltip('Rechercher par photo'), findsOneWidget);
      expect(find.byTooltip('Scanner pour réceptionner'), findsOneWidget);
      expect(find.byTooltip('Revenir à la recherche'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('le scanner de recherche filtre sans réceptionner', (
    tester,
  ) async {
    const canauxScanner = [
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/event'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/deviceOrientation'),
    ];
    for (final canal in canauxScanner) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        canal,
        (appel) async => appel.method == 'state'
            ? 0
            : (appel.method == 'request' ? false : null),
      );
    }
    addTearDown(() {
      for (final canal in canauxScanner) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          canal,
          null,
        );
      }
    });
    lignesBon = [
      {
        'id': 'l1',
        'code': '001',
        'produit': 'Article bleu',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': true,
      },
      {
        'id': 'l2',
        'code': '002',
        'produit': 'Article rouge',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: ReceptionCommandePage(
          suivreReception: _pasDeSuivi,
          role: 'PROPRIETAIRE',
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'EN_ATTENTE',
            'ligne_livree': true,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Scanner un code-barres'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(ScannerPage))).pop('002');
    await tester.pumpAndSettle();
    expect(quantiteRecue, 0);
    expect(find.text('Article bleu'), findsNothing);
    expect(find.text('Article rouge'), findsOneWidget);
    final recherche = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Rechercher un article ou un code-barres'),
    );
    expect(recherche.controller!.text, '002');
    await activerModeReception(tester);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byTooltip('Réceptionner le code saisi'), findsOneWidget);
    expect(find.byTooltip('Rechercher par photo'), findsOneWidget);
    expect(find.byTooltip('Scanner pour réceptionner'), findsOneWidget);
    expect(find.byTooltip('Scanner un code-barres'), findsNothing);
    await tester.tap(find.byTooltip('Revenir à la recherche'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Article rouge'), findsOneWidget);
    expect(quantiteRecue, 0);
  });

  testWidgets('la photo recherche un article du bon avant réception', (
    tester,
  ) async {
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': true,
      },
      {
        'id': 'ligne-2',
        'code': '002',
        'produit': 'Non livré',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': false,
      },
    ];
    Donnees.produits.add(Produit('002', 'Non livré', 2000, 3, 'Divers', 500));
    Donnees.produits.add(Produit('003', 'Autre bon', 2000, 3, 'Divers', 500));
    var codesProposes = <String>[];
    accesReception = true;
    await tester.pumpWidget(
      MaterialApp(
        home: ReceptionCommandePage(
          suivreReception: _pasDeSuivi,
          role: 'GESTIONNAIRE',
          commande: const {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'EN_ATTENTE',
            'payee': true,
            'ligne_livree': true,
          },
          rechercherParPhoto: (_, catalogue) async {
            codesProposes = catalogue.map((produit) => produit.code).toList();
            return catalogue.single;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Saisie manuelle de secours'), findsNothing);
    await activerModeReception(tester);
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    expect(codesProposes, ['001']);
    expect(quantiteRecue, 0);
    expect(find.text('Non livré'), findsNothing);
    await tester.tap(find.byTooltip('Réceptionner cet article'));
    await tester.pumpAndSettle();
    expect(quantiteRecue, 1);
    expect(find.text('Reçu : 1 / 2'), findsWidgets);
  });

  testWidgets('la révocation pendant la photo empêche la réception', (
    tester,
  ) async {
    lignesBon.single['receptionnable'] = true;
    accesReception = true;
    final choix = Completer<Produit?>();
    await tester.pumpWidget(
      MaterialApp(
        home: ReceptionCommandePage(
          suivreReception: _pasDeSuivi,
          role: 'GESTIONNAIRE',
          commande: const {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'EN_ATTENTE',
            'payee': true,
            'ligne_livree': true,
          },
          rechercherParPhoto: (_, __) => choix.future,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await activerModeReception(tester);
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pump();
    accesReception = false;
    choix.complete(Donnees.produits.single);
    await tester.pumpAndSettle();
    expect(quantiteRecue, 0);
    expect(find.byTooltip('Rechercher par photo'), findsNothing);
    expect(
      find.textContaining('réception n’est pas autorisée'),
      findsOneWidget,
    );
  });

  for (final (role, autorise, ligneLivree) in [
    ('GESTIONNAIRE', false, true),
    ('PROPRIETAIRE', false, false),
    ('VENDEUR', true, true),
  ]) {
    testWidgets('masque la réception pour $role sans droit ou bon prêt '
        '($autorise, $ligneLivree)', (tester) async {
      accesReception = autorise;
      await tester.pumpWidget(
        MaterialApp(
          home: ReceptionCommandePage(
            suivreReception: _pasDeSuivi,
            role: role,
            commande: {
              'id': 'bon',
              'reference': 'CMD-TEST',
              'statut': 'EN_ATTENTE',
              'payee': false,
              'ligne_livree': ligneLivree,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Réceptionner le code saisi'), findsNothing);
      expect(find.byTooltip('Passer en mode réception'), findsNothing);
      expect(find.byTooltip('Réceptionner cet article'), findsNothing);
    });
  }

  testWidgets('recharge le catalogue quand une réception réactive un article', (
    tester,
  ) async {
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': true,
      },
    ];
    Donnees.produits = [];
    await tester.pumpWidget(
      const MaterialApp(
        home: ReceptionCommandePage(
          suivreReception: _pasDeSuivi,
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'EN_ATTENTE',
            'payee': true,
            'ligne_livree': true,
          },
          role: 'PROPRIETAIRE',
        ),
      ),
    );
    await tester.pumpAndSettle();
    final dynamic etat = tester.state(find.byType(ReceptionCommandePage));
    await etat.receptionner('001');
    await tester.pump();
    expect(Donnees.produits.single.code, '001');
    expect(Donnees.produits.single.stock, 4);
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
    await tester.tap(find.byTooltip('Modifier le bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Enregistrer un règlement pour le bon'));
    await tester.pumpAndSettle();
    expect(find.textContaining('sera verrouillée'), findsOneWidget);
    await tester.tap(find.text('MARQUER PAYÉ'));
    await tester.pumpAndSettle();
    expect(paiements.single['p_commande_id'], 'bon');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('PAYÉE'), findsOneWidget);
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    expect(find.text('MARQUER PAYÉ'), findsNothing);
  });

  testWidgets('retire les actions de paiement et de reprise du menu', (
    tester,
  ) async {
    bons = [
      {
        'id': 'parent',
        'reference': 'CMD-PARENT',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'total_devise': 200,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    expect(find.text('MARQUER PAYÉ'), findsNothing);
    expect(find.text('REPRENDRE UN SOUS-BON EN ATTENTE'), findsNothing);
  });

  testWidgets('masque les sous-bons de la liste principale', (tester) async {
    bons = [
      {
        'id': 'parent',
        'reference': 'CMD-PARENT',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'statut_paiement': 'PAYE',
        'total_devise': 100,
        'devise': 'FCFA',
      },
      {
        'id': 'child',
        'reference': 'CMD-CHILD',
        'bon_principal_id': 'parent',
        'reference_bon_principal': 'CMD-PARENT',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'statut_paiement': 'PAYE',
        'total_devise': 50,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('CMD-PARENT'), findsOneWidget);
    expect(find.text('CMD-CHILD'), findsNothing);
  });

  testWidgets('la carte ouvre le mode prêt pour réception sans icône', (
    tester,
  ) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'ligne_livree': true,
        'total_devise': 100,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesFournisseurPage(
          role: 'PROPRIETAIRE',
          suivreReception: _pasDeSuivi,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('CMD-TEST'));
    await tester.pumpAndSettle();
    expect(find.text('PRÊT POUR RÉCEPTION'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Réceptionner le bon'), findsNothing);
    await tester.tap(find.text('CMD-TEST'));
    await tester.pumpAndSettle();
    expect(find.text('PRÊT POUR RÉCEPTION'), findsOneWidget);
  });

  testWidgets(
    'le paiement direct affiche une ligne sans détails retournables',
    (tester) async {
      bons = [
        {
          'id': 'parent',
          'reference': 'CMD-PARENT',
          'fournisseur_id': 'cm',
          'statut': 'EN_ATTENTE',
          'payee': true,
          'statut_paiement': 'PAYE',
          'total_devise': 100,
          'devise': 'FCFA',
        },
      ];
      reglementsFournisseur = [
        {
          'id': 'paiement-direct',
          'reference_reglement': 'REG-001',
          'bon_id': 'parent',
          'type': 'PAIEMENT',
          'montant': 100,
          'devise': 'FCFA',
          'created_at': '2026-01-02T10:00:00Z',
          'origine': 'EXTERNE',
          'mode': 'VIREMENT',
          'auteur': 'Test',
          'lignes': [
            {
              'ligne_id': 'ligne-1',
              'code': '001',
              'quantite': 1,
              'montant': 100,
              'montant_remboursable': 100,
            },
          ],
        },
      ];
      lignesBon = [
        {
          'id': 'ligne-1',
          'code': '001',
          'produit': 'Article A',
          'qte_commandee': 1,
          'qte_recue': 0,
          'prix_devise': 100,
          'montant_regle': 100,
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Voir le bon de commande'));
      await tester.pumpAndSettle();
      expect(find.text('BON DE RÉCEPTION'), findsOneWidget);
      expect(find.byIcon(Icons.payments_outlined), findsNothing);
      await tester.ensureVisible(find.text('HISTORIQUE DES RÈGLEMENTS'));
      expect(find.text('HISTORIQUE DES RÈGLEMENTS'), findsOneWidget);
      final ligne = tester
          .widget<DataTable>(find.byType(DataTable))
          .rows
          .single;
      expect((ligne.cells[0].child as Tooltip).message, 'REG-001');
      expect((ligne.cells[1].child as Text).data, '');
      expect((ligne.cells[2].child as Text).data, '');
      expect((ligne.cells[3].child as Text).data, '100 FCFA');
      expect((ligne.cells[4].child as Text).data, '2026-01-02T10:00:00Z');
      expect((ligne.cells[5].child as Text).data, 'Externe');
      expect((ligne.cells[6].child as Text).data, 'PAYÉ');
      expect((ligne.cells[7].child as Text).data, '');
      expect(find.byTooltip('Retourner ce règlement'), findsNothing);
    },
  );

  testWidgets('le retour intégral du règlement est accessible dans l’édition', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1800, 2200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'parent',
        'reference': 'CMD-PARENT',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'statut_paiement': 'PARTIEL',
        'total_devise': 200,
        'devise': 'FCFA',
        'updated_at': '2026-01-01T10:00:00Z',
      },
      {
        'id': 'sous-bon',
        'reference': 'CMD-SOUS',
        'bon_principal_id': 'parent',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 100,
        'devise': 'FCFA',
      },
    ];
    reglementsFournisseur = [
      {
        'id': 'paiement-1',
        'bon_id': 'sous-bon',
        'bon_principal_id': 'parent',
        'reference': 'CMD-SOUS',
        'type': 'PAIEMENT',
        'montant': 100,
        'devise': 'FCFA',
        'lignes': [
          {
            'ligne_id': 'ligne-1',
            'code': '001',
            'montant': 100,
            'montant_remboursable': 100,
          },
        ],
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Modifier le bon'));
    await tester.pumpAndSettle();
    final historique = find.text('HISTORIQUE DES RÈGLEMENTS');
    await tester.scrollUntilVisible(
      historique,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byTooltip('Retourner ce règlement'));
    await tester.tap(find.byTooltip('Retourner ce règlement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Retour intégral'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER LE RETOUR'));
    await tester.pumpAndSettle();
    expect(retoursIntegrals, hasLength(1));
    expect(retoursIntegrals.single['p_paiement_initial_id'], 'paiement-1');
    expect(retoursIntegrals.single['p_cle_operation'], isA<String>());
  });

  testWidgets('place le paiement après la référence et signale les retards', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      for (final (id, statut, date) in [
        ('retard', 'EN_ATTENTE', '2000-01-01'),
        ('partiel', 'PARTIELLE', '2000-01-01'),
        ('futur', 'EN_ATTENTE', '2099-01-01'),
        ('recu', 'RECUE', '2000-01-01'),
      ])
        {
          'id': id,
          'reference': 'CMD-$id',
          'fournisseur_id': 'cm',
          'statut': statut,
          'date_prevue': date,
          'payee': true,
          'total_devise': 100,
          'devise': 'FCFA',
        },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    final carte = find.ancestor(
      of: find.text('CMD-retard'),
      matching: find.byType(Card),
    );
    final titre = find
        .descendant(of: carte, matching: find.byType(ListTile))
        .first;
    final reference = find.descendant(
      of: titre,
      matching: find.text('CMD-retard'),
    );
    final paiement = find.descendant(of: titre, matching: find.text('PAYÉE'));
    expect(
      tester.getTopLeft(paiement).dx,
      greaterThan(tester.getTopLeft(reference).dx),
    );
    final badgePaiement = tester.widget<Container>(
      find.ancestor(of: paiement, matching: find.byType(Container)).first,
    );
    expect(
      (badgePaiement.decoration as BoxDecoration).color,
      Colors.amber.shade100,
    );
    expect(find.text('RETARD'), findsNWidgets(2));
    final badge = tester.widget<Container>(
      find
          .ancestor(
            of: find.text('RETARD').first,
            matching: find.byType(Container),
          )
          .first,
    );
    expect((badge.decoration! as BoxDecoration).color, Colors.red.shade700);
    expect(tester.takeException(), isNull);
  });

  testWidgets('un report réaffiche PAYÉE jusqu’à confirmation', (tester) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-REPORT',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'date_prevue': '2099-01-01',
        'payee': true,
        'statut_paiement': 'PAYE',
        'livre': true,
        'livraison_complete': true,
        'livraison_reportee': true,
        'total_devise': 100,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('PAYÉE'), findsOneWidget);
    final badgeReporte = tester.widget<Container>(
      find
          .ancestor(of: find.text('PAYÉE'), matching: find.byType(Container))
          .first,
    );
    expect(
      (badgeReporte.decoration as BoxDecoration).color,
      Colors.amber.shade100,
    );
    expect(find.text('PAYÉE ET LIVRÉE'), findsNothing);
    expect(find.text('RETARD'), findsNothing);
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    expect(find.text('MARQUER LIVRÉ'), findsNothing);
    expect(find.text('REPOUSSER LA LIVRAISON'), findsNothing);
    Navigator.of(tester.element(find.byTooltip('Actions du bon'))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voir le bon de commande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Livrer'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(requetes.single['p_bon_id'], 'bon');
    expect(find.text('Livrer'), findsNothing);
    expect(find.text('Reporter'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('PAYÉE'), findsOneWidget);
    expect(find.text('PAYÉE ET LIVRÉE'), findsNothing);
    final badgeLivre = tester.widget<Container>(
      find
          .ancestor(of: find.text('PAYÉE'), matching: find.byType(Container))
          .first,
    );
    expect(
      (badgeLivre.decoration as BoxDecoration).color,
      Colors.amber.shade100,
    );
    final livraison = tester.widget<Chip>(find.widgetWithText(Chip, 'LIVRÉE'));
    expect(livraison.backgroundColor, Colors.amber.shade100);
  });

  testWidgets('affiche REÇUE en vert et LIVRÉE en jaune', (tester) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-RECU',
        'fournisseur_id': 'cm',
        'statut': 'RECUE',
        'payee': true,
        'statut_paiement': 'PAYE',
        'livre': true,
        'livraison_complete': true,
        'total_devise': 100,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();

    final paiement = tester.widget<Container>(
      find
          .ancestor(of: find.text('PAYÉE'), matching: find.byType(Container))
          .first,
    );
    final livraison = tester.widget<Chip>(find.widgetWithText(Chip, 'LIVRÉE'));
    final reception = tester.widget<Chip>(find.widgetWithText(Chip, 'REÇUE'));
    expect((paiement.decoration as BoxDecoration).color, Colors.amber.shade100);
    expect(livraison.backgroundColor, Colors.amber.shade100);
    expect(reception.backgroundColor, vertC);
  });

  testWidgets('un bon payé partiellement livré reste en jaune', (tester) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-LIVRAISON-PARTIELLE',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'statut_paiement': 'PAYE',
        'livraison_partielle': true,
        'total_devise': 100,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    final badge = tester.widget<Container>(
      find
          .ancestor(
            of: find.text('LIVRÉ PARTIEL'),
            matching: find.byType(Container),
          )
          .first,
    );
    expect((badge.decoration as BoxDecoration).color, Colors.amber.shade100);
  });

  for (final largeur in [375.0, 1200.0]) {
    testWidgets('présente le pointage de réception à ${largeur}px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(largeur, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      lignesBon = [
        {
          'id': 'l1',
          'code': '001',
          'produit': 'Article',
          'qte_commandee': 4,
          'qte_recue': 1,
          'receptionnable': true,
        },
        {
          'id': 'l2',
          'code': '002',
          'produit': 'Autre',
          'qte_commandee': 2,
          'qte_recue': 0,
          'receptionnable': true,
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: ReceptionCommandePage(
            suivreReception: _pasDeSuivi,
            nomFournisseur: 'Fournisseur test',
            commande: {
              'id': 'bon',
              'reference': 'CF-1',
              'statut': 'EN_ATTENTE',
              'payee': true,
              'livre': true,
              'date_prevue': '2026-12-25',
              'total_devise': 25,
              'devise': 'USD',
            },
            role: 'PROPRIETAIRE',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('BON DE RÉCEPTION'), findsOneWidget);
      expect(find.text('Réception CF-1'), findsOneWidget);
      expect(find.text('Livraison prévue : 25 déc. 2026'), findsOneWidget);
      expect(find.text('Reçu : 1 / 6'), findsOneWidget);
      expect(find.text('Articles pointés : 1 / 2'), findsOneWidget);
      expect(find.text('Achat total : 25 USD'), findsOneWidget);
      expect(find.text('Fournisseur : Fournisseur test'), findsOneWidget);
      expect(find.byTooltip('Scanner un code-barres'), findsOneWidget);
      expect(find.text('Reçu : 1 / 4'), findsOneWidget);
      expect(find.text('Restant : 3'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('partage le lien du bon et affiche son total d’articles', (
    tester,
  ) async {
    const id = 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800';
    await tester.pumpWidget(
      const MaterialApp(
        home: ReceptionCommandePage(
          commande: {
            'id': id,
            'reference': 'CF-1',
            'statut': 'EN_ATTENTE',
            'nombre_articles': 7,
          },
          role: 'PROPRIETAIRE',
          lectureSeule: true,
          consultation: true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager le bon de commande'));
    await tester.pumpAndSettle();
    expect(partage.params?.text, endsWith('/bon-fournisseur/$id'));
    await tester.scrollUntilVisible(
      find.text('TOTAL D’ARTICLES : 7 Articles'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL D’ARTICLES : 7 Articles'), findsOneWidget);
    expect(find.textContaining('Fiche en lecture seule'), findsNothing);
  });

  testWidgets('affiche les actions de livraison sur mobile et desktop', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var livraisonsConfirmees = 0;
    var reports = 0;
    final page = MaterialApp(
      home: ReceptionCommandePage(
        commande: const {
          'id': 'bon',
          'reference': 'CF-1',
          'statut': 'EN_ATTENTE',
        },
        role: 'PROPRIETAIRE',
        marquerLivre: (_) async {
          livraisonsConfirmees++;
          return true;
        },
        repousserLivraison: (_) async {
          reports++;
          return DateTime(2026, 12, 30);
        },
        suivreReception: _pasDeSuivi,
      ),
    );

    for (final largeur in [390.0, 1280.0]) {
      tester.view.physicalSize = Size(largeur, 844);
      await tester.pumpWidget(page);
      await tester.pumpAndSettle();
      expect(find.text('Livrer'), findsOneWidget);
      expect(find.text('Reporter'), findsOneWidget);
      expect(find.byTooltip('Marquer comme livrée'), findsOneWidget);
      expect(find.byTooltip('Repousser la livraison'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }

    await tester.tap(find.text('Reporter'));
    await tester.pumpAndSettle();
    expect(reports, 1);
    await tester.tap(find.text('Livrer'));
    await tester.pumpAndSettle();
    expect(livraisonsConfirmees, 1);
    expect(find.text('Livrer'), findsNothing);
    expect(find.text('Reporter'), findsNothing);
  });

  testWidgets('signale seulement que la réception est non autorisée', (
    tester,
  ) async {
    accesReception = false;
    await tester.pumpWidget(
      const MaterialApp(
        home: ReceptionCommandePage(
          commande: {'id': 'bon', 'reference': 'CF-1', 'statut': 'EN_ATTENTE'},
          role: 'GESTIONNAIRE',
          suivreReception: _pasDeSuivi,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Réception non autorisée.'), findsOneWidget);
    expect(find.textContaining('Fiche en lecture seule'), findsNothing);
  });

  testWidgets('affiche le paiement global et la référence du sous-bon', (
    tester,
  ) async {
    bons = [
      {
        'id': 'principal',
        'reference': 'CMD-PRINCIPAL',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 500,
        'devise': 'FCFA',
        'montant_du': 1000,
        'reste_a_payer': 600,
        'statut_paiement': 'PARTIEL',
      },
      {
        'id': 'sous-bon',
        'reference': 'CMD-SOUS',
        'reference_bon_principal': 'CMD-PRINCIPAL',
        'bon_principal_id': 'principal',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'total_devise': 300,
        'devise': 'FCFA',
        'statut_paiement': 'PAYE',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('PAIEMENT PARTIEL'), findsOneWidget);
    expect(find.textContaining('Total : 500 FCFA'), findsOneWidget);
    expect(find.textContaining('Total global'), findsNothing);
    expect(find.textContaining('Sous-bon de CMD-PRINCIPAL'), findsOneWidget);
    expect(find.text('PAYÉE'), findsOneWidget);
  });

  testWidgets(
    'autorise la réception du bon principal payé et livré localement',
    (tester) async {
      bons = [
        {
          'id': 'principal',
          'reference': 'CMD-PRINCIPAL',
          'fournisseur_id': 'cm',
          'statut': 'EN_ATTENTE',
          'payee': false,
          'paye_localement': true,
          'ligne_livree': true,
          'reception_gestionnaire_autorisee': true,
          'devise': 'FCFA',
          'statut_paiement': 'PARTIEL',
          'updated_at': '2026-01-01T10:00:00Z',
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(home: CommandesFournisseurPage(role: 'GESTIONNAIRE')),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Réceptionner le bon'), findsNothing);
      expect(find.text('PAYÉE'), findsNothing);
    },
  );

  testWidgets('crée un sous-bon avec les quantités sélectionnées', (
    tester,
  ) async {
    bons = [
      {
        'id': 'principal',
        'reference': 'CMD-PRINCIPAL',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 500,
        'devise': 'FCFA',
        'statut_paiement': 'PARTIEL',
        'updated_at': '2026-01-01T10:00:00Z',
      },
    ];
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article A',
        'qte_commandee': 5,
        'qte_recue': 1,
        'prix_devise': 100,
        'photo_commande_url': 'https://example.invalid/1.jpg',
      },
      {
        'id': 'ligne-2',
        'code': '002',
        'produit': 'Article B',
        'qte_commandee': 3,
        'qte_recue': 0,
        'prix_devise': 200,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Modifier le bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Créer un sous-bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choisir la photo du sous-bon').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UTILISER CETTE PHOTO'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Article A'), '2');
    await tester.pumpAndSettle();
    expect(find.text('Montant du sous-bon : 200 FCFA'), findsOneWidget);
    await tester.tap(find.text('CRÉER LE SOUS-BON'));
    await tester.pumpAndSettle();
    expect(requetes.single['p_bon_id'], 'principal');
    expect(modificationsPhotosBon, isEmpty);
    expect(requetes.single['p_lignes'], [
      {
        'ligne_id': 'ligne-1',
        'quantite': 2,
        'photo_url': 'https://example.invalid/2.jpg',
      },
    ]);
    expect(find.byType(ModifierBonCommandePage), findsOneWidget);
    expect(find.text('SOUS-BONS ASSOCIÉS'), findsOneWidget);
    expect(find.text('CMD-SOUS'), findsOneWidget);
  });

  testWidgets('reprend le même sous-bon après perte de réponse', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'principal',
        'reference': 'CMD-PRINCIPAL',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 500,
        'devise': 'FCFA',
        'statut_paiement': 'PARTIEL',
        'updated_at': '2026-01-01T10:00:00Z',
      },
    ];
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article A',
        'qte_commandee': 5,
        'qte_recue': 0,
        'prix_devise': 100,
        'photo_commande_url': 'https://example.invalid/1.jpg',
      },
    ];
    reponseSousBonPerdue = true;
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Modifier le bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Créer un sous-bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Choisir la photo du sous-bon').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UTILISER CETTE PHOTO'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Article A'), '5');
    await tester.tap(find.text('CRÉER LE SOUS-BON'));
    await tester.pumpAndSettle();
    expect(requetes, hasLength(1));
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Créer un sous-bon'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Un sous-bon est en attente'), findsOneWidget);
    await tester.tap(find.text('REPRENDRE LE SOUS-BON'));
    await tester.pumpAndSettle();
    expect(requetes, hasLength(2));
    expect(requetes.last, requetes.first);
    expect(requetes.first['p_lignes'], [
      {
        'ligne_id': 'ligne-1',
        'quantite': 5,
        'photo_url': 'https://example.invalid/2.jpg',
      },
    ]);
    expect(modificationsPhotosBon, isEmpty);
  });

  testWidgets('enregistre un paiement partiel interne par article', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 500,
        'devise': 'FCFA',
        'statut_paiement': 'NON_PAYE',
      },
    ];
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article A',
        'qte_commandee': 5,
        'qte_recue': 0,
        'prix_devise': 100,
        'montant_regle': 0,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voir le bon de commande').first);
    await tester.pumpAndSettle();
    await tester.tap(
      find.byTooltip('Enregistrer un paiement pour cet article'),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Quantité'), '2');
    await tester.enterText(
      find.widgetWithText(TextField, 'Montant FCFA'),
      '175',
    );
    await tester.tap(find.text('Externe'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Trésorerie interne').last);
    await tester.pumpAndSettle();
    expect(find.text('Solde disponible : 10000 FCFA'), findsOneWidget);
    await tester.tap(find.text('ENREGISTRER').last);
    await tester.pumpAndSettle();
    expect(paiements.single['p_bon_id'], 'bon');
    expect(paiements.single['p_montant'], '175');
    expect(paiements.single['p_origine'], 'INTERNE');
    expect(paiements.single['p_compte'], 'ESPECE');
    expect(paiements.single['p_lignes'], [
      {'ligne_id': 'ligne-1', 'quantite': 2, 'montant': '175'},
    ]);
  });

  testWidgets(
    'reprend le même règlement après perte de réponse et réouverture',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bons = [
        {
          'id': 'bon',
          'reference': 'CMD-TEST',
          'fournisseur_id': 'cm',
          'statut': 'EN_ATTENTE',
          'payee': false,
          'devise': 'FCFA',
          'statut_paiement': 'NON_PAYE',
        },
      ];
      lignesBon = [
        {
          'id': 'ligne-1',
          'code': '001',
          'produit': 'Article A',
          'qte_commandee': 5,
          'qte_recue': 0,
          'prix_devise': 100,
          'montant_regle': 0,
        },
      ];
      reponsePaiementPerdue = true;
      await tester.pumpWidget(
        const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Voir le bon de commande').first);
      await tester.pumpAndSettle();
      await tester.tap(
        find.byTooltip('Enregistrer un paiement pour cet article'),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Quantité'), '2');
      await tester.enterText(
        find.widgetWithText(TextField, 'Montant FCFA'),
        '175',
      );
      await tester.tap(find.text('ENREGISTRER').last);
      await tester.pumpAndSettle();
      expect(paiements, hasLength(1));
      expect(find.text('REPRENDRE'), findsOneWidget);
      await tester.tap(find.text('ANNULER').last);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
      bons = [
        {
          ...bons.single,
          'payee': true,
          'paye_localement': true,
          'statut_paiement': 'PAYE',
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions du bon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('REPRENDRE UN RÈGLEMENT EN ATTENTE'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Règlement en attente'), findsOneWidget);
      await tester.tap(find.text('REPRENDRE'));
      await tester.pumpAndSettle();
      expect(paiements, hasLength(2));
      expect(paiements[1], paiements[0]);
    },
  );

  testWidgets('utilise le taux USD global sans saisie par bon', (tester) async {
    bons = [
      {
        'id': 'bon-usd',
        'reference': 'CMD-USD',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 100,
        'devise': 'USD',
        'statut_paiement': 'NON_PAYE',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    expect(find.text('RENSEIGNER LE TAUX USD'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    fournisseurArticle = 'cn';
    fournisseurEtrangerDisponible = true;
    await tester.pumpWidget(
      const MaterialApp(
        home: NouveauBonCommandePage(initialQuantites: {'001': 1}),
      ),
    );
    await tester.pumpAndSettle();
    await choisirGroupe(tester);
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Chine').last);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Taux global : 1 USD = 600 FCFA'),
      findsOneWidget,
    );
    expect(find.text('TAUX'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'affiche les colonnes d’historique sans inventer origine ou date',
    (tester) async {
      bons = [
        {
          'id': 'bon',
          'reference': 'CMD-TEST',
          'fournisseur_id': 'cm',
          'statut': 'EN_ATTENTE',
          'payee': false,
          'total_devise': 500,
          'devise': 'FCFA',
          'statut_paiement': 'PARTIEL',
        },
        {
          'id': 'sous-bon',
          'reference': 'CMD-SOUS',
          'bon_principal_id': 'bon',
          'fournisseur_id': 'cm',
          'statut': 'EN_ATTENTE',
          'payee': false,
          'total_devise': 100,
          'devise': 'FCFA',
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();
      await ouvrirHistoriqueDepuisDetails(tester);
      expect(find.text('100 FCFA'), findsOneWidget);
      expect(find.text('200 FCFA'), findsOneWidget);
      expect(find.text('Date'), findsOneWidget);
      expect(find.text('Origine'), findsOneWidget);
      expect(find.text('Historique importé'), findsOneWidget);
    },
  );

  testWidgets('affiche les sous-bons et leurs compteurs dans le détail', (
    tester,
  ) async {
    bons = [
      {
        'id': 'principal',
        'reference': 'CMD-PRINCIPAL',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 200,
        'devise': 'FCFA',
        'statut_paiement': 'PARTIEL',
        'nombre_articles': 3,
        'nombre_sous_bons': 1,
      },
      {
        'id': 'sous-bon',
        'reference': 'CMD-SOUS',
        'bon_principal_id': 'principal',
        'reference_bon_principal': 'CMD-PRINCIPAL',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'total_devise': 50,
        'devise': 'FCFA',
        'statut_paiement': 'PAYE',
        'nombre_articles': 1,
      },
    ];
    lignesParBon = {
      'principal': [
        {
          'id': 'ligne-parent',
          'code': '001',
          'produit': 'Article Parent',
          'qte_commandee': 2,
          'qte_recue': 0,
          'prix_devise': 100,
          'montant_regle': 100,
        },
      ],
      'sous-bon': [
        {
          'id': 'ligne-sous',
          'code': '002',
          'produit': 'Article Sous',
          'qte_commandee': 1,
          'qte_recue': 0,
          'prix_devise': 50,
          'montant_regle': 50,
        },
      ],
    };
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Lignes d’articles : 3'), findsOneWidget);
    expect(find.textContaining('Sous-bons : 1'), findsOneWidget);

    await tester.tap(find.byTooltip('Voir le bon de commande').first);
    await tester.pumpAndSettle();
    expect(find.text('SOUS-BONS ASSOCIÉS (1)'), findsOneWidget);
    expect(find.textContaining('Articles : 1'), findsOneWidget);
    final carteSousBon = find.ancestor(
      of: find.text('CMD-SOUS'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: carteSousBon,
        matching: find.widgetWithText(Chip, 'PAYÉ'),
      ),
      findsOneWidget,
    );
    final tuileSousBon = tester.widget<ListTile>(
      find.descendant(of: carteSousBon, matching: find.byType(ListTile)),
    );
    expect(
      find.descendant(
        of: find.byWidget(tuileSousBon.trailing!),
        matching: find.widgetWithText(Chip, 'PAYÉ'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: carteSousBon, matching: find.text('PAYÉE')),
      findsNothing,
    );
    final recherche = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(recherche, '002 sous');
    await tester.pumpAndSettle();
    expect(find.text('Article Sous · 002'), findsOneWidget);
    expect(find.text('Aucun article trouvé.'), findsNothing);
    await tester.enterText(recherche, 'introuvable');
    await tester.pumpAndSettle();
    expect(find.text('Aucun article trouvé.'), findsOneWidget);
    await tester.enterText(recherche, '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('CMD-SOUS'));
    await tester.pumpAndSettle();
    expect(find.text('SOUS BON DE COMMANDE'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'PAYÉ'), findsOneWidget);
    expect(find.text('Article Sous'), findsOneWidget);
    expect(find.byTooltip('Article payé'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('place le badge payé à droite, avec la livraison si applicable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignesBon = [];
    await tester.pumpWidget(
      MaterialApp(
        home: ReceptionCommandePage(
          commande: {
            'id': 'parent',
            'reference': 'CMD-PARENT',
            'statut': 'EN_ATTENTE',
          },
          role: 'PROPRIETAIRE',
          lectureSeule: true,
          sousBons: [
            {
              'id': 'livre',
              'reference': 'CMD-261216-0654A040578A',
              'payee': true,
              'livre': true,
            },
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final carte = find.ancestor(
      of: find.text('CMD-261216-0654A040578A'),
      matching: find.byType(Card),
    );
    final tuile = tester.widget<ListTile>(
      find.descendant(of: carte, matching: find.byType(ListTile)),
    );
    final droite = find.byWidget(tuile.trailing!);
    expect(
      find.descendant(
        of: droite,
        matching: find.widgetWithText(Chip, 'PAYÉ ET LIVRÉ'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: droite, matching: find.text('LIVRÉE')),
      findsNothing,
    );
    expect(
      find.descendant(of: carte, matching: find.text('PAYÉE')),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('recherche les articles des sous-bons dans le bon parent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignesParBon = {
      'parent': [
        {
          'id': 'ligne-parent',
          'code': '001',
          'produit': 'Parent',
          'qte_commandee': 2,
          'qte_recue': 0,
          'prix_devise': 100,
        },
      ],
      'enfant': [
        {
          'id': 'ligne-enfant',
          'code': '002',
          'produit': 'Produit enfant',
          'qte_commandee': 1,
          'qte_recue': 0,
          'prix_devise': 100,
        },
      ],
    };
    final ouverts = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: ModifierBonCommandePage(
          commande: {
            'id': 'parent',
            'reference': 'CMD-PARENT',
            'fournisseur_id': 'cm',
            'statut': 'EN_ATTENTE',
            'devise': 'FCFA',
            'updated_at': 'version',
          },
          sousBons: const [
            {
              'id': 'enfant',
              'bon_principal_id': 'parent',
              'reference': 'CMD-ENFANT',
              'statut': 'EN_ATTENTE',
            },
          ],
          modifierSousBon: (bon) async => ouverts.add(bon['id'].toString()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final recherches = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(recherches.last, '002 enfant');
    await tester.pumpAndSettle();
    final resultat = find.text('Produit enfant · 002');
    expect(resultat, findsOneWidget);
    expect(find.text('Aucun article trouvé.'), findsNothing);
    await tester.tap(resultat);
    await tester.pumpAndSettle();
    expect(ouverts, ['enfant']);
  });

  testWidgets('ouvre un sous-bon non payé en mode modification', (
    tester,
  ) async {
    bons = [
      {
        'id': 'parent',
        'reference': 'CMD-PARENT',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 200,
        'devise': 'FCFA',
        'updated_at': '2026-01-01T10:00:00Z',
      },
      {
        'id': 'child',
        'reference': 'CMD-CHILD',
        'bon_principal_id': 'parent',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'statut_paiement': 'PARTIEL',
        'total_devise': 100,
        'devise': 'FCFA',
        'updated_at': '2026-01-01T10:00:00Z',
      },
    ];
    lignesParBon = {
      'parent': [
        {
          'id': 'ligne-parent',
          'code': '001',
          'produit': 'Article Parent',
          'qte_commandee': 2,
          'qte_recue': 0,
          'prix_devise': 100,
          'montant_regle': 0,
        },
      ],
      'child': [
        {
          'id': 'ligne-child',
          'code': '002',
          'produit': 'Article Child',
          'qte_commandee': 1,
          'qte_recue': 0,
          'prix_devise': 100,
          'montant_regle': 0,
        },
      ],
    };
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Modifier le bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CMD-CHILD'));
    await tester.pumpAndSettle();
    expect(find.text('SOUS BON DE COMMANDE · CMD-CHILD'), findsOneWidget);
    expect(
      find.byTooltip('Enregistrer un règlement pour le bon'),
      findsOneWidget,
    );
    expect(find.widgetWithText(Chip, 'PAIEMENT PARTIEL'), findsOneWidget);
    await tester.tap(find.byTooltip('Enregistrer un règlement pour le bon'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Le solde de ce sous-bon'), findsOneWidget);
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(find.text('SOUS BON DE COMMANDE · CMD-CHILD'), findsOneWidget);
    expect(paiements, isEmpty);
    await tester.tap(find.byTooltip('Enregistrer un règlement pour le bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MARQUER PAYÉ'));
    await tester.pumpAndSettle();
    expect(paiements.single['p_commande_id'], 'child');
    expect(find.text('SOUS BON DE COMMANDE · CMD-CHILD'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'PAYÉ'), findsOneWidget);
    expect(bons.firstWhere((bon) => bon['id'] == 'parent')['payee'], isFalse);
  });

  testWidgets('propose un remboursement lié à un règlement individuel', (
    tester,
  ) async {
    reglementsFournisseur = [
      {
        'id': 'paiement-1',
        'bon_id': 'bon',
        'reference': 'CMD-TEST',
        'type': 'PAIEMENT',
        'montant': 100,
        'devise': 'FCFA',
        'created_at': '2026-01-01',
        'origine': 'EXTERNE',
        'mode': 'VIREMENT',
        'auteur': 'Test',
        'lignes': [
          {
            'ligne_id': 'ligne-1',
            'code': '001',
            'produit': 'Article A',
            'quantite': 1,
            'montant': 100,
            'montant_remboursable': 100,
          },
        ],
      },
    ];
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 500,
        'devise': 'FCFA',
        'statut_paiement': 'PARTIEL',
      },
      {
        'id': 'sous-bon',
        'reference': 'CMD-SOUS',
        'bon_principal_id': 'bon',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 100,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Modifier le bon'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('HISTORIQUE DES RÈGLEMENTS'));

    await tester.tap(find.byTooltip('Retourner ce règlement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remboursement partiel'));
    await tester.pumpAndSettle();
    expect(find.text('Enregistrer un remboursement'), findsOneWidget);
    final montant = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Montant FCFA'),
    );
    expect(montant.controller?.text, '100');
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(paiements, hasLength(1));
    expect(paiements.single['p_paiement_initial_id'], 'paiement-1');
    expect(paiements.single['p_montant'], '100');
    expect(paiements.single['p_lignes'], [
      {'ligne_id': 'ligne-1', 'quantite': 1, 'montant': '100'},
    ]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('filtre l’historique des règlements par bon ou par article', (
    tester,
  ) async {
    reglementsFournisseur = [
      {
        'reference': 'CMD-TEST',
        'type': 'PAIEMENT',
        'montant': 100,
        'devise': 'FCFA',
        'created_at': '2026-01-01',
        'origine': 'EXTERNE',
        'mode': 'VIREMENT',
        'auteur': 'Test',
        'lignes': [
          {'ligne_id': 'l1', 'code': '001', 'produit': 'Article A'},
        ],
      },
      {
        'reference': 'CMD-SOUS',
        'type': 'PAIEMENT',
        'montant': 50,
        'devise': 'FCFA',
        'created_at': '2026-01-02',
        'origine': 'EXTERNE',
        'mode': 'VIREMENT',
        'auteur': 'Test',
        'lignes': [
          {'ligne_id': 'l2', 'code': '002', 'produit': 'Article B'},
        ],
      },
    ];
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 500,
        'devise': 'FCFA',
        'statut_paiement': 'PARTIEL',
      },
      {
        'id': 'sous-bon',
        'reference': 'CMD-SOUS',
        'bon_principal_id': 'bon',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'total_devise': 100,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await ouvrirHistoriqueDepuisDetails(tester);
    expect(find.text('100 FCFA'), findsOneWidget);
    expect(find.text('50 FCFA'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('filtre-historique-reference')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CMD-SOUS').last);
    await tester.pumpAndSettle();
    expect(find.text('100 FCFA'), findsNothing);
    expect(find.text('50 FCFA'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('filtre-historique-reference')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tous les bons').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filtre-historique-article')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('001').last);
    await tester.pumpAndSettle();
    expect(find.text('100 FCFA'), findsOneWidget);
    expect(find.text('50 FCFA'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('importe un reçu PDF sur le bon fournisseur', (tester) async {
    recusTeleverses.clear();
    selecteurRecu.contenu = Uint8List.fromList('%PDF-test'.codeUnits);
    lignesBon.single['id'] = 'ligne-1';
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'updated_at': '2026-01-01T10:00:00Z',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Modifier le bon'));
    await tester.pumpAndSettle();
    final importer = find.text('IMPORTER UN REÇU OU UNE PREUVE DE PAIEMENT');
    await tester.ensureVisible(importer);
    await tester.tap(importer);
    await tester.pumpAndSettle();
    expect(recusTeleverses, hasLength(1));
    expect(recusTeleverses.single, contains('/bon/recu-'));
    expect(recusTeleverses.single, endsWith('.pdf'));
    expect(find.text('Justificatif enregistré.'), findsOneWidget);
    expect(find.text('Justificatif 1'), findsOneWidget);
    selecteurRecu.contenu = Uint8List.fromList('fichier invalide'.codeUnits);
    await tester.tap(importer);
    await tester.pumpAndSettle();
    expect(recusTeleverses, hasLength(1));
    expect(find.textContaining('PDF, JPEG ou PNG valide'), findsOneWidget);
    selecteurRecu.contenu = Uint8List.fromList('%PDF-test'.codeUnits);
    await tester.ensureVisible(find.byTooltip('Remplacer le justificatif'));
    await tester.tap(find.byTooltip('Remplacer le justificatif'));
    await tester.pumpAndSettle();
    expect(recusTeleverses, hasLength(2));
    expect(recusSupprimes, ['bon/recu-test.pdf']);
    await tester.tap(find.byTooltip('Supprimer le justificatif'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER').last);
    await tester.pumpAndSettle();
    expect(recusSupprimes, ['bon/recu-test.pdf', 'bon/recu-test.pdf']);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voir le bon de commande'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('REÇUS ET PREUVES DE PAIEMENT'));
    expect(find.text('Justificatif 1'), findsOneWidget);
    expect(find.byTooltip('Supprimer le justificatif'), findsNothing);
  });

  testWidgets('regroupe les filtres des bons et conserve la sélection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {'id': 'a', 'reference': 'BON-ATTENTE', 'statut': 'EN_ATTENTE'},
      {'id': 'b', 'reference': 'BON-RECU', 'statut': 'RECUE'},
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Archives'), findsNothing);
    await choisirStatutBon(tester, 'Reçus');
    expect(find.text('BON-ATTENTE'), findsNothing);
    expect(find.text('BON-RECU'), findsOneWidget);
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byKey(const ValueKey('filtre-statut-bon')),
          )
          .initialValue,
      'RECUE',
    );
  });

  testWidgets('recherche les bons par scan d’article et réinitialise', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const canauxScanner = [
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/method'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/event'),
      MethodChannel('dev.steenbakker.mobile_scanner/scanner/deviceOrientation'),
    ];
    for (final canal in canauxScanner) {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        canal,
        (appel) async => appel.method == 'state'
            ? 0
            : (appel.method == 'request' ? false : null),
      );
    }
    addTearDown(() {
      for (final canal in canauxScanner) {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          canal,
          null,
        );
      }
    });
    bons = [
      {'id': 'parent', 'reference': 'BON-PARENT', 'statut': 'EN_ATTENTE'},
      {'id': 'autre', 'reference': 'BON-AUTRE', 'statut': 'EN_ATTENTE'},
      {
        'id': 'sous',
        'reference': 'BON-SOUS',
        'bon_principal_id': 'parent',
        'statut': 'EN_ATTENTE',
      },
    ];
    lignesParBon = {
      'parent': [],
      'autre': [
        {'code': '999'},
      ],
      'sous': [
        {'code': '001'},
      ],
    };
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    Future<void> scanner() async {
      await tester.tap(find.byTooltip('Scanner un article'));
      await tester.pumpAndSettle();
      Navigator.of(tester.element(find.byType(ScannerPage))).pop('001');
      await tester.pumpAndSettle();
    }

    await scanner();
    expect(find.text('BON-PARENT'), findsOneWidget);
    expect(find.text('BON-AUTRE'), findsNothing);
    await tester.tap(find.byTooltip('Effacer la recherche'));
    await tester.pumpAndSettle();
    expect(find.text('BON-PARENT'), findsOneWidget);
    expect(find.text('BON-AUTRE'), findsOneWidget);
    erreurLignesBon = true;
    await scanner();
    expect(
      find.textContaining('Recherche des bons impossible'),
      findsOneWidget,
    );
    erreurLignesBon = false;
    await tester.tap(find.text('RÉESSAYER'));
    await tester.pumpAndSettle();
    expect(find.text('BON-PARENT'), findsOneWidget);
    expect(find.text('BON-AUTRE'), findsNothing);
  });

  testWidgets('recherche les bons par photo d’article', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    selecteur.contenu = photoAvecCodeBarres(
      Uint8List.fromList(image.encodeJpg(image.Image(width: 720, height: 480))),
      '001',
    );
    addTearDown(() => selecteur.contenu = null);
    bons = [
      {'id': 'a', 'reference': 'BON-ARTICLE', 'statut': 'EN_ATTENTE'},
      {'id': 'b', 'reference': 'BON-AUTRE', 'statut': 'EN_ATTENTE'},
    ];
    lignesParBon = {
      'a': [
        {'code': '001'},
      ],
      'b': [
        {'code': '002'},
      ],
    };
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rechercher un article par photo'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Choisir dans la galerie'));
      for (var i = 0; i < 120; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
        if (find.text('BON-AUTRE').evaluate().isEmpty &&
            find.text('BON-ARTICLE').evaluate().isNotEmpty) {
          return;
        }
      }
      throw StateError('La recherche par photo ne s’est pas terminée.');
    });
  });

  testWidgets('masque la photo et le scan sur ordinateur', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Rechercher un article par photo'), findsNothing);
    expect(find.byTooltip('Scanner un article'), findsNothing);
    expect(find.text('Filtres'), findsOneWidget);
  });

  testWidgets('présente nouveau bon en bouton blanc', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    final bouton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'NOUVEAU BON'),
    );
    expect(bouton.style!.backgroundColor!.resolve({}), Colors.white);
    expect(bouton.style!.foregroundColor!.resolve({}), bleuNuit);
    expect(bouton.style!.shape!.resolve({}), isA<StadiumBorder>());
  });

  testWidgets('aligne les statuts du bon dans le tableau sur ordinateur', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'bon',
        'reference': 'BON-STATUT',
        'statut': 'EN_ATTENTE',
        'statut_paiement': 'PARTIEL',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    final paiement = tester.getCenter(find.text('PAIEMENT PARTIEL'));
    final livraison = tester.getCenter(find.text('À LIVRER'));
    final reception = tester.getCenter(find.text('EN_ATTENTE'));
    expect(livraison.dy, closeTo(paiement.dy, 2));
    expect(reception.dy, closeTo(paiement.dy, 2));
    expect(livraison.dx, greaterThan(paiement.dx));
    expect(reception.dx, greaterThan(livraison.dx));
    expect(tester.takeException(), isNull);
  });

  for (final (largeur, action) in [
    (400.0, 'ligne'),
    (400.0, 'oeil'),
    (400.0, 'modifier'),
    (1200.0, 'ligne'),
  ]) {
    testWidgets('retrouve la position du bon après $action à $largeur px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(largeur, 650);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bons = [
        for (var index = 0; index < 20; index++)
          {
            'id': 'position-$index',
            'reference': 'POSITION-$index',
            'statut': 'EN_ATTENTE',
          },
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: CommandesFournisseurPage(
            role: 'PROPRIETAIRE',
            suivreReception: _pasDeSuivi,
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bon = find.text('POSITION-12');
      final liste = find.descendant(
        of: find.byType(RefreshIndicator),
        matching: find.byType(ListView),
      );
      final controller = tester.widget<ListView>(liste).controller!;
      controller.jumpTo(
        (controller.offset + tester.getTopLeft(bon).dy - 300).clamp(
          0.0,
          controller.position.maxScrollExtent,
        ),
      );
      await tester.pumpAndSettle();
      final positionAvant = tester.getTopLeft(bon).dy;
      final cible = switch (action) {
        'oeil' => find.byTooltip('Voir le bon de commande').at(12),
        'modifier' => find.byTooltip('Modifier le bon').at(12),
        _ => bon,
      };
      await tester.tap(cible);
      await tester.pumpAndSettle();
      bons = [
        {
          'id': 'nouveau',
          'reference': 'POSITION-NOUVEAU',
          'statut': 'EN_ATTENTE',
        },
        ...bons,
      ];
      final page = action == 'modifier'
          ? find.byType(ModifierBonCommandePage)
          : find.byType(ReceptionCommandePage);
      Navigator.of(tester.element(page)).pop(true);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(bon).dy, closeTo(positionAvant, 2));
    });
  }

  testWidgets('archive et restaure un bon reçu sans changer son statut', (
    tester,
  ) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-RECU',
        'fournisseur_id': 'cm',
        'statut': 'RECUE',
        'payee': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesFournisseurPage(
          role: 'PROPRIETAIRE',
          suivreReception: _pasDeSuivi,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archiver'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-RECU'), findsNothing);
    await tester.tap(find.byTooltip('Afficher les bons archivés'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-RECU'), findsOneWidget);
    expect(find.text('Plus d’actions'), findsNothing);
    expect(find.byType(CheckboxListTile), findsNothing);
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    expect(find.text('Ouvrir'), findsNothing);
    expect(find.text('Restaurer'), findsOneWidget);
    expect(find.text('Supprimer définitivement'), findsOneWidget);
    await tester.tapAt(const Offset(10, 100));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voir le bon de commande'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Fiche en lecture seule'), findsNothing);
    expect(find.byTooltip('Scanner pour réceptionner'), findsNothing);
    expect(find.text('IMPRIMER LA FICHE CODES-BARRES'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restaurer'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-RECU'), findsNothing);
    await tester.tap(find.byTooltip('Afficher les bons actifs'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-RECU'), findsOneWidget);
    expect(bons.single['statut'], 'RECUE');
  });

  testWidgets('un bon annulé est archivé et supprimé après confirmation', (
    tester,
  ) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-ANNULE',
        'fournisseur_id': 'cm',
        'statut': 'ANNULEE',
        'payee': false,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('CMD-ANNULE'), findsNothing);
    await tester.tap(find.byTooltip('Afficher les bons archivés'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-ANNULE'), findsOneWidget);
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer définitivement'));
    await tester.pumpAndSettle();
    expect(find.textContaining('trace technique'), findsOneWidget);
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-ANNULE'), findsOneWidget);
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer définitivement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER DÉFINITIVEMENT'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-ANNULE'), findsNothing);
  });

  testWidgets('restaure un bon annulé en attente', (tester) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-ANNULE',
        'statut': 'ANNULEE',
        'payee': true,
        'fournisseur_id': 'cm',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Afficher les bons archivés'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restaurer'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-ANNULE'), findsNothing);
    await tester.tap(find.byTooltip('Afficher les bons actifs'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-ANNULE'), findsOneWidget);
    expect(bons.single['statut'], 'EN_ATTENTE');
    expect(find.byTooltip('Réceptionner le bon'), findsNothing);
    expect(find.byTooltip('Voir le bon de commande'), findsOneWidget);
    expect(find.byTooltip('Modifier le bon'), findsOneWidget);
  });

  testWidgets('les archives du gestionnaire sont en lecture seule', (
    tester,
  ) async {
    accesReception = true;
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-ARCHIVE',
        'statut': 'RECUE',
        'archive': true,
        'payee': true,
        'reception_gestionnaire_autorisee': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesFournisseurPage(
          role: 'GESTIONNAIRE',
          suivreReception: _pasDeSuivi,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Afficher les bons archivés'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Actions du bon'), findsNothing);
    expect(find.byTooltip('Modifier le bon'), findsNothing);
    await tester.tap(find.byTooltip('Voir le bon de commande'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Fiche en lecture seule'), findsNothing);
    expect(find.text('IMPRIMER LA FICHE CODES-BARRES'), findsNothing);
  });

  testWidgets('un bon en cours est archivé sans être annulé', (tester) async {
    bons = [
      {'id': 'bon', 'reference': 'CMD-COURS', 'statut': 'PARTIELLE'},
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archiver'));
    await tester.pumpAndSettle();
    expect(find.textContaining('réception sera suspendue'), findsOneWidget);
    await tester.tap(find.text('ARCHIVER'));
    await tester.pumpAndSettle();
    expect(bons.single['statut'], 'PARTIELLE');
    expect(bons.single['archive'], isTrue);
  });

  testWidgets('un bon reçu est consultable sans action de modification', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-RECU',
        'statut': 'RECUE',
        'payee': true,
        'updated_at': '2026-01-01T10:00:00Z',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesFournisseurPage(
          role: 'PROPRIETAIRE',
          suivreReception: _pasDeSuivi,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byTooltip('Autoriser la réception par les gestionnaires'),
      findsNothing,
    );
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE BON'), findsNothing);
    expect(find.text('VOIR LE PDF'), findsOneWidget);
    expect(find.text('Archiver'), findsOneWidget);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Modifier le bon'), findsNothing);
    await tester.tap(find.byTooltip('Voir le bon de commande'));
    await tester.pumpAndSettle();
    final page = tester.widget<ReceptionCommandePage>(
      find.byType(ReceptionCommandePage),
    );
    expect(page.lectureSeule, isTrue);
    expect(page.consultation, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('organise les actions et ouvre la réception du bon en attente', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'livre': true,
        'total_devise': 100,
        'devise': 'FCFA',
        'updated_at': '2026-01-01T10:00:00Z',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesFournisseurPage(
          role: 'PROPRIETAIRE',
          suivreReception: _pasDeSuivi,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('ACTIONS'), findsNothing);
    expect(find.byTooltip('Réceptionner le bon'), findsNothing);
    expect(find.byTooltip('Voir le bon de commande'), findsOneWidget);
    expect(find.byTooltip('Modifier le bon'), findsOneWidget);
    expect(find.text('Plus d’actions'), findsNothing);
    final actions = [
      'VOIR LE PDF',
      'EXPORTER EXCEL',
      'FICHE CODES-BARRES',
      'Archiver',
    ];
    for (final action in actions) {
      expect(find.text(action), findsNothing);
    }
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    for (final action in actions) {
      expect(find.text(action), findsOneWidget);
    }
    expect(find.text('REPOUSSER LA LIVRAISON'), findsNothing);
    for (var index = 1; index < actions.length; index++) {
      expect(
        tester.getTopLeft(find.text(actions[index])).dy,
        greaterThan(tester.getTopLeft(find.text(actions[index - 1])).dy),
      );
    }
    expect(find.text('MODIFIER LE BON'), findsNothing);
    expect(find.textContaining('IMPORTER UN REÇU'), findsNothing);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Modifier le bon'));
    await tester.pumpAndSettle();
    expect(find.byType(ModifierBonCommandePage), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('CMD-TEST'));
    await tester.pumpAndSettle();
    expect(find.text('PRÊT POUR RÉCEPTION'), findsOneWidget);
    expect(find.byTooltip('Scanner un code-barres'), findsOneWidget);
    expect(find.textContaining('Reçu : 0 / 2'), findsNWidgets(2));
    final imprimer = find.text('IMPRIMER LA FICHE CODES-BARRES');
    expect(imprimer, findsOneWidget);
    await tester.ensureVisible(imprimer);
    await tester.tap(imprimer);
    await tester.pumpAndSettle();
    expect(impression.bytes, isNotNull);
  });

  testWidgets(
    'réception disponible pour un gestionnaire seulement si ouverte',
    (tester) async {
      accesReception = true;
      bons = [
        {
          'id': 'bon',
          'reference': 'CMD-TEST',
          'statut': 'PARTIELLE',
          'payee': true,
          'livre': true,
          'updated_at': '2026-01-01T10:00:00Z',
          'reception_gestionnaire_autorisee': true,
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: CommandesFournisseurPage(
            role: 'GESTIONNAIRE',
            suivreReception: _pasDeSuivi,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Réceptionner le bon'), findsNothing);
      expect(find.byTooltip('Modifier le bon'), findsNothing);
      await tester.tap(find.byTooltip('Actions du bon'));
      await tester.pumpAndSettle();
      expect(find.text('VOIR LE PDF'), findsOneWidget);
      expect(find.text('EXPORTER EXCEL'), findsOneWidget);
      expect(find.text('MODIFIER LE BON'), findsNothing);
      expect(find.text('MARQUER PAYÉ'), findsNothing);
      expect(find.text('REPOUSSER LA LIVRAISON'), findsNothing);
      expect(find.text('FICHE CODES-BARRES'), findsOneWidget);
      expect(find.text('Archiver'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CMD-TEST'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Scanner un code-barres'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      bons[0]['statut'] = 'RECUE';
      await tester.pumpWidget(
        const MaterialApp(
          home: CommandesFournisseurPage(
            key: ValueKey('recu'),
            role: 'GESTIONNAIRE',
            suivreReception: _pasDeSuivi,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Réceptionner le bon'), findsNothing);
      await tester.tap(find.byTooltip('Actions du bon'));
      await tester.pumpAndSettle();
      expect(find.text('VOIR LE PDF'), findsOneWidget);
      expect(find.text('EXPORTER EXCEL'), findsOneWidget);
      expect(find.text('FICHE CODES-BARRES'), findsNothing);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CMD-TEST'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Scanner pour réceptionner'), findsNothing);
    },
  );

  testWidgets(
    'le gestionnaire imprime la fiche si sa réception est autorisée',
    (tester) async {
      accesReception = true;
      bons = [
        {
          'id': 'bon',
          'reference': 'CMD-TEST',
          'statut': 'EN_ATTENTE',
          'payee': true,
          'livre': true,
          'reception_gestionnaire_autorisee': true,
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(home: CommandesFournisseurPage(role: 'GESTIONNAIRE')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Actions du bon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('FICHE CODES-BARRES'));
      await tester.pumpAndSettle();
      expect(impression.bytes, isNotNull);

      impression.bytes = null;
      accesReception = false;
      await tester.tap(find.byTooltip('Actions du bon'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('FICHE CODES-BARRES'));
      await tester.pumpAndSettle();
      expect(impression.bytes, isNull);
      expect(
        find.text('La réception n’est pas autorisée par le propriétaire.'),
        findsOneWidget,
      );
    },
  );

  testWidgets('le menu des actions reste utilisable sur un écran étroit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'updated_at': '2026-01-01T10:00:00Z',
        'total_devise': 100,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE BON'), findsNothing);
    await tester.ensureVisible(find.text('Archiver'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Archiver'));
    await tester.pumpAndSettle();
    expect(find.text('Archiver ce bon de commande ?'), findsOneWidget);
    expect(find.textContaining('restera inchangé'), findsOneWidget);
    await tester.tap(find.text('ARCHIVER'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-TEST'), findsNothing);
    await tester.tap(find.byTooltip('Afficher les bons archivés'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-TEST'), findsOneWidget);
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Restaurer'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Afficher les bons actifs'));
    await tester.pumpAndSettle();
    expect(find.text('CMD-TEST'), findsOneWidget);
    expect(bons.single['statut'], 'EN_ATTENTE');
    expect(tester.takeException(), isNull);
  });

  testWidgets('le propriétaire active et désactive la réception', (
    tester,
  ) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'reception_gestionnaire_autorisee': false,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    final checkbox = find.descendant(
      of: find.byTooltip('Autoriser la réception par les gestionnaires'),
      matching: find.byType(Checkbox),
    );
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(accesReception, isTrue);
    expect(tester.widget<Checkbox>(checkbox).value, isTrue);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(accesReception, isFalse);
    expect(tester.widget<Checkbox>(checkbox).value, isFalse);
  });

  testWidgets('le gestionnaire autorisé voit uniquement les actions permises', (
    tester,
  ) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'reception_gestionnaire_autorisee': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE BON'), findsNothing);
    expect(find.byTooltip('Voir le bon de commande'), findsOneWidget);
    expect(find.byTooltip('Réceptionner le bon'), findsNothing);
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    expect(find.text('VOIR LE PDF'), findsOneWidget);
    expect(find.text('EXPORTER EXCEL'), findsOneWidget);
    expect(find.text('FICHE CODES-BARRES'), findsOneWidget);
    expect(find.text('MODIFIER LE BON'), findsNothing);
    expect(find.text('MARQUER PAYÉ'), findsNothing);
    expect(find.text('REPOUSSER LA LIVRAISON'), findsNothing);
    expect(find.text('Archiver'), findsNothing);
  });

  testWidgets('masque la réception et la fiche tant que le bon est impayé', (
    tester,
  ) async {
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'statut': 'EN_ATTENTE',
        'payee': false,
        'reception_gestionnaire_autorisee': true,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Réceptionner le bon'), findsNothing);
    expect(find.byTooltip('Actions du bon'), findsNothing);
    expect(find.text('VOIR LE PDF'), findsNothing);
    expect(find.text('EXPORTER EXCEL'), findsNothing);
    expect(find.text('FICHE CODES-BARRES'), findsNothing);
    await tester.tap(find.text('CMD-TEST'));
    await tester.pumpAndSettle();
    expect(find.text('Scanner un code-barres'), findsNothing);
  });

  testWidgets(
    'une ancienne autorisation ne rouvre pas le scanner après révocation',
    (tester) async {
      accesReception = true;
      await tester.pumpWidget(
        const MaterialApp(
          home: ReceptionCommandePage(
            suivreReception: _pasDeSuivi,
            role: 'GESTIONNAIRE',
            commande: {
              'id': 'bon',
              'reference': 'CMD-TEST',
              'statut': 'EN_ATTENTE',
              'payee': true,
              'ligne_livree': true,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await activerModeReception(tester);
      expect(find.byTooltip('Scanner pour réceptionner'), findsOneWidget);

      final attente = Completer<bool>();
      verificationDifferee = attente;
      await tester.tap(find.byTooltip('Scanner pour réceptionner'));
      await tester.pump();
      accesReception = false;
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();
      expect(find.byTooltip('Scanner pour réceptionner'), findsNothing);
      attente.complete(true);
      await tester.pumpAndSettle();
      expect(find.text('Scanner le code-barres'), findsNothing);
      expect(find.byTooltip('Scanner pour réceptionner'), findsNothing);
    },
  );

  testWidgets('la fiche de réception imprime la photo des articles restants', (
    tester,
  ) async {
    Donnees.produits = [
      Produit('001', 'Article', 2000, 3, 'Divers', 500, imageUrl: 'un.jpg'),
    ];
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'livre': true,
        'total_devise': 100,
        'devise': 'FCFA',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('FICHE CODES-BARRES'));
    await tester.pumpAndSettle();
    expect(
      impression.bytes,
      isNotNull,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((t) => t.data)
          .toList()
          .toString(),
    );
    final pdf = latin1.decode(impression.bytes!);
    expect(RegExp(r'/Subtype\s*/Image').allMatches(pdf), hasLength(1));
    formatEtiquettes = {'largeur_mm': 30, 'hauteur_mm': 58};
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('FICHE CODES-BARRES'));
    await tester.pumpAndSettle();
    expect(impression.format!.width, closeTo(30 * PdfPageFormat.mm, 0.001));
    expect(
      RegExp(r'/Subtype\s*/Image').allMatches(latin1.decode(impression.bytes!)),
      hasLength(1),
    );
  });

  testWidgets('affiche la barre de défilement au-delà de cinq bons filtrés', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      for (var index = 1; index <= 6; index++)
        {
          'id': 'bon$index',
          'reference': 'CMD-$index',
          'statut': index == 6 ? 'PARTIELLE' : 'RECUE',
        },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.byType(Scrollbar), findsOneWidget);
    expect(
      tester.widget<Scrollbar>(find.byType(Scrollbar)).thumbVisibility,
      isTrue,
    );
    await tester.scrollUntilVisible(
      find.text('CMD-6'),
      200,
      scrollable: find.descendant(
        of: find.byType(Scrollbar),
        matching: find.byType(Scrollable),
      ),
    );
    expect(find.text('CMD-6'), findsOneWidget);
    await choisirStatutBon(tester, 'Reçus');
    expect(find.byType(Scrollbar), findsNothing);
    expect(find.text('CMD-6'), findsNothing);
  });

  testWidgets(
    'la recherche et les statuts restent fixes pendant le défilement',
    (tester) async {
      tester.view.physicalSize = const Size(400, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bons = [
        for (var index = 1; index <= 20; index++)
          {
            'id': 'sticky-$index',
            'reference': 'STICKY-$index',
            'statut': 'RECUE',
          },
      ];
      await tester.pumpWidget(
        const MaterialApp(home: CommandesFournisseurPage(role: 'GESTIONNAIRE')),
      );
      await tester.pumpAndSettle();

      final recherche = find.byType(TextField).first;
      final filtreRecus = find.text('Filtres');
      final positionRecherche = tester.getTopLeft(recherche).dy;
      final positionFiltre = tester.getTopLeft(filtreRecus).dy;
      final liste = find.descendant(
        of: find.byType(Scrollbar),
        matching: find.byType(Scrollable),
      );
      await tester.drag(liste, const Offset(0, -500));
      await tester.pumpAndSettle();

      expect(tester.getTopLeft(recherche).dy, closeTo(positionRecherche, 1));
      expect(tester.getTopLeft(filtreRecus).dy, closeTo(positionFiltre, 1));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('place les sous-bons et l’ajout en tête de modification', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignesBon = [
      {
        'id': 'ligne-1',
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
          sousBons: [
            {'id': 'sous-bon', 'reference': 'CMD-SOUS', 'statut': 'EN_ATTENTE'},
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final recherche = find.byKey(
      const ValueKey('recherche-ajout-bon-fournisseur'),
    );
    final choix = find.text('Ajouter un article du fournisseur');
    final ajouter = find.text('AJOUTER AU BON');
    final message = find.text(
      'Le rapport et l’objectif seront recalculés à partir '
      'des quantités commandées et du stock enregistré.',
    );
    final quantite = find.widgetWithText(TextFormField, 'Quantité commandée');
    final sousBons = find.text('SOUS-BONS ASSOCIÉS');
    final sousBon = find.text('CMD-SOUS');
    final paiement = find.text('Ce bon restera payé après modification.');
    expect(
      tester.getTopLeft(sousBons).dy,
      lessThan(tester.getTopLeft(sousBon).dy),
    );
    expect(
      tester.getBottomLeft(sousBon).dy,
      lessThan(tester.getTopLeft(paiement).dy),
    );
    expect(
      tester.getBottomLeft(paiement).dy,
      lessThanOrEqualTo(tester.getTopLeft(recherche).dy),
    );
    expect(
      tester.getTopLeft(recherche).dy,
      lessThan(tester.getTopLeft(choix).dy),
    );
    expect(
      tester.getBottomLeft(ajouter).dy,
      lessThanOrEqualTo(tester.getTopLeft(message).dy),
    );
    expect(
      tester.getBottomLeft(message).dy,
      lessThan(tester.getTopLeft(quantite).dy),
    );
  });

  testWidgets('affiche prêt pour réception uniquement après livraison', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'est_payee': true,
        'est_livree': false,
      },
    ];
    Widget page(bool ligneLivree) => MaterialApp(
      home: ReceptionCommandePage(
        key: ValueKey(ligneLivree),
        commande: {
          'id': 'bon',
          'reference': 'CMD-TEST',
          'statut': 'EN_ATTENTE',
          'payee': false,
          'ligne_livree': ligneLivree,
        },
        role: 'PROPRIETAIRE',
        lectureSeule: true,
        consultation: true,
        suivreReception: _pasDeSuivi,
      ),
    );
    await tester.pumpWidget(page(false));
    await tester.pumpAndSettle();
    expect(find.text('BON DE RÉCEPTION'), findsOneWidget);
    expect(find.text('PRÊT POUR RÉCEPTION'), findsNothing);
    expect(find.byTooltip('Article payé'), findsOneWidget);
    expect(find.byIcon(Icons.info_outline), findsOneWidget);
    await tester.pumpWidget(page(true));
    await tester.pumpAndSettle();
    expect(find.text('PRÊT POUR RÉCEPTION'), findsOneWidget);
  });

  testWidgets('signale une ligne non livrée en saisie manuelle', (
    tester,
  ) async {
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'receptionnable': false,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: ReceptionCommandePage(
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'statut': 'EN_ATTENTE',
            'ligne_livree': true,
          },
          role: 'PROPRIETAIRE',
          suivreReception: _pasDeSuivi,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await activerModeReception(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Réception · code-barres'),
      '001',
    );
    await tester.tap(find.byTooltip('Réceptionner le code saisi'));
    await tester.pumpAndSettle();
    expect(
      find.text('Aucune ligne payée et livrée disponible pour ce code.'),
      findsOneWidget,
    );
  });

  testWidgets('garde la modification du parent ouverte après enregistrement', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'prix_devise': 500,
      },
    ];
    var version = 0;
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
            'simulation_numero': 42,
            'updated_at': 'version-initiale',
          },
          actualiserBons: () async {
            version++;
            lignesBon[0]['qte_commandee'] = version + 2;
            return [
              {
                'id': 'bon',
                'reference': 'CMD-TEST',
                'fournisseur_id': 'cm',
                'statut': 'EN_ATTENTE',
                'devise': 'FCFA',
                'simulation_id': 'simulation',
                'simulation_numero': 42,
                'updated_at': 'version-$version',
              },
            ];
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée'),
      '3',
    );
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(find.byType(ModifierBonCommandePage), findsOneWidget);
    expect(
      find.text(
        'Enregistrement réussi. La simulation n° 42 sera aussi mise à jour.',
      ),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée'),
      '4',
    );
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(modifications, hasLength(2));
    expect(modifications.last['p_version'], 'version-1');
  });

  testWidgets('la modification du sous-bon indique la simulation associée', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignesParBon = {
      'parent': [
        {
          'id': 'parent-ligne',
          'code': '001',
          'produit': 'Parent',
          'qte_commandee': 3,
          'qte_recue': 0,
          'prix_devise': 100,
        },
      ],
      'enfant': [
        {
          'id': 'enfant-ligne',
          'code': '002',
          'produit': 'Enfant',
          'qte_commandee': 2,
          'qte_recue': 0,
          'prix_devise': 100,
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.push<void>(
                context,
                MaterialPageRoute(
                  builder: (_) => ModifierBonCommandePage(
                    commande: {
                      'id': 'enfant',
                      'bon_principal_id': 'parent',
                      'reference': 'CMD-ENFANT',
                      'fournisseur_id': 'cm',
                      'statut': 'EN_ATTENTE',
                      'devise': 'FCFA',
                      'simulation_id': 'simulation',
                      'simulation_numero': 42,
                      'updated_at': 'version',
                    },
                  ),
                ),
              ),
              child: const Text('OUVRIR'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OUVRIR'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée'),
      '1',
    );
    await tester.ensureVisible(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(modifications.single['p_sous_bon_id'], 'enfant');
    expect(
      find.text(
        'Enregistrement réussi. La simulation n° 42 sera aussi mise à jour.',
      ),
      findsOneWidget,
    );
  });

  testWidgets(
    'verrouille une ligne payée et affiche son retour si le parent est partiel',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      lignesBon = [
        {
          'id': 'ligne-1',
          'code': '001',
          'produit': 'Article',
          'qte_commandee': 2,
          'qte_recue': 0,
          'prix_devise': 500,
          'montant_regle': 1000,
        },
      ];
      reglementsFournisseur = [
        {
          'id': 'paiement',
          'reference': 'CMD-TEST',
          'type': 'PAIEMENT',
          'montant': 1000,
          'devise': 'FCFA',
          'lignes': [
            {
              'ligne_id': 'ligne-1',
              'code': '001',
              'quantite': 2,
              'montant_remboursable': 1000,
            },
          ],
        },
      ];
      final retours = <String>[];
      Widget page(String statut) => MaterialApp(
        home: ModifierBonCommandePage(
          key: ValueKey(statut),
          commande: {
            'id': 'bon',
            'reference': 'CMD-TEST',
            'fournisseur_id': 'cm',
            'statut': 'EN_ATTENTE',
            'statut_paiement': statut,
            'payee': statut == 'PAYE',
            'devise': 'FCFA',
            'updated_at': 'version',
          },
          rembourserReglement: (_) async {},
          retournerReglement: (reglement) async {
            retours.add(reglement['id'].toString());
            lignesBon[0]['montant_regle'] = 0;
          },
          ouvrirCibleReglement: (_, __) async {},
          actualiserBons: () async => [
            {
              'id': 'bon',
              'reference': 'CMD-TEST',
              'fournisseur_id': 'cm',
              'statut': 'EN_ATTENTE',
              'statut_paiement': statut,
              'payee': statut == 'PAYE',
              'devise': 'FCFA',
              'updated_at': 'version',
            },
          ],
        ),
      );
      await tester.pumpWidget(page('PARTIEL'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Article entièrement payé'), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Quantité commandée'),
            )
            .enabled,
        isFalse,
      );
      expect(find.byTooltip('Retourner ce règlement'), findsOneWidget);
      await tester.tap(find.text('RETOURNER LE RÈGLEMENT'));
      await tester.pumpAndSettle();
      expect(retours, ['paiement']);
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Quantité commandée'),
            )
            .enabled,
        isTrue,
      );
      lignesBon[0]['montant_regle'] = 1000;
      await tester.pumpWidget(page('PAYE'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Retourner ce règlement'), findsNothing);
      expect(
        tester
            .widget<TextButton>(
              find.widgetWithText(TextButton, 'RETOURNER LE RÈGLEMENT'),
            )
            .onPressed,
        isNull,
      );
    },
  );

  testWidgets('confirme la livraison d’une ligne payée du parent', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignesBon = [
      {
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'prix_devise': 500,
        'montant_regle': 1000,
      },
    ];
    final bon = <String, dynamic>{
      'id': 'bon',
      'reference': 'CMD-TEST',
      'fournisseur_id': 'cm',
      'statut': 'EN_ATTENTE',
      'statut_paiement': 'PARTIEL',
      'payee': false,
      'devise': 'FCFA',
      'updated_at': 'version',
    };
    await tester.pumpWidget(
      MaterialApp(
        home: ModifierBonCommandePage(
          commande: bon,
          actualiserBons: () async => [bon],
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Marquer la ligne livrée'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(requetes.single['p_ligne_id'], 'ligne-1');
    expect(find.text('PAYÉE ET LIVRÉE'), findsOneWidget);
    expect(find.byTooltip('Marquer la ligne livrée'), findsNothing);
  });

  testWidgets('modifie un bon payé et ajoute un article du fournisseur', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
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
        'id': 'ligne-1',
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'prix_devise': 500,
        'photo_commande_url': 'https://example.invalid/1.jpg',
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
    final choisirPhoto = find
        .byWidgetPredicate(
          (widget) =>
              widget is ArticleImage &&
              widget.chemin == 'https://example.invalid/1.jpg',
        )
        .first;
    await tester.ensureVisible(choisirPhoto);
    await tester.pumpAndSettle();
    await tester.tap(choisirPhoto);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UTILISER CETTE PHOTO'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée').first,
      '4',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Prix d’achat').first,
      '750',
    );
    await tester.ensureVisible(
      find.text('Ajouter un article du fournisseur', skipOffstage: false),
    );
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
    await tester.scrollUntilVisible(
      find.text('AJOUTER AU BON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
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
      {
        'id': 'ligne-1',
        'code': '001',
        'quantite': 4,
        'prix_devise': '750',
        'photo_commande': 'https://example.invalid/2.jpg',
      },
      {
        'nouvelle_ligne': true,
        'code': '002',
        'quantite': 1,
        'prix_devise': '1200',
        'photo_commande': 'https://example.invalid/article.png',
      },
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
    await tester.ensureVisible(
      find.text('Ajouter un article du fournisseur', skipOffstage: false),
    );
    await tester.pumpAndSettle();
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
        'id': 'ligne-recue',
        'code': '001',
        'produit': 'Reçu',
        'qte_commandee': 2,
        'qte_recue': 1,
        'prix_devise': 500,
      },
      {
        'id': 'ligne-non-recue',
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

  testWidgets('limite les articles du sous-bon au parent et les transfère', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Donnees.produits = [
      Produit('001', 'Article enfant', 2000, 3, 'Divers', 500),
      Produit('002', 'Article parent', 2000, 3, 'Divers', 600),
      Produit('003', 'Autre commande', 2000, 3, 'Divers', 700),
    ];
    lignesParBon = {
      'sous-bon': [
        {
          'id': 'ligne-enfant',
          'code': '001',
          'produit': 'Article enfant',
          'qte_commandee': 1,
          'qte_recue': 0,
          'prix_devise': 500,
        },
      ],
      'parent': [
        {
          'id': 'ligne-parent',
          'code': '002',
          'produit': 'Article parent',
          'qte_commandee': 3,
          'qte_recue': 1,
          'prix_devise': 600,
          'montant_regle': 0,
        },
      ],
    };
    await tester.pumpWidget(
      MaterialApp(
        home: ModifierBonCommandePage(
          commande: {
            'id': 'sous-bon',
            'bon_principal_id': 'parent',
            'reference': 'CMD-SOUS',
            'fournisseur_id': 'cm',
            'statut': 'EN_ATTENTE',
            'devise': 'FCFA',
            'updated_at': '2026-01-01T10:00:00Z',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final recherche = find.text('Ajouter un article du bon parent');
    await tester.ensureVisible(recherche);
    await tester.tap(recherche);
    await tester.pumpAndSettle();
    expect(find.textContaining('Disponible : 2'), findsOneWidget);
    expect(find.text('Autre commande · 003'), findsNothing);
    await tester.tap(find.text('Article parent · 002').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('AJOUTER AU SOUS-BON'));
    await tester.tap(find.text('AJOUTER AU SOUS-BON'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    final appel = modifications.single;
    expect(appel['p_sous_bon_id'], 'sous-bon');
    final lignes = List<Map<String, dynamic>>.from(appel['p_lignes'] as List);
    expect(
      lignes.singleWhere(
        (ligne) => ligne['code'] == '002',
      )['source_parent_line_id'],
      'ligne-parent',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('sépare consultation, modification et états de paiement', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 3000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final consultations = <String>[];
    final modificationsSousBons = <String>[];
    final receptionsSousBons = <String>[];
    lignesBon = [];
    await tester.pumpWidget(
      MaterialApp(
        home: ModifierBonCommandePage(
          commande: {
            'id': 'parent',
            'reference': 'CMD-PARENT',
            'fournisseur_id': 'cm',
            'statut': 'EN_ATTENTE',
            'devise': 'FCFA',
            'updated_at': '2026-01-01T10:00:00Z',
          },
          sousBons: [
            {
              'id': 'sans-paiement',
              'reference': 'CMD-SANS-PAIEMENT',
              'statut': 'EN_ATTENTE',
              'statut_paiement': 'NON_PAYE',
              'paye_localement': false,
              'montant_regle': 0,
            },
            {
              'id': 'partiel',
              'reference': 'CMD-PARTIEL',
              'statut': 'EN_ATTENTE',
              'statut_paiement': 'PARTIEL',
              'paye_localement': false,
              'montant_regle': 50,
            },
            {
              'id': 'paye',
              'reference': 'CMD-PAYE',
              'statut': 'EN_ATTENTE',
              'statut_paiement': 'PAYE',
              'paye_localement': true,
              'montant_regle': 100,
            },
            {
              'id': 'livre',
              'reference': 'CMD-LIVRE',
              'statut': 'EN_ATTENTE',
              'statut_paiement': 'PAYE',
              'paye_localement': true,
              'livre': true,
            },
            {
              'id': 'reporte',
              'reference': 'CMD-REPORTE',
              'statut': 'EN_ATTENTE',
              'statut_paiement': 'PAYE',
              'paye_localement': true,
              'livre': true,
              'livraison_reportee': true,
            },
          ],
          ouvrirSousBon: (bon) async => consultations.add(bon['id'].toString()),
          receptionnerSousBon: (bon) async =>
              receptionsSousBons.add(bon['id'].toString()),
          modifierSousBon: (bon) async =>
              modificationsSousBons.add(bon['id'].toString()),
          annulerSousBon: (_) async => true,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('SOUS-BONS ASSOCIÉS'), findsOneWidget);
    final sansPaiement = find.ancestor(
      of: find.text('CMD-SANS-PAIEMENT'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: sansPaiement,
        matching: find.byTooltip('Consulter le sous-bon'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: sansPaiement,
        matching: find.byTooltip('Modifier le sous-bon'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: sansPaiement,
        matching: find.byTooltip(
          'Annuler le sous-bon et réintégrer les quantités',
        ),
      ),
      findsOneWidget,
    );

    final partiel = find.ancestor(
      of: find.text('CMD-PARTIEL'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: partiel,
        matching: find.byTooltip('Modifier le sous-bon'),
      ),
      findsOneWidget,
    );
    final indicateurPartiel = tester.widget<Icon>(
      find.descendant(of: partiel, matching: find.byIcon(Icons.check_circle)),
    );
    expect(indicateurPartiel.color, Colors.orange.shade700);

    final paye = find.ancestor(
      of: find.text('CMD-PAYE'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: paye,
        matching: find.byTooltip('Modifier le sous-bon'),
      ),
      findsNothing,
    );
    expect(
      find.descendant(of: paye, matching: find.widgetWithText(Chip, 'PAYÉ')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Chip>(
            find.descendant(
              of: paye,
              matching: find.widgetWithText(Chip, 'PAYÉ'),
            ),
          )
          .backgroundColor,
      Colors.amber.shade100,
    );
    expect(
      find.descendant(of: paye, matching: find.text('PAYÉE')),
      findsNothing,
    );
    expect(
      find.descendant(of: paye, matching: find.byIcon(Icons.check_circle)),
      findsNothing,
    );
    final livre = find.ancestor(
      of: find.text('CMD-LIVRE'),
      matching: find.byType(Card),
    );
    expect(
      find.descendant(
        of: livre,
        matching: find.widgetWithText(Chip, 'PAYÉ ET LIVRÉ'),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<Chip>(
            find.descendant(
              of: livre,
              matching: find.widgetWithText(Chip, 'PAYÉ ET LIVRÉ'),
            ),
          )
          .backgroundColor,
      Colors.green.shade100,
    );
    final reporte = find.ancestor(
      of: find.text('CMD-REPORTE'),
      matching: find.byType(Card),
    );
    expect(
      tester
          .widget<Chip>(
            find.descendant(
              of: reporte,
              matching: find.widgetWithText(Chip, 'PAYÉ'),
            ),
          )
          .backgroundColor,
      Colors.amber.shade100,
    );
    expect(
      find.descendant(of: livre, matching: find.widgetWithText(Chip, 'PAYÉ')),
      findsNothing,
    );
    expect(
      find.descendant(of: livre, matching: find.text('LIVRÉE')),
      findsNothing,
    );
    await tester.tap(find.text('CMD-LIVRE'));
    await tester.pumpAndSettle();
    expect(receptionsSousBons, ['livre']);

    final oeil = find.descendant(
      of: sansPaiement,
      matching: find.byTooltip('Consulter le sous-bon'),
    );
    await tester.tap(oeil);
    await tester.pumpAndSettle();
    expect(consultations, ['sans-paiement']);

    final crayon = find.descendant(
      of: sansPaiement,
      matching: find.byTooltip('Modifier le sous-bon'),
    );
    await tester.tap(crayon);
    await tester.pumpAndSettle();
    expect(modificationsSousBons, ['sans-paiement']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('protège une ligne payée contre le retrait et la réduction', (
    tester,
  ) async {
    lignesBon = [
      {
        'id': 'ligne-payee',
        'code': '001',
        'produit': 'Article payé',
        'qte_commandee': 3,
        'qte_recue': 0,
        'prix_devise': 100,
        'montant_regle': 150,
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
            'updated_at': '2026-01-01T10:00:00Z',
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final retirer = tester.widget<TextButton>(
      find.widgetWithText(TextButton, 'RETOURNER LE RÈGLEMENT'),
    );
    expect(retirer.onPressed, isNull);
    expect(
      tester
          .widget<TextFormField>(
            find.widgetWithText(TextFormField, 'Prix d’achat'),
          )
          .enabled,
      isFalse,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée'),
      '1',
    );
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(
      find.text('Quantité inférieure aux unités déjà payées.'),
      findsOneWidget,
    );
    expect(modifications, isEmpty);
  });

  testWidgets('modifie un bon de simulation sous 100 sans le verrouiller', (
    tester,
  ) async {
    lignesBon = [
      {
        'id': 'ligne-1',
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
    await tester.pumpAndSettle();
    expect(find.text('Nouveau montant total : 49500 FCFA'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(find.text('Petite quantité à commander'), findsNothing);
    expect(modifications, hasLength(1));
    expect(modifications.single.containsKey('p_nouveau_debut'), isFalse);
  });

  testWidgets('crée directement une petite commande liée à une simulation', (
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
    expect(find.text('Petite quantité à commander'), findsNothing);
    expect(requetes, hasLength(1));
    expect(requetes.single.containsKey('p_nouveau_debut'), isFalse);
    expect(find.text('Bon enregistré'), findsOneWidget);
  });

  testWidgets('ne propose pas le choix à partir de 100 unités', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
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

  testWidgets(
    'présélectionne le fournisseur étranger et permet de le changer',
    (tester) async {
      fournisseurEtrangerDisponible = true;
      await tester.pumpWidget(
        const MaterialApp(home: NouveauBonCommandePage()),
      );
      await tester.pumpAndSettle();
      expect(find.text('Devise du bon : USD'), findsOneWidget);
      final fournisseur = find.byType(DropdownButtonFormField<String>).first;
      expect(
        tester
            .widget<DropdownButtonFormField<String>>(fournisseur)
            .initialValue,
        'cn',
      );
      await tester.tap(fournisseur);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cameroun').last);
      await tester.pumpAndSettle();
      expect(find.text('Devise du bon : FCFA'), findsOneWidget);
    },
  );

  testWidgets('le choix manuel exige une quantité pour chaque ajout', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Donnees.produits.add(Produit('002', 'Deuxième', 1500, 4, 'Divers', 700));
    await tester.pumpWidget(const MaterialApp(home: NouveauBonCommandePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deuxième · 002').last);
    await tester.pumpAndSettle();
    final dropdown = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>).last,
    );
    expect(dropdown.initialValue, '002');
    expect(
      tester
          .widget<DropdownButton<String>>(
            find.descendant(
              of: find.byType(DropdownButtonFormField<String>).last,
              matching: find.byType(DropdownButton<String>),
            ),
          )
          .items!
          .first
          .value,
      '001',
    );
    expect(find.text('Aucun article dans ce bon.'), findsOneWidget);
    final quantite = find.widgetWithText(TextFormField, 'Quantité');
    await tester.enterText(quantite, '3');
    await tester.tap(find.text('AJOUTER À LA COMMANDE'));
    await tester.pumpAndSettle();
    expect(find.text('TOTAL : 2100 FCFA'), findsOneWidget);
    expect(tester.widget<TextFormField>(quantite).controller!.text, isEmpty);
    await tester.tap(find.text('AJOUTER À LA COMMANDE'));
    await tester.pumpAndSettle();
    expect(find.text('TOTAL : 2100 FCFA'), findsOneWidget);
    expect(
      find.text('Sélectionne un article et une quantité valide.'),
      findsOneWidget,
    );
  });

  testWidgets('le scan sélectionne l’article avant la saisie de quantité', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NouveauBonCommandePage(ouvrirScanner: (_) async => '001'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Scanner'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Scanner'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>).last,
          )
          .initialValue,
      '001',
    );
    expect(find.text('Aucun article dans ce bon.'), findsOneWidget);
    await tester.tap(find.text('AJOUTER À LA COMMANDE'));
    await tester.pumpAndSettle();
    expect(
      find.text('Sélectionne un article et une quantité valide.'),
      findsOneWidget,
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantité'), '2');
    await tester.tap(find.text('AJOUTER À LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('TOTAL : 1000 FCFA'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : 1000 FCFA'), findsOneWidget);
  });

  testWidgets('bloque un article associé à un autre fournisseur', (
    tester,
  ) async {
    fournisseurArticle = 'cn';
    await tester.pumpWidget(
      MaterialApp(
        home: NouveauBonCommandePage(ouvrirScanner: (_) async => '001'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Scanner'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Scanner'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantité'), '1');
    await tester.tap(find.text('AJOUTER À LA COMMANDE'));
    await tester.pumpAndSettle();
    expect(
      find.text('Cet article n’est pas associé au fournisseur choisi.'),
      findsOneWidget,
    );
    expect(requetes, isEmpty);
  });

  testWidgets('enregistre le prix local sans conversion', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NouveauBonCommandePage(initialQuantites: {'001': 2}),
      ),
    );
    await tester.pumpAndSettle();
    await choisirGroupe(tester);
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LE BON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : 1000 FCFA'), findsOneWidget);
    await tester.ensureVisible(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    expect(requetes.single['p_lignes'], [
      {'code': '001', 'quantite': 2, 'prix_devise': '500'},
    ]);
    expect(requetes.single['p_taux_attendu'], isNull);
  });

  testWidgets('justificatif à la création : réessayer sans recréer le bon', (
    tester,
  ) async {
    selecteurRecu.contenu = Uint8List.fromList('%PDF-test'.codeUnits);
    erreurImportRecu = true;
    await tester.pumpWidget(
      const MaterialApp(
        home: NouveauBonCommandePage(initialQuantites: {'001': 2}),
      ),
    );
    await tester.pumpAndSettle();
    await choisirGroupe(tester);
    final importer = find.text('IMPORTER UN REÇU OU UNE PREUVE DE PAIEMENT');
    await tester.scrollUntilVisible(
      importer,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(importer);
    await tester.pumpAndSettle();
    await tester.tap(importer);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LE BON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LE BON'));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Bon créé, justificatif non importé'), findsOneWidget);
    expect(requetes, hasLength(1));
    erreurImportRecu = false;
    await tester.tap(find.text('RÉESSAYER'));
    await tester.pump(const Duration(seconds: 1));
    expect(requetes, hasLength(1));
    expect(find.text('Bon enregistré'), findsOneWidget);
  });

  testWidgets('regroupe les actions de recherche sur un écran étroit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: NouveauBonCommandePage()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Scanner'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Rechercher par photo'), findsOneWidget);
    expect(find.byTooltip('Sélectionner plusieurs articles'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('photo de commande : bon fournisseur', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NouveauBonCommandePage(initialQuantites: {'001': 2}),
      ),
    );
    await tester.pumpAndSettle();
    await choisirGroupe(tester);
    expect(find.text('PHOTO DE LA COMMANDE'), findsNothing);
    final ligneWidget = find.textContaining('Code 001');
    await tester.scrollUntilVisible(
      ligneWidget,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final selection = find.byType(ArticleImage).last;
    await tester.ensureVisible(selection);
    await tester.pumpAndSettle();
    await tester.tap(selection);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Photo suivante'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('UTILISER CETTE PHOTO'));
    await tester.pumpAndSettle();
    expect(Donnees.produits.single.imageUrl, isNull);
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LE BON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    expect(requetes.single['p_lignes'], [
      {
        'code': '001',
        'quantite': 2,
        'prix_devise': '500',
        'photo_commande': 'https://example.invalid/2.jpg',
      },
    ]);
  });

  for (final quantite in [2, 100]) {
    testWidgets('photo de commande : bon de simulation ($quantite)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: NouveauBonCommandePage(
            simulationId: 'simulation',
            initialQuantites: {'001': quantite},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('PHOTO DE LA COMMANDE'), findsNothing);
      final ligneWidget = find.textContaining('Code 001');
      await tester.scrollUntilVisible(
        ligneWidget,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      final selection = find.byType(ArticleImage).last;
      await tester.ensureVisible(selection);
      await tester.pumpAndSettle();
      await tester.tap(selection);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Photo suivante'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('UTILISER CETTE PHOTO'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('ENREGISTRER LE BON'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('ENREGISTRER LE BON'));
      await tester.pumpAndSettle();
      final ligne = (requetes.single['p_lignes'] as List).single as Map;
      expect(ligne['photo_commande'], 'https://example.invalid/2.jpg');
      expect(requetes.single.containsKey('p_nouveau_debut'), isFalse);
    });
  }

  testWidgets('ne sauvegarde pas une ligne préremplie d’un autre fournisseur', (
    tester,
  ) async {
    fournisseurArticle = 'cn';
    await tester.pumpWidget(
      const MaterialApp(
        home: NouveauBonCommandePage(initialQuantites: {'001': 2}),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LE BON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : — FCFA'), findsOneWidget);
    await tester.ensureVisible(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Chaque article doit être associé au fournisseur choisi et avoir un prix dans sa devise.',
      ),
      findsOneWidget,
    );
    expect(requetes, isEmpty);
  });

  testWidgets('signale un code inconnu', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NouveauBonCommandePage(ouvrirScanner: (_) async => 'inconnu'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Scanner'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Scanner'));
    await tester.pump();
    expect(
      find.text('Article introuvable pour le code inconnu.'),
      findsOneWidget,
    );
  });

  testWidgets('ajoute plusieurs articles avec leurs quantités individuelles', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Donnees.produits.add(Produit('002', 'Deuxième', 1500, 4, 'Divers', 700));
    await tester.pumpWidget(
      const MaterialApp(
        home: NouveauBonCommandePage(initialQuantites: {'001': 1}),
      ),
    );
    await tester.pumpAndSettle();
    await choisirGroupe(tester);
    await tester.ensureVisible(
      find.byTooltip('Sélectionner plusieurs articles'),
    );
    await tester.tap(find.byTooltip('Sélectionner plusieurs articles'));
    await tester.pumpAndSettle();
    expect(find.text('12 photos'), findsWidgets);
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Article'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Deuxième'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité Article'),
      '2',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité Deuxième'),
      '0',
    );
    await tester.tap(find.text('AJOUTER LES ARTICLES SÉLECTIONNÉS'));
    await tester.pumpAndSettle();
    expect(find.text('Quantité invalide pour Deuxième.'), findsOneWidget);
    expect(find.text('TOTAL : 500 FCFA'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité Deuxième'),
      '3',
    );
    await tester.tap(find.text('AJOUTER LES ARTICLES SÉLECTIONNÉS'));
    await tester.pumpAndSettle();
    expect(find.text('TOTAL : 3600 FCFA'), findsOneWidget);
    await tester.ensureVisible(find.text('ENREGISTRER LE BON'));
    await tester.tap(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    expect(requetes.single['p_lignes'], [
      {'code': '001', 'quantite': 3, 'prix_devise': '500'},
      {'code': '002', 'quantite': 3, 'prix_devise': '700'},
    ]);
  });

  testWidgets('refuse la sélection multiple si un fournisseur est incorrect', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    fournisseurArticle = 'cn';
    Donnees.produits.add(Produit('002', 'Deuxième', 1500, 4, 'Divers', 700));
    await tester.pumpWidget(const MaterialApp(home: NouveauBonCommandePage()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(
      find.byTooltip('Sélectionner plusieurs articles'),
    );
    await tester.tap(find.byTooltip('Sélectionner plusieurs articles'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Article'));
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Deuxième'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('AJOUTER LES ARTICLES SÉLECTIONNÉS'));
    await tester.pumpAndSettle();
    expect(
      find.text('Article n’est pas associé au fournisseur choisi.'),
      findsOneWidget,
    );
    expect(find.text('Aucun article dans ce bon.'), findsOneWidget);
  });

  testWidgets('conserve la sélection et les quantités après recherche photo', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    final reconnaissance = _ReconnaissanceTest();
    Donnees.produits.add(Produit('002', 'Deuxième', 1500, 4, 'Divers', 700));
    await tester.pumpWidget(
      MaterialApp(home: NouveauBonCommandePage(reconnaissance: reconnaissance)),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Sélectionner plusieurs articles'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Sélectionner plusieurs articles'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Article'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité Article'),
      '2',
    );
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Rechercher par photo').last);
    await tester.pumpAndSettle();
    await attendreFeuillePhoto(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Code 002').last);
    await tester.pumpAndSettle();
    expect(reconnaissance.codesAnalyses, ['001', '002']);
    expect(
      find.widgetWithText(TextFormField, 'Quantité Deuxième'),
      findsOneWidget,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité Deuxième'),
      '3',
    );
    await tester.tap(find.text('AJOUTER LES ARTICLES SÉLECTIONNÉS'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('TOTAL : 3100 FCFA'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : 3100 FCFA'), findsOneWidget);
  });

  testWidgets('recherche les articles par photo comme dans les ventes', (
    tester,
  ) async {
    final reconnaissance = _ReconnaissanceTest();
    Donnees.produits.add(Produit('002', 'Deuxième', 1500, 4, 'Divers', 700));
    await tester.pumpWidget(
      MaterialApp(home: NouveauBonCommandePage(reconnaissance: reconnaissance)),
    );
    await tester.pumpAndSettle();
    await choisirGroupe(tester);
    expect(find.text('AJOUTER PAR PHOTO'), findsNothing);
    await tester.scrollUntilVisible(
      find.byTooltip('Rechercher par photo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    expect(find.text('Prendre une photo'), findsOneWidget);
    await attendreFeuillePhoto(tester);
    await tester.pumpAndSettle();
    expect(reconnaissance.codesAnalyses, ['001', '002']);
    expect(
      find.text('Vérifiez la photo et choisissez l’article correspondant.'),
      findsOneWidget,
    );
    expect(find.text('Code 001'), findsWidgets);
    await tester.tap(find.text('Code 002').last);
    await tester.pumpAndSettle();
    final dropdown = tester.widget<DropdownButtonFormField<String>>(
      find.byType(DropdownButtonFormField<String>).last,
    );
    expect(dropdown.initialValue, '002');
    expect(
      tester
          .widget<DropdownButton<String>>(
            find.descendant(
              of: find.byType(DropdownButtonFormField<String>).last,
              matching: find.byType(DropdownButton<String>),
            ),
          )
          .items!
          .first
          .value,
      '001',
    );
    expect(find.text('Aucun article dans ce bon.'), findsOneWidget);
    final quantite = find.widgetWithText(TextFormField, 'Quantité');
    await tester.enterText(quantite, '0');
    await tester.tap(find.text('AJOUTER À LA COMMANDE'));
    await tester.pumpAndSettle();
    expect(
      find.text('Sélectionne un article et une quantité valide.'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    await tester.enterText(quantite, '3');
    await tester.tap(find.text('AJOUTER À LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('TOTAL : 2100 FCFA'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : 2100 FCFA'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LE BON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LE BON'));
    await tester.pumpAndSettle();
    expect(requetes.single['p_lignes'], [
      {'code': '002', 'quantite': 3, 'prix_devise': '700'},
    ]);
  });

  testWidgets('une photo avec code sélectionne directement sans analyse', (
    tester,
  ) async {
    final reconnaissance = _ReconnaissanceTest()
      ..attente = Completer<ResultatReconnaissancePhoto>();
    Donnees.produits.add(Produit('002', 'Deuxième', 1500, 4, 'Divers', 700));
    selecteur.contenu = photoAvecCodeBarres(
      Uint8List.fromList(image.encodeJpg(image.Image(width: 720, height: 480))),
      '002',
    );
    addTearDown(() => selecteur.contenu = null);
    await tester.pumpWidget(
      MaterialApp(home: NouveauBonCommandePage(reconnaissance: reconnaissance)),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Rechercher par photo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Choisir dans la galerie'));
      for (var i = 0; i < 120; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
        expect(find.byType(LinearProgressIndicator), findsNothing);
        final dropdown = tester.widget<DropdownButtonFormField<String>>(
          find.byType(DropdownButtonFormField<String>).last,
        );
        if (dropdown.initialValue == '002') return;
      }
      throw StateError('La recherche par code ne s’est pas terminée.');
    });
    expect(reconnaissance.codesAnalyses, isEmpty);
    expect(find.text('Aucun article dans ce bon.'), findsOneWidget);
  });

  testWidgets('affiche la progression de la recherche photo puis le résultat', (
    tester,
  ) async {
    final reconnaissance = _ReconnaissanceTest()
      ..attente = Completer<ResultatReconnaissancePhoto>();
    await tester.pumpWidget(
      MaterialApp(home: NouveauBonCommandePage(reconnaissance: reconnaissance)),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Rechercher par photo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    await attendreFeuillePhoto(tester);
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator).last,
          )
          .value,
      isNull,
    );
    reconnaissance.rapporter!(1, 2);
    await tester.pump();
    expect(find.text('50 %'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator).last,
          )
          .value,
      0.5,
    );
    reconnaissance.attente!.complete(
      ResultatReconnaissancePhoto([
        PropositionPhoto(Donnees.produits.first, 0.9),
      ], 0),
    );
    await tester.pumpAndSettle();
    expect(find.text('50 %'), findsNothing);
    expect(
      find.text('Vérifiez la photo et choisissez l’article correspondant.'),
      findsOneWidget,
    );
  });

  testWidgets('la recherche manuelle reste disponible pendant l’analyse', (
    tester,
  ) async {
    final reconnaissance = _ReconnaissanceTest()
      ..attente = Completer<ResultatReconnaissancePhoto>();
    await tester.pumpWidget(
      MaterialApp(home: NouveauBonCommandePage(reconnaissance: reconnaissance)),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Rechercher par photo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    await attendreFeuillePhoto(tester);
    await tester.tap(find.text('AUCUNE CORRESPONDANCE — CHOISIR MANUELLEMENT'));
    await tester.pump();
    expect(
      find.widgetWithText(TextField, 'Rechercher un article…'),
      findsOneWidget,
    );
    reconnaissance.attente!.complete(
      ResultatReconnaissancePhoto([
        PropositionPhoto(Donnees.produits.first, 0.9),
      ], 0),
    );
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextField, 'Rechercher un article…'),
      findsOneWidget,
    );
    expect(find.text('Choisissez l’article manuellement.'), findsOneWidget);
  });

  testWidgets('sélectionne un article existant après choix de photo', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NouveauBonCommandePage(reconnaissance: _ReconnaissanceTest()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Rechercher par photo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    await attendreFeuillePhoto(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Code 001').last);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>).last,
          )
          .initialValue,
      '001',
    );
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantité'), '1');
    await tester.tap(find.text('AJOUTER À LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('TOTAL : 500 FCFA'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : 500 FCFA'), findsOneWidget);
    expect(creations, isEmpty);
  });

  testWidgets('annuler la recherche photo ne modifie pas le bon', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NouveauBonCommandePage(reconnaissance: _ReconnaissanceTest()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Rechercher par photo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    await attendreFeuillePhoto(tester);
    await tester.pumpAndSettle();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(find.text('Aucun article dans ce bon.'), findsOneWidget);
    expect(requetes, isEmpty);
  });

  testWidgets('crée et sélectionne un article photo avant son ajout', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: NouveauBonCommandePage(reconnaissance: _ReconnaissanceTest()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Rechercher par photo'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Rechercher par photo'));
    await tester.pumpAndSettle();
    await attendreFeuillePhoto(tester);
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
    await tester.tap(find.text('CRÉER L’ARTICLE'));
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
    expect(Donnees.produits.first.stock, 0);
    expect(
      tester
          .widget<DropdownButtonFormField<String>>(
            find.byType(DropdownButtonFormField<String>).last,
          )
          .initialValue,
      Donnees.produits.first.code,
    );
    expect(find.text('Aucun article dans ce bon.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextFormField, 'Quantité'), '2');
    await tester.tap(find.text('AJOUTER À LA COMMANDE'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('TOTAL : 3000 FCFA'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('TOTAL : 3000 FCFA'), findsOneWidget);
  });

  testWidgets('exports gestionnaire sans prix, fournisseur ni justificatifs', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'bon',
        'reference': 'CF-000000-0000001/001',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'reception_gestionnaire_autorisee': true,
        'total_devise': 54321,
        'devise': 'FCFA',
      },
    ];
    lignesBon = [
      {
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'prix_devise': 54321,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VOIR LE PDF'));
    await tester.runAsync(() async {
      for (var index = 0; index < 60 && impression.appels == 0; index++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();
    expect(impression.bytes, isNotNull);
    expect(impression.nom, 'CF-000000-0000001-001.pdf');
    final pdf = _textePdf(impression.bytes!);
    expect(pdf, contains('CF-000000-0000001/001'));
    expect(pdf, isNot(contains('54321')));
    expect(pdf, isNot(contains('Fournisseur :')));
    expect(pdf, isNot(contains('recu-test.pdf')));

    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EXPORTER EXCEL'));
    await tester.pumpAndSettle();
    expect(partage.params, isNotNull);
    expect(partage.params!.text, isNull);
    expect(partage.params!.fileNameOverrides, ['CF-000000-0000001-001.xlsx']);
    final fichier = await partage.params!.files!.single.readAsBytes();
    final archive = ZipDecoder().decodeBytes(fichier);
    final files = {for (final file in archive.files) file.name: file};
    final sheet = utf8.decode(
      files['xl/worksheets/sheet1.xml']!.content as List<int>,
    );
    expect(sheet, isNot(contains('54321')));
    expect(sheet, isNot(contains('Prix d’achat')));
    expect(sheet, isNot(contains('Documents associés')));
    expect(files, isNot(contains('xl/worksheets/_rels/sheet1.xml.rels')));
    expect(tester.takeException(), isNull);
  });

  testWidgets('exporte photos et justificatifs dans le PDF et Excel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bons = [
      {
        'id': 'bon',
        'reference': 'CMD-TEST',
        'fournisseur_id': 'cm',
        'statut': 'EN_ATTENTE',
        'payee': true,
        'total_devise': 2.468,
        'devise': 'USD',
      },
    ];
    lignesBon = [
      {
        'code': '001',
        'produit': 'Article',
        'qte_commandee': 2,
        'qte_recue': 0,
        'prix_devise': 1.234,
        'photo_commande_url': 'photo.jpg',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VOIR LE PDF'));
    await tester.runAsync(() async {
      for (var index = 0; index < 60 && impression.appels == 0; index++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();
    expect(impression.appels, 1);
    expect(
      impression.bytes,
      isNotNull,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .whereType<String>()
          .join(' | '),
    );
    expect(_textePdf(impression.bytes!), contains('recu-test.pdf'));
    expect(
      RegExp(r'/Subtype\s*/Image').allMatches(latin1.decode(impression.bytes!)),
      hasLength(greaterThanOrEqualTo(2)),
    );

    await tester.tap(find.byTooltip('Actions du bon'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EXPORTER EXCEL'));
    await tester.pumpAndSettle();
    expect(
      partage.params,
      isNotNull,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .whereType<String>()
          .join(' | '),
    );
    final fichier = await partage.params!.files!.single.readAsBytes();
    final archive = ZipDecoder().decodeBytes(fichier);
    final files = {for (final file in archive.files) file.name: file};
    final sheet = utf8.decode(
      files['xl/worksheets/sheet1.xml']!.content as List<int>,
    );
    final relations = utf8.decode(
      files['xl/worksheets/_rels/sheet1.xml.rels']!.content as List<int>,
    );
    expect(files, contains('xl/media/image1.jpeg'));
    expect(sheet, contains('Statut paiement'));
    expect(sheet, contains('Documents associés'));
    expect(sheet, contains('<hyperlink ref="H3"'));
    expect(relations, contains('TargetMode="External"'));
    expect(relations, contains('recus-bons-fournisseurs'));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'imprime le parent avec les articles de ses sous-bons et leur statut de paiement',
    (tester) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bons = [
        {
          'id': 'bon',
          'reference': 'CMD-PRINCIPAL',
          'fournisseur_id': 'cm',
          'statut': 'EN_ATTENTE',
          'payee': false,
          'total_devise': 200,
          'devise': 'FCFA',
        },
        {
          'id': 'sous-bon',
          'reference': 'CMD-SOUS',
          'bon_principal_id': 'bon',
          'fournisseur_id': 'cm',
          'statut': 'EN_ATTENTE',
          'payee': true,
          'total_devise': 50,
          'devise': 'FCFA',
        },
      ];
      lignesParBon = {
        'bon': [
          {
            'code': '001',
            'produit': 'Article Parent',
            'qte_commandee': 2,
            'qte_recue': 0,
            'prix_devise': 100,
            'montant_regle': 100,
          },
        ],
        'sous-bon': [
          {
            'code': '002',
            'produit': 'Article Sous',
            'qte_commandee': 1,
            'qte_recue': 0,
            'prix_devise': 50,
            'montant_regle': 50,
          },
        ],
      };
      await tester.pumpWidget(
        const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Actions du bon').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('VOIR LE PDF'));
      await tester.runAsync(() async {
        for (var index = 0; index < 60 && impression.appels == 0; index++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      await tester.pumpAndSettle();
      final pdf = _textePdf(impression.bytes!);
      expect(pdf, contains('Parent'));
      expect(pdf, contains('Sous'));
      expect(pdf, contains('CMD-SOUS - recu-test.pdf'));
      expect(pdf, contains('PARTIEL'));
      expect(pdf, contains('PAYÉ'));
      expect(pdf, contains('TOTAL'));
      expect(pdf, contains('250'));

      impression.bytes = null;
      await tester.tap(find.byTooltip('Actions du bon').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('EXPORTER EXCEL'));
      await tester.pumpAndSettle();
      final fichier = await partage.params!.files!.single.readAsBytes();
      final archive = ZipDecoder().decodeBytes(fichier);
      final sheet = utf8.decode(
        archive.files
                .firstWhere((file) => file.name == 'xl/worksheets/sheet1.xml')
                .content
            as List<int>,
      );
      expect(sheet, contains('Article Parent'));
      expect(sheet, contains('Article Sous'));
      expect(sheet, contains('Bon CMD-SOUS'));
      expect(sheet, contains('<hyperlink ref="H4"'));
      expect(sheet, contains('PARTIEL'));
      expect(sheet, contains('PAYÉ'));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'imprime le sous-bon seul avec la photo de ses propres articles',
    (tester) async {
      tester.view.physicalSize = const Size(400, 1400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      bons = [
        {
          'id': 'bon',
          'reference': 'CMD-PRINCIPAL',
          'fournisseur_id': 'cm',
          'statut': 'EN_ATTENTE',
          'payee': false,
          'total_devise': 100,
          'devise': 'FCFA',
        },
        {
          'id': 'sous-bon',
          'reference': 'CMD-SOUS',
          'bon_principal_id': 'bon',
          'fournisseur_id': 'cm',
          'statut': 'EN_ATTENTE',
          'payee': true,
          'total_devise': 50,
          'devise': 'FCFA',
        },
      ];
      lignesParBon = {
        'sous-bon': [
          {
            'code': '002',
            'produit': 'Article Sous Seul',
            'qte_commandee': 1,
            'qte_recue': 0,
            'prix_devise': 50,
            'montant_regle': 50,
            'photo_commande_url': 'photo-sous.jpg',
          },
        ],
      };
      await tester.pumpWidget(
        const MaterialApp(home: CommandesFournisseurPage(role: 'PROPRIETAIRE')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Actions du bon').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('VOIR LE PDF'));
      await tester.runAsync(() async {
        for (var index = 0; index < 60 && impression.appels == 0; index++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
      });
      await tester.pumpAndSettle();
      expect(impression.bytes, isNotNull);
      final pdf = _textePdf(impression.bytes!);
      expect(pdf, contains('Sous'));
      expect(pdf, contains('Seul'));
      expect(pdf, isNot(contains('CMD-PRINCIPAL')));
      expect(
        RegExp(
          r'/Subtype\s*/Image',
        ).allMatches(latin1.decode(impression.bytes!)),
        hasLength(greaterThanOrEqualTo(1)),
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final afficherPrix in [false, true]) {
    testWidgets('exporte le bon USD ${afficherPrix ? "avec" : "sans"} prix', (
      tester,
    ) async {
      fournisseurArticle = 'cn';
      fournisseurEtrangerDisponible = true;
      await tester.pumpWidget(
        const MaterialApp(
          home: NouveauBonCommandePage(initialQuantites: {'001': 2}),
        ),
      );
      await tester.pumpAndSettle();
      await choisirGroupe(tester);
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
        {'code': '001', 'quantite': 2, 'prix_devise': '1.234'},
      ]);
      await tester.tap(find.text('GÉNÉRER LE PDF'));
      await tester.pumpAndSettle();
      expect(find.text('SANS PRIX'), findsOneWidget);
      expect(find.text('AVEC PRIX'), findsOneWidget);
      await tester.tap(find.text(afficherPrix ? 'AVEC PRIX' : 'SANS PRIX'));
      await tester.pumpAndSettle();
      final contenu = _textePdf(impression.bytes!);
      expect(contenu, contains('Article'));
      expect(contenu, contains('Devise'));
      expect(contenu, contains('USD'));
      expect(
        contenu,
        afficherPrix ? contains('1.234') : isNot(contains('1.234')),
      );
      expect(
        contenu,
        afficherPrix ? contains('2.468') : isNot(contains('2.468')),
      );
    });
  }
}
