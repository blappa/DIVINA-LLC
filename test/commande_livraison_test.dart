import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/ventes_jour.dart';
import 'package:divina_shopping/whatsapp.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart'
    show XFile;
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

base class _DocumentTest extends PlatformFile {
  final contenu = Uint8List.fromList('%PDF-test'.codeUnits);
  @override
  String get name => 'document.pdf';
  @override
  Uri get uri => Uri.parse('file:///document.pdf');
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

class _SelecteurDocumentTest extends FilePickerPlatform {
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
  }) async => _DocumentTest();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('affiche le statut retournée', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: StatutCommandeVente(statut: 'RETOURNEE')),
      ),
    );
    expect(find.text('Retournée'), findsOneWidget);
  });
  test('le délai de demande de retour est strictement de 48 heures', () {
    final livraison = DateTime.utc(2026, 12, 1, 10);
    expect(retourDansDelai(livraison, livraison), isTrue);
    expect(
      retourDansDelai(
        livraison,
        livraison.add(const Duration(hours: 47, minutes: 59)),
      ),
      isTrue,
    );
    expect(
      retourDansDelai(livraison, livraison.add(const Duration(days: 2))),
      isFalse,
    );
    expect(
      retourDansDelai(
        livraison,
        livraison.subtract(const Duration(seconds: 1)),
      ),
      isFalse,
    );
    expect(retourDansDelai(null, livraison), isFalse);
  });
  var retraitConfirme = false;
  var offreDisponible = false;
  var livraisonDirectePermise = false;
  var testEdition = false;
  String? typeDocument;
  var corpsImport = '';
  final historiqueModifications = <Map<String, dynamic>>[];
  final confirmationsDirectes = <Map<String, dynamic>>[];
  final modificationsContact = <Map<String, dynamic>>[];
  final autorisationsContact = <Map<String, dynamic>>[];
  final decisionsContact = <Map<String, dynamic>>[];
  Map<String, dynamic> demandeContact = {'en_attente': false};
  const utilisateur = '00000000-0000-4000-8000-000000000101';
  const employe = '00000000-0000-4000-8000-000000000201';

  setUpAll(() async {
    FilePickerPlatform.instance = _SelecteurDocumentTest();
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _StockageTest(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        Object? response;
        if (request.url.path ==
            '/storage/v1/object/preuves-paiement-commandes/commande/preuve') {
          if (request.method == 'GET') {
            return http.Response.bytes('%PDF-test'.codeUnits, 200);
          }
          if (request.method == 'POST') {
            corpsImport = request.body;
            typeDocument = 'facture';
            return http.Response(
              jsonEncode({'Key': 'preuves-paiement-commandes/commande/preuve'}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
        }
        if (request.url.path ==
                '/storage/v1/object/preuves-paiement-commandes' &&
            request.method == 'DELETE') {
          typeDocument = null;
          response = [
            {'name': 'commande/preuve'},
          ];
          return http.Response(
            jsonEncode(response),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        switch (request.url.path) {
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
          case '/rest/v1/commandes_vente_lignes':
            response = testEdition
                ? [
                    {
                      'id': 'ligne',
                      'article_id': 'article',
                      'code': '123',
                      'produit': 'Article',
                      'quantite': 2,
                      'prix_unitaire': 600,
                      'total': 1200,
                      'quantite_confirmee': 0,
                    },
                  ]
                : [];
          case '/rest/v1/commandes_vente':
            response = {
              'id': 'commande',
              'reference': 'CV-TEST',
              'cree_par': employe,
              'client': 'Alice',
              'client_telephone': '123',
              'adresse_livraison': 'Adresse',
              'statut': 'EN_ATTENTE',
              'frais_livraison': 50,
              'total': 1250,
              'montant_marchandise': 1200,
              'updated_at': '2026-12-07T10:00:00Z',
            };
          case '/rest/v1/rpc/modifier_commande_vente_en_attente':
            confirmationsDirectes.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            response = null;
          case '/rest/v1/rpc/modifier_contact_commande_vente':
            modificationsContact.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            response = null;
          case '/rest/v1/rpc/autoriser_contact_commande_vente':
            autorisationsContact.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            response = null;
          case '/rest/v1/rpc/get_demande_contact_commande_vente':
            response = demandeContact;
          case '/rest/v1/rpc/traiter_demande_contact_commande_vente':
            decisionsContact.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            response = null;
          case '/rest/v1/commandes_vente_modifications':
            response = historiqueModifications;
          case '/rest/v1/rpc/document_associe_commande':
            response = typeDocument == null
                ? []
                : [
                    {'type_document': typeDocument},
                  ];
          case '/rest/v1/articles':
          case '/rest/v1/rpc/obtenir_groupes_entites':
          case '/rest/v1/rpc/get_suivi_commandes_vente':
          case '/rest/v1/rpc/get_livreurs_actifs':
          case '/rest/v1/rpc/get_remises_articles':
            response = [];
          case '/rest/v1/rpc/get_facture_commande_vente':
            response = {
              'commande': {
                'reference': 'CV-TEST',
                'client': 'Alice',
                'client_telephone': '123',
                'adresse_livraison': 'Adresse',
                'cree_le': '2026-12-07T10:00:00Z',
                'paiement': 'MOMO',
                'montant_marchandise': 1200,
                'frais_livraison': 50,
                'total': 1250,
              },
              'lignes': [
                {
                  'produit': 'Article',
                  'code': '123',
                  'quantite': 2,
                  'prix_unitaire': 600,
                  'total': 1200,
                  'prix_achat': 12345,
                },
              ],
            };
          case '/rest/v1/employes':
            final employeTest = {
              'id': employe,
              'prenom': 'Test',
              'nom': 'Vendeur',
              'email': 'test@example.invalid',
              'role': 'VENDEUR',
              'actif': true,
              'date_entree': '',
            };
            response = request.url.queryParameters.containsKey('auth_user_id')
                ? employeTest
                : [employeTest];
          case '/rest/v1/rpc/get_livraison_commande_vente':
            response = offreDisponible
                ? {
                    'livreur_id': null,
                    'statut': 'A_ACCEPTER',
                    'accepter_avant': DateTime.now()
                        .add(const Duration(hours: 1))
                        .toIso8601String(),
                  }
                : {
                    'livreur_id': employe,
                    'statut': 'EN_COURS',
                    'livrer_avant': retraitConfirme
                        ? '2026-12-03T18:00:00Z'
                        : null,
                  };
          case '/rest/v1/rpc/peut_livrer_directement':
            response = livraisonDirectePermise;
          case '/rest/v1/rpc/confirmer_livraison_directe':
            confirmationsDirectes.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            response = {};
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
    typeDocument = null;
    corpsImport = '';
    modificationsContact.clear();
    autorisationsContact.clear();
    decisionsContact.clear();
    demandeContact = {'en_attente': false};
  });

  testWidgets('la flèche de retour suffit pour fermer le détail', (
    tester,
  ) async {
    bool? resultat;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                resultat = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const DetailCommandeVentePage(
                      role: 'PROPRIETAIRE',
                      commande: {
                        'id': 'commande',
                        'reference': 'CV-TEST',
                        'client': 'Alice',
                        'statut': 'EN_ATTENTE',
                        'total': 1250,
                      },
                    ),
                  ),
                );
              },
              child: const Text('Ouvrir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Fermer la commande'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(resultat, isNull);
    expect(find.byType(DetailCommandeVentePage), findsNothing);
  });

  for (final role in ['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR']) {
    for (final largeur in [320.0, 1280.0]) {
      testWidgets('fiche responsive $role à ${largeur.toInt()} px', (
        tester,
      ) async {
        tester.view.physicalSize = Size(largeur, 1600);
        tester.view.devicePixelRatio = 1;
        testEdition = true;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          testEdition = false;
        });
        await tester.pumpWidget(
          MaterialApp(
            home: DetailCommandeVentePage(
              role: role,
              commande: const {
                'id': 'commande',
                'reference': 'CV-TEST',
                'client': 'Alice',
                'adresse_livraison': 'Adresse',
                'statut': 'LIVREE',
                'montant_marchandise': 1200,
                'frais_livraison': 50,
                'total': 1250,
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        final produits = find.text('Produit');
        final documents = find.text('Documents associés');
        final recapitulatif = find.text('Récapitulatif & Paiement');
        expect(produits, findsOneWidget);
        expect(documents, findsOneWidget);
        expect(recapitulatif, findsOneWidget);
        expect(find.text('Article'), findsOneWidget);
        expect(find.text('Quantité : 2'), findsOneWidget);
        expect(find.text('1250 FCFA'), findsOneWidget);
        if (largeur >= 1024) {
          expect(
            tester.getTopLeft(recapitulatif).dx,
            greaterThan(tester.getTopLeft(produits).dx),
          );
        } else {
          expect(
            tester.getTopLeft(recapitulatif).dy,
            greaterThan(tester.getTopLeft(documents).dy),
          );
        }
        await tester.enterText(
          find.widgetWithText(
            TextField,
            'Rechercher un article ou un code-barres',
          ),
          'inexistant',
        );
        await tester.pump();
        expect(find.text('Article'), findsNothing);
        expect(find.text('Aucun article trouvé.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('coordonnées du client visibles selon le rôle $role', (
      tester,
    ) async {
      demandeContact = {
        'en_attente': false,
        'telephone_present': true,
        'telephone_actuel': role == 'PROPRIETAIRE' ? '123456789' : null,
        'autorise': false,
      };
      await tester.pumpWidget(
        MaterialApp(
          home: DetailCommandeVentePage(
            role: role,
            commande: const {
              'id': 'commande',
              'reference': 'CV-TEST',
              'client': 'Alice',
              'client_telephone': '123456789',
              'adresse_livraison': 'Adresse',
              'statut': 'EN_ATTENTE',
              'total': 1250,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final attendu = role == 'PROPRIETAIRE' ? findsOneWidget : findsNothing;
      expect(find.text('Téléphone : 123456789'), attendu);
      expect(find.byType(BoutonWhatsApp), attendu);
      expect(find.text('Adresse'), findsWidgets);
      if (role == 'GESTIONNAIRE') {
        expect(find.text('ÉCRIRE SUR WHATSAPP'), findsNothing);
      }
      if (role == 'VENDEUR') {
        expect(find.text('MODIFIER LE NUMÉRO DU CLIENT'), findsNothing);
        expect(find.byType(SwitchListTile), findsNothing);
      }
    });
  }

  testWidgets(
    'le propriétaire autorise puis retire le contact du gestionnaire',
    (tester) async {
      demandeContact = {
        'en_attente': false,
        'telephone_present': true,
        'telephone_actuel': '123456789',
        'autorise': false,
      };
      await tester.pumpWidget(
        const MaterialApp(
          home: DetailCommandeVentePage(
            role: 'PROPRIETAIRE',
            commande: {
              'id': 'commande',
              'reference': 'CV-TEST',
              'client': 'Alice',
              'client_telephone': '123456789',
              'adresse_livraison': 'Adresse',
              'statut': 'LIVREE',
              'total': 1250,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(autorisationsContact.single['p_autorise'], true);
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        true,
      );
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(autorisationsContact.last['p_autorise'], false);
    },
  );

  testWidgets('le gestionnaire renseigne un numéro sur une commande livrée', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'GESTIONNAIRE',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Alice',
            'adresse_livraison': 'Adresse',
            'statut': 'LIVREE',
            'total': 1250,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsNothing);
    expect(find.byType(PopupMenuButton), findsNothing);
    await tester.tap(find.text('Ajouter le numéro du client'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Téléphone'),
      '612345678',
    );
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(modificationsContact.single['p_telephone'], '612345678');
    expect(
      find.text('Contact en attente de validation du propriétaire.'),
      findsOneWidget,
    );
    expect(find.text('Téléphone : 612345678'), findsNothing);
    expect(find.text('ÉCRIRE SUR WHATSAPP'), findsNothing);
  });

  testWidgets('le propriétaire complète le numéro après la livraison', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'PROPRIETAIRE',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Alice',
            'statut': 'LIVREE',
            'paiement': 'MOMO',
            'total': 1250,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton));
    await tester.pumpAndSettle();
    expect(find.text('Contacter le client'), findsNothing);
    expect(find.text('Modifier'), findsNothing);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajouter le numéro du client'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Téléphone'),
      '612345678',
    );
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(modificationsContact.single['p_telephone'], '612345678');
    await tester.tap(find.byType(PopupMenuButton));
    await tester.pumpAndSettle();
    expect(find.text('Contacter le client'), findsNothing);
  });

  testWidgets('le propriétaire valide une demande sans changer le statut', (
    tester,
  ) async {
    demandeContact = {'en_attente': true, 'telephone': '612345678'};
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'PROPRIETAIRE',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Alice',
            'adresse_livraison': 'Adresse',
            'statut': 'LIVREE',
            'total': 1250,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Numéro proposé : 612345678'), findsOneWidget);
    await tester.tap(find.text('VALIDER LE CONTACT'));
    await tester.pumpAndSettle();
    expect(decisionsContact.single['p_accepter'], true);
    expect(find.text('Téléphone : 612345678'), findsOneWidget);
    expect(find.text('Numéro proposé : 612345678'), findsNothing);
    expect(
      tester
          .widget<DetailCommandeVentePage>(find.byType(DetailCommandeVentePage))
          .commande['statut'],
      'LIVREE',
    );
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      false,
    );
  });

  testWidgets('le gestionnaire autorisé voit le contact et WhatsApp', (
    tester,
  ) async {
    demandeContact = {
      'en_attente': false,
      'telephone_present': true,
      'telephone_actuel': '123456789',
      'autorise': true,
    };
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'GESTIONNAIRE',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Alice',
            'client_telephone': '123456789',
            'contact_gestionnaire_autorise': true,
            'adresse_livraison': 'Adresse',
            'statut': 'LIVREE',
            'total': 1250,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Téléphone : 123456789'), findsOneWidget);
    expect(find.byType(BoutonWhatsApp), findsOneWidget);
    expect(find.text('Envoyer un message'), findsNothing);
    expect(find.byType(SwitchListTile), findsNothing);
  });

  testWidgets('un seul document : choix du type et suppression propriétaire', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'PROPRIETAIRE',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Alice',
            'statut': 'LIVREE',
            'total': 1250,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Documents associés'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Aucun document associé'), findsOneWidget);
    expect(find.text('Ajouter un document'), findsOneWidget);
    await tester.tap(find.text('Ajouter un document').last);
    await tester.pumpAndSettle();
    expect(find.text('Preuve de paiement'), findsOneWidget);
    await tester.tap(find.text('Facture'));
    await tester.pumpAndSettle();
    expect(corpsImport, contains('"type_document":"facture"'));
    expect(find.text('Facture'), findsOneWidget);
    final importer = tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, 'Ajouter un document').last,
    );
    expect(importer.onPressed, isNull);
    await tester.tap(find.text('SUPPRIMER LE DOCUMENT'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER').last);
    await tester.pumpAndSettle();
    expect(find.text('Aucun document associé'), findsOneWidget);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Ajouter un document').last,
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('le vendeur ne peut pas supprimer un ancien justificatif', (
    tester,
  ) async {
    typeDocument = 'paiement';
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'VENDEUR',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Alice',
            'statut': 'LIVREE',
            'total': 1250,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Documents associés'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Preuve de paiement'), findsOneWidget);
    expect(find.text('SUPPRIMER LE DOCUMENT'), findsNothing);
    expect(
      tester
          .widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Ajouter un document').last,
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('recherche les articles dans l’historique des modifications', (
    tester,
  ) async {
    final lignes = [
      {'produit': 'Robe', 'code': '123', 'quantite': 1, 'prix_unitaire': 500},
      {'produit': 'Jupe', 'code': '456', 'quantite': 2, 'prix_unitaire': 600},
    ];
    historiqueModifications.add({
      'acteur_nom': 'Employé',
      'created_at': '2026-12-07T10:00:00Z',
      'action': 'MODIFICATION',
      'avant': {'lignes': lignes, 'frais_livraison': 0},
      'apres': {'lignes': lignes, 'frais_livraison': 0},
    });
    addTearDown(historiqueModifications.clear);
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'GESTIONNAIRE',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Alice',
            'adresse_livraison': 'Adresse',
            'statut': 'EN_ATTENTE',
            'frais_livraison': 50,
            'total': 1250,
            'montant_marchandise': 1200,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Historique des modifications'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Historique des modifications'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Historique des modifications'));
    await tester.pumpAndSettle();
    final recherche = find.widgetWithText(
      TextField,
      'Rechercher dans l’historique',
    );
    expect(recherche, findsOneWidget);
    await tester.enterText(recherche, '456');
    await tester.pump();
    expect(find.text('Robe (123) · 1 × 500 FCFA'), findsNothing);
    expect(find.text('Jupe (456) · 2 × 600 FCFA'), findsNWidgets(2));
  });

  for (final (role, archive) in [
    ('PROPRIETAIRE', {'archive_le': '2026-12-01T10:00:00Z'}),
    ('GESTIONNAIRE', {'cree_le': '2020-01-01T00:00:00Z'}),
  ]) {
    testWidgets('$role : fiche archivée sans menu ni partage', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DetailCommandeVentePage(
            role: role,
            commande: {
              'id': 'commande',
              'reference': 'CV-TEST',
              'client': 'Alice',
              'adresse_livraison': 'Adresse',
              'statut': 'EN_ATTENTE',
              'total': 1250,
              ...archive,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PopupMenuButton), findsNothing);
      expect(find.text('PARTAGER PAR WHATSAPP'), findsNothing);
    });
  }

  testWidgets('commande archivée : lecture et impression sans modification', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 1300);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'PROPRIETAIRE',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Alice',
            'adresse_livraison': 'Adresse',
            'statut': 'EN_ATTENTE',
            'archive_le': '2026-12-01T10:00:00Z',
            'total': 1250,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuButton), findsNothing);
    expect(find.text('PARTAGER PAR WHATSAPP'), findsNothing);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'IMPRIMER LE REÇU CLIENT'),
          )
          .onPressed,
      isNotNull,
    );
    final document = find.widgetWithText(OutlinedButton, 'Ajouter un document');
    await tester.ensureVisible(document);
    expect(tester.widget<OutlinedButton>(document).onPressed, isNull);
  });

  testWidgets('affiche l’annulation à l’heure du Cameroun', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'VENDEUR',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Alice',
            'adresse_livraison': 'Adresse',
            'statut': 'ANNULEE',
            'annulee_le': '2026-12-10T23:15:00Z',
            'frais_livraison': 50,
            'total': 1250,
            'montant_marchandise': 1200,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Annulée le : 11/12/2026 à 00:15'), findsOneWidget);
  });

  test('archivage et suppression selon l’ancienneté', () {
    final now = DateTime(2026, 12, 11);
    expect(commandeArchivee({'cree_le': '2026-11-01T00:00:00Z'}, now), isTrue);
    expect(commandeArchivee({'cree_le': '2026-12-01T00:00:00Z'}, now), isFalse);
    expect(
      commandeSupprimable({'cree_le': '2026-01-01T00:00:00Z'}, now),
      isFalse,
    );
    expect(
      commandeSupprimable({'cree_le': '2025-12-01T00:00:00Z'}, now),
      isTrue,
    );
    for (final statut in ['A_VALIDER', 'ANNULEE']) {
      expect(
        commandeSupprimable({
          'cree_le': '2026-12-01T00:00:00Z',
          'archive_le': '2026-12-02T00:00:00Z',
          'statut': statut,
        }, now),
        isTrue,
      );
      expect(
        commandeSupprimable({
          'cree_le': '2026-12-01T00:00:00Z',
          'statut': statut,
        }, now),
        isFalse,
      );
    }
    expect(
      commandeSupprimable({
        'cree_le': '2026-12-01T00:00:00Z',
        'archive_le': '2026-12-02T00:00:00Z',
        'statut': 'EN_ATTENTE',
      }, now),
      isFalse,
    );
    final depense = {'date_depense': '2026-06-01'};
    expect(depenseSupprimable(depense, now), isTrue);
    expect(depenseSupprimable({'date_depense': '2026-07-01'}, now), isFalse);
    expect(depenseArchivee({'date_depense': '2026-11-01'}, now), isTrue);
  });

  for (final role in ['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR']) {
    testWidgets('suppression dans le détail pour $role', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: DetailCommandeVentePage(
            role: role,
            commande: const {
              'id': 'commande',
              'reference': 'CV-TEST',
              'client': 'Alice',
              'adresse_livraison': 'Adresse',
              'statut': 'EN_ATTENTE',
              'cree_le': '2020-01-01T00:00:00Z',
              'frais_livraison': 50,
              'total': 1250,
              'montant_marchandise': 1200,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('CV-TEST'), findsAtLeastNWidgets(2));
      if (find.byType(PopupMenuButton).evaluate().isNotEmpty) {
        await tester.tap(find.byType(PopupMenuButton));
        await tester.pumpAndSettle();
        expect(
          find.text('Supprimer'),
          role == 'PROPRIETAIRE' ? findsOneWidget : findsNothing,
        );
        if (role == 'GESTIONNAIRE') {
          expect(find.text('Annuler'), findsOneWidget);
        }
      } else {
        expect(role, 'VENDEUR');
      }
    });
  }

  testWidgets(
    'avant validation, le vendeur consulte le détail en lecture seule',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: DetailCommandeVentePage(
            role: 'VENDEUR',
            commande: {
              'id': 'commande',
              'reference': 'CV-TEST',
              'client': 'Alice',
              'adresse_livraison': 'Adresse',
              'statut': 'A_VALIDER',
              'frais_livraison': 50,
              'total': 1250,
              'montant_marchandise': 1200,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(NouvelleCommandeVentePage), findsNothing);
      expect(find.text('IMPRIMER LE REÇU CLIENT'), findsNothing);
      expect(find.byTooltip('Fermer la commande'), findsNothing);
    },
  );

  testWidgets(
    'le vendeur ouvre sa commande en lecture puis utilise le menu Modifier',
    (tester) async {
      final oldProducts = Donnees.produits;
      Donnees.produits = [Produit('123', 'Article', 900, 10, 'Divers', 200)];
      testEdition = true;
      offreDisponible = true;
      confirmationsDirectes.clear();
      addTearDown(() {
        Donnees.produits = oldProducts;
        testEdition = false;
        offreDisponible = false;
        confirmationsDirectes.clear();
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: DetailCommandeVentePage(
            role: 'VENDEUR',
            commande: {
              'updated_at': '2026-12-07T10:00:00Z',
              'id': 'commande',
              'reference': 'CV-TEST',
              'cree_par': employe,
              'client': 'Alice',
              'client_telephone': '123',
              'adresse_livraison': 'Adresse',
              'statut': 'EN_ATTENTE',
              'frais_livraison': 50,
              'total': 1250,
              'montant_marchandise': 1200,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('MODIFIER LA COMMANDE'), findsNothing);
      await tester.tap(find.byType(PopupMenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Modifier'));
      await tester.pumpAndSettle();
      expect(find.text('MODIFIER LA COMMANDE'), findsOneWidget);
      expect(find.text('Quantité : 2'), findsOneWidget);
      expect(find.text('Prix de vente : 600 FCFA'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('ENREGISTRER LES MODIFICATIONS'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(find.text('ENREGISTRER LES MODIFICATIONS'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
      await tester.pumpAndSettle();
      expect(confirmationsDirectes.single['p_commande_id'], 'commande');
      expect(
        find.textContaining('Impossible de charger la commande'),
        findsNothing,
      );
    },
  );

  testWidgets('le vendeur voit Non livrée seulement après le retrait', (
    tester,
  ) async {
    Widget page() => MaterialApp(
      home: DetailCommandeVentePage(
        key: UniqueKey(),
        role: 'VENDEUR',
        commande: const {
          'id': 'commande',
          'reference': 'CV-TEST',
          'client': 'Client',
          'adresse_livraison': 'Adresse',
          'statut': 'EN_ATTENTE',
          'montant_marchandise': 500,
          'frais_livraison': 100,
          'total': 600,
        },
      ),
    );

    retraitConfirme = false;
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('NON LIVRÉE'), findsNothing);
    expect(
      find.text('REJETER LA LIVRAISON', skipOffstage: false),
      findsOneWidget,
    );

    retraitConfirme = true;
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('NON LIVRÉE', skipOffstage: false), findsOneWidget);
    expect(
      find.text('REJETER LA LIVRAISON', skipOffstage: false),
      findsOneWidget,
    );
  });

  testWidgets('le retour gestionnaire expire après deux jours', (tester) async {
    Widget page(DateTime livraison) => MaterialApp(
      home: DetailCommandeVentePage(
        key: UniqueKey(),
        role: 'GESTIONNAIRE',
        commande: {
          'id': 'commande',
          'reference': 'CV-TEST',
          'client': 'Client',
          'adresse_livraison': 'Adresse',
          'statut': 'LIVREE',
          'livree_le': livraison.toIso8601String(),
          'montant_marchandise': 500,
          'frais_livraison': 100,
          'total': 600,
        },
      ),
    );

    await tester.pumpWidget(
      page(DateTime.now().subtract(const Duration(hours: 1))),
    );
    await tester.pumpAndSettle();
    final bouton = find.ancestor(
      of: find.text('DEMANDER LE RETOUR DE LA VENTE', skipOffstage: false),
      matching: find.byType(OutlinedButton, skipOffstage: false),
    );
    expect(tester.widget<OutlinedButton>(bouton).onPressed, isNotNull);
    expect(find.byType(PopupMenuButton), findsNothing);

    await tester.pumpWidget(
      page(DateTime.now().subtract(const Duration(days: 3))),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<OutlinedButton>(bouton).onPressed, isNull);
  });

  testWidgets(
    'la livraison directe utilise le paiement choisi par le propriétaire',
    (tester) async {
      offreDisponible = true;
      livraisonDirectePermise = true;
      confirmationsDirectes.clear();
      addTearDown(() {
        offreDisponible = false;
        livraisonDirectePermise = false;
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: DetailCommandeVentePage(
            role: 'VENDEUR',
            commande: {
              'id': 'commande',
              'reference': 'CV-TEST',
              'client': 'Client',
              'adresse_livraison': 'Adresse',
              'statut': 'EN_ATTENTE',
              'paiement': 'ESPECES',
              'montant_marchandise': 500,
              'frais_livraison': 100,
              'total': 600,
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final bouton = find.text(
        'ENREGISTRER LE PAIEMENT ET LA LIVRAISON DIRECTE',
      );
      await tester.scrollUntilVisible(
        bouton,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Mode de paiement : Espèces'), findsOneWidget);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      await tester.tap(bouton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('RETOUR'));
      await tester.pumpAndSettle();
      expect(confirmationsDirectes, isEmpty);
      await tester.ensureVisible(bouton);
      await tester.pumpAndSettle();
      await tester.tap(bouton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('CONFIRMER'));
      await tester.pumpAndSettle();
      expect(confirmationsDirectes.single, {
        'p_commande_id': 'commande',
        'p_paiement': 'ESPECES',
      });
    },
  );
}
