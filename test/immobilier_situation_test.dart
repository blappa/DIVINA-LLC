import 'package:divina_shopping/immobilier_situation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('ne crée aucune ligne pour des échéances sans locataire actif', () {
    expect(
      construireSituationLocataires([], [
        {'locataire_id': 'ancien', 'jours_retard': 12},
      ]),
      isEmpty,
    );
  });

  test('affiche chaque locataire une fois et conserve son retard maximal', () {
    final lignes = construireSituationLocataires(
      [
        {'id': 'a', 'prenom': 'Anne'},
        {'id': 'b', 'prenom': 'Jean'},
      ],
      [
        {'locataire_id': 'a', 'jours_retard': 4},
        {'locataire_id': 'a', 'jours_retard': 12},
        {'locataire_id': 'ancien', 'jours_retard': 99},
      ],
    );
    expect(lignes.length, 2);
    expect(lignes[0]['jours_retard'], 12);
    expect(lignes[1]['jours_retard'], 0);
    expect(lignes[0]['prenom'], 'Anne');
  });

  test('utilise les échéances malgré un retard absent ou nul sur la fiche', () {
    final echeances = <Map<String, dynamic>>[
      {'locataire_id': 'a', 'jours_retard': 9},
      {'locataire_id': 'a', 'jours_retard': 39},
      {'locataire_id': 'b', 'jours_retard': 41},
      {'locataire_id': 'b', 'jours_retard': 11},
      {'locataire_id': 'autre', 'jours_retard': 400},
    ];
    final lignes = construireSituationLocataires([
      {'id': 'a'},
      {'id': 'b', 'jours_retard': 0},
    ], echeances);

    expect(lignes[0]['jours_retard'], 39);
    expect(lignes[1]['jours_retard'], 41);
    expect(lignes[0]['jours_retard'], joursRetardLocataire('a', echeances));
    expect(lignes[1]['jours_retard'], joursRetardLocataire('b', echeances));
  });

  test('revient à zéro sans échéance impayée du locataire', () {
    expect(joursRetardLocataire('a', []), 0);
    expect(joursRetardLocataire(null, []), 0);
    expect(
      joursRetardLocataire('a', [
        {'locataire_id': 'b', 'jours_retard': 41},
      ]),
      0,
    );
  });
}
