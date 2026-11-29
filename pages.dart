import 'package:flutter/material.dart';

// ===== VENDEUSE - VENDRE - MEMES COULEURS QUE LA PHOTO =====
class VendrePage extends StatefulWidget {
  const VendrePage({super.key});
  @override
  State<VendrePage> createState() => _VendrePageState();
}

class _VendrePageState extends State<VendrePage> {
  final _clientC = TextEditingController();
  Map<String, dynamic>? produitReconnu;
  List<Map<String, dynamic>> panier = [
    {'nom': 'Robe Ankara', 'code': '2 00 0012 00015 7', 'prixVente': 15000.0, 'qte': 1},
    {'nom': 'Ensemble lingerie', 'code': '2 00 0013 00015 6', 'prixVente': 12000.0, 'qte': 1},
  ];
  String paiement = 'Espèces';
  bool horsLigne = false;

  double get total {
    double t = 0;
    for (var p in panier) {
      t += (p['prixVente'] as double) * (p['qte'] as int);
    }
    return t;
  }

  Widget espaceLibre(String titre) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFDDDDDD)),
      ),
      child: Column(
        children: [
          Icon(Icons.add_circle_outline, color: Colors.grey.shade400, size: 28),
          const SizedBox(height: 6),
          Text(titre, style: TextStyle(color: Colors.grey.shade500, fontSize: 12)),
          const Text('Espace libre pour ajout futur', style: TextStyle(color: Colors.grey, fontSize: 11)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const bleuNuit = Color(0xFF0A2A5E);
    const vert = Color(0xFF2E9E4F);
    const vertClair = Color(0xFFE6F4EA);
    const violet = Color(0xFF5B2EB8);
    const violetClair = Color(0xFFEDE7F6);
    const orangeClair = Color(0xFFFFF3E0);
    const fond = Color(0xFFF2F2F2);

    return Scaffold(
      backgroundColor: fond,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            children: [
              if (horsLigne)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  color: Colors.orange,
                  child: const Text('HORS LIGNE - Vente enregistree, envoi auto au retour d internet', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold), textAlign: TextAlign.center),
                ),
              Container(
                padding: const EdgeInsets.fromLTRB(4, 14, 16, 12),
                color: Colors.white,
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back, color: Color(0xFF0A2A5E), size: 26),
                      onPressed: () { Navigator.pop(context); },
                    ),
                    Container(
                      width: 44, height: 44,
                      decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.brown.shade200)),
                      alignment: Alignment.center,
                      child: const Text('D', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.brown, fontSize: 18)),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('DIVINA LLC', style: TextStyle(color: bleuNuit, fontWeight: FontWeight.bold, fontSize: 17)),
                          Row(children: [Text('👤 ', style: TextStyle(fontSize: 11)), Text('Vendeuse : nkomo', style: TextStyle(color: Colors.black54, fontSize: 12))]),
                        ],
                      ),
                    ),
                    IconButton(icon: Icon(horsLigne ? Icons.wifi_off : Icons.wifi, size: 20), onPressed: () => setState(() => horsLigne = !horsLigne)),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
                  child: Column(
                    children: [
                      const Text('VENDRE', style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: bleuNuit)),
                      const SizedBox(height: 2),
                      const Text('Scanner le code-barres unique du produit', style: TextStyle(color: Colors.black54, fontSize: 12)),
                      const SizedBox(height: 16),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(color: bleuNuit, borderRadius: BorderRadius.circular(12)),
                        child: Column(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6)),
                              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: List.generate(30, (i) => Container(width: i % 3 == 0 ? 3 : 1.5, height: 28, margin: const EdgeInsets.symmetric(horizontal: 1), color: Colors.black))),
                            ),
                            const SizedBox(height: 4),
                            Container(height: 2, color: Colors.orange),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity, height: 42,
                        child: ElevatedButton.icon(
                          onPressed: () => setState(() => produitReconnu = {'nom': 'Robe Ankara', 'code': '2 00 0012 00015 7', 'prixVente': 15000.0, 'stock': 8}),
                          icon: const Icon(Icons.qr_code_scanner, size: 18),
                          label: const Text('SCANNER L ARTICLE'),
                          style: ElevatedButton.styleFrom(backgroundColor: bleuNuit, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                        ),
                      ),
                      const SizedBox(height: 18),
                      if (produitReconnu != null)
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: vertClair, borderRadius: BorderRadius.circular(12)),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text('✓ Reconnu automatiquement', style: TextStyle(color: vert, fontWeight: FontWeight.bold, fontSize: 11)),
                                    const SizedBox(height: 4),
                                    Text(produitReconnu!['nom'], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                    Text('Code : ${produitReconnu!['code']}', style: const TextStyle(fontSize: 10, color: Colors.black54)),
                                    Text('Stock : ${produitReconnu!['stock']}', style: const TextStyle(fontSize: 10, color: Colors.black54)),
                                    const SizedBox(height: 2),
                                    const Text('🔒 Prix fixé par le propriétaire', style: TextStyle(fontSize: 10, color: Colors.orange)),
                                  ],
                                ),
                              ),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  InkWell(
                                    onTap: () => setState(() { panier.add({'nom': produitReconnu!['nom'], 'code': produitReconnu!['code'], 'prixVente': produitReconnu!['prixVente'], 'qte': 1}); produitReconnu = null; }),
                                    child: Container(padding: const EdgeInsets.all(6), decoration: const BoxDecoration(color: vert, shape: BoxShape.circle), child: const Icon(Icons.add, color: Colors.white, size: 18)),
                                  ),
                                  const SizedBox(height: 6),
                                  Text('${(produitReconnu!['prixVente'] as double).toStringAsFixed(0)} FCFA', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                                ],
                              ),
                            ],
                          ),
                        ),
                      if (produitReconnu != null) const SizedBox(height: 18),
                      Row(
                        children: [
                          Expanded(child: InkWell(onTap: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saisie manuelle'))), child: const Text('⌨️ Saisie manuelle (secours)', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)))),
                          InkWell(onTap: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reimprimer etiquette'))), child: const Text('🏷️ Réimprimer étiquette', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11))),
                        ],
                      ),
                      const SizedBox(height: 18),
                      espaceLibre('Ajout futur 1'),
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                        child: Column(
                          children: [
                            const Align(alignment: Alignment.centerLeft, child: Text('🛒 Panier', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14))),
                            const SizedBox(height: 10),
                            ...panier.map((p) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(
                                children: [
                                  Container(width: 36, height: 36, decoration: BoxDecoration(color: const Color(0xFFEEF2FF), borderRadius: BorderRadius.circular(8)), child: const Icon(Icons.checkroom, color: Colors.blue, size: 20)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(p['nom'], style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                        Text('Code : ${p['code']}', style: const TextStyle(fontSize: 9, color: Colors.black54)),
                                        const Text('🔒 Prix fixé par le propriétaire', style: TextStyle(fontSize: 9, color: Colors.orange)),
                                      ],
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text('${(p['prixVente'] as double).toStringAsFixed(0)} FCFA', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                                      Text('x ${p['qte']}', style: const TextStyle(fontSize: 10, color: Colors.black54)),
                                    ],
                                  ),
                                ],
                              ),
                            )),
                            const SizedBox(height: 6),
                            const Divider(height: 1),
                            const SizedBox(height: 8),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                const Text('TOTAL', style: TextStyle(fontWeight: FontWeight.bold)),
                                Text('${total.toStringAsFixed(0)} FCFA', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: bleuNuit)),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                const Text('Client : ', style: TextStyle(fontSize: 11, color: Colors.black54)),
                                Expanded(child: TextField(controller: _clientC, style: const TextStyle(fontSize: 12), decoration: const InputDecoration(hintText: 'Mme Fouda (optionnel)', isDense: true, border: InputBorder.none))),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                        child: Column(
                          children: [
                            const Align(alignment: Alignment.centerLeft, child: Text('Mode de paiement', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14))),
                            const SizedBox(height: 10),
                            Row(
                              children: ['Espèces', 'MoMo', 'Orange Money'].map((m) {
                                final actif = paiement == m;
                                return Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 3),
                                    child: InkWell(
                                      onTap: () => setState(() => paiement = m),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(vertical: 9),
                                        alignment: Alignment.center,
                                        decoration: BoxDecoration(color: actif ? violet : Colors.white, borderRadius: BorderRadius.circular(8), border: Border.all(color: Colors.grey.shade300)),
                                        child: Text(m, style: TextStyle(color: actif ? Colors.white : Colors.black, fontWeight: FontWeight.bold, fontSize: 11)),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                            const SizedBox(height: 10),
                            SizedBox(
                              width: double.infinity, height: 46,
                              child: ElevatedButton(
                                onPressed: () { setState(() => panier.clear()); ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Vente validee'))); },
                                style: ElevatedButton.styleFrom(backgroundColor: vert, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))),
                                child: const Text('✓ VALIDER LA VENTE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                              ),
                            ),
                            const SizedBox(height: 10),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(color: violetClair, borderRadius: BorderRadius.circular(8)),
                              child: const Text('Le même code-barres qu’à la réception. Le prix ne peut pas être modifié.', style: TextStyle(fontSize: 11, color: Colors.black54), textAlign: TextAlign.center),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      espaceLibre('Ajout futur 2'),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: orangeClair, borderRadius: BorderRadius.circular(12)),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('🚚 Livraisons à effectuer  1', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                                  SizedBox(height: 2),
                                  Text('CV-2026-031 : Mme Ngo - 37 000 FCFA', style: TextStyle(fontSize: 11, color: Colors.black54)),
                                ],
                              ),
                            ),
                            ElevatedButton(onPressed: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Livraisons'))), style: ElevatedButton.styleFrom(backgroundColor: vert), child: const Text('OUVRIR', style: TextStyle(color: Colors.white, fontSize: 12))),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ===== GESTIONNAIRE - ECRAN GESTIONNAIRE =====
class GestionnairePage extends StatefulWidget {
  const GestionnairePage({super.key});
  @override
  State<GestionnairePage> createState() => _GestionnairePageState();
}

class _GestionnairePageState extends State<GestionnairePage> {
  int indexBas = 0;
  double ventesJour = 125000;
  double depensesJour = 28500;
  int articlesStock = 248;
  int alertes = 3;

  List<Map<String, dynamic>> vendeurs = [
    {'nom': 'Aminata', 'initiale': 'A', 'ventes': 6, 'montant': 75000.0, 'couleur': const Color(0xFF5B2EB8)},
    {'nom': 'Kevin', 'initiale': 'K', 'ventes': 4, 'montant': 50000.0, 'couleur': Colors.green},
  ];
  List<Map<String, dynamic>> depenses = [
    {'libelle': 'Transport', 'montant': 15000.0},
    {'libelle': 'Emballage', 'montant': 13500.0},
  ];

  void _ajouterDepense() {
    final libelleC = TextEditingController();
    final montantC = TextEditingController();
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Ajouter une dépense'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: libelleC, decoration: const InputDecoration(hintText: 'Ex : Transport, Emballage...', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: montantC, keyboardType: TextInputType.number, decoration: const InputDecoration(hintText: 'Montant FCFA', border: OutlineInputBorder())),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('ANNULER')),
          ElevatedButton(
            onPressed: () {
              final m = double.tryParse(montantC.text) ?? 0;
              if (libelleC.text.isEmpty || m <= 0) return;
              setState(() {
                depenses.add({'libelle': libelleC.text, 'montant': m});
                depensesJour += m;
              });
              Navigator.pop(context);
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Dépense ajoutée')));
            },
            child: const Text('AJOUTER'),
          ),
        ],
      ),
    );
  }

  void _voirRapport() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Rapport du jour'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Ventes du jour : ${ventesJour.toStringAsFixed(0)} FCFA'),
            const SizedBox(height: 6),
            Text('Dépenses du jour : ${depensesJour.toStringAsFixed(0)} FCFA'),
            const SizedBox(height: 6),
            Text('Nombre de ventes : ${vendeurs.fold<int>(0, (s, v) => s + (v['ventes'] as int))}'),
            const SizedBox(height: 6),
            Text('Articles en stock : $articlesStock'),
            const SizedBox(height: 6),
            Text('Alertes rupture : $alertes articles en stock faible'),
            const SizedBox(height: 10),
            const Text('Détail dépenses :', style: TextStyle(fontWeight: FontWeight.bold)),
            ...depenses.map((d) => Text('- ${d['libelle']} : ${(d['montant'] as double).toStringAsFixed(0)} FCFA')),
            const SizedBox(height: 10),
            const Text('Ventes par vendeur :', style: TextStyle(fontWeight: FontWeight.bold)),
            ...vendeurs.map((v) => Text('- ${v['nom']} : ${(v['montant'] as double).toStringAsFixed(0)} FCFA (${v['ventes']} ventes)')),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('FERMER'))],
      ),
    );
  }

  Widget petiteCarte(String titre, String montant, String sous, Color couleurIcone, IconData icone, Color fondIcone) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFEEEEEE))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(width: 34, height: 34, decoration: BoxDecoration(color: fondIcone, shape: BoxShape.circle), child: Icon(icone, color: couleurIcone, size: 18)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titre, style: const TextStyle(fontSize: 11, color: Colors.black54)),
                  const SizedBox(height: 2),
                  Text(montant, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: couleurIcone)),
                  Text(sous, style: const TextStyle(fontSize: 10, color: Colors.black54)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    const bleuNuit = Color(0xFF0A2A5E);
    const violet = Color(0xFF5B2EB8);
    const vert = Color(0xFF2E9E4F);
    const orangeClair = Color(0xFFFFF3E0);

    return Scaffold(
      backgroundColor: const Color(0xFFF2F2F2),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(4, 14, 16, 10),
                color: Colors.white,
                child: Row(
                  children: [
                    IconButton(icon: const Icon(Icons.arrow_back, color: bleuNuit, size: 26), onPressed: () => Navigator.pop(context)),
                    const Icon(Icons.menu, color: bleuNuit, size: 24),
                    const SizedBox(width: 8),
                    Container(width: 36, height: 36, decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Colors.brown.shade200)), alignment: Alignment.center, child: const Text('D', style: TextStyle(fontWeight: FontWeight.bold, color: Colors.brown))),
                    const SizedBox(width: 6),
                    const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('DIVINA LLC', style: TextStyle(color: bleuNuit, fontWeight: FontWeight.bold, fontSize: 16)), Row(children: [Icon(Icons.lock, size: 11, color: Colors.grey), SizedBox(width: 2), Text('Gestionnaire', style: TextStyle(color: Colors.black54, fontSize: 11))])])),
                    Container(padding: const EdgeInsets.all(6), decoration: const BoxDecoration(color: violet, shape: BoxShape.circle), child: const Icon(Icons.person, color: Colors.white, size: 20)),
                  ],
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  child: Column(
                    children: [
                      Row(children: [Container(height: 2, width: 40, color: violet), const Expanded(child: Center(child: Text('ECRAN GESTIONNAIRE', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: bleuNuit)))), Container(height: 2, width: 40, color: violet)]),
                      const SizedBox(height: 14),
                      Row(children: [petiteCarte('Ventes du jour', '${ventesJour.toStringAsFixed(0)} FCFA', '↑ 12% vs hier', const Color(0xFF2E7D32), Icons.shopping_cart, const Color(0xFFF3E5F5)), const SizedBox(width: 10), petiteCarte('Dépenses du jour', '${depensesJour.toStringAsFixed(0)} FCFA', '↓ 8% vs hier', Colors.red, Icons.account_balance_wallet, const Color(0xFFFFEBEE))]),
                      const SizedBox(height: 10),
                      Row(children: [petiteCarte('Articles en stock', '$articlesStock', 'Références', violet, Icons.inventory_2, const Color(0xFFF3E5F5)), const SizedBox(width: 10), petiteCarte('Alertes rupture', '$alertes', 'Articles en stock faible', Colors.red, Icons.warning, const Color(0xFFFFEBEE))]),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                        child: Column(
                          children: [
                            const Align(alignment: Alignment.centerLeft, child: Text('👥  Ventes du jour par vendeur', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13))),
                            const SizedBox(height: 10),
                            ...vendeurs.map((v) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Row(children: [Container(width: 36, height: 36, decoration: const BoxDecoration(color: Color(0xFFF3E5F5), shape: BoxShape.circle), alignment: Alignment.center, child: Text(v['initiale'], style: TextStyle(fontWeight: FontWeight.bold, color: v['couleur']))), const SizedBox(width: 10), Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(v['nom'], style: const TextStyle(fontWeight: FontWeight.bold)), Text('● ${v['ventes']} ventes', style: const TextStyle(fontSize: 11, color: Colors.green))])), Text('${(v['montant'] as double).toStringAsFixed(0)} FCFA', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF2E7D32), fontSize: 14))]),
                            )),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(child: ElevatedButton.icon(onPressed: _ajouterDepense, icon: const Icon(Icons.add, color: Colors.white, size: 18), label: const Text('AJOUTER UNE DEPENSE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)), style: ElevatedButton.styleFrom(backgroundColor: violet, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))))),
                                const SizedBox(width: 8),
                                Expanded(child: OutlinedButton.icon(onPressed: _voirRapport, icon: const Icon(Icons.article, size: 18), label: const Text('RAPPORT DU JOUR', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)), style: OutlinedButton.styleFrom(side: const BorderSide(color: violet)))),
                              ],
                            ),
                            const SizedBox(height: 8),
                            const Text('Le gestionnaire ne voit jamais le profit ni la marge.', style: TextStyle(fontSize: 10, color: Colors.grey), textAlign: TextAlign.center),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFDDDDDD))),
                        child: Column(children: [Icon(Icons.add_circle_outline, color: Colors.grey.shade400), const Text('Espace libre pour ajout futur', style: TextStyle(color: Colors.grey, fontSize: 11))]),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: orangeClair, borderRadius: BorderRadius.circular(10), border: Border.all(color: Colors.orange.shade300)),
                        child: Row(
                          children: [
                            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text('LIVRAISONS À EFFECTUER', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 11)), SizedBox(height: 2), Text('CV-2026-031 : Mme Ngo - 37 500 FCFA', style: TextStyle(fontSize: 11, color: Colors.black54))])),
                            Container(padding: const EdgeInsets.all(5), decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle), child: const Text('1', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold))),
                            const SizedBox(width: 6),
                            ElevatedButton(onPressed: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Livraisons'))), style: ElevatedButton.styleFrom(backgroundColor: vert, minimumSize: const Size(60, 30)), child: const Text('OUVRIR', style: TextStyle(color: Colors.white, fontSize: 11))),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: ElevatedButton(onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const VendrePage())), style: ElevatedButton.styleFrom(backgroundColor: violet, padding: const EdgeInsets.symmetric(vertical: 10)), child: const Column(children: [Text('VENDRE', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)), Text('scan / saisie manuelle', style: TextStyle(color: Colors.white70, fontSize: 10)), Text('depuis son propre profil', style: TextStyle(color: Colors.white70, fontSize: 9))]))),
                          const SizedBox(width: 8),
                          Expanded(child: ElevatedButton(onPressed: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Approvisionner le stock'))), style: ElevatedButton.styleFrom(backgroundColor: vert, padding: const EdgeInsets.symmetric(vertical: 10)), child: const Column(children: [Text('APPROVISIONNER', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12)), Text('le stock', style: TextStyle(color: Colors.white70, fontSize: 10))]))),
                          const SizedBox(width: 8),
                          Expanded(child: OutlinedButton(onPressed: () => ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Synchronisation des données'))), style: OutlinedButton.styleFrom(side: const BorderSide(color: Colors.orange), padding: const EdgeInsets.symmetric(vertical: 10)), child: const Column(children: [Text('SYNCHRONISER', style: TextStyle(color: Colors.black, fontWeight: FontWeight.bold, fontSize: 12)), Text('les données', style: TextStyle(color: Colors.black54, fontSize: 10))]))),
                        ],
                      ),
                      const SizedBox(height: 14),
                    ],
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(vertical: 8),
                color: Colors.white,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _bas(Icons.home, 'Tableau de bord', 0),
                    _bas(Icons.list, 'Articles', 1),
                    _bas(Icons.group, 'Vendeurs', 2),
                    _bas(Icons.settings, 'Paramètres', 3),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bas(IconData icone, String label, int i) {
    final actif = indexBas == i;
    return InkWell(
      onTap: () => setState(() => indexBas = i),
      child: Column(
        children: [
          Icon(icone, color: actif ? const Color(0xFF5B2EB8) : Colors.grey, size: 22),
          Text(label, style: TextStyle(fontSize: 10, color: actif ? const Color(0xFF5B2EB8) : Colors.grey, fontWeight: actif ? FontWeight.bold : FontWeight.normal)),
        ],
      ),
    );
  }
}

// ===== AUTRES PAGES - SIMPLES =====
class ArticlesPage extends StatelessWidget {
  const ArticlesPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Articles & stock')), body: const Center(child: Text('Articles & stock')));
  }
}
class VentesDepensesPage extends StatelessWidget {
  const VentesDepensesPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Ventes & depenses')), body: const Center(child: Text('Ventes & depenses')));
  }
}
class StatistiquesPage extends StatelessWidget {
  const StatistiquesPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Statistiques')), body: const Center(child: Text('Statistiques')));
  }
}
class ApprovisionnerPage extends StatelessWidget {
  const ApprovisionnerPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Approvisionner')), body: const Center(child: Text('Approvisionner')));
  }
}
class PromotionsPage extends StatelessWidget {
  const PromotionsPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Promotions')), body: const Center(child: Text('Promotions')));
  }
}
class SimulationPage extends StatelessWidget {
  const SimulationPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Simulation')), body: const Center(child: Text('Simulation')));
  }
}
class CommandesFournisseursPage extends StatelessWidget {
  const CommandesFournisseursPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Commandes fournisseurs')), body: const Center(child: Text('Commandes fournisseurs')));
  }
}
class CommandesVentePage extends StatelessWidget {
  const CommandesVentePage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Commandes de vente')), body: const Center(child: Text('Commandes de vente')));
  }
}
class ReimprimerEtiquettePage extends StatelessWidget {
  const ReimprimerEtiquettePage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Reimprimer etiquette')), body: const Center(child: Text('Reimprimer etiquette')));
  }
}
class ActiverBloquerPage extends StatelessWidget {
  const ActiverBloquerPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Activer / Bloquer')), body: const Center(child: Text('Activer / Bloquer')));
  }
}
class MotDePassePage extends StatelessWidget {
  const MotDePassePage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Mot de passe')), body: const Center(child: Text('Mot de passe')));
  }
}
class SynchroPage extends StatelessWidget {
  const SynchroPage({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(appBar: AppBar(title: const Text('Synchronisation')), body: const Center(child: Text('Synchronisation')));
  }
}