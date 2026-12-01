import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'vendeuse.dart'; // pour réutiliser ScannerPage
import 'supabase_service.dart';
import 'commandes_fournisseur.dart';

class ApprovisionnementPage extends StatefulWidget {
  final String role; // 'Gestionnaire' ou 'Propriétaire'
  final Produit? produitInitial;
  const ApprovisionnementPage({
    super.key,
    required this.role,
    this.produitInitial,
  });
  @override
  State<ApprovisionnementPage> createState() => _ApprovisionnementPageState();
}

class _ApprovisionnementPageState extends State<ApprovisionnementPage> {
  Produit? produitChoisi;
  String recherche = '';
  final qteCtrl = TextEditingController();
  final prixVenteCtrl = TextEditingController();
  final fournisseurCtrl = TextEditingController();
  DateTime date = DateTime.now();
  bool enCours = false;
  bool chargementDemandes = false;
  List<Map<String, dynamic>> demandes = [];
  List<String> fournisseursListe = [];

  bool get _proprietaire => widget.role == 'Propriétaire';

  Future<void> _chargerFournisseurs() async {
    try {
      final liste = await Supa.getFournisseurs();
      if (mounted) setState(() => fournisseursListe = liste);
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _chargerFournisseurs();
    produitChoisi = widget.produitInitial;
    if (produitChoisi != null) {
      prixVenteCtrl.text = produitChoisi!.prixVente.toString();
    }
    if (_proprietaire) _chargerDemandes();
  }

  @override
  void dispose() {
    qteCtrl.dispose();
    prixVenteCtrl.dispose();
    fournisseurCtrl.dispose();
    super.dispose();
  }

  Future<void> _chargerDemandes() async {
    setState(() => chargementDemandes = true);
    try {
      final resultat = await Supa.getDemandesApprovisionnement();
      if (!mounted) return;
      setState(() {
        demandes = resultat.where((d) => d['statut'] == 'A_VALIDER').toList();
        chargementDemandes = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => chargementDemandes = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de charger les demandes : $error')),
      );
    }
  }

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
    if (code == null || !mounted) return;
    final trouve = Donnees.produits
        .where((p) => p.code == code.trim())
        .toList();
    if (trouve.isNotEmpty) {
      setState(() {
        produitChoisi = trouve.first;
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
      if (!_proprietaire) {
        final demande = await Supa.demanderApprovisionnement(
          code: produit.code,
          quantite: qte,
        );
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Demande ${demande['reference']} envoyée au propriétaire. '
              'Le stock sera mis à jour après confirmation.',
            ),
          ),
        );
        setState(() {
          produitChoisi = null;
          qteCtrl.clear();
          prixVenteCtrl.clear();
          fournisseurCtrl.clear();
        });
        return;
      }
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
        'par': Donnees.vendeuseActive,
        'synced': true,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Stock ${produit.nom} : +$qte synchronisé')),
      );
      setState(() {
        produitChoisi = null;
        qteCtrl.clear();
        prixVenteCtrl.clear();
        fournisseurCtrl.clear();
      });
      if (_proprietaire) await _chargerDemandes();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Échec de l’approvisionnement : $error')),
      );
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  Future<void> _traiterDemande(
    Map<String, dynamic> demande, {
    required bool approuver,
  }) async {
    String? fournisseur;
    String? motif;
    final controller = TextEditingController();
    List<String> noms = [];
    if (approuver) {
      try {
        noms = await Supa.getFournisseurs();
      } catch (_) {}
    }
    if (!mounted) return;
    String? choix;
    final valeur = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(
            approuver ? 'Confirmer la réception' : 'Refuser la demande',
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${demande['reference']} · ${demande['quantite']} × ${demande['produit']}',
              ),
              if (approuver)
                DropdownButtonFormField<String>(
                  initialValue: choix,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Fournisseur *'),
                  items: noms
                      .map((n) => DropdownMenuItem(value: n, child: Text(n)))
                      .toList(),
                  onChanged: (v) => setDialog(() => choix = v),
                )
              else
                TextField(
                  controller: controller,
                  decoration: const InputDecoration(
                    labelText: 'Motif du refus *',
                  ),
                ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () {
                final v = approuver ? (choix ?? '') : controller.text.trim();
                if (v.isEmpty) return;
                Navigator.pop(dialogContext, v);
              },
              child: Text(approuver ? 'CONFIRMER' : 'REFUSER'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (valeur == null) return;
    if (approuver) {
      fournisseur = valeur;
    } else {
      motif = valeur;
    }
    setState(() => enCours = true);
    try {
      final resultat = await Supa.deciderDemandeApprovisionnement(
        demandeId: demande['id'].toString(),
        approuver: approuver,
        fournisseur: fournisseur,
        motif: motif,
      );
      if (approuver) {
        Donnees.produits = await Supa.getArticles();
      }
      await _chargerDemandes();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            approuver
                ? 'Demande ${resultat['reference']} confirmée. Stock mis à jour.'
                : 'Demande ${resultat['reference']} refusée.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de traiter la demande : $error')),
      );
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  Widget _demandesEnAttente() {
    if (chargementDemandes) {
      return const Center(child: CircularProgressIndicator());
    }
    if (demandes.isEmpty) return const SizedBox.shrink();
    final liste = ListView.builder(
      shrinkWrap: demandes.length <= 4,
      physics: demandes.length > 4
          ? const ClampingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      itemCount: demandes.length,
      itemBuilder: (context, index) {
        final demande = demandes[index];
        return ListTile(
          title: Text(
            '${demande['reference']} · ${demande['produit']}',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          subtitle: Text(
            '${demande['quantite']} unité(s) · demande de ${demande['demandeur']}',
          ),
          trailing: Wrap(
            spacing: 0,
            children: [
              IconButton(
                tooltip: 'Confirmer et mettre à jour le stock',
                onPressed: enCours
                    ? null
                    : () => _traiterDemande(demande, approuver: true),
                icon: const Icon(Icons.check_circle, color: Colors.green),
              ),
              IconButton(
                tooltip: 'Refuser la demande',
                onPressed: enCours
                    ? null
                    : () => _traiterDemande(demande, approuver: false),
                icon: const Icon(Icons.cancel_outlined, color: Colors.red),
              ),
            ],
          ),
        );
      },
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'APPROVISIONNEMENTS À CONFIRMER',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
            const Divider(),
            SizedBox(
              height: demandes.length > 4 ? 320 : null,
              child: Scrollbar(
                thumbVisibility: demandes.length > 4,
                child: liste,
              ),
            ),
          ],
        ),
      ),
    );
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
                if (widget.role == 'Propriétaire')
                  const CommandesFournisseursEnAttenteBanniere(
                    role: 'PROPRIETAIRE',
                  ),
                if (_proprietaire) ...[
                  const SizedBox(height: 12),
                  _demandesEnAttente(),
                ],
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
                if (produitChoisi == null)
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
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Produit : ${produitChoisi!.nom}',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: enCours
                                  ? null
                                  : () => setState(() {
                                      produitChoisi = null;
                                      qteCtrl.clear();
                                    }),
                              child: const Text('CHANGER'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: qteCtrl,
                          autofocus: widget.produitInitial != null,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Quantité reçue *',
                            border: OutlineInputBorder(),
                          ),
                        ),
                        if (widget.role == 'Propriétaire') ...[
                          const SizedBox(height: 10),
                          TextField(
                            controller: prixVenteCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Prix de vente',
                              border: OutlineInputBorder(),
                            ),
                          ),
                        ],
                        const SizedBox(height: 10),
                        if (_proprietaire)
                          DropdownButtonFormField<String>(
                            key: ValueKey(fournisseurCtrl.text),
                            initialValue: fournisseurCtrl.text.isEmpty
                                ? null
                                : fournisseurCtrl.text,
                            decoration: const InputDecoration(
                              labelText: 'Fournisseur',
                              border: OutlineInputBorder(),
                            ),
                            items: fournisseursListe
                                .map(
                                  (nom) => DropdownMenuItem(
                                    value: nom,
                                    child: Text(nom),
                                  ),
                                )
                                .toList(),
                            onChanged: (valeur) => setState(
                              () => fournisseurCtrl.text = valeur ?? '',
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
