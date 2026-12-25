import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'etiquettes_pdf.dart';
import 'police_pdf.dart';
import 'supabase_service.dart';
import 'heure_cameroun.dart';

Future<void> imprimerFactureVente(
  String commandeId, {
  required void Function(String) avertir,
  required bool afficherTelephone,
}) async {
  final facture = await Supa.getFactureCommandeVente(commandeId);
  final commande = facture['commande'];
  final lignes = facture['lignes'];
  if (commande is! Map || lignes is! List) {
    throw const FormatException('Les données du reçu sont invalides.');
  }
  final valeurs = Map<String, dynamic>.from(commande);
  final articles = <Map<String, dynamic>>[];
  for (final ligne in lignes) {
    if (ligne is! Map) {
      throw const FormatException('Article de reçu invalide.');
    }
    articles.add(Map<String, dynamic>.from(ligne));
  }
  final photos = <String, pw.MemoryImage>{};
  final indisponibles = <String>{};
  for (final ligne in articles) {
    final chemin = ligne['image_produit_url'];
    if (chemin == null || chemin == '') continue;
    if (chemin is! String) {
      throw const FormatException('Photo de reçu invalide.');
    }
    if (photos.containsKey(chemin) || indisponibles.contains(chemin)) continue;
    try {
      photos[chemin] = await chargerPhotoPourPdf(
        chemin,
        ligne['produit']?.toString() ?? 'article',
      );
    } on StateError catch (error) {
      indisponibles.add(chemin);
      avertir('${error.message}. Le reçu indiquera « Photo indisponible ».');
    }
  }
  final bytes = await genererFactureVentePdf(
    commande: valeurs,
    lignes: articles,
    emission: DateTime.now(),
    photos: photos,
    afficherTelephone: afficherTelephone,
  );
  await Printing.layoutPdf(
    name: 'recu-${valeurs['reference']}.pdf',
    format: PdfPageFormat.a4,
    onLayout: (_) async => bytes,
  );
}

Future<Uint8List> genererFactureVentePdf({
  required Map<String, dynamic> commande,
  required List<Map<String, dynamic>> lignes,
  required DateTime emission,
  Map<String, pw.MemoryImage> photos = const {},
  bool afficherTelephone = false,
}) => _genererFactureVentePdf(
  commande: commande,
  lignes: lignes,
  emission: emission,
  photos: photos,
  afficherTelephone: afficherTelephone,
);

Future<Uint8List> genererRecuPublicPdf({
  required Map<String, dynamic> commande,
  required List<Map<String, dynamic>> lignes,
  required String statutAffiche,
  required DateTime emission,
  Map<String, pw.MemoryImage> photos = const {},
}) {
  if (statutAffiche.trim().isEmpty) {
    throw const FormatException('Statut de commande manquant.');
  }
  return _genererFactureVentePdf(
    commande: {
      'reference': commande['reference'],
      'cree_le': commande['cree_le'],
      'montant_marchandise': commande['montant_reel_encaisse'],
      'frais_livraison': commande['frais_livraison'],
      'total': commande['total_reel_encaisse'],
    },
    lignes: [
      for (final ligne in lignes)
        {
          'produit': ligne['produit'],
          'image_produit_url': ligne['image_produit_url'],
          'quantite': ligne['quantite'],
          'prix_unitaire': ligne['prix_recu_client'],
          'total': ligne['total_recu_client'],
        },
    ],
    emission: emission,
    photos: photos,
    statutPublic: statutAffiche.trim(),
  );
}

Future<Uint8List> _genererFactureVentePdf({
  required Map<String, dynamic> commande,
  required List<Map<String, dynamic>> lignes,
  required DateTime emission,
  required Map<String, pw.MemoryImage> photos,
  bool afficherTelephone = false,
  String? statutPublic,
}) async {
  String texte(Map<String, dynamic> source, String cle) {
    final valeur = source[cle];
    if (valeur is! String || valeur.trim().isEmpty) {
      throw FormatException('Information manquante pour le reçu : $cle.');
    }
    return valeur.trim();
  }

  int montant(Map<String, dynamic> source, String cle) {
    final valeur = source[cle];
    if (valeur is! int || valeur < 0) {
      throw FormatException('Montant invalide pour le reçu : $cle.');
    }
    return valeur;
  }

  int montantAvecRepli(
    Map<String, dynamic> source,
    String cle,
    String cleParDefaut,
  ) => montant(source, source[cle] == null ? cleParDefaut : cle);

  String date(DateTime valeur) {
    String deux(int n) => n.toString().padLeft(2, '0');
    final locale = heureCameroun(valeur);
    return '${deux(locale.day)}/${deux(locale.month)}/${locale.year}';
  }

  final reference = texte(commande, 'reference');
  final client = statutPublic == null ? texte(commande, 'client') : null;
  final adresse = statutPublic == null
      ? texte(commande, 'adresse_livraison')
      : null;
  final creeLe = DateTime.tryParse(texte(commande, 'cree_le'));
  if (creeLe == null) throw const FormatException('Date de commande invalide.');
  if (lignes.isEmpty) throw const FormatException('La commande est vide.');
  final marchandise = montantAvecRepli(
    commande,
    'montant_reel_encaisse',
    'montant_marchandise',
  );
  final livraison = montant(commande, 'frais_livraison');
  final total = montantAvecRepli(commande, 'total_reel_encaisse', 'total');
  var somme = 0;
  final articles = <List<dynamic>>[];
  for (final ligne in lignes) {
    final quantite = montant(ligne, 'quantite');
    final prix = montantAvecRepli(ligne, 'prix_recu_client', 'prix_unitaire');
    final totalLigne = montantAvecRepli(ligne, 'total_recu_client', 'total');
    if (quantite == 0 || totalLigne != quantite * prix) {
      throw const FormatException('Montant d’article incohérent.');
    }
    somme += totalLigne;
    final chemin = ligne['image_produit_url'];
    if (chemin != null && chemin is! String) {
      throw const FormatException('Photo de reçu invalide.');
    }
    final photo = photos[chemin];
    articles.add([
      pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          if (photo != null)
            pw.SizedBox(
              width: 42,
              height: 42,
              child: pw.Image(photo, fit: pw.BoxFit.contain),
            )
          else if (chemin is String && chemin.isNotEmpty)
            pw.Text(
              'Photo indisponible',
              style: const pw.TextStyle(fontSize: 8),
            ),
          pw.Text(
            texte(ligne, 'produit'),
            style: const pw.TextStyle(fontSize: 9),
          ),
        ],
      ),
      if (statutPublic == null) texte(ligne, 'code'),
      '$quantite',
      '$prix FCFA',
      '$totalLigne FCFA',
    ]);
  }
  if (somme != marchandise || marchandise + livraison != total) {
    throw const FormatException('Totaux de commande incohérents.');
  }
  final telephone = commande['client_telephone'];
  if (telephone != null && telephone is! String) {
    throw const FormatException('Téléphone client invalide.');
  }
  final paiement = switch (commande['paiement']) {
    null => null,
    'ESPECES' => 'Espèces',
    'MOMO' => 'Mobile Money',
    'ORANGE_MONEY' => 'Orange Money',
    _ => throw const FormatException('Mode de paiement inconnu.'),
  };
  final police = await chargerPolicePdf();
  final document = pw.Document(
    title: 'Reçu $reference',
    theme: pw.ThemeData.withFont(base: police, bold: police),
  );
  const bleu = PdfColor.fromInt(0xff183153);
  const dore = PdfColor.fromInt(0xffb8892e);
  const gris = PdfColor.fromInt(0xfff2f5f8);
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(36),
      header: (_) => pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 12),
        decoration: const pw.BoxDecoration(
          border: pw.Border(bottom: pw.BorderSide(color: dore, width: 2)),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'DIVINA LLC',
              style: pw.TextStyle(fontSize: 20, color: bleu),
            ),
            pw.Text('REÇU', style: pw.TextStyle(fontSize: 22, color: bleu)),
          ],
        ),
      ),
      footer: (context) => pw.Align(
        alignment: pw.Alignment.centerRight,
        child: pw.Text(
          'Page ${context.pageNumber} / ${context.pagesCount}',
          style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
        ),
      ),
      build: (_) => [
        pw.SizedBox(height: 18),
        pw.Text('Référence commande : $reference'),
        pw.SizedBox(height: 8),
        pw.BarcodeWidget(
          barcode: pw.Barcode.code128(),
          data: reference,
          width: 220,
          height: 45,
          drawText: false,
        ),
        pw.SizedBox(width: 220, child: pw.Center(child: pw.Text(reference))),
        pw.Text('Date de commande : ${date(creeLe)}'),
        pw.Text('Date d’émission : ${date(emission)}'),
        if (statutPublic != null) pw.Text('Statut : $statutPublic'),
        if (statutPublic == null) ...[
          pw.SizedBox(height: 18),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.all(12),
            decoration: const pw.BoxDecoration(color: gris),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'CLIENT',
                  style: pw.TextStyle(color: bleu, fontSize: 12),
                ),
                pw.SizedBox(height: 5),
                pw.Text(client!),
                pw.Text('Adresse de livraison : $adresse'),
                if (afficherTelephone &&
                    telephone is String &&
                    telephone.trim().isNotEmpty)
                  pw.Text('Téléphone : ${telephone.trim()}'),
                if (paiement != null) pw.Text('Mode de paiement : $paiement'),
              ],
            ),
          ),
        ],
        pw.SizedBox(height: 20),
        pw.TableHelper.fromTextArray(
          headers: [
            'Article',
            if (statutPublic == null) 'Code',
            'Qté',
            'Prix unitaire',
            'Total',
          ],
          data: articles,
          headerDecoration: const pw.BoxDecoration(color: bleu),
          headerStyle: const pw.TextStyle(color: PdfColors.white, fontSize: 9),
          cellStyle: const pw.TextStyle(fontSize: 9),
          cellPadding: const pw.EdgeInsets.all(6),
          cellAlignments: statutPublic == null
              ? {
                  2: pw.Alignment.centerRight,
                  3: pw.Alignment.centerRight,
                  4: pw.Alignment.centerRight,
                }
              : {
                  1: pw.Alignment.centerRight,
                  2: pw.Alignment.centerRight,
                  3: pw.Alignment.centerRight,
                },
          columnWidths: statutPublic == null
              ? {
                  0: const pw.FlexColumnWidth(3),
                  1: const pw.FlexColumnWidth(2),
                  2: const pw.FlexColumnWidth(1),
                  3: const pw.FlexColumnWidth(2),
                  4: const pw.FlexColumnWidth(2),
                }
              : {
                  0: const pw.FlexColumnWidth(3),
                  1: const pw.FlexColumnWidth(1),
                  2: const pw.FlexColumnWidth(2),
                  3: const pw.FlexColumnWidth(2),
                },
        ),
        pw.SizedBox(height: 18),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text('Marchandise : $marchandise FCFA'),
              pw.Text('Livraison : $livraison FCFA'),
              pw.SizedBox(height: 7),
              pw.Text(
                'TOTAL : $total FCFA',
                style: pw.TextStyle(fontSize: 15, color: bleu),
              ),
            ],
          ),
        ),
        pw.SizedBox(height: 25),
        pw.Text(
          'Merci de votre confiance.',
          style: const pw.TextStyle(color: bleu),
        ),
      ],
    ),
  );
  return document.save();
}
