import 'package:flutter/material.dart';

import 'galerie_articles.dart';
import 'supabase_service.dart';

class ArticleImage extends StatefulWidget {
  const ArticleImage({
    super.key,
    required this.chemin,
    this.code,
    this.taille = 56,
    this.conserverPhotoHistorique = false,
  });

  final String? chemin;
  final String? code;
  final double taille;
  final bool conserverPhotoHistorique;

  @override
  State<ArticleImage> createState() => _ArticleImageState();
}

class _ArticleImageState extends State<ArticleImage> {
  late Future<String> _url;

  @override
  void initState() {
    super.initState();
    _url = Supa.urlImage(widget.chemin);
  }

  @override
  void didUpdateWidget(covariant ArticleImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.chemin != oldWidget.chemin) {
      _url = Supa.urlImage(widget.chemin);
    }
  }

  Widget _logo() => Container(
    width: widget.taille,
    height: widget.taille,
    decoration: BoxDecoration(
      color: const Color(0xFFF2EDF5),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          Icons.storefront,
          size: widget.taille * 0.48,
          color: const Color(0xFF8C152B),
        ),
        Text(
          'DIVINA LLC',
          textScaler: TextScaler.noScaling,
          style: TextStyle(
            fontSize: widget.taille * 0.11,
            fontWeight: FontWeight.w900,
            color: const Color(0xFF8C152B),
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final contenu = widget.chemin == null || widget.chemin!.isEmpty
        ? _logo()
        : FutureBuilder<String>(
            future: _url,
            builder: (context, snapshot) {
              final url = snapshot.data;
              if (url == null || url.isEmpty) return _logo();
              return ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Image.network(
                  url,
                  width: widget.taille,
                  height: widget.taille,
                  fit: BoxFit.cover,
                  errorBuilder: (context, error, stackTrace) => _logo(),
                ),
              );
            },
          );
    if ((widget.chemin == null || widget.chemin!.isEmpty) &&
        (widget.code == null || widget.code!.isEmpty)) {
      return contenu;
    }
    return Semantics(
      button: true,
      label: 'Voir les photos de l’article',
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => GalerieArticlePage(
              code: widget.code,
              photoInitiale: widget.chemin,
              conserverPhotoHistorique: widget.conserverPhotoHistorique,
            ),
          ),
        ),
        child: contenu,
      ),
    );
  }
}
