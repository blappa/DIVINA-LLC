import 'package:divina_shopping/suivi_ventes_jour.dart';
import 'package:divina_shopping/cadre_liste_vide.dart';
import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/ventes_jour.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final maintenant = DateTime(2026, 12, 1, 13);

  Map<String, dynamic> commande(
    String id,
    String statut, {
    String? livraisonStatut,
    DateTime? livree,
    String? paiement,
    DateTime? annulee,
  }) => {
    'id': id,
    'reference': 'CMD-$id',
    'client': 'Client $id',
    'statut': statut,
    'livraison_statut': livraisonStatut,
    'total': 2200,
    'frais_livraison': 200,
    'livree_le': livree?.toUtc().toIso8601String(),
    'paiement': paiement,
    'paiement_confirme': paiement != null,
    'annulee_le': annulee?.toUtc().toIso8601String(),
  };

  test('total excludes unconfirmed, cancelled and previous-day orders', () {
    final commandes = [
      commande('1', 'A_VALIDER'),
      commande('2', 'EN_LIVRAISON', livraisonStatut: 'LIVREE'),
      commande('3', 'LIVREE', livree: maintenant),
      commande('4', 'LIVREE', livree: maintenant, paiement: 'ESPECES'),
      commande(
        '5',
        'LIVREE',
        livree: maintenant.subtract(const Duration(days: 1)),
        paiement: 'ESPECES',
      ),
      commande(
        '6',
        'ANNULEE',
        livree: maintenant,
        paiement: 'ESPECES',
        annulee: maintenant,
      ),
      commande('7', 'RETOUR_DEMANDE', livree: maintenant, paiement: 'ESPECES'),
    ];
    expect(
      totalVentesConfirmeesDuJour(commandes.take(3).toList(), maintenant),
      0,
    );
    expect(totalVentesConfirmeesDuJour(commandes, maintenant), 4000);
    expect(commandesConfirmeesDuJour(commandes, maintenant).length, 2);
  });

  test('regroupe les commandes selon le jour du Cameroun', () {
    final maintenant = DateTime.utc(2026, 12, 10, 23, 15);
    final commandes = [
      commande(
        'ancien',
        'LIVREE',
        livree: DateTime.utc(2026, 12, 10, 22, 59),
        paiement: 'ESPECES',
      ),
      commande(
        'nouveau',
        'LIVREE',
        livree: DateTime.utc(2026, 12, 10, 23),
        paiement: 'ESPECES',
      ),
    ];
    expect(
      commandesConfirmeesDuJour(commandes, maintenant).single['id'],
      'nouveau',
    );
  });

  test('totalise les commandes en cours sans compter les annulations', () {
    final commandes = [
      commande('attente', 'EN_ATTENTE'),
      commande('confirmee', 'LIVREE', livree: maintenant, paiement: 'ESPECES'),
      commande('annulee', 'ANNULEE', annulee: maintenant),
      commande('retournee', 'RETOURNEE'),
    ];

    expect(totalCommandesEnCoursNonConfirmees(commandes, maintenant), 2200);
  });

  testWidgets('la date et la recherche restent fixes au défilement', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    DateTime? dateModifiee;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SuiviVentesJour(
            ventes: const [],
            commandes: [
              for (var index = 1; index <= 30; index++)
                commande('fixe-$index', 'EN_ATTENTE'),
            ],
            maintenant: maintenant,
            chargement: false,
            erreur: null,
            actualiser: () async {},
            dateSelectionnee: DateTime(2020, 1, 1),
            ouvrirCalendrier: () {},
            changerDate: (date) => dateModifiee = date,
          ),
        ),
      ),
    );

    final recherche = find.widgetWithText(
      TextField,
      'Rechercher une référence, un client ou un article',
    );
    final date = find.text('01/01/2020');
    final positionRecherche = tester.getTopLeft(recherche).dy;
    final positionDate = tester.getTopLeft(date).dy;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -700));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(recherche).dy, closeTo(positionRecherche, 1));
    expect(tester.getTopLeft(date).dy, closeTo(positionDate, 1));
    await tester.tap(find.byTooltip('Jour précédent'));
    expect(dateModifiee, DateTime(2019, 12, 31));
    expect(tester.takeException(), isNull);
  });

  testWidgets('shows each status and only counts confirmed deliveries', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final pending = commande('1', 'A_VALIDER');
    final delivered = commande('2', 'EN_LIVRAISON', livraisonStatut: 'LIVREE');
    Map<String, dynamic>? opened;
    Widget page(List<Map<String, dynamic>> commandes) => MaterialApp(
      home: Scaffold(
        body: SuiviVentesJour(
          ventes: const [
            {'produit': 'Ancienne vente', 'qte': 1, 'total': 10000},
          ],
          commandes: commandes,
          maintenant: maintenant,
          chargement: false,
          erreur: null,
          actualiser: () async {},
          ouvrirCommande: (value) => opened = value,
          afficherFrais: true,
        ),
      ),
    );

    await tester.pumpWidget(page([pending, delivered]));
    expect(find.text('0 FCFA'), findsWidgets);
    expect(find.text('À valider'), findsOneWidget);
    expect(find.text('En paiement'), findsOneWidget);
    await tester.tap(find.text('CMD-1'));
    expect(opened, same(pending));

    final confirmed = commande(
      '3',
      'LIVREE',
      livree: maintenant,
      paiement: 'ESPECES',
    );
    await tester.pumpWidget(page([pending, delivered, confirmed]));
    expect(find.text('2 000 FCFA'), findsOneWidget);
    expect(find.text('200 FCFA'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Livrée et confirmée'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Livrée et confirmée'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('displays errors instead of a zero total', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SuiviVentesJour(
            ventes: const [],
            commandes: const [],
            maintenant: maintenant,
            chargement: false,
            erreur: 'connexion indisponible',
            actualiser: () async {},
          ),
        ),
      ),
    );
    expect(find.textContaining('connexion indisponible'), findsOneWidget);
    expect(find.text('0 FCFA'), findsNothing);
    expect(find.text('RÉESSAYER'), findsOneWidget);
  });

  testWidgets('affiche les listes vides pour vendeur et livreur', (
    tester,
  ) async {
    for (final livreur in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SuiviVentesJour(
              ventes: const [],
              commandes: const [],
              maintenant: maintenant,
              chargement: false,
              erreur: null,
              actualiser: () async {},
              estLivreur: livreur,
            ),
          ),
        ),
      );
      final message = livreur ? 'Aucune livraison.' : 'Aucune commande.';
      expect(
        find.ancestor(
          of: find.text(message),
          matching: find.byType(CadreListeVide),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('driver sees only paid delivery fees, not order amounts', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final enPaiement = commande('1', 'EN_LIVRAISON', livraisonStatut: 'LIVREE');
    final payee = commande(
      '2',
      'LIVREE',
      livree: maintenant,
      paiement: 'ESPECES',
    );
    final ancienne = commande(
      '3',
      'LIVREE',
      livree: maintenant.subtract(const Duration(days: 1)),
      paiement: 'ESPECES',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SuiviVentesJour(
            ventes: const [
              {'produit': 'Autre vente', 'qte': 1, 'total': 9999},
            ],
            commandes: [enPaiement, payee, ancienne],
            maintenant: maintenant,
            chargement: false,
            erreur: null,
            actualiser: () async {},
            afficherFrais: true,
            estLivreur: true,
          ),
        ),
      ),
    );
    expect(find.text('Livraisons confirmées'), findsOneWidget);
    expect(find.text('200 FCFA'), findsOneWidget);
    expect(find.text('1 livraison(s) encaissée(s)'), findsOneWidget);
    expect(
      find.text(
        'Seules les livraisons confirmées et payées sont comptées dans le total.',
      ),
      findsOneWidget,
    );
    expect(find.text('Livraisons du jour et en cours'), findsOneWidget);
    expect(find.text('En paiement'), findsOneWidget);
    expect(find.text('Frais de livraison : 200 FCFA'), findsWidgets);
    expect(find.textContaining('Montant commande'), findsNothing);
    expect(find.text('Autre vente'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('article sales show role-appropriate inventory details', (
    tester,
  ) async {
    Donnees.produits = [Produit('123', 'Article', 200, 7, 'Test', 100)];
    addTearDown(() => Donnees.produits = []);
    final ventes = [
      {'produit': 'Article', 'article_code': '123', 'qte': 2, 'total': 400},
    ];

    Widget page(String role) => MaterialApp(
      home: Scaffold(
        body: SuiviVentesJour(
          ventes: ventes,
          commandes: const [],
          maintenant: maintenant,
          chargement: false,
          erreur: null,
          actualiser: () async {},
          role: role,
        ),
      ),
    );

    await tester.pumpWidget(page('PROPRIETAIRE'));
    expect(
      find.textContaining('Quantité : 2 · Stock : 7 · Achat'),
      findsOneWidget,
    );
    expect(find.textContaining('Vente : 200 FCFA'), findsOneWidget);

    await tester.pumpWidget(page('GESTIONNAIRE'));
    expect(
      find.textContaining('Quantité : 2 · Stock : 7 · Achat'),
      findsNothing,
    );
    expect(find.textContaining('Stock : 7 · Vente : 200 FCFA'), findsOneWidget);
  });

  testWidgets(
    'recherche les articles des ventes directes sans changer le total',
    (tester) async {
      final ventes = [
        {
          'produit': 'Robe bleue',
          'article_code': '001',
          'qte': 1,
          'total': 400,
        },
        {
          'produit': 'Robe rouge',
          'article_code': '002',
          'qte': 1,
          'total': 600,
        },
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SuiviVentesJour(
              ventes: ventes,
              commandes: const [],
              maintenant: maintenant,
              chargement: false,
              erreur: null,
              actualiser: () async {},
            ),
          ),
        ),
      );
      final recherche = find.widgetWithText(
        TextField,
        'Rechercher une référence, un client ou un article',
      );
      await tester.ensureVisible(recherche);
      await tester.enterText(recherche, '002 ROUGE');
      await tester.pumpAndSettle();
      expect(find.text('Robe rouge'), findsOneWidget);
      expect(find.text('Robe bleue'), findsNothing);
      expect(find.text('0 FCFA'), findsWidgets);
    },
  );

  testWidgets('driver page uses delivery terminology', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: VentesJourPage(role: 'LIVREUR')),
    );
    await tester.pump();
    expect(find.text('Livraisons du jour'), findsOneWidget);
    expect(find.text('Ventes du jour'), findsNothing);
  });
}
