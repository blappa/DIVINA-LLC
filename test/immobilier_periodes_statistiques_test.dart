import 'package:divina_shopping/immobilier_periodes_statistiques.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final nouvelAnCameroun = DateTime.utc(2026, 12, 31, 23, 5);

  test('la nouvelle année commence à 23 h UTC, minuit au Cameroun', () {
    final avant = bornesStatistiquesImmobilier(
      periode: 'Cette année',
      instant: DateTime.utc(2026, 12, 31, 22, 59, 59),
    );
    final apres = bornesStatistiquesImmobilier(
      periode: 'Cette année',
      instant: nouvelAnCameroun,
    );
    expect(avant.start, DateTime.utc(2026));
    expect(avant.end, DateTime.utc(2026, 12, 31));
    expect(apres.start, DateTime.utc(2027));
    expect(apres.end, DateTime.utc(2027, 12, 31));
    expect(
      bornesStatistiquesImmobilier(
        periode: 'Cette année',
        instant: nouvelAnCameroun.toLocal(),
      ),
      apres,
    );
  });

  test('une année historique explicitement choisie reste sélectionnée', () {
    final periode = bornesStatistiquesImmobilier(
      periode: 'Année sélectionnée',
      instant: nouvelAnCameroun,
      annee: 2026,
    );
    expect(periode.start, DateTime.utc(2026));
    expect(periode.end, DateTime.utc(2026, 12, 31));
    expect(peutReculerStatistiquesImmobilier(periode), isFalse);
  });

  test('chaque filtre se décale selon sa propre unité', () {
    final maintenant = DateTime.utc(2027, 5, 17, 12);
    final exemples = <(String, int, DateTime, DateTime)>[
      ('Aujourd’hui', -1, DateTime.utc(2027, 5, 16), DateTime.utc(2027, 5, 16)),
      (
        'Cette semaine',
        1,
        DateTime.utc(2027, 5, 24),
        DateTime.utc(2027, 5, 30),
      ),
      ('Ce mois', -1, DateTime.utc(2027, 4), DateTime.utc(2027, 4, 30)),
      ('Mois précédent', 1, DateTime.utc(2027, 5), DateTime.utc(2027, 5, 31)),
      ('Ce trimestre', 1, DateTime.utc(2027, 7), DateTime.utc(2027, 9, 30)),
      ('Cette année', -1, DateTime.utc(2026), DateTime.utc(2026, 12, 31)),
      ('Année précédente', 1, DateTime.utc(2027), DateTime.utc(2027, 12, 31)),
    ];
    for (final (filtre, decalage, debut, fin) in exemples) {
      final periode = bornesStatistiquesImmobilier(
        periode: filtre,
        instant: maintenant,
        decalage: decalage,
      );
      expect(periode.start, debut, reason: filtre);
      expect(periode.end, fin, reason: filtre);
    }
  });

  test('navigation mensuelle, changement d’année et février bissextile', () {
    final decembre = bornesStatistiquesImmobilier(
      periode: 'Ce mois',
      instant: nouvelAnCameroun,
      decalage: -1,
    );
    expect(decembre.start, DateTime.utc(2026, 12));
    expect(decembre.end, DateTime.utc(2026, 12, 31));
    final fevrier = bornesStatistiquesImmobilier(
      periode: 'Ce mois',
      instant: DateTime.utc(2028, 3, 31),
      decalage: -1,
    );
    expect(fevrier.start, DateTime.utc(2028, 2));
    expect(fevrier.end, DateTime.utc(2028, 2, 29));
  });

  test('aucune période ne permet de revenir avant 2026', () {
    for (final filtre in [
      'Aujourd’hui',
      'Cette semaine',
      'Ce mois',
      'Ce trimestre',
      'Cette année',
    ]) {
      final periode = bornesStatistiquesImmobilier(
        periode: filtre,
        instant: DateTime.utc(2026, 1, 1),
        decalage: -1,
      );
      expect(periode.start, DateTime.utc(2026), reason: filtre);
      expect(peutReculerStatistiquesImmobilier(periode), isFalse);
    }
  });

  test('période personnalisée : dates inclusives et durée conservée', () {
    final periode = bornesStatistiquesImmobilier(
      periode: 'Personnalisée',
      instant: nouvelAnCameroun,
      personnalisee: DateTimeRange(
        start: DateTime(2026, 12, 29),
        end: DateTime(2026, 12, 31),
      ),
      decalage: 1,
    );
    expect(periode.start, DateTime.utc(2027));
    expect(periode.end, DateTime.utc(2027, 1, 3));
    expect(
      dateDansPeriodeStatistiquesImmobilier(DateTime(2027, 1, 1), periode),
      isTrue,
    );
    expect(
      dateDansPeriodeStatistiquesImmobilier(DateTime.utc(2027, 1, 3), periode),
      isTrue,
    );
    expect(
      dateDansPeriodeStatistiquesImmobilier(DateTime(2026, 12, 31), periode),
      isFalse,
    );
    expect(
      dateDansPeriodeStatistiquesImmobilier(DateTime(2027, 1, 4), periode),
      isFalse,
    );
  });

  test('le prochain rafraîchissement suit minuit au Cameroun', () {
    final justeAvant = DateTime.utc(2026, 12, 31, 22, 59, 59);
    expect(
      prochainMinuitStatistiquesCameroun(justeAvant),
      DateTime.utc(2026, 12, 31, 23),
    );
    expect(
      prochainMinuitStatistiquesCameroun(nouvelAnCameroun),
      DateTime.utc(2027, 1, 1, 23),
    );
  });

  for (final largeur in [320.0, 390.0, 1366.0]) {
    testWidgets('navigation lisible et fonctionnelle à $largeur px', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(largeur, 900);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var annee = 2027;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, refresh) {
                final periode = bornesStatistiquesImmobilier(
                  periode: 'Année sélectionnée',
                  instant: nouvelAnCameroun,
                  annee: annee,
                );
                return Wrap(
                  children: [
                    NavigationPeriodeStatistiques(
                      periode: periode,
                      onPrecedente: peutReculerStatistiquesImmobilier(periode)
                          ? () => refresh(() => annee--)
                          : null,
                      onSuivante: () => refresh(() => annee++),
                    ),
                    const OutlinedButton(onPressed: null, child: Text('PDF')),
                  ],
                );
              },
            ),
          ),
        ),
      );
      expect(find.text('Période : 01/01/2027 – 31/12/2027'), findsOneWidget);
      await tester.tap(find.byTooltip('Période précédente'));
      await tester.pump();
      expect(find.text('Période : 01/01/2026 – 31/12/2026'), findsOneWidget);
      final precedent = tester.widget<IconButton>(
        find.widgetWithIcon(IconButton, Icons.keyboard_double_arrow_left),
      );
      expect(precedent.onPressed, isNull);
      await tester.tap(find.byTooltip('Période suivante'));
      await tester.pump();
      expect(find.text('Période : 01/01/2027 – 31/12/2027'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
