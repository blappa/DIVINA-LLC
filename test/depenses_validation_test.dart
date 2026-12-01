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
}
