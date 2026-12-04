import 'app.dart';
import 'montants.dart';

String prixAchatAffiche(Produit produit) {
  if (produit.localisationFournisseur == 'ETRANGER') {
    final usd = produit.prixAchatUsd;
    return usd == null
        ? '${produit.prixAchat} FCFA (prix USD manquant)'
        : '${formaterUsd(usd)} USD';
  }
  if (produit.localisationFournisseur == 'CAMEROUN') {
    return '${produit.prixAchat} FCFA';
  }
  return '${produit.prixAchat} FCFA (localisation inconnue)';
}

String? validerPrixFournisseur(String? valeur, String? localisation) {
  final montant = normaliserDecimal(valeur ?? '', positif: false);
  if (montant == null) return 'Prix d’achat invalide.';
  if (localisation != 'ETRANGER') {
    final entier = int.tryParse(montant);
    if (entier == null || entier > 2147483647) {
      return 'Saisissez un montant FCFA entier valide.';
    }
  }
  return null;
}
