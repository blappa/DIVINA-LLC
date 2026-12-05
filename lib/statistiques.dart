import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'supabase_service.dart';
import 'cadre_liste_vide.dart';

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

  @override
  void initState() {
    super.initState();
    _chargerDonneesTresorerie();
  }

  Future<void> _chargerDonneesTresorerie() async {
    try {
      setState(() {
        chargementSoldes = true;
        chargementHistorique = true;
      });
      final soldes = await Supa.getSoldesComptes();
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
      final desc = motif.isNotEmpty
          ? motif
          : (typeMouvement == 'TRANSFERT'
              ? 'Transfert $compteSource → $compteDest'
              : 'Retrait de $compteSource');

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
          const Text(
            'Historique des mouvements',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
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
                      title: Text(
                        mv['description'] as String? ?? type,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '${(mv['created_at'] as String).split('T')[0]}',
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
