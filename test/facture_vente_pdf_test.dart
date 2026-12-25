import 'dart:convert';

import 'package:divina_shopping/facture_vente_pdf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as image;
import 'package:pdf/widgets.dart' as pw;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final commande = <String, dynamic>{
    'reference': 'CV-000012-1234567',
    'client': 'Client',
    'adresse_livraison': 'Adresse',
    'cree_le': '2026-12-10T12:00:00Z',
    'montant_marchandise': 100,
    'frais_livraison': 50,
    'total': 150,
  };
  final ligne = <String, dynamic>{
    'produit': 'Article',
    'code': 'REF-A',
    'quantite': 2,
    'prix_unitaire': 50,
    'total': 100,
  };

  test('refuse une facture aux totaux incohérents', () async {
    await expectLater(
      genererFactureVentePdf(
        commande: {...commande, 'total': 151},
        lignes: [ligne],
        emission: DateTime.utc(2026, 12, 10),
      ),
      throwsFormatException,
    );
    await expectLater(
      genererFactureVentePdf(
        commande: commande,
        lignes: [
          {...ligne, 'total': 99},
        ],
        emission: DateTime.utc(2026, 12, 10),
      ),
      throwsFormatException,
    );
  });

  test('le reçu utilise le prix réellement encaissé', () async {
    final pdf = await genererFactureVentePdf(
      commande: {
        ...commande,
        'montant_reel_encaisse': 60,
        'total_reel_encaisse': 110,
      },
      lignes: [
        {...ligne, 'prix_recu_client': 30, 'total_recu_client': 60},
      ],
      emission: DateTime.utc(2026, 12, 10),
    );
    expect(ascii.decode(pdf.take(4).toList()), '%PDF');
    await expectLater(
      genererFactureVentePdf(
        commande: {
          ...commande,
          'montant_reel_encaisse': 60,
          'total_reel_encaisse': 111,
        },
        lignes: [
          {...ligne, 'prix_recu_client': 30, 'total_recu_client': 60},
        ],
        emission: DateTime.utc(2026, 12, 10),
      ),
      throwsFormatException,
    );
  });

  test(
    'le reçu public ne reprend que les données utiles et les prix payés',
    () async {
      final emission = DateTime.utc(2026, 12, 10);
      final commandePublique = {
        ...commande,
        'montant_reel_encaisse': 60,
        'total_reel_encaisse': 110,
      };
      final lignePublique = {
        ...ligne,
        'prix_recu_client': 30,
        'total_recu_client': 60,
      };
      Future<String> contenuPage(
        Map<String, dynamic> commande,
        Map<String, dynamic> ligne, {
        String statut = 'Livrée',
      }) async {
        final pdf = await genererRecuPublicPdf(
          commande: commande,
          lignes: [ligne],
          statutAffiche: statut,
          emission: emission,
        );
        final texte = latin1.decode(pdf);
        final debut = texte.indexOf('stream\n');
        final fin = texte.indexOf('\nendstream', debut);
        expect(debut, greaterThanOrEqualTo(0));
        expect(fin, greaterThan(debut));
        return texte.substring(debut, fin);
      }

      final contenu = await contenuPage(commandePublique, lignePublique);
      expect(
        await contenuPage(
          {
            ...commandePublique,
            'client': 'Autre client',
            'adresse_livraison': 'Autre adresse',
            'client_telephone': '237612345678',
            'paiement': 'MOMO',
            'montant_marchandise': 800,
            'total': 850,
          },
          {
            ...lignePublique,
            'code': 'REF-SECRET',
            'prix_unitaire': 400,
            'total': 800,
          },
        ),
        contenu,
      );
      expect(
        await contenuPage(commandePublique, lignePublique, statut: 'Annulée'),
        isNot(contenu),
      );
      expect(
        await contenuPage(
          {
            ...commandePublique,
            'montant_reel_encaisse': 80,
            'total_reel_encaisse': 130,
          },
          {...lignePublique, 'prix_recu_client': 40, 'total_recu_client': 80},
        ),
        isNot(contenu),
      );
      await expectLater(
        genererRecuPublicPdf(
          commande: commande,
          lignes: [ligne],
          statutAffiche: 'Livrée',
          emission: emission,
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'le reçu masque le téléphone sauf si son affichage est autorisé',
    () async {
      final emission = DateTime.utc(2026, 12, 10);
      final sansTelephone = await genererFactureVentePdf(
        commande: commande,
        lignes: [ligne],
        emission: emission,
      );
      final masque = await genererFactureVentePdf(
        commande: {...commande, 'client_telephone': '237612345678'},
        lignes: [ligne],
        emission: emission,
      );
      final visible = await genererFactureVentePdf(
        commande: {...commande, 'client_telephone': '237612345678'},
        lignes: [ligne],
        emission: emission,
        afficherTelephone: true,
      );
      String contenuPage(List<int> pdf) {
        final texte = latin1.decode(pdf);
        final debut = texte.indexOf('stream\n');
        final fin = texte.indexOf('\nendstream', debut);
        expect(debut, greaterThanOrEqualTo(0));
        expect(fin, greaterThan(debut));
        return texte.substring(debut, fin);
      }

      expect(contenuPage(masque), contenuPage(sansTelephone));
      expect(contenuPage(visible), isNot(contenuPage(sansTelephone)));
    },
  );

  test('génère une facture avec beaucoup de lignes', () async {
    final pdf = await genererFactureVentePdf(
      commande: {...commande, 'montant_marchandise': 8000, 'total': 8050},
      lignes: List.generate(80, (index) => {...ligne, 'code': 'REF-$index'}),
      emission: DateTime.utc(2026, 12, 10),
    );
    expect(ascii.decode(pdf.take(4).toList()), '%PDF');
  });

  test('conserve les photos distinctes de lignes du même article', () async {
    pw.MemoryImage photo(int red) {
      final pixels = image.Image(width: 2, height: 2);
      image.fill(pixels, color: image.ColorRgb8(red, 0, 0));
      return pw.MemoryImage(image.encodeJpg(pixels));
    }

    final pdf = await genererFactureVentePdf(
      commande: {...commande, 'montant_marchandise': 200, 'total': 250},
      lignes: [
        {...ligne, 'image_produit_url': 'a'},
        {...ligne, 'image_produit_url': 'b'},
      ],
      photos: {'a': photo(100), 'b': photo(200)},
      emission: DateTime.utc(2026, 12, 10),
    );
    expect(
      RegExp(r'/Subtype\s*/Image').allMatches(latin1.decode(pdf)).length,
      2,
    );
  });

  test('le reçu public conserve les photos des articles achetés', () async {
    final pixels = image.Image(width: 2, height: 2);
    image.fill(pixels, color: image.ColorRgb8(100, 0, 0));
    final pdf = await genererRecuPublicPdf(
      commande: {
        ...commande,
        'montant_reel_encaisse': 60,
        'total_reel_encaisse': 110,
      },
      lignes: [
        {
          ...ligne,
          'prix_recu_client': 30,
          'total_recu_client': 60,
          'image_produit_url': 'photo',
        },
      ],
      statutAffiche: 'Livrée',
      emission: DateTime.utc(2026, 12, 10),
      photos: {'photo': pw.MemoryImage(image.encodeJpg(pixels))},
    );
    expect(
      RegExp(r'/Subtype\s*/Image').allMatches(latin1.decode(pdf)).length,
      1,
    );
  });
}
