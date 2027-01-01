import 'package:divina_shopping/statistiques.dart';
import 'package:divina_shopping/suivi_ventes_jour.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final annee in [2026, 2027]) {
    testWidgets('carte CA : navigation annuelle bornée en $annee', (
      tester,
    ) async {
      var precedents = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CarteChiffreAffaires(
              periode: 'Année',
              debutPeriode: DateTime(annee),
              total: 1000,
              totalPrecedent: 0,
              benefice: 100,
              onPeriodeChange: (_) {},
              onPrecedent: () => precedents++,
              onSuivant: () {},
            ),
          ),
        ),
      );
      final bouton = find.byKey(const ValueKey('navigation_ca_precedente'));
      final precedent = tester.widget<IconButton>(bouton);
      expect(precedent.onPressed == null, annee == 2026);
      if (annee > 2026) await tester.tap(bouton);
      expect(precedents, annee == 2026 ? 0 : 1);
      expect(tester.takeException(), isNull);
    });
  }

  for (final mois in [1, 2]) {
    testWidgets('calendrier CA : borne de janvier 2026 (mois $mois)', (
      tester,
    ) async {
      var precedents = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CalendrierChiffreAffaires(
                moisAffiche: DateTime(2026, mois),
                caParJourMois: const {},
                commandesParJourMois: const {},
                quantitesParJourMois: const {},
                onMoisPrecedent: () => precedents++,
                onMoisSuivant: () {},
                onJour: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('Mois précédent'));
      expect(precedents, mois == 1 ? 0 : 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('ventes du jour : impossible de reculer avant le 01/01/2026', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SuiviVentesJour(
            ventes: const [],
            commandes: const [],
            maintenant: DateTime.utc(2026, 1, 1, 12),
            chargement: false,
            erreur: null,
            actualiser: () async {},
            dateSelectionnee: DateTime(2026),
            dateMinimum: DateTime(2026),
            ouvrirCalendrier: () {},
            changerDate: (_) =>
                fail('Aucune date antérieure ne doit être transmise.'),
          ),
        ),
      ),
    );
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.chevron_left),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });
}
