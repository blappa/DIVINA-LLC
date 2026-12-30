import 'package:divina_shopping/catalogue_indicateurs.dart';
import 'package:divina_shopping/catalogue_public_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('retrouve compteurs et coches après fermeture et réouverture', (
    tester,
  ) async {
    final champsEnregistres = <String>{};
    var nomEnregistre = 'Article initial';
    var prixEnregistre = 1000;
    Future<Map<String, dynamic>> requete(Map<String, dynamic> body) async {
      expect(body['partage_id'], 'catalogue-persistant');
      expect(body['code'], '1234');
      final expiration = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 24))
          .toIso8601String();
      if (body['action'] == 'modifier_nom') {
        nomEnregistre = body['nom'] as String;
        champsEnregistres.add('NOM');
      } else if (body['action'] == 'modifier_prix') {
        prixEnregistre = body['prix_vente'] as int;
        champsEnregistres.add('PRIX_VENTE');
      } else if (body['action'] == 'charger') {
        return {
          'expire_le': expiration,
          'articles': [
            {
              'id': 'a',
              'code_barres': '1234567890123',
              'nom': nomEnregistre,
              'prix_vente': prixEnregistre,
              'photos': [],
              'champs_modifies': champsEnregistres.toList(),
            },
            {
              'id': 'b',
              'code_barres': '1234567890124',
              'nom': 'Article restant',
              'prix_vente': 2000,
              'photos': [],
              'champs_modifies': [],
            },
          ],
        };
      }
      return {'modifie': true, 'expire_le': expiration};
    }

    Future<void> ouvrir() async {
      await tester.pumpWidget(
        MaterialApp(
          home: CataloguePublicEditorPage(
            partageId: 'catalogue-persistant',
            requete: requete,
          ),
        ),
      );
      await tester.enterText(find.byType(TextField).first, '1234');
      await tester.tap(find.text('OUVRIR LE CATALOGUE'));
      await tester.pumpAndSettle();
    }

    await ouvrir();
    await tester.ensureVisible(find.text('Article initial'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article initial'));
    await tester.pumpAndSettle();
    final nom = find.byKey(const PageStorageKey('nom-a'));
    await tester.ensureVisible(nom);
    await tester.pumpAndSettle();
    await tester.enterText(nom, 'Article sauvegardé');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    final prix = find.byKey(const PageStorageKey('prix-a'));
    await tester.ensureVisible(prix);
    await tester.pumpAndSettle();
    await tester.enterText(prix, '1500');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(champsEnregistres, {'NOM', 'PRIX_VENTE'});
    await tester.pumpWidget(const SizedBox.shrink());
    await ouvrir();
    final indicateurs = tester.widget<IndicateursCatalogue>(
      find.byType(IndicateursCatalogue),
    );
    expect(indicateurs.total, 2);
    expect(indicateurs.modifies, 1);
    expect(find.text('1 restant'), findsOneWidget);
    expect(find.text('Article sauvegardé'), findsOneWidget);
    expect(find.text('Nom modifié'), findsOneWidget);
    expect(find.text('Prix de vente modifié'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNWidgets(3));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final largeur in [320.0, 390.0, 1280.0, 1366.0, 1920.0]) {
    testWidgets('deux cartes alignées et heure entière à $largeur px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(largeur, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              // La zone conserve également la marge intérieure du catalogue.
              padding: const EdgeInsets.all(34),
              child: const IndicateursCatalogue(
                total: 5500,
                modifies: 3210,
                tempsRestant: '123:45:56',
              ),
            ),
          ),
        ),
      );
      expect(find.text('5500'), findsOneWidget);
      expect(find.text('3210 modifiés'), findsOneWidget);
      expect(find.text('2290 restants'), findsOneWidget);
      expect(find.text('123:45:56'), findsOneWidget);
      final gauche = tester.getRect(
        find.byKey(const ValueKey('catalogue-statistiques')),
      );
      final droite = tester.getRect(
        find.byKey(const ValueKey('catalogue-compte-a-rebours')),
      );
      final heure = tester.getRect(find.text('123:45:56'));
      expect(gauche.top, droite.top);
      expect(gauche.height, closeTo(droite.height, 0.01));
      expect(gauche.right, lessThan(droite.left));
      expect(heure.left, greaterThanOrEqualTo(droite.left));
      expect(heure.right, lessThanOrEqualTo(droite.right));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('un catalogue vide affiche zéro sans progression indéfinie', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: IndicateursCatalogue(
            total: 0,
            modifies: 0,
            tempsRestant: '00:00:00',
          ),
        ),
      ),
    );
    expect(find.text('0 modifiés'), findsOneWidget);
    expect(find.text('0 restants'), findsOneWidget);
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'compte les articles distincts et actualise après enregistrement',
    (tester) async {
      final expiration = DateTime.now()
          .toUtc()
          .add(const Duration(hours: 24))
          .toIso8601String();
      await tester.pumpWidget(
        MaterialApp(
          home: CataloguePublicEditorPage(
            partageId: 'test',
            requete: (body) async => body['action'] == 'charger'
                ? {
                    'expire_le': expiration,
                    'articles': [
                      for (var i = 0; i < 3; i++)
                        {
                          'id': '$i',
                          'code_barres': '123456789012$i',
                          'nom': 'Article $i',
                          'prix_vente': 1000,
                          'photos': [],
                          'champs_modifies': i == 1
                              ? []
                              : ['NOM', 'PRIX_VENTE'],
                        },
                    ],
                  }
                : {'modifie': true, 'expire_le': expiration},
          ),
        ),
      );
      await tester.enterText(find.byType(TextField).first, '1234');
      await tester.tap(find.text('OUVRIR LE CATALOGUE'));
      await tester.pumpAndSettle();
      IndicateursCatalogue indicateurs() =>
          tester.widget(find.byType(IndicateursCatalogue));
      expect(indicateurs().total, 3);
      expect(indicateurs().modifies, 2);

      await tester.ensureVisible(
        find.widgetWithText(ChoiceChip, 'Articles modifiés'),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, 'Articles modifiés'));
      await tester.pumpAndSettle();
      expect(indicateurs().total, 3);
      expect(indicateurs().modifies, 2);
      expect(find.text('Article 1'), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Tous les articles'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Article 1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Article 1'));
      await tester.pumpAndSettle();
      final nom = find.byKey(const PageStorageKey('nom-1'));
      await tester.ensureVisible(nom);
      await tester.pumpAndSettle();
      await tester.enterText(nom, 'Article mis à jour');
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump();
      expect(indicateurs().total, 3);
      expect(indicateurs().modifies, 3);
      await tester.enterText(nom, 'Deuxième correction du même article');
      await tester.pump(const Duration(milliseconds: 800));
      await tester.pump();
      expect(indicateurs().modifies, 3);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
