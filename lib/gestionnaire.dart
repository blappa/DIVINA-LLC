import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'vendeuse.dart';
import 'supabase_service.dart';
import 'approvisionnement.dart';

class GestionnairePage extends StatefulWidget {
  const GestionnairePage({super.key});
  @override
  State<GestionnairePage> createState() => _GestionnairePageState();
}

class _GestionnairePageState extends State<GestionnairePage> {
  bool synchro = false;

  int get totalVentes {
    int s = 0;
    for (var e in Donnees.ventesJour) {
      s = s + (e['total'] as int);
    }
    return s;
  }

  int get totalDepenses {
    int s = 0;
    for (var e in Donnees.depenses) {
      s = s + (e['montant'] as int);
    }
    return s;
  }

  int get totalStock {
    int s = 0;
    for (var p in Donnees.produits) {
      s = s + p.stock;
    }
    return s;
  }

  List<Produit> get ruptures {
    List<Produit> liste = [];
    for (var p in Donnees.produits) {
      if (p.stock <= 3) {
        liste.add(p);
      }
    }
    return liste;
  }

  void ajouterDepense() {
    final l = TextEditingController();
    final m = TextEditingController();
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Ajouter une depense', textAlign: TextAlign.center),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: l,
                decoration: const InputDecoration(labelText: 'Ex: Transport'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: m,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Montant FCFA'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('ANNULER'),
            ),
            ElevatedButton(
              onPressed: () {
                if (l.text.isEmpty || m.text.isEmpty) return;
                () async {
                  final montant = int.tryParse(m.text) ?? 0;
                  await Supa.ajouterDepense(l.text, montant);
                  setState(
                    () => Donnees.depenses.add({
                      'libelle': l.text,
                      'montant': montant,
                    }),
                  );
                  Navigator.pop(context);
                }();
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: vertC,
                foregroundColor: Colors.white,
              ),
              child: const Text('AJOUTER'),
            ),
          ],
        );
      },
    );
  }

  void voirRapport() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Rapport du jour', textAlign: TextAlign.center),
          content: Text(
            'Ventes : $totalVentes FCFA\nDepenses : $totalDepenses FCFA\nSolde : ${totalVentes - totalDepenses} FCFA',
            textAlign: TextAlign.center,
          ),
          actions: [
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: vertC,
                  foregroundColor: Colors.white,
                ),
                child: const Text('FERMER'),
              ),
            ),
          ],
        );
      },
    );
  }

  void ouvrirApprovisionnement() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const ApprovisionnementPage(role: 'Gestionnaire'),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  void synchroniser() {
    setState(() => synchro = true);
    () async {
      try {
        Donnees.produits = await Supa.getArticles();
        Donnees.ventesJour = await Supa.getVentes();
        Donnees.depenses = await Supa.getDepenses();
        Donnees.approvisionnements = await Supa.getApprovisionnements();
        GestionEmployes.liste = await Supa.getEmployes();
        if (!mounted) return;
        setState(() => synchro = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Donnees synchronisees !'),
            backgroundColor: Colors.green,
          ),
        );
      } catch (_) {
        if (!mounted) return;
        setState(() => synchro = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Synchronisation impossible'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }();
  }

  Future<void> ouvrirMenuGestionnaire(String entree) async {
    Navigator.pop(context);
    switch (entree) {
      case 'Tableau de bord':
      case 'Ventes du jour':
      case 'Dépenses':
      case 'Articles & stock':
        return;
      case 'Vendre':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const VendeusePage()),
        );
        return;
      case 'Approvisionner le stock':
        ouvrirApprovisionnement();
        return;
      case 'Rapport du jour':
        voirRapport();
        return;
      case 'Synchronisation des données':
        synchroniser();
        return;
      default:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$entree sera disponible dans une prochaine mise à jour.',
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    Map<String, int> parVendeur = {};
    for (var v in Donnees.ventesJour) {
      String nom = v['vendeuse'];
      int total = v['total'] as int;
      if (parVendeur.containsKey(nom)) {
        parVendeur[nom] = parVendeur[nom]! + total;
      } else {
        parVendeur[nom] = total;
      }
    }
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        backgroundColor: vertC,
        foregroundColor: Colors.white,
        centerTitle: true,
        leading: Builder(
          builder: (context) => IconButton(
            icon: const Icon(Icons.menu),
            onPressed: () => Scaffold.of(context).openDrawer(),
            tooltip: 'Menu Gestionnaire',
          ),
        ),
        title: const Column(
          children: [
            Text(
              'Gestionnaire',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
            ),
            Text(
              'Boutique Divina LLC - Aujourd hui',
              style: TextStyle(fontSize: 11, color: Colors.white70),
            ),
          ],
        ),
      ),
      drawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            const DrawerHeader(
              decoration: BoxDecoration(color: vertC),
              child: Align(
                alignment: Alignment.bottomLeft,
                child: Text(
                  'DIVINA LLC\nGESTIONNAIRE',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ),
            for (final entree in const [
              ('Tableau de bord', Icons.dashboard),
              ('Vendre', Icons.point_of_sale),
              ('Approvisionner le stock', Icons.inventory),
              ('Nouveau produit', Icons.add_box),
              ('Réimprimer étiquette', Icons.local_printshop),
              ('Livraisons à effectuer', Icons.local_shipping),
              ('Commandes en attente', Icons.pending_actions),
              ('Articles & stock', Icons.category),
              ('Ventes du jour', Icons.receipt_long),
              ('Dépenses', Icons.payments),
              ('Rapport du jour', Icons.assessment),
              ('Synchronisation des données', Icons.sync),
              ('Mon mot de passe', Icons.lock),
            ])
              ListTile(
                leading: Icon(entree.$2),
                title: Text(entree.$1),
                onTap: () => ouvrirMenuGestionnaire(entree.$1),
              ),
          ],
        ),
      ),
      // ===== CENTRÉ ICI =====
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: kpiSimple(
                        'VENTES DU JOUR',
                        '$totalVentes F',
                        '${Donnees.ventesJour.length} ventes',
                        vertC,
                        Icons.trending_up_rounded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: kpiSimple(
                        'DEPENSES DU JOUR',
                        '$totalDepenses F',
                        '${Donnees.depenses.length} depenses',
                        rougeC,
                        Icons.money_off_rounded,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: kpiSimple(
                        'ARTICLES EN STOCK',
                        '$totalStock',
                        '${Donnees.produits.length} produits',
                        bleuC,
                        Icons.inventory_2_rounded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: kpiSimple(
                        'ALERTES RUPTURE',
                        '${ruptures.length}',
                        'Stock <= 3',
                        Colors.orange.shade800,
                        Icons.warning_amber_rounded,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text(
                  '3 actions rapides',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: bleuNuit,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: actionSimple(
                        bleuC,
                        Icons.qr_code_scanner_rounded,
                        'VENDRE',
                        'Scan ou manuel',
                        () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => const VendeusePage(),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: actionSimple(
                        vertC,
                        Icons.add_box_rounded,
                        'APPRO.',
                        'Ajouter stock',
                        ouvrirApprovisionnement,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: actionSimple(
                        Colors.grey.shade700,
                        Icons.sync_rounded,
                        'SYNCHRO.',
                        synchro ? 'En cours...' : 'Envoyer',
                        synchroniser,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                // ===== VENTES PAR VENDEUR CENTRÉ =====
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'Ventes par vendeur',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: bleuNuit,
                      ),
                    ),
                    const SizedBox(width: 10),
                    TextButton(
                      onPressed: voirRapport,
                      child: const Text(
                        'RAPPORT',
                        style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: vertC,
                        ),
                      ),
                    ),
                  ],
                ),
                for (var entry in parVendeur.entries)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: vertC.withValues(alpha: 0.12),
                          child: Text(
                            entry.key[0],
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              color: vertC,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            entry.key,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        Text(
                          '${entry.value} FCFA',
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                const Text(
                  'Alertes rupture',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: bleuNuit,
                  ),
                ),
                const SizedBox(height: 8),
                if (ruptures.isEmpty)
                  const Text('Aucune alerte', textAlign: TextAlign.center),
                for (var p in ruptures)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.shade50,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.warning_rounded, color: Colors.orange),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            '${p.nom} - Stock : ${p.stock} - Code ${p.code}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        TextButton(
                          onPressed: ouvrirApprovisionnement,
                          child: const Text('APPRO.'),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'Depenses du jour',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: bleuNuit,
                      ),
                    ),
                    const SizedBox(width: 10),
                    TextButton.icon(
                      onPressed: ajouterDepense,
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('AJOUTER'),
                      style: TextButton.styleFrom(foregroundColor: vertC),
                    ),
                  ],
                ),
                for (var d in Donnees.depenses)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            d['libelle'],
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        Text(
                          '-${d['montant']} F',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            color: rougeC,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                const Text(
                  'Dernieres ventes du jour',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: bleuNuit,
                  ),
                ),
                const SizedBox(height: 8),
                for (var v in Donnees.ventesJour.reversed)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${v['produit']}',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        Text(
                          '${v['total']} F',
                          style: const TextStyle(
                            fontWeight: FontWeight.w900,
                            color: vertC,
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 20),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton.icon(
                    onPressed: voirRapport,
                    icon: const Icon(Icons.assessment_rounded),
                    label: const Text(
                      'VOIR LE RAPPORT DU JOUR',
                      style: TextStyle(fontWeight: FontWeight.w900),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: bleuNuit,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget kpiSimple(String t, String v, String s, Color c, IconData i) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(i, color: c, size: 16),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  t,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: Colors.grey.shade600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            v,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: c,
            ),
          ),
          Text(
            s,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11, color: Colors.grey),
          ),
        ],
      ),
    );
  }

  Widget actionSimple(Color c, IconData i, String t, String s, VoidCallback f) {
    return InkWell(
      onTap: f,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(i, color: Colors.white, size: 26),
            const SizedBox(height: 4),
            Text(
              t,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 12,
              ),
            ),
            Text(
              s,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}
