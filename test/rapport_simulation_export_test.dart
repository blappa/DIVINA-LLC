import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/rapport_simulation_export.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

LigneRapportSimulation ligne(String code, String? fournisseur, String? id) =>
    LigneRapportSimulation(
      produit: Produit(code, 'Article $code', 200, 1, 'Divers', 80),
      partCible: 300,
      quantite: 2,
      parSemaine: 1.5,
      aCommander: 1,
      fournisseurNom: fournisseur,
      fournisseurId: id,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final lignes = [
    ligne('001', 'Zulu', '1'),
    ligne('002', 'Alpha', '2'),
    ligne('003', null, null),
    ligne('004', 'Zulu', '1'),
  ];

  test('regroupe les fournisseurs et les articles sans fournisseur', () {
    final groupes = grouperSimulation(lignes);
    expect(groupes.map((g) => g.nom), [
      'Alpha',
      'Fournisseur non renseigné',
      'Zulu',
    ]);
    expect(groupes.last.lignes.map((l) => l.produit.code), ['001', '004']);
  });

  test('affiche le prix étranger en USD et conserve le coût FCFA', () {
    final article = LigneRapportSimulation(
      produit: Produit('010', 'Import', 3000, 0, 'Divers', 750),
      partCible: 3000,
      quantite: 2,
      parSemaine: 1,
      aCommander: 2,
      deviseAchat: 'USD',
      prixAchatUsd: 1.25,
    );
    expect(article.achatAffiche, '1.25 USD');
    expect(article.coutAchat, 1500);
    final sansPrixUsd = LigneRapportSimulation(
      produit: Produit('011', 'Import', 3000, 0, 'Divers', 750),
      partCible: 3000,
      quantite: 1,
      parSemaine: 1,
      aCommander: 1,
      deviseAchat: 'USD',
    );
    expect(sansPrixUsd.achatAffiche, '750 FCFA (prix USD manquant)');
    expect(lignes.first.achatAffiche, contains('localisation inconnue'));
    final bytes = creerExcelSimulation(
      lignes: [article],
      images: {},
      cible: 3000,
      debut: '2026-01-01',
      fin: '2026-01-31',
    );
    final feuille = ZipDecoder()
        .decodeBytes(bytes)
        .firstWhere((f) => f.name == 'xl/worksheets/sheet1.xml');
    expect(utf8.decode(feuille.content as List<int>), contains('1.25 USD'));
  });

  test('Excel contient les groupes, totaux et images aux bonnes lignes', () {
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 2, height: 2)),
    );
    final bytes = creerExcelSimulation(
      lignes: lignes,
      images: {'001': photo, '002': photo},
      cible: 1200,
      debut: '2026-01-01',
      fin: '2026-01-31',
    );
    final fichiers = {
      for (final fichier in ZipDecoder().decodeBytes(bytes))
        fichier.name: fichier,
    };
    final feuille = utf8.decode(
      fichiers['xl/worksheets/sheet1.xml']!.content as List<int>,
    );
    final dessin = utf8.decode(
      fichiers['xl/drawings/drawing1.xml']!.content as List<int>,
    );
    expect(
      feuille.indexOf('Fournisseur : Alpha'),
      lessThan(feuille.indexOf('Article 002')),
    );
    expect(
      feuille.indexOf('Article 002'),
      lessThan(feuille.indexOf('Fournisseur : Zulu')),
    );
    expect(feuille, contains('Fournisseur non renseigné'));
    expect(feuille, contains('1200 FCFA'));
    for (final titre in [
      'Part cible (FCFA)',
      'Achat / unité (devise fournisseur)',
      'Vente / unité (FCFA)',
      'Coût achat (devise fournisseur)',
      'Revenu prévu (FCFA)',
    ]) {
      expect(feuille, contains(titre));
    }
    expect(feuille, contains('640 FCFA'));
    expect(feuille, contains('<c r="H10"><v>1600</v></c>'));
    expect(feuille, contains('<c r="J4"><v>2</v></c>'));
    expect(dessin, contains('<xdr:row>3</xdr:row>'));
    expect(dessin, contains('<xdr:row>7</xdr:row>'));
    expect(fichiers, contains('xl/media/image1.jpeg'));
    expect(fichiers, contains('xl/media/image2.jpeg'));
  });

  test('PDF multipage inclut les images même pour un grand rapport', () async {
    final photo = Uint8List.fromList(
      img.encodeJpg(img.Image(width: 2, height: 2)),
    );
    final nombreusesLignes = List.generate(
      96,
      (i) => ligne('$i', i < 48 ? 'Alpha' : 'Zulu', i < 48 ? '1' : '2'),
    );
    final bytes = await creerPdfSimulation(
      lignes: nombreusesLignes,
      images: {for (final l in nombreusesLignes) l.produit.code: photo},
      cible: 28800,
      debut: '2026-01-01',
      fin: '2026-01-31',
    );
    final pdf = latin1.decode(bytes);
    expect(pdf, startsWith('%PDF'));
    expect(RegExp(r'/Subtype/Image\b').allMatches(pdf).length, 96);
    expect(RegExp(r'/Type/Page\b').allMatches(pdf).length, greaterThan(1));
  });
}
