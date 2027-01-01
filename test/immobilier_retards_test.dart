import 'package:divina_shopping/immobilier_retards.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('le retard du renouvellement marque son versement initial', () {
    expect(
      joursRetardPaiementImmobilier({
        'sens': 'ENTREE',
        'date_paiement': '2027-01-02',
        'jours_retard_renouvellement': 8,
      }, dateLimite: '2027-01-02'),
      8,
    );
  });
  test('le retard reste figé même sans échéance chargée', () {
    expect(
      joursRetardPaiementImmobilier({
        'sens': 'ENTREE',
        'date_paiement': '2027-01-02',
        'jours_retard_renouvellement': 8,
      }),
      8,
    );
  });
  test(
    'un retard de paiement supérieur reste visible, sans additionner les retards',
    () {
      expect(
        joursRetardPaiementImmobilier({
          'sens': 'ENTREE',
          'date_paiement': '2027-01-15',
          'jours_retard_renouvellement': 8,
        }, dateLimite: '2027-01-02'),
        13,
      );
    },
  );
  test('un paiement suivant ne reprend pas le retard du renouvellement', () {
    expect(
      joursRetardPaiementImmobilier({
        'sens': 'ENTREE',
        'date_paiement': '2027-01-20',
      }, dateLimite: '2027-02-02'),
      0,
    );
  });
  test('le paiement le jour limite n’est pas en retard', () {
    expect(
      joursRetardPaiementImmobilier({
        'sens': 'ENTREE',
        'date_paiement': '2027-01-02',
        'jours_retard_renouvellement': 0,
      }, dateLimite: '2027-01-02'),
      0,
    );
  });
  test(
    'un historique importé sans date limite ne reçoit pas un faux retard',
    () {
      expect(joursRetardPaiementImmobilier({'date_paiement': '2026-12-29'}), 0);
    },
  );
  test('le compteur travaille en jours calendaires', () {
    expect(
      joursRetardPaiementImmobilier({
        'sens': 'ENTREE',
        'date_paiement': '2028-03-01',
      }, dateLimite: '2028-02-28'),
      2,
    );
  });
}
