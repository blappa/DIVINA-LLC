import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows article photos in the selection catalogue', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [
      Produit(
        '123',
        'Article test',
        500,
        10,
        'Divers',
        200,
        imageUrl: 'https://example.com/article.jpg',
      ),
      Produit('456', 'Sans photo', 300, 3, 'Divers', 100),
    ];
    await tester.pumpWidget(
      const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
    );
    await tester.tap(find.text('ARTICLE'));
    await tester.pumpAndSettle();
    expect(find.text('Choisir un article'), findsOneWidget);
    final images = tester.widgetList<ArticleImage>(find.byType(ArticleImage));
    expect(images.map((image) => image.chemin), [
      'https://example.com/article.jpg',
      null,
    ]);
    await tester.tap(find.text('Article test').last);
    await tester.pumpAndSettle();
    expect(find.text('Quantité : 1'), findsOneWidget);
  });

  testWidgets('prefills the order from the cart and lets it be edited', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    final cart = {'123': 2};
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          quantitesInitiales: cart,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Article test'), findsOneWidget);
    expect(find.text('Quantité : 2'), findsOneWidget);
    expect(find.text('1000 FCFA'), findsWidgets);

    await tester.tap(find.byTooltip('Ajouter une unité'));
    await tester.pumpAndSettle();
    expect(find.text('Quantité : 3'), findsOneWidget);
    expect(find.text('1500 FCFA'), findsWidgets);
    expect(cart['123'], 2);

    await tester.tap(find.byTooltip('Supprimer l’article'));
    await tester.pumpAndSettle();
    expect(find.text('Ajoutez les articles de la commande.'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('SOUMETTRE POUR VALIDATION'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(NouvelleCommandeVentePage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    expect(find.text('SOUMETTRE POUR VALIDATION'), findsOneWidget);
  });

  testWidgets(
    'scans an article, reports unknown codes and preserves quantity',
    (tester) async {
      final oldProducts = Donnees.produits;
      addTearDown(() => Donnees.produits = oldProducts);
      Donnees.produits = [
        Produit('00123', 'Article test', 500, 10, 'Divers', 200),
      ];
      await tester.pumpWidget(
        const MaterialApp(home: NouvelleCommandeVentePage(role: 'VENDEUR')),
      );

      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SCANNER UN ARTICLE'));
      tester.state<NavigatorState>(find.byType(Navigator)).pop('inconnu');
      await tester.pumpAndSettle();
      expect(
        find.text('Article introuvable pour le code inconnu.'),
        findsOneWidget,
      );
      expect(find.text('Choisir un article'), findsOneWidget);

      await tester.tap(find.text('SCANNER UN ARTICLE'));
      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(find.text('Choisir un article'), findsOneWidget);

      await tester.tap(find.text('SCANNER UN ARTICLE'));
      tester.state<NavigatorState>(find.byType(Navigator)).pop(' 00123 ');
      await tester.pumpAndSettle();
      expect(find.text('Choisir un article'), findsNothing);
      expect(find.text('Quantité : 1'), findsOneWidget);
      expect(find.text('500 FCFA'), findsWidgets);

      await tester.tap(find.text('ARTICLE'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('SCANNER UN ARTICLE'));
      tester.state<NavigatorState>(find.byType(Navigator)).pop('00123');
      await tester.pumpAndSettle();
      expect(find.text('Quantité : 2'), findsOneWidget);
      expect(find.text('1000 FCFA'), findsWidgets);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reopens an owner draft for a manager without changing prices', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('123', 'Article test', 500, 10, 'Divers', 200)];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'GESTIONNAIRE',
          brouillon: {
            'id': 'draft-id',
            'version': 2,
            'role_creation': 'PROPRIETAIRE',
            'donnees': {
              'client': 'Client',
              'telephone': '010203',
              'adresse': 'Adresse',
              'frais_livraison': 50,
              'assignees': ['employee-id'],
              'lignes': [
                {'code': '123', 'quantite': 2, 'prix_unitaire': 600},
              ],
            },
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE BROUILLON'), findsOneWidget);
    expect(find.text('Prix : 600 FCFA'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('1200 FCFA'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('1200 FCFA'), findsWidgets);
    expect(find.text('Prix de vente'), findsNothing);
    expect(find.text('SOUMETTRE POUR VALIDATION'), findsNothing);
  });

  testWidgets('refuses to open a draft with an unavailable article', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [];
    await tester.pumpWidget(
      MaterialApp(
        home: NouvelleCommandeVentePage(
          role: 'VENDEUR',
          brouillon: {
            'id': 'draft-id',
            'version': 1,
            'role_creation': 'VENDEUR',
            'donnees': {
              'client': 'Client',
              'telephone': '',
              'adresse': 'Adresse',
              'frais_livraison': 0,
              'assignees': <String>[],
              'lignes': [
                {'code': 'INCONNU', 'quantite': 1},
              ],
            },
          },
        ),
      ),
    );
    expect(find.textContaining('L’article INCONNU'), findsOneWidget);
    expect(find.text('ENREGISTRER EN BROUILLON'), findsNothing);
  });
}
