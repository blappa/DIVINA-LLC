import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:image/image.dart' as image;

import 'app.dart';
import 'etiquettes_pdf.dart';
import 'messages_erreur.dart';
import 'prix_achat.dart';
import 'xlsx_export.dart';

enum ChampExportArticle {
  photo('Photo principale'),
  code('Code-barres'),
  nom('Nom'),
  quantite('Quantité'),
  prixVente('Prix de vente (FCFA)'),
  prixAchat('Prix d’achat'),
  fournisseur('Fournisseur'),
  categorie('Catégorie'),
  groupe('Groupe');

  const ChampExportArticle(this.libelle);
  final String libelle;
}

Uint8List miniaturePhotoExport(Uint8List bytes) {
  final decoded = image.decodeImage(bytes);
  if (decoded == null) throw const FormatException('Image invalide.');
  final reduite = decoded.width > 256 || decoded.height > 256
      ? image.copyResize(
          decoded,
          width: decoded.width >= decoded.height ? 256 : null,
          height: decoded.height > decoded.width ? 256 : null,
        )
      : decoded;
  return Uint8List.fromList(image.encodePng(reduite));
}

({String original, String miniature}) empreintesPhotoCatalogue(
  Uint8List bytes,
) => (
  original: sha256.convert(bytes).toString(),
  miniature: sha256.convert(miniaturePhotoExport(bytes)).toString(),
);

Future<Uint8List> creerExcelArticlesStock(
  List<Produit> produits,
  Set<ChampExportArticle> selection, {
  Future<Uint8List> Function(String)? chargerPhoto,
  Map<String, String> groupesParCode = const {},
}) async {
  final champs = ChampExportArticle.values.where(selection.contains).toList();
  if (champs.isEmpty) throw ArgumentError('Sélectionnez au moins un champ.');
  final images = <XlsxEmbeddedImage>[];
  final rows = <List<Object?>>[];
  for (final produit in produits) {
    final chemin = produit.imageUrl?.trim();
    if (selection.contains(ChampExportArticle.photo) &&
        chemin != null &&
        chemin.isNotEmpty) {
      try {
        final bytes = await (chargerPhoto ?? chargerOctetsPhoto)(chemin);
        final miniature = miniaturePhotoExport(bytes);
        images.add(
          XlsxEmbeddedImage(
            rowIndex: rows.length,
            bytes: miniature,
            extension: 'png',
            empreinte: sha256.convert(miniature).toString(),
            identifiant:
                RegExp(
                  r'^articles/(galerie|import)/[a-zA-Z0-9_-]+\.(jpg|jpeg|png|webp)$',
                ).hasMatch(chemin)
                ? chemin
                : null,
          ),
        );
      } catch (error) {
        throw StateError('Photo de ${produit.nom} : ${texteErreur(error)}');
      }
    }
    rows.add([
      for (final champ in champs)
        switch (champ) {
          ChampExportArticle.photo => '',
          ChampExportArticle.code => produit.code,
          ChampExportArticle.nom => produit.nom,
          ChampExportArticle.quantite => produit.stock,
          ChampExportArticle.prixVente => produit.prixVente,
          ChampExportArticle.prixAchat =>
            produit.localisationFournisseur == 'CAMEROUN' ||
                    (produit.localisationFournisseur == 'ETRANGER' &&
                        produit.prixAchatUsd != null)
                ? prixAchatAffiche(produit)
                : '',
          ChampExportArticle.fournisseur => produit.fournisseur ?? '',
          ChampExportArticle.categorie => produit.categorie,
          ChampExportArticle.groupe => groupesParCode[produit.code] ?? '',
        },
    ]);
  }
  return creerClasseurExcel(
    headers: [for (final champ in champs) champ.libelle],
    rows: rows,
    images: images,
    nomFeuille: 'Articles & stock',
    ancrerImagesSurUneCellule: true,
  );
}
