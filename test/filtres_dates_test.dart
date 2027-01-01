import 'package:divina_shopping/filtres_dates.dart';
import 'package:divina_shopping/heure_cameroun.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('les années proposées vont de l’année choisie à 2026 uniquement', () {
    expect(anneesDisponiblesDansFiltres(derniereAnnee: 2027), [2027, 2026]);
    expect(anneesDisponiblesDansFiltres(derniereAnnee: 2026), [2026]);
    expect(anneesDisponiblesDansFiltres(derniereAnnee: 2025), [2026]);
    expect(anneesDisponiblesDansFiltres(derniereAnnee: 2030), [
      2030,
      2029,
      2028,
      2027,
      2026,
    ]);
  });

  test('les nouvelles années sont ajoutées automatiquement au Cameroun', () {
    final anneeCourante = heureCameroun(DateTime.now()).year;
    final annees = anneesDisponiblesDansFiltres();
    expect(annees.first, anneeCourante < 2026 ? 2026 : anneeCourante);
    expect(annees.last, 2026);
    expect(annees.every((annee) => annee >= 2026), isTrue);
  });

  test('une ancienne sélection ne dépasse pas la borne des filtres', () {
    expect(bornerDateFiltre(DateTime(2025, 12, 31)), DateTime(2026));
    final fin = DateTime(2026, 2, 15);
    final periode = bornerPeriodeFiltre(
      DateTimeRange(start: DateTime(2025, 12, 15), end: fin),
    )!;
    expect(periode.start, DateTime(2026));
    expect(periode.end, fin);
    expect(
      bornerPeriodeFiltre(
        DateTimeRange(start: DateTime(2025), end: DateTime(2025, 12, 31)),
      ),
      isNull,
    );
    expect(bornerPeriodeFiltre(null), isNull);
  });

  test('une sélection valide conserve exactement ses dates', () {
    final periode = DateTimeRange(
      start: DateTime(2027, 1, 5),
      end: DateTime(2027, 2, 6),
    );
    expect(bornerPeriodeFiltre(periode), periode);
  });

  test('les flèches ne proposent pas de période antérieure à 2026', () {
    expect(
      periodePrecedenteDisponibleDansFiltres(DateTime(2026), 'Année'),
      isFalse,
    );
    expect(
      periodePrecedenteDisponibleDansFiltres(DateTime(2027), 'Année'),
      isTrue,
    );
    expect(
      periodePrecedenteDisponibleDansFiltres(DateTime(2026), 'Mois'),
      isFalse,
    );
    expect(
      periodePrecedenteDisponibleDansFiltres(DateTime(2026, 2), 'Mois'),
      isTrue,
    );
    expect(
      periodePrecedenteDisponibleDansFiltres(DateTime(2026, 1, 5), 'Semaine'),
      isFalse,
    );
    expect(
      periodePrecedenteDisponibleDansFiltres(DateTime(2026, 1, 12), 'Semaine'),
      isTrue,
    );
  });

  testWidgets('le sélecteur de date interdit les années antérieures à 2026', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDatePicker(
                context: context,
                firstDate: premiereDateFiltres,
                lastDate: DateTime(2035, 12, 31),
                initialDate: DateTime(2027),
                initialDatePickerMode: DatePickerMode.year,
              ),
              child: const Text('Choisir'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choisir'));
    await tester.pumpAndSettle();
    expect(find.text('2026'), findsOneWidget);
    expect(
      tester.widget<YearPicker>(find.byType(YearPicker)).firstDate.year,
      2026,
    );
    // Le calendrier Material affiche parfois une case grisée pour compléter
    // sa grille. Elle doit rester désactivée et ne jamais changer la sélection.
    if (find.text('2025').evaluate().isNotEmpty) {
      await tester.tap(find.text('2025'));
      await tester.pumpAndSettle();
      expect(find.byType(YearPicker), findsOneWidget);
    }
    await tester.tap(find.text('2026'));
    await tester.pumpAndSettle();
    expect(find.byType(YearPicker), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('le filtre de période borne une ancienne sélection sans erreur', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => showDateRangePicker(
                context: context,
                firstDate: premiereDateFiltres,
                lastDate: DateTime(2035, 12, 31),
                initialDateRange: bornerPeriodeFiltre(
                  DateTimeRange(
                    start: DateTime(2025, 12, 15),
                    end: DateTime(2026, 2, 15),
                  ),
                ),
              ),
              child: const Text('Choisir une période'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Choisir une période'));
    await tester.pumpAndSettle();
    final dialogue = tester.widget<DateRangePickerDialog>(
      find.byType(DateRangePickerDialog),
    );
    expect(dialogue.firstDate, DateTime(2026));
    expect(dialogue.initialDateRange!.start, DateTime(2026));
    expect(tester.takeException(), isNull);
  });
}
