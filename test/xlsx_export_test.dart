import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:divina_shopping/xlsx_export.dart';
import 'package:divina_shopping/xlsx_import.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('creates an XLSX workbook with escaped cells and embedded images', () {
    final bytes = creerClasseurExcel(
      headers: const ['Image', 'Article'],
      rows: [
        [null, 'A & B'],
      ],
      images: [
        XlsxEmbeddedImage(
          rowIndex: 0,
          bytes: Uint8List.fromList([0x89, 0x50, 0x4e, 0x47]),
          extension: 'png',
        ),
      ],
    );
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = {for (final file in archive.files) file.name: file};
    final sheet = utf8.decode(
      files['xl/worksheets/sheet1.xml']!.content as List<int>,
    );
    final drawing = utf8.decode(
      files['xl/drawings/drawing1.xml']!.content as List<int>,
    );

    expect(sheet, contains('A &amp; B'));
    expect(sheet, contains('<drawing r:id="rId1"/>'));
    expect(drawing, contains('r:embed="rId1"'));
    expect(files, contains('xl/media/image1.png'));
    expect(files, contains('xl/drawings/_rels/drawing1.xml.rels'));
  });

  test('writes external hyperlinks alongside embedded images', () {
    final bytes = creerClasseurExcel(
      headers: const ['Image', 'Documents associés'],
      rows: [
        ['', 'Justificatif 1 - Ouvrir'],
      ],
      images: [
        XlsxEmbeddedImage(
          rowIndex: 0,
          bytes: Uint8List.fromList([0x89, 0x50, 0x4e, 0x47]),
          extension: 'png',
        ),
      ],
      hyperlinks: const [
        XlsxHyperlink(
          rowIndex: 0,
          columnIndex: 1,
          url: 'https://example.com/recu.pdf?token=a&download=1',
        ),
      ],
    );
    final archive = ZipDecoder().decodeBytes(bytes);
    final files = {for (final file in archive.files) file.name: file};
    final sheet = utf8.decode(
      files['xl/worksheets/sheet1.xml']!.content as List<int>,
    );
    final relations = utf8.decode(
      files['xl/worksheets/_rels/sheet1.xml.rels']!.content as List<int>,
    );

    expect(sheet, contains('<drawing r:id="rId1"/>'));
    expect(sheet, contains('<hyperlink ref="B2" r:id="rId2"/>'));
    expect(
      relations,
      contains(
        'Target="https://example.com/recu.pdf?token=a&amp;download=1" TargetMode="External"',
      ),
    );
  });

  test('rejects rows with a different number of cells than headers', () {
    expect(
      () => creerClasseurExcel(
        headers: const ['Article', 'Code-barres'],
        rows: const [
          ['Article seulement'],
        ],
      ),
      throwsArgumentError,
    );
  });

  test('reads product columns and embedded image from the first sheet', () {
    final image = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47]);
    final bytes = creerClasseurExcel(
      headers: const [
        'Image',
        'Nom',
        'Code-barres',
        'Quantité',
        'Prix unitaire',
        'Prix de vente',
      ],
      rows: [
        ['', 'Article test', '001234', 4, 1.234, 900],
      ],
      images: [XlsxEmbeddedImage(rowIndex: 0, bytes: image, extension: 'png')],
    );

    final products = lireProduitsExcel(bytes);
    expect(products, hasLength(1));
    expect(products.single.nom, 'Article test');
    expect(products.single.quantite, 4);
    expect(products.single.prixAchatUsd, '1.234');
    expect(products.single.image, orderedEquals(image));
    expect(products.single.extensionImage, 'png');
  });

  test('reads an image anchored to one cell and a purchase price header', () {
    final image = Uint8List.fromList([0x89, 0x50, 0x4e, 0x47]);
    final bytes = creerClasseurExcel(
      headers: const ['Image', 'Nom', 'Quantité', "Prix d'achat (USD)"],
      rows: const [
        ['', 'Article', 4, 1.25],
      ],
      images: [XlsxEmbeddedImage(rowIndex: 0, bytes: image, extension: 'png')],
    );
    final archive = ZipDecoder().decodeBytes(bytes);
    final modified = Archive();
    for (final file in archive.files) {
      var content = file.content as List<int>;
      if (file.name == 'xl/drawings/drawing1.xml') {
        content = utf8.encode(
          utf8.decode(content).replaceAll('twoCellAnchor', 'oneCellAnchor'),
        );
      }
      modified.addFile(ArchiveFile(file.name, content.length, content));
    }
    final workbook = Uint8List.fromList(ZipEncoder().encode(modified));

    final product = lireProduitsExcel(workbook, devise: 'USD').single;
    expect(product.prixAchatUsd, '1.25');
    expect(product.image, orderedEquals(image));
    expect(
      () => lireProduitsExcel(workbook, devise: 'FCFA'),
      throwsFormatException,
    );
  });

  test('accepts Excel floating point artifacts in integer fields', () {
    final bytes = creerClasseurExcel(
      headers: const ['Nom', 'Quantité', 'Prix unitaire'],
      rows: const [
        ['Article', 12.0, 1.2000000000002],
      ],
    );

    final product = lireProduitsExcel(bytes).single;
    expect(product.quantite, 12);
    expect(product.prixAchatUsd, '1.2');
  });

  test('rejects genuine fractional integer fields', () {
    for (final row in [
      ['Article', 1.5, 1.5],
      ['Article', 12, -1],
      ['Article', 12, 1.23456789],
    ]) {
      final bytes = creerClasseurExcel(
        headers: const ['Nom', 'Quantité', 'Prix unitaire'],
        rows: [row],
      );
      expect(() => lireProduitsExcel(bytes), throwsFormatException);
    }
  });

  test('rejects duplicate matching column headers', () {
    final bytes = creerClasseurExcel(
      headers: const [
        'Description',
        'Quantité',
        'Prix unitaire',
        'Prix unitaire',
      ],
      rows: const [
        ['Article', 1, 2, 3],
      ],
    );
    expect(() => lireProduitsExcel(bytes), throwsFormatException);
  });

  test('rejects excess precision in text without rounding it away', () {
    final bytes = creerClasseurExcel(
      headers: const ['Description', 'Quantité', 'Prix unitaire'],
      rows: const [
        ['Article', 1, '1.2345670001'],
      ],
    );
    expect(() => lireProduitsExcel(bytes), throwsFormatException);
  });

  test('validates explicit currency and integer FCFA amounts', () {
    final usd = creerClasseurExcel(
      headers: const ['Nom', 'Quantité', 'Prix unitaire USD'],
      rows: const [
        ['Article', 1, 1.25],
      ],
    );
    expect(() => lireProduitsExcel(usd, devise: 'FCFA'), throwsFormatException);
    expect(lireProduitsExcel(usd, devise: 'USD').single.prixAchatUsd, '1.25');
    final fcfa = creerClasseurExcel(
      headers: const ['Nom', 'Quantité', 'Prix unitaire FCFA'],
      rows: const [
        ['Article', 1, 750],
      ],
    );
    expect(lireProduitsExcel(fcfa, devise: 'FCFA').single.prixAchatUsd, '750');
    expect(() => lireProduitsExcel(fcfa, devise: 'USD'), throwsFormatException);
    final decimal = creerClasseurExcel(
      headers: const ['Nom', 'Quantité', 'Prix unitaire'],
      rows: const [
        ['Article', 1, 1.25],
      ],
    );
    expect(
      () => lireProduitsExcel(decimal, devise: 'FCFA'),
      throwsFormatException,
    );
  });
}
