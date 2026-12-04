import 'package:divina_shopping/import_fournisseur_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('requires a supplier and returns the selected id', (
    tester,
  ) async {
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
                        {'id': 'first', 'nom': 'Premier'},
                        {'id': 'second', 'nom': 'Deuxième'},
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
    expect(tester.widget<FilledButton>(importButton).onPressed, isNull);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Deuxième').last);
    await tester.pumpAndSettle();
    expect(
      find.text('Localisation inconnue : prix de la fiche en FCFA.'),
      findsOneWidget,
    );
    await tester.tap(find.text('IMPORTER'));
    await tester.pumpAndSettle();
    expect(selected, (fournisseurId: 'second', taux: '650.5'));
  });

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
