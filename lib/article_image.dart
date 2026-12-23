import 'dart:ui' show ImageFilter;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import 'cache_photos_produits.dart';
import 'galerie_articles.dart';
import 'supabase_service.dart';

class ArticleImage extends StatefulWidget {
  const ArticleImage({
    super.key,
    required this.chemin,
    this.code,
    this.taille = 56,
    this.conserverPhotoHistorique = false,
    this.nombrePhotos,
    this.ouvrirGalerie = true,
    this.onTap,
  });

  final String? chemin;
  final String? code;
  final double taille;
  final bool conserverPhotoHistorique;
  final int? nombrePhotos;
  final bool ouvrirGalerie;
  final VoidCallback? onTap;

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
                child: CachedNetworkImage(
                  imageUrl: url,
                  cacheKey: cleCachePhotoProduit(url),
                  cacheManager: cachePhotosProduits,
                  width: widget.taille,
                  height: widget.taille,
                  fit: BoxFit.cover,
                  memCacheWidth:
                      (widget.taille * MediaQuery.devicePixelRatioOf(context))
                          .ceil(),
                  placeholder: (context, url) => _logo(),
                  errorWidget: (context, url, error) => _logo(),
                ),
              );
            },
          );
    if ((!widget.ouvrirGalerie ||
            (widget.chemin == null || widget.chemin!.isEmpty)) &&
        (widget.code == null || widget.code!.isEmpty)) {
      return contenu;
    }
    if (!widget.ouvrirGalerie && widget.onTap == null) return contenu;
    final nombrePhotos = widget.nombrePhotos;
    return Semantics(
      button: widget.ouvrirGalerie || widget.onTap != null,
      label: widget.ouvrirGalerie || widget.onTap != null
          ? 'Voir les photos de l’article'
          : '',
      child: InkWell(
        onTap:
            widget.onTap ??
            (widget.ouvrirGalerie
                ? () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => GalerieArticlePage(
                        code: widget.code,
                        photoInitiale: widget.chemin,
                        conserverPhotoHistorique:
                            widget.conserverPhotoHistorique,
                      ),
                    ),
                  )
                : null),
        child: Stack(
          children: [
            contenu,
            if (nombrePhotos != null && nombrePhotos > 0)
              Positioned(
                left: 2,
                right: 2,
                bottom: 2,
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(9999),
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 4, sigmaY: 4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 2,
                        ),
                        color: const Color(0xA6000000),
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.photo_library_outlined,
                                size: 10,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                '$nombrePhotos ${nombrePhotos == 1 ? 'photo' : 'photos'}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
