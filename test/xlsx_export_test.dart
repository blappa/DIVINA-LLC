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
        'Prix d’achat',
        'Prix de vente',
      ],
      rows: [
        ['', 'Article test', '001234', 4, 500, 900],
      ],
      images: [XlsxEmbeddedImage(rowIndex: 0, bytes: image, extension: 'png')],
    );

    final products = lireProduitsExcel(bytes);
    expect(products, hasLength(1));
    expect(products.single.code, '001234');
    expect(products.single.nom, 'Article test');
    expect(products.single.quantite, 4);
    expect(products.single.prixAchat, 500);
    expect(products.single.prixVente, 900);
    expect(products.single.image, orderedEquals(image));
    expect(products.single.extensionImage, 'png');
  });
}
