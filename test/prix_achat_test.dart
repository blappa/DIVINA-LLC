import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/prix_achat.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'affiche la devise du fournisseur et indique les données manquantes',
    () {
      final produit = Produit(
        '1',
        'Article',
        900,
        0,
        '',
        600,
        prixAchatUsd: 1.25,
        localisationFournisseur: 'ETRANGER',
      );
      expect(prixAchatAffiche(produit), '1.25 USD');
      produit.prixAchatUsd = null;
      expect(prixAchatAffiche(produit), '600 FCFA (prix USD manquant)');
      produit.localisationFournisseur = 'CAMEROUN';
      expect(prixAchatAffiche(produit), '600 FCFA');
      produit.localisationFournisseur = null;
      expect(prixAchatAffiche(produit), '600 FCFA (localisation inconnue)');
    },
  );

  test('accepte les décimales USD et exige des FCFA entiers', () {
    expect(validerPrixFournisseur('1,234567', 'ETRANGER'), isNull);
    expect(validerPrixFournisseur('1,2345678', 'ETRANGER'), isNotNull);
    expect(validerPrixFournisseur('1,5', 'CAMEROUN'), isNotNull);
    expect(validerPrixFournisseur('2147483648', null), isNotNull);
    expect(validerPrixFournisseur('600', null), isNull);
  });
}
