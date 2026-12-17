import 'package:divina_shopping/import_fournisseur_dialog.dart';
import 'package:divina_shopping/selection_fournisseur.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('préfère un étranger et utilise le premier fournisseur à défaut', () {
    final local = {'id': 'cm', 'localisation': 'CAMEROUN'};
    final premierEtranger = {'id': 'cn', 'localisation': 'ETRANGER'};
    final autreEtranger = {'id': 'us', 'localisation': 'ETRANGER'};
    final selection = fournisseurParDefaut([
      local,
      premierEtranger,
      autreEtranger,
    ]);
    expect([premierEtranger, autreEtranger], contains(selection));
    expect(fournisseurParDefaut([local]), local);
    expect(fournisseurParDefaut([]), isNull);
  });

  testWidgets(
    'préselectionne un fournisseur étranger et permet son changement',
    (tester) async {
      ({String fournisseurId, String taux})? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                selected =
                    await showDialog<({String fournisseurId, String taux})>(
                      context: context,
                      builder: (_) => const ImportFournisseurDialog(
                        fournisseurs: [
                          {
                            'id': 'first',
                            'nom': 'Premier',
                            'localisation': 'CAMEROUN',
                          },
                          {
                            'id': 'second',
                            'nom': 'Deuxième',
                            'localisation': 'ETRANGER',
                          },
                        ],
                        nombreArticles: 49,
                        nombreImages: 0,
                        tauxInitial: '650.5',
                      ),
                    );
              },
              child: const Text('Ouvrir'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Ouvrir'));
      await tester.pumpAndSettle();
      expect(
        find.text('0 image(s) détectée(s) sur 49 article(s).'),
        findsOneWidget,
      );
      final importButton = find.ancestor(
        of: find.text('IMPORTER'),
        matching: find.byType(FilledButton),
      );
      expect(tester.widget<FilledButton>(importButton).onPressed, isNotNull);
      expect(find.text('Prix de la fiche en USD.'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Premier').last);
      await tester.pumpAndSettle();
      expect(find.text('Prix de la fiche en FCFA.'), findsOneWidget);
      await tester.tap(find.text('IMPORTER'));
      await tester.pumpAndSettle();
      expect(selected, (fournisseurId: 'first', taux: '650.5'));
    },
  );

  testWidgets('cancelling does not select a supplier', (tester) async {
    Object? result = 'not closed';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              result = await showDialog<({String fournisseurId, String taux})>(
                context: context,
                builder: (_) => const ImportFournisseurDialog(
                  fournisseurs: [
                    {'id': 'first', 'nom': 'Premier'},
                  ],
                  nombreArticles: 1,
                  nombreImages: 1,
                ),
              );
            },
            child: const Text('Ouvrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    expect(
      find.text('1 image(s) détectée(s) sur 1 article(s).'),
      findsOneWidget,
    );
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(result, isNull);
  });
}
