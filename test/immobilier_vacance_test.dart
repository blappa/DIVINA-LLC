import 'package:divina_shopping/immobilier_vacance.dart';
import 'package:flutter/material.dart' show DateTimeRange;
import 'package:flutter_test/flutter_test.dart';

void main() {
  int perte(List<Map<String, dynamic>> contrats) => perteVacanceImmobilier(
    loyerMensuel: 310000,
    contrats: contrats,
    periode: DateTimeRange(start: DateTime(2026), end: DateTime(2026, 12, 31)),
  );

  Map<String, dynamic> contrat(String debut, String fin, {String? cloture}) => {
    'date_debut': debut,
    'date_fin': fin,
    'date_cloture': cloture,
  };

  test('les loyers non payés comptent, en retard ou à venir', () {
    Map<String, dynamic> echeance(String debut, int restant) => {
      'contrat_id': 'c',
      'periode_debut': debut,
      'montant_restant': restant,
    };
    final echeances = [
      echeance('2026-01-01', 100),
      echeance('2026-02-01', 0),
      echeance('2026-12-01', 200),
    ];
    expect(loyersNonPayesImmobilier(echeances, []), 300);
    // Après la clôture, la période est déjà comptée comme vacante.
    expect(
      loyersNonPayesImmobilier(echeances, [
        {'id': 'c', 'date_cloture': '2026-06-30'},
      ]),
      100,
    );
  });

  test('tous les jours sans contrat comptent, même à venir', () {
    expect(perte([]), 310000 * 12);
    // Mars, sans perdre un jour au changement d'heure.
    expect(
      perte([
        contrat('2026-01-01', '2026-02-28'),
        contrat('2026-04-01', '2027-04-01'),
      ]),
      310000,
    );
  });

  test('aucune perte quand l’année est entièrement couverte', () {
    // La résiliation recouverte par un nouveau contrat ne coûte rien.
    expect(
      perte([
        contrat('2025-10-01', '2026-12-31', cloture: '2026-06-30'),
        contrat('2026-07-01', '2027-01-01'),
      ]),
      0,
    );
  });

  test('après une résiliation, la perte court jusqu’à la fin de période', () {
    expect(
      perte([contrat('2026-01-01', '2026-12-31', cloture: '2026-02-28')]),
      310000 * 10,
    );
  });
}
