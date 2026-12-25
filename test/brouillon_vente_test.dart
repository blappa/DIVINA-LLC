import 'dart:convert';
import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/supabase_service.dart';
import 'package:divina_shopping/vendeuse.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;

  @override
  Future<void> removeItem({required String key}) async {}

  @override
  Future<void> setItem({required String key, required String value}) async {}
}

Finder _champsPrixVente() => find.byWidgetPredicate((widget) {
  if (widget is! TextFormField) return false;
  final cle = widget.key;
  return cle is ObjectKey ||
      (cle is ValueKey<String> && cle.value.startsWith('prix-recu-'));
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var conflit = true;
  final requetes = <Map<String, dynamic>>[];
  var lectures = 0;
  var nombreBrouillons = 0;
  var erreurComptage = false;
  var roleCreation = 'VENDEUR';
  var suppressionEnCours = false;
  var erreurSuppressionPhotos = false;
  final etapesSuppression = <String>[];
  final photosASupprimer = <String>[];
  final modificationsCommandes = <Map<String, dynamic>>[];
  var remises = <Map<String, dynamic>>[];

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        if (request.url.path ==
            '/rest/v1/rpc/modifier_commande_vente_en_attente') {
          modificationsCommandes.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          return http.Response('', 204, request: request);
        }
        if (request.url.path == '/rest/v1/rpc/supprimer_brouillon_vente') {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          expect(params['p_id'], 'draft-id');
          etapesSuppression.add(
            params['p_finaliser'] == true ? 'fin' : 'début',
          );
          suppressionEnCours = true;
          return http.Response('', 204, request: request);
        }
        if (request.url.path == '/storage/v1/object/list/brouillons-vente') {
          expect(jsonDecode(request.body)['prefix'], 'draft-id');
          etapesSuppression.add('liste');
          return http.Response(
            jsonEncode([
              for (final nom in photosASupprimer) {'id': nom, 'name': nom},
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/storage/v1/object/brouillons-vente' &&
            request.method == 'DELETE') {
          etapesSuppression.add('photos');
          if (erreurSuppressionPhotos) {
            return http.Response('{"message":"refusé"}', 403, request: request);
          }
          expect(jsonDecode(request.body)['prefixes'], [
            for (final nom in photosASupprimer) 'draft-id/$nom',
          ]);
          final reponse = [
            for (final nom in photosASupprimer) {'id': nom, 'name': nom},
          ];
          photosASupprimer.clear();
          return http.Response(
            jsonEncode(reponse),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/get_remises_articles') {
          return http.Response(
            jsonEncode(remises),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/obtenir_groupes_entites') {
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/rechercher_article_scan_vente') {
          return http.Response(
            jsonEncode([
              {
                'code': '123',
                'nom': 'Article test',
                'prix_vente': 900,
                'prix_achat': 200,
                'quantite': 10,
                'categorie': 'Divers',
                'actif': true,
                'supprime_definitivement': false,
              },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/articles' ||
            request.url.path == '/rest/v1/employes' ||
            request.url.path == '/rest/v1/commandes_vente' ||
            request.url.path == '/rest/v1/rpc/get_suivi_commandes_vente' ||
            request.url.path == '/rest/v1/rpc/get_retraits_livraison' ||
            request.url.path ==
                '/rest/v1/rpc/get_notifications_approvisionnement' ||
            request.url.path == '/rest/v1/rpc/get_notifications_employe') {
          return http.Response(
            '[]',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path ==
            '/storage/v1/object/brouillons-vente/draft-id/photo.jpg') {
          if (request.method == 'POST') {
            expect(
              request.headers['content-type'],
              startsWith('multipart/form-data;'),
            );
            expect(request.headers['x-upsert'], 'false');
            expect(request.body, contains('content-type: image/jpeg'));
            expect(request.body, contains(String.fromCharCodes([1, 2, 3])));
            return http.Response(
              jsonEncode({'Key': 'brouillons-vente/draft-id/photo.jpg'}),
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          expect(request.method, 'GET');
          return http.Response.bytes(
            [1, 2, 3],
            200,
            request: request,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        if (request.url.path == '/rest/v1/brouillons_vente') {
          if (request.method == 'HEAD') {
            expect(request.url.queryParameters['commande_id'], 'is.null');
            expect(request.headers['prefer'], contains('count=exact'));
            if (erreurComptage) {
              return http.Response('', 403, request: request);
            }
            return http.Response(
              '',
              200,
              request: request,
              headers: {'content-range': '*/$nombreBrouillons'},
            );
          }
          lectures++;
          return http.Response(
            jsonEncode([
              {
                'id': 'draft-id',
                'version': lectures,
                'reference': 'BR-TEST',
                'client': 'Client',
                'role_creation': roleCreation,
                'suppression_en_cours': suppressionEnCours,
                'modifie_le': '2026-12-01T10:00:00Z',
                'donnees': {
                  'client': 'Client',
                  'telephone': '',
                  'adresse': 'Adresse',
                  'frais_livraison': 0,
                  'assignees': [],
                  'lignes': [
                    {'code': '123', 'quantite': 1},
                  ],
                },
              },
            ]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.url.path, '/rest/v1/rpc/sauver_brouillon_vente');
        requetes.add(jsonDecode(request.body) as Map<String, dynamic>);
        if (conflit) {
          return http.Response(
            jsonEncode({
              'code': '40001',
              'message': 'Le brouillon a été modifié. Actualisez-le',
            }),
            409,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (requetes.last['p_id'] == null) nombreBrouillons++;
        return http.Response(
          jsonEncode({
            'id': 'draft-id',
            'reference': 'BR-TEST',
            'version': ((requetes.last['p_version'] as int?) ?? 0) + 1,
          }),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  testWidgets('affiche la remise et la recalcule sur le prix saisi', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() {
      Donnees.produits = oldProducts;
      remises = [];
    });
    Donnees.produits = [
      Produit('123', 'Article test', 1000, 10, 'Divers', 200),
    ];
    remises = [
      {'code': '123', 'remise': 20},
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'PROPRIETAIRE',
          quantitesInitiales: {'123': 1},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Promotion : -20.0 % · 800 FCFA'), findsOneWidget);
    await tester.enterText(_champsPrixVente(), '700');
    await tester.pumpAndSettle();
    expect(find.text('Promotion : -20.0 % · 560 FCFA'), findsOneWidget);
  });

  for (final role in ['VENDEUR', 'GESTIONNAIRE']) {
    testWidgets('$role calcule immédiatement le total du prix proposé', (
      tester,
    ) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() {
        Donnees.produits = anciensProduits;
        remises = [];
      });
      Donnees.produits = [
        Produit('123', 'Article test', 1000, 10, 'Divers', 200),
      ];
      remises = [
        {'code': '123', 'remise': 20},
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: role,
            quantitesInitiales: const {'123': 2},
          ),
        ),
      );
      await tester.pumpAndSettle();
      final marchandise = find
          .ancestor(of: find.text('Marchandise'), matching: find.byType(Row))
          .first;
      expect(
        find.descendant(of: marchandise, matching: find.text('1600 FCFA')),
        findsOneWidget,
      );
      await tester.enterText(_champsPrixVente(), '700');
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: marchandise, matching: find.text('1120 FCFA')),
        findsOneWidget,
      );
      await tester.enterText(_champsPrixVente(), '0');
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: marchandise, matching: find.text('0 FCFA')),
        findsOneWidget,
      );
      await tester.enterText(_champsPrixVente(), '');
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: marchandise, matching: find.text('1600 FCFA')),
        findsOneWidget,
      );
    });
  }

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets('$role valide ou annule un prix saisi', (tester) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      await tester.binding.setSurfaceSize(const Size(1000, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Donnees.produits = [
        Produit('123', 'Article test', 1000, 10, 'Divers', 200),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: role,
            commandeExistante: const {
              'id': 'commande-id',
              'updated_at': '2026-12-07T10:00:00Z',
              'client': 'Alice',
              'adresse_livraison': 'Adresse',
              'frais_livraison': 50,
              'statut': 'A_VALIDER',
            },
            lignesExistantes: const [
              {
                'id': 'ligne-123',
                'code': '123',
                'produit': 'Article test',
                'quantite': 1,
                'prix_unitaire': 1000,
              },
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      Color couleur() =>
          (tester
                      .widget<TextField>(
                        find.descendant(
                          of: _champsPrixVente(),
                          matching: find.byType(TextField),
                        ),
                      )
                      .decoration!
                      .enabledBorder!
                  as OutlineInputBorder)
              .borderSide
              .color;
      for (final essai in [
        (prix: '1000', couleur: Colors.amber),
        (prix: '900', couleur: rougeC),
        (prix: '1100', couleur: vertC),
      ]) {
        await tester.enterText(_champsPrixVente(), essai.prix);
        await tester.pump();
        expect(couleur(), essai.couleur);
        expect(find.byTooltip('Valider le prix saisi'), findsOneWidget);
        expect(
          find.byTooltip('Annuler la modification du prix'),
          findsOneWidget,
        );
      }
      await tester.ensureVisible(find.byTooltip('Valider le prix saisi'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Valider le prix saisi'));
      await tester.enterText(_champsPrixVente(), '900');
      await tester.ensureVisible(
        find.byTooltip('Annuler la modification du prix'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Annuler la modification du prix'));
      await tester.pump();
      expect(
        tester
            .widget<TextField>(
              find.descendant(
                of: _champsPrixVente(),
                matching: find.byType(TextField),
              ),
            )
            .controller!
            .text,
        '1100',
      );
    });
  }

  testWidgets('recherche les articles du catalogue et de la commande', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [
      Produit('001', 'Robe bleue', 1000, 10, 'Divers', 200),
      Produit('002', 'Robe rouge', 2000, 10, 'Divers', 200),
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'PROPRIETAIRE',
          quantitesInitiales: {'001': 1, '002': 1},
        ),
      ),
    );
    await tester.pumpAndSettle();
    final rechercheCommande = find
        .widgetWithText(TextField, 'Rechercher un article ou un code-barres')
        .first;
    await tester.enterText(rechercheCommande, '002');
    await tester.pumpAndSettle();
    expect(find.text('Robe rouge'), findsOneWidget);
    expect(find.text('Robe bleue'), findsNothing);
    await tester.enterText(rechercheCommande, '');
    await tester.pumpAndSettle();
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    final rechercheCatalogue = find
        .widgetWithText(TextField, 'Rechercher un article ou un code-barres')
        .last;
    await tester.enterText(rechercheCatalogue, '001 bleue');
    await tester.pumpAndSettle();
    final feuille = find.byType(BottomSheet).last;
    expect(
      find.descendant(of: feuille, matching: find.text('Robe rouge')),
      findsNothing,
    );
    expect(
      find.descendant(of: feuille, matching: find.text('Robe bleue')),
      findsOneWidget,
    );
  });

  testWidgets('modifie une commande existante sans changer ses prix vendeur', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() {
      Donnees.produits = oldProducts;
      remises = [];
    });
    modificationsCommandes.clear();
    remises = [
      {'code': '123', 'remise': 20},
    ];
    Donnees.produits = [Produit('123', 'Article test', 900, 10, 'Divers', 200)];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          commandeExistante: {
            'id': 'commande-id',
            'updated_at': '2026-12-07T10:00:00Z',
            'client': 'Alice',
            'client_telephone': '123',
            'adresse_livraison': 'Adresse',
            'frais_livraison': 50,
          },
          lignesExistantes: [
            {
              'id': 'ligne-123',
              'code': '123',
              'produit': 'Article test',
              'quantite': 2,
              'prix_unitaire': 600,
            },
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LA COMMANDE'), findsOneWidget);
    final proposition = find.widgetWithText(
      TextFormField,
      'Proposer un numéro',
    );
    expect(tester.widget<TextFormField>(proposition).controller!.text, isEmpty);
    await tester.enterText(proposition, '611223344');
    expect(find.text('Prix de vente : 600 FCFA'), findsOneWidget);
    expect(find.textContaining('Quantité : 2'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Nom du client *'),
      'Alice modifiée',
    );
    await tester.tap(find.byTooltip('Ajouter une unité'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      250,
      scrollable: find
          .descendant(
            of: find.byType(SingleChildScrollView).first,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(modificationsCommandes, hasLength(1));
    expect(modificationsCommandes.single['p_commande_id'], 'commande-id');
    expect(modificationsCommandes.single['p_client'], 'Alice modifiée');
    expect(modificationsCommandes.single['p_telephone'], '611223344');
    expect(modificationsCommandes.single['p_lignes'], [
      {'id': 'ligne-123', 'code': '123', 'quantite': 3, 'prix_unitaire': 600},
    ]);
  });

  for (final role in ['VENDEUR', 'GESTIONNAIRE']) {
    testWidgets('$role modifie une proposition avant validation', (
      tester,
    ) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() {
        Donnees.produits = anciensProduits;
        remises = [];
      });
      modificationsCommandes.clear();
      remises = [
        {'code': '123', 'remise': 30},
      ];
      Donnees.produits = [
        Produit('123', 'Article test', 1000, 10, 'Divers', 200),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: NouvelleCommandeVentePage(
            role: role,
            commandeExistante: const {
              'id': 'commande-id',
              'updated_at': '2026-12-07T10:00:00Z',
              'client': 'Alice',
              'adresse_livraison': 'Adresse',
              'frais_livraison': 50,
              'statut': 'A_VALIDER',
            },
            lignesExistantes: const [
              {
                'id': 'ligne-123',
                'code': '123',
                'produit': 'Article test',
                'quantite': 2,
                'prix_unitaire': 800,
                'prix_propose': 800,
                'prix_recu_client': 640,
              },
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      final marchandise = find
          .ancestor(of: find.text('Marchandise'), matching: find.byType(Row))
          .first;
      expect(
        find.descendant(of: marchandise, matching: find.text('1280 FCFA')),
        findsOneWidget,
      );
      expect(
        tester.widget<TextFormField>(_champsPrixVente()).initialValue,
        '800',
      );
      await tester.enterText(_champsPrixVente(), '750');
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: marchandise, matching: find.text('1050 FCFA')),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('ENREGISTRER LES MODIFICATIONS'),
        250,
        scrollable: find
            .descendant(
              of: find.byType(SingleChildScrollView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
      await tester.pumpAndSettle();
      expect(modificationsCommandes.single['p_lignes'], [
        {
          'id': 'ligne-123',
          'code': '123',
          'quantite': 2,
          'prix_unitaire': 800,
          'prix_recu_client': 750,
        },
      ]);
    });
  }

  testWidgets('le propriétaire modifie le prix d’une commande existante', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    modificationsCommandes.clear();
    Donnees.produits = [Produit('123', 'Article test', 900, 10, 'Divers', 200)];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'PROPRIETAIRE',
          commandeExistante: {
            'statut': 'A_VALIDER',
            'id': 'commande-id',
            'updated_at': '2026-12-07T10:00:00Z',
            'client': 'Alice',
            'client_telephone': '123',
            'adresse_livraison': 'Adresse',
            'frais_livraison': 50,
          },
          lignesExistantes: [
            {
              'id': 'ligne-123',
              'code': '123',
              'produit': 'Article test',
              'quantite': 2,
              'prix_unitaire': 600,
              'prix_propose': 550,
              'prix_a_valider': 650,
            },
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.widgetWithText(TextFormField, 'Téléphone (facultatif)'),
      findsOneWidget,
    );
    expect(find.text('Prix initial : 550 FCFA'), findsNothing);
    expect(
      tester.widget<TextFormField>(_champsPrixVente()).initialValue,
      '650',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Téléphone (facultatif)'),
      '612345678',
    );
    await tester.enterText(_champsPrixVente(), '700');
    final scroll = find.descendant(
      of: find
          .ancestor(
            of: find.text('Nom du client *'),
            matching: find.byType(SingleChildScrollView),
          )
          .first,
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      250,
      scrollable: scroll.first,
    );
    await tester.pumpAndSettle();
    expect(find.text('1250 FCFA'), findsOneWidget);
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(modificationsCommandes.single['p_telephone'], '612345678');
    expect(modificationsCommandes.single['p_lignes'], [
      {'id': 'ligne-123', 'code': '123', 'quantite': 2, 'prix_unitaire': 700},
    ]);
  });

  for (final role in ['VENDEUR', 'GESTIONNAIRE']) {
    testWidgets(
      'la nouvelle commande $role ne montre pas le paiement désactivé',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(home: NouvelleCommandeVentePage(role: role)),
        );
        await tester.pumpAndSettle();
        expect(find.text('Nom du client *'), findsOneWidget);
        expect(
          find.widgetWithText(TextFormField, 'Téléphone (facultatif)'),
          findsOneWidget,
        );
        expect(find.text('Mode de paiement'), findsNothing);
        await tester.scrollUntilVisible(
          find.text('SOUMETTRE POUR VALIDATION'),
          300,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('SOUMETTRE POUR VALIDATION'), findsOneWidget);
        expect(find.text('Mode de paiement'), findsNothing);
      },
    );
  }

  testWidgets(
    'la nouvelle commande propriétaire affiche le téléphone facultatif',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: NouvelleCommandeVentePage(role: 'PROPRIETAIRE'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextFormField, 'Téléphone (facultatif)'),
        findsOneWidget,
      );
    },
  );

  testWidgets('saving a draft preserves owner prices and reports a conflict', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    final brouillon = {
      'id': 'draft-id',
      'version': 2,
      'role_creation': 'PROPRIETAIRE',
      'donnees': {
        'client': 'Client',
        'telephone': '',
        'adresse': 'Adresse',
        'frais_livraison': 50,
        'assignees': ['employee-id'],
        'lignes': [
          {
            'code': '123',
            'quantite': 2,
            'prix_unitaire': 600,
            'photo_proposition': 'draft-id/offre.jpg',
            'photo_selection_client': 'draft-id/retour.jpg',
          },
        ],
      },
    };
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
    await tester.tap(find.byTooltip('Ajouter une unité'));
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER EN BROUILLON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Le catalogue a été modifié'), findsOneWidget);
    expect(find.text('MODIFIER LE CATALOGUE'), findsOneWidget);
    expect(requetes.single['p_id'], 'draft-id');
    expect(requetes.single['p_version'], 2);
    final donnees = requetes.single['p_donnees'] as Map<String, dynamic>;
    expect(donnees['assignees'], ['employee-id']);
    expect(donnees['lignes'], [
      {
        'code': '123',
        'quantite': 3,
        'prix_unitaire': 600,
        'prix_recu_client': 0,
        'photo_proposition': 'draft-id/offre.jpg',
        'photo_selection_client': 'draft-id/retour.jpg',
      },
    ]);
    expect(donnees['selection_client_confirmee'], false);

    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    brouillon['version'] = 3;
    conflit = false;
    await tester.tap(find.text('Ouvrir'));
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
    expect(find.text('Catalogue BR-TEST enregistré.'), findsOneWidget);
    expect(requetes.length, 2);
    expect(requetes.last['p_version'], 3);
  });

  testWidgets('refreshes the draft list after returning from the editor', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    expect(lectures, 1);
    await tester.tap(find.text('BR-TEST · Client'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Back'));
    await tester.pumpAndSettle();
    expect(lectures, 3);
  });

  testWidgets(
    'shows the draft count and keeps an unbadged envelope when empty',
    (tester) async {
      nombreBrouillons = 2;
      erreurComptage = false;
      await tester.pumpWidget(
        const MaterialApp(home: CommandesVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();
      var badge = tester.widget<Badge>(
        find.descendant(
          of: find.byTooltip('Catalogues'),
          matching: find.byType(Badge),
        ),
      );
      expect(badge.isLabelVisible, isTrue);
      expect(badge.backgroundColor, Colors.red);
      expect(find.text('2'), findsOneWidget);

      await tester.tap(find.byTooltip('Catalogues'));
      await tester.pumpAndSettle();
      nombreBrouillons = 0;
      await tester.pageBack();
      await tester.pumpAndSettle();
      badge = tester.widget<Badge>(
        find.descendant(
          of: find.byTooltip('Catalogues'),
          matching: find.byType(Badge),
        ),
      );
      expect(badge.isLabelVisible, isFalse);
      expect(find.byIcon(Icons.drafts_outlined), findsOneWidget);

      nombreBrouillons = 1;
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('1'), findsOneWidget);

      erreurComptage = true;
      await tester.pump(const Duration(minutes: 1));
      await tester.pumpAndSettle();
      expect(find.text('!'), findsOneWidget);
      expect(
        find.byTooltip('Catalogues : nombre indisponible'),
        findsOneWidget,
      );
      erreurComptage = false;
    },
    skip: !const bool.fromEnvironment('BROUILLONS_VENTE'),
  );

  testWidgets(
    'new order shows the personal draft notification and opens drafts',
    (tester) async {
      nombreBrouillons = 1;
      erreurComptage = false;
      await tester.pumpWidget(
        const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
      );
      await tester.pumpAndSettle();
      expect(find.byTooltip('Catalogues'), findsOneWidget);
      expect(find.text('1'), findsOneWidget);
      await tester.tap(find.byTooltip('Catalogues'));
      await tester.pumpAndSettle();
      expect(find.text('BR-TEST · Client'), findsOneWidget);
      nombreBrouillons = 0;
      await tester.pageBack();
      await tester.pumpAndSettle();
      final badge = tester.widget<Badge>(find.byType(Badge));
      expect(badge.isLabelVisible, isFalse);
    },
    skip: !const bool.fromEnvironment('BROUILLONS_VENTE'),
  );

  testWidgets('seller menu opens a newly saved draft and refreshes its count', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const connectivity = MethodChannel(
      'dev.fluttercommunity.plus/connectivity_status',
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    final oldProducts = Donnees.produits;
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    nombreBrouillons = 0;
    erreurComptage = false;
    conflit = false;
    addTearDown(() {
      Donnees.produits = oldProducts;
      conflit = true;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });

    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Menu').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Mes catalogues'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    expect(find.text('Mes catalogues'), findsOneWidget);
    expect(find.text('0'), findsNothing);

    await tester.tap(find.text('PLACER UNE COMMANDE'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), 'Client');
    await tester.enterText(find.byType(TextFormField).at(2), 'Adresse');
    tester.testTextInput.hide();
    await tester.pumpAndSettle();
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article test').last);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER EN BROUILLON'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(NouvelleCommandeVentePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.ensureVisible(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER EN BROUILLON'));
    await tester.pumpAndSettle();
    expect(find.text('Catalogue BR-TEST enregistré.'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Mes catalogues'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.text('Mes catalogues'));
    await tester.pumpAndSettle();
    expect(find.text('BR-TEST · Client'), findsOneWidget);
    nombreBrouillons = 0;
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('1'), findsNothing);
    erreurComptage = true;
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('Nombre indisponible'), findsOneWidget);
    expect(find.text('!'), findsOneWidget);
    erreurComptage = false;
    expect(tester.takeException(), isNull);
  }, skip: !const bool.fromEnvironment('BROUILLONS_VENTE'));

  test(
    'deletes draft photos before finalizing and can retry a failure',
    () async {
      etapesSuppression.clear();
      photosASupprimer.addAll(['offre.jpg', 'retour.jpg']);
      erreurSuppressionPhotos = true;
      await expectLater(
        Supa.supprimerBrouillonVente(id: 'draft-id', version: 1),
        throwsA(isA<StorageException>()),
      );
      expect(etapesSuppression, ['début', 'liste', 'photos']);
      expect(suppressionEnCours, isTrue);
      erreurSuppressionPhotos = false;
      etapesSuppression.clear();
      await Supa.supprimerBrouillonVente(id: 'draft-id', version: 1);
      expect(etapesSuppression, ['début', 'liste', 'photos', 'liste', 'fin']);
      expect(photosASupprimer, isEmpty);
      suppressionEnCours = false;
    },
  );

  testWidgets('creator can delete an old draft after a role change', (
    tester,
  ) async {
    roleCreation = 'PROPRIETAIRE';
    addTearDown(() => roleCreation = 'VENDEUR');
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('BR-TEST · Client'), findsOneWidget);
    expect(find.byTooltip('Supprimer le catalogue'), findsOneWidget);
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Supprimer le catalogue'), findsOneWidget);
    etapesSuppression.clear();
    await tester.tap(find.byTooltip('Supprimer le catalogue'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Les photos du catalogue'), findsOneWidget);
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(etapesSuppression, isEmpty);
    await tester.tap(find.byTooltip('Supprimer le catalogue'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SUPPRIMER'));
    await tester.pumpAndSettle();
    expect(etapesSuppression, ['début', 'liste', 'fin']);
    expect(find.text('Catalogue supprimé.'), findsOneWidget);
    suppressionEnCours = false;
  });

  testWidgets('interrupted deletion can be retried without opening the draft', (
    tester,
  ) async {
    suppressionEnCours = true;
    addTearDown(() => suppressionEnCours = false);
    await tester.pumpWidget(
      const MaterialApp(home: BrouillonsVentePage(role: 'VENDEUR')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Suppression incomplète : réessayez.'), findsOneWidget);
    expect(find.byTooltip('Supprimer le catalogue'), findsOneWidget);
    await tester.tap(find.text('BR-TEST · Client'));
    await tester.pumpAndSettle();
    expect(find.byType(NouvelleCommandeVentePage), findsNothing);
  });

  test('uploads and downloads draft photos from the private bucket', () async {
    final uploaded = await Supa.televerserPhotoBrouillon(
      chemin: 'draft-id/photo.jpg',
      contenu: Uint8List.fromList([1, 2, 3]),
    );
    expect(uploaded, 'brouillons-vente/draft-id/photo.jpg');
    expect(await Supa.telechargerPhotoBrouillon('draft-id/photo.jpg'), [
      1,
      2,
      3,
    ]);
  });
}
