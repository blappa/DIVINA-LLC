import 'dart:typed_data';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/recherche_article.dart';
import 'package:divina_shopping/reconnaissance_photo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

class _ReconnaissanceInversee extends ReconnaissancePhoto {
  @override
  Future<ResultatReconnaissancePhoto> rechercher(
    Uint8List photo,
    List<Produit> catalogue, {
    void Function(int, int)? progression,
    int? limite = 5,
  }) async => ResultatReconnaissancePhoto([
    PropositionPhoto(catalogue.last, 0.99),
    PropositionPhoto(catalogue.first, 0.8),
  ], 0);
}

void main() {
  testWidgets('les résultats photo suivent l’ordre récent du catalogue', (
    tester,
  ) async {
    final catalogue = [
      Produit('B', 'Article récent', 100, 1, '', 50),
      Produit('A', 'Article ancien', 100, 1, '', 50),
    ];
    final image = img.Image(width: 128, height: 128);
    img.fill(image, color: img.ColorRgb8(180, 110, 150));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => choisirArticleSurPhoto(
                context,
                photo,
                catalogue,
                reconnaissance: _ReconnaissanceInversee(),
              ),
              child: const Text('Rechercher'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Rechercher'));
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(seconds: 1)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Article récent'), findsOneWidget);
    expect(find.text('Article ancien'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Article récent')).dy,
      lessThan(tester.getTopLeft(find.text('Article ancien')).dy),
    );
    await tester.tap(find.text('Article récent'));
    await tester.pumpAndSettle();
  });

  testWidgets('la recherche conserve les valeurs et la validation masquées', (
    tester,
  ) async {
    final formulaire = GlobalKey<FormState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Form(
            key: formulaire,
            child: SingleChildScrollView(
              child: ListeArticlesFiltrable<String>(
                articles: const ['Robe bleue 001', 'Robe rouge 002'],
                texteRecherche: (article) => article,
                construire: (context, article) => TextFormField(
                  key: ValueKey(article),
                  initialValue: article,
                  validator: (valeur) =>
                      valeur == null || valeur.isEmpty ? 'Obligatoire' : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final recherche = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(find.byKey(const ValueKey('Robe rouge 002')), '');
    await tester.enterText(recherche, '001 BLEUE');
    await tester.pump();
    expect(find.byKey(const ValueKey('Robe rouge 002')), findsNothing);
    expect(formulaire.currentState!.validate(), isFalse);
    await tester.enterText(recherche, '');
    await tester.pump();
    expect(
      tester
          .state<FormFieldState<String>>(
            find.byKey(const ValueKey('Robe rouge 002')),
          )
          .value,
      isEmpty,
    );
    await tester.enterText(recherche, 'inexistant');
    await tester.pump();
    expect(find.text('Aucun article trouvé.'), findsOneWidget);
  });
}
