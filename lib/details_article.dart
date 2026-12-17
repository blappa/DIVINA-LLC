import 'package:flutter/material.dart';

import 'app.dart';
import 'prix_achat.dart';

Produit? produitCatalogueParCode(String? code) {
  if (code == null) return null;
  for (final produit in Donnees.produits) {
    if (produit.code == code) return produit;
  }
  return null;
}

class DetailsArticle extends StatelessWidget {
  const DetailsArticle({
    super.key,
    required this.produit,
    required this.role,
    this.quantite,
    this.afficherStock = true,
    this.afficherPrixAchat = true,
  });

  final Produit produit;
  final String role;
  final int? quantite;
  final bool afficherStock;
  final bool afficherPrixAchat;

  @override
  Widget build(BuildContext context) => Text(
    [
      if (quantite != null) 'Quantité : $quantite',
      if (afficherStock) 'Stock : ${produit.stock}',
      if (afficherPrixAchat && role.toUpperCase().startsWith('PROPRI'))
        'Achat : ${prixAchatAffiche(produit)}',
      'Vente : ${produit.prixVente} FCFA',
    ].join(' · '),
    style: TextStyle(fontSize: 12, color: Colors.grey.shade700),
  );
}
