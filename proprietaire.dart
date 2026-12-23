import 'package:flutter/material.dart';
import 'main.dart';
import 'vendeuse.dart';
import 'gestionnaire.dart';
import 'statistiques.dart';
import 'approvisionnement.dart';

class ProprietairePage extends StatefulWidget { const ProprietairePage({super.key}); @override State<ProprietairePage> createState() => _P(); }
class _P extends State<ProprietairePage> {
  String filtre = 'TOUS', rech = '';
  bool enLigne = true;
  String derniereSynchro = '29/11/2026 - 14:32';
  int navIndex = 0; // 0=Dashboard, 1=Statistiques, 2=Employes

  int get ventesTotal { int s = 0; for (var v in Donnees.ventesJour) { s += (v['total'] as int); } return s; }
  int get coutTotal { int s = 0; for (var v in Donnees.ventesJour) { s += (v['cout'] as int); } return s; }
  int get depensesTotal { int s = 0; for (var d in Donnees.depenses) { s += (d['montant'] as int); } return s; }
  int get profitJour => ventesTotal - coutTotal;
  int get beneficeNetJour => profitJour - depensesTotal;
  double get marge => ventesTotal == 0 ? 0 : profitJour / ventesTotal * 100;
  int get caMoisActuel => Donnees.caMois.last['ca'] as int;
  int get caMoisPrec => Donnees.caMois[Donnees.caMois.length - 2]['ca'] as int;
  double get evolMois => (caMoisActuel - caMoisPrec) / caMoisPrec * 100;
  int get beneficeMois => caMoisActuel - depensesTotal * 30;

  String get topProduit {
    Map<String, int> q = {}, ca = {};
    for (var v in Donnees.ventesJour) { String p = v['produit']; q[p] = (q[p] ?? 0) + (v['qte'] as int); ca[p] = (ca[p] ?? 0) + (v['total'] as int); }
    String top = q.entries.reduce((a, b) => a.value > b.value ? a : b).key;
    return '$top - ${q[top]} ventes - ${ca[top]} FCFA';
  }
  String get topClient {
    Map<String, int> nb = {}, tot = {};
    for (var v in Donnees.ventesJour) { String c = v['client']; nb[c] = (nb[c] ?? 0) + 1; tot[c] = (tot[c] ?? 0) + (v['total'] as int); }
    String top = tot.entries.reduce((a, b) => a.value > b.value ? a : b).key;
    return '$top - ${nb[top]} achats - ${tot[top]} FCFA';
  }

  void sync() { setState(() { enLigne = true; derniereSynchro = '29/11/2026 - Maintenant'; }); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Synchronisation reussie !'), backgroundColor: Colors.green)); }
  void depense() {
    final c = TextEditingController(), l = TextEditingController(text: 'Depense');
    showDialog(context: context, builder: (x) => AlertDialog(title: const Text('Ajouter une Depense'), content: Column(mainAxisSize: MainAxisSize.min, children: [TextField(controller: l, decoration: const InputDecoration(labelText: 'Libelle')), TextField(controller: c, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Montant FCFA'))]), actions: [TextButton(onPressed: () => Navigator.pop(x), child: const Text('ANNULER')), ElevatedButton(onPressed: () { setState(() { Donnees.depenses.add({'libelle': l.text, 'montant': int.tryParse(c.text) ?? 0}); }); Navigator.pop(x); }, child: const Text('AJOUTER'))]));
  }
  void appro() {
    Navigator.push(context, MaterialPageRoute(builder: (_) => const ApprovisionnementPage(role: 'Propriétaire'))).then((_) => setState(() {}));
  }
  void rapport() {
    showDialog(context: context, builder: (x) => AlertDialog(title: const Text('RAPPORT DU JOUR'), content: Text('Ventes : $ventesTotal FCFA\nCout : $coutTotal FCFA\nProfit : $profitJour FCFA\nDepenses : $depensesTotal FCFA\nBenefice Net : $beneficeNetJour FCFA\nNb ventes : ${Donnees.ventesJour.length}'), actions: [ElevatedButton(onPressed: () => Navigator.pop(x), child: const Text('FERMER'))]));
  }
  void employe(Employe? e) {
    final prenom = TextEditingController(text: e?.prenom ?? '');
    final nom = TextEditingController(text: e?.nom ?? '');
    final email = TextEditingController(text: e?.email ?? '');
    String role = e?.role ?? 'VENDEUR';
    showDialog(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshDialog) => AlertDialog(
          title: Text(e == null ? 'Nouvel Employé' : 'Modifier ${e.prenom}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: prenom,
                decoration: const InputDecoration(labelText: 'Prénom'),
              ),
              TextField(
                controller: nom,
                decoration: const InputDecoration(labelText: 'Nom'),
              ),
              TextField(
                controller: email,
                decoration: const InputDecoration(labelText: 'E-mail'),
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
                onChanged: (value) =>
                    refreshDialog(() => role = value ?? 'VENDEUR'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            ElevatedButton(
              onPressed: () {
                if (prenom.text.trim().isEmpty ||
                    nom.text.trim().isEmpty ||
                    email.text.trim().isEmpty) {
                  return;
                }
                setState(() {
                  if (e == null) {
                    GestionEmployes.liste.add(
                      Employe(
                        id: 'local-${DateTime.now().microsecondsSinceEpoch}',
                        prenom: prenom.text.trim(),
                        nom: nom.text.trim(),
                        email: email.text.trim(),
                        role: role,
                        actif: true,
                        dateEntree: '29/11/2026',
                      ),
                    );
                  } else {
                    e
                      ..prenom = prenom.text.trim()
                      ..nom = nom.text.trim()
                      ..email = email.text.trim()
                      ..role = role;
                  }
                });
                Navigator.pop(dialogContext);
              },
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
  }
  // CENTRÉ : titre + stat centrés
  Widget stat(String t, String v, Color c) => Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)), child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [Text(t, textAlign: TextAlign.center, style: const TextStyle(color: Colors.grey, fontSize: 12)), const SizedBox(height: 4), Text(v, textAlign: TextAlign.center, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: c))]));
  Widget titre(String t) => Center(child: Text(t, textAlign: TextAlign.center, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: bleuNuit)));

  void onNavTap(int i) {
    if (i == 1) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => const StatistiquesPage()));
      return;
    }
    setState(() => navIndex = i);
  }

  @override
  Widget build(BuildContext context) {
    List<Employe> lf = GestionEmployes.liste.where((e) => (filtre == 'TOUS' || e.role == filtre) && (rech.isEmpty || e.prenom.toLowerCase().contains(rech.toLowerCase()))).toList();
    List<Produit> alertes = Donnees.produits.where((p) => p.stock < 5).toList();
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(backgroundColor: rougeC, foregroundColor: Colors.white, centerTitle: true, title: const Text('PROPRIETAIRE - Grace - Yaounde', textAlign: TextAlign.center), actions: [IconButton(icon: const Icon(Icons.logout), onPressed: () => Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => const DivinaEntryPage())))]),
      drawer: Drawer(child: ListView(children: [const DrawerHeader(decoration: BoxDecoration(color: rougeC), child: Text('GRACE INDIA\nADMIN', style: TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w900))), ListTile(leading: const Icon(Icons.dashboard), title: const Text('Dashboard'), onTap: () => Navigator.pop(context)), ListTile(leading: const Icon(Icons.bar_chart), title: const Text('Statistiques'), onTap: () { Navigator.pop(context); Navigator.push(context, MaterialPageRoute(builder: (_) => const StatistiquesPage())); }), ListTile(leading: const Icon(Icons.point_of_sale), title: const Text('Caisse Vendeuse'), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VendeusePage()))), ListTile(leading: const Icon(Icons.store), title: const Text('Vue Gestionnaire'), onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GestionnairePage()))), ListTile(leading: const Icon(Icons.inventory), title: const Text('Approvisionnement'), onTap: () { Navigator.pop(context); appro(); })])),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: navIndex,
        selectedItemColor: rougeC,
        onTap: onNavTap,
        items: const [
          BottomNavigationBarItem(icon: Icon(Icons.dashboard), label: 'Dashboard'),
          BottomNavigationBarItem(icon: Icon(Icons.bar_chart), label: 'Statistiques'),
          BottomNavigationBarItem(icon: Icon(Icons.people), label: 'Employés'),
        ],
      ),
      // ===== CENTRÉ ICI =====
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: enLigne ? Colors.green.shade50 : Colors.red.shade50, borderRadius: BorderRadius.circular(12), border: Border.all(color: enLigne ? Colors.green : Colors.red)), child: Row(children: [Icon(enLigne ? Icons.wifi : Icons.wifi_off, color: enLigne ? Colors.green : Colors.red), const SizedBox(width: 10), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(enLigne ? 'EN LIGNE' : 'HORS LIGNE', style: TextStyle(fontWeight: FontWeight.w900, color: enLigne ? Colors.green : Colors.red)), Text('Derniere synchro : $derniereSynchro', style: const TextStyle(fontSize: 12))])), ElevatedButton(onPressed: sync, style: ElevatedButton.styleFrom(backgroundColor: Colors.black87, foregroundColor: Colors.white), child: const Text('SYNCHRONISER'))])),
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, height: 50, child: ElevatedButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StatistiquesPage())), icon: const Icon(Icons.bar_chart), label: const Text('VOIR STATISTIQUES (5.7)'), style: ElevatedButton.styleFrom(backgroundColor: bleuNuit, foregroundColor: Colors.white))),
        const SizedBox(height: 12),
        Row(children: [Expanded(child: ElevatedButton.icon(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VendeusePage())), icon: const Icon(Icons.point_of_sale), label: const Text('VENDRE'), style: ElevatedButton.styleFrom(backgroundColor: Colors.black87, foregroundColor: Colors.white, minimumSize: const Size(0, 50)))), const SizedBox(width: 10), Expanded(child: ElevatedButton.icon(onPressed: appro, icon: const Icon(Icons.inventory), label: const Text('APPROVISIONNER'), style: ElevatedButton.styleFrom(backgroundColor: bleuC, foregroundColor: Colors.white, minimumSize: const Size(0, 50))))]),
        const SizedBox(height: 10),
        Row(children: [Expanded(child: ElevatedButton.icon(onPressed: depense, icon: const Icon(Icons.money_off), label: const Text('AJOUT DEPENSE'), style: ElevatedButton.styleFrom(backgroundColor: Colors.orange, foregroundColor: Colors.white))), const SizedBox(width: 10), Expanded(child: ElevatedButton.icon(onPressed: rapport, icon: const Icon(Icons.description), label: const Text('RAPPORT JOUR'), style: ElevatedButton.styleFrom(backgroundColor: vertC, foregroundColor: Colors.white)))]),
        const SizedBox(height: 20),
        titre('AUJOURD HUI'), const SizedBox(height: 10),
        Row(children: [Expanded(child: stat('Ventes Jour', '$ventesTotal FCFA', rougeC)), const SizedBox(width: 10), Expanded(child: stat('Depenses Jour', '$depensesTotal FCFA', Colors.orange))]),
        const SizedBox(height: 10),
        Row(children: [Expanded(child: stat('Profit Jour', '$profitJour FCFA', Colors.green)), const SizedBox(width: 10), Expanded(child: stat('Marge', '${marge.toStringAsFixed(1)} %', bleuC))]),
        const SizedBox(height: 10),
        Container(width: double.infinity, padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.green, borderRadius: BorderRadius.circular(14)), child: Text('BENEFICE NET DU JOUR : $beneficeNetJour FCFA  (Profit - Depenses)', textAlign: TextAlign.center, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15))),
        const SizedBox(height: 20),
        titre('TOPS'), const SizedBox(height: 10),
        Card(child: ListTile(leading: const CircleAvatar(backgroundColor: Colors.amber, child: Icon(Icons.star, color: Colors.white)), title: const Text('Produit le plus vendu'), subtitle: Text(topProduit))),
        Card(child: ListTile(leading: const CircleAvatar(backgroundColor: bleuC, child: Icon(Icons.person, color: Colors.white)), title: const Text('Client le plus fidele'), subtitle: Text(topClient))),
        const SizedBox(height: 20),
        titre('CHIFFRE D AFFAIRES DU MOIS'), const SizedBox(height: 10),
        Row(children: [Expanded(child: stat('CA Mois', '$caMoisActuel FCFA', bleuNuit)), const SizedBox(width: 10), Expanded(child: stat('Mois precedent', '$caMoisPrec FCFA', Colors.grey))]),
        const SizedBox(height: 10),
        Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)), child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [Text('Evolution : +${evolMois.toStringAsFixed(1)} % vs mois precedent', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w900, color: Colors.green)), const SizedBox(height: 6), Text('Benefice Net Mois (exemple) : $beneficeMois FCFA', textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold))])),
        const SizedBox(height: 20),
        titre('VENTES PAR VENDEUSE'), const SizedBox(height: 10),
        for (var v in ['Amina', 'Fatou'])
          Card(child: ListTile(title: Text(v, style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text('${Donnees.ventesJour.where((e) => e['vendeuse'] == v).length} ventes'), trailing: Text('${Donnees.ventesJour.where((e) => e['vendeuse'] == v).fold<int>(0, (s, e) => s + (e['total'] as int))} FCFA', style: const TextStyle(fontWeight: FontWeight.w900, color: vertC)))),
        const SizedBox(height: 20),
        titre('PROMOTIONS A FAIRE'), const SizedBox(height: 10),
        const Card(color: Color(0xFFFFF3E0), child: ListTile(leading: Icon(Icons.warning, color: Colors.orange), title: Text('String Dentelle Beige - Stock trop eleve (35)'), subtitle: Text('Suggestion : Promo -10% ou 2 achetes = 1 offert'))),
        const Card(color: Color(0xFFFFEBEE), child: ListTile(leading: Icon(Icons.trending_down, color: Colors.red), title: Text('Nuisette Rose - Stock bas + ne se vend pas'), subtitle: Text('Suggestion : Baisser 9500 -> 8500 FCFA'))),
        const Card(color: Color(0xFFE8F5E9), child: ListTile(leading: Icon(Icons.card_giftcard, color: Colors.green), title: Text('Offre Fidelite - Maman Sylvie'), subtitle: Text('Suggestion : -5% prochaine commande (2 achats)'))),
        const SizedBox(height: 20),
        titre('ALERTES STOCK'), const SizedBox(height: 10),
        if (alertes.isEmpty) const Text('Aucune alerte', textAlign: TextAlign.center),
        for (var p in alertes) Card(color: const Color(0xFFFFEBEE), child: ListTile(leading: const Icon(Icons.warning, color: Colors.red), title: Text('${p.nom} - Stock bas : ${p.stock}'), trailing: ElevatedButton(onPressed: appro, child: const Text('APPRO.')))),
        const SizedBox(height: 20),
        titre('ARTICLES EN STOCK'), const SizedBox(height: 10),
        for (var p in Donnees.produits) Card(child: ListTile(title: Text(p.nom, style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text('${p.prixVente} FCFA - ${p.categorie} - Code: ${p.code}'), trailing: Row(mainAxisSize: MainAxisSize.min, children: [IconButton(icon: const Icon(Icons.remove), onPressed: () => setState(() { if (p.stock > 0) p.stock--; })), Text('${p.stock}', style: TextStyle(fontWeight: FontWeight.w900, color: p.stock < 5 ? Colors.red : Colors.green)), IconButton(icon: const Icon(Icons.add), onPressed: () => setState(() => p.stock++))]))),
        const SizedBox(height: 20),
        // ===== EMPLOYÉS CENTRÉ =====
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [const Text('EMPLOYES', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: bleuNuit)), const SizedBox(width: 12), ElevatedButton.icon(onPressed: () => employe(null), icon: const Icon(Icons.add), label: const Text('AJOUTER'), style: ElevatedButton.styleFrom(backgroundColor: rougeC, foregroundColor: Colors.white))]),
        const SizedBox(height: 12),
        TextField(onChanged: (v) => setState(() => rech = v), decoration: InputDecoration(hintText: 'Rechercher...', prefixIcon: const Icon(Icons.search), filled: true, fillColor: Colors.white, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none))),
        const SizedBox(height: 10),
        Center(child: Wrap(alignment: WrapAlignment.center, spacing: 6, children: [ChoiceChip(label: const Text('TOUS'), selected: filtre == 'TOUS', onSelected: (_) => setState(() => filtre = 'TOUS')), ChoiceChip(label: const Text('VENDEUSE'), selected: filtre == 'VENDEUSE', onSelected: (_) => setState(() => filtre = 'VENDEUSE')), ChoiceChip(label: const Text('GESTIONNAIRE'), selected: filtre == 'GESTIONNAIRE', onSelected: (_) => setState(() => filtre = 'GESTIONNAIRE'))])),
        const SizedBox(height: 12),
        for (var e in lf) Card(child: ListTile(leading: CircleAvatar(backgroundColor: e.role == 'PROPRIETAIRE' ? rougeC : e.role == 'GESTIONNAIRE' ? vertC : bleuC, child: Text(e.prenom.isEmpty ? '?' : e.prenom[0], style: const TextStyle(color: Colors.white))), title: Text('${e.prenom} ${e.nom} - ${e.role}', style: const TextStyle(fontWeight: FontWeight.bold)), subtitle: Text(e.email), trailing: Row(mainAxisSize: MainAxisSize.min, children: [Switch(value: e.actif, activeColor: Colors.green, onChanged: (v) => setState(() => e.actif = v)), IconButton(icon: const Icon(Icons.edit, color: Colors.blue), onPressed: () => employe(e)), IconButton(icon: const Icon(Icons.delete, color: Colors.red), onPressed: () => setState(() => GestionEmployes.liste.remove(e)))]))),
        const SizedBox(height: 20),
      ])),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(onPressed: () => employe(null), backgroundColor: rougeC, foregroundColor: Colors.white, icon: const Icon(Icons.person_add), label: const Text('NOUVEL EMPLOYE')),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    );
  }
}
