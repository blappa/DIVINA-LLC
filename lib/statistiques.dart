import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'cadre_liste_vide.dart';

class StatistiquesPage extends StatefulWidget {
  const StatistiquesPage({super.key});
  @override
  State<StatistiquesPage> createState() => _StatistiquesPageState();
}

class _StatistiquesPageState extends State<StatistiquesPage> {
  String periode = 'Semaine'; // Semaine, Mois, Année

  List<Map<String, dynamic>> _ventesDeLaSemaine() {
    final maintenant = DateTime.now();
    final debut = maintenant.subtract(Duration(days: maintenant.weekday - 1));
    final jours = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
    final resultats = <Map<String, dynamic>>[];

    for (var i = 0; i < 7; i++) {
      final jour = DateTime(debut.year, debut.month, debut.day + i);
      int total = 0;
      for (final vente in Donnees.ventesJour) {
        if (vente['is_delivery_fee'] == true) continue;
        final date = DateTime.tryParse(
          vente['created_at']?.toString() ?? '',
        )?.toLocal();
        if (date != null &&
            date.year == jour.year &&
            date.month == jour.month &&
            date.day == jour.day) {
          total += (vente['total'] as num).toInt();
        }
      }
      resultats.add({'jour': jours[i], 'total': total});
    }
    return resultats;
  }

  @override
  Widget build(BuildContext context) {
    final caMois = Donnees.caMois;
    final moisActuel = caMois.isEmpty ? 0 : caMois.last['ca'] as int;
    final moisPrecedent = caMois.length < 2
        ? 0
        : caMois[caMois.length - 2]['ca'] as int;
    final diff = moisActuel - moisPrecedent;
    final pct = moisPrecedent == 0
        ? '0.0'
        : (diff / moisPrecedent * 100).toStringAsFixed(1);
    final maxCa = caMois.isEmpty
        ? 1
        : caMois.map((e) => e['ca'] as int).reduce((a, b) => a > b ? a : b);
    final ventesSemaine = _ventesDeLaSemaine();
    final maxJour = ventesSemaine.isEmpty
        ? 1
        : ventesSemaine
              .map((e) => e['total'] as int)
              .reduce((a, b) => a > b ? a : b);

    Map<String, int> parProduit = {};
    for (var v in ventesProduitsDuJour(Donnees.ventesJour)) {
      final produit = v['produit']?.toString() ?? 'Article';
      parProduit[produit] =
          (parProduit[produit] ?? 0) + ((v['total'] as num?)?.toInt() ?? 0);
    }
    var top3 = parProduit.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    top3 = top3.take(3).toList();

    int totalPeriode = 0;
    if (periode == 'Semaine')
      totalPeriode = ventesSemaine.fold(0, (s, e) => s + (e['total'] as int));
    if (periode == 'Mois') totalPeriode = moisActuel;
    if (periode == 'Année')
      totalPeriode = caMois.fold(0, (s, e) => s + (e['ca'] as int));

    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: const Text(
          'Statistiques - PROPRIÉTAIRE',
          textAlign: TextAlign.center,
        ),
      ),
      // ===== CENTRÉ ICI =====
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: ['Semaine', 'Mois', 'Année'].map((p) {
                      final actif = p == periode;
                      return Expanded(
                        child: GestureDetector(
                          onTap: () => setState(() => periode = p),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: actif ? bleuNuit : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              p,
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: actif ? Colors.white : Colors.grey,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 16),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: bleuNuit,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        'Chiffre d’affaires - $periode',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70),
                      ),
                      Text(
                        '$totalPeriode F',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 28,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        diff >= 0
                            ? '📈 +$diff F (+$pct%) vs mois précédent'
                            : '📉 $diff F ($pct%) vs mois précédent',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFFFFE9A8),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Ventes de la semaine - jour par jour',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: ventesSemaine.map((v) {
                          final h = maxJour == 0
                              ? 0.0
                              : (v['total'] as int) / maxJour * 110;
                          final isMax =
                              maxJour > 0 && (v['total'] as int) == maxJour;
                          return Expanded(
                            child: Column(
                              children: [
                                Text(
                                  '${((v['total'] as int) ~/ 1000)}k',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Container(
                                  height: h,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isMax ? dore : bleuNuit,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  v['jour'] as String,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Chiffre d’affaires mensuel',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      if (caMois.isEmpty)
                        const CadreListeVide('Aucune donnée mensuelle.'),
                      for (var m in caMois)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 40,
                                child: Text(
                                  m['mois'],
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: LinearProgressIndicator(
                                    value: (m['ca'] as int) / maxCa,
                                    minHeight: 14,
                                    backgroundColor: Colors.grey.shade200,
                                    valueColor: AlwaysStoppedAnimation(
                                      m == caMois.last ? dore : bleuNuit,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${m['ca']} F',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Text(
                            'Comparaison vs mois précédent :',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            diff >= 0 ? '+$pct% ✅' : '$pct% 🔻',
                            style: TextStyle(
                              color: diff >= 0 ? vertC : rougeC,
                              fontWeight: FontWeight.w900,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '🏆 Top 3 Produits du mois',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
                const SizedBox(height: 8),
                if (top3.isEmpty)
                  const CadreListeVide('Aucune vente de produit.'),
                for (int i = 0; i < top3.length; i++)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: i == 0 ? dore : bleuNuit,
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            top3[i].key,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        Text(
                          '${top3[i].value} F',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            color: bleuNuit,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
