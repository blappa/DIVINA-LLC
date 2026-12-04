import 'dart:async';
import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/simulation_objectif.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> setItem({required String key, required String value}) async {}
  @override
  Future<void> removeItem({required String key}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var simulations = <Map<String, dynamic>>[];
  var fournisseurEtranger = false;
  var autresAssociations = <Map<String, dynamic>>[];
  final prolongations = <Map<String, dynamic>>[];
  final modificationsLignes = <Map<String, dynamic>>[];
  final modificationsFormulaire = <Map<String, dynamic>>[];
  Completer<void>? attenteLignes;
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        final Object? reponse;
        if (request.url.path ==
            '/rest/v1/rpc/get_simulations_objectif_statuts') {
          reponse = simulations;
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
            'bon_payee': simulation['verrouillee'] == true,
            'bon_verrouillage_anticipe': false,
            'stocks_recus': simulation['stocks_recus_test'] ?? {},
          };
        } else if (request.url.path ==
            '/rest/v1/rpc/modifier_formulaire_simulation') {
          modificationsFormulaire.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          reponse = null;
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
        } else if (request.url.path == '/rest/v1/simulations_objectif_lignes') {
          if (attenteLignes != null) await attenteLignes!.future;
          final premiere =
              request.url.queryParameters['simulation_id'] == 'eq.1';
          reponse = [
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
    simulations = [];
    prolongations.clear();
    modificationsLignes.clear();
    modificationsFormulaire.clear();
    attenteLignes = null;
    fournisseurEtranger = false;
    autresAssociations = [];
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
      Produit('001', 'Premier', 100, 1, 'Divers', 40),
      Produit('003', 'Troisième', 200, 1, 'Divers', 80),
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
    final remplacer = find.byTooltip('Remplacer cet article');
    await tester.ensureVisible(remplacer);
    await tester.pumpAndSettle();
    await tester.tap(remplacer);
    await tester.pumpAndSettle();
    await tester.tap(find.text(nouveauNom));
    await tester.pumpAndSettle();
    expect(find.text(ancienNom), findsNothing);
    expect(find.text(nouveauNom), findsOneWidget);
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
      findsOneWidget,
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
    await tester.ensureVisible(find.text('LANCER LA SIMULATION'));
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

  testWidgets('distingue un bon non payé d’une simulation verrouillée', (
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
        find.textContaining(
          verrouillee
              ? 'Cette simulation est verrouillée.'
              : 'Cette simulation est liée à un bon non payé.',
        ),
        findsOneWidget,
      );
      final modifier = tester.widget<IconButton>(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              widget.tooltip == 'Modifier les prix et la quantité à commander',
        ),
      );
      expect(modifier.onPressed, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    }
  });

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
      await tester.ensureVisible(find.byTooltip('Voir le résultat').first);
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
      await tester.ensureVisible(find.byTooltip('Fermer le résultat'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Fermer le résultat'));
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
      await tester.scrollUntilVisible(
        find.byTooltip('Fermer le résultat'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Fermer le résultat'));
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
