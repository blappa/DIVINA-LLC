import 'dart:typed_data';
import 'dart:math' as math;

import 'package:barcode/barcode.dart';
import 'package:divina_shopping/photo_commande.dart';
import 'package:divina_shopping/reconnaissance_photo.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('detects a recompressed photo without discarding a local change', () {
    final image = img.Image(width: 256, height: 256);
    img.fill(image, color: img.ColorRgb8(240, 240, 240));
    img.fillRect(
      image,
      x1: 30,
      y1: 30,
      x2: 180,
      y2: 180,
      color: img.ColorRgb8(80, 110, 150),
    );
    final original = Uint8List.fromList(img.encodeJpg(image, quality: 90));
    final recompressed = preparerPhotoCatalogue(original);
    expect(photosCatalogueSemblables((original, recompressed)), isTrue);
    img.fillRect(
      image,
      x1: 100,
      y1: 100,
      x2: 115,
      y2: 115,
      color: img.ColorRgb8(200, 30, 30),
    );
    final different = Uint8List.fromList(img.encodeJpg(image, quality: 90));
    expect(photosCatalogueSemblables((original, different)), isFalse);
  });

  test('compresses catalogue photos below 250 KB', () {
    final random = math.Random(7);
    final image = img.Image(width: 1000, height: 1000);
    for (var y = 0; y < image.height; y++) {
      for (var x = 0; x < image.width; x++) {
        image.setPixelRgb(
          x,
          y,
          random.nextInt(256),
          random.nextInt(256),
          random.nextInt(256),
        );
      }
    }
    final original = Uint8List.fromList(img.encodeJpg(image, quality: 95));
    final compressee = preparerPhotoCatalogue(original);

    expect(original.length, greaterThan(250 * 1024));
    expect(compressee.length, lessThanOrEqualTo(250 * 1024));
    expect(img.decodeJpg(compressee), isNotNull);
  });

  test('prepares RGB channels for the visual model', () {
    final image = img.Image(width: 400, height: 200);
    img.fill(image, color: img.ColorRgb8(255, 0, 0));
    final entree = preparerImageReconnaissance(
      Uint8List.fromList(img.encodePng(image)),
    );
    expect(entree.length, 3 * 224 * 224);
    expect(entree[0], closeTo((1 - 0.485) / 0.229, 0.00001));
    expect(entree[224 * 224], closeTo(-0.456 / 0.224, 0.00001));
    expect(entree[2 * 224 * 224], closeTo(-0.406 / 0.225, 0.00001));
    expect(
      () => preparerImageReconnaissance(Uint8List(0)),
      throwsFormatException,
    );
  });

  test('compares valid vectors and rejects invalid ones', () {
    final a = List<double>.filled(1280, 0)..[0] = 1;
    final b = List<double>.filled(1280, 0)..[1] = 1;
    expect(similaritePhoto(a, a), closeTo(1, 0.00001));
    expect(similaritePhoto(a, b), 0);
    expect(() => similaritePhoto(a, []), throwsFormatException);
    expect(
      () => similaritePhoto(a, List.filled(1280, 0)),
      throwsFormatException,
    );
    expect(
      () => similaritePhoto(a, List.filled(1280, double.nan)),
      throwsFormatException,
    );
  });

  test('the barcode in a marked photo can be read after JPEG compression', () {
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(120, 80, 160));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    final marquee = photoAvecCodeBarres(photo, '001234567890');
    final recomprimee = Uint8List.fromList(
      img.encodeJpg(img.decodeJpg(marquee)!, quality: 75),
    );
    expect(lireCodeBarresPhoto(recomprimee), '001234567890');
    expect(detecterCodeSurPhoto(recomprimee), '001234567890');
    expect(detecterCodeSurPhoto(photo), isNull);
  });

  test('does not detect a barcode in a uniformly colored photo', () {
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    expect(detecterCodeSurPhoto(photo), isNull);
  });

  test('reads a small barcode on a white label at the bottom right', () {
    final image = img.Image(width: 811, height: 1434);
    img.fill(image, color: img.ColorRgb8(60, 45, 50));
    img.fillRect(
      image,
      x1: 395,
      y1: 1330,
      x2: 802,
      y2: 1423,
      color: img.ColorRgb8(255, 255, 255),
    );
    for (final barre
        in Barcode.code128()
            .make('4188950852484', width: 398, height: 72)
            .whereType<BarcodeBar>()) {
      if (!barre.black) continue;
      img.fillRect(
        image,
        x1: 400 + barre.left.round(),
        x2: 400 + barre.right.round() - 1,
        y1: 1335,
        y2: 1406,
        color: img.ColorRgb8(0, 0, 0),
      );
    }
    expect(
      detecterCodeSurPhoto(Uint8List.fromList(img.encodePng(image))),
      '4188950852484',
    );
  });

  test('reads a rotated, dimmed and recompressed barcode photo', () {
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(180, 180, 180));
    final photo = photoAvecCodeBarres(
      Uint8List.fromList(img.encodeJpg(image)),
      'ART-123',
    );
    final tournee = img.copyRotate(img.decodeJpg(photo)!, angle: 90);
    img.adjustColor(tournee, brightness: 0.75);
    final partagee = Uint8List.fromList(img.encodeJpg(tournee, quality: 75));
    expect(detecterCodeSurPhoto(partagee), 'ART-123');
  });

  test('finds multiple printed article codes in one photo', () {
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(180, 180, 180));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    final premiere = img.decodeJpg(photoAvecCodeBarres(photo, 'ART-123'))!;
    final seconde = img.decodeJpg(photoAvecCodeBarres(photo, 'ART-456'))!;
    final ensemble = img.Image(
      width: premiere.width + seconde.width,
      height: premiere.height,
    );
    img.compositeImage(ensemble, premiere);
    img.compositeImage(ensemble, seconde, dstX: premiere.width);
    expect(
      detecterCodesSurPhoto((Uint8List.fromList(img.encodeJpg(ensemble)), 0)),
      containsAll(['ART-123', 'ART-456']),
    );
  });

  test('reads different article codes after resizing and JPEG compression', () {
    final image = img.Image(width: 960, height: 640);
    img.fill(image, color: img.ColorRgb8(90, 130, 180));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    for (final code in ['1234567890123', 'ART-ABC-987', '00000001']) {
      final marquee = img.decodeJpg(photoAvecCodeBarres(photo, code))!;
      final partagee = img.copyResize(marquee, width: 1200);
      final fichier = Uint8List.fromList(img.encodeJpg(partagee, quality: 70));
      expect(lireCodeBarresPhoto(fichier), code);
    }
  });

  test('rejects invalid images and photos without readable barcodes', () {
    expect(
      () => photoAvecCodeBarres(Uint8List(0), '001'),
      throwsFormatException,
    );
    final image = img.Image(width: 500, height: 400);
    img.fill(image, color: img.ColorRgb8(255, 255, 255));
    expect(
      () => lireCodeBarresPhoto(Uint8List.fromList(img.encodePng(image))),
      throwsFormatException,
    );
  });

  test('does not use a different barcode format as a marked article code', () {
    final image = img.Image(width: 800, height: 400);
    img.fill(image, color: img.ColorRgb8(255, 255, 255));
    for (final barre
        in Barcode.ean13()
            .make('1234567890128', width: 600, height: 120)
            .whereType<BarcodeBar>()) {
      if (barre.black) {
        img.fillRect(
          image,
          x1: 100 + barre.left.round(),
          x2: 100 + barre.right.round() - 1,
          y1: 220,
          y2: 339,
          color: img.ColorRgb8(0, 0, 0),
        );
      }
    }
    final photo = Uint8List.fromList(img.encodeJpg(image, quality: 95));
    expect(() => lireCodeBarresPhoto(photo), throwsFormatException);
    expect(detecterCodeSurPhoto(photo), '1234567890128');
  });

  test('matches returned photos only to their codes in the draft', () {
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    final premiere = photoAvecCodeBarres(photo, '001234567890');
    final seconde = photoAvecCodeBarres(photo, 'ART-123');
    final selection = associerPhotosSelection(
      [seconde, premiere],
      {'001234567890', 'ART-123', 'NON-CHOISI'},
    );
    expect(selection.keys, ['ART-123', '001234567890']);
    expect(selection['ART-123'], same(seconde));
    expect(selection['001234567890'], same(premiere));

    expect(
      () => associerPhotosSelection([seconde], {'001234567890'}),
      throwsFormatException,
    );
    expect(
      () => associerPhotosSelection([premiere, premiere], {'001234567890'}),
      throwsFormatException,
    );
    expect(
      () => associerPhotosSelection([premiere, Uint8List(0)], {'001234567890'}),
      throwsFormatException,
    );
    expect(
      () => associerPhotosSelection([], {'001234567890'}),
      throwsFormatException,
    );
  });

  test('keeps a tall photo bounded and the generated code readable', () {
    final image = img.Image(width: 40, height: 3000);
    img.fill(image, color: img.ColorRgb8(90, 130, 180));
    final photo = Uint8List.fromList(img.encodeJpg(image));
    final marquee = photoAvecCodeBarres(photo, '001234567890');
    final resultat = img.decodeJpg(marquee)!;
    expect(resultat.width, lessThanOrEqualTo(1600));
    expect(resultat.height, lessThanOrEqualTo(1834));
    expect(lireCodeBarresPhoto(marquee), '001234567890');
  });

  test('converts returned photos to JPEG only if the barcode survives', () {
    final image = img.Image(width: 720, height: 480);
    img.fill(image, color: img.ColorRgb8(90, 120, 160));
    final photo = photoAvecCodeBarres(
      Uint8List.fromList(img.encodePng(image)),
      'ART-123',
    );
    final png = Uint8List.fromList(img.encodePng(img.decodeJpg(photo)!));
    final resultat = preparerPhotoSelection(png, 'ART-123');
    expect(img.decodeJpg(resultat), isNotNull);
    expect(lireCodeBarresPhoto(resultat), 'ART-123');
    expect(() => preparerPhotoSelection(png, 'AUTRE'), throwsFormatException);
  });
}
