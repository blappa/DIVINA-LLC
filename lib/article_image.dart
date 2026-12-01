import 'package:flutter/material.dart';

import 'supabase_service.dart';

class ArticleImage extends StatefulWidget {
  const ArticleImage({super.key, required this.chemin, this.taille = 56});

  final String? chemin;
  final double taille;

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
    if (widget.chemin == null || widget.chemin!.isEmpty) return _logo();
    return FutureBuilder<String>(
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
  }
}
