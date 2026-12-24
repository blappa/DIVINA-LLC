import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

class XlsxEmbeddedImage {
  const XlsxEmbeddedImage({
    required this.rowIndex,
    required this.bytes,
    required this.extension,
    this.identifiant,
    this.empreinte,
  });

  final int rowIndex;
  final Uint8List bytes;
  final String extension;
  final String? identifiant;
  final String? empreinte;
}

class XlsxHyperlink {
  const XlsxHyperlink({
    required this.rowIndex,
    required this.columnIndex,
    required this.url,
  });

  final int rowIndex;
  final int columnIndex;
  final String url;
}

Uint8List creerClasseurExcel({
  required List<String> headers,
  required List<List<Object?>> rows,
  List<XlsxEmbeddedImage> images = const [],
  List<XlsxHyperlink> hyperlinks = const [],
  String nomFeuille = 'Bon de commande',
  bool ancrerImagesSurUneCellule = false,
}) {
  if (headers.isEmpty || rows.any((row) => row.length != headers.length)) {
    throw ArgumentError(
      'Les lignes du classeur ne correspondent pas aux colonnes.',
    );
  }
  for (final image in images) {
    if (image.rowIndex < 0 ||
        image.rowIndex >= rows.length ||
        !const {'png', 'jpg', 'jpeg'}.contains(image.extension.toLowerCase())) {
      throw ArgumentError('Image ou ligne Excel invalide.');
    }
  }
  for (final hyperlink in hyperlinks) {
    final uri = Uri.tryParse(hyperlink.url);
    if (hyperlink.rowIndex < 0 ||
        hyperlink.rowIndex >= rows.length ||
        hyperlink.columnIndex < 0 ||
        hyperlink.columnIndex >= headers.length ||
        uri == null ||
        !const {'http', 'https'}.contains(uri.scheme)) {
      throw ArgumentError('Lien ou cellule Excel invalide.');
    }
  }

  final archive = Archive();
  void addText(String path, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  final hasImages = images.isNotEmpty;
  addText(
    '[Content_Types].xml',
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
<Default Extension="xml" ContentType="application/xml"/>
<Default Extension="png" ContentType="image/png"/>
<Default Extension="jpg" ContentType="image/jpeg"/>
<Default Extension="jpeg" ContentType="image/jpeg"/>
<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
${hasImages ? '<Override PartName="/xl/drawings/drawing1.xml" ContentType="application/vnd.openxmlformats-officedocument.drawing+xml"/>' : ''}
</Types>''',
  );
  addText(
    '_rels/.rels',
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>''',
  );
  addText(
    'xl/workbook.xml',
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
<sheets><sheet name="${_escapeXml(nomFeuille)}" sheetId="1" r:id="rId1"/></sheets>
</workbook>''',
  );
  addText(
    'xl/_rels/workbook.xml.rels',
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
</Relationships>''',
  );

  String columnName(int index) {
    var value = index + 1;
    var result = '';
    while (value > 0) {
      final remainder = (value - 1) % 26;
      result = String.fromCharCode(65 + remainder) + result;
      value = (value - 1) ~/ 26;
    }
    return result;
  }

  String cell(int column, int row, Object? value) {
    final reference = '${columnName(column)}$row';
    if (value is num) {
      return '<c r="$reference"><v>$value</v></c>';
    }
    final text = _escapeXml(value?.toString() ?? '');
    return '<c r="$reference" t="inlineStr"><is><t xml:space="preserve">$text</t></is></c>';
  }

  final sheetRows = <String>[
    '<row r="1">${[for (var index = 0; index < headers.length; index++) cell(index, 1, headers[index])].join()}</row>',
    for (var rowIndex = 0; rowIndex < rows.length; rowIndex++)
      '<row r="${rowIndex + 2}" ht="60" customHeight="1">${[for (var columnIndex = 0; columnIndex < rows[rowIndex].length; columnIndex++) cell(columnIndex, rowIndex + 2, rows[rowIndex][columnIndex])].join()}</row>',
  ];
  final columns = headers.asMap().entries.map((entry) {
    final width = entry.key == 0 ? 18 : (entry.key == 1 ? 30 : 18);
    return '<col min="${entry.key + 1}" max="${entry.key + 1}" width="$width" customWidth="1"/>';
  }).join();
  final drawingReference = hasImages ? '<drawing r:id="rId1"/>' : '';
  final worksheetRelationships = <String>[];
  if (hasImages) {
    worksheetRelationships.add(
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/drawing" Target="../drawings/drawing1.xml"/>',
    );
  }
  final hyperlinkReferences = <String>[];
  for (final hyperlink in hyperlinks) {
    final relationshipId = 'rId${worksheetRelationships.length + 1}';
    final reference =
        '${columnName(hyperlink.columnIndex)}${hyperlink.rowIndex + 2}';
    hyperlinkReferences.add(
      '<hyperlink ref="$reference" r:id="$relationshipId"/>',
    );
    worksheetRelationships.add(
      '<Relationship Id="$relationshipId" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/hyperlink" Target="${_escapeXml(hyperlink.url)}" TargetMode="External"/>',
    );
  }
  final hyperlinksMarkup = hyperlinks.isEmpty
      ? ''
      : '<hyperlinks>${hyperlinkReferences.join()}</hyperlinks>';
  addText(
    'xl/worksheets/sheet1.xml',
    '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
<cols>$columns</cols>
<sheetData>${sheetRows.join()}</sheetData>
$hyperlinksMarkup
$drawingReference
</worksheet>''',
  );

  if (worksheetRelationships.isNotEmpty) {
    addText(
      'xl/worksheets/_rels/sheet1.xml.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
${worksheetRelationships.join()}
</Relationships>''',
    );
  }

  if (hasImages) {
    final drawingRelations = <String>[];
    final drawingPictures = <String>[];
    for (var index = 0; index < images.length; index++) {
      final image = images[index];
      final extension = image.extension.toLowerCase() == 'jpg'
          ? 'jpeg'
          : image.extension.toLowerCase();
      final imageName = 'image${index + 1}.$extension';
      archive.addFile(
        ArchiveFile('xl/media/$imageName', image.bytes.length, image.bytes),
      );
      final relationshipId = 'rId${index + 1}';
      final excelRow = image.rowIndex + 1;
      final description = image.identifiant == null
          ? ''
          : ' descr="${_escapeXml('divina-photo:${image.identifiant}')}"';
      final titre = image.empreinte == null
          ? ''
          : ' title="${_escapeXml('sha256:${image.empreinte}')}"';
      drawingRelations.add(
        '<Relationship Id="$relationshipId" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/$imageName"/>',
      );
      drawingPictures.add(
        '''
${ancrerImagesSurUneCellule ? '<xdr:oneCellAnchor>' : '<xdr:twoCellAnchor editAs="oneCell">'}
<xdr:from><xdr:col>0</xdr:col><xdr:colOff>${ancrerImagesSurUneCellule ? 63500 : 0}</xdr:colOff><xdr:row>$excelRow</xdr:row><xdr:rowOff>${ancrerImagesSurUneCellule ? 63500 : 0}</xdr:rowOff></xdr:from>
${ancrerImagesSurUneCellule ? '<xdr:ext cx="1016000" cy="635000"/>' : '<xdr:to><xdr:col>1</xdr:col><xdr:colOff>0</xdr:colOff><xdr:row>${excelRow + 1}</xdr:row><xdr:rowOff>0</xdr:rowOff></xdr:to>'}
<xdr:pic>
<xdr:nvPicPr><xdr:cNvPr id="${index + 1}" name="Article ${index + 1}"$description$titre/>${ancrerImagesSurUneCellule ? '<xdr:cNvPicPr preferRelativeResize="0"/>' : '<xdr:cNvPicPr><a:picLocks noChangeAspect="1"/></xdr:cNvPicPr>'}</xdr:nvPicPr>
<xdr:blipFill><a:blip ${ancrerImagesSurUneCellule ? 'cstate="print" ' : ''}r:embed="$relationshipId"/><a:stretch><a:fillRect/></a:stretch></xdr:blipFill>
<xdr:spPr>${ancrerImagesSurUneCellule ? '' : '<a:xfrm><a:off x="0" y="0"/><a:ext cx="914400" cy="548640"/></a:xfrm>'}<a:prstGeom prst="rect"><a:avLst/></a:prstGeom>${ancrerImagesSurUneCellule ? '<a:noFill/>' : ''}</xdr:spPr>
</xdr:pic>
${ancrerImagesSurUneCellule ? '<xdr:clientData fLocksWithSheet="0"/>' : '<xdr:clientData/>'}
${ancrerImagesSurUneCellule ? '</xdr:oneCellAnchor>' : '</xdr:twoCellAnchor>'}''',
      );
    }
    addText(
      'xl/drawings/drawing1.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<xdr:wsDr xmlns:xdr="http://schemas.openxmlformats.org/drawingml/2006/spreadsheetDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
${drawingPictures.join()}
</xdr:wsDr>''',
    );
    addText(
      'xl/drawings/_rels/drawing1.xml.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
${drawingRelations.join()}
</Relationships>''',
    );
  }

  return Uint8List.fromList(ZipEncoder().encode(archive));
}

String _escapeXml(String value) => value
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');
