import 'dart:async';
import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/simulation_objectif.dart';
import 'package:divina_shopping/supabase_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:share_plus_platform_interface/share_plus_platform_interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> setItem({required String key, required String value}) async {}
  @override
  Future<void> removeItem({required String key}) async {}
}

class _PartageTest extends SharePlatform {
  ShareParams? params;

  @override
  Future<ShareResult> share(ShareParams params) async {
    this.params = params;
    return ShareResult.unavailable;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var simulations = <Map<String, dynamic>>[];
  var fournisseurEtranger = false;
  var autresAssociations = <Map<String, dynamic>>[];
  List<Produit>? catalogueServeur;
  List<Map<String, dynamic>>? lignesSimulationServeur;
  List<Map<String, dynamic>> bonsSimulation = [];
  List<Map<String, dynamic>> lignesBonSimulation = [];
  final lignesSousBons = <String, List<Map<String, dynamic>>>{};
  final modificationsBonSimulation = <Map<String, dynamic>>[];
  final modificationsPhotosBon = <Map<String, dynamic>>[];
  var erreurCatalogue = false;
  final prolongations = <Map<String, dynamic>>[];
  final modificationsLignes = <Map<String, dynamic>>[];
  final modificationsFormulaire = <Map<String, dynamic>>[];
  final modificationsPhotosSimulation = <Map<String, dynamic>>[];
  final modificationsGroupe = <Map<String, dynamic>>[];
  final creationsSimulation = <Map<String, dynamic>>[];
  final routesCreationSimulation = <String>[];
  String? idCreePourPartage;
  final partage = _PartageTest();
  late SharePlatform anciennePlateforme;
  Completer<void>? attenteLignes;
  Completer<void>? attenteFournisseurs;
  setUpAll(() async {
    anciennePlateforme = SharePlatform.instance;
    SharePlatform.instance = partage;
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        final Object? reponse;
        if (request.url.path ==
                '/rest/v1/rpc/enregistrer_simulation_avec_groupe' ||
            request.url.path ==
                '/rest/v1/rpc/enregistrer_simulation_administrateur') {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          creationsSimulation.add(params);
          routesCreationSimulation.add(request.url.path);
          final id = idCreePourPartage;
          if (id != null) {
            simulations = [
              {
                'id': id,
                'montant_cible': params['p_montant_cible'],
                'debut': params['p_debut'],
                'fin': params['p_fin'],
                'criteres_selection': params['p_criteres'],
                'statut_calcul': 'EN_COURS',
                'bon_commande_cree': false,
                'created_at': '2026-01-01T00:00:00Z',
              },
            ];
            lignesSimulationServeur = [
              for (final ligne in params['p_lignes'] as List)
                Map<String, dynamic>.from(ligne as Map),
            ];
          }
          reponse = id ?? 'simulation-creee';
        } else if (request.url.path ==
            '/rest/v1/rpc/get_simulations_objectif_statuts') {
          reponse = simulations;
        } else if (request.url.path == '/rest/v1/rpc/obtenir_groupes_entites') {
          reponse = [];
        } else if (request.url.path == '/rest/v1/groupes') {
          reponse = [
            {
              'id': 'groupe-a',
              'label': 'A',
              'description': null,
              'actif': true,
            },
          ];
        } else if (request.url.path ==
            '/rest/v1/rpc/get_bons_fournisseurs_devise') {
          reponse = bonsSimulation;
        } else if (request.url.path ==
            '/rest/v1/rpc/get_lignes_bon_fournisseur_devise') {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          reponse =
              lignesSousBons[params['p_commande_id']] ?? lignesBonSimulation;
        } else if (request.url.path ==
            '/rest/v1/rpc/modifier_photos_bon_fournisseur') {
          modificationsPhotosBon.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          reponse = '2026-01-01T10:01:00Z';
        } else if (request.url.path ==
                '/rest/v1/rpc/modifier_bon_fournisseur' ||
            request.url.path == '/rest/v1/rpc/modifier_sous_bon_fournisseur') {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          modificationsBonSimulation.add(params);
          final modifiees = params['p_lignes'] as List;
          final commandeId =
              (params['p_commande_id'] ?? params['p_sous_bon_id']) as String;
          final lignes = lignesSousBons[commandeId] ?? lignesBonSimulation;
          final actualisees = [
            for (final ligne in lignes)
              {
                ...ligne,
                'qte_commandee':
                    (modifiees.firstWhere(
                          (element) => element['id'] == ligne['id'],
                        )
                        as Map)['quantite'],
              },
          ];
          if (lignesSousBons.containsKey(commandeId)) {
            lignesSousBons[commandeId] = actualisees;
          } else {
            lignesBonSimulation = actualisees;
          }
          reponse = null;
        } else if (request.url.path == '/rest/v1/rpc/get_simulation_edition') {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          final simulation = simulations.firstWhere(
            (s) => s['id'].toString() == params['p_simulation_id'],
          );
          reponse = {
            'simulation': simulation,
            'version': 'version-1',
            'frequence': simulation.containsKey('frequence_test')
                ? simulation['frequence_test']
                : 'QUOTIDIENNE',
            'suivre': simulation.containsKey('suivre_test')
                ? simulation['suivre_test']
                : true,
            'bon_id': simulation['bon_commande_cree'] == true ? 'bon-1' : null,
            'bon_version': simulation['bon_commande_cree'] == true
                ? '2026-01-01T10:00:00Z'
                : null,
            'bon_payee':
                simulation['bon_payee_test'] ??
                simulation['verrouillee'] == true,
            'bon_verrouillage_anticipe': false,
            'stocks_recus': simulation['stocks_recus_test'] ?? {},
          };
        } else if (request.url.path ==
            '/rest/v1/rpc/definir_groupe_simulation_versionne') {
          modificationsGroupe.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          reponse = {
            'version': 'version-2',
            'bon_version': '2026-01-01T11:00:00Z',
          };
        } else if (request.url.path ==
            '/rest/v1/rpc/modifier_formulaire_simulation') {
          modificationsFormulaire.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          reponse = null;
        } else if (request.url.path ==
            '/rest/v1/rpc/modifier_photos_lignes_simulation') {
          modificationsPhotosSimulation.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          reponse = null;
        } else if (request.url.path == '/rest/v1/rpc/get_photos_article') {
          reponse = [
            {'chemin': 'articles/galerie/photo-2.jpg', 'principale': false},
          ];
        } else if (request.url.path ==
            '/rest/v1/rpc/prolonger_simulation_objectif') {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          prolongations.add(params);
          simulations = [
            {
              ...simulations.single,
              'fin': params['p_fin'],
              'statut_calcul': 'EN_COURS',
            },
          ];
          reponse = {};
        } else if (request.url.path ==
            '/rest/v1/rpc/fournisseurs_articles_simulation_devise') {
          if (attenteFournisseurs != null) await attenteFournisseurs!.future;
          reponse = [
            {
              'code': '001',
              'fournisseur_id': '1',
              'fournisseur_nom': 'Alpha',
              'localisation': fournisseurEtranger ? 'ETRANGER' : 'CAMEROUN',
            },
            {'code': '002', 'fournisseur_id': null, 'fournisseur_nom': null},
            ...autresAssociations,
          ];
        } else if (request.url.path ==
            '/rest/v1/rpc/remplacer_lignes_simulation_objectif') {
          modificationsLignes.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          reponse = null;
        } else if (request.url.path == '/rest/v1/rpc/get_taux_change_usd') {
          reponse = 600;
        } else if (request.url.path ==
            '/rest/v1/rpc/get_articles_localisation') {
          if (erreurCatalogue) {
            return http.Response(
              'Catalogue indisponible',
              500,
              request: request,
            );
          }
          reponse = [
            for (final p in catalogueServeur ?? Donnees.produits)
              {
                'code': p.code,
                'nom': p.nom,
                'prix_vente': p.prixVente,
                'prix_achat': p.prixAchat,
                'prix_achat_usd': p.prixAchatUsd,
                'quantite': p.stock,
                'categorie': p.categorie,
                'image_url': p.imageUrl,
                'fournisseur_localisation': p.localisationFournisseur,
                'fournisseur_nom': p.fournisseur,
              },
          ];
        } else if (request.url.path == '/rest/v1/simulations_objectif_lignes') {
          if (attenteLignes != null) await attenteLignes!.future;
          final premiere =
              request.url.queryParameters['simulation_id'] == 'eq.1';
          reponse =
              lignesSimulationServeur ??
              [
                {
                  'code': premiere ? '001' : '002',
                  'produit': premiere ? 'Premier' : 'Deuxième',
                  'prix_achat': 40,
                  'prix_vente': 100,
                  'stock': 1,
                  'part_cible': 1000,
                  'quantite': 10,
                  'par_semaine': 2,
                  'a_commander': 9,
                  'fournisseur_id_snapshot': premiere ? '1' : null,
                  'fournisseur_nom_snapshot': premiere ? 'Alpha' : null,
                },
              ];
        } else {
          return http.Response('Unexpected request', 500, request: request);
        }
        return http.Response(
          jsonEncode(reponse),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    partage.params = null;
    simulations = [];
    prolongations.clear();
    modificationsLignes.clear();
    modificationsFormulaire.clear();
    modificationsPhotosSimulation.clear();
    modificationsGroupe.clear();
    creationsSimulation.clear();
    routesCreationSimulation.clear();
    idCreePourPartage = null;
    attenteLignes = null;
    attenteFournisseurs = null;
    fournisseurEtranger = false;
    autresAssociations = [];
    catalogueServeur = null;
    lignesSimulationServeur = null;
    bonsSimulation = [
      {
        'id': 'bon-1',
        'reference': 'BON-1',
        'fournisseur_id': '1',
        'statut': 'EN_ATTENTE',
        'devise': 'FCFA',
        'simulation_id': '1',
        'updated_at': '2026-01-01T10:00:00Z',
      },
    ];
    lignesBonSimulation = [];
    lignesSousBons.clear();
    modificationsBonSimulation.clear();
    modificationsPhotosBon.clear();
    erreurCatalogue = false;
  });
  tearDownAll(() => SharePlatform.instance = anciennePlateforme);

  test(
    'création de simulation transmet le groupe dans la même requête',
    () async {
      final id = await Supa.enregistrerSimulationObjectif(
        objectifId: null,
        groupeId: 'groupe-a',
        frequence: 'QUOTIDIENNE',
        suivre: true,
        montant: 100,
        debut: DateTime(2026, 12, 20),
        fin: DateTime(2026, 12, 25),
        coutAchatTotal: 40,
        revenuPrevuTotal: 100,
        quantiteTotale: 1,
        lignes: [
          {'code': '001'},
        ],
        criteres: {'frequence': 'QUOTIDIENNE'},
      );

      expect(id, 'simulation-creee');
      expect(creationsSimulation, hasLength(1));
      expect(creationsSimulation.single['p_groupe_id'], 'groupe-a');
      expect(creationsSimulation.single['p_criteres'], {
        'frequence': 'QUOTIDIENNE',
      });
      expect(creationsSimulation.single['p_frequence'], 'QUOTIDIENNE');
      expect(creationsSimulation.single['p_suivre'], true);
    },
  );

  testWidgets(
    'choisit une photo de galerie pour une ligne sans modifier le catalogue',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      simulations = [
        {
          'id': '1',
          'montant_cible': 100,
          'debut': '2026-01-01',
          'fin': '2026-12-31',
          'statut_calcul': 'EN_COURS',
          'bon_commande_cree': true,
          'created_at': '2026-01-01T00:00:00Z',
        },
      ];
      lignesSimulationServeur = [
        {
          'code': '001',
          'produit': 'Premier',
          'image_url': 'articles/galerie/photo-1.jpg',
          'prix_achat': 40,
          'prix_vente': 100,
          'stock': 1,
          'part_cible': 100,
          'quantite': 1,
          'par_semaine': 0.02,
          'a_commander': 0,
          'fournisseur_id_snapshot': '1',
          'fournisseur_nom_snapshot': 'Alpha',
        },
      ];
      bonsSimulation = [
        {
          'id': 'bon-1',
          'reference': 'BON-1',
          'fournisseur_id': '1',
          'statut': 'EN_ATTENTE',
          'devise': 'FCFA',
          'simulation_id': '1',
          'updated_at': '2026-01-01T10:00:00Z',
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: SimulationObjectifPage(simulationInitialeId: '1'),
        ),
      );

      await tester.pumpAndSettle();

      final image = find.byWidgetPredicate(
        (widget) =>
            widget is ArticleImage &&
            widget.code == '001' &&
            widget.taille == 42,
      );
      await tester.scrollUntilVisible(
        image,
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(image);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Touchez la photo pour la choisir'),
        findsOneWidget,
      );
      await tester.tapAt(tester.getCenter(find.byType(PageView)));
      await tester.pumpAndSettle();

      final updatedImage = tester.widget<ArticleImage>(image);
      expect(updatedImage.chemin, 'articles/galerie/photo-2.jpg');
      expect(modificationsPhotosSimulation, isEmpty);
      await tester.ensureVisible(find.text('ENREGISTRER LES MODIFICATIONS'));
      await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
      await tester.pumpAndSettle();

      expect(modificationsFormulaire, isEmpty);
      expect(modificationsPhotosSimulation, hasLength(1));
      expect(modificationsPhotosSimulation.single, {
        'p_simulation_id': '1',
        'p_photos': [
          {'code': '001', 'photo_url': 'articles/galerie/photo-2.jpg'},
        ],
      });
    },
  );

  testWidgets('enregistre les modifications du rapport avant partage', (
    tester,
  ) async {
    const id = 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800';
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    simulations = [
      {
        'id': id,
        'montant_cible': 100,
        'debut': '2026-01-01',
        'fin': '2026-12-31',
        'statut_calcul': 'EN_COURS',
        'bon_commande_cree': true,
        'created_at': '2026-01-01T00:00:00Z',
      },
    ];
    lignesSimulationServeur = [
      {
        'code': '001',
        'produit': 'Premier',
        'image_url': 'articles/galerie/photo-1.jpg',
        'prix_achat': 40,
        'prix_vente': 100,
        'stock': 1,
        'part_cible': 100,
        'quantite': 1,
        'par_semaine': 0.02,
        'a_commander': 0,
        'fournisseur_id_snapshot': '1',
        'fournisseur_nom_snapshot': 'Alpha',
      },
    ];
    bonsSimulation = [
      {
        'id': 'bon-1',
        'reference': 'BON-1',
        'fournisseur_id': '1',
        'statut': 'EN_ATTENTE',
        'devise': 'FCFA',
        'simulation_id': id,
        'updated_at': '2026-01-01T10:00:00Z',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(home: SimulationObjectifPage(simulationInitialeId: id)),
    );
    await tester.pumpAndSettle();
    final image = find.byWidgetPredicate(
      (widget) =>
          widget is ArticleImage && widget.code == '001' && widget.taille == 42,
    );
    await tester.scrollUntilVisible(
      image,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(image);
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byType(PageView)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Partager la simulation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager la simulation'));
    await tester.pumpAndSettle();
    expect(modificationsPhotosSimulation.single['p_simulation_id'], id);
    expect(partage.params?.text, endsWith('/simulation/$id'));
  });

  testWidgets('crée une simulation une seule fois avant de la partager', (
    tester,
  ) async {
    const id = 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800';
    idCreePourPartage = id;
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('001', 'Premier', 100, 1, 'Divers', 40)];
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        home: SimulationObjectifPage(groupeProprietaireInitialId: 'groupe-a'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Partager la simulation'));
    await tester.tap(find.byTooltip('Partager la simulation'));
    await tester.pumpAndSettle();
    expect(creationsSimulation, hasLength(1));
    expect(creationsSimulation.single['p_groupe_id'], 'groupe-a');
    expect(partage.params?.text, endsWith('/simulation/$id'));
    await tester.ensureVisible(find.byTooltip('Partager la simulation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Partager la simulation'));
    await tester.pumpAndSettle();
    expect(creationsSimulation, hasLength(1));
    partage.params = null;
    final montant = find.widgetWithText(TextField, 'Montant visé (FCFA)');
    await tester.scrollUntilVisible(
      montant,
      -300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.enterText(montant, '1200');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Partager la simulation'), findsNothing);
    expect(partage.params, isNull);
  });

  testWidgets('admin choisit le groupe de la simulation', (tester) async {
    const id = 'e2a2701c-5ef7-4cae-937e-291421fe0eaa';
    idCreePourPartage = id;
    final anciensProduits = Donnees.produits;
    addTearDown(() => Donnees.produits = anciensProduits);
    Donnees.produits = [Produit('001', 'Premier', 100, 1, 'Divers', 40)];
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(home: SimulationObjectifPage(administrateur: true)),
    );
    await tester.pumpAndSettle();
    final groupe = find.widgetWithText(
      DropdownButtonFormField<String?>,
      'Groupe de la simulation',
    );
    expect(groupe, findsOneWidget);
    await tester.ensureVisible(groupe);
    await tester.tap(groupe);
    await tester.pumpAndSettle();
    await tester.tap(find.text('A').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Partager la simulation'));
    await tester.tap(find.byTooltip('Partager la simulation'));
    await tester.pumpAndSettle();
    expect(creationsSimulation, hasLength(1));
    expect(
      routesCreationSimulation.single,
      '/rest/v1/rpc/enregistrer_simulation_administrateur',
    );
    expect(creationsSimulation.single['p_groupe_id'], 'groupe-a');
  });

  testWidgets('photo lines: simulation reloads edited supplier quantities', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [
      Produit(
        '001',
        'Premier',
        100,
        1,
        'Divers',
        40,
        imageUrl: 'https://example.invalid/a.jpg',
      ),
    ];
    simulations = [
      {
        'id': '1',
        'montant_cible': 1000,
        'debut': '2026-01-01',
        'fin': '2026-12-31',
        'statut_calcul': 'EN_COURS',
        'bon_commande_cree': true,
        'created_at': '2026-01-01T00:00:00Z',
      },
    ];
    lignesSimulationServeur = [
      {
        'code': '001',
        'produit': 'Premier',
        'image_url': 'https://example.invalid/simulation.jpg',
        'prix_achat': 40,
        'prix_vente': 100,
        'stock': 1,
        'part_cible': 1000,
        'quantite': 10,
        'par_semaine': 2,
        'a_commander': 9,
        'fournisseur_id_snapshot': '1',
        'fournisseur_nom_snapshot': 'Alpha',
      },
    ];
    bonsSimulation = [
      {
        'id': 'bon-1',
        'reference': 'BON-1',
        'fournisseur_id': '1',
        'statut': 'EN_ATTENTE',
        'devise': 'FCFA',
        'simulation_id': '1',
        'updated_at': '2026-01-01T10:00:00Z',
      },
      {
        'id': 'sous-1',
        'bon_principal_id': 'bon-1',
        'reference': 'BON-SOUS',
        'fournisseur_id': '1',
        'statut': 'EN_ATTENTE',
        'devise': 'FCFA',
        'simulation_id': '1',
        'updated_at': '2026-01-01T10:00:00Z',
      },
    ];
    lignesBonSimulation = [
      {
        'id': 'ligne-a',
        'code': '001',
        'produit': 'Premier',
        'qte_commandee': 2,
        'qte_recue': 1,
        'prix_devise': 40,
      },
      {
        'id': 'ligne-b',
        'code': '001',
        'produit': 'Premier',
        'qte_commandee': 3,
        'qte_recue': 0,
        'prix_devise': 40,
        'photo_commande_url': 'https://example.invalid/b.jpg',
      },
    ];
    lignesSousBons['sous-1'] = [
      {
        'id': 'ligne-sous',
        'code': '001',
        'produit': 'Premier',
        'qte_commandee': 2,
        'qte_recue': 0,
        'prix_devise': 40,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: SimulationObjectifPage(simulationInitialeId: '1'),
      ),
    );
    await tester.pumpAndSettle();
    final modifier = find.text('MODIFIER LES QUANTITÉS PAR PHOTO');
    await tester.scrollUntilVisible(
      modifier,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Commandé : 7 · Reçu : 1'), findsOneWidget);
    expect(find.textContaining('Commandé : 3 · Reçu : 0'), findsNothing);
    final articleRegroupe = find.ancestor(
      of: find.text('Commandé : 7 · Reçu : 1'),
      matching: find.byType(ListTile),
    );
    expect(
      tester
          .widget<ArticleImage>(
            find.descendant(
              of: articleRegroupe,
              matching: find.byType(ArticleImage),
            ),
          )
          .chemin,
      'https://example.invalid/simulation.jpg',
    );
    await tester.ensureVisible(modifier);
    await tester.pumpAndSettle();
    await tester.tap(modifier);
    await tester.pumpAndSettle();
    expect(find.text('SOUS-BONS ASSOCIÉS'), findsOneWidget);
    expect(find.text('BON-SOUS'), findsWidgets);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée').first,
      '0',
    );
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(modificationsBonSimulation, isEmpty);
    expect(find.textContaining('Quantité incompatible'), findsWidgets);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée').first,
      '4',
    );
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(modificationsBonSimulation, hasLength(1));
    expect(modificationsBonSimulation.single['p_lignes'], [
      {'id': 'ligne-a', 'code': '001', 'quantite': 4, 'prix_devise': '40'},
      {
        'id': 'ligne-b',
        'code': '001',
        'quantite': 3,
        'prix_devise': '40',
        'photo_commande': 'https://example.invalid/b.jpg',
      },
    ]);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      modifier,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Commandé : 9 · Reçu : 1'), findsOneWidget);
    await tester.ensureVisible(modifier);
    await tester.pumpAndSettle();
    await tester.tap(modifier);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Modifier le sous-bon'));
    await tester.pumpAndSettle();
    expect(find.textContaining('SOUS BON DE COMMANDE'), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Quantité commandée').first,
      '1',
    );
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(modificationsBonSimulation.last['p_sous_bon_id'], 'sous-1');
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      modifier,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Commandé : 8 · Reçu : 1'), findsOneWidget);
  });

  testWidgets('choisit la photo d’une seule ligne de la famille', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    simulations = [
      {
        'id': '1',
        'montant_cible': 1000,
        'debut': '2026-01-01',
        'fin': '2026-12-31',
        'statut_calcul': 'EN_COURS',
        'bon_commande_cree': true,
        'created_at': '2026-01-01T00:00:00Z',
      },
    ];
    bonsSimulation.add({
      'id': 'sous-1',
      'bon_principal_id': 'bon-1',
      'reference': 'BON-SOUS',
      'statut': 'EN_ATTENTE',
      'updated_at': '2026-01-01T10:00:00Z',
    });
    lignesBonSimulation = [
      {
        'id': 'ligne-principale',
        'code': '001',
        'produit': 'Premier',
        'qte_commandee': 2,
        'qte_recue': 0,
        'photo_commande_url': 'articles/galerie/photo-1.jpg',
      },
    ];
    lignesSousBons['sous-1'] = [
      {
        'id': 'ligne-sous',
        'code': '001',
        'produit': 'Premier',
        'qte_commandee': 3,
        'qte_recue': 0,
        'photo_commande_url': 'articles/galerie/photo-1.jpg',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: SimulationObjectifPage(simulationInitialeId: '1'),
      ),
    );
    await tester.pumpAndSettle();
    final image = find.byWidgetPredicate(
      (widget) =>
          widget is ArticleImage && widget.code == '001' && widget.taille == 42,
    );
    await tester.scrollUntilVisible(
      image,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(image);
    await tester.pumpAndSettle();
    expect(find.text('Choisir la ligne à modifier'), findsOneWidget);
    expect(find.text('BON-1'), findsOneWidget);
    await tester.tap(find.text('BON-SOUS'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byType(PageView)));
    await tester.pumpAndSettle();
    expect(modificationsPhotosBon.single, {
      'p_bon_id': 'sous-1',
      'p_version': '2026-01-01T10:00:00Z',
      'p_photos': [
        {'ligne_id': 'ligne-sous', 'photo_url': 'articles/galerie/photo-2.jpg'},
      ],
    });
    expect(
      tester.widget<ArticleImage>(image).chemin,
      'articles/galerie/photo-1.jpg',
    );
    await tester.tap(image);
    await tester.pumpAndSettle();
    final photos = tester
        .widgetList<ArticleImage>(find.byType(ArticleImage))
        .map((image) => image.chemin);
    expect(photos, contains('articles/galerie/photo-1.jpg'));
    expect(photos, contains('articles/galerie/photo-2.jpg'));
    await tester.tap(find.text('BON-1'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.byType(PageView)));
    await tester.pumpAndSettle();
    expect(modificationsPhotosBon.last['p_bon_id'], 'bon-1');
    expect(
      tester.widget<ArticleImage>(image).chemin,
      'articles/galerie/photo-2.jpg',
    );
  });

  testWidgets('cartes de simulation : informations et rythme sur petit écran', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final maintenant = DateTime.now().toUtc().add(const Duration(hours: 1));
    final jour = DateTime(maintenant.year, maintenant.month, maintenant.day);
    String date(DateTime value) => value.toIso8601String().substring(0, 10);
    final cas = [
      (-1, 20, 'EN_COURS', 310500, const Color(0xFF10B981), 0.3105),
      (-15, 5, 'EN_COURS', 310500, Colors.amber.shade800, 0.3105),
      (-1, 20, 'EN_COURS', 0, Colors.amber.shade800, 0.0),
      (2, 20, 'A_VENIR', 0, const Color(0xFF10B981), 0.0),
      (-1, 20, 'EN_RETARD', 0, Colors.grey.shade600, 0.0),
      (-20, -1, 'ECHOUEE', 310500, Colors.red.shade700, 0.3105),
      (-20, -1, 'REUSSIE', 1200000, const Color(0xFF10B981), 1.0),
      (-20, -1, 'REUSSIE_EN_RETARD', 1200000, const Color(0xFF10B981), 1.0),
      (-20, -1, 'ANNULEE', 310500, Colors.grey.shade600, 0.3105),
      (-20, -1, 'INCONNU', 310500, Colors.grey.shade600, 0.3105),
    ];
    for (final (debut, fin, statut, realise, couleur, valeur) in cas) {
      simulations = [
        {
          'id': 'simulation',
          'numero': 9,
          'groupe_id': 'groupe-a',
          'montant_cible': 1000000,
          'debut': date(jour.add(Duration(days: debut))),
          'fin': date(jour.add(Duration(days: fin))),
          'ca_realise': realise,
          'statut_calcul': statut,
          'cout_achat_usd': 54.08,
          'cout_achat_fcfa': 0,
          'revenu_prevu_total': 3089924,
          'bon_commande_cree': false,
          'created_at': '2026-12-11T10:00:00Z',
        },
      ];
      await tester.pumpWidget(
        MaterialApp(key: UniqueKey(), home: const SimulationObjectifPage()),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Simulation n° 9'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Simulation n° 9'), findsOneWidget);
      expect(find.text('SIMULATIONS ENREGISTRÉES (1)'), findsOneWidget);
      expect(find.text('· 11/12/2026'), findsOneWidget);
      expect(find.byTooltip('Modifier'), findsOneWidget);
      expect(find.textContaining('Progression :'), findsOneWidget);
      expect(
        find.text('À venir'),
        realise == 0 && statut != 'EN_RETARD' ? findsOneWidget : findsNothing,
      );
      if (statut == 'EN_RETARD') {
        expect(find.text('EN RETARD'), findsOneWidget);
        final label = tester.widget<Text>(find.text('EN RETARD'));
        expect(label.style?.color, Colors.red.shade700);
      }
      expect(find.textContaining('Groupe\nA'), findsOneWidget);
      expect(find.textContaining('Objectif\n1 000 000 FCFA'), findsOneWidget);
      expect(
        find.textContaining('Total coût d’achat\n54.08 USD'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Revenu prévu\n3 089 924 FCFA'),
        findsOneWidget,
      );
      expect(
        find.text(
          realise == 310500 ? '31 %' : (realise == 0 ? '0 %' : '120 %'),
        ),
        findsOneWidget,
      );
      expect(find.byTooltip('Voir le résultat'), findsOneWidget);
      expect(find.byTooltip('Supprimer'), findsOneWidget);
      final barre = tester.widget<LinearProgressIndicator>(
        find.byType(LinearProgressIndicator),
      );
      expect(barre.value, closeTo(valeur, 0.00001));
      expect(barre.color, couleur);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('affiche la devise étrangère même pour un coût nul', (
    tester,
  ) async {
    simulations = [
      {
        'id': 'simulation',
        'numero': 9,
        'montant_cible': 1000000,
        'debut': '2026-12-01',
        'fin': '2026-12-31',
        'ca_realise': 0,
        'statut_calcul': 'EN_COURS',
        'cout_achat_usd': 0,
        'cout_achat_fcfa': 0,
        'devises_achat': ['USD'],
        'revenu_prevu_total': 1000000,
        'bon_commande_cree': false,
        'created_at': '2026-12-11T10:00:00Z',
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Simulation n° 9'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('Total coût d’achat\n0.00 USD'), findsOneWidget);
  });

  testWidgets('simulation : grille et indicateurs sur grand écran', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1600, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    simulations = [
      {
        'id': 'simulation',
        'numero': 9,
        'groupe_id': 'groupe-a',
        'montant_cible': 1000000,
        'debut': '2026-01-01',
        'fin': '2026-12-31',
        'ca_realise': 310500,
        'statut_calcul': 'EN_COURS',
        'cout_achat_usd': 54.08,
        'cout_achat_fcfa': 0,
        'revenu_prevu_total': 3089924,
        'bon_commande_cree': false,
        'created_at': '2026-12-11T10:00:00Z',
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    Finder champ(String libelle) => find
        .ancestor(of: find.text(libelle), matching: find.byType(InputDecorator))
        .first;
    final montant = tester.getTopLeft(champ('Montant visé (FCFA)'));
    final debut = tester.getTopLeft(champ('Début de période'));
    final fin = tester.getTopLeft(champ('Fin de période'));
    expect(montant.dy, debut.dy);
    expect(debut.dy, fin.dy);
    expect(montant.dx, lessThan(debut.dx));
    expect(debut.dx, lessThan(fin.dx));
    expect(find.text('Tableau de bord / Simulations'), findsOneWidget);

    final indicateurs = [
      find.textContaining('Groupe\nA'),
      find.textContaining('Objectif\n1 000 000 FCFA'),
      find.textContaining('Atteint\n310 500 FCFA'),
      find.textContaining('Total coût d’achat\n54.08 USD'),
      find.textContaining('Revenu prévu\n3 089 924 FCFA'),
    ];
    final positions = indicateurs.map(tester.getTopLeft).toList();
    for (var index = 1; index < positions.length; index++) {
      expect(positions[index].dy, positions.first.dy);
      expect(positions[index].dx, greaterThan(positions[index - 1].dx));
    }
    expect(
      tester.getTopLeft(find.byType(LinearProgressIndicator)).dy,
      greaterThan(positions.first.dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('affiche la progression du calcul sans bloquer la page', (
    tester,
  ) async {
    Donnees.produits = [
      for (var index = 0; index < 80; index++)
        Produit('$index', 'Article $index', 100, 0, 'Divers', 40),
    ];
    Donnees.ventesJour = [];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
    attenteFournisseurs = Completer<void>();
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pump();
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      isNull,
    );
    attenteFournisseurs!.complete();
    await tester.pump();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text('Article 0'), findsOneWidget);
  });

  testWidgets('simulation sans commande : badge et verrouillage au démarrage', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignesSimulationServeur = [
      {
        'code': '001',
        'produit': 'Premier',
        'prix_achat': 40,
        'prix_vente': 100,
        'stock': 10,
        'part_cible': 1000,
        'quantite': 10,
        'par_semaine': 2,
        'a_commander': 0,
        'fournisseur_id_snapshot': '1',
        'fournisseur_nom_snapshot': 'Alpha',
      },
    ];
    for (final demarree in [false, true]) {
      simulations = [
        {
          'id': '1',
          'numero': 9,
          'montant_cible': 1000,
          'debut': '2026-01-01',
          'fin': '2026-12-31',
          'created_at': '2026-01-01T00:00:00Z',
          'sans_commande': true,
          'bon_commande_cree': false,
          'verrouillee': demarree,
          'statut_calcul': demarree ? 'EN_COURS' : 'A_VENIR',
          'ca_realise': 0,
        },
      ];
      await tester.pumpWidget(
        MaterialApp(key: UniqueKey(), home: const SimulationObjectifPage()),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Simulation n° 9'),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('À venir'), demarree ? findsNothing : findsOneWidget);
      final supprimer = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.delete_outline),
          matching: find.byType(IconButton),
        ),
      );
      expect(supprimer.onPressed == null, demarree);
      await tester.tap(find.byTooltip('Voir le résultat'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).enabled,
        !demarree,
      );
      await tester.ensureVisible(find.text('CRÉER LE BON FOURNISSEUR'));
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'CRÉER LE BON FOURNISSEUR'),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('le bon reste disponible avec des articles à commander', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    simulations = [
      {
        'id': '1',
        'numero': 9,
        'montant_cible': 1000,
        'debut': '2026-01-01',
        'fin': '2026-12-31',
        'created_at': '2026-01-01T00:00:00Z',
        'sans_commande': false,
        'bon_commande_cree': false,
        'verrouillee': false,
        'statut_calcul': 'EN_RETARD',
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Simulation n° 9'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byTooltip('Voir le résultat'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('CRÉER LE BON FOURNISSEUR'));
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'CRÉER LE BON FOURNISSEUR'),
          )
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('filtre les prix USD et refuse une quantité indisponible', (
    tester,
  ) async {
    fournisseurEtranger = true;
    autresAssociations = [
      for (final code in ['003', '004'])
        {
          'code': code,
          'fournisseur_id': '1',
          'fournisseur_nom': 'Alpha',
          'localisation': 'ETRANGER',
        },
    ];
    Donnees.produits = [
      Produit('001', 'Inclus', 100, 0, 'Divers', 750, prixAchatUsd: 1.25),
      Produit('003', 'Trop cher', 100, 0, 'Divers', 1200, prixAchatUsd: 2),
      Produit('004', 'Sans prix', 100, 0, 'Divers', 0),
    ];
    Donnees.ventesJour = [];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.tap(find.text('Tous les fournisseurs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha · USD').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filtres facultatifs'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Prix d’achat maximum'),
      '1,25',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre de références'),
      '2',
    );
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Seulement 1 références admissibles'),
      findsOneWidget,
    );
    await tester.ensureVisible(
      find.widgetWithText(TextField, 'Nombre de références'),
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre de références'),
      '1',
    );
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    expect(find.text('Inclus'), findsOneWidget);
    expect(find.text('Trop cher'), findsNothing);
    expect(find.text('Sans prix'), findsNothing);
    expect(Donnees.produits.map((p) => p.code), ['001', '003', '004']);
  });

  testWidgets('supprimer une référence redistribue la cible', (tester) async {
    Donnees.produits = [
      Produit('001', 'Premier', 100, 1, 'Divers', 40),
      Produit('002', 'Deuxième', 200, 1, 'Divers', 80),
    ];
    Donnees.ventesJour = [];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    final supprimer = find.byTooltip('Supprimer cet article').first;
    await tester.ensureVisible(supprimer);
    await tester.pumpAndSettle();
    await tester.tap(supprimer);
    await tester.pumpAndSettle();
    expect(find.text('Premier'), findsNothing);
    expect(find.text('Deuxième'), findsOneWidget);
    expect(find.text('1000'), findsWidgets);
    final dernier = find.byTooltip('Supprimer cet article');
    await tester.ensureVisible(dernier);
    await tester.pumpAndSettle();
    await tester.tap(dernier);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('doit conserver au moins un article'),
      findsOneWidget,
    );
  });

  testWidgets('les bornes FCFA sont inclusives', (tester) async {
    autresAssociations = [
      {
        'code': '003',
        'fournisseur_id': '1',
        'fournisseur_nom': 'Alpha',
        'localisation': 'CAMEROUN',
      },
    ];
    Donnees.produits = [
      Produit('001', 'Borne exacte', 100, 0, 'Divers', 40),
      Produit('003', 'Au-dessus', 100, 0, 'Divers', 41),
    ];
    Donnees.ventesJour = [];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.tap(find.text('Tous les fournisseurs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpha · FCFA').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Filtres facultatifs'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Prix d’achat minimum'),
      '40',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Prix d’achat maximum'),
      '40',
    );
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    expect(find.text('Borne exacte'), findsOneWidget);
    expect(find.text('Au-dessus'), findsNothing);
  });

  testWidgets('remplace sans doublon avec le même fournisseur', (tester) async {
    autresAssociations = [
      {
        'code': '003',
        'fournisseur_id': '1',
        'fournisseur_nom': 'Alpha',
        'localisation': 'CAMEROUN',
      },
    ];
    Donnees.produits = [
      Produit('001', 'Premier', 100, 1, 'Divers', 40, imageUrl: 'premier.jpg'),
      Produit(
        '003',
        'Troisième',
        200,
        1,
        'Divers',
        80,
        imageUrl: 'troisieme.jpg',
      ),
    ];
    Donnees.ventesJour = [];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.tap(find.byTooltip('Filtres facultatifs'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Nombre de références'),
      '1',
    );
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    final premierPresent = find.text('Premier').evaluate().isNotEmpty;
    final nouveauNom = premierPresent ? 'Troisième' : 'Premier';
    final ancienNom = premierPresent ? 'Premier' : 'Troisième';
    final rechercheRapport = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(rechercheRapport, 'inexistant');
    await tester.pumpAndSettle();
    expect(find.text(ancienNom), findsNothing);
    await tester.enterText(rechercheRapport, '');
    await tester.pumpAndSettle();
    expect(find.text(ancienNom), findsOneWidget);
    final remplacer = find.byTooltip('Remplacer cet article');
    await tester.ensureVisible(remplacer);
    await tester.pumpAndSettle();
    await tester.tap(remplacer);
    await tester.pumpAndSettle();
    final dialog = find.byType(AlertDialog);
    final articleRemplace = find.widgetWithText(ListTile, ancienNom);
    final articlePropose = find.widgetWithText(ListTile, nouveauNom);
    final photoAncienne = premierPresent ? 'premier.jpg' : 'troisieme.jpg';
    final photoNouvelle = premierPresent ? 'troisieme.jpg' : 'premier.jpg';
    expect(
      tester
          .widget<ArticleImage>(
            find.descendant(
              of: find.descendant(of: dialog, matching: articleRemplace),
              matching: find.byType(ArticleImage),
            ),
          )
          .chemin,
      photoAncienne,
    );
    expect(
      tester
          .widget<ArticleImage>(
            find.descendant(
              of: articlePropose,
              matching: find.byType(ArticleImage),
            ),
          )
          .chemin,
      photoNouvelle,
    );
    final rechercheChoix = find
        .widgetWithText(TextField, 'Rechercher un article ou un code-barres')
        .last;
    await tester.enterText(rechercheChoix, 'inexistant');
    await tester.pumpAndSettle();
    expect(find.text(nouveauNom), findsNothing);
    await tester.enterText(rechercheChoix, nouveauNom);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, nouveauNom));
    await tester.pumpAndSettle();
    expect(find.text(ancienNom), findsNothing);
    expect(find.text(nouveauNom), findsOneWidget);
    expect(
      tester
          .widgetList<ArticleImage>(find.byType(ArticleImage))
          .any((image) => image.chemin == photoNouvelle),
      isTrue,
    );
    expect(find.byTooltip('Remplacer cet article'), findsOneWidget);
  });

  testWidgets('un rapport enregistré respecte ses filtres au remplacement', (
    tester,
  ) async {
    simulations = [
      {
        'id': '1',
        'montant_cible': 1000,
        'debut': '2026-01-01',
        'fin': '2026-12-31',
        'statut_calcul': 'EN_COURS',
        'bon_commande_cree': false,
        'created_at': '2026-01-01T00:00:00Z',
        'criteres_selection': {
          'fournisseur_id': '1',
          'devise': 'FCFA',
          'prix_min': null,
          'prix_max': '50',
          'nombre': 1,
        },
      },
    ];
    autresAssociations = [
      for (final code in ['003', '004'])
        {
          'code': code,
          'fournisseur_id': '1',
          'fournisseur_nom': 'Alpha',
          'localisation': 'CAMEROUN',
        },
    ];
    Donnees.produits = [
      Produit('001', 'Premier', 100, 1, 'Divers', 40),
      Produit('003', 'Admissible', 100, 1, 'Divers', 50),
      Produit('004', 'Trop cher', 100, 1, 'Divers', 51),
    ];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(
      const MaterialApp(
        home: SimulationObjectifPage(simulationInitialeId: '1'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Remplacer cet article'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final remplacer = find.byTooltip('Remplacer cet article');
    await tester.ensureVisible(remplacer);
    await tester.pumpAndSettle();
    await tester.tap(remplacer);
    await tester.pumpAndSettle();
    expect(find.text('Admissible'), findsOneWidget);
    expect(find.text('Trop cher'), findsNothing);
    await tester.tap(find.text('Admissible'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    expect(modificationsLignes.single['p_simulation_id'], '1');
    final lignes = modificationsLignes.single['p_lignes'] as List;
    expect(lignes.single['code'], '003');
    expect(lignes.single['part_cible'], 1000);
  });

  testWidgets('restaure les critères et désactive les champs si verrouillé', (
    tester,
  ) async {
    for (final verrouillee in [false, true]) {
      simulations = [
        {
          'id': '1',
          'montant_cible': 1000,
          'debut': '2026-01-01',
          'fin': '2026-12-31',
          'statut_calcul': 'EN_COURS',
          'bon_commande_cree': true,
          'verrouillee': verrouillee,
          'created_at': '2026-01-01T00:00:00Z',
          'frequence_test': 'HEBDOMADAIRE',
          'suivre_test': false,
          'criteres_selection': {
            'fournisseur_id': '1',
            'devise': 'FCFA',
            'prix_min': '20',
            'prix_max': '50',
            'nombre': 3,
          },
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: SimulationObjectifPage(simulationInitialeId: '1'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Alpha · FCFA'), findsOneWidget);
      for (final entry in {
        'Prix d’achat minimum': '20',
        'Prix d’achat maximum': '50',
        'Nombre de références': '3',
      }.entries) {
        final field = tester.widget<TextField>(
          find.widgetWithText(TextField, entry.key),
        );
        expect(field.controller!.text, entry.value);
        expect(field.enabled, !verrouillee);
      }
      expect(find.text('Hebdomadaire'), findsOneWidget);
      final suivi = tester.widget<SwitchListTile>(
        find.widgetWithText(SwitchListTile, 'Suivre l’objectif et notifier'),
      );
      expect(suivi.value, false);
      expect(suivi.onChanged == null, verrouillee);
      expect(
        tester.widget<TextField>(find.byType(TextField).first).enabled,
        !verrouillee,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  testWidgets('recalcule le formulaire et sauvegarde le bon non payé', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    simulations = [
      {
        'id': '1',
        'montant_cible': 1000,
        'debut': '2026-01-01',
        'fin': '2026-12-31',
        'statut_calcul': 'EN_COURS',
        'bon_commande_cree': true,
        'verrouillee': false,
        'created_at': '2026-01-01T00:00:00Z',
        'criteres_selection': {
          'fournisseur_id': '1',
          'devise': 'FCFA',
          'prix_min': '20',
          'prix_max': '50',
          'nombre': 1,
        },
      },
    ];
    Donnees.produits = [Produit('001', 'Premier', 100, 1, 'Divers', 40)];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(
      const MaterialApp(
        home: SimulationObjectifPage(simulationInitialeId: '1'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1200');
    tester.testTextInput.hide();
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER LES MODIFICATIONS'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER LES MODIFICATIONS'));
    await tester.pumpAndSettle();
    final params = modificationsFormulaire.single;
    expect(params['p_simulation_id'], '1');
    expect(params['p_version'], 'version-1');
    expect(params['p_bon_version'], '2026-01-01T10:00:00Z');
    expect(params['p_bon_id'], 'bon-1');
    expect(params['p_montant_cible'], 1200);
    expect((params['p_criteres'] as Map)['prix_max'], '50');
    expect(((params['p_lignes'] as List).single as Map)['a_commander'], 11);
  });

  testWidgets('signale les anciens réglages absents', (tester) async {
    simulations = [
      {
        'id': '1',
        'montant_cible': 1000,
        'debut': '2026-01-01',
        'fin': '2026-12-31',
        'bon_commande_cree': false,
        'created_at': '2026-01-01T00:00:00Z',
        'frequence_test': null,
        'suivre_test': null,
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: SimulationObjectifPage(simulationInitialeId: '1'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Les anciens critères de sélection n’ont pas été enregistrés.'),
      findsOneWidget,
    );
    expect(
      find.text('Valeur non enregistrée : choisissez le suivi.'),
      findsWidgets,
    );
    expect(find.text('Non enregistrée'), findsOneWidget);
  });

  testWidgets('conserve le fournisseur enregistré absent du catalogue', (
    tester,
  ) async {
    simulations = [
      {
        'id': '1',
        'montant_cible': 1000,
        'debut': '2026-01-01',
        'fin': '2026-12-31',
        'bon_commande_cree': false,
        'created_at': '2026-01-01T00:00:00Z',
        'criteres_selection': {
          'fournisseur_id': 'absent',
          'fournisseur_nom': 'Ancien fournisseur',
          'devise': 'USD',
          'prix_min': '1.5',
        },
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: SimulationObjectifPage(simulationInitialeId: '1'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ancien fournisseur · USD'), findsOneWidget);
    final minimum = tester.widget<TextField>(
      find.widgetWithText(TextField, 'Prix d’achat minimum'),
    );
    expect(minimum.controller!.text, '1.5');
  });

  testWidgets('modifie le prix étranger en USD et recalcule le coût FCFA', (
    tester,
  ) async {
    fournisseurEtranger = true;
    Donnees.produits = [
      Produit('001', 'Import', 1000, 0, 'Divers', 750, prixAchatUsd: 1.25),
    ];
    Donnees.ventesJour = [];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    expect(find.text('1.25 USD'), findsNWidgets(3));
    final modifier = find.byTooltip(
      'Modifier les prix et la quantité à commander',
    );
    await tester.ensureVisible(modifier);
    await tester.pumpAndSettle();
    await tester.tap(modifier);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Prix d’achat'),
      '2',
    );
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(find.text('2.00 USD'), findsWidgets);
  });

  testWidgets('affiche les groupes, photos et exports sur petit écran', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Donnees.produits = [
      Produit(
        '001',
        'Premier',
        100,
        1,
        'Divers',
        40,
        imageUrl: 'https://example.invalid/premier.jpg',
      ),
      Produit('002', 'Deuxième', 200, 1, 'Divers', 80),
    ];
    Donnees.ventesJour = [];
    addTearDown(() => Donnees.produits = []);
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '1000');
    tester.testTextInput.hide();
    await tester.drag(find.byType(ListView).first, const Offset(0, -500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('LANCER LA SIMULATION'));
    await tester.pumpAndSettle();
    expect(find.text('Fournisseur : Alpha'), findsOneWidget);
    expect(
      find.text('Fournisseur : Fournisseur non renseigné'),
      findsOneWidget,
    );
    expect(find.byType(ArticleImage), findsNWidgets(2));
    for (final titre in [
      'Part cible (FCFA)',
      'Achat / unité (devise fournisseur)',
      'Vente / unité (FCFA)',
      'Coût total',
      'Revenu prévu (FCFA)',
    ]) {
      expect(find.text(titre), findsNWidgets(2));
    }
    final modifier = find
        .byTooltip('Modifier les prix et la quantité à commander')
        .first;
    await tester.ensureVisible(modifier);
    await tester.pumpAndSettle();
    await tester.tap(modifier);
    await tester.pumpAndSettle();
    final photo = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(ArticleImage),
    );
    expect(
      tester.widget<ArticleImage>(photo).chemin,
      'https://example.invalid/premier.jpg',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Prix d’achat'),
      '60',
    );
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text('60 FCFA'), findsOneWidget);
    await tester.ensureVisible(find.text('EXPORTER EXCEL'));
    await tester.pumpAndSettle();
    expect(find.text('EXPORTER PDF'), findsOneWidget);
    expect(find.text('EXPORTER EXCEL'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('affiche l’échec puis relance avec une nouvelle fin', (
    tester,
  ) async {
    final debut = DateTime.now().subtract(const Duration(days: 20));
    final fin = DateTime.now().subtract(const Duration(days: 5));
    String date(DateTime value) => value.toIso8601String().substring(0, 10);
    simulations = [
      {
        'id': 'simulation',
        'montant_cible': 1000,
        'debut': date(debut),
        'fin': date(fin),
        'fin_initiale': date(fin),
        'ca_realise': 500,
        'statut_calcul': 'ECHOUEE',
        'cout_achat_total': 100,
        'revenu_prevu_total': 1000,
        'bon_commande_cree': true,
        'created_at': DateTime.now().toIso8601String(),
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: SimulationObjectifPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Relancer la simulation'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Échouée'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Relancer la simulation'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Relancer la simulation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.textContaining('première échéance'), findsOneWidget);
    await tester.tap(find.text('RELANCER'));
    await tester.pumpAndSettle();
    expect(prolongations.single['p_simulation_id'], 'simulation');
    expect(find.textContaining('En cours'), findsOneWidget);
  });

  for (final etranger in [false, true]) {
    testWidgets('relance une simulation ouverte avec les prix actuels '
        '${etranger ? "USD" : "FCFA"}', (tester) async {
      fournisseurEtranger = etranger;
      simulations = [
        {
          'id': '1',
          'numero': 7,
          'montant_cible': 1000,
          'debut': '2026-01-01',
          'fin': '2026-12-31',
          'ca_realise': 0,
          'statut_calcul': 'EN_COURS',
          'cout_achat_fcfa': etranger ? 0 : 360,
          'cout_achat_usd': etranger ? 11.25 : 0,
          'revenu_prevu_total': 1000,
          'bon_commande_cree': false,
          'created_at': '2026-01-01T00:00:00Z',
          'criteres_selection': {
            'fournisseur_id': '1',
            'fournisseur_nom': 'Alpha',
            'devise': etranger ? 'USD' : 'FCFA',
            'nombre': 1,
          },
        },
      ];
      lignesSimulationServeur = [
        {
          'code': '001',
          'produit': 'Premier',
          'prix_achat': 40,
          'prix_vente': 100,
          'stock': 1,
          'part_cible': 1000,
          'quantite': 10,
          'par_semaine': 2,
          'a_commander': 9,
          'fournisseur_id_snapshot': '1',
          'fournisseur_nom_snapshot': 'Alpha',
          'devise_achat_snapshot': etranger ? 'USD' : 'FCFA',
          'prix_achat_usd_snapshot': etranger ? 1.25 : null,
        },
      ];
      Donnees.produits = [Produit('001', 'Premier', 100, 1, 'Divers', 40)];
      catalogueServeur = [
        Produit('001', 'Premier', 100, 2, 'Divers', 25, prixAchatUsd: 2.5),
        Produit('002', 'Autre', 100, 0, 'Divers', 999),
      ];
      addTearDown(() => Donnees.produits = []);
      await tester.pumpWidget(
        const MaterialApp(home: SimulationObjectifPage()),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byTooltip('Voir le résultat'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          'Total coût d’achat\n${etranger ? "11.25 USD" : "360 FCFA"}',
          findRichText: true,
        ),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byTooltip('Voir le résultat'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Voir le résultat'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('RAPPORT DE SIMULATION'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text(etranger ? '1.25 USD' : '40 FCFA'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('LANCER LA SIMULATION'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('LANCER LA SIMULATION'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('RAPPORT DE SIMULATION'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Premier'), findsOneWidget);
      expect(find.text('Autre'), findsNothing);
      expect(find.text(etranger ? '2.50 USD' : '25 FCFA'), findsOneWidget);
      expect(find.text(etranger ? '20.00 USD' : '200 FCFA'), findsNWidgets(2));
      erreurCatalogue = true;
      await tester.scrollUntilVisible(
        find.text('LANCER LA SIMULATION'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('LANCER LA SIMULATION'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Catalogue indisponible'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('RAPPORT DE SIMULATION'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text(etranger ? '20.00 USD' : '200 FCFA'), findsNWidgets(2));
      expect(find.text('Premier'), findsOneWidget);
      erreurCatalogue = false;
      catalogueServeur = [Produit('002', 'Autre', 100, 0, 'Divers', 999)];
      await tester.scrollUntilVisible(
        find.text('LANCER LA SIMULATION'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('LANCER LA SIMULATION'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('indisponible dans le catalogue'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('RAPPORT DE SIMULATION'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text(etranger ? '20.00 USD' : '200 FCFA'), findsNWidgets(2));
    });
  }

  testWidgets('verrouille la simulation seulement lorsque le bon est payé', (
    tester,
  ) async {
    for (final verrouillee in [false, true]) {
      simulations = [
        {
          'id': '1',
          'montant_cible': 1000,
          'debut': '2026-01-01',
          'fin': '2026-12-31',
          'ca_realise': 0,
          'statut_calcul': 'EN_COURS',
          'cout_achat_total': 400,
          'revenu_prevu_total': 1000,
          'bon_commande_cree': true,
          'verrouillee': verrouillee,
          'created_at': '2026-01-01T00:00:00Z',
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: SimulationObjectifPage(simulationInitialeId: '1'),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('RAPPORT DE SIMULATION'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Cette simulation est verrouillée car'),
        verrouillee ? findsOneWidget : findsNothing,
      );
      final modifier = tester.widget<IconButton>(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              widget.tooltip == 'Modifier les prix et la quantité à commander',
        ),
      );
      expect(modifier.onPressed == null, verrouillee);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

  testWidgets(
    'utilise le paiement actuel plutôt que le statut de liste périmé',
    (tester) async {
      simulations = [
        {
          'id': '1',
          'montant_cible': 1000,
          'debut': '2026-01-01',
          'fin': '2026-12-31',
          'bon_commande_cree': true,
          'verrouillee': false,
          'bon_payee_test': true,
          'created_at': '2026-01-01T00:00:00Z',
        },
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: SimulationObjectifPage(simulationInitialeId: '1'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField).first).enabled,
        false,
      );
    },
  );

  testWidgets('le revenu journalier utilise le revenu prévu du rapport', (
    tester,
  ) async {
    simulations = [
      {
        'id': '1',
        'montant_cible': 2000,
        'debut': '2026-01-01',
        'fin': '2026-01-07',
        'ca_realise': 0,
        'statut_calcul': 'EN_COURS',
        'cout_achat_total': 400,
        'revenu_prevu_total': 1000,
        'bon_commande_cree': true,
        'verrouillee': true,
        'created_at': '2026-01-01T00:00:00Z',
      },
    ];
    await tester.pumpWidget(
      const MaterialApp(
        home: SimulationObjectifPage(simulationInitialeId: '1'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('RAPPORT DE SIMULATION'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('143 FCFA'), findsOneWidget);
    expect(find.text('286 FCFA'), findsNothing);
  });

  testWidgets(
    'un seul résultat ouvert et fermeture avant ouverture du suivant',
    (tester) async {
      Finder boutonVoir() => find.byWidgetPredicate(
        (widget) =>
            widget is IconButton && widget.tooltip == 'Voir le résultat',
        skipOffstage: false,
      );
      simulations = [
        for (final id in ['1', '2'])
          {
            'id': id,
            'numero': int.parse(id),
            'montant_cible': 1000,
            'debut': '2026-01-01',
            'fin': '2026-12-31',
            'ca_realise': 0,
            'statut_calcul': 'EN_COURS',
            'cout_achat_total': 400,
            'revenu_prevu_total': 1000,
            'bon_commande_cree': false,
            'created_at': '2026-01-01T00:00:00Z',
          },
      ];
      attenteLignes = Completer<void>();
      await tester.pumpWidget(
        const MaterialApp(home: SimulationObjectifPage()),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Simulation n° 1'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Voir le résultat').first);
      await tester.pump();
      expect(boutonVoir(), findsNWidgets(2));
      expect(
        tester
            .widgetList<IconButton>(boutonVoir())
            .every((button) => button.onPressed == null),
        isTrue,
      );
      attenteLignes!.complete();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('RAPPORT DE SIMULATION'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Premier'), findsOneWidget);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Fermer le résultat'), findsOneWidget);
      expect(
        boutonVoir(),
        findsOneWidget,
        reason: tester
            .widgetList<IconButton>(find.byType(IconButton))
            .map((button) => '${button.tooltip}: ${button.onPressed != null}')
            .join(', '),
      );
      expect(tester.widget<IconButton>(boutonVoir()).onPressed, isNull);

      await tester.ensureVisible(
        find.byTooltip('Modifier les prix et la quantité à commander'),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.byTooltip('Modifier les prix et la quantité à commander'),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Prix d’achat'),
        '60',
      );
      await tester.tap(find.text('ENREGISTRER'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(BackButton));
      await tester.pumpAndSettle();
      expect(
        find.text('Les modifications non enregistrées seront perdues.'),
        findsOneWidget,
      );
      await tester.tap(find.text('ANNULER'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('RAPPORT DE SIMULATION'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Premier'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.tap(find.text('FERMER'));
      await tester.pumpAndSettle();
      expect(find.text('Premier'), findsNothing);
      expect(find.byTooltip('Voir le résultat'), findsNWidgets(2));
      await tester.ensureVisible(find.byTooltip('Voir le résultat').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Voir le résultat').last);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('RAPPORT DE SIMULATION'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.text('Deuxième'), findsOneWidget);
      await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
      await tester.pumpAndSettle();
      expect(tester.widget<IconButton>(boutonVoir()).onPressed, isNull);
      await tester.ensureVisible(find.byTooltip('Fermer le résultat'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Fermer le résultat'));
      await tester.pumpAndSettle();
      expect(find.text('Deuxième'), findsNothing);
      expect(boutonVoir(), findsNWidgets(2));
      expect(
        tester
            .widgetList<IconButton>(boutonVoir())
            .every((button) => button.onPressed != null),
        isTrue,
      );
    },
  );
}
