import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

class ProduitExcel {
  const ProduitExcel({
    required this.code,
    required this.nom,
    required this.quantite,
    required this.prixAchat,
    required this.prixVente,
    this.image,
    this.extensionImage,
  });

  final String code;
  final String nom;
  final int quantite;
  final int prixAchat;
  final int prixVente;
  final Uint8List? image;
  final String? extensionImage;
}

List<ProduitExcel> lireProduitsExcel(Uint8List bytes) {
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
    for (final cell in row.childElements.where(
      (element) => element.name.local == 'c',
    )) {
      final reference = cell.getAttribute('r');
      if (reference == null) continue;
      cells[columnIndex(reference)] = cellText(cell);
    }
    return (number: rowNumber, cells: cells);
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
      (value) => const {
        'code',
        'codebarre',
        'codebarres',
        'barcode',
      }.contains(normalize(value)),
    ),
    orElse: () => throw const FormatException(
      'La ligne d’en-tête doit contenir « Code-barres ».',
    ),
  );
  final headerColumns = <String, int>{};
  for (final entry in headerRow.cells.entries) {
    headerColumns[normalize(entry.value)] = entry.key;
  }

  int requiredColumn(List<String> aliases, String label) {
    for (final alias in aliases) {
      final column = headerColumns[alias];
      if (column != null) return column;
    }
    throw FormatException('Colonne Excel manquante : $label.');
  }

  final codeColumn = requiredColumn(const [
    'code',
    'codebarre',
    'codebarres',
    'barcode',
  ], 'Code-barres');
  final nameColumn = requiredColumn(const [
    'nom',
    'article',
    'produit',
    'description',
  ], 'Nom');
  final quantityColumn = requiredColumn(const [
    'quantite',
    'stock',
  ], 'Quantité');
  final purchaseColumn = requiredColumn(const [
    'prixachat',
    'prixdachat',
    'prixdeachat',
    'prixachatfcfa',
    'prixdachatfcfa',
    'prixdeachatfcfa',
  ], 'Prix d’achat');
  final saleColumn = requiredColumn(const [
    'prixvente',
    'prixdevente',
    'prixventefcfa',
    'prixdeventefcfa',
  ], 'Prix de vente');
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
  final rowImages = <int, (Uint8List, String)>{};
  if (drawingId != null) {
    final sheetRelations = relations(sheetPath);
    final drawingPath = sheetRelations[drawingId];
    if (drawingPath != null) {
      final drawing = document(drawingPath);
      final drawingRelations = relations(drawingPath);
      for (final anchor in drawing.rootElement.childElements.where(
        (element) => element.name.local == 'twoCellAnchor',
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
        rowImages[excelRow + 1] = (
          Uint8List.fromList(imageFiles.first.content as List<int>),
          extension,
        );
      }
    }
  }

  int parseInteger(String value, String label, int rowNumber) {
    final normalized = value.trim().replaceAll(RegExp(r'[\s,]'), '');
    final parsed = int.tryParse(normalized);
    if (parsed == null) {
      throw FormatException('Valeur $label invalide à la ligne $rowNumber.');
    }
    return parsed;
  }

  final products = <ProduitExcel>[];
  for (final row in sheetRows.where((row) => row.number > headerRow.number)) {
    final code = (row.cells[codeColumn] ?? '').trim();
    final name = (row.cells[nameColumn] ?? '').trim();
    final quantityText = (row.cells[quantityColumn] ?? '').trim();
    final purchaseText = (row.cells[purchaseColumn] ?? '').trim();
    final saleText = (row.cells[saleColumn] ?? '').trim();
    if ([
      code,
      name,
      quantityText,
      purchaseText,
      saleText,
    ].every((value) => value.isEmpty)) {
      continue;
    }
    if (code.isEmpty || name.isEmpty) {
      throw FormatException(
        'Le code-barres et le nom sont obligatoires à la ligne ${row.number}.',
      );
    }
    final quantity = parseInteger(quantityText, 'Quantité', row.number);
    final purchase = parseInteger(purchaseText, 'Prix d’achat', row.number);
    final sale = parseInteger(saleText, 'Prix de vente', row.number);
    if (quantity < 0 || purchase < 0 || sale < 0) {
      throw FormatException(
        'Quantité et prix doivent être positifs à la ligne ${row.number}.',
      );
    }
    final image = rowImages[row.number];
    if (image != null && !const {'png', 'jpg', 'jpeg'}.contains(image.$2)) {
      throw FormatException(
        'L’image de la ligne ${row.number} doit être PNG ou JPEG.',
      );
    }
    products.add(
      ProduitExcel(
        code: code,
        nom: name,
        quantite: quantity,
        prixAchat: purchase,
        prixVente: sale,
        image: image?.$1,
        extensionImage: image?.$2,
      ),
    );
  }
  if (products.isEmpty) {
    throw const FormatException('Le fichier ne contient aucun article.');
  }
  final codes = products.map((product) => product.code).toSet();
  if (codes.length != products.length) {
    throw const FormatException(
      'Le fichier contient plusieurs lignes avec le même code-barres.',
    );
  }
  return products;
}
