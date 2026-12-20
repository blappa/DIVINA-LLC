import 'dart:math' as math;
import 'dart:typed_data';

import 'package:barcode/barcode.dart';
import 'package:image/image.dart' as img;
import 'package:zxing_lib/common.dart' as zxing;
import 'package:zxing_lib/multi.dart' as zxing;
import 'package:zxing_lib/zxing.dart' as zxing;

img.Image _decoderPhoto(Uint8List photo) {
  final decoder = img.findDecoderForData(photo);
  final info = decoder?.startDecode(photo);
  if (info == null) {
    throw const FormatException('Le fichier sélectionné n’est pas une image.');
  }
  if (info.width <= 0 ||
      info.height <= 0 ||
      info.width * info.height > 32000000 ||
      info.numFrames != 1) {
    throw const FormatException(
      'Image animée ou trop grande : choisissez une photo de 32 mégapixels maximum.',
    );
  }
  final image = decoder!.decode(photo);
  if (image == null) {
    throw const FormatException('Impossible de lire la photo.');
  }
  return img.bakeOrientation(image);
}

Uint8List preparerPhotoCatalogue(Uint8List photo) {
  final image = _decoderPhoto(photo);
  final facteur = math.min(
    1.0,
    math.min(1600 / image.width, 1600 / image.height),
  );
  var reduite = img.copyResize(
    image,
    width: math.max(1, (image.width * facteur).round()),
    height: math.max(1, (image.height * facteur).round()),
  );
  const tailleMaximale = 250 * 1024;
  while (true) {
    for (final qualite in [90, 84, 78, 72, 66, 60, 54]) {
      final jpeg = Uint8List.fromList(img.encodeJpg(reduite, quality: qualite));
      if (jpeg.length <= tailleMaximale) return jpeg;
    }
    final plusGrandCote = math.max(reduite.width, reduite.height);
    if (plusGrandCote <= 320) {
      throw const FormatException(
        'Impossible de compresser la photo du catalogue sous 250 Ko.',
      );
    }
    final facteurReduction = math.min(0.85, 320 / plusGrandCote);
    reduite = img.copyResize(
      reduite,
      width: math.max(1, (reduite.width * facteurReduction).round()),
      height: math.max(1, (reduite.height * facteurReduction).round()),
      interpolation: img.Interpolation.average,
    );
  }
}

bool photosCatalogueSemblables((Uint8List, Uint8List) photos) {
  final premiere = _decoderPhoto(photos.$1);
  final seconde = _decoderPhoto(photos.$2);
  final ratio1 = premiere.width / premiere.height;
  final ratio2 = seconde.width / seconde.height;
  if ((ratio1 - ratio2).abs() / math.max(ratio1, ratio2) > 0.05) return false;
  final a = img.copyResize(
    premiere,
    width: 128,
    height: 128,
    interpolation: img.Interpolation.average,
  );
  final b = img.copyResize(
    seconde,
    width: 128,
    height: 128,
    interpolation: img.Interpolation.average,
  );
  var difference = 0.0;
  final differencesParZone = List<double>.filled(64, 0);
  for (var y = 0; y < 128; y++) {
    for (var x = 0; x < 128; x++) {
      final p = a.getPixel(x, y);
      final q = b.getPixel(x, y);
      final ecart = (p.r - q.r).abs() + (p.g - q.g).abs() + (p.b - q.b).abs();
      difference += ecart;
      differencesParZone[(y ~/ 16) * 8 + x ~/ 16] += ecart;
    }
  }
  return difference / (128 * 128 * 3) <= 2 &&
      differencesParZone.every((ecart) => ecart / (16 * 16 * 3) <= 6);
}

Float32List preparerImageReconnaissance(Uint8List photo) {
  final image = _decoderPhoto(photo);
  final taille = math.max(
    1,
    (math.min(image.width, image.height) * 224 / 256).round(),
  );
  final recadree = img.copyCrop(
    image,
    x: (image.width - taille) ~/ 2,
    y: (image.height - taille) ~/ 2,
    width: taille,
    height: taille,
  );
  final reduite = img.copyResize(
    recadree,
    width: 224,
    height: 224,
    interpolation: img.Interpolation.linear,
  );
  final entree = Float32List(3 * 224 * 224);
  const moyennes = [0.485, 0.456, 0.406];
  const ecarts = [0.229, 0.224, 0.225];
  for (var y = 0; y < 224; y++) {
    for (var x = 0; x < 224; x++) {
      final pixel = reduite.getPixel(x, y);
      final couleurs = [pixel.r, pixel.g, pixel.b];
      for (var canal = 0; canal < 3; canal++) {
        entree[canal * 224 * 224 + y * 224 + x] =
            (couleurs[canal] / 255 - moyennes[canal]) / ecarts[canal];
      }
    }
  }
  return entree;
}

Uint8List photoPubliciteAvecCodeBarres(Uint8List photo, String code) {
  if (code.isEmpty) throw const FormatException('Code-barres vide.');
  final barcode = Barcode.code128();
  barcode.verify(code);
  final image = _decoderPhoto(photo);
  final facteur = math.min(
    1.0,
    math.min(1600 / image.width, 1600 / image.height),
  );
  final resultat = img.copyResize(
    image,
    width: math.max(1, (image.width * facteur).round()),
    height: math.max(1, (image.height * facteur).round()),
  );
  final modulesPerCode = (code.length + 5) * 11;
  final largeurCode =
      math
              .max(modulesPerCode * 2, (resultat.width * 0.22).round())
              .clamp(1, math.max(1, (resultat.width * 0.5).round()))
          as int;
  final hauteurCode = math.max(16, (resultat.height * 0.05).round()) as int;
  const marge = 6;
  final largeurFond = (largeurCode + marge * 2) as int;
  final hauteurFond = (hauteurCode + marge * 2 + 12) as int;
  final x0 = math.max(0, resultat.width - largeurFond - 8) as int;
  final y0 = math.max(0, resultat.height - hauteurFond - 8) as int;
  img.fillRect(
    resultat,
    x1: x0,
    y1: y0,
    x2: math.min(resultat.width - 1, x0 + largeurFond - 1),
    y2: math.min(resultat.height - 1, y0 + hauteurFond - 1),
    color: img.ColorRgba8(255, 255, 255, 235),
  );
  for (final barre
      in barcode
          .make(
            code,
            width: largeurCode.toDouble(),
            height: hauteurCode.toDouble(),
          )
          .whereType<BarcodeBar>()) {
    if (!barre.black) continue;
    img.fillRect(
      resultat,
      x1: x0 + marge + barre.left.round(),
      y1: y0 + marge,
      x2: x0 + marge + math.max(barre.right.round() - 1, barre.left.round()),
      y2: y0 + marge + hauteurCode - 1,
      color: img.ColorRgb8(0, 0, 0),
    );
  }
  img.drawString(
    resultat,
    code,
    font: img.arial14,
    x: x0 + marge,
    y: y0 + marge + hauteurCode + 1,
    color: img.ColorRgb8(0, 0, 0),
  );
  return Uint8List.fromList(img.encodeJpg(resultat, quality: 92));
}

Uint8List photoAvecCodeBarres(Uint8List photo, String code) {
  if (code.isEmpty) throw const FormatException('Code-barres vide.');
  final barcode = Barcode.code128();
  barcode.verify(code);
  final image = _decoderPhoto(photo);
  final largeurMinimale = (code.length + 5) * 33 + 200;
  if (largeurMinimale > 1600) {
    throw const FormatException('Code-barres trop long pour cette photo.');
  }
  final facteur = math.min(
    1.0,
    math.min(1600 / image.width, 1600 / image.height),
  );
  final redimensionnee = img.copyResize(
    image,
    width: math.max(1, (image.width * facteur).round()),
    height: math.max(1, (image.height * facteur).round()),
  );
  final largeur = math.max(largeurMinimale, redimensionnee.width);
  final largeurCode = largeur - 200;
  const hauteurCode = 150;
  const marge = 30;
  final bande = hauteurCode + marge * 2 + 24;
  final resultat = img.Image(
    width: largeur,
    height: redimensionnee.height + bande,
  );
  img.fill(resultat, color: img.ColorRgb8(255, 255, 255));
  img.compositeImage(
    resultat,
    redimensionnee,
    dstX: (largeur - redimensionnee.width) ~/ 2,
  );
  const gauche = 100;
  final haut = redimensionnee.height + marge;
  for (final barre
      in barcode
          .make(
            code,
            width: largeurCode.toDouble(),
            height: hauteurCode.toDouble(),
          )
          .whereType<BarcodeBar>()) {
    if (!barre.black) continue;
    img.fillRect(
      resultat,
      x1: gauche + barre.left.round(),
      y1: haut,
      x2: gauche + barre.right.round() - 1,
      y2: haut + hauteurCode - 1,
      color: img.ColorRgb8(0, 0, 0),
    );
  }
  img.drawString(
    resultat,
    code,
    font: img.arial14,
    x: gauche,
    y: haut + hauteurCode + 4,
    color: img.ColorRgb8(0, 0, 0),
  );
  return Uint8List.fromList(img.encodeJpg(resultat, quality: 95));
}

String lireCodeBarresPhoto(Uint8List photo) {
  final image = _decoderPhoto(photo).convert(numChannels: 4);
  final code = _detecterCode(
    image,
    const zxing.DecodeHint(
      possibleFormats: [zxing.BarcodeFormat.code128],
      tryHarder: true,
    ),
  );
  if (code != null) return code;
  throw const FormatException('Aucun code-barres lisible sur cette photo.');
}

String? _detecterCode(img.Image image, zxing.DecodeHint options) {
  final partieBasse = img.copyCrop(
    image,
    x: 0,
    y: image.height ~/ 2,
    width: image.width,
    height: image.height - image.height ~/ 2,
  );
  for (final candidat in [partieBasse, image]) {
    try {
      return zxing.MultiFormatReader()
          .decode(_bitmapCodeBarres(candidat), options)
          .text;
    } on zxing.NotFoundException {
      continue;
    }
  }
  return null;
}

String? _detecterCodeCoin(img.Image image, zxing.DecodeHint options) {
  for (final pourcentage in [49, 48, 46]) {
    for (final bord in [0, 1]) {
      final x = image.width * pourcentage ~/ 100;
      final y = image.height * 9 ~/ 10;
      final largeur = image.width - x - image.width * bord ~/ 100;
      if (largeur <= 0) continue;
      final coin = img.copyCrop(
        image,
        x: x,
        y: y,
        width: largeur,
        height: image.height - y,
      );
      final marge = math.max(16, math.min(160, coin.width ~/ 10));
      final cadre = img.Image(
        width: coin.width + marge * 2,
        height: coin.height + marge * 2,
      );
      img.fill(cadre, color: img.ColorRgb8(255, 255, 255));
      img.compositeImage(cadre, coin, dstX: marge, dstY: marge);
      try {
        return zxing.MultiFormatReader()
            .decode(_bitmapCodeBarres(cadre), options)
            .text;
      } on zxing.NotFoundException {
        continue;
      }
    }
  }
  return null;
}

zxing.BinaryBitmap _bitmapCodeBarres(img.Image image) {
  final rgba = image.getBytes(order: img.ChannelOrder.rgba);
  final luminance = Uint8List(image.width * image.height);
  for (var i = 0; i < luminance.length; i++) {
    final offset = i * 4;
    luminance[i] =
        (rgba[offset] + 2 * rgba[offset + 1] + rgba[offset + 2]) ~/ 4;
  }
  final source = zxing.RGBLuminanceSource.orig(
    image.width,
    image.height,
    luminance,
  );
  return zxing.BinaryBitmap(zxing.HybridBinarizer(source));
}

img.Image _imageRechercheCode(Uint8List photo) {
  var image = _decoderPhoto(photo);
  final plusGrandCote = math.max(image.width, image.height);
  if (plusGrandCote > 2400) {
    final facteur = 2400 / plusGrandCote;
    image = img.copyResize(
      image,
      width: math.max(1, (image.width * facteur).round()),
      height: math.max(1, (image.height * facteur).round()),
      interpolation: img.Interpolation.average,
    );
  }
  return image.convert(numChannels: 4);
}

String? detecterCodeSurPhoto(Uint8List photo) {
  final image = _imageRechercheCode(photo);
  const options = zxing.DecodeHint(tryHarder: true);
  final code = _detecterCode(image, options);
  if (code != null) return code;
  final codeCoin = _detecterCodeCoin(image, options);
  if (codeCoin != null) return codeCoin;
  for (final angle in [90, 15, -15]) {
    final tourne = img.copyRotate(image, angle: angle);
    final codeTourne = _detecterCode(tourne, options);
    if (codeTourne != null) return codeTourne;
  }
  return null;
}

List<String> detecterCodesSurPhoto((Uint8List, int) entree) {
  final image = _imageRechercheCode(entree.$1);
  const options = zxing.DecodeHint(tryHarder: true);
  final candidat = entree.$2 == 0
      ? image
      : img.copyRotate(image, angle: entree.$2);
  try {
    return zxing.GenericMultipleBarcodeReader(zxing.MultiFormatReader())
        .decodeMultiple(_bitmapCodeBarres(candidat), options)
        .map((r) => r.text)
        .toList();
  } on zxing.NotFoundException {
    return [];
  }
}

Uint8List preparerPhotoSelection(Uint8List photo, String codeAttendu) {
  final image = _decoderPhoto(photo);
  final jpeg = Uint8List.fromList(img.encodeJpg(image, quality: 95));
  if (jpeg.length > 5242880) {
    throw const FormatException('La photo dépasse la limite de 5 Mo.');
  }
  if (lireCodeBarresPhoto(jpeg) != codeAttendu) {
    throw const FormatException(
      'Le code-barres ne reste pas lisible sur la photo.',
    );
  }
  return jpeg;
}

Map<String, Uint8List> associerPhotosSelection(
  List<Uint8List> photos,
  Set<String> codesBrouillon,
) {
  if (photos.isEmpty) {
    throw const FormatException('Sélectionnez au moins une photo.');
  }
  final selection = <String, Uint8List>{};
  for (var index = 0; index < photos.length; index++) {
    final String code;
    try {
      code = lireCodeBarresPhoto(photos[index]);
    } on FormatException catch (error) {
      throw FormatException('Photo ${index + 1} : ${error.message}');
    }
    if (!codesBrouillon.contains(code)) {
      throw FormatException(
        'Photo ${index + 1} : le code $code ne figure pas dans le catalogue.',
      );
    }
    if (selection.containsKey(code)) {
      throw FormatException('Plusieurs photos portent le code $code.');
    }
    selection[code] = photos[index];
  }
  return selection;
}
