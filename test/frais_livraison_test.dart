import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/vendeuse.dart';
import 'package:flutter/material.dart';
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final modifications = <Map<String, dynamic>>[];
  final validations = <Map<String, dynamic>>[];
  final decisionsPrix = <Map<String, dynamic>>[];
  final routesValidation = <String>[];
  final historique = <Map<String, dynamic>>[];
  final rejets = <Map<String, dynamic>>[];
  final annulations = <Map<String, dynamic>>[];
  final paiements = <Map<String, dynamic>>[];
  final paiementsAvantValidation = <Map<String, dynamic>>[];
  var paiementRefuse = false;
  var avecEmployeEtLigne = false;
  int? prixPropose;
  var avecAffectation = false;
  var remiseAjout = 20.0;
  var stockActuel = 3;
  var articleActif = true;
  String? statutLivraison;
  String? retraitConfirmeLe;

  setUpAll(() async {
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
        switch (request.url.path) {
          case '/rest/v1/rpc/get_demande_contact_commande_vente':
            result = {'en_attente': false, 'telephone_present': false};
          case '/rest/v1/commandes_vente_lignes':
            result = avecEmployeEtLigne
                ? [
                    {
                      'id': 'ligne',
                      'article_id': 'article',
                      'produit': 'Article',
                      'code': '123',
                      'quantite': 1,
                      'prix_unitaire': 500,
                      'prix_recu_client': prixPropose ?? 500,
                      if (prixPropose != null) 'prix_propose': prixPropose,
                    },
                  ]
                : [];
          case '/rest/v1/employes':
            result = avecEmployeEtLigne
                ? [
                    {
                      'id': 'employe',
                      'prenom': 'Test',
                      'nom': 'Vendeur',
                      'role': 'VENDEUR',
                      'actif': true,
                    },
                  ]
                : [];
          case '/rest/v1/commandes_vente_modifications':
            result = historique;
          case '/rest/v1/rpc/get_suivi_commandes_vente':
            result = avecAffectation
                ? [
                    {
                      'commande_id': 'commande',
                      'suivi': [
                        {'id': 'employe', 'nom': 'Test Vendeur'},
                      ],
                    },
                  ]
                : [];
          case '/rest/v1/rpc/commandes_avec_preuve_paiement':
            result = [];
          case '/rest/v1/rpc/get_livreurs_actifs':
            result = [];
          case '/rest/v1/rpc/obtenir_groupes_entites':
            result = [];
          case '/rest/v1/rpc/get_remises_articles':
            result = [
              {'code': '456', 'remise': remiseAjout},
            ];
          case '/rest/v1/rpc/get_statuts_articles_commande_vente':
            result = avecEmployeEtLigne
                ? [
                    {
                      'code': '123',
                      'quantite': stockActuel,
                      'actif': articleActif,
                      'supprime_definitivement': !articleActif,
                    },
                  ]
                : [];
          case '/rest/v1/rpc/get_livraison_commande_vente':
            result = statutLivraison == null
                ? null
                : {
                    'statut': statutLivraison,
                    'livreur_id': null,
                    'reactivation_count': 0,
                    'retrait_confirme_le': retraitConfirmeLe,
                  };
          case '/rest/v1/rpc/peut_livrer_directement':
            result = false;
          case '/rest/v1/rpc/modifier_frais_livraison_commande_vente':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            modifications.add(params);
            result = {
              'frais_livraison': params['p_frais'],
              'total': 500 + (params['p_frais'] as int),
            };
          case '/rest/v1/rpc/valider_commande_avec_paiement':
          case '/rest/v1/rpc/valider_commande_avec_retrait':
            routesValidation.add(request.url.path);
            validations.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = {};
          case '/rest/v1/rpc/decider_prix_ligne_vente':
            decisionsPrix.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = '2026-01-01T00:00:00Z';
          case '/rest/v1/rpc/rejeter_commande_vente_a_valider':
            rejets.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = null;
          case '/rest/v1/rpc/annuler_commande_avec_motif':
            annulations.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = {};
          case '/rest/v1/rpc/modifier_paiement_commande':
            paiements.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = null;
          case '/rest/v1/rpc/modifier_paiement_commande_a_valider':
            paiementsAvantValidation.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            if (paiementRefuse) {
              return http.Response(
                '{"message":"La commande a déjà été validée"}',
                400,
                request: request,
              );
            }
            result = null;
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
  });

  setUp(() {
    modifications.clear();
    validations.clear();
    decisionsPrix.clear();
    routesValidation.clear();
    historique.clear();
    rejets.clear();
    annulations.clear();
    paiements.clear();
    paiementsAvantValidation.clear();
    paiementRefuse = false;
    avecEmployeEtLigne = false;
    prixPropose = null;
    avecAffectation = false;
    remiseAjout = 20;
    stockActuel = 3;
    articleActif = true;
    statutLivraison = null;
    retraitConfirmeLe = null;
  });

  Widget page(
    String role,
    String statut, {
    String? paiement,
    bool sansPaiement = false,
  }) => MaterialApp(
    home: DetailCommandeVentePage(
      role: role,
      commande: {
        'id': 'commande',
        'reference': 'CV-TEST',
        'client': 'Client',
        'adresse_livraison': 'Adresse',
        'statut': statut,
        'paiement': sansPaiement
            ? null
            : paiement ?? (statut == 'A_VALIDER' ? 'MOMO' : null),
        'montant_marchandise': 500,
        'frais_livraison': 100,
        'total': 600,
      },
    ),
  );

  for (final role in ['VENDEUR', 'GESTIONNAIRE']) {
    testWidgets('$role voit le paiement renseigné en lecture seule', (
      tester,
    ) async {
      await tester.pumpWidget(page(role, 'EN_ATTENTE', paiement: 'MOMO'));
      await tester.pumpAndSettle();
      if (role == 'GESTIONNAIRE') {
        final champ = tester.widget<DropdownButtonFormField<String>>(
          find.byType(DropdownButtonFormField<String>),
        );
        expect(champ.onChanged, isNull);
        expect(find.text('Mobile Money'), findsOneWidget);
      } else {
        expect(find.text('Mode de paiement : Mobile Money'), findsOneWidget);
        expect(find.byType(DropdownButtonFormField<String>), findsNothing);
      }
      expect(find.text('Modifier le mode de paiement'), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(page(role, 'LIVREE', paiement: 'ESPECES'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          role == 'GESTIONNAIRE' ? 'Espèces' : 'Mode de paiement : Espèces',
        ),
        findsOneWidget,
      );
    });

    testWidgets('$role ne voit pas le paiement non renseigné', (tester) async {
      await tester.pumpWidget(page(role, 'EN_ATTENTE'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Mode de paiement :'), findsNothing);
      expect(find.byType(DropdownButtonFormField<String>), findsNothing);
    });
  }

  testWidgets('le gestionnaire enregistre le paiement avant validation', (
    tester,
  ) async {
    await tester.pumpWidget(page('GESTIONNAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    final liste = find.byType(DropdownButtonFormField<String>);
    await tester.ensureVisible(liste);
    await tester.pumpAndSettle();
    await tester.tap(liste);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Espèces').last);
    await tester.pumpAndSettle();
    expect(paiementsAvantValidation.single, {
      'p_commande_id': 'commande',
      'p_paiement': 'ESPECES',
    });
    expect(find.text('Mode de paiement enregistré.'), findsOneWidget);
  });

  testWidgets('une modification du paiement refusée conserve la valeur', (
    tester,
  ) async {
    paiementRefuse = true;
    await tester.pumpWidget(page('GESTIONNAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    final liste = find.byType(DropdownButtonFormField<String>);
    await tester.ensureVisible(liste);
    await tester.pumpAndSettle();
    await tester.tap(liste);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Espèces').last);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Impossible de modifier le paiement'),
      findsOneWidget,
    );
    expect(tester.state<FormFieldState<String>>(liste).value, 'MOMO');
  });

  testWidgets('le vendeur ne voit pas le paiement avant validation', (
    tester,
  ) async {
    await tester.pumpWidget(page('VENDEUR', 'A_VALIDER'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Mode de paiement'), findsNothing);
    expect(find.byType(DropdownButtonFormField<String>), findsNothing);
  });

  testWidgets(
    'la validation sans paiement demande uniquement le mode de paiement',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      avecEmployeEtLigne = true;
      avecAffectation = true;
      prixPropose = 450;
      await tester.pumpWidget(
        page('PROPRIETAIRE', 'A_VALIDER', sansPaiement: true),
      );
      await tester.pumpAndSettle();
      final champ = find.byKey(const ValueKey('prix-validation-ligne'));
      await tester.tap(find.byTooltip('Rejeter le prix saisi'));
      await tester.pumpAndSettle();
      await tester.enterText(champ, '475');
      await tester.pump();
      await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
      await tester.pumpAndSettle();
      expect(find.text('Sélectionnez un mode de paiement.'), findsOneWidget);
      expect(
        find.textContaining('Vérifiez le coût de livraison'),
        findsNothing,
      );
      expect(find.text('CONFIRMER LA VALIDATION'), findsNothing);
      expect(validations, isEmpty);
      await tester.tap(find.byTooltip('Valider le prix saisi'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Espèces').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
      await tester.pumpAndSettle();
      expect(find.text('Total après validation : 575 FCFA'), findsOneWidget);
      await tester.tap(find.text('CONFIRMER LA VALIDATION'));
      await tester.pumpAndSettle();
      expect(validations.single['p_paiement'], 'ESPECES');
      expect(validations.single['p_lignes'].single['prix_unitaire'], 475);
    },
  );

  testWidgets('le propriétaire corrige le prix sans écraser la proposition', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    avecEmployeEtLigne = true;
    avecAffectation = true;
    prixPropose = 450;
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    final champ = find.byKey(const ValueKey('prix-validation-ligne'));
    expect(tester.widget<TextFormField>(champ).controller!.text, '450');
    expect(find.text('550 FCFA'), findsOneWidget);
    await tester.tap(find.byTooltip('Rejeter le prix saisi'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextFormField>(champ).controller!.text, '500');
    await tester.enterText(champ, '475');
    await tester.pump();
    await tester.tap(find.byTooltip('Valider le prix saisi'));
    await tester.pumpAndSettle();
    expect(find.text('575 FCFA'), findsOneWidget);
    expect(find.text('Prix initial : 450 FCFA'), findsNothing);
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    expect(find.text('Total après validation : 575 FCFA'), findsOneWidget);
    await tester.tap(find.text('CONFIRMER LA VALIDATION'));
    await tester.pumpAndSettle();
    final ligne = validations.single['p_lignes'].single as Map;
    expect(ligne['prix_unitaire'], 475);
    expect(ligne.containsKey('prix_recu_client'), isFalse);
  });

  for (final taille in [const Size(390, 844), const Size(1000, 1800)]) {
    testWidgets('prix inchangé libre et sans validation à $taille', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(taille);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      avecEmployeEtLigne = true;
      await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
      await tester.pumpAndSettle();
      final champ = find.byKey(const ValueKey('prix-validation-ligne'));
      await tester.ensureVisible(champ);
      await tester.pumpAndSettle();

      void verifierInchange() {
        final widget = tester.widget<TextField>(
          find.descendant(of: champ, matching: find.byType(TextField)),
        );
        expect(widget.controller!.text, '500');
        expect(widget.readOnly, isFalse);
        expect(widget.decoration!.enabledBorder, isNull);
        expect(widget.decoration!.focusedBorder, isNull);
        expect(find.byTooltip('Valider le prix saisi'), findsNothing);
        expect(find.byTooltip('Rejeter le prix saisi'), findsNothing);
      }

      verifierInchange();
      for (final prix in ['450', '600']) {
        await tester.enterText(champ, prix);
        await tester.pump();
        expect(find.byTooltip('Valider le prix saisi'), findsOneWidget);
        expect(find.byTooltip('Rejeter le prix saisi'), findsOneWidget);
        expect(
          (tester
                      .widget<TextField>(
                        find.descendant(
                          of: champ,
                          matching: find.byType(TextField),
                        ),
                      )
                      .decoration!
                      .enabledBorder!
                  as OutlineInputBorder)
              .borderSide
              .color,
          rougeC,
        );
        await tester.enterText(champ, '500');
        await tester.pump();
        verifierInchange();
      }
    });
  }

  for (final prix in ['450', '600']) {
    testWidgets('le prix modifié à $prix exige une décision', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1000, 1800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      avecEmployeEtLigne = true;
      avecAffectation = true;
      await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('prix-validation-ligne')),
        prix,
      );
      await tester.ensureVisible(
        find.text('VALIDER ET ENVOYER POUR LIVRAISON'),
      );
      await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
      await tester.pumpAndSettle();
      expect(
        find.text('Validez (✓) ou rejetez (✕) le prix de Article.'),
        findsOneWidget,
      );
      expect(validations, isEmpty);
    });
  }

  for (final taille in [const Size(390, 844), const Size(1000, 1800)]) {
    testWidgets('couleur et actions du prix proposé à $taille', (tester) async {
      final anciensProduits = Donnees.produits;
      addTearDown(() => Donnees.produits = anciensProduits);
      await tester.binding.setSurfaceSize(taille);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Donnees.produits = [Produit('123', 'Article', 500, 10, 'Divers', 200)];
      avecEmployeEtLigne = true;
      prixPropose = 450;
      await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
      await tester.pumpAndSettle();
      final champ = find.byKey(const ValueKey('prix-validation-ligne'));
      await tester.ensureVisible(champ);
      await tester.pumpAndSettle();
      Color couleurBordure() =>
          (tester
                      .widget<TextField>(
                        find.descendant(
                          of: champ,
                          matching: find.byType(TextField),
                        ),
                      )
                      .decoration!
                      .enabledBorder!
                  as OutlineInputBorder)
              .borderSide
              .color;
      expect(couleurBordure(), rougeC);
      expect(find.text('Prix initial : 450 FCFA'), findsNothing);
      expect(find.text('Prix de vente : 450 FCFA'), findsNothing);
      expect(find.text('Sous-total : 450 FCFA'), findsNothing);
      await tester.tap(find.byTooltip('Rejeter le prix saisi'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextFormField>(champ).controller!.text, '500');
      expect(find.byTooltip('Valider le prix saisi'), findsNothing);
      for (final prix in ['600', '400']) {
        await tester.enterText(champ, prix);
        await tester.pump();
        expect(couleurBordure(), rougeC);
        expect(find.byTooltip('Valider le prix saisi'), findsOneWidget);
        expect(find.byTooltip('Rejeter le prix saisi'), findsOneWidget);
      }
      tester.testTextInput.hide();
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(find.byTooltip('Valider le prix saisi')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Valider le prix saisi'));
      await tester.pumpAndSettle();
      expect(couleurBordure(), vertC);
      await Scrollable.ensureVisible(
        tester.element(find.byTooltip('Rejeter le prix saisi')),
        alignment: 0.5,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Rejeter le prix saisi'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextFormField>(champ).controller!.text, '500');
    });
  }

  for (final role in ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE']) {
    testWidgets('$role voit le prix initial après validation', (tester) async {
      avecEmployeEtLigne = true;
      prixPropose = 450;
      await tester.pumpWidget(page(role, 'LIVREE'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Prix initial : 450 FCFA'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Prix unitaire'), findsOneWidget);
      expect(find.text('500 FCFA'), findsWidgets);
      expect(find.byKey(const ValueKey('prix-validation-ligne')), findsNothing);
    });
  }

  testWidgets('préserve le gestionnaire choisi lors de la validation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecEmployeEtLigne = true;
    avecAffectation = true;
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.widgetWithText(CheckboxListTile, 'Test Vendeur'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widget<CheckboxListTile>(
            find.widgetWithText(CheckboxListTile, 'Test Vendeur'),
          )
          .value,
      isTrue,
    );
  });

  testWidgets('applique et actualise la promotion des articles ajoutés', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciensProduits = Donnees.produits;
    Donnees.produits = [
      Produit('456', 'Article ajouté', 1000, 10, 'Divers', 200),
    ];
    addTearDown(() => Donnees.produits = anciensProduits);
    avecEmployeEtLigne = true;
    avecAffectation = true;
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    expect(find.text('AJOUTER UN ARTICLE'), findsNothing);
    await tester.ensureVisible(find.byTooltip('Scanner un article'));
    await tester.tap(find.byTooltip('Scanner un article'));
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(ScannerPage))).pop('456');
    await tester.pumpAndSettle();
    expect(find.text('Promotion : -20.0 % · 800 FCFA'), findsOneWidget);
    expect(find.text('1400 FCFA'), findsOneWidget);
    final prix = find.widgetWithText(TextFormField, 'Prix de vente').last;
    await tester.enterText(prix, '2000');
    await tester.pumpAndSettle();
    expect(find.text('Promotion : -20.0 % · 1600 FCFA'), findsOneWidget);
    expect(find.text('1400 FCFA'), findsOneWidget);

    remiseAjout = 25;
    await tester.ensureVisible(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    expect(validations, isEmpty);
    expect(find.text('Promotion : -25.0 % · 1500 FCFA'), findsOneWidget);
    expect(find.text('1350 FCFA'), findsOneWidget);
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    expect(find.text('Total après validation : 2100 FCFA'), findsOneWidget);
    await tester.tap(find.text('CONFIRMER LA VALIDATION'));
    await tester.pumpAndSettle();
    expect(validations.single['p_lignes'][1]['prix_unitaire'], 2000);
  });

  testWidgets('le menu conserve Modifier pour les commandes modifiables', (
    tester,
  ) async {
    avecEmployeEtLigne = true;
    for (final statut in ['A_VALIDER', 'EN_ATTENTE']) {
      await tester.pumpWidget(page('PROPRIETAIRE', statut));
      await tester.pumpAndSettle();
      expect(find.text('MODIFIER LE COÛT DE LIVRAISON'), findsNothing);
      await tester.tap(find.byType(PopupMenuButton<dynamic>));
      await tester.pumpAndSettle();
      expect(find.text('Modifier'), findsOneWidget);
      expect(find.text('Modifier le coût de livraison'), findsNothing);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    }
  });

  testWidgets('le propriétaire modifie les frais en cours de livraison', (
    tester,
  ) async {
    await tester.pumpWidget(page('PROPRIETAIRE', 'EN_LIVRAISON'));
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE COÛT DE LIVRAISON'), findsNothing);
    await tester.tap(find.byType(PopupMenuButton<dynamic>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Modifier le coût de livraison'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Frais de livraison (FCFA)'),
      '250',
    );
    await tester.tap(find.text('MODIFIER'));
    await tester.pumpAndSettle();
    expect(modifications, [
      {'p_commande_id': 'commande', 'p_frais': 250},
    ]);
    expect(find.text('250 FCFA'), findsOneWidget);
    expect(find.text('750 FCFA'), findsOneWidget);
  });

  testWidgets('la validation conserve le coût initial non modifié', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecEmployeEtLigne = true;
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.widgetWithText(CheckboxListTile, 'Test Vendeur'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(
      find.widgetWithText(CheckboxListTile, 'Test Vendeur'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Test Vendeur'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('VALIDER ET ENVOYER POUR LIVRAISON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    final retrait = find.widgetWithText(
      CheckboxListTile,
      'Associer un retrait à la livraison',
    );
    expect(tester.widget<CheckboxListTile>(retrait).value, isFalse);
    await tester.tap(find.text('CONFIRMER LA VALIDATION'));
    await tester.pumpAndSettle();
    expect(
      routesValidation.single,
      endsWith('/valider_commande_avec_paiement'),
    );
    expect(validations.single['p_frais_livraison'], 100);
    expect(validations.single['p_paiement'], 'MOMO');
    expect(validations.single['p_lignes'], [
      {
        'id': 'ligne',
        'code': '123',
        'quantite_initiale': 1,
        'quantite': 1,
        'prix_unitaire': 500,
      },
    ]);
  });

  testWidgets(
    'distingue la validation propriétaire de l’attente de livraison',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                StatutCommandeVente(statut: 'A_VALIDER'),
                StatutCommandeVente(statut: 'EN_ATTENTE'),
              ],
            ),
          ),
        ),
      );
      expect(find.text('À valider'), findsOneWidget);
      expect(find.text('En attente'), findsOneWidget);
    },
  );

  testWidgets('associe un retrait seulement si le propriétaire le choisit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecEmployeEtLigne = true;
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.widgetWithText(CheckboxListTile, 'Test Vendeur'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(
      find.widgetWithText(CheckboxListTile, 'Test Vendeur'),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Test Vendeur'));
    await tester.scrollUntilVisible(
      find.text('VALIDER ET ENVOYER POUR LIVRAISON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    final retrait = find.widgetWithText(
      CheckboxListTile,
      'Associer un retrait à la livraison',
    );
    expect(tester.widget<CheckboxListTile>(retrait).value, isFalse);
    await tester.tap(retrait);
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(validations, isEmpty);
    await tester.ensureVisible(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(retrait).value, isFalse);
    await tester.tap(retrait);
    await tester.tap(find.text('CONFIRMER LA VALIDATION'));
    await tester.pumpAndSettle();
    expect(routesValidation.single, endsWith('/valider_commande_avec_retrait'));
    expect(validations.single['p_paiement'], 'MOMO');
  });

  testWidgets('demande au propriétaire de revoir un stock devenu insuffisant', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    avecEmployeEtLigne = true;
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.widgetWithText(CheckboxListTile, 'Test Vendeur'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.widgetWithText(CheckboxListTile, 'Test Vendeur'));
    stockActuel = 0;
    await tester.scrollUntilVisible(
      find.text('VALIDER ET ENVOYER POUR LIVRAISON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    expect(validations, isEmpty);
    expect(find.text('Stock insuffisant'), findsOneWidget);
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER LA VALIDATION'));
    await tester.pumpAndSettle();
    expect(validations, hasLength(1));
  });

  testWidgets(
    'le gestionnaire consulte les articles avant et après validation',
    (tester) async {
      historique.add({
        'acteur_nom': 'Propriétaire',
        'created_at': '2026-12-01T10:00:00Z',
        'avant': {
          'frais_livraison': 100,
          'lignes': [
            {
              'code': 'A',
              'produit': 'Ancien',
              'quantite': 1,
              'prix_unitaire': 500,
              'prix_propose': 800,
              'prix_propose_net': 640,
            },
          ],
        },
        'apres': {
          'frais_livraison': 100,
          'lignes': [
            {
              'code': 'B',
              'produit': 'Nouveau',
              'quantite': 2,
              'prix_unitaire': 700,
            },
          ],
        },
      });
      historique.add({
        'acteur_nom': 'Propriétaire',
        'created_at': '2026-12-01T11:00:00Z',
        'action': 'REJET',
        'motif': 'Articles indisponibles',
        'avant': <String, dynamic>{},
        'apres': <String, dynamic>{},
      });
      await tester.pumpWidget(page('GESTIONNAIRE', 'EN_ATTENTE'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Historique des modifications'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Historique des modifications'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ancien (A)'), findsOneWidget);
      expect(find.textContaining('Nouveau (B)'), findsOneWidget);
      expect(
        find.text('Prix proposé : 800 FCFA · après remise : 640 FCFA'),
        findsOneWidget,
      );
      expect(find.textContaining('Propriétaire'), findsNWidgets(2));
      expect(find.text('Rejet : Articles indisponibles'), findsOneWidget);
    },
  );

  testWidgets('le rejet est dans le menu et impose un motif', (tester) async {
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    expect(find.text('REJETER LA COMMANDE'), findsNothing);
    await tester.tap(find.byType(PopupMenuButton<dynamic>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rejeter'));
    await tester.pumpAndSettle();
    final bouton = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'REJETER'),
    );
    expect(bouton.onPressed, isNull);
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Rupture de stock',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'REJETER'));
    await tester.pumpAndSettle();
    expect(rejets.single['p_motif_rejet'], 'Rupture de stock');
  });

  testWidgets('l’annulation dans le menu impose et transmet un motif', (
    tester,
  ) async {
    statutLivraison = 'EXPIREE';
    await tester.pumpWidget(page('GESTIONNAIRE', 'EN_ATTENTE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<dynamic>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annuler'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'ANNULER LA COMMANDE'),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextField),
      ),
      'Client absent',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'ANNULER LA COMMANDE'));
    await tester.pumpAndSettle();
    expect(annulations.single['p_motif'], 'Client absent');
  });

  testWidgets('l’annulation reste proposée avant livraison', (tester) async {
    statutLivraison = 'A_ACCEPTER';
    await tester.pumpWidget(page('GESTIONNAIRE', 'EN_ATTENTE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<dynamic>));
    await tester.pumpAndSettle();
    expect(find.text('Annuler'), findsOneWidget);
  });

  testWidgets('l’annulation est masquée après retrait des articles', (
    tester,
  ) async {
    statutLivraison = 'EN_COURS';
    retraitConfirmeLe = '2026-12-06T12:00:00Z';
    await tester.pumpWidget(page('GESTIONNAIRE', 'EN_ATTENTE'));
    await tester.pumpAndSettle();
    expect(find.byType(PopupMenuButton<dynamic>), findsNothing);
    expect(find.text('Annuler'), findsNothing);
  });

  testWidgets('l’annulation est proposée pour une commande à valider', (
    tester,
  ) async {
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<dynamic>));
    await tester.pumpAndSettle();
    expect(find.text('Annuler'), findsOneWidget);
    expect(find.text('Rejeter'), findsOneWidget);
  });

  testWidgets('le propriétaire enregistre le paiement d’une commande ouverte', (
    tester,
  ) async {
    statutLivraison = 'EN_COURS';
    retraitConfirmeLe = '2026-12-06T12:00:00Z';
    await tester.pumpWidget(page('PROPRIETAIRE', 'EN_LIVRAISON'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<dynamic>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Modifier le mode de paiement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mobile Money').last);
    await tester.pumpAndSettle();
    expect(paiements.single, {
      'p_commande_id': 'commande',
      'p_paiement': 'MOMO',
    });
    expect(find.text('Mode de paiement enregistré.'), findsOneWidget);
  });

  testWidgets(
    'le propriétaire ne voit pas modifier le paiement en attente avec Modifier',
    (tester) async {
      await tester.pumpWidget(page('PROPRIETAIRE', 'EN_ATTENTE'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(PopupMenuButton<dynamic>));
      await tester.pumpAndSettle();
      expect(find.text('Modifier'), findsOneWidget);
      expect(find.text('Modifier le mode de paiement'), findsNothing);
    },
  );

  testWidgets('le gestionnaire ne peut pas modifier le paiement', (
    tester,
  ) async {
    await tester.pumpWidget(page('GESTIONNAIRE', 'EN_ATTENTE'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(PopupMenuButton<dynamic>));
    await tester.pumpAndSettle();
    expect(find.text('Modifier le mode de paiement'), findsNothing);
  });

  testWidgets('la modification est masquée aux vendeurs et après clôture', (
    tester,
  ) async {
    await tester.pumpWidget(page('VENDEUR', 'EN_ATTENTE'));
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE COÛT DE LIVRAISON'), findsNothing);
    await tester.pumpWidget(page('PROPRIETAIRE', 'LIVREE'));
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE COÛT DE LIVRAISON'), findsNothing);
  });
}
