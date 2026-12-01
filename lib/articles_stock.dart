import 'package:flutter/material.dart';

import 'app.dart';
import 'article_image.dart';

class ArticlesStockPage extends StatefulWidget {
  const ArticlesStockPage({
    super.key,
    required this.role,
    this.onCreateArticle,
    this.onImportProducts,
  });

  final String role;
  final VoidCallback? onCreateArticle;
  final Future<void> Function()? onImportProducts;

  @override
  State<ArticlesStockPage> createState() => _ArticlesStockPageState();
}

class _ArticlesStockPageState extends State<ArticlesStockPage> {
  bool _importEnCours = false;

  Future<void> _importer() async {
    final importer = widget.onImportProducts;
    if (importer == null || _importEnCours) return;
    setState(() => _importEnCours = true);
    try {
      await importer();
    } finally {
      if (mounted) setState(() => _importEnCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final proprietaire = widget.role == 'PROPRIETAIRE';
    final produits = Donnees.produits;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Articles & stock'),
        backgroundColor: proprietaire ? rougeC : vertC,
        foregroundColor: Colors.white,
      ),
      body: produits.isEmpty
          ? const Center(child: Text('Aucun article en stock.'))
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: produits.length,
              itemBuilder: (context, index) {
                final produit = produits[index];
                return Card(
                  child: ListTile(
                    leading: ArticleImage(chemin: produit.imageUrl),
                    title: Text(
                      produit.nom,
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      'Stock : ${produit.stock}  •  Code-barres : ${produit.code}',
                    ),
                    trailing: Text(
                      '${produit.prixVente} FCFA',
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: proprietaire
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (widget.onImportProducts != null)
                  FloatingActionButton.extended(
                    heroTag: 'importer-articles',
                    onPressed: _importEnCours ? null : _importer,
                    backgroundColor: bleuNuit,
                    foregroundColor: Colors.white,
                    icon: _importEnCours
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.upload_file),
                    label: Text(
                      _importEnCours ? 'IMPORTATION...' : 'IMPORTER EXCEL',
                    ),
                  ),
                if (widget.onCreateArticle != null) ...[
                  const SizedBox(height: 12),
                  FloatingActionButton.extended(
                    heroTag: 'nouvel-article',
                    onPressed: widget.onCreateArticle,
                    backgroundColor: rougeC,
                    foregroundColor: Colors.white,
                    icon: const Icon(Icons.add),
                    label: const Text('NOUVEL ARTICLE'),
                  ),
                ],
              ],
            )
          : null,
    );
  }
}
