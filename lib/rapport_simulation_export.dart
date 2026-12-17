import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'app.dart';
import 'montants.dart';
import 'police_pdf.dart';
import 'xlsx_export.dart';

class LigneRapportSimulation {
  const LigneRapportSimulation({
    required this.produit,
    required this.partCible,
    required this.quantite,
    required this.parSemaine,
    required this.aCommander,
    this.fournisseurId,
    this.fournisseurNom,
    this.deviseAchat,
    this.prixAchatUsd,
    this.tauxUsd,
  });

  final Produit produit;
  final int partCible;
  final int quantite;
  final double parSemaine;
  final int aCommander;
  final String? fournisseurId;
  final String? fournisseurNom;
  final String? deviseAchat;
  final double? prixAchatUsd;
  final String? tauxUsd;

  int get parSemaineArrondi => parSemaine.ceil();

  String get achatAffiche => switch (deviseAchat) {
    'USD' when prixAchatUsd != null => '${formaterUsd(prixAchatUsd!)} USD',
    'USD' => 'Prix USD manquant',
    'FCFA' => '${produit.prixAchat} FCFA',
    _ => 'Devise fournisseur inconnue',
  };

  int get coutAchat => produit.prixAchat * aCommander;
  int get revenuPrevu => produit.prixVente * quantite;

  BigInt? get coutAchatUsdMicros => deviseAchat == 'USD' && prixAchatUsd != null
      ? decimalEnMicros(formaterUsd(prixAchatUsd!)) * BigInt.from(aCommander)
      : null;

  String get coutAchatAffiche {
    return switch (deviseAchat) {
      'FCFA' => '$coutAchat FCFA',
      'USD' when coutAchatUsdMicros != null =>
        '${_formaterUsdMicros(coutAchatUsdMicros!)} USD',
      'USD' => 'Prix USD manquant',
      _ => 'Devise fournisseur inconnue',
    };
  }
}

String _formaterUsdMicros(BigInt micros) {
  final texte = formaterMicros(micros);
  final decimales = texte.contains('.') ? texte.split('.').last.length : 0;
  if (decimales == 0) return '$texte.00';
  if (decimales == 1) return '${texte}0';
  return texte;
}

String formaterTotalAchat(
  BigInt usdMicros,
  int fcfa, {
  bool inclureUsd = false,
  bool inclureFcfa = false,
}) {
  final parties = <String>[
    if (inclureUsd || usdMicros != BigInt.zero)
      '${_formaterUsdMicros(usdMicros)} USD',
    if (inclureFcfa || fcfa != 0) '$fcfa FCFA',
  ];
  return parties.isEmpty
      ? 'Devise fournisseur indisponible'
      : parties.join(' + ');
}

String totalAchatAffiche(Iterable<LigneRapportSimulation> lignes) {
  var usd = BigInt.zero;
  var fcfa = 0;
  var incomplet = false;
  var inclureUsd = false;
  var inclureFcfa = false;
  for (final ligne in lignes) {
    final micros = ligne.coutAchatUsdMicros;
    if (ligne.deviseAchat == 'FCFA') {
      inclureFcfa = true;
      fcfa += ligne.coutAchat;
    } else if (micros != null) {
      inclureUsd = true;
      usd += micros;
    } else if (ligne.deviseAchat == 'USD') {
      inclureUsd = true;
      if (ligne.aCommander > 0) incomplet = true;
    } else if (ligne.aCommander > 0) {
      incomplet = true;
    }
  }
  final total = formaterTotalAchat(
    usd,
    fcfa,
    inclureUsd: inclureUsd,
    inclureFcfa: inclureFcfa,
  );
  return incomplet ? '$total (incomplet : prix ou devise manquant)' : total;
}

class GroupeSimulation {
  GroupeSimulation(this.nom);
  final String nom;
  final lignes = <LigneRapportSimulation>[];
}

List<GroupeSimulation> grouperSimulation(List<LigneRapportSimulation> lignes) {
  final groupes = <String, GroupeSimulation>{};
  for (final ligne in lignes) {
    final nom = ligne.fournisseurNom?.trim();
    final renseigne = nom != null && nom.isNotEmpty;
    final cle = renseigne ? 'id:${ligne.fournisseurId ?? nom}' : 'absent:';
    groupes
        .putIfAbsent(
          cle,
          () => GroupeSimulation(renseigne ? nom : 'Fournisseur non renseigné'),
        )
        .lignes
        .add(ligne);
  }
  return groupes.values.toList()
    ..sort((a, b) => a.nom.toLowerCase().compareTo(b.nom.toLowerCase()));
}

const _entetes = [
  'Image',
  'Article',
  'Code-barres',
  'Part cible (FCFA)',
  'Achat / unité (devise fournisseur)',
  'Vente / unité (FCFA)',
  'Coût achat (devise fournisseur)',
  'Revenu prévu (FCFA)',
  'À vendre',
  'Par semaine',
  'Stock',
  'À commander',
];

List<Object?> _valeurs(LigneRapportSimulation ligne) => [
  '',
  ligne.produit.nom,
  ligne.produit.code,
  ligne.partCible,
  ligne.achatAffiche,
  ligne.produit.prixVente,
  ligne.coutAchatAffiche,
  ligne.revenuPrevu,
  ligne.quantite,
  ligne.parSemaineArrondi,
  ligne.produit.stock,
  ligne.aCommander,
];

List<Object?> _ligneVide(String texte) => [
  '',
  texte,
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
  '',
];

Uint8List creerExcelSimulation({
  required List<LigneRapportSimulation> lignes,
  required Map<String, Uint8List> images,
  required int cible,
  required String debut,
  required String fin,
}) {
  final rows = <List<Object?>>[
    _ligneVide('Objectif : $cible FCFA | Période : $debut au $fin'),
  ];
  final photos = <XlsxEmbeddedImage>[];
  for (final groupe in grouperSimulation(lignes)) {
    rows.add(_ligneVide('Fournisseur : ${groupe.nom}'));
    for (final ligne in groupe.lignes) {
      final bytes = images[ligne.produit.code];
      if (bytes != null) {
        photos.add(
          XlsxEmbeddedImage(
            rowIndex: rows.length,
            bytes: bytes,
            extension: 'jpg',
          ),
        );
      }
      rows.add(_valeurs(ligne));
    }
  }
  rows.add([
    '',
    'TOTAL',
    '',
    lignes.fold<int>(0, (v, l) => v + l.partCible),
    '',
    '',
    totalAchatAffiche(lignes),
    lignes.fold<int>(0, (v, l) => v + l.revenuPrevu),
    lignes.fold<int>(0, (v, l) => v + l.quantite),
    '',
    '',
    lignes.fold<int>(0, (v, l) => v + l.aCommander),
  ]);
  return creerClasseurExcel(headers: _entetes, rows: rows, images: photos);
}

Future<Uint8List> creerPdfSimulation({
  required List<LigneRapportSimulation> lignes,
  required Map<String, Uint8List> images,
  required int cible,
  required String debut,
  required String fin,
  String? comparaison,
}) async {
  final font = await chargerPolicePdf();
  final document = pw.Document(
    theme: pw.ThemeData.withFont(base: font, bold: font),
  );
  final groupes = grouperSimulation(lignes);
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4.landscape,
      maxPages: 1000,
      build: (_) => [
        pw.Text(
          'DIVINA LLC — RAPPORT DE SIMULATION',
          style: const pw.TextStyle(fontSize: 18),
        ),
        pw.SizedBox(height: 8),
        pw.Text('Objectif : $cible FCFA · Période : $debut au $fin'),
        pw.Text(
          'À vendre : ${lignes.fold<int>(0, (v, l) => v + l.quantite)} · '
          'Coût achat : ${totalAchatAffiche(lignes)} · '
          'Revenu prévu : ${lignes.fold<int>(0, (v, l) => v + l.revenuPrevu)} FCFA · '
          'À commander : ${lignes.fold<int>(0, (v, l) => v + l.aCommander)}',
        ),
        for (final groupe in groupes) ...[
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 12, bottom: 4),
            child: pw.Text(
              'Fournisseur : ${groupe.nom}',
              style: const pw.TextStyle(fontSize: 12),
            ),
          ),
          pw.TableHelper.fromTextArray(
            headers: _entetes,
            data: groupe.lignes.map((ligne) {
              final valeurs = _valeurs(ligne);
              final bytes = images[ligne.produit.code];
              valeurs[0] = bytes == null
                  ? ''
                  : pw.Image(
                      pw.MemoryImage(bytes),
                      width: 40,
                      height: 40,
                      fit: pw.BoxFit.contain,
                    );
              return valeurs;
            }).toList(),
            headerStyle: const pw.TextStyle(fontSize: 7),
            cellStyle: const pw.TextStyle(fontSize: 7),
            cellAlignment: pw.Alignment.centerLeft,
            defaultColumnWidth: const pw.FlexColumnWidth(),
            columnWidths: const {
              1: pw.FlexColumnWidth(2),
              2: pw.FlexColumnWidth(1.5),
            },
          ),
        ],
        if (comparaison != null)
          pw.Padding(
            padding: const pw.EdgeInsets.only(top: 14),
            child: pw.Text(comparaison),
          ),
      ],
    ),
  );
  return document.save();
}
