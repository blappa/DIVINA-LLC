import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'article_image.dart';
import 'heure_cameroun.dart';
import 'details_article.dart';
import 'indicateurs_article.dart';
import 'cadre_liste_vide.dart';
import 'etiquettes_pdf.dart';
import 'police_pdf.dart';
import 'vendeuse.dart'; // pour réutiliser ScannerPage
import 'supabase_service.dart';
import 'commandes_fournisseur.dart';
import 'montants.dart';
import 'prix_achat.dart';
import 'messages_erreur.dart';
import 'recherche_article.dart';
import 'selection_fournisseur.dart';

pw.Document creerEtiquetteApprovisionnement(
  Produit produit,
  pw.ImageProvider image,
  pw.Font police, {
  PdfPageFormat? formatEtiquette,
}) {
  final barcode = pw.Barcode.code128();
  barcode.verify(produit.code);
  final document = pw.Document(
    theme: pw.ThemeData.withFont(base: police, bold: police),
  );
  pw.Widget contenu() => pw.Column(
    mainAxisAlignment: pw.MainAxisAlignment.center,
    children: [
      pw.Text(
        produit.nom,
        maxLines: 2,
        textAlign: pw.TextAlign.center,
        style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
      ),
      pw.SizedBox(height: 2 * PdfPageFormat.mm),
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.center,
        children: [
          pw.Image(
            image,
            width: 18 * PdfPageFormat.mm,
            height: 18 * PdfPageFormat.mm,
            fit: pw.BoxFit.contain,
          ),
          pw.SizedBox(width: 2 * PdfPageFormat.mm),
          pw.Expanded(
            child: pw.Column(
              children: [
                pw.BarcodeWidget(
                  barcode: barcode,
                  data: produit.code,
                  height: 14 * PdfPageFormat.mm,
                  drawText: false,
                ),
                pw.Text(produit.code, style: const pw.TextStyle(fontSize: 8)),
              ],
            ),
          ),
        ],
      ),
    ],
  );
  document.addPage(
    formatEtiquette != null
        ? pageEtiquettePersonnalisee(formatEtiquette, contenu())
        : pageEtiquetteA4(contenu()),
  );
  return document;
}

class ApprovisionnementPage extends StatefulWidget {
  final String role; // 'Gestionnaire' ou 'Propriétaire'
  final Produit? produitInitial;
  final String? demandeInitialeId;
  const ApprovisionnementPage({
    super.key,
    required this.role,
    this.produitInitial,
    this.demandeInitialeId,
  });
  @override
  State<ApprovisionnementPage> createState() => _ApprovisionnementPageState();
}

class _ApprovisionnementPageState extends State<ApprovisionnementPage> {
  Produit? produitChoisi;
  String recherche = '';
  final qteCtrl = TextEditingController();
  final prixAchatCtrl = TextEditingController();
  final fournisseurCtrl = TextEditingController();
  DateTime date = heureCameroun(DateTime.now());
  bool enCours = false;
  bool impressionEnCours = false;
  bool chargementDemandes = false;
  bool afficherArchivesDemandes = false;
  List<Map<String, dynamic>> demandes = [];
  List<Map<String, dynamic>> fournisseursListe = [];
  Map<String, String> fournisseursParArticle = {};
  String? tauxGlobal;

  Map<String, dynamic>? get fournisseurSelectionne {
    for (final fournisseur in fournisseursListe) {
      if (fournisseur['id'].toString() == fournisseurCtrl.text) {
        return fournisseur;
      }
    }
    return null;
  }

  bool get _proprietaire => widget.role == 'Propriétaire';

  void _renseignerFournisseurEtPrix(Produit produit) {
    fournisseurCtrl.clear();
    prixAchatCtrl.clear();
    final fournisseurId = fournisseursParArticle[produit.code];
    if (fournisseurId == null) {
      fournisseurCtrl.text =
          fournisseurParDefaut(fournisseursListe)?['id']?.toString() ?? '';
      return;
    }
    if (!fournisseursListe.any((f) => f['id'].toString() == fournisseurId)) {
      return;
    }
    fournisseurCtrl.text = fournisseurId;
    final localisation = fournisseurSelectionne!['localisation']?.toString();
    if (localisation != produit.localisationFournisseur) return;
    if (localisation == 'ETRANGER') {
      if (produit.prixAchatUsd != null) {
        prixAchatCtrl.text = formaterUsd(produit.prixAchatUsd!);
      }
    } else {
      prixAchatCtrl.text = produit.prixAchat.toString();
    }
  }

  void _selectionnerProduit(Produit produit) {
    produitChoisi = produit;
    _renseignerFournisseurEtPrix(produit);
  }

  Future<void> _chargerFournisseurs() async {
    try {
      final liste = await Supa.getFournisseursDetails();
      final taux = await Supa.getTauxChangeUsd();
      final associations = await Supa.getFournisseursArticlesSimulation();
      if (mounted) {
        setState(() {
          fournisseursListe = liste;
          tauxGlobal = taux;
          fournisseursParArticle = {
            for (final association in associations)
              if (association['code'] != null &&
                  association['fournisseur_id'] != null)
                association['code'].toString(): association['fournisseur_id']
                    .toString(),
          };
          if (produitChoisi != null) {
            _renseignerFournisseurEtPrix(produitChoisi!);
          }
        });
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de charger les fournisseurs, leurs articles ou le taux : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  @override
  void initState() {
    super.initState();
    if (_proprietaire) _chargerFournisseurs();
    produitChoisi = widget.produitInitial;
    if (_proprietaire || widget.demandeInitialeId != null) _chargerDemandes();
  }

  @override
  void dispose() {
    qteCtrl.dispose();
    prixAchatCtrl.dispose();
    fournisseurCtrl.dispose();
    super.dispose();
  }

  Future<void> _chargerDemandes({bool? archives}) async {
    final afficherArchives = archives ?? afficherArchivesDemandes;
    setState(() => chargementDemandes = true);
    try {
      final resultat = await Supa.getDemandesApprovisionnement(
        archivees: afficherArchives,
      );
      if (!mounted) return;
      final cible = widget.demandeInitialeId;
      final selection = resultat
          .where(
            (d) => cible == null
                ? afficherArchives ||
                      ['A_VALIDER', 'REFUSEE'].contains(d['statut'])
                : d['id'].toString() == cible,
          )
          .toList();
      if (cible != null && selection.isEmpty) {
        throw StateError('Demande introuvable ou inaccessible.');
      }
      setState(() {
        demandes = selection;
        chargementDemandes = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => chargementDemandes = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de charger les demandes : ${texteErreur(error)}',
          ),
        ),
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
        _selectionnerProduit(trouve.first);
      });
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Produit introuvable')));
    }
  }

  Future<void> _imprimerEtiquette(Produit produit) async {
    setState(() => impressionEnCours = true);
    try {
      final chemin = produit.imageUrl;
      if (chemin == null || chemin.isEmpty) {
        throw StateError('Cet article ne possède pas de photo.');
      }
      final url = await Supa.urlImage(chemin);
      final image = await networkImage(url);
      final police = await chargerPolicePdf();
      final format = await chargerFormatEtiquettes();
      final pdf = await creerEtiquetteApprovisionnement(
        produit,
        image,
        police,
        formatEtiquette: format,
      ).save();
      await Printing.layoutPdf(
        name: 'etiquette-${produit.code}.pdf',
        format: format ?? PdfPageFormat.a4,
        forceCustomPrintPaper: format != null,
        onLayout: (_) async => pdf,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’imprimer l’étiquette : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => impressionEnCours = false);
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
    final fournisseur = fournisseurSelectionne;
    if (_proprietaire && fournisseur == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sélectionnez un fournisseur.')),
      );
      return;
    }
    final erreurPrix = _proprietaire
        ? validerPrixFournisseur(
            prixAchatCtrl.text,
            fournisseur!['localisation']?.toString(),
          )
        : null;
    if (erreurPrix != null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(erreurPrix)));
      return;
    }
    if (_proprietaire && tauxGlobal == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Définissez le taux global USD/FCFA avant de saisir un prix.',
          ),
        ),
      );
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
              'Demande ${demande['reference']} soumise pour validation. '
              'Le stock sera mis à jour après confirmation.',
            ),
          ),
        );
        setState(() {
          produitChoisi = null;
          qteCtrl.clear();
          prixAchatCtrl.clear();
          fournisseurCtrl.clear();
        });
        return;
      }
      final dateTexte = '${date.day}/${date.month}/${date.year}';
      final result = await Supa.enregistrerApprovisionnementDevise(
        code: produit.code,
        quantite: qte,
        fournisseurId: fournisseur!['id'].toString(),
        date: dateTexte,
        montant: normaliserDecimal(prixAchatCtrl.text, positif: false)!,
        taux: tauxGlobal!,
        localisation: fournisseur['localisation']?.toString(),
      );
      produit.stock = (result['quantite'] as num).toInt();
      if (result['prix_achat'] != null) {
        produit.prixAchat = (result['prix_achat'] as num).toInt();
      }
      produit.prixVente = (result['prix_vente'] as num).toInt();
      produit.prixAchatUsd = (result['prix_achat_usd'] as num?)?.toDouble();
      produit.localisationFournisseur = result['fournisseur_localisation']
          ?.toString();
      fournisseursParArticle[produit.code] = fournisseur['id'].toString();
      Donnees.approvisionnements.add({
        'produit': produit.nom,
        'code': produit.code,
        'qte': qte,
        'prixAchat': result['prix_achat'],
        'prixVente': result['prix_vente'],
        'fournisseur': fournisseur['nom'].toString(),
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
        prixAchatCtrl.clear();
        fournisseurCtrl.clear();
      });
      if (_proprietaire) await _chargerDemandes();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Échec de l’approvisionnement : ${texteErreur(error)}'),
        ),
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
        SnackBar(
          content: Text(
            'Impossible de traiter la demande : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  Future<void> _archiverDemande(Map<String, dynamic> demande) async {
    setState(() => enCours = true);
    try {
      await Supa.archiverDemandeApprovisionnement(demande['id'].toString());
      await _chargerDemandes();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Demande déplacée dans les archives.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Archivage impossible : ${texteErreur(error)}')),
      );
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  Future<void> _supprimerDemande(Map<String, dynamic> demande) async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer définitivement la demande ?'),
        content: Text(
          'La demande ${demande['reference']} sera supprimée des archives.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirmer != true || !mounted) return;
    setState(() => enCours = true);
    try {
      await Supa.supprimerDemandeApprovisionnementArchivee(
        demande['id'].toString(),
      );
      await _chargerDemandes();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Demande supprimée définitivement.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Suppression impossible : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  Widget _demandesEnAttente() {
    if (chargementDemandes) {
      return const Center(child: CircularProgressIndicator());
    }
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
            '${demande['quantite']} unité(s) · demande de ${demande['demandeur']}'
            '\nStatut : ${demande['statut']}',
          ),
          trailing:
              _proprietaire &&
                  !afficherArchivesDemandes &&
                  demande['statut'] == 'A_VALIDER'
              ? Wrap(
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
                      icon: const Icon(
                        Icons.cancel_outlined,
                        color: Colors.red,
                      ),
                    ),
                  ],
                )
              : demande['statut'] == 'REFUSEE'
              ? PopupMenuButton<String>(
                  tooltip: 'Actions de la demande',
                  enabled: !enCours,
                  onSelected: (action) {
                    if (action == 'archiver') {
                      _archiverDemande(demande);
                    } else if (action == 'supprimer') {
                      _supprimerDemande(demande);
                    }
                  },
                  itemBuilder: (_) => [
                    if (!afficherArchivesDemandes)
                      const PopupMenuItem(
                        value: 'archiver',
                        child: Text('Archiver'),
                      ),
                    if (afficherArchivesDemandes)
                      const PopupMenuItem(
                        value: 'supprimer',
                        child: Text('Supprimer définitivement'),
                      ),
                  ],
                )
              : null,
        );
      },
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    afficherArchivesDemandes
                        ? 'ARCHIVES DES APPROVISIONNEMENTS'
                        : 'APPROVISIONNEMENTS À CONFIRMER',
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                ),
                TextButton.icon(
                  onPressed: enCours
                      ? null
                      : () {
                          setState(
                            () => afficherArchivesDemandes =
                                !afficherArchivesDemandes,
                          );
                          _chargerDemandes();
                        },
                  icon: Icon(
                    afficherArchivesDemandes
                        ? Icons.inbox_outlined
                        : Icons.archive_outlined,
                  ),
                  label: Text(
                    afficherArchivesDemandes ? 'Demandes' : 'Archives',
                  ),
                ),
              ],
            ),
            const Divider(),
            if (demandes.isEmpty)
              Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  afficherArchivesDemandes
                      ? 'Aucune demande archivée.'
                      : 'Aucune demande à confirmer ou refusée.',
                ),
              )
            else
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
    final scannerDisponible =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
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
      body: Center(
        child: SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                if (widget.role == 'Propriétaire')
                  const CommandesFournisseursEnAttenteBanniere(
                    role: 'PROPRIETAIRE',
                  ),
                if (_proprietaire || widget.demandeInitialeId != null) ...[
                  const SizedBox(height: 12),
                  _demandesEnAttente(),
                ],
                Row(
                  children: [
                    if (scannerDisponible) ...[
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
                    ],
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
                OutlinedButton.icon(
                  onPressed: () async {
                    final produit = await rechercherArticleParPhoto(
                      context,
                      Donnees.produits,
                      role: widget.role,
                    );
                    if (produit != null && mounted) {
                      setState(() => _selectionnerProduit(produit));
                    }
                  },
                  icon: const Icon(Icons.photo_camera_outlined),
                  label: const Text('RECHERCHER PAR PHOTO'),
                ),
                const SizedBox(height: 16),
                if (produitChoisi == null && resultats.isEmpty)
                  const CadreListeVide('Aucun article trouvé.'),
                if (produitChoisi == null)
                  for (var p in resultats)
                    CarteArticle(
                      color: Colors.white,
                      onTap: () => setState(() {
                        _selectionnerProduit(p);
                      }),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ArticleImage(
                                chemin: p.imageUrl,
                                code: p.code,
                                taille: 64,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.nom,
                                      style: const TextStyle(
                                        color: bleuNuit,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 16,
                                      ),
                                    ),
                                    const SizedBox(height: 5),
                                    Text(
                                      'Code ${p.code}',
                                      style: const TextStyle(
                                        color: Color(0xFF596579),
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              BadgeStockArticle(stock: p.stock),
                              BadgePrixVenteArticle(prix: p.prixVente),
                              if (_proprietaire)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF5EFE6),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: dore),
                                  ),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'PRIX D’ACHAT',
                                        style: TextStyle(
                                          color: bleuNuit,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        prixAchatAffiche(p),
                                        style: const TextStyle(
                                          color: bleuNuit,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                            ],
                          ),
                        ],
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
                        ArticleImage(
                          chemin: produitChoisi!.imageUrl,
                          code: produitChoisi!.code,
                          taille: 96,
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton.icon(
                          onPressed: impressionEnCours
                              ? null
                              : () => _imprimerEtiquette(produitChoisi!),
                          icon: const Icon(Icons.print),
                          label: Text(
                            impressionEnCours
                                ? 'PRÉPARATION...'
                                : 'IMPRIMER L’ÉTIQUETTE',
                          ),
                        ),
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
                                      fournisseurCtrl.clear();
                                      prixAchatCtrl.clear();
                                    }),
                              child: const Text('CHANGER'),
                            ),
                          ],
                        ),
                        DetailsArticle(
                          produit: produitChoisi!,
                          role: widget.role,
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
                            controller: prixAchatCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: fournisseurSelectionne == null
                                  ? 'Prix d’achat — sélectionnez un fournisseur'
                                  : 'Prix d’achat (${fournisseurSelectionne!['localisation'] == 'ETRANGER' ? 'USD' : 'FCFA'})',
                              helperText: fournisseurSelectionne == null
                                  ? 'Prix actuel : ${prixAchatAffiche(produitChoisi!)}'
                                  : fournisseurSelectionne!['localisation'] ==
                                        null
                                  ? 'Localisation inconnue : prix saisi en FCFA.'
                                  : null,
                              border: const OutlineInputBorder(),
                            ),
                            enabled: fournisseurSelectionne != null,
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
                                  (fournisseur) => DropdownMenuItem(
                                    value: fournisseur['id'].toString(),
                                    child: Text(fournisseur['nom'].toString()),
                                  ),
                                )
                                .toList(),
                            onChanged: (valeur) => setState(() {
                              fournisseurCtrl.text = valeur ?? '';
                              prixAchatCtrl.clear();
                            }),
                          ),
                        const SizedBox(height: 10),
                        Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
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
