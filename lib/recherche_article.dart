import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'app.dart';
import 'article_image.dart';
import 'messages_erreur.dart';
import 'reconnaissance_photo.dart';
import 'vendeuse.dart' show ScannerPage;

final _reconnaissancePartagee = ReconnaissancePhoto();

String _normaliser(String texte) => texte.trim().toLowerCase();

List<Produit> filtrerArticles(List<Produit> articles, String recherche) {
  final termes = _normaliser(recherche).split(RegExp(r'\s+'))
    ..removeWhere((terme) => terme.isEmpty);
  if (termes.isEmpty) return articles;
  return articles.where((produit) {
    final texte = _normaliser('${produit.nom} ${produit.code}');
    return termes.every(texte.contains);
  }).toList();
}

/// Ouvre le scanner et retourne l'article dont le code-barres correspond.
Future<Produit?> scannerArticleCatalogue(
  BuildContext context,
  List<Produit> catalogue, {
  Future<String?> Function(BuildContext context)? ouvrirScanner,
}) async {
  final code =
      await (ouvrirScanner?.call(context) ??
          Navigator.push<String>(
            context,
            MaterialPageRoute(builder: (_) => const ScannerPage()),
          ));
  if (code == null || !context.mounted) return null;
  final correspondances = catalogue.where(
    (produit) => produit.code == code.trim(),
  );
  if (correspondances.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Article introuvable pour le code $code.')),
    );
    return null;
  }
  return correspondances.first;
}

/// Prend ou importe une photo puis propose les articles les plus proches.
Future<Produit?> rechercherArticleParPhoto(
  BuildContext context,
  List<Produit> catalogue, {
  ReconnaissancePhoto? reconnaissance,
}) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Prendre une photo'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choisir dans la galerie'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return null;
  try {
    final photo = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      requestFullMetadata: false,
    );
    if (photo == null || !context.mounted) return null;
    final contenu = await photo.readAsBytes();
    if (!context.mounted) return null;
    return await showModalBottomSheet<Produit>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _FeuilleRecherchePhoto(
        photo: contenu,
        catalogue: catalogue,
        reconnaissance: reconnaissance ?? _reconnaissancePartagee,
      ),
    );
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de lire la photo : ${texteErreur(error)}'),
        ),
      );
    }
    return null;
  }
}

class _FeuilleRecherchePhoto extends StatefulWidget {
  const _FeuilleRecherchePhoto({
    required this.photo,
    required this.catalogue,
    required this.reconnaissance,
  });

  final Uint8List photo;
  final List<Produit> catalogue;
  final ReconnaissancePhoto reconnaissance;

  @override
  State<_FeuilleRecherchePhoto> createState() => _FeuilleRecherchePhotoState();
}

class _FeuilleRecherchePhotoState extends State<_FeuilleRecherchePhoto> {
  String? _progression = 'Analyse de la photo…';
  String? _message;
  List<PropositionPhoto> _propositions = [];
  bool _manuel = false;
  String _recherche = '';

  @override
  void initState() {
    super.initState();
    _analyser();
  }

  Future<void> _analyser() async {
    try {
      final resultat = await widget.reconnaissance.rechercher(
        widget.photo,
        widget.catalogue,
        progression: (termine, total) {
          if (mounted) {
            setState(
              () => _progression = 'Analyse des articles : $termine / $total',
            );
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _propositions = resultat.propositions;
        _manuel = resultat.propositions.isEmpty;
        _message = resultat.propositions.isEmpty
            ? 'Aucune proposition disponible. Choisissez l’article manuellement.'
            : 'Vérifiez la photo et choisissez l’article correspondant.';
        _progression = null;
      });
    } catch (error) {
      debugPrint('Reconnaissance photo indisponible : $error');
      if (!mounted) return;
      setState(() {
        _manuel = true;
        _message =
            'Reconnaissance indisponible. Choisissez l’article manuellement.';
        _progression = null;
      });
    }
  }

  Widget _tuile(Produit produit) => ListTile(
    leading: ArticleImage(chemin: produit.imageUrl, code: produit.code),
    title: Text(produit.nom),
    subtitle: Text('Code ${produit.code}'),
    onTap: () => Navigator.pop(context, produit),
  );

  @override
  Widget build(BuildContext context) {
    final articles = filtrerArticles(widget.catalogue, _recherche);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Image.memory(
                widget.photo,
                height: 100,
                cacheWidth: 400,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) =>
                    const Text('Impossible de lire la photo sélectionnée.'),
              ),
            ),
            if (_progression != null) ...[
              Text(_progression!),
              const Padding(
                padding: EdgeInsets.all(12),
                child: LinearProgressIndicator(),
              ),
            ],
            if (_message != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(_message!, textAlign: TextAlign.center),
              ),
            if (_manuel)
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  onChanged: (valeur) => setState(() => _recherche = valeur),
                  decoration: const InputDecoration(
                    hintText: 'Rechercher un article…',
                    prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
            Expanded(
              child: ListView(
                children: [
                  if (!_manuel) ...[
                    for (final proposition in _propositions)
                      _tuile(proposition.produit),
                    if (_progression == null)
                      TextButton(
                        onPressed: () => setState(() => _manuel = true),
                        child: const Text(
                          'AUCUNE CORRESPONDANCE — CHOISIR MANUELLEMENT',
                        ),
                      ),
                  ] else ...[
                    if (articles.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Aucun article trouvé.'),
                      ),
                    for (final produit in articles) _tuile(produit),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
