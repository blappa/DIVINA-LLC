import 'package:flutter/material.dart';

import 'article_image.dart';

Future<String?> choisirLigneScannee(
  BuildContext context, {
  required List<Map<String, dynamic>> lignes,
  required String champPhoto,
  required String champTraite,
  required String champQuantite,
  String? photoParDefaut,
}) {
  for (final ligne in lignes) {
    if (ligne['id'] is! String || (ligne['id'] as String).isEmpty) {
      throw const FormatException('Identifiant de ligne de commande manquant.');
    }
  }
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Choisir la photo de l’article'),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            for (final ligne in lignes)
              ListTile(
                leading: ArticleImage(
                  chemin: ligne[champPhoto]?.toString() ?? photoParDefaut,
                  code: ligne['code']?.toString(),
                  conserverPhotoHistorique: true,
                ),
                title: Text(ligne['produit'].toString()),
                subtitle: Text(
                  '${ligne[champTraite]}/${ligne[champQuantite]} traité(s)',
                ),
                onTap: () => Navigator.pop(context, ligne['id'] as String),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ANNULER'),
        ),
      ],
    ),
  );
}
