import 'package:divina_shopping/immobilier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('le statut suit le montant versé par rapport au solde', () {
    expect(statutSaisieFactureImmobiliere(100000, 0), 'Ouvert');
    expect(statutSaisieFactureImmobiliere(100000, 1000), 'Insuffisant');
    expect(statutSaisieFactureImmobiliere(100000, 100000), 'Payé');
    expect(statutSaisieFactureImmobiliere(100000, 120000), 'Payé');
  });

  test('le défilement suit les seuils de chaque catégorie et du total', () {
    expect(historiqueLocataireDefilable(5, 1, 1), isFalse);
    expect(historiqueLocataireDefilable(6, 0, 0), isTrue);
    expect(historiqueLocataireDefilable(0, 6, 0), isTrue);
    expect(historiqueLocataireDefilable(0, 0, 6), isTrue);
    expect(historiqueLocataireDefilable(3, 3, 2), isTrue);
  });
}
