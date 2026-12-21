import 'package:divina_shopping/proprietaire.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('calcule les ventes et dépenses validées du même mois camerounais', () {
    final bilan = calculerBilanMensuel(
      mois: DateTime.utc(2026, 12),
      ventes: [
        {
          'total': 900,
          'cout': 400,
          'date_comptable': '2026-11-30T23:30:00Z',
          'created_at': '2027-01-05T12:00:00Z',
        },
        {'total': 300, 'cout': 120, 'created_at': '2026-12-15T12:00:00Z'},
        {'total': 800, 'cout': 400, 'created_at': '2026-12-31T23:00:00Z'},
        {
          'total': 500,
          'cout': 200,
          'created_at': '2026-12-15T12:00:00Z',
          'annulee_le': '2026-12-16T00:00:00Z',
        },
        {
          'total': 200,
          'cout': 0,
          'created_at': '2026-12-15T12:00:00Z',
          'is_delivery_fee': true,
        },
      ],
      depenses: [
        {
          'montant': 100,
          'date_depense': '2026-12-01',
          'statut_validation': 'VALIDEE',
          'recompensee': true,
          'montant_recompense': 500,
        },
        {'montant': 50, 'date_depense': '2026-12-31'},
        {
          'montant': 300,
          'date_depense': '2026-12-15',
          'statut_validation': 'REFUSEE',
        },
        {'montant': 100, 'date_depense': '2027-01-01'},
      ],
    );

    expect(bilan.ca, 1200);
    expect(bilan.cout, 520);
    expect(bilan.depenses, 150);
    expect(bilan.ca - bilan.cout - bilan.depenses, 530);
  });

  test('signale les montants négatifs ou manquants au lieu de les ajouter', () {
    for (final valeur in [-100, null]) {
      expect(
        () => calculerBilanMensuel(
          mois: DateTime.utc(2026, 12),
          ventes: [
            {'total': 1000, 'cout': 400, 'created_at': '2026-12-15T12:00:00Z'},
          ],
          depenses: [
            {'montant': valeur, 'date_depense': '2026-12-15'},
          ],
        ),
        throwsFormatException,
      );
      expect(
        () => calculerBilanMensuel(
          mois: DateTime.utc(2026, 12),
          ventes: [
            {
              'total': 1000,
              'cout': valeur,
              'created_at': '2026-12-15T12:00:00Z',
            },
          ],
          depenses: [],
        ),
        throwsFormatException,
      );
    }
  });
}
