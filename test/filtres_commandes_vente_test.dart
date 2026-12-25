import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/ventes_jour.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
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
  String? name;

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
    this.name = name;
    bytes = await onLayout(format);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('archive automatique à la limite du mois et restauration', () {
    final maintenant = DateTime.utc(2024, 3, 31, 15, 30);
    expect(
      commandeArchivee({'cree_le': '2024-02-29T15:29:59Z'}, maintenant),
      isTrue,
    );
    expect(
      commandeArchivee({'cree_le': '2024-02-29T15:30:00Z'}, maintenant),
      isFalse,
    );
    expect(
      commandeArchivee({
        'cree_le': '2024-01-01T00:00:00Z',
        'archive_restauree_le': '2024-03-01T00:00:00Z',
      }, maintenant),
      isFalse,
    );
    expect(
      commandeArchivee({
        'cree_le': '2024-01-01T00:00:00Z',
        'archive_restauree_le': '2024-03-01T00:00:00Z',
        'archive_le': '2024-03-02T00:00:00Z',
      }, maintenant),
      isTrue,
    );
  });
  var suiviIndisponible = false;
  var retraits = <Map<String, dynamic>>[];
  var retraitsIndisponibles = false;
  var recuInaccessible = false;
  var lecturesCommandes = 0;
  final archivages = <String>[];
  final suppressions = <String>[];
  final restaurations = <String>[];
  var suppressionRefusee = false;
  final preuves = <String>{};
  final statutsLivraison = <String, String>{};
  final impression = _ImpressionTest();
  final maintenant = DateTime.now();
  final commandes = <Map<String, dynamic>>[
    for (final (id, createur, jour, statut) in [
      ('1', 'a', 10, 'EN_LIVRAISON'),
      ('2', 'a', 20, 'EN_LIVRAISON'),
      ('3', 'b', 11, 'EN_LIVRAISON'),
      ('4', 'a', 11, 'EN_ATTENTE'),
    ])
      {
        'id': id,
        'cree_par': createur,
        'reference': 'CMD-$id',
        'client': 'Client',
        'adresse_livraison': 'Adresse',
        'total': 100,
        'statut': statut,
        'cree_le': DateTime(
          maintenant.year,
          maintenant.month,
          jour,
          12,
        ).toIso8601String(),
      },
  ];

  setUpAll(() async {
    PrintingPlatform.instance = impression;
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _StockageTest(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        final Object? response;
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
          response = {
            'access_token': 'eyJhbGciOiJub25lIn0.$payload.test',
            'refresh_token': 'refresh-token',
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
        } else if (request.url.path == '/auth/v1/logout') {
          response = {};
        } else if (request.url.path == '/rest/v1/employes') {
          response = {
            'id': 'employe',
            'prenom': 'Test',
            'nom': 'Vendeur',
            'email': 'test@example.invalid',
            'role': 'VENDEUR',
            'actif': true,
            'date_entree': '2026-01-01',
          };
        } else if (request.url.path == '/rest/v1/ventes') {
          response = [];
        } else if (request.url.path == '/rest/v1/rpc/obtenir_groupes_entites') {
          response = [
            for (final commande in commandes)
              {
                'id': commande['id'],
                'groupe_id': commande['id'] == '3' ? 'g2' : 'g1',
              },
          ];
        } else if (request.url.path == '/rest/v1/groupes') {
          response = [
            {'id': 'g1', 'label': 'Groupe A'},
            {'id': 'g2', 'label': 'Groupe B'},
          ];
        } else if (request.url.path == '/rest/v1/brouillons_vente') {
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {
              'content-type': 'application/json',
              'content-range': '0-0/0',
            },
          );
        } else if (request.url.path == '/rest/v1/commandes_vente' ||
            request.url.path == '/rest/v1/rpc/get_commandes_ventes_jour') {
          lecturesCommandes++;
          final id = request.url.queryParameters['id'];
          response = id != null && id.startsWith('eq.')
              ? commandes.singleWhere(
                  (commande) => commande['id'] == id.substring(3),
                )
              : commandes;
        } else if (request.url.path ==
            '/rest/v1/rpc/commandes_avec_preuve_paiement') {
          response = [
            for (final id in preuves) {'commande_id': id},
          ];
        } else if (request.url.path == '/rest/v1/rpc/archiver_commande_vente') {
          archivages.add(
            (jsonDecode(request.body) as Map<String, dynamic>)['p_commande_id']
                .toString(),
          );
          response = null;
        } else if (request.url.path ==
            '/rest/v1/rpc/restaurer_commande_vente') {
          final id =
              (jsonDecode(request.body)
                      as Map<String, dynamic>)['p_commande_id']
                  .toString();
          restaurations.add(id);
          final commande = commandes.singleWhere((c) => c['id'] == id);
          commande['archive_le'] = null;
          commande['archive_restauree_le'] = DateTime.now().toIso8601String();
          response = null;
        } else if (request.url.path ==
            '/rest/v1/rpc/supprimer_commande_vente') {
          suppressions.add(
            (jsonDecode(request.body) as Map<String, dynamic>)['p_commande_id']
                .toString(),
          );
          if (suppressionRefusee) {
            return http.Response(
              jsonEncode({
                'code': '55000',
                'message': "Une commande ne peut être supprimée qu'après 1 an",
              }),
              400,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          commandes.removeWhere(
            (commande) => commande['id'] == suppressions.last,
          );
          response = null;
        } else if (request.url.path ==
            '/rest/v1/rpc/get_suivi_commandes_vente') {
          if (suiviIndisponible) {
            return http.Response(
              jsonEncode({'message': 'Suivi indisponible'}),
              500,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          response = [
            for (final commande in commandes)
              {
                'commande_id': commande['id'],
                'livraison_statut': statutsLivraison[commande['id']],
                'cree_par_nom': commande['cree_par'] == 'a' ? 'Alice' : 'Bob',
                'suivi': [
                  {
                    'id': commande['id'] == '1' || commande['id'] == '4'
                        ? 'e1'
                        : 'e2',
                    'nom': commande['id'] == '1' || commande['id'] == '4'
                        ? 'Agent Alpha'
                        : 'Agent Beta',
                  },
                ],
              },
          ];
        } else if (request.url.path ==
            '/rest/v1/rpc/get_facture_commande_vente') {
          if (recuInaccessible) {
            return http.Response(
              jsonEncode({'code': '42501', 'message': 'Commande inaccessible'}),
              403,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          response = {
            'commande': {
              'reference': 'CMD-4',
              'client': 'Client',
              'adresse_livraison': 'Adresse',
              'cree_le': '2026-12-07T10:00:00Z',
              'montant_marchandise': 100,
              'frais_livraison': 0,
              'total': 100,
            },
            'lignes': [
              {
                'produit': 'Article',
                'code': '123',
                'quantite': 1,
                'prix_unitaire': 100,
                'total': 100,
              },
            ],
          };
        } else if (request.url.path == '/rest/v1/rpc/get_retraits_livraison') {
          if (retraitsIndisponibles) {
            return http.Response(
              jsonEncode({'message': 'Retraits indisponibles'}),
              500,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          response = retraits;
        } else if (request.url.path == '/rest/v1/commandes_vente_lignes' ||
            request.url.path == '/rest/v1/rpc/get_livreurs_actifs') {
          response = [];
        } else if (request.url.path ==
            '/rest/v1/rpc/get_livraison_commande_vente') {
          response = null;
        } else {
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

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets('livraisons à effectuer exclut les commandes à valider $role', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      final initiales = List<Map<String, dynamic>>.from(commandes);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        commandes
          ..clear()
          ..addAll(initiales);
        statutsLivraison.clear();
      });
      commandes
        ..clear()
        ..addAll([
          for (final (id, statut) in [
            ('1', 'A_VALIDER'),
            ('2', 'EN_ATTENTE'),
            ('3', 'EN_LIVRAISON'),
            ('4', 'EN_LIVRAISON'),
            ('5', 'LIVREE'),
            ('6', 'ANNULEE'),
          ])
            {
              'id': id,
              'cree_par': 'a',
              'reference': 'TEST-$id',
              'client': 'Client',
              'adresse_livraison': 'Adresse',
              'total': 100,
              'statut': statut,
              'cree_le': maintenant.toIso8601String(),
            },
        ]);
      statutsLivraison['4'] = 'LIVREE';
      await tester.pumpWidget(
        MaterialApp(
          home: CommandesVentePage(role: role, livraisonsSeulement: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('TEST-2'), findsOneWidget);
      expect(find.text('TEST-3'), findsOneWidget);
      for (final id in ['1', '4', '5', '6']) {
        expect(find.text('TEST-$id'), findsNothing);
      }
      await tester.tap(find.text('Filtres'));
      await tester.pumpAndSettle();
      final filtreStatut = find.byKey(const ValueKey('statut-TOUS'));
      await tester.ensureVisible(filtreStatut);
      await tester.tap(filtreStatut);
      await tester.pumpAndSettle();
      expect(find.text('À valider'), findsNothing);
      expect(find.text('En livraison'), findsWidgets);
      expect(tester.takeException(), isNull);
    });
  }

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets('Placer une commande sur mobile et bureau pour $role', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: CommandesVentePage(role: role, integre: role != 'PROPRIETAIRE'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Placer une commande'), findsOneWidget);
      expect(find.text('Placer une commande'), findsNothing);
      expect(find.byTooltip('Retraits à confirmer'), findsOneWidget);
      expect(
        tester.getTopLeft(find.byTooltip('Retraits à confirmer')).dx,
        greaterThan(
          tester.getTopLeft(find.byTooltip('Placer une commande')).dx,
        ),
      );
      await tester.tap(find.byTooltip('Placer une commande'));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<NouvelleCommandeVentePage>(
              find.byType(NouvelleCommandeVentePage),
            )
            .role,
        role,
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      tester.view.physicalSize = const Size(1200, 900);
      await tester.pumpAndSettle();
      expect(find.text('Placer une commande'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('les retraits ne sont pas affichés dans les archives', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesVentePage(role: 'VENDEUR', archives: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Retraits à confirmer'), findsNothing);
  });

  testWidgets('les retraits sont visibles dans la liste intégrée du livreur', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesVentePage(role: 'LIVREUR', integre: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Retraits à confirmer'), findsOneWidget);
  });

  for (final largeur in [320.0, 390.0, 900.0, 1800.0]) {
    testWidgets('liste responsive avec et sans étoile à $largeur', (
      tester,
    ) async {
      tester.view.physicalSize = Size(largeur, 1200);
      tester.view.devicePixelRatio = 1;
      final initiales = List<Map<String, dynamic>>.from(commandes);
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        commandes
          ..clear()
          ..addAll(initiales);
        preuves.clear();
      });
      commandes
        ..clear()
        ..addAll([
          for (final (id, reference) in [
            ('1', 'CV-000000-0000031'),
            ('2', 'CV-000000-0000032'),
          ])
            {
              'id': id,
              'cree_par': 'a',
              'reference': reference,
              'client': 'Client yagoa',
              'adresse_livraison': 'Expédition yagoa',
              'total': 56500,
              'statut': 'LIVREE',
              'cree_le': maintenant.toIso8601String(),
            },
        ]);
      preuves.add('1');
      await tester.pumpWidget(
        const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();

      if (largeur >= 900) {
        expect(find.byType(DataTable), findsOneWidget);
        expect(find.text('RÉFÉRENCE / DATE'), findsOneWidget);
        expect(find.text('CRÉATEUR'), findsOneWidget);
        expect(find.text('ACTIONS'), findsOneWidget);
        expect(find.text('Client yagoa'), findsNWidgets(2));
        expect(find.byTooltip('Document associé disponible'), findsOneWidget);
        expect(find.byTooltip('Voir la commande'), findsNWidgets(2));
        final tableau = find.descendant(
          of: find.byType(DataTable),
          matching: find.byType(Table),
        );
        final carte = find
            .ancestor(of: find.byType(DataTable), matching: find.byType(Card))
            .first;
        if (largeur >= 1800) {
          expect(
            tester.getSize(tableau).width,
            closeTo(tester.getSize(carte).width, 0.1),
          );
        }
        expect(tester.takeException(), isNull);
        return;
      }

      final premiere = find
          .ancestor(
            of: find.text('CV-000000-0000031'),
            matching: find.byType(Card),
          )
          .first;
      final seconde = find
          .ancestor(
            of: find.text('CV-000000-0000032'),
            matching: find.byType(Card),
          )
          .first;
      expect(find.text('Client yagoa'), findsNWidgets(2));
      expect(find.text('Expédition yagoa'), findsNWidgets(2));
      expect(find.text('Total : 56 500 FCFA'), findsNWidgets(2));
      expect(find.text('Livrée et confirmée'), findsNWidgets(2));
      expect(find.textContaining('Suivi par :'), findsNWidgets(2));
      expect(
        find.descendant(
          of: premiere,
          matching: find.byTooltip('Document associé disponible'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: seconde,
          matching: find.byTooltip('Document associé disponible'),
        ),
        findsNothing,
      );
      expect(tester.widget<Text>(find.text('CV-000000-0000031')).maxLines, 1);
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('CV-000000-0000031'))
            .didExceedMaxLines,
        isFalse,
      );
      expect(
        tester
            .renderObject<RenderParagraph>(find.text('CV-000000-0000032'))
            .didExceedMaxLines,
        isFalse,
      );
      final total = find.descendant(
        of: premiere,
        matching: find.text('Total : 56 500 FCFA'),
      );
      expect(
        tester.renderObject<RenderParagraph>(total).didExceedMaxLines,
        isFalse,
      );
      expect(
        tester
            .getTopLeft(
              find.descendant(
                of: seconde,
                matching: find.byTooltip('Copier la référence'),
              ),
            )
            .dx,
        greaterThanOrEqualTo(
          tester
              .getTopLeft(
                find.descendant(
                  of: seconde,
                  matching: find.text('Client yagoa'),
                ),
              )
              .dx,
        ),
      );
      await tester.tap(
        find.descendant(
          of: premiere,
          matching: find.byTooltip('Options de la commande'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Voir la preuve de paiement'), findsNothing);
      expect(find.text('Remplacer la preuve de paiement'), findsNothing);
      expect(find.text('Supprimer la preuve de paiement'), findsNothing);
      expect(find.text('Partager par WhatsApp'), findsNothing);
      expect(find.text('Archiver'), findsOneWidget);
      expect(find.text('Imprimer le reçu PDF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  for (final (modification, role, integre, livraisons) in [
    ('aucune', 'VENDEUR', false, false),
    ('ajout', 'VENDEUR', false, false),
    ('suppression', 'VENDEUR', false, false),
    ('aucune', 'PROPRIETAIRE', false, false),
    ('aucune', 'GESTIONNAIRE', false, true),
    ('aucune', 'VENDEUR', true, false),
  ]) {
    testWidgets(
      'retour à la commande sélectionnée après $modification $role intégré=$integre livraisons=$livraisons',
      (tester) async {
        tester.view.physicalSize = Size(
          role == 'PROPRIETAIRE' ? 800 : 400,
          700,
        );
        tester.view.devicePixelRatio = 1;
        final initiales = List<Map<String, dynamic>>.from(commandes);
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
          commandes
            ..clear()
            ..addAll(initiales);
        });
        Map<String, dynamic> commande(int index) => {
          'id': 'scroll-$index',
          'cree_par': 'a',
          'reference': 'SCROLL-$index',
          'client': 'Client commun',
          'adresse_livraison': 'Adresse',
          'total': 100,
          'statut': 'EN_ATTENTE',
          'cree_le': maintenant.toIso8601String(),
        };
        commandes.addAll([for (var i = 0; i < 60; i++) commande(i)]);
        await tester.pumpWidget(
          MaterialApp(
            home: CommandesVentePage(
              role: role,
              integre: integre,
              livraisonsSeulement: livraisons,
            ),
          ),
        );
        await tester.runAsync(() async {
          for (var i = 0; i < 100; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 50));
            await tester.pump();
            if (find
                .widgetWithText(
                  TextField,
                  'Rechercher une référence ou un client',
                )
                .evaluate()
                .isNotEmpty)
              break;
          }
        });
        await tester.enterText(
          find.widgetWithText(
            TextField,
            'Rechercher une référence ou un client',
          ),
          'Client commun',
        );
        await tester.pumpAndSettle();
        final cible = find.text('SCROLL-25');
        await tester.scrollUntilVisible(
          cible,
          500,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.pumpAndSettle();
        final avant = tester.getTopLeft(cible).dy;
        final offsetAvant = tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels;
        final lecturesAvant = lecturesCommandes;
        await tester.tap(cible);
        await tester.pumpAndSettle();
        expect(find.byType(DetailCommandeVentePage), findsOneWidget);
        if (modification == 'ajout') {
          commandes.insertAll(0, [for (var i = 100; i < 130; i++) commande(i)]);
        } else if (modification == 'suppression') {
          commandes.removeWhere((c) => c['id'] == 'scroll-25');
        }
        await tester.pageBack();
        await tester.runAsync(() async {
          for (var i = 0; i < 200; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            await tester.pump(const Duration(milliseconds: 20));
            if (lecturesCommandes > lecturesAvant &&
                find.byType(DetailCommandeVentePage).evaluate().isEmpty &&
                find.byType(Scrollable).evaluate().isNotEmpty &&
                ((modification == 'suppression' &&
                        (tester
                                        .state<ScrollableState>(
                                          find.byType(Scrollable).first,
                                        )
                                        .position
                                        .pixels -
                                    offsetAvant)
                                .abs() <
                            1) ||
                    (cible.evaluate().isNotEmpty &&
                        (tester.getTopLeft(cible).dy - avant).abs() < 1))) {
              break;
            }
          }
        });
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pump(const Duration(milliseconds: 100));
        if (modification == 'suppression') {
          expect(cible, findsNothing);
          final offsetApres = tester
              .state<ScrollableState>(find.byType(Scrollable).first)
              .position
              .pixels;
          expect(offsetApres, closeTo(offsetAvant, 1));
        } else {
          expect(cible, findsOneWidget);
          expect(tester.getTopLeft(cible).dy, closeTo(avant, 1));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('ventes du jour : retrouve la commande après ajout', (
    tester,
  ) async {
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'test@example.invalid',
      password: 'test-password',
    );
    addTearDown(() => Supabase.instance.client.auth.signOut());
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    final initiales = List<Map<String, dynamic>>.from(commandes);
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      commandes
        ..clear()
        ..addAll(initiales);
    });
    Map<String, dynamic> commande(int index) => {
      'id': 'jour-$index',
      'reference': 'JOUR-$index',
      'client': 'Client',
      'statut': 'EN_ATTENTE',
      'total': 100,
      'frais_livraison': 0,
      'cree_le': maintenant.toIso8601String(),
    };
    commandes
      ..clear()
      ..addAll([for (var i = 0; i < 50; i++) commande(i)]);
    await tester.pumpWidget(
      const MaterialApp(home: VentesJourPage(role: 'VENDEUR')),
    );
    final cible = find.text('JOUR-20');
    await tester.runAsync(() async {
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        await tester.pump();
        if (find.text('JOUR-0').evaluate().isNotEmpty) break;
      }
    });
    await tester.scrollUntilVisible(
      cible,
      400,
      scrollable: find.descendant(
        of: find.byType(CustomScrollView),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    final avant = tester.getTopLeft(cible).dy;
    final lecturesAvant = lecturesCommandes;
    await tester.tap(cible);
    await tester.pumpAndSettle();
    commandes.insertAll(0, [for (var i = 100; i < 120; i++) commande(i)]);
    await tester.pageBack();
    await tester.runAsync(() async {
      for (var i = 0; i < 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await tester.pump(const Duration(milliseconds: 20));
        if (lecturesCommandes > lecturesAvant &&
            find.byType(DetailCommandeVentePage).evaluate().isEmpty &&
            cible.evaluate().isNotEmpty &&
            (tester.getTopLeft(cible).dy - avant).abs() < 1)
          break;
      }
    });
    expect(cible, findsOneWidget);
    expect(tester.getTopLeft(cible).dy, closeTo(avant, 1));
    expect(tester.takeException(), isNull);
  });

  for (final role in ['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR']) {
    testWidgets('$role imprime le reçu depuis le détail de la commande', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      impression.bytes = null;
      await tester.pumpWidget(
        MaterialApp(home: CommandesVentePage(role: role)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Imprimer le reçu PDF'), findsNothing);
      await tester.tap(find.byTooltip('Voir la commande').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('IMPRIMER LE REÇU CLIENT'));
      await tester.pumpAndSettle();
      expect(impression.name, 'recu-CMD-4.pdf');
      expect(ascii.decode(impression.bytes!.take(4).toList()), '%PDF');
    });
  }

  testWidgets('le menu de commande archive sans ouvrir la trésorerie', (
    tester,
  ) async {
    archivages.clear();
    final anciennesVentes = List<Map<String, dynamic>>.from(Donnees.ventesJour);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Options de la commande').first);
    await tester.pumpAndSettle();
    expect(find.text('Archiver'), findsOneWidget);
    expect(find.text('Imprimer le reçu PDF'), findsOneWidget);
    await tester.tap(find.text('Archiver'));
    await tester.pumpAndSettle();

    expect(archivages, ['1']);
    expect(Donnees.ventesJour, anciennesVentes);
    expect(tester.takeException(), isNull);
  });

  testWidgets('archives : suppression réservée au propriétaire et confirmée', (
    tester,
  ) async {
    final initiales = List<Map<String, dynamic>>.from(commandes);
    addTearDown(() {
      commandes
        ..clear()
        ..addAll(initiales);
      suppressions.clear();
      suppressionRefusee = false;
    });
    commandes
      ..clear()
      ..add({
        'id': 'archive',
        'reference': 'CV-ARCHIVE',
        'client': 'Client',
        'statut': 'EN_ATTENTE',
        'cree_le': maintenant.toIso8601String(),
        'archive_le': maintenant.toIso8601String(),
        'total': 100,
      });
    suppressionRefusee = true;
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesVentePage(role: 'PROPRIETAIRE', archives: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Partager par WhatsApp'), findsNothing);
    await tester.tap(find.byTooltip('Options de la commande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer définitivement'));
    await tester.pumpAndSettle();
    expect(suppressions, isEmpty);
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(suppressions, isEmpty);
    await tester.tap(find.byTooltip('Options de la commande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer définitivement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(suppressions, ['archive']);
    expect(
      find.textContaining('Impossible de supprimer la commande'),
      findsOneWidget,
    );
    expect(find.text('CV-ARCHIVE'), findsOneWidget);
    suppressionRefusee = false;
    await tester.tap(find.byTooltip('Options de la commande'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Supprimer définitivement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(suppressions, ['archive', 'archive']);
    expect(find.text('CV-ARCHIVE'), findsNothing);
  });

  testWidgets('archives : pas de suppression pour le gestionnaire', (
    tester,
  ) async {
    final initiales = List<Map<String, dynamic>>.from(commandes);
    addTearDown(() {
      commandes
        ..clear()
        ..addAll(initiales);
    });
    commandes
      ..clear()
      ..add({
        'id': 'archive',
        'reference': 'CV-ARCHIVE',
        'client': 'Client',
        'statut': 'EN_ATTENTE',
        'cree_le': maintenant.toIso8601String(),
        'archive_le': maintenant.toIso8601String(),
        'total': 100,
      });
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesVentePage(role: 'GESTIONNAIRE', archives: true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Partager par WhatsApp'), findsNothing);
    await tester.tap(find.byTooltip('Options de la commande'));
    await tester.pumpAndSettle();
    expect(find.text('Supprimer définitivement'), findsNothing);
  });

  for (final statut in ['A_VALIDER', 'ANNULEE', 'EN_ATTENTE']) {
    testWidgets('archives vendeur : suppression pour $statut', (tester) async {
      final initiales = List<Map<String, dynamic>>.from(commandes);
      addTearDown(() {
        commandes
          ..clear()
          ..addAll(initiales);
        suppressions.clear();
      });
      commandes
        ..clear()
        ..add({
          'id': 'archive',
          'reference': 'CV-ARCHIVE',
          'client': 'Client',
          'statut': statut,
          'cree_le': maintenant.toIso8601String(),
          'archive_le': maintenant.toIso8601String(),
          'total': 100,
        });
      suppressions.clear();
      await tester.pumpWidget(
        const MaterialApp(
          home: CommandesVentePage(role: 'VENDEUR', archives: true),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Options de la commande'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Supprimer définitivement'));
      await tester.pumpAndSettle();
      if (statut == 'EN_ATTENTE') {
        expect(find.textContaining('Suppression interdite'), findsOneWidget);
        expect(suppressions, isEmpty);
      } else {
        await tester.tap(find.text('SUPPRIMER'));
        await tester.pumpAndSettle();
        expect(suppressions, ['archive']);
      }
    });
  }

  testWidgets('archives : restauration rend la commande ancienne active', (
    tester,
  ) async {
    final initiales = List<Map<String, dynamic>>.from(commandes);
    addTearDown(() {
      commandes
        ..clear()
        ..addAll(initiales);
      restaurations.clear();
    });
    commandes
      ..clear()
      ..add({
        'id': 'ancienne',
        'reference': 'CV-ANCIENNE',
        'client': 'Client',
        'statut': 'EN_ATTENTE',
        'cree_le': '2020-01-01T00:00:00Z',
        'total': 100,
      });
    await tester.pumpWidget(
      const MaterialApp(
        home: CommandesVentePage(role: 'GESTIONNAIRE', archives: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Restaurer la commande'));
    await tester.pumpAndSettle();
    expect(restaurations, ['ancienne']);
    expect(find.text('CV-ANCIENNE'), findsNothing);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('CV-ANCIENNE'), findsOneWidget);
    expect(find.byTooltip('Partager par WhatsApp'), findsOneWidget);
  });

  testWidgets('le reçu PDF peut être imprimé depuis le menu de la commande', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    impression.bytes = null;
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Options de la commande').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Imprimer le reçu PDF'));
    await tester.pumpAndSettle();

    expect(impression.name, 'recu-CMD-4.pdf');
    expect(ascii.decode(impression.bytes!.take(4).toList()), '%PDF');
    expect(tester.takeException(), isNull);
  });

  testWidgets('le reçu inaccessible est signalé sans impression', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    recuInaccessible = true;
    impression.bytes = null;
    addTearDown(() => recuInaccessible = false);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voir la commande').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('IMPRIMER LE REÇU CLIENT'));
    await tester.pumpAndSettle();
    expect(impression.bytes, isNull);
    expect(
      find.textContaining('Impossible d’imprimer le reçu'),
      findsOneWidget,
    );
  });

  testWidgets('le livreur ne dispose pas du menu d’impression du reçu', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'LIVREUR')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Options de la commande'), findsNothing);
  });

  testWidgets('le reçu ne peut pas être imprimé avant validation', (
    tester,
  ) async {
    final anciens = [for (final c in commandes) c['statut']!];
    for (final c in commandes) {
      c['statut'] = 'A_VALIDER';
    }
    addTearDown(() {
      for (var i = 0; i < commandes.length; i++) {
        commandes[i]['statut'] = anciens[i];
      }
    });
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Voir la commande').first);
    await tester.pumpAndSettle();
    expect(find.text('IMPRIMER LE REÇU CLIENT'), findsNothing);
  });

  for (final role in ['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR']) {
    testWidgets('$role peut partager quel que soit le statut', (tester) async {
      tester.view.physicalSize = const Size(1400, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final anciens = [for (final commande in commandes) commande['statut']];
      addTearDown(() {
        for (var i = 0; i < commandes.length; i++) {
          commandes[i]['statut'] = anciens[i];
        }
      });
      for (final statut in [
        'A_VALIDER',
        'EN_ATTENTE',
        'EN_LIVRAISON',
        'LIVREE',
        'ANNULEE',
      ]) {
        for (final commande in commandes) {
          commande['statut'] = statut;
        }
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: CommandesVentePage(role: role),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Partager par WhatsApp'), findsWidgets);
        await tester.tap(find.byTooltip('Options de la commande').first);
        await tester.pumpAndSettle();
        expect(find.text('Partager par WhatsApp'), findsNothing);
        Navigator.of(tester.element(find.text('Archiver'))).pop();
        await tester.pumpAndSettle();
      }
    });
  }

  testWidgets('le menu du reçu reste accessible sur un écran étroit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'CMD-4');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Options de la commande'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.byTooltip('Options de la commande'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Options de la commande').first);
    await tester.pumpAndSettle();
    expect(find.text('Archiver'), findsOneWidget);
    expect(find.text('Imprimer le reçu PDF'), findsOneWidget);
    expect(find.text('Partager par WhatsApp'), findsNothing);
    expect(
      tester.getSize(find.text('Archiver')).width,
      greaterThanOrEqualTo(60),
    );
    expect(find.textContaining('Créée le ', skipOffstage: false), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les options du menu restent lisibles sur écran large', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1224, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Options de la commande').first);
    await tester.pumpAndSettle();
    final libelle = find.text('Archiver');
    expect(libelle, findsOneWidget);
    expect(find.text('Imprimer le reçu PDF'), findsOneWidget);
    expect(tester.getSize(libelle).width, greaterThanOrEqualTo(60));
    final paragraph = tester.renderObject<RenderParagraph>(libelle);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: 0, extentOffset: 'Archiver'.length),
    );
    expect(boxes.map((box) => box.top).toSet().length, lessThanOrEqualTo(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('recherche une commande par référence ou client', (tester) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'cmd-4');
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('CMD-4')),
      findsOneWidget,
    );
    expect(find.textContaining('CMD-1'), findsNothing);
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RÉINITIALISER LES FILTRES'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CMD-'), findsNWidgets(4));
  });

  testWidgets('les filtres restent fixes pendant le défilement', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final initiales = List<Map<String, dynamic>>.from(commandes);
    addTearDown(() {
      commandes
        ..clear()
        ..addAll(initiales);
    });
    commandes
      ..clear()
      ..addAll([
        for (var index = 1; index <= 40; index++)
          {
            'id': 'sticky-$index',
            'cree_par': 'a',
            'reference': 'STICKY-$index',
            'client': 'Client commun',
            'adresse_livraison': 'Adresse',
            'total': 100,
            'statut': 'EN_ATTENTE',
            'cree_le': maintenant.toIso8601String(),
          },
      ]);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();

    final recherche = find.widgetWithText(
      TextField,
      'Rechercher une référence ou un client',
    );
    final filtre = find.text('Filtres');
    final positionRecherche = tester.getTopLeft(recherche).dy;
    final positionFiltre = tester.getTopLeft(filtre).dy;
    await tester.drag(find.byType(ListView).last, const Offset(0, -500));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(recherche).dy, closeTo(positionRecherche, 1));
    expect(tester.getTopLeft(filtre).dy, closeTo(positionFiltre, 1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('le scan de facture retrouve la commande malgré les filtres', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    final statut = find.byType(DropdownButtonFormField<String>).last;
    await tester.ensureVisible(statut);
    await tester.tap(statut);
    await tester.pumpAndSettle();
    await tester.tap(find.text('En livraison').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Scanner un reçu'));
    await tester.pumpAndSettle();
    tester.widget<MobileScanner>(find.byType(MobileScanner)).onDetect!(
      BarcodeCapture(barcodes: [Barcode(rawValue: 'CMD-4')]),
    );
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(Card), matching: find.text('CMD-4')),
      findsOneWidget,
    );
    expect(find.textContaining('CMD-1'), findsNothing);
  });

  testWidgets(
    'le compteur suit les retraits en attente et signale les erreurs',
    (tester) async {
      retraits = [
        {'commande_id': '1'},
        {'commande_id': '2'},
        {'commande_id': '3', 'type': 'RETOUR'},
      ];
      addTearDown(() {
        retraits = [];
        retraitsIndisponibles = false;
      });
      await tester.pumpWidget(
        const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();
      final icone = find.byTooltip('Retraits à confirmer');
      expect(
        find.descendant(of: icone, matching: find.text('2')),
        findsOneWidget,
      );

      retraits = [
        {'commande_id': '2'},
      ];
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: icone, matching: find.text('1')),
        findsOneWidget,
      );

      retraitsIndisponibles = true;
      await tester.pump(const Duration(seconds: 15));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Retraits : nombre indisponible'), findsOneWidget);
      expect(find.text('!'), findsOneWidget);
    },
  );

  testWidgets('signale une erreur de chargement des créateurs', (tester) async {
    suiviIndisponible = true;
    addTearDown(() => suiviIndisponible = false);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Suivi indisponible'), findsOneWidget);
    expect(find.textContaining('CMD-'), findsNothing);
  });

  testWidgets('le menu des statuts reste utilisable sur un écran étroit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    final statut = find.byType(DropdownButtonFormField<String>).last;
    await tester.ensureVisible(statut);
    await tester.pumpAndSettle();
    await tester.tap(statut);
    await tester.pumpAndSettle();
    await tester.tap(find.text('En livraison').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('CMD-1'), findsOneWidget);
    expect(find.text('CMD-4'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('CMD-3'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('CMD-3'), findsOneWidget);
  });

  testWidgets('combine créateur, statut et période puis réinitialise', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('CMD-'), findsNWidgets(4));

    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alice').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('En livraison').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('CMD-'), findsNWidgets(2));

    await tester.tap(find.text('Date de création'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    final dates = find.descendant(
      of: find.byType(DateRangePickerDialog),
      matching: find.byType(TextField),
    );
    await tester.enterText(
      dates.at(0),
      '${maintenant.month}/10/${maintenant.year}',
    );
    await tester.enterText(
      dates.at(1),
      '${maintenant.month}/15/${maintenant.year}',
    );
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    final mois = maintenant.month.toString().padLeft(2, '0');
    expect(
      find.text('10/$mois/${maintenant.year} – 15/$mois/${maintenant.year}'),
      findsOneWidget,
    );
    expect(find.textContaining('CMD-1'), findsOneWidget);
    expect(find.textContaining('CMD-'), findsOneWidget);

    await tester.tap(find.text('RÉINITIALISER LES FILTRES'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CMD-'), findsNWidgets(4));
  });

  testWidgets('regroupe les filtres et combine groupe et employé affecté', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: CommandesVentePage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Employé affecté'), findsNothing);
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    expect(find.text('Créé par'), findsOneWidget);
    expect(find.text('Date de création'), findsOneWidget);
    await tester.tap(
      find.widgetWithText(DropdownButtonFormField<String>, 'Employé affecté'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Agent Beta').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('CMD-2'), findsOneWidget);
    expect(find.textContaining('CMD-3'), findsOneWidget);
    expect(find.textContaining('CMD-1'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('filtre-groupe')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groupe B').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('CMD-3'), findsOneWidget);
    expect(find.textContaining('CMD-2'), findsNothing);
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CMD-3'), findsOneWidget);
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('RÉINITIALISER LES FILTRES'));
    await tester.pumpAndSettle();
    expect(find.textContaining('CMD-'), findsNWidgets(4));
  });
}
