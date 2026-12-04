import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'supabase_service.dart';

Future<PdfPageFormat?> chargerFormatEtiquettes() async {
  final valeurs = await Supa.getFormatEtiquettes();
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

pw.Page pageCodeBarres(String nom, String code, PdfPageFormat? format) {
  pw.Widget contenu() => pw.Column(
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
