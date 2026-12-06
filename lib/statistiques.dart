import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'supabase_service.dart';
import 'cadre_liste_vide.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:intl/intl.dart';

class StatistiquesPage extends StatefulWidget {
  const StatistiquesPage({super.key});
  @override
  State<StatistiquesPage> createState() => _StatistiquesPageState();
}

class _StatistiquesPageState extends State<StatistiquesPage> {
  String periode = 'Semaine'; // Semaine, Mois, Année
  Map<String, int> soldesComptes = {};
  List<Map<String, dynamic>> historiqueMouvements = [];
  bool chargementSoldes = false;
  bool chargementHistorique = false;
  
  // Calendrier et sélecteur de dates
  late DateTime dateDebut;
  late DateTime dateFin;
  String affichageCalendrier = 'Mois'; // Mois, Semaine personnalisée
  late DateTime moisAffiche; // Mois actuellement affiché dans le calendrier

  @override
  void initState() {
    super.initState();
    final aujourd = DateTime.now();
    dateFin = aujourd;
    dateDebut = aujourd.subtract(const Duration(days: 30));
    moisAffiche = DateTime.now();
    _chargerDonneesTresorerie();
  }

  Future<void> _chargerDonneesTresorerie() async {
    try {
      setState(() {
        chargementSoldes = true;
        chargementHistorique = true;
      });
      final soldes = await Supa.getSoldesComptes();
      // Fallback: si aucune donnée, utiliser 0 pour les deux comptes
      if (soldes.isEmpty) {
        soldes['ESPECE'] = 0;
        soldes['MOMO'] = 0;
      }
      final historique = await Supa.getHistoriqueMouvements();
      setState(() {
        soldesComptes = soldes;
        historiqueMouvements = historique;
        chargementSoldes = false;
        chargementHistorique = false;
      });
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erreur: $e')));
        setState(() {
          soldesComptes = {'ESPECE': 0, 'MOMO': 0};
          chargementSoldes = false;
          chargementHistorique = false;
        });
      }
    }
  }

  String _formatMontant(int montant) {
    if (montant == 0) {
      return '0 FCFA';
    }
    // Formater avec séparateur de milliers
    return '${montant.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (Match m) => '${m[1]} ')} FCFA';
  }

  Map<DateTime, int> _caParJourDansPeriode(DateTime debut, DateTime fin) {
    final resultats = <DateTime, int>{};
    var dateActuelle = DateTime(debut.year, debut.month, debut.day);
    final dateLimite = DateTime(fin.year, fin.month, fin.day).add(const Duration(days: 1));
    
    while (dateActuelle.isBefore(dateLimite)) {
      resultats[dateActuelle] = 0;
      dateActuelle = dateActuelle.add(const Duration(days: 1));
    }
    
    for (final vente in Donnees.ventesJour) {
      if (vente['is_delivery_fee'] == true) continue;
      final date = DateTime.tryParse(vente['created_at']?.toString() ?? '');
      if (date == null) continue;
      final dateJour = DateTime(date.year, date.month, date.day);
      if (dateJour.isAfter(DateTime(debut.year, debut.month, debut.day).subtract(const Duration(days: 1))) &&
          dateJour.isBefore(DateTime(fin.year, fin.month, fin.day).add(const Duration(days: 1)))) {
        resultats[dateJour] = (resultats[dateJour] ?? 0) + (vente['total'] as int? ?? 0);
      }
    }
    
    return resultats;
  }

  Map<DateTime, int> _commandesParJourDansPeriode(DateTime debut, DateTime fin) {
    final resultats = <DateTime, int>{};
    var dateActuelle = DateTime(debut.year, debut.month, debut.day);
    final dateLimite = DateTime(fin.year, fin.month, fin.day).add(const Duration(days: 1));
    
    while (dateActuelle.isBefore(dateLimite)) {
      resultats[dateActuelle] = 0;
      dateActuelle = dateActuelle.add(const Duration(days: 1));
    }
    
    for (final vente in Donnees.ventesJour) {
      if (vente['is_delivery_fee'] == true) continue;
      final date = DateTime.tryParse(vente['created_at']?.toString() ?? '');
      if (date == null) continue;
      final dateJour = DateTime(date.year, date.month, date.day);
      if (dateJour.isAfter(DateTime(debut.year, debut.month, debut.day).subtract(const Duration(days: 1))) &&
          dateJour.isBefore(DateTime(fin.year, fin.month, fin.day).add(const Duration(days: 1)))) {
        resultats[dateJour] = (resultats[dateJour] ?? 0) + 1;
      }
    }
    
    return resultats;
  }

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
    Map<String, int> parProduitQte = {};
    Map<String, String> codeParProduit = {};
    
    // For TOPS, use last 30 days instead of just today
    for (var v in ventesProduitsDernier30Jours(Donnees.ventesJour)) {
      final produit = v['produit']?.toString() ?? 'Article';
      final code = v['article_code']?.toString() ?? '';
      parProduit[produit] =
          (parProduit[produit] ?? 0) + ((v['total'] as num?)?.toInt() ?? 0);
      parProduitQte[produit] = (parProduitQte[produit] ?? 0) + (v['qte'] as int? ?? 0);
      codeParProduit[produit] = code;
    }
    
    var top3 = parProduit.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    top3 = top3.take(5).toList(); // Show top 5 instead of top 3

    // Produit le plus vendu
    final topProduitEntry = top3.isNotEmpty ? top3.first : null;
    final topProduitNom = topProduitEntry?.key ?? 'Aucun';
    final topProduitCode = topProduitEntry != null ? codeParProduit[topProduitEntry.key] ?? '' : '';
    final topProduitQte = topProduitEntry != null ? parProduitQte[topProduitEntry.key] ?? 0 : 0;
    final topProduitArticle = topProduitCode.isNotEmpty
        ? Donnees.produits.firstWhere(
            (p) => p.code == topProduitCode,
            orElse: () => Donnees.produits.first,
          )
        : null;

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
                // ===== SOLDES COMPTES =====
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.grey.shade200),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Soldes des comptes',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (chargementSoldes)
                        const Center(child: CircularProgressIndicator())
                      else if (soldesComptes.isEmpty)
                        const CadreListeVide('Aucune donnée de solde.')
                      else
                        Row(
                          children: [
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: bleuNuit.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Espèce',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      _formatMontant(soldesComptes['ESPECE'] ?? 0),
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w900,
                                        color: bleuNuit,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: dore.withOpacity(0.1),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'MoMo',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    Text(
                                      _formatMontant(soldesComptes['MOMO'] ?? 0),
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w900,
                                        color: dore,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                // ===== FORMULAIRE MOUVEMENT =====
                _FormulaireMovementTresorerie(
                  onMouvementComplete: _chargerDonneesTresorerie,
                ),
                const SizedBox(height: 16),
                // ===== HISTORIQUE MOUVEMENTS =====
                _HistoriqueMouvementsTresorerie(
                  mouvements: historiqueMouvements,
                  enChargement: chargementHistorique,
                ),
                const SizedBox(height: 16),
                // ===== STATISTIQUES VENTES (EXISTANT) =====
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
                // ===== SECTION TOPS =====
                Text(
                  '🏆 TOPS',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
                ),
                const SizedBox(height: 12),
                // Produit le plus vendu avec galerie photos
                if (topProduitArticle != null)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const CircleAvatar(
                                backgroundColor: dore,
                                child: Icon(Icons.star, color: Colors.white),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Produit le plus vendu',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: Colors.grey,
                                      ),
                                    ),
                                    Text(
                                      topProduitNom,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          // Galerie de photos
                          if (topProduitArticle != null && (topProduitArticle!.imageUrl?.isNotEmpty ?? false))
                            FutureBuilder<List<String>>(
                              future: _chargerToutesUrlsImageArticle(topProduitCode),
                              builder: (context, snapshot) {
                                if (snapshot.connectionState == ConnectionState.waiting) {
                                  return Container(
                                    height: 200,
                                    color: Colors.grey.shade200,
                                    child: const Center(
                                      child: CircularProgressIndicator(),
                                    ),
                                  );
                                }
                                
                                if (snapshot.hasData && snapshot.data!.isNotEmpty) {
                                  final imageUrls = snapshot.data!;
                                  return _buildGaleriePhotos(imageUrls);
                                }
                                
                                return Container(
                                  height: 200,
                                  color: Colors.grey.shade200,
                                  child: const Center(
                                    child: Icon(Icons.image_not_supported),
                                  ),
                                );
                              },
                            ),
                          const SizedBox(height: 12),
                          // Infos: prix achat, prix vente, quantité
                          Row(
                            children: [
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.blue.shade50,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: Colors.blue.shade200,
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      const Text(
                                        'Prix achat',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey,
                                        ),
                                      ),
                                      Text(
                                        '${topProduitArticle!.prixAchat} F',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.green.shade50,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: Colors.green.shade200,
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      const Text(
                                        'Prix vente',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey,
                                        ),
                                      ),
                                      Text(
                                        '${topProduitArticle!.prixVente} F',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    color: Colors.orange.shade50,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: Colors.orange.shade200,
                                    ),
                                  ),
                                  child: Column(
                                    children: [
                                      const Text(
                                        'Quantité',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: Colors.grey,
                                        ),
                                      ),
                                      Text(
                                        '$topProduitQte',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(
                        child: Text('Aucune vente de produit'),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                // ===== SECTION CALENDRIER =====
                Text(
                  '📅 Calendrier CA',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
                const SizedBox(height: 12),
                // Calendrier
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: Colors.grey.shade300),
                  ),
                  child: Builder(
                    builder: (context) {
                      final caParJour = _caParJourDansPeriode(dateDebut, dateFin);
                      return _buildCalendrierMensuel(caParJour);
                    },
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

  Widget _buildCalendrierMensuel(Map<DateTime, int> caParJour) {
    // Calendrier toujours pour le mois affiché (moisAffiche)
    final annee = moisAffiche.year;
    final mois = moisAffiche.month;
    final premierDuMois = DateTime(annee, mois, 1);
    final dernierDuMois = DateTime(annee, mois + 1, 0);
    
    final nbreJours = dernierDuMois.day;
    final joursAvant = premierDuMois.weekday - 1; // 0 = lundi
    
    // Calculer CA et commandes pour le mois affiché
    final caParJourMois = _caParJourDansPeriode(premierDuMois, dernierDuMois);
    final commandesParJourMois = _commandesParJourDansPeriode(premierDuMois, dernierDuMois);
    
    // Formater le mois/année
    final moisNom = ['Janvier', 'Février', 'Mars', 'Avril', 'Mai', 'Juin',
                      'Juillet', 'Août', 'Septembre', 'Octobre', 'Novembre', 'Décembre'][mois - 1];
    
    return Column(
      children: [
        // En-tête avec navigation et période
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            children: [
              // Navigation mois précédent/suivant avec dates période
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          moisAffiche = DateTime(moisAffiche.year, moisAffiche.month - 1);
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.blue.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.blue.shade200),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(Icons.chevron_left, size: 18, color: Colors.blue),
                            const SizedBox(width: 4),
                            Text(
                              '${premierDuMois.day} ${premierDuMois.month}.${premierDuMois.year % 100}',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Titre du mois
                  Text(
                    '$moisNom $annee',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          moisAffiche = DateTime(moisAffiche.year, moisAffiche.month + 1);
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.green.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.green.shade200),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              '${dernierDuMois.day} ${dernierDuMois.month}.${dernierDuMois.year % 100}',
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.chevron_right, size: 18, color: Colors.green),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        
        // En-têtes des jours
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: ['D', 'L', 'M', 'M', 'J', 'V', 'S'].map((j) {
              return Expanded(
                child: Text(
                  j,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                    color: Colors.grey,
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        
        // Grille des jours
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            childAspectRatio: 0.95,
          ),
          itemCount: joursAvant + nbreJours,
          itemBuilder: (context, index) {
            if (index < joursAvant) {
              return Container();
            }
            
            final jour = index - joursAvant + 1;
            final dateCell = DateTime(annee, mois, jour);
            final ca = caParJourMois[dateCell] ?? 0;
            final nbCommandes = commandesParJourMois[dateCell] ?? 0;
            final estAujourdhui = dateCell.year == DateTime.now().year &&
                dateCell.month == DateTime.now().month &&
                dateCell.day == DateTime.now().day;
            
            return Container(
              margin: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: ca > 0 ? Colors.blue.shade50 : Colors.grey.shade50,
                borderRadius: BorderRadius.circular(8),
                border: estAujourdhui 
                  ? Border.all(color: Colors.transparent)
                  : Border.all(color: Colors.grey.shade200, width: 1),
              ),
              child: estAujourdhui
                ? Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.blue,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            '$jour',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 11,
                              color: Colors.white,
                            ),
                          ),
                          if (ca > 0)
                            Text(
                              _formatMontantCourt(ca),
                              style: const TextStyle(
                                fontSize: 8,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          if (nbCommandes > 0)
                            Text(
                              '$nbCommandes cmd',
                              style: const TextStyle(
                                fontSize: 7,
                                color: Colors.white,
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.all(3),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          '$jour',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                          ),
                        ),
                        if (ca > 0)
                          Text(
                            _formatMontantCourt(ca),
                            style: const TextStyle(
                              fontSize: 8,
                              fontWeight: FontWeight.w600,
                              color: bleuNuit,
                            ),
                          ),
                        if (nbCommandes > 0)
                          Text(
                            '$nbCommandes',
                            style: const TextStyle(
                              fontSize: 7,
                              color: Colors.grey,
                            ),
                          ),
                      ],
                    ),
                  ),
            );
          },
        ),
      ],
    );
  }

  String _formatMontantCourt(int montant) {
    if (montant >= 1000000) {
      return '${(montant / 1000000).toStringAsFixed(1)}M';
    } else if (montant >= 1000) {
      return '${(montant / 1000).toStringAsFixed(0)}k';
    }
    return '$montant';
  }

  Future<String?> _chargerUrlImageArticle(String codeArticle) async {
    try {
      final photos = await Supa.getPhotosArticle(codeArticle);
      if (photos.isEmpty) return null;
      
      // Prioriser la photo principale
      final photoPrincipale = photos.firstWhere(
        (p) => p.principale,
        orElse: () => photos.first,
      );
      
      return await Supa.urlImage(photoPrincipale.chemin);
    } catch (e) {
      return null;
    }
  }

  Future<List<String>> _chargerToutesUrlsImageArticle(String codeArticle) async {
    try {
      final photos = await Supa.getPhotosArticle(codeArticle);
      if (photos.isEmpty) return [];
      
      final urls = <String>[];
      for (final photo in photos) {
        try {
          final url = await Supa.urlImage(photo.chemin);
          if (url != null) urls.add(url);
        } catch (e) {
          // Ignorer les photos défectueuses
        }
      }
      return urls;
    } catch (e) {
      return [];
    }
  }

  Widget _buildGaleriePhotos(List<String> imageUrls) {
    if (imageUrls.isEmpty) {
      return Container(
        height: 200,
        color: Colors.grey.shade200,
        child: const Center(child: Icon(Icons.image_not_supported)),
      );
    }

    final indexNotifier = ValueNotifier<int>(0);

    return ValueListenableBuilder<int>(
      valueListenable: indexNotifier,
      builder: (context, currentIndex, _) {
        final imageUrl = imageUrls[currentIndex];
        
        return Column(
          children: [
            // Image principale avec navigation
            Stack(
              children: [
                GestureDetector(
                  onTap: () {
                    showDialog(
                      context: context,
                      builder: (context) => _buildFullScreenGallery(imageUrls, currentIndex, indexNotifier),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(
                      children: [
                        Image.network(
                          imageUrl,
                          height: 200,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Container(
                            height: 200,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(Icons.image_not_supported),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 8,
                          right: 8,
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Icon(
                              Icons.zoom_in,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Flèche gauche
                if (imageUrls.length > 1)
                  Positioned(
                    left: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: GestureDetector(
                        onTap: () {
                          indexNotifier.value = (currentIndex - 1) % imageUrls.length;
                        },
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_back,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ),
                // Flèche droite
                if (imageUrls.length > 1)
                  Positioned(
                    right: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: GestureDetector(
                        onTap: () {
                          indexNotifier.value = (currentIndex + 1) % imageUrls.length;
                        },
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_forward,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            // Strip de miniatures
            if (imageUrls.length > 1) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 70,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: imageUrls.length,
                  itemBuilder: (context, index) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onTap: () {
                          indexNotifier.value = index;
                        },
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: index == currentIndex ? Colors.blue : Colors.grey.shade300,
                                width: index == currentIndex ? 2 : 1,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Image.network(
                              imageUrls[index],
                              width: 60,
                              height: 60,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                width: 60,
                                height: 60,
                                color: Colors.grey.shade200,
                                child: const Icon(Icons.image_not_supported, size: 20),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildFullScreenGallery(List<String> imageUrls, int initialIndex, ValueNotifier<int> indexNotifier) {
    return Dialog(
      backgroundColor: Colors.black,
      insetPadding: const EdgeInsets.all(0),
      child: ValueListenableBuilder<int>(
        valueListenable: indexNotifier,
        builder: (context, currentIndex, _) {
          return Stack(
            children: [
              InteractiveViewer(
                boundaryMargin: const EdgeInsets.all(100),
                minScale: 0.5,
                maxScale: 4,
                child: Image.network(
                  imageUrls[currentIndex],
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Center(
                    child: Icon(
                      Icons.image_not_supported,
                      color: Colors.white,
                      size: 48,
                    ),
                  ),
                ),
              ),
              // Flèche gauche
              if (imageUrls.length > 1)
                Positioned(
                  left: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: IconButton(
                      icon: const Icon(
                        Icons.arrow_back,
                        color: Colors.white,
                        size: 32,
                      ),
                      onPressed: () {
                        indexNotifier.value = (currentIndex - 1) % imageUrls.length;
                      },
                    ),
                  ),
                ),
              // Flèche droite
              if (imageUrls.length > 1)
                Positioned(
                  right: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: IconButton(
                      icon: const Icon(
                        Icons.arrow_forward,
                        color: Colors.white,
                        size: 32,
                      ),
                      onPressed: () {
                        indexNotifier.value = (currentIndex + 1) % imageUrls.length;
                      },
                    ),
                  ),
                ),
              // Compteur images
              Positioned(
                top: 16,
                left: 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${currentIndex + 1}/${imageUrls.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              // Bouton fermer
              Positioned(
                top: 16,
                right: 16,
                child: IconButton(
                  icon: const Icon(
                    Icons.close,
                    color: Colors.white,
                    size: 28,
                  ),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildListePeriode(Map<DateTime, int> caParJour) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: caParJour.length,
      itemBuilder: (context, index) {
        final entries = caParJour.entries.toList();
        final jour = entries[index].key;
        final ca = entries[index].value;
        
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: ca > 0 ? Colors.blue.shade50 : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${jour.day}/${jour.month}/${jour.year}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '$ca FCFA',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: ca > 0 ? bleuNuit : Colors.grey,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _FormulaireMovementTresorerie extends StatefulWidget {
  final VoidCallback onMouvementComplete;

  const _FormulaireMovementTresorerie({required this.onMouvementComplete});

  @override
  State<_FormulaireMovementTresorerie> createState() =>
      _FormulaireMovementTresorierieState();
}

class _FormulaireMovementTresorierieState
    extends State<_FormulaireMovementTresorerie> {
  String typeMouvement = 'TRANSFERT'; // TRANSFERT, RETRAIT
  int montant = 0;
  final ctrlMontant = TextEditingController();
  final ctrlDescription = TextEditingController();
  String compteSource = 'ESPECE';
  String compteDest = 'MOMO';
  bool enCours = false;

  @override
  void dispose() {
    ctrlMontant.dispose();
    ctrlDescription.dispose();
    super.dispose();
  }

  Future<void> _enregistrerMouvement() async {
    if (montant <= 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Montant invalide')));
      return;
    }

    setState(() => enCours = true);
    try {
      final motif = ctrlDescription.text.trim();
      final templateDesc = typeMouvement == 'TRANSFERT'
          ? 'Transfert $compteSource → $compteDest'
          : 'Retrait de $compteSource';
      
      final desc = motif.isNotEmpty
          ? '$templateDesc\n$motif'
          : templateDesc;

      await Supa.enregistrerMouvementTresorerie(
        type: typeMouvement,
        montant: montant,
        compteSourceType:
            typeMouvement == 'TRANSFERT' || typeMouvement == 'RETRAIT'
            ? compteSource
            : null,
        compteDestType: typeMouvement == 'TRANSFERT' ? compteDest : null,
        description: desc,
      );

      ctrlMontant.clear();
      ctrlDescription.clear();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Mouvement enregistré')));
        widget.onMouvementComplete();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erreur: $e')));
      }
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Mouvement de trésorerie',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: RadioListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Transfert'),
                  value: 'TRANSFERT',
                  groupValue: typeMouvement,
                  onChanged: (v) => setState(() => typeMouvement = v ?? ''),
                ),
              ),
              Expanded(
                child: RadioListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Retrait'),
                  value: 'RETRAIT',
                  groupValue: typeMouvement,
                  onChanged: (v) => setState(() => typeMouvement = v ?? ''),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrlMontant,
            decoration: InputDecoration(
              labelText: 'Montant (F)',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              suffixIcon: const Icon(Icons.attach_money),
            ),
            keyboardType: TextInputType.number,
            onChanged: (v) => setState(() => montant = int.tryParse(v) ?? 0),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrlDescription,
            decoration: InputDecoration(
              labelText: 'Motif / Description (optionnel)',
              hintText: 'Exemple: Paiement fournisseur, Dépôt banque',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              suffixIcon: const Icon(Icons.description),
            ),
            maxLines: 2,
          ),
          const SizedBox(height: 12),
          if (typeMouvement == 'TRANSFERT')
            Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField(
                        value: compteSource,
                        items: const [
                          DropdownMenuItem(
                            value: 'ESPECE',
                            child: Text('Espèce'),
                          ),
                          DropdownMenuItem(value: 'MOMO', child: Text('MoMo')),
                        ],
                        onChanged: (v) =>
                            setState(() => compteSource = v ?? 'ESPECE'),
                        decoration: InputDecoration(
                          labelText: 'De',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField(
                        value: compteDest,
                        items: const [
                          DropdownMenuItem(
                            value: 'ESPECE',
                            child: Text('Espèce'),
                          ),
                          DropdownMenuItem(value: 'MOMO', child: Text('MoMo')),
                        ],
                        onChanged: (v) =>
                            setState(() => compteDest = v ?? 'MOMO'),
                        decoration: InputDecoration(
                          labelText: 'Vers',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            )
          else
            Column(
              children: [
                DropdownButtonFormField(
                  value: compteSource,
                  items: const [
                    DropdownMenuItem(value: 'ESPECE', child: Text('Espèce')),
                    DropdownMenuItem(value: 'MOMO', child: Text('MoMo')),
                  ],
                  onChanged: (v) =>
                      setState(() => compteSource = v ?? 'ESPECE'),
                  decoration: InputDecoration(
                    labelText: 'Compte',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: enCours ? null : _enregistrerMouvement,
              style: ElevatedButton.styleFrom(
                backgroundColor: bleuNuit,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              child: enCours
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text(
                      'ENREGISTRER',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HistoriqueMouvementsTresorerie extends StatefulWidget {
  final List<Map<String, dynamic>> mouvements;
  final bool enChargement;

  const _HistoriqueMouvementsTresorerie({
    required this.mouvements,
    required this.enChargement,
  });

  @override
  State<_HistoriqueMouvementsTresorerie> createState() =>
      _HistoriqueMouvementsTresorierieState();
}

class _HistoriqueMouvementsTresorierieState
    extends State<_HistoriqueMouvementsTresorerie> {
  String periodeFiltrage = 'Tout'; // Tout, Aujourd'hui, Cette semaine, Ce mois

  List<Map<String, dynamic>> _filtrerParPeriode() {
    if (periodeFiltrage == 'Tout') return widget.mouvements;

    final maintenant = DateTime.now();
    final mouvementsFiltres = <Map<String, dynamic>>[];

    for (final mv in widget.mouvements) {
      final dateStr = mv['created_at'] as String;
      final date = DateTime.tryParse(dateStr)?.toLocal();
      if (date == null) continue;

      bool inclure = false;
      if (periodeFiltrage == 'Aujourd\'hui') {
        inclure =
            date.year == maintenant.year &&
            date.month == maintenant.month &&
            date.day == maintenant.day;
      } else if (periodeFiltrage == 'Cette semaine') {
        final debut = maintenant.subtract(
          Duration(days: maintenant.weekday - 1),
        );
        final fin = debut.add(const Duration(days: 6));
        inclure =
            date.isAfter(debut) && date.isBefore(fin.add(Duration(days: 1)));
      } else if (periodeFiltrage == 'Ce mois') {
        inclure =
            date.year == maintenant.year && date.month == maintenant.month;
      }

      if (inclure) mouvementsFiltres.add(mv);
    }

    return mouvementsFiltres;
  }

  Future<void> _exporterPDF() async {
    final mouvementsFiltres = _filtrerParPeriode();
    
    // Calculer les totaux par type
    int totalVersements = 0;
    int totalRetraits = 0;
    for (final mv in mouvementsFiltres) {
      final montant = (mv['montant'] as num?)?.toInt() ?? 0;
      if (mv['type'] == 'VERSEMENT') {
        totalVersements += montant;
      } else if (mv['type'] == 'RETRAIT') {
        totalRetraits += montant;
      }
    }
    
    final pdf = pw.Document();
    final formatter = DateFormat('dd/MM/yyyy');
    final now = DateTime.now();
    
    // Déterminer la période affichée
    String periodeTexte = 'Toute période';
    if (periodeFiltrage == 'Aujourd\'hui') {
      periodeTexte = 'Aujourd\'hui (${formatter.format(now)})';
    } else if (periodeFiltrage == 'Cette semaine') {
      final debut = now.subtract(Duration(days: now.weekday - 1));
      final fin = debut.add(const Duration(days: 6));
      periodeTexte = 'Semaine du ${formatter.format(debut)} au ${formatter.format(fin)}';
    } else if (periodeFiltrage == 'Ce mois') {
      periodeTexte = 'Mois de ${DateFormat('MMMM yyyy', 'fr_FR').format(now)}';
    }
    
    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(20),
        build: (pw.Context context) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text(
              'Historique des mouvements de trésorerie',
              style: pw.TextStyle(
                fontSize: 20,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              'Période: $periodeTexte',
              style: const pw.TextStyle(fontSize: 12),
            ),
            pw.Text(
              'Généré le ${formatter.format(now)} à ${DateFormat('HH:mm:ss').format(now)}',
              style: const pw.TextStyle(fontSize: 10),
            ),
            pw.SizedBox(height: 16),
            pw.Table(
              border: pw.TableBorder.all(),
              columnWidths: {
                0: const pw.FlexColumnWidth(2),
                1: const pw.FlexColumnWidth(3),
                2: const pw.FlexColumnWidth(1.5),
                3: const pw.FlexColumnWidth(1.5),
                4: const pw.FlexColumnWidth(2),
              },
              children: [
                pw.TableRow(
                  decoration: pw.BoxDecoration(
                    color: PdfColor(0.2, 0.2, 0.2),
                  ),
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        'Date',
                        style: pw.TextStyle(
                          color: PdfColor(1, 1, 1),
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        'Description',
                        style: pw.TextStyle(
                          color: PdfColor(1, 1, 1),
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        'Type',
                        style: pw.TextStyle(
                          color: PdfColor(1, 1, 1),
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        'Montant (F)',
                        style: pw.TextStyle(
                          color: PdfColor(1, 1, 1),
                          fontWeight: pw.FontWeight.bold,
                        ),
                        textAlign: pw.TextAlign.right,
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        'N° Commande',
                        style: pw.TextStyle(
                          color: PdfColor(1, 1, 1),
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
                ...mouvementsFiltres.map((mv) {
                  final dateStr = mv['created_at'] as String;
                  final date = DateTime.tryParse(dateStr)?.toLocal();
                  final dateFormatted = date != null ? formatter.format(date) : '';
                  final montant = (mv['montant'] as num?)?.toInt() ?? 0;
                  final numeroCommande = mv['numero_commande'] as String? ?? '-';
                  
                  return pw.TableRow(
                    children: [
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(8),
                        child: pw.Text(dateFormatted, style: const pw.TextStyle(fontSize: 10)),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(8),
                        child: pw.Text(
                          mv['description'] as String? ?? 'N/A',
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(8),
                        child: pw.Text(
                          mv['type'] as String,
                          style: const pw.TextStyle(fontSize: 10),
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(8),
                        child: pw.Text(
                          '$montant',
                          style: const pw.TextStyle(fontSize: 10),
                          textAlign: pw.TextAlign.right,
                        ),
                      ),
                      pw.Padding(
                        padding: const pw.EdgeInsets.all(8),
                        child: pw.Text(
                          numeroCommande,
                          style: const pw.TextStyle(fontSize: 9),
                        ),
                      ),
                    ],
                  );
                }),
              ],
            ),
            pw.SizedBox(height: 16),
            pw.Text(
              'RÉSUMÉ',
              style: pw.TextStyle(
                fontSize: 14,
                fontWeight: pw.FontWeight.bold,
              ),
            ),
            pw.SizedBox(height: 8),
            pw.Row(
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text('Total VERSEMENTS: $totalVersements F',
                          style: const pw.TextStyle(fontSize: 11)),
                      pw.Text('Total RETRAITS: $totalRetraits F',
                          style: const pw.TextStyle(fontSize: 11)),
                      pw.Text('SOLDE NET: ${totalVersements - totalRetraits} F',
                          style: pw.TextStyle(
                            fontSize: 11,
                            fontWeight: pw.FontWeight.bold,
                          )),
                    ],
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    
    await Printing.sharePdf(
      bytes: await pdf.save(),
      filename: 'historique_mouvements_${DateTime.now().toIso8601String()}.pdf',
    );
  }

  @override
  Widget build(BuildContext context) {
    final mouvementsFiltres = _filtrerParPeriode();
    final trop = mouvementsFiltres.length > 10;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Historique des mouvements',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
              ),
              FilledButton.icon(
                onPressed: _exporterPDF,
                icon: const Icon(Icons.picture_as_pdf, size: 18),
                label: const Text('EXPORTER PDF'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.deepOrange,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ['Tout', 'Aujourd\'hui', 'Cette semaine', 'Ce mois']
                  .map(
                    (p) => Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: Text(p),
                        selected: p == periodeFiltrage,
                        onSelected: (_) => setState(() => periodeFiltrage = p),
                      ),
                    ),
                  )
                  .toList(),
            ),
          ),
          const SizedBox(height: 12),
          if (widget.enChargement)
            const Center(child: CircularProgressIndicator())
          else if (mouvementsFiltres.isEmpty)
            const CadreListeVide('Aucun mouvement pour cette période.')
          else
            SizedBox(
              height: trop ? 400 : null,
              child: Scrollbar(
                child: ListView.separated(
                  shrinkWrap: true,
                  physics: trop
                      ? const AlwaysScrollableScrollPhysics()
                      : const NeverScrollableScrollPhysics(),
                  itemCount: mouvementsFiltres.length,
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (_, idx) {
                    final mv = mouvementsFiltres[idx];
                    final type = mv['type'] as String;
                    final icone = type == 'VERSEMENT'
                        ? Icons.arrow_downward
                        : type == 'RETRAIT'
                        ? Icons.arrow_upward
                        : Icons.swap_horiz;
                    final couleur = type == 'VERSEMENT'
                        ? vertC
                        : type == 'RETRAIT'
                        ? rougeC
                        : Colors.orange;
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: CircleAvatar(
                        backgroundColor: couleur.withOpacity(0.2),
                        child: Icon(icone, color: couleur),
                      ),
                      title: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: () {
                          final fullDesc = mv['description'] as String? ?? type;
                          final lines = fullDesc.split('\n');
                          return [
                            Text(
                              lines[0],
                              style: const TextStyle(fontWeight: FontWeight.bold),
                            ),
                            if (lines.length > 1) ...[
                              const SizedBox(height: 4),
                              Text(
                                lines.sublist(1).join('\n'),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.grey,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                            ],
                          ];
                        }(),
                      ),
                      subtitle: Text(
                        () {
                          final dateTimeStr = mv['created_at'] as String;
                          final parts = dateTimeStr.split('T');
                          final date = parts[0];
                          final time = parts.length > 1 ? parts[1].split('.')[0] : '00:00:00';
                          final timeFormatted = time.substring(0, 5);
                          return '$date $timeFormatted';
                        }(),
                        style: const TextStyle(fontSize: 11),
                      ),
                      trailing: Text(
                        '+${mv['montant']} F',
                        style: TextStyle(
                          fontWeight: FontWeight.w900,
                          color: couleur,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}
