import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:image/image.dart' as image;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'app.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

Future<Map<String, pw.MemoryImage>> chargerPhotosEtiquettes(
  Iterable<Produit> produits,
) async {
  final photos = <String, pw.MemoryImage>{};
  for (final produit in produits) {
    final chemin = produit.imageUrl?.trim();
    if (chemin == null || chemin.isEmpty || photos.containsKey(produit.code)) {
      continue;
    }
    photos[produit.code] = await chargerPhotoPourPdf(chemin, produit.nom);
  }
  return photos;
}

Future<pw.MemoryImage> chargerPhotoPourPdf(String chemin, String nom) async {
  try {
    final octets = await chargerOctetsPhoto(chemin);
    final decoded = image.decodeImage(octets);
    if (decoded == null) throw const FormatException('Image invalide.');
    final reduite = decoded.width > 256 || decoded.height > 256
        ? image.copyResize(
            decoded,
            width: decoded.width >= decoded.height ? 256 : null,
            height: decoded.height > decoded.width ? 256 : null,
          )
        : decoded;
    return pw.MemoryImage(Uint8List.fromList(image.encodeJpg(reduite)));
  } catch (error) {
    throw StateError('Photo de $nom : ${texteErreur(error)}');
  }
}

Future<Uint8List> chargerOctetsPhoto(String chemin) async {
  final uri = Uri.tryParse(chemin);
  if (uri != null && uri.hasScheme) {
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw const FormatException('Adresse de photo non prise en charge.');
    }
    final reponse = await http.get(uri).timeout(const Duration(seconds: 30));
    if (reponse.statusCode != 200) {
      throw StateError('HTTP ${reponse.statusCode}');
    }
    return reponse.bodyBytes;
  }
  return Supa.telechargerImage(chemin).timeout(const Duration(seconds: 30));
}

pw.Widget contenuCodeBarresAvecPhoto(
  String nom,
  String code,
  pw.ImageProvider photo, {
  required double largeur,
  required double hauteur,
}) => pw.SizedBox(
  width: largeur,
  height: hauteur,
  child: pw.Column(
    mainAxisAlignment: pw.MainAxisAlignment.center,
    children: [
      pw.SizedBox(
        height: 12 * PdfPageFormat.mm,
        child: pw.Row(
          children: [
            pw.SizedBox(
              width: 16 * PdfPageFormat.mm,
              child: pw.Image(photo, fit: pw.BoxFit.contain),
            ),
            pw.SizedBox(width: 2 * PdfPageFormat.mm),
            pw.Expanded(
              child: pw.Text(
                nom,
                maxLines: 2,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(
                  fontSize: 8,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
      pw.SizedBox(height: 1 * PdfPageFormat.mm),
      pw.BarcodeWidget(
        barcode: pw.Barcode.code128(),
        data: code,
        width: largeur,
        height: 12 * PdfPageFormat.mm,
        drawText: false,
      ),
      pw.Text(code, style: const pw.TextStyle(fontSize: 8)),
    ],
  ),
);

Future<PdfPageFormat?> chargerFormatEtiquettes({String? groupeId}) async {
  final valeurs = await Supa.getFormatEtiquettes(groupeId: groupeId);
  final largeur = valeurs['largeur_mm'];
  final hauteur = valeurs['hauteur_mm'];
  if (largeur == null && hauteur == null) return null;
  if (largeur is! num ||
      hauteur is! num ||
      !largeur.isFinite ||
      !hauteur.isFinite ||
      largeur <= 2 ||
      hauteur <= 2) {
    throw const FormatException(
      'Le format enregistré des étiquettes est invalide.',
    );
  }
  return PdfPageFormat(
    largeur.toDouble() * PdfPageFormat.mm,
    hauteur.toDouble() * PdfPageFormat.mm,
  );
}

pw.Page pageEtiquettePersonnalisee(PdfPageFormat format, pw.Widget contenu) {
  return pw.Page(
    pageFormat: format,
    margin: const pw.EdgeInsets.all(PdfPageFormat.mm),
    build: (_) => pw.Center(
      child: pw.FittedBox(
        child: pw.SizedBox(
          width: 54 * PdfPageFormat.mm,
          height: 34 * PdfPageFormat.mm,
          child: contenu,
        ),
      ),
    ),
  );
}

pw.Page pageEtiquetteA4(pw.Widget contenu) => pw.Page(
  pageFormat: PdfPageFormat.a4,
  build: (_) => pw.Center(
    child: pw.SizedBox(
      width: 54 * PdfPageFormat.mm,
      height: 34 * PdfPageFormat.mm,
      child: contenu,
    ),
  ),
);

pw.Page pageCodeBarres(
  String nom,
  String code,
  PdfPageFormat? format, {
  pw.ImageProvider? photo,
}) {
  pw.Widget contenu() => photo != null
      ? contenuCodeBarresAvecPhoto(
          nom,
          code,
          photo,
          largeur: 54 * PdfPageFormat.mm,
          hauteur: 32 * PdfPageFormat.mm,
        )
      : pw.Column(
          mainAxisAlignment: pw.MainAxisAlignment.center,
          children: [
            pw.Text(
              nom,
              maxLines: 2,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 4),
            pw.BarcodeWidget(
              barcode: pw.Barcode.code128(),
              data: code,
              width: 48 * PdfPageFormat.mm,
              height: 18 * PdfPageFormat.mm,
            ),
            pw.Text(code),
          ],
        );
  if (format != null) return pageEtiquettePersonnalisee(format, contenu());
  return pageEtiquetteA4(contenu());
}
