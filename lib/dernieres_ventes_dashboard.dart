import 'package:flutter/material.dart';

import 'app.dart';
import 'article_image.dart';

class DernieresVentesDashboard extends StatefulWidget {
  const DernieresVentesDashboard({
    super.key,
    required this.ventes,
    required this.produits,
  });

  final List<Map<String, dynamic>> ventes;
  final List<Produit> produits;

  @override
  State<DernieresVentesDashboard> createState() =>
      _DernieresVentesDashboardState();
}

class _DernieresVentesDashboardState extends State<DernieresVentesDashboard> {
  final _defilement = ScrollController();

  @override
  void dispose() {
    _defilement.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final produitsParCode = <String, Produit>{};
    for (final produit in widget.produits) {
      produitsParCode[produit.code] = produit;
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 380),
      child: Scrollbar(
        controller: _defilement,
        child: ListView.builder(
          controller: _defilement,
          shrinkWrap: true,
          itemCount: widget.ventes.length,
          itemBuilder: (context, index) {
            final vente = widget.ventes[index];
            final nom = vente['produit']?.toString() ?? 'Article';
            final code = vente['article_code']?.toString();
            final photo = vente['image_produit_url']?.toString();
            final chemin = photo != null && photo.isNotEmpty
                ? photo
                : produitsParCode[code]?.imageUrl;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  ArticleImage(
                    chemin: chemin,
                    code: code,
                    taille: 48,
                    conserverPhotoHistorique: photo != null && photo.isNotEmpty,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      nom,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
                  Text(
                    '${vente['total']} F',
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      color: vertC,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
