import 'package:divina_shopping/catalogue_public_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('affiche une coche pour chaque type de modification enregistré', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: CataloguePublicEditorPage(
          partageId: 'test',
          requete: (_) async => {
            'expire_le': DateTime.now()
                .toUtc()
                .add(const Duration(hours: 24))
                .toIso8601String(),
            'articles': [
              {
                'id': 'a',
                'code_barres': '1234567890123',
                'nom': 'Article test',
                'prix_vente': 1000,
                'photos': [],
                'champs_modifies': ['PHOTOS', 'NOM', 'PRIX_VENTE'],
              },
            ],
          },
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, '1234');
    await tester.tap(find.text('OUVRIR LE CATALOGUE'));
    await tester.pumpAndSettle();
    expect(find.text('Photo modifiée'), findsOneWidget);
    expect(find.text('Nom modifié'), findsOneWidget);
    expect(find.text('Prix de vente modifié'), findsOneWidget);
    expect(find.byIcon(Icons.check_circle), findsNWidgets(4));
  });

  testWidgets('ouvre la fiche publique et affiche les champs et la galerie', (
    tester,
  ) async {
    final actions = <Map<String, dynamic>>[];
    await tester.pumpWidget(
      MaterialApp(
        home: CataloguePublicEditorPage(
          partageId: 'test',
          requete: (body) async {
            actions.add(body);
            if (body['action'] != 'charger') return {'modifie': true};
            return {
              'expire_le': DateTime.now()
                  .toUtc()
                  .add(const Duration(hours: 24))
                  .toIso8601String(),
              'articles': [
                {
                  'id': 'a',
                  'code_barres': '1234567890123',
                  'nom': 'Article test',
                  'prix_vente': 1000,
                  'photos': [],
                  'champs_modifies': [],
                },
              ],
            };
          },
        ),
      ),
    );
    await tester.enterText(find.byType(TextField).first, '1234');
    await tester.tap(find.text('OUVRIR LE CATALOGUE'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Article test'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article test'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Nom de l’article'), findsOneWidget);
    expect(find.text('Prix de vente (FCFA)'), findsOneWidget);
    expect(find.text('Importer une photo'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Nom modifié');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(
      actions
          .where((action) => action['action'] == 'modifier_nom')
          .single['nom'],
      'Nom modifié',
    );
    expect(find.text('Nom modifié'), findsWidgets);
    await tester.enterText(find.byType(TextField).last, '1500');
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(
      actions
          .where((action) => action['action'] == 'modifier_prix')
          .single['prix_vente'],
      1500,
    );
    expect(find.text('Prix de vente modifié'), findsOneWidget);
    expect(find.text('Photo modifiée'), findsNothing);
    final header = find.descendant(
      of: find.byType(ExpansionTile),
      matching: find.byType(ListTile),
    );
    await tester.ensureVisible(header);
    await tester.pumpAndSettle();
    await tester.tap(header);
    await tester.pumpAndSettle();
    expect(find.text('Nom modifié'), findsWidgets);
    expect(find.text('Prix de vente modifié'), findsOneWidget);
  });
}
