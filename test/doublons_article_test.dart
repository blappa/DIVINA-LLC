import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/doublons_article.dart';
import 'package:divina_shopping/reconnaissance_photo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('compare les noms malgré les accents, espaces et fautes légères', () {
    expect(
      nomsArticlesProches('Soutien-gorge écru', 'soutien gorge ecru'),
      isTrue,
    );
    expect(
      nomsArticlesProches('Soutien gorge rouge', 'Soutien gorge rouje'),
      isTrue,
    );
    expect(
      nomsArticlesProches('Soutien gorge rouge', 'Pantalon noir'),
      isFalse,
    );
    expect(nomsArticlesProches('', ''), isFalse);
  });

  test(
    'fusionne les correspondances par nom et photo, y compris les archives',
    () {
      final actif = Produit('A', 'Robe bleue', 1000, 3, '', 0);
      final archive = Produit('B', 'Autre article', 1000, 0, '', 0);
      final resultats = trouverDoublonsArticles(
        nom: 'Robe bleu',
        actifs: [actif],
        archives: [archive],
        photos: [PropositionPhoto(actif, 0.9), PropositionPhoto(archive, 0.85)],
      );
      expect(resultats.map((r) => r.produit.code), ['A', 'B']);
      expect(resultats.first.nomProche, isTrue);
      expect(resultats.first.similaritePhoto, 0.9);
      expect(resultats.last.archive, isTrue);
    },
  );

  testWidgets('propose explicitement de continuer ou annuler', (tester) async {
    final produit = Produit('A', 'Robe bleue', 1000, 3, '', 0);
    bool? choix;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                choix = await confirmerCreationMalgreDoublons(context, [
                  CorrespondanceArticle(
                    produit: produit,
                    archive: true,
                    nomProche: true,
                  ),
                ]);
              },
              child: const Text('Vérifier'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Vérifier'));
    await tester.pumpAndSettle();
    expect(find.text('Robe bleue'), findsOneWidget);
    expect(find.textContaining('Réf. A · Archivé'), findsOneWidget);
    expect(find.textContaining('Stock : 3'), findsOneWidget);
    final recherche = find.widgetWithText(
      TextField,
      'Rechercher un article ou un code-barres',
    );
    await tester.enterText(recherche, 'absent');
    await tester.pump();
    expect(find.text('Aucun article trouvé.'), findsOneWidget);
    expect(find.text('Robe bleue'), findsNothing);
    await tester.enterText(recherche, 'A');
    await tester.pump();
    expect(find.text('Robe bleue'), findsOneWidget);
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await tester.tap(find.text('ANNULER LA CRÉATION'));
    await tester.pumpAndSettle();
    expect(choix, isFalse);

    await tester.tap(find.text('Vérifier'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('IGNORER ET CONTINUER'));
    await tester.pumpAndSettle();
    expect(choix, isTrue);
  });
}
