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
}
