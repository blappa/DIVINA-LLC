import 'package:divina_shopping/suivi_ventes_jour.dart';
import 'package:divina_shopping/cadre_liste_vide.dart';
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
    await tester.tap(find.text('CMD-1 · Client 1'));
    expect(opened, same(pending));

    final confirmed = commande(
      '3',
      'LIVREE',
      livree: maintenant,
      paiement: 'ESPECES',
    );
    await tester.pumpWidget(page([pending, delivered, confirmed]));
    expect(find.text('2000 FCFA'), findsOneWidget);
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
    expect(find.text('TOTAL DES LIVRAISONS AUJOURD’HUI'), findsOneWidget);
    expect(find.text('200 FCFA'), findsOneWidget);
    expect(find.text('1 livraison(s)'), findsOneWidget);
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

  testWidgets('driver page uses delivery terminology', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(home: VentesJourPage(role: 'LIVREUR')),
    );
    await tester.pump();
    expect(find.text('Livraisons du jour'), findsOneWidget);
    expect(find.text('Ventes du jour'), findsNothing);
  });
}
