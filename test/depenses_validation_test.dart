import 'package:divina_shopping/app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only validated expenses count toward the daily total', () {
    final aujourdHui = DateTime.now().toIso8601String().substring(0, 10);
    final depenses = [
      {
        'date_depense': aujourdHui,
        'montant': 1200,
        'statut_validation': 'VALIDEE',
      },
      {
        'date_depense': aujourdHui,
        'montant': 800,
        'statut_validation': 'EN_ATTENTE_GESTIONNAIRE',
      },
      {
        'date_depense': aujourdHui,
        'montant': 500,
        'statut_validation': 'EN_ATTENTE_PROPRIETAIRE',
      },
      {
        'date_depense': aujourdHui,
        'montant': 300,
        'statut_validation': 'REFUSEE',
      },
      {'date_depense': aujourdHui, 'montant': 200},
    ];

    final validees = depensesValideesDuJour(depenses);

    expect(validees.map((depense) => depense['montant']), [1200, 200]);
  });

  test(
    'additionne les compensations réelles des dépenses validées du jour',
    () {
      final aujourdHui = DateTime.now().toUtc().toIso8601String();
      final depenses = <Map<String, dynamic>>[
        {
          'date_depense': aujourdHui,
          'montant': 100,
          'recompensee': true,
          'montant_recompense': 75,
          'statut_validation': 'VALIDEE',
        },
        {
          'date_depense': aujourdHui,
          'montant': 80,
          'recompensee': false,
          'statut_validation': 'VALIDEE',
        },
        {
          'date_depense': aujourdHui,
          'montant': 50,
          'recompensee': true,
          'montant_recompense': 50,
          'statut_validation': 'REFUSEE',
        },
      ];
      expect(recompensesValideesDuJour(depenses), 75);
      depenses.first.remove('montant_recompense');
      expect(() => recompensesValideesDuJour(depenses), throwsStateError);
    },
  );
}
