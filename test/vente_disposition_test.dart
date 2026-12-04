import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/cadre_liste_vide.dart';
import 'package:divina_shopping/vendeuse.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const connectivity = MethodChannel(
    'dev.fluttercommunity.plus/connectivity_status',
  );

  testWidgets('le catalogue et la recherche vides affichent un cadre', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    Donnees.produits = [];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = oldProducts;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });
    await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(CadreListeVide),
        matching: find.text('Aucun article trouvé.'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.text('Recherche').last);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(CadreListeVide),
        matching: find.text('Aucun article trouvé.'),
      ),
      findsWidgets,
    );
  });

  for (final size in [const Size(1200, 800), const Size(320, 700)]) {
    testWidgets('cart checkout and product scrolling at ${size.width}px', (
      tester,
    ) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      final oldProducts = Donnees.produits;
      Donnees.produits = List.generate(
        15,
        (i) => Produit(
          '$i',
          'Article $i',
          500,
          10,
          'Divers',
          200,
          imageUrl: i < 2 ? 'https://example.invalid/$i.jpg' : null,
        ),
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        (_) async => null,
      );
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        Donnees.produits = oldProducts;
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          connectivity,
          null,
        );
      });

      await tester.pumpWidget(const MaterialApp(home: VendeusePage()));
      await tester.pump();
      ScaffoldMessenger.of(
        tester.element(find.byType(VendeusePage)),
      ).clearSnackBars();
      await tester.pumpAndSettle();

      final cartButton = find.byTooltip('Ouvrir le panier');
      await tester.tap(cartButton);
      await tester.pumpAndSettle();
      expect(find.text('Votre panier est vide.'), findsOneWidget);
      expect(
        tester
            .widget<ElevatedButton>(find.byType(ElevatedButton).last)
            .onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip('Fermer le panier'));
      await tester.pumpAndSettle();

      final articles = find.byKey(const ValueKey('liste-articles-vente'));
      expect(
        find.ancestor(of: articles, matching: find.byType(Scrollbar)),
        findsWidgets,
      );
      final titrePosition = tester.getTopLeft(
        find.text('Produits disponibles'),
      );
      final articleScroll = find.descendant(
        of: articles,
        matching: find.byType(Scrollable),
      );
      await tester.drag(articles, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(
        tester.state<ScrollableState>(articleScroll).position.pixels,
        greaterThan(0),
      );
      expect(
        tester.getTopLeft(find.text('Produits disponibles')),
        titrePosition,
      );
      await tester.drag(articles, const Offset(0, 1000));
      await tester.pumpAndSettle();

      for (final index in [0, 1]) {
        await tester.scrollUntilVisible(
          find.text('Article $index'),
          100,
          scrollable: articleScroll,
        );
        final product = find
            .ancestor(
              of: find.text('Article $index'),
              matching: find.byType(Container),
            )
            .first;
        final add = find.descendant(
          of: product,
          matching: find.text('Ajouter au panier'),
        );
        expect(
          tester
              .widget<ArticleImage>(
                find.descendant(
                  of: product,
                  matching: find.byType(ArticleImage),
                ),
              )
              .chemin,
          'https://example.invalid/$index.jpg',
        );
        await tester.ensureVisible(add);
        await tester.tap(add);
        await tester.pump();
        if (index == 0) {
          final dejaDansPanier = find.descendant(
            of: product,
            matching: find.text('Déjà dans le panier'),
          );
          expect(dejaDansPanier, findsOneWidget);
          await tester.tap(dejaDansPanier);
          await tester.pump();
          expect(
            find.text(
              'Article 0 est déjà dans le panier. '
              'Ouvrez le panier pour modifier la quantité.',
            ),
            findsOneWidget,
          );
          expect(
            find.descendant(of: cartButton, matching: find.text('1')),
            findsOneWidget,
          );
        }
      }
      expect(
        find.descendant(of: cartButton, matching: find.text('2')),
        findsOneWidget,
      );
      expect(find.text('Mon panier'), findsNothing);

      await tester.tap(cartButton);
      await tester.pumpAndSettle();
      expect(find.text('Mon panier'), findsOneWidget);
      expect(find.text('Code-barres : 0'), findsOneWidget);
      expect(find.text('Code-barres : 1'), findsOneWidget);
      expect(find.text('TOTAL : 1000 FCFA'), findsOneWidget);
      final cartImages = tester
          .widgetList<ArticleImage>(
            find.descendant(
              of: find.byKey(const ValueKey('panier-vente')),
              matching: find.byType(ArticleImage),
            ),
          )
          .map((image) => image.chemin);
      expect(cartImages, [
        'https://example.invalid/0.jpg',
        'https://example.invalid/1.jpg',
      ]);

      await tester.tap(find.byTooltip('Ajouter une unité').first);
      await tester.pump();
      expect(find.text('Article 0 x2'), findsOneWidget);
      expect(find.text('TOTAL : 1500 FCFA'), findsOneWidget);
      await tester.tap(find.byTooltip('Supprimer l’article').last);
      await tester.pump();
      expect(find.text('Code-barres : 1'), findsNothing);
      expect(find.text('TOTAL : 1000 FCFA'), findsOneWidget);

      await tester.tap(find.byTooltip('Fermer le panier'));
      await tester.pumpAndSettle();
      expect(find.text('Ajouter au panier'), findsWidgets);
      expect(
        find.descendant(of: cartButton, matching: find.text('2')),
        findsOneWidget,
      );
      await tester.tap(cartButton);
      await tester.pumpAndSettle();
      await tester.tap(find.text('VALIDER LA VENTE - 1000 FCFA'));
      await tester.pumpAndSettle();
      expect(find.text('Quantité : 2'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Article 0 x2'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('la recherche bloque le doublon et le scan incrémente', (
    tester,
  ) async {
    final oldProducts = Donnees.produits;
    Donnees.produits = [Produit('001', 'Article test', 500, 10, 'Divers', 200)];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(() {
      Donnees.produits = oldProducts;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      );
    });
    await tester.pumpWidget(
      MaterialApp(home: VendeusePage(ouvrirScanner: (_) async => '001')),
    );
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(
      tester.element(find.byType(VendeusePage)),
    ).clearSnackBars();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ajouter au panier'));
    await tester.pump();
    await tester.tap(find.text('Recherche').last);
    await tester.pumpAndSettle();
    expect(find.textContaining('Déjà dans le panier'), findsOneWidget);
    await tester.tap(find.text('Article test'));
    await tester.pump();
    expect(
      find.text(
        'Article test est déjà dans le panier. '
        'Ouvrez le panier pour modifier la quantité.',
      ),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Article test x1'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer le panier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SCANNER'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('SCANNER L ARTICLE'));
    await tester.pumpAndSettle();
    expect(
      find.text('Quantité de Article test augmentée dans le panier'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Article test x2'), findsOneWidget);
    await tester.tap(find.byTooltip('Fermer le panier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Recherche').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Scanner un code-barres'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ouvrir le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Article test x3'), findsOneWidget);
    await tester.tap(find.byTooltip('Supprimer l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Fermer le panier'));
    await tester.pumpAndSettle();
    expect(find.text('Ajouter au panier'), findsOneWidget);
    await tester.tap(find.text('Ajouter au panier'));
    await tester.pumpAndSettle();
    expect(find.text('Déjà dans le panier'), findsOneWidget);
  });
}
