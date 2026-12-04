import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:divina_shopping/dernieres_ventes_dashboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('affiche les photos identifiables et permet de défiler', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final produits = [
      Produit(
        '001',
        'Article 0',
        100,
        1,
        'Divers',
        20,
        imageUrl: 'https://example.test/0.jpg',
      ),
      Produit('002', 'Article 1', 100, 1, 'Divers', 20),
      Produit(
        '003',
        'Article 1',
        100,
        1,
        'Divers',
        20,
        imageUrl: 'https://example.test/ambigue.jpg',
      ),
      Produit('004', 'Article 3', 100, 1, 'Divers', 20),
      Produit(
        '005',
        'Article 3',
        100,
        1,
        'Divers',
        20,
        imageUrl: 'https://example.test/other.jpg',
      ),
    ];
    final ventes = List.generate(
      12,
      (i) => {
        'produit': 'Article $i',
        'total': 100,
        if (i == 0) 'article_code': '001',
        if (i == 1) 'article_code': '003',
        if (i == 2) 'image_produit_url': 'https://example.test/vente.jpg',
      },
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DernieresVentesDashboard(ventes: ventes, produits: produits),
          ),
        ),
      ),
    );
    expect(
      tester.widgetList<ArticleImage>(find.byType(ArticleImage)).first.chemin,
      'https://example.test/0.jpg',
    );
    expect(
      tester
          .widgetList<ArticleImage>(find.byType(ArticleImage))
          .elementAt(1)
          .chemin,
      'https://example.test/ambigue.jpg',
    );
    expect(
      tester
          .widgetList<ArticleImage>(find.byType(ArticleImage))
          .elementAt(2)
          .chemin,
      'https://example.test/vente.jpg',
    );
    expect(
      tester
          .widgetList<ArticleImage>(find.byType(ArticleImage))
          .elementAt(3)
          .chemin,
      isNull,
    );
    expect(find.text('Article 11'), findsNothing);
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.text('Article 11'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
