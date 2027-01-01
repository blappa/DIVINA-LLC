import 'package:divina_shopping/immobilier_paiements.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Map<String, dynamic> facture({int paye = 16000}) => {
    'id': 'facture',
    'locataire_id': 'locataire',
    'type_contrat': true,
    'montant_paye': paye,
    'reference': 'F-ABCD',
    'echeance_id': 'echeance',
    'date_limite': '2026-10-02',
  };
  Map<String, dynamic> paiement({String? factureId, String? echeance}) => {
    'id': 'paiement',
    'locataire_id': 'locataire',
    'sens': 'ENTREE',
    'montant': 16000,
    'facture_id': factureId,
    'echeance_id': echeance,
  };
  int total(List<Map<String, dynamic>> lignes) => lignes.fold(
    0,
    (somme, ligne) =>
        somme +
        switch (ligne['sens']) {
          'ENTREE' => ligne['montant'] as int,
          'SORTIE' => -(ligne['montant'] as int),
          _ => 0,
        },
  );

  test('une facture réglée est incluse dans le total', () {
    final lignes = inclureFacturesContratDansPaiements([], [facture()]);
    expect(lignes.single['facture_id'], 'facture');
    expect(total(lignes), 16000);
  });
  for (final lien in ['facture', 'echeance']) {
    test('le paiement lié par $lien est compté une seule fois', () {
      final original = paiement(
        factureId: lien == 'facture' ? 'facture' : null,
        echeance: lien == 'echeance' ? 'echeance' : null,
      );
      final lignes = inclureFacturesContratDansPaiements(
        [original],
        [facture()],
      );
      expect(lignes.length, 1);
      expect(lignes.single['facture_type_contrat'], true);
      expect(total(lignes), 16000);
      expect(original.containsKey('facture_type_contrat'), false);
    });
  }
  test('une facture non payée reste visible sans augmenter le total', () {
    final lignes = inclureFacturesContratDansPaiements([], [facture(paye: 0)]);
    expect(lignes.single['sens'], 'NEUTRE');
    expect(total(lignes), 0);
  });
  test('un paiement partiel complète seulement la part non représentée', () {
    final lignes = inclureFacturesContratDansPaiements(
      [
        {...paiement(factureId: 'facture'), 'montant': 6000},
      ],
      [facture()],
    );
    expect(lignes.length, 2);
    expect(total(lignes), 16000);
  });
  test('une imputation de caution ne crée pas de nouvel encaissement', () {
    final lignes = inclureFacturesContratDansPaiements([], [
      {...facture(), 'montant_caution_impute': 16000},
    ]);
    expect(total(lignes), 0);
  });
  test(
    'une facture prise en charge par Divina ne gonfle pas le total locataire',
    () {
      final lignes = inclureFacturesContratDansPaiements([], [
        {
          ...facture(),
          'payeur': 'DIVINA_LLC',
          'montant_pris_en_charge_divina': 16000,
        },
      ]);
      expect(lignes.single['sens'], 'NEUTRE');
      expect(total(lignes), 0);
    },
  );
  test('les factures archivées et les autres locataires sont exclus', () {
    final lignes = inclureFacturesContratDansPaiements([], [
      {...facture(), 'archive': true},
      {...facture(), 'locataire_id': 'autre'},
    ], locataireId: 'locataire');
    expect(lignes, isEmpty);
  });
  test('le remboursement de caution reste déduit du total', () {
    final lignes = inclureFacturesContratDansPaiements(
      [
        {'sens': 'SORTIE', 'nature': 'REMBOURSEMENT_CAUTION', 'montant': 6000},
      ],
      [facture()],
    );
    expect(total(lignes), 10000);
  });
}
