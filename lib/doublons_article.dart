import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app.dart';
import 'article_image.dart';
import 'details_article.dart';
import 'recherche_article.dart';
import 'reconnaissance_photo.dart';

String _normaliserNom(String nom) {
  const accents = 'àáâäãåçèéêëìíîïñòóôöõùúûüýÿœæ';
  const substitutions = [
    'a',
    'a',
    'a',
    'a',
    'a',
    'a',
    'c',
    'e',
    'e',
    'e',
    'e',
    'i',
    'i',
    'i',
    'i',
    'n',
    'o',
    'o',
    'o',
    'o',
    'o',
    'u',
    'u',
    'u',
    'u',
    'y',
    'y',
    'oe',
    'ae',
  ];
  final texte = StringBuffer();
  for (final caractere in nom.toLowerCase().runes) {
    final lettre = String.fromCharCode(caractere);
    final index = accents.indexOf(lettre);
    texte.write(index < 0 ? lettre : substitutions[index]);
  }
  return texte
      .toString()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
}

bool nomsArticlesProches(String premier, String second) {
  final a = _normaliserNom(premier);
  final b = _normaliserNom(second);
  if (a.isEmpty || b.isEmpty) return false;
  if (a == b) return true;
  final longueur = math.max(a.length, b.length);
  if (longueur < 4 || (a.length - b.length).abs() / longueur > 0.22) {
    return false;
  }
  var avant = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final courant = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      courant[j] = math.min(
        math.min(courant[j - 1] + 1, avant[j] + 1),
        avant[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1),
      );
    }
    avant = courant;
  }
  return avant.last / longueur <= 0.22;
}

class CorrespondanceArticle {
  const CorrespondanceArticle({
    required this.produit,
    required this.archive,
    required this.nomProche,
    this.similaritePhoto,
  });

  final Produit produit;
  final bool archive;
  final bool nomProche;
  final double? similaritePhoto;
}

List<CorrespondanceArticle> trouverDoublonsArticles({
  required String nom,
  required List<Produit> actifs,
  required List<Produit> archives,
  List<PropositionPhoto> photos = const [],
}) {
  final similarites = <String, double>{
    for (final photo in photos)
      if (photo.similarite >= 0.8) photo.produit.code: photo.similarite,
  };
  final resultat = <CorrespondanceArticle>[];
  for (final (liste, archive) in [(actifs, false), (archives, true)]) {
    for (final produit in liste) {
      final nomProche = nomsArticlesProches(nom, produit.nom);
      final similarite = similarites[produit.code];
      if (nomProche || similarite != null) {
        resultat.add(
          CorrespondanceArticle(
            produit: produit,
            archive: archive,
            nomProche: nomProche,
            similaritePhoto: similarite,
          ),
        );
      }
    }
  }
  resultat.sort((a, b) {
    if (a.nomProche != b.nomProche) return a.nomProche ? -1 : 1;
    final ordre = (b.similaritePhoto ?? -1).compareTo(a.similaritePhoto ?? -1);
    return ordre != 0 ? ordre : a.produit.nom.compareTo(b.produit.nom);
  });
  return resultat;
}

Future<bool> confirmerCreationMalgreDoublons(
  BuildContext context,
  List<CorrespondanceArticle> correspondances, {
  int imagesIndisponibles = 0,
}) async {
  return await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (context) => AlertDialog(
          title: Text(
            correspondances.isEmpty
                ? 'Analyse des photos incomplète'
                : 'Articles similaires détectés',
          ),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    correspondances.isEmpty
                        ? 'Aucune correspondance détectée parmi les photos disponibles.'
                        : 'Comparez ces articles avant de continuer.',
                  ),
                  if (imagesIndisponibles > 0)
                    Text(
                      '$imagesIndisponibles article(s) sans photo comparable.',
                    ),
                  if (correspondances.isNotEmpty)
                    ListeArticlesFiltrable<CorrespondanceArticle>(
                      articles: correspondances,
                      scannerRecherche: true,
                      texteRecherche: (correspondance) =>
                          '${correspondance.produit.nom} ${correspondance.produit.code}',
                      construire: (context, correspondance) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: ArticleImage(
                          chemin: correspondance.produit.imageUrl,
                          taille: 56,
                        ),
                        title: Text(correspondance.produit.nom),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Réf. ${correspondance.produit.code}'
                              '${correspondance.archive ? ' · Archivé' : ''}\n'
                              '${correspondance.nomProche ? 'Nom similaire' : ''}'
                              '${correspondance.nomProche && correspondance.similaritePhoto != null ? ' · ' : ''}'
                              '${correspondance.similaritePhoto == null ? '' : 'Photo ${(correspondance.similaritePhoto! * 100).round()} %'}',
                            ),
                            DetailsArticle(
                              produit: correspondance.produit,
                              role: 'PROPRIETAIRE',
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('ANNULER LA CRÉATION'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(
                correspondances.isEmpty
                    ? 'CONTINUER QUAND MÊME'
                    : 'IGNORER ET CONTINUER',
              ),
            ),
          ],
        ),
      ) ??
      false;
}
