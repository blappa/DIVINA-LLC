import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/articles_stock.dart';
import 'package:divina_shopping/cadre_liste_vide.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('counts registered articles and refreshes after creation', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [];
    await tester.pumpWidget(
      MaterialApp(
        home: ArticlesStockPage(
          role: 'PROPRIETAIRE',
          onCreateArticle: () async {
            Donnees.produits = [
              Produit('001', 'Article', 900, 12, 'Divers', 400),
              Produit('002', 'Autre', 500, 0, 'Divers', 200),
            ];
          },
        ),
      ),
    );
    expect(find.text('Articles enregistrés : 0'), findsOneWidget);
    expect(find.byType(CadreListeVide), findsOneWidget);
    expect(find.text('Aucun article en stock.'), findsOneWidget);
    await tester.tap(find.text('NOUVEL ARTICLE'));
    await tester.pumpAndSettle();
    expect(find.text('Articles enregistrés : 2'), findsOneWidget);
    expect(find.byType(CadreListeVide), findsNothing);
    expect(find.text('Autre'), findsOneWidget);
  });

  testWidgets('owner can edit a stock article and see updated prices', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    final article = Produit('001', 'Article', 900, 5, 'Divers', 400);
    Donnees.produits = [article];
    Produit? selected;

    await tester.pumpWidget(
      MaterialApp(
        home: ArticlesStockPage(
          role: 'PROPRIETAIRE',
          onEditArticle: (produit) async {
            selected = produit;
            Donnees.produits[0] = Produit(
              '001',
              'Article modifié',
              1200,
              5,
              'Divers',
              600,
              prixAchatUsd: 2.5,
              localisationFournisseur: 'ETRANGER',
            );
          },
        ),
      ),
    );
    expect(find.textContaining('Achat : 400 FCFA'), findsOneWidget);
    expect(find.textContaining('Vente : 900 FCFA'), findsOneWidget);
    await tester.tap(find.text('Article'));
    await tester.pumpAndSettle();
    expect(selected, same(article));
    expect(find.text('Article modifié'), findsOneWidget);
    expect(find.textContaining('Achat : 2.50 USD'), findsOneWidget);
    expect(find.textContaining('Vente : 1200 FCFA'), findsOneWidget);
  });

  testWidgets('manager cannot edit or see the purchase price', (tester) async {
    final oldProducts = Donnees.produits;
    addTearDown(() => Donnees.produits = oldProducts);
    Donnees.produits = [Produit('001', 'Article', 900, 5, 'Divers', 400)];
    var edited = false;
    await tester.pumpWidget(
      MaterialApp(
        home: ArticlesStockPage(
          role: 'GESTIONNAIRE',
          onEditArticle: (_) async => edited = true,
        ),
      ),
    );
    expect(find.text('900 FCFA'), findsOneWidget);
    expect(find.textContaining('Achat :'), findsNothing);
    expect(find.byTooltip('Modifier l’article'), findsNothing);
    expect(tester.widget<ListTile>(find.byType(ListTile)).onTap, isNull);
    expect(edited, isFalse);
  });
}
