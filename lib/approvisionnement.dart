import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'vendeuse.dart'; // pour réutiliser ScannerPage
import 'supabase_service.dart';

class ApprovisionnementPage extends StatefulWidget {
  final String role; // 'Gestionnaire' ou 'Propriétaire'
  const ApprovisionnementPage({super.key, required this.role});
  @override
  State<ApprovisionnementPage> createState() => _ApprovisionnementPageState();
}

class _ApprovisionnementPageState extends State<ApprovisionnementPage> {
  Produit? produitChoisi;
  String recherche = '';
  final qteCtrl = TextEditingController();
  final prixAchatCtrl = TextEditingController();
  final prixVenteCtrl = TextEditingController();
  final fournisseurCtrl = TextEditingController();
  DateTime date = DateTime.now();
  bool enCours = false;

  List<Produit> get resultats {
    if (recherche.isEmpty) return Donnees.produits;
    return Donnees.produits
        .where(
          (p) =>
              p.nom.toLowerCase().contains(recherche.toLowerCase()) ||
              p.code.contains(recherche),
        )
        .toList();
  }

  Future<void> scanner() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerPage()),
    );
    if (code == null) return;
    final trouve = Donnees.produits
        .where((p) => p.code == code.trim())
        .toList();
    if (trouve.isNotEmpty) {
      setState(() {
        produitChoisi = trouve.first;
        prixAchatCtrl.text = trouve.first.prixAchat.toString();
        prixVenteCtrl.text = trouve.first.prixVente.toString();
      });
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Produit introuvable')));
    }
  }

  Future<void> validerApprovisionnement() async {
    if (produitChoisi == null) return;
    final qte = int.tryParse(qteCtrl.text) ?? 0;
    if (qte <= 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Quantité invalide')));
      return;
    }

    setState(() => enCours = true);
    try {
      final produit = produitChoisi!;
      final pa = int.tryParse(prixAchatCtrl.text) ?? produit.prixAchat;
      final pv = int.tryParse(prixVenteCtrl.text) ?? produit.prixVente;
      final dateTexte = '${date.day}/${date.month}/${date.year}';
      final fournisseur = fournisseurCtrl.text.trim().isEmpty
          ? 'Inconnu'
          : fournisseurCtrl.text.trim();
      final result = await Supa.enregistrerApprovisionnement(
        produit.code,
        qte,
        fournisseur,
        dateTexte,
        prixAchat: widget.role == 'Propriétaire' ? pa : null,
        prixVente: widget.role == 'Propriétaire' ? pv : null,
      );
      produit.stock = (result['quantite'] as num).toInt();
      if (result['prix_achat'] != null) {
        produit.prixAchat = (result['prix_achat'] as num).toInt();
      }
      produit.prixVente = (result['prix_vente'] as num).toInt();
      Donnees.approvisionnements.add({
        'produit': produit.nom,
        'code': produit.code,
        'qte': qte,
        'prixAchat': result['prix_achat'],
        'prixVente': result['prix_vente'],
        'fournisseur': fournisseur,
        'date': dateTexte,
        'par': widget.role,
        'synced': true,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Stock ${produit.nom} : +$qte synchronisé')),
      );
      setState(() {
        produitChoisi = null;
        qteCtrl.clear();
        prixAchatCtrl.clear();
        prixVenteCtrl.clear();
        fournisseurCtrl.clear();
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Échec de l’approvisionnement : $error')),
      );
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.role == 'Vendeuse') {
      return Scaffold(
        appBar: AppBar(title: const Text('Accès refusé')),
        body: const Center(
          child: Text(
            '⛔ La Vendeuse ne peut pas approvisionner',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: Text(
          'Approvisionnement - ${widget.role}',
          textAlign: TextAlign.center,
        ),
      ),
      // ===== CENTRÉ ICI =====
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: scanner,
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Text('SCANNER'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: bleuNuit,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        onChanged: (v) => setState(() => recherche = v),
                        decoration: const InputDecoration(
                          hintText: 'Rechercher 001...',
                          filled: true,
                          fillColor: Colors.white,
                          border: OutlineInputBorder(
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                for (var p in resultats)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      title: Text(p.nom, textAlign: TextAlign.center),
                      subtitle: Text(
                        'Code ${p.code} - Stock : ${p.stock}',
                        textAlign: TextAlign.center,
                      ),
                      trailing: Text('${p.prixVente} F'),
                      tileColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      onTap: () => setState(() {
                        produitChoisi = p;
                        prixAchatCtrl.text = p.prixAchat.toString();
                        prixVenteCtrl.text = p.prixVente.toString();
                      }),
                    ),
                  ),
                if (produitChoisi != null) ...[
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Text(
                          'Produit : ${produitChoisi!.nom}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: qteCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Quantité reçue *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        if (widget.role == 'Propriétaire') ...[
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: prixAchatCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: "Prix d'achat",
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: TextField(
                                  controller: prixVenteCtrl,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Prix de vente',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                        const SizedBox(height: 10),
                        TextField(
                          controller: fournisseurCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Fournisseur',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text('Date : '),
                            Text('${date.day}/${date.month}/${date.year}'),
                            TextButton(
                              onPressed: () async {
                                final d = await showDatePicker(
                                  context: context,
                                  initialDate: date,
                                  firstDate: DateTime(2024),
                                  lastDate: DateTime(2030),
                                );
                                if (d != null) setState(() => date = d);
                              },
                              child: const Text('CHANGER'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          height: 52,
                          child: ElevatedButton(
                            onPressed: enCours
                                ? null
                                : validerApprovisionnement,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: vertC,
                              foregroundColor: Colors.white,
                            ),
                            child: Text(
                              enCours
                                  ? 'ENVOI...'
                                  : 'VALIDER APPROVISIONNEMENT',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
