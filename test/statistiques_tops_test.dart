import 'package:divina_shopping/statistiques.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'classe les cinq produits par quantité sur les trente derniers jours',
    () {
      final maintenant = DateTime.utc(2026, 12, 6, 12);
      Map<String, dynamic> vente(
        String code,
        String nom,
        int quantite,
        int total,
        DateTime date, {
        bool livraison = false,
      }) => {
        'article_code': code,
        'produit': nom,
        'qte': quantite,
        'total': total,
        'created_at': date.toIso8601String(),
        'is_delivery_fee': livraison,
      };

      final ventes = [
        vente('A', 'Même nom', 2, 200, maintenant),
        vente('A', 'Même nom', 2, 200, maintenant),
        vente('B', 'Même nom', 3, 9000, maintenant),
        vente('C', 'C', 2, 100, maintenant.subtract(const Duration(days: 30))),
        vente('D', 'D', 1, 100, maintenant),
        vente('E', 'E', 1, 50, maintenant),
        vente('F', 'F', 1, 25, maintenant),
        vente(
          'A',
          'Même nom',
          100,
          10000,
          maintenant.subtract(const Duration(days: 31)),
        ),
        vente(
          'A',
          'Même nom',
          100,
          10000,
          maintenant.add(const Duration(seconds: 1)),
        ),
        vente('A', 'Même nom', 100, 10000, maintenant, livraison: true),
      ];

      final tops = calculerTopProduits(ventes, maintenant: maintenant);
      expect(tops.map((p) => p.code), ['A', 'B', 'C', 'D', 'E']);
      expect(tops.first.quantite, 4);
      expect(tops.first.total, 400);
      expect(tops[1].total, 9000);
    },
  );
}
