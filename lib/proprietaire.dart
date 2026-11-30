import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'vendeuse.dart';
import 'statistiques.dart';
import 'approvisionnement.dart';
import 'supabase_service.dart';

class ProprietairePage extends StatefulWidget {
  const ProprietairePage({super.key});
  @override
  State<ProprietairePage> createState() => _P();
}

class _P extends State<ProprietairePage> {
  String filtre = 'TOUS', rech = '';
  bool enLigne = true;
  String derniereSynchro = '29/11/2026 - 14:32';
  int navIndex = 0; // 0=Dashboard, 1=Statistiques, 2=Employes

  int get ventesTotal {
    int s = 0;
    for (var v in Donnees.ventesJour) {
      s += (v['total'] as int);
    }
    return s;
  }

  int get coutTotal {
    int s = 0;
    for (var v in Donnees.ventesJour) {
      s += (v['cout'] as int);
    }
    return s;
  }

  int get depensesTotal {
    int s = 0;
    for (var d in Donnees.depenses) {
      s += (d['montant'] as int);
    }
    return s;
  }

  int get profitJour => ventesTotal - coutTotal;
  int get beneficeNetJour => profitJour - depensesTotal;
  double get marge => ventesTotal == 0 ? 0 : profitJour / ventesTotal * 100;
  int get caMoisActuel =>
      Donnees.caMois.isEmpty ? 0 : Donnees.caMois.last['ca'] as int;
  int get caMoisPrec => Donnees.caMois.length < 2
      ? 0
      : Donnees.caMois[Donnees.caMois.length - 2]['ca'] as int;
  double get evolMois =>
      caMoisPrec == 0 ? 0 : (caMoisActuel - caMoisPrec) / caMoisPrec * 100;
  int get beneficeMois => caMoisActuel - depensesTotal * 30;

  String get topProduit {
    if (Donnees.ventesJour.isEmpty) return 'Aucune vente';
    Map<String, int> q = {}, ca = {};
    for (var v in Donnees.ventesJour) {
      String p = v['produit'];
      q[p] = (q[p] ?? 0) + (v['qte'] as int);
      ca[p] = (ca[p] ?? 0) + (v['total'] as int);
    }
    String top = q.entries.reduce((a, b) => a.value > b.value ? a : b).key;
    return '$top - ${q[top]} ventes - ${ca[top]} FCFA';
  }

  String get topClient {
    if (Donnees.ventesJour.isEmpty) return 'Aucun client';
    Map<String, int> nb = {}, tot = {};
    for (var v in Donnees.ventesJour) {
      String c = v['client'];
      nb[c] = (nb[c] ?? 0) + 1;
      tot[c] = (tot[c] ?? 0) + (v['total'] as int);
    }
    String top = tot.entries.reduce((a, b) => a.value > b.value ? a : b).key;
    return '$top - ${nb[top]} achats - ${tot[top]} FCFA';
  }

  Future<void> sync() async {
    try {
      Donnees.produits = await Supa.getArticles();
      Donnees.ventesJour = await Supa.getVentes();
      Donnees.depenses = await Supa.getDepenses();
      Donnees.approvisionnements = await Supa.getApprovisionnements();
      GestionEmployes.liste = await Supa.getEmployes();
      setState(() {
        enLigne = true;
        derniereSynchro = 'Maintenant';
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Synchronisation reussie !'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (_) {
      setState(() => enLigne = false);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Synchronisation impossible'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void depense() {
    final c = TextEditingController(),
        l = TextEditingController(text: 'Depense');
    showDialog(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('Ajouter une Depense'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: l,
              decoration: const InputDecoration(labelText: 'Libelle'),
            ),
            TextField(
              controller: c,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Montant FCFA'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('ANNULER'),
          ),
          ElevatedButton(
            onPressed: () async {
              final montant = int.tryParse(c.text) ?? 0;
              if (l.text.trim().isEmpty || montant <= 0) return;
              try {
                await Supa.ajouterDepense(l.text.trim(), montant);
                setState(
                  () => Donnees.depenses.add({
                    'libelle': l.text.trim(),
                    'montant': montant,
                  }),
                );
                if (!mounted) return;
                Navigator.pop(x);
              } catch (_) {
                if (!mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Impossible d’enregistrer la dépense'),
                    backgroundColor: Colors.red,
                  ),
                );
              }
            },
            child: const Text('AJOUTER'),
          ),
        ],
      ),
    );
  }

  void appro() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const ApprovisionnementPage(role: 'Propriétaire'),
      ),
    ).then((_) => setState(() {}));
  }

  Future<void> ouvrirMenuAdmin(String entree) async {
    Navigator.pop(context);
    switch (entree) {
      case 'Tableau de bord':
      case 'Articles & stock':
      case 'Ventes & dépenses':
        return;
      case 'Vendre':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const VendeusePage()),
        );
        return;
      case 'Approvisionner le stock':
        appro();
        return;
      case 'Statistiques':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const StatistiquesPage()),
        );
        return;
      case 'Créer un profil / Utilisateurs':
        employe(null);
        return;
      case 'Synchronisation des données':
        await sync();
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

  void rapport() {
    showDialog(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('RAPPORT DU JOUR'),
        content: Text(
          'Ventes : $ventesTotal FCFA\nCout : $coutTotal FCFA\nProfit : $profitJour FCFA\nDepenses : $depensesTotal FCFA\nBenefice Net : $beneficeNetJour FCFA\nNb ventes : ${Donnees.ventesJour.length}',
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('FERMER'),
          ),
        ],
      ),
    );
  }

  void employe(Employe? e) {
    final pr = TextEditingController(text: e?.prenom ?? '');
    final id = TextEditingController(text: e?.nom ?? '');
    final email = TextEditingController(text: e?.email ?? '');
    String role = e?.role ?? 'VENDEUR';
    showDialog(
      context: context,
      builder: (x) => StatefulBuilder(
        builder: (x, sd) => AlertDialog(
          title: Text(e == null ? 'Nouvel Employé' : 'Modifier ${e.prenom}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pr,
                decoration: const InputDecoration(labelText: 'Prénom'),
              ),
              TextField(
                controller: id,
                decoration: const InputDecoration(labelText: 'Nom'),
              ),
              TextField(
                controller: email,
                enabled: e == null || e.email.isEmpty,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: 'E-mail',
                  helperText: e == null || e.email.isEmpty
                      ? 'Une invitation sera envoyée à cette adresse.'
                      : 'L’e-mail du compte Auth ne se modifie pas ici.',
                ),
              ),
              DropdownButton<String>(
                value: role,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(value: 'VENDEUR', child: Text('VENDEUR')),
                  DropdownMenuItem(
                    value: 'GESTIONNAIRE',
                    child: Text('GESTIONNAIRE'),
                  ),
                  DropdownMenuItem(
                    value: 'PROPRIETAIRE',
                    child: Text('PROPRIETAIRE'),
                  ),
                ],
                onChanged: (value) => sd(() => role = value ?? 'VENDEUR'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(x),
              child: const Text('ANNULER'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (pr.text.trim().isEmpty ||
                    id.text.trim().isEmpty ||
                    ((e == null || e.email.isEmpty) &&
                        email.text.trim().isEmpty)) {
                  return;
                }
                try {
                  if (e == null) {
                    final nouvelEmploye = Employe(
                      id: '',
                      prenom: pr.text.trim(),
                      nom: id.text.trim(),
                      email: email.text.trim().toLowerCase(),
                      role: role,
                      actif: true,
                      dateEntree: DateTime.now().toIso8601String().substring(
                        0,
                        10,
                      ),
                    );
                    final employeInvite = await Supa.inviterEmploye(
                      nouvelEmploye,
                    );
                    if (!mounted) return;
                    setState(() => GestionEmployes.liste.add(employeInvite));
                  } else if (e.email.isEmpty && email.text.trim().isNotEmpty) {
                    final employeInvite = await Supa.inviterEmploye(
                      Employe(
                        id: e.id,
                        prenom: pr.text.trim(),
                        nom: id.text.trim(),
                        email: email.text.trim().toLowerCase(),
                        role: role,
                        actif: e.actif,
                        dateEntree: e.dateEntree.isEmpty
                            ? DateTime.now().toIso8601String().substring(0, 10)
                            : e.dateEntree,
                      ),
                    );
                    if (!mounted) return;
                    final index = GestionEmployes.liste.indexOf(e);
                    if (index >= 0) {
                      setState(
                        () => GestionEmployes.liste[index] = employeInvite,
                      );
                    }
                  } else {
                    final ancienNom = e.nom;
                    e.prenom = pr.text.trim();
                    e.nom = id.text.trim();
                    e.role = role;
                    await Supa.modifierEmploye(e, ancienNom: ancienNom);
                    if (!mounted) return;
                    setState(() {});
                  }
                  if (!mounted || !x.mounted) return;
                  Navigator.pop(x);
                } catch (error) {
                  debugPrint('Échec de l’enregistrement de l’employé : $error');
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Impossible d’enregistrer ou d’inviter cet employé',
                      ),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              },
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
  }

  // CENTRÉ : titre + stat centrés
  Widget stat(String t, String v, Color c) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          t,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.grey, fontSize: 12),
        ),
        const SizedBox(height: 4),
        Text(
          v,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: c),
        ),
      ],
    ),
  );
  Widget titre(String t) => Center(
    child: Text(
      t,
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w900,
        color: bleuNuit,
      ),
    ),
  );

  void onNavTap(int i) {
    if (i == 1) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const StatistiquesPage()),
      );
      return;
    }
    setState(() => navIndex = i);
  }

  @override
  Widget build(BuildContext context) {
    List<Employe> lf = GestionEmployes.liste
        .where(
          (e) =>
              (filtre == 'TOUS' || e.role == filtre) &&
              (rech.isEmpty ||
                  e.prenom.toLowerCase().contains(rech.toLowerCase())),
        )
        .toList();
    List<Produit> alertes = Donnees.produits.where((p) => p.stock < 5).toList();
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: const Text(
          'PROPRIETAIRE - Grace - Yaounde',
          textAlign: TextAlign.center,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () => fermerSession(context),
          ),
        ],
      ),
      drawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            const DrawerHeader(
              decoration: BoxDecoration(color: rougeC),
              child: Text(
                'DIVINA LLC\nADMIN',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            for (final entree in const [
              ('Tableau de bord', Icons.dashboard),
              ('Vendre', Icons.point_of_sale),
              ('Approvisionner le stock', Icons.inventory),
              ('Commandes fournisseurs', Icons.pending_actions),
              ('Fournisseurs', Icons.local_shipping),
              ('Articles & stock', Icons.category),
              ('Réimprimer étiquette', Icons.local_printshop),
              ('Ventes & dépenses', Icons.receipt_long),
              ('Statistiques', Icons.bar_chart),
              ('Promotions', Icons.local_offer),
              ('Créer un profil / Utilisateurs', Icons.person_add),
              ('Activer / Bloquer un accès', Icons.manage_accounts),
              ('Voir / Mot de passe', Icons.lock),
              ('Synchronisation des données', Icons.sync),
            ])
              ListTile(
                leading: Icon(entree.$2),
                title: Text(entree.$1),
                onTap: () => ouvrirMenuAdmin(entree.$1),
              ),
          ],
        ),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: navIndex,
        selectedItemColor: rougeC,
        onTap: onNavTap,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.bar_chart),
            label: 'Statistiques',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.people), label: 'Employés'),
        ],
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
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: enLigne ? Colors.green.shade50 : Colors.red.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: enLigne ? Colors.green : Colors.red,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        enLigne ? Icons.wifi : Icons.wifi_off,
                        color: enLigne ? Colors.green : Colors.red,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              enLigne ? 'EN LIGNE' : 'HORS LIGNE',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: enLigne ? Colors.green : Colors.red,
                              ),
                            ),
                            Text(
                              'Derniere synchro : $derniereSynchro',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        onPressed: sync,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.black87,
                          foregroundColor: Colors.white,
                        ),
                        child: const Text('SYNCHRONISER'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const StatistiquesPage(),
                      ),
                    ),
                    icon: const Icon(Icons.bar_chart),
                    label: const Text('VOIR STATISTIQUES'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: bleuNuit,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const VendeusePage(),
                          ),
                        ),
                        icon: const Icon(Icons.point_of_sale),
                        label: const Text('VENDRE'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.black87,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 50),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: appro,
                        icon: const Icon(Icons.inventory),
                        label: const Text('APPROVISIONNER'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: bleuC,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 50),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: depense,
                        icon: const Icon(Icons.money_off),
                        label: const Text('AJOUT DEPENSE'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.orange,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: rapport,
                        icon: const Icon(Icons.description),
                        label: const Text('RAPPORT JOUR'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: vertC,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                titre('AUJOURD HUI'), const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: stat('Ventes Jour', '$ventesTotal FCFA', rougeC),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: stat(
                        'Depenses Jour',
                        '$depensesTotal FCFA',
                        Colors.orange,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: stat(
                        'Profit Jour',
                        '$profitJour FCFA',
                        Colors.green,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: stat(
                        'Marge',
                        '${marge.toStringAsFixed(1)} %',
                        bleuC,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.green,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    'BENEFICE NET DU JOUR : $beneficeNetJour FCFA  (Profit - Depenses)',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 15,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                titre('TOPS'), const SizedBox(height: 10),
                Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: Colors.amber,
                      child: Icon(Icons.star, color: Colors.white),
                    ),
                    title: const Text('Produit le plus vendu'),
                    subtitle: Text(topProduit),
                  ),
                ),
                Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: bleuC,
                      child: Icon(Icons.person, color: Colors.white),
                    ),
                    title: const Text('Client le plus fidele'),
                    subtitle: Text(topClient),
                  ),
                ),
                const SizedBox(height: 20),
                titre('CHIFFRE D AFFAIRES DU MOIS'), const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: stat('CA Mois', '$caMoisActuel FCFA', bleuNuit),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: stat(
                        'Mois precedent',
                        '$caMoisPrec FCFA',
                        Colors.grey,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        'Evolution : +${evolMois.toStringAsFixed(1)} % vs mois precedent',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: Colors.green,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Benefice Net Mois: $beneficeMois FCFA',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                titre('VENTES PAR VENDEUR'), const SizedBox(height: 10),
                for (var v in GestionEmployes.liste.where(
                  (e) => e.role == 'VENDEUR',
                ))
                  Card(
                    child: ListTile(
                      title: Text(
                        v.prenom,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '${Donnees.ventesJour.where((e) => e['vendeuse'] == v.prenom).length} ventes',
                      ),
                      trailing: Text(
                        '${Donnees.ventesJour.where((e) => e['vendeuse'] == v.prenom).fold<int>(0, (s, e) => s + (e['total'] as int))} FCFA',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: vertC,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                titre('ALERTES STOCK'), const SizedBox(height: 10),
                if (alertes.isEmpty)
                  const Text('Aucune alerte', textAlign: TextAlign.center),
                for (var p in alertes)
                  Card(
                    color: const Color(0xFFFFEBEE),
                    child: ListTile(
                      leading: const Icon(Icons.warning, color: Colors.red),
                      title: Text('${p.nom} - Stock bas : ${p.stock}'),
                      trailing: ElevatedButton(
                        onPressed: appro,
                        child: const Text('APPRO.'),
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                titre('ARTICLES EN STOCK'), const SizedBox(height: 10),
                for (var p in Donnees.produits)
                  Card(
                    child: ListTile(
                      title: Text(
                        p.nom,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '${p.prixVente} FCFA - ${p.categorie} - Code: ${p.code}',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.remove),
                            onPressed: () async {
                              if (p.stock <= 0) return;
                              p.stock--;
                              await Supa.updateStock(p.code, p.stock);
                              setState(() {});
                            },
                          ),
                          Text(
                            '${p.stock}',
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              color: p.stock < 5 ? Colors.red : Colors.green,
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.add),
                            onPressed: () async {
                              p.stock++;
                              await Supa.updateStock(p.code, p.stock);
                              setState(() {});
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                // ===== EMPLOYÉS CENTRÉ =====
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'EMPLOYES',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: bleuNuit,
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      onPressed: () => employe(null),
                      icon: const Icon(Icons.add),
                      label: const Text('AJOUTER'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: rougeC,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  onChanged: (v) => setState(() => rech = v),
                  decoration: InputDecoration(
                    hintText: 'Rechercher...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Center(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('TOUS'),
                        selected: filtre == 'TOUS',
                        onSelected: (_) => setState(() => filtre = 'TOUS'),
                      ),
                      ChoiceChip(
                        label: const Text('VENDEUR'),
                        selected: filtre == 'VENDEUR',
                        onSelected: (_) => setState(() => filtre = 'VENDEUR'),
                      ),
                      ChoiceChip(
                        label: const Text('GESTIONNAIRE'),
                        selected: filtre == 'GESTIONNAIRE',
                        onSelected: (_) =>
                            setState(() => filtre = 'GESTIONNAIRE'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                for (var e in lf)
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: e.role == 'PROPRIETAIRE'
                            ? rougeC
                            : e.role == 'GESTIONNAIRE'
                            ? vertC
                            : bleuC,
                        child: Text(
                          e.prenom.isEmpty ? '?' : e.prenom[0],
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                      title: Text(
                        '${e.prenom} - ${e.role}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text('Nom: ${e.nom} | ${e.email}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Switch(
                            value: e.actif,
                            activeColor: Colors.green,
                            onChanged: (v) async {
                              e.actif = v;
                              await Supa.modifierEmploye(e);
                              if (!mounted) return;
                              setState(() {});
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.edit, color: Colors.blue),
                            onPressed: () => employe(e),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => employe(null),
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add),
        label: const Text('NOUVEL EMPLOYE'),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }
}
