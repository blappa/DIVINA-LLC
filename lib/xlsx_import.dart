import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'montants.dart';

class ProduitExcel {
  const ProduitExcel({
    required this.nom,
    required this.quantite,
    required this.prixAchatUsd,
    this.image,
    this.extensionImage,
    this.identifiantImage,
    this.code,
    this.champs,
  });

  final String nom;
  final int quantite;
  final String prixAchatUsd;
  final Uint8List? image;
  final String? extensionImage;
  final String? identifiantImage;
  final String? code;
  final Map<String, Object?>? champs;
}

List<ProduitExcel> lireProduitsExcel(
  Uint8List bytes, {
  String? devise = 'USD',
  bool miseAJour = false,
  bool lireImages = true,
}) {
  final archive = ZipDecoder().decodeBytes(bytes);
  XmlDocument document(String path) {
    final file = archive.files.where((item) => item.name == path);
    if (file.isEmpty) throw FormatException('Fichier Excel manquant : $path');
    return XmlDocument.parse(utf8.decode(file.first.content as List<int>));
  }

  String resolvePath(String base, String target) {
    final pieces = <String>[];
    final combined = target.startsWith('/')
        ? target.substring(1)
        : '$base/$target';
    for (final piece in combined.split('/')) {
      if (piece.isEmpty || piece == '.') continue;
      if (piece == '..') {
        if (pieces.isNotEmpty) pieces.removeLast();
      } else {
        pieces.add(piece);
      }
    }
    return pieces.join('/');
  }

  Map<String, String> relations(String path) {
    final slash = path.lastIndexOf('/');
    final directory = slash < 0 ? '' : path.substring(0, slash);
    final fileName = slash < 0 ? path : path.substring(slash + 1);
    final relsPath = directory.isEmpty
        ? '_rels/$fileName.rels'
        : '$directory/_rels/$fileName.rels';
    final relFiles = archive.files.where((item) => item.name == relsPath);
    if (relFiles.isEmpty) return {};
    final relDocument = XmlDocument.parse(
      utf8.decode(relFiles.first.content as List<int>),
    );
    return {
      for (final relation in relDocument.rootElement.childElements)
        if (relation.getAttribute('Id') != null &&
            relation.getAttribute('Target') != null)
          relation.getAttribute('Id')!: resolvePath(
            directory,
            relation.getAttribute('Target')!,
          ),
    };
  }

  final workbook = document('xl/workbook.xml');
  final sheet = workbook.rootElement.findAllElements('sheet').firstOrNull;
  if (sheet == null) throw const FormatException('Aucune feuille Excel.');
  final sheetRelation = sheet.getAttribute(
    'id',
    namespaceUri:
        'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
  );
  if (sheetRelation == null) {
    throw const FormatException('La première feuille Excel est invalide.');
  }
  final workbookRelations = relations('xl/workbook.xml');
  final sheetPath = workbookRelations[sheetRelation];
  if (sheetPath == null) {
    throw const FormatException('Fichier de feuille Excel introuvable.');
  }
  final worksheet = document(sheetPath);

  final shared = archive.files.where(
    (item) => item.name == 'xl/sharedStrings.xml',
  );
  final sharedStrings = shared.isEmpty
      ? const <String>[]
      : XmlDocument.parse(utf8.decode(shared.first.content as List<int>))
            .rootElement
            .findAllElements('si')
            .map(
              (item) => item
                  .findAllElements('t')
                  .map((text) => text.innerText)
                  .join(),
            )
            .toList();

  int columnIndex(String reference) {
    var index = 0;
    for (final char
        in reference.replaceAll(RegExp(r'[^A-Za-z]'), '').split('')) {
      index = index * 26 + char.toUpperCase().codeUnitAt(0) - 64;
    }
    return index - 1;
  }

  String cellText(XmlElement cell) {
    final type = cell.getAttribute('t');
    if (type == 'inlineStr') {
      return cell.findAllElements('t').map((item) => item.innerText).join();
    }
    final values = cell.findElements('v');
    if (values.isEmpty) return '';
    final value = values.first.innerText;
    if (type == 's') {
      final index = int.tryParse(value);
      if (index == null || index < 0 || index >= sharedStrings.length) {
        throw const FormatException('Référence de texte Excel invalide.');
      }
      return sharedStrings[index];
    }
    return value;
  }

  final sheetRows = worksheet.rootElement.findAllElements('row').map((row) {
    final rowNumber = int.tryParse(row.getAttribute('r') ?? '');
    if (rowNumber == null) {
      throw const FormatException('Une ligne du fichier Excel est invalide.');
    }
    final cells = <int, String>{};
    final numericColumns = <int>{};
    for (final cell in row.childElements.where(
      (element) => element.name.local == 'c',
    )) {
      final reference = cell.getAttribute('r');
      if (reference == null) continue;
      final index = columnIndex(reference);
      cells[index] = cellText(cell);
      if (cell.getAttribute('t') == null || cell.getAttribute('t') == 'n') {
        numericColumns.add(index);
      }
    }
    return (number: rowNumber, cells: cells, numericColumns: numericColumns);
  }).toList();

  String normalize(String value) => value
      .trim()
      .toLowerCase()
      .replaceAll('é', 'e')
      .replaceAll('è', 'e')
      .replaceAll('ê', 'e')
      .replaceAll('à', 'a')
      .replaceAll('’', "'")
      .replaceAll(RegExp(r'[^a-z0-9]'), '');

  final headerRow = sheetRows.firstWhere(
    (row) => row.cells.values.any(
      (value) =>
          (miseAJour
                  ? const {
                      'codebarres',
                      'codebarre',
                      'barcode',
                      'code',
                      'nom',
                      'nomarticle',
                      'article',
                      'produit',
                      'description',
                      'descriptionarticle',
                    }
                  : const {
                      'nom',
                      'nomarticle',
                      'article',
                      'produit',
                      'description',
                      'descriptionarticle',
                    })
              .contains(normalize(value)),
    ),
    orElse: () => throw FormatException(
      miseAJour
          ? 'La ligne d’en-tête doit contenir « Nom » ou « Code-barres ».'
          : 'La ligne d’en-tête doit contenir « Nom ».',
    ),
  );
  final headerColumns = <String, List<int>>{};
  for (final entry in headerRow.cells.entries) {
    final brut = entry.value.toLowerCase();
    final suffixeUsd =
        brut.contains(r'$') && !brut.contains('usd') && !brut.contains('dollar')
        ? 'usd'
        : '';
    headerColumns
        .putIfAbsent('${normalize(entry.value)}$suffixeUsd', () => [])
        .add(entry.key);
  }

  int? colonne(List<String> aliases, String label, {bool obligatoire = true}) {
    final colonnes = aliases
        .expand((alias) => headerColumns[alias] ?? const <int>[])
        .toSet();
    if (colonnes.length > 1) {
      throw FormatException('Plusieurs colonnes correspondent à $label.');
    }
    if (colonnes.isNotEmpty) return colonnes.single;
    if (obligatoire) throw FormatException('Colonne Excel manquante : $label.');
    return null;
  }

  final codeColumn = miseAJour
      ? colonne(
          const ['codebarres', 'codebarre', 'barcode', 'code'],
          'Code-barres',
          obligatoire: false,
        )
      : null;
  final nameColumn = colonne(
    const [
      'nom',
      'nomarticle',
      'article',
      'produit',
      'description',
      'descriptionarticle',
    ],
    'Nom',
    obligatoire: !miseAJour,
  );
  final quantityColumn = colonne(
    const ['quantite', 'stock'],
    'Quantité',
    obligatoire: !miseAJour,
  );
  final usdColumn = colonne(
    const [
      'prixunitaire',
      'prixunitaireusd',
      'prixunitairedollar',
      'prixunitairedollars',
      'prixunitairedollarsus',
      'prixunitairefcfa',
      'prixunitairexaf',
      'prixdachat',
      'prixdachatusd',
      'prixdachatdollar',
      'prixdachatfcfa',
      'prixdachatxaf',
    ],
    'Prix unitaire',
    obligatoire: !miseAJour,
  );
  final venteColumn = miseAJour
      ? colonne(
          const ['prixdevente', 'prixdeventefcfa', 'prixvente'],
          'Prix de vente',
          obligatoire: false,
        )
      : null;
  final fournisseurColumn = miseAJour
      ? colonne(const ['fournisseur'], 'Fournisseur', obligatoire: false)
      : null;
  final categorieColumn = miseAJour
      ? colonne(const ['categorie'], 'Catégorie', obligatoire: false)
      : null;
  final groupeColumn = miseAJour
      ? colonne(const ['groupe', 'group'], 'Groupe', obligatoire: false)
      : null;
  final entetePrix = usdColumn == null
      ? ''
      : headerColumns.entries
            .firstWhere((entry) => entry.value.contains(usdColumn))
            .key;
  final deviseExplicite =
      entetePrix.contains('usd') || entetePrix.contains('dollar')
      ? 'USD'
      : entetePrix.contains('fcfa') || entetePrix.contains('xaf')
      ? 'FCFA'
      : null;
  if (devise != null && deviseExplicite != null && devise != deviseExplicite) {
    throw FormatException(
      'La colonne $deviseExplicite ne correspond pas à la devise $devise du fournisseur.',
    );
  }
  final drawingId = worksheet.rootElement
      .findElements('drawing')
      .map(
        (element) => element.getAttribute(
          'id',
          namespaceUri:
              'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
        ),
      )
      .firstOrNull;
  final rowImages = <int, (Uint8List, String, String?)>{};
  if (lireImages && drawingId != null) {
    final sheetRelations = relations(sheetPath);
    final drawingPath = sheetRelations[drawingId];
    if (drawingPath != null) {
      final drawing = document(drawingPath);
      final drawingRelations = relations(drawingPath);
      for (final anchor in drawing.rootElement.childElements.where(
        (element) =>
            element.name.local == 'twoCellAnchor' ||
            element.name.local == 'oneCellAnchor',
      )) {
        final from = anchor.childElements
            .where((element) => element.name.local == 'from')
            .firstOrNull;
        final rowValue = from?.childElements
            .where((element) => element.name.local == 'row')
            .firstOrNull
            ?.innerText;
        final excelRow = int.tryParse(rowValue ?? '');
        final embed = anchor.descendants
            .whereType<XmlElement>()
            .where((element) => element.name.local == 'blip')
            .map(
              (element) => element.getAttribute(
                'embed',
                namespaceUri:
                    'http://schemas.openxmlformats.org/officeDocument/2006/relationships',
              ),
            )
            .firstOrNull;
        if (excelRow == null || embed == null) continue;
        final imagePath = drawingRelations[embed];
        if (imagePath == null) continue;
        final imageFiles = archive.files.where(
          (item) => item.name == imagePath,
        );
        if (imageFiles.isEmpty) continue;
        final extension = imagePath.split('.').last.toLowerCase();
        final description = anchor.descendants
            .whereType<XmlElement>()
            .where((element) => element.name.local == 'cNvPr')
            .map((element) => element.getAttribute('descr'))
            .firstOrNull;
        const prefixe = 'divina-photo:';
        final identifiant = description?.startsWith(prefixe) == true
            ? description!.substring(prefixe.length)
            : null;
        rowImages[excelRow + 1] = (
          Uint8List.fromList(imageFiles.first.content as List<int>),
          extension,
          identifiant,
        );
      }
    }
  }

  int parseInteger(String value, String label, int rowNumber) {
    final normalized = value.trim().replaceAll(RegExp(r'[\s,]'), '');
    final parsed = int.tryParse(normalized);
    if (parsed != null) return parsed;
    final decimal = double.tryParse(normalized);
    if (decimal != null && decimal.isFinite && decimal >= 0) {
      final rounded = decimal.round();
      if ((decimal - rounded).abs() < 0.000001) return rounded;
    }
    throw FormatException('Valeur $label invalide à la ligne $rowNumber.');
  }

  final products = <ProduitExcel>[];
  for (final row in sheetRows.where((row) => row.number > headerRow.number)) {
    final name = (row.cells[nameColumn] ?? '').trim();
    final quantityText = (row.cells[quantityColumn] ?? '').trim();
    var usdText = (row.cells[usdColumn] ?? '').trim();
    final code = (row.cells[codeColumn] ?? '').trim();
    final venteText = (row.cells[venteColumn] ?? '').trim();
    final fournisseur = (row.cells[fournisseurColumn] ?? '').trim();
    final categorie = (row.cells[categorieColumn] ?? '').trim();
    final groupe = (row.cells[groupeColumn] ?? '').trim();
    final image = rowImages[row.number];
    if (miseAJour) {
      if (row.cells.values.every((value) => value.trim().isEmpty) &&
          image == null) {
        continue;
      }
      final devisePrix = RegExp(
        r'\s+(USD|FCFA)$',
        caseSensitive: false,
      ).firstMatch(usdText);
      if (devisePrix != null) {
        usdText = usdText.substring(0, devisePrix.start).trim();
      }
      final achat = usdText.isEmpty
          ? null
          : normaliserDecimal(usdText, positif: false);
      if (usdText.isNotEmpty && achat == null) {
        throw FormatException(
          'Prix d’achat invalide à la ligne ${row.number}.',
        );
      }
      final quantite = quantityText.isEmpty
          ? null
          : parseInteger(quantityText, 'Quantité', row.number);
      final vente = venteText.isEmpty
          ? null
          : parseInteger(venteText, 'Prix de vente', row.number);
      if ((quantite != null && (quantite < 0 || quantite > 2147483647)) ||
          (vente != null && (vente < 0 || vente > 2147483647))) {
        throw FormatException(
          'Quantité ou prix invalide à la ligne ${row.number}.',
        );
      }
      products.add(
        ProduitExcel(
          nom: name,
          quantite: quantite ?? 0,
          prixAchatUsd: achat ?? '',
          code: code,
          image: image?.$1,
          extensionImage: image?.$2,
          identifiantImage: image?.$3,
          champs: {
            if (name.isNotEmpty) 'nom': name,
            if (quantite != null) 'quantite': quantite,
            if (vente != null) 'prix_vente': vente,
            if (achat != null) 'prix_montant': achat,
            if (devisePrix != null)
              'devise': devisePrix.group(1)!.toUpperCase(),
            if (fournisseur.isNotEmpty) 'fournisseur': fournisseur,
            if (categorie.isNotEmpty) 'categorie': categorie,
            if (groupeColumn != null) 'groupe': groupe,
          },
        ),
      );
      continue;
    }
    if ([name, quantityText, usdText].every((value) => value.isEmpty)) {
      continue;
    }
    if (name.isEmpty) {
      throw FormatException('Le nom est obligatoire à la ligne ${row.number}.');
    }
    final quantity = parseInteger(quantityText, 'Quantité', row.number);
    if (quantity < 0 || quantity > 2147483647) {
      throw FormatException('Quantité invalide à la ligne ${row.number}.');
    }
    var usd = normaliserDecimal(usdText, positif: false);
    if (usd == null &&
        row.numericColumns.contains(usdColumn) &&
        RegExp(r'^\d+\.\d{13,}$').hasMatch(usdText)) {
      final nombre = double.tryParse(usdText);
      if (nombre != null && nombre.isFinite && nombre < 1000000000000) {
        final arrondi = double.parse(nombre.toStringAsFixed(6));
        if ((nombre - arrondi).abs() < 0.0000000001) {
          usd = normaliserDecimal(arrondi.toStringAsFixed(6), positif: false);
        }
      }
    }
    if (usd == null) {
      throw FormatException(
        'Prix unitaire invalide à la ligne ${row.number} (6 décimales maximum).',
      );
    }
    if (devise == 'FCFA' &&
        (int.tryParse(usd) == null || int.parse(usd) > 2147483647)) {
      throw FormatException(
        'Prix FCFA entier invalide à la ligne ${row.number}.',
      );
    }
    if (image != null && !const {'png', 'jpg', 'jpeg'}.contains(image.$2)) {
      throw FormatException(
        'L’image de la ligne ${row.number} doit être PNG ou JPEG.',
      );
    }
    products.add(
      ProduitExcel(
        nom: name,
        quantite: quantity,
        prixAchatUsd: usd,
        image: image?.$1,
        extensionImage: image?.$2,
        identifiantImage: image?.$3,
      ),
    );
  }
  if (products.isEmpty) {
    throw const FormatException('Le fichier ne contient aucun article.');
  }
  return products;
}
