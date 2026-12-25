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
  final bool saisieSeule;
  final bool fermerPageApresSaisieInitiale;
  final VoidCallback? apresApprovisionnement;
  const ApprovisionnementPage({
    super.key,
    required this.role,
    this.produitInitial,
    this.demandeInitialeId,
    this.saisieSeule = false,
    this.fermerPageApresSaisieInitiale = false,
    this.apresApprovisionnement,
  });
  @override
  State<ApprovisionnementPage> createState() => _ApprovisionnementPageState();
}

class _ApprovisionnementPageState extends State<ApprovisionnementPage> {
  final _alertesArticles = ControleurAlertesArticles();
  Produit? produitChoisi;
  String recherche = '';
  final qteCtrl = TextEditingController();
  final FocusNode _focusQuantite = FocusNode();
  final prixAchatCtrl = TextEditingController();
  final fournisseurCtrl = TextEditingController();
  DateTime date = heureCameroun(DateTime.now());
  bool enCours = false;
  bool impressionEnCours = false;
  bool chargementDemandes = false;
  bool afficherArchivesDemandes = false;
  bool _saisiePopupMobile = false;
  VoidCallback? _fermerPopupSaisie;
  VoidCallback? _rafraichirPopupSaisie;
  bool _saisieInitialeOuverte = false;
  Future<void> Function(Produit)? _ouvrirSaisieGestionnaire;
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
  String get _roleAlertes => switch (widget.role) {
    'Propriétaire' => 'PROPRIETAIRE',
    'Gestionnaire' => 'GESTIONNAIRE',
    'Vendeuse' => 'VENDEUR',
    _ => widget.role,
  };

  void _actualiserSaisie(VoidCallback changement) {
    setState(changement);
    _rafraichirPopupSaisie?.call();
  }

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
    if (produitChoisi?.code != produit.code) qteCtrl.clear();
    produitChoisi = produit;
    _renseignerFournisseurEtPrix(produit);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && produitChoisi?.code == produit.code) {
        _focusQuantite.requestFocus();
      }
    });
  }

  Future<void> _selectionnerPourApprovisionnement(Produit produit) async {
    final ouvrirSaisie = _ouvrirSaisieGestionnaire;
    if (ouvrirSaisie != null) {
      await ouvrirSaisie(produit);
      return;
    }
    if (!mounted) return;
    setState(() => _selectionnerProduit(produit));
  }

  Future<void> _chargerFournisseurs() async {
    try {
      final liste = await Supa.getFournisseursDetails();
      final taux = await Supa.getTauxChangeUsd();
      final associations = await Supa.getFournisseursArticlesSimulation();
      if (mounted) {
        _actualiserSaisie(() {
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
    _alertesArticles.demarrer();
    if (_proprietaire) _chargerFournisseurs();
    produitChoisi = widget.produitInitial;
    if (produitChoisi != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _focusQuantite.requestFocus();
      });
    }
    if (_proprietaire || widget.demandeInitialeId != null) _chargerDemandes();
  }

  @override
  void dispose() {
    _alertesArticles.dispose();
    qteCtrl.dispose();
    _focusQuantite.dispose();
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
      await _selectionnerPourApprovisionnement(trouve.first);
    } else {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Produit introuvable')));
    }
  }

  Future<void> _imprimerEtiquette(Produit produit) async {
    _actualiserSaisie(() => impressionEnCours = true);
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
      if (mounted) _actualiserSaisie(() => impressionEnCours = false);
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

    _actualiserSaisie(() => enCours = true);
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
        _actualiserSaisie(() {
          produitChoisi = null;
          qteCtrl.clear();
          prixAchatCtrl.clear();
          fournisseurCtrl.clear();
        });
        _fermerPopupSaisie?.call();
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
      _actualiserSaisie(() {
        produitChoisi = null;
        qteCtrl.clear();
        prixAchatCtrl.clear();
        fournisseurCtrl.clear();
      });
      _fermerPopupSaisie?.call();
      if (_proprietaire) await _chargerDemandes();
      if (mounted) widget.apresApprovisionnement?.call();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Échec de l’approvisionnement : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) _actualiserSaisie(() => enCours = false);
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
                    labelText: 'Motif du refus (facultatif)',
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
                if (approuver && v.isEmpty) return;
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
      motif = valeur.trim().isEmpty ? null : valeur.trim();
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
        final code = demande['code']?.toString();
        final articles = Donnees.produits.where(
          (article) => article.code == code,
        );
        final stock = articles.isEmpty ? null : articles.first.stock;
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          elevation: 1,
          color: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Color(0xFFE5E7EB)),
          ),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        demande['reference'].toString(),
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 13,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                    if (demande['statut'] == 'A_VALIDER')
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFEF3C7),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          'À valider',
                          style: TextStyle(
                            color: Color(0xFF92400E),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      )
                    else if (demande['statut'] == 'REFUSEE')
                      PopupMenuButton<String>(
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
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  '${demande['code']} · ${demande['produit']}',
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF111827),
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${demande['quantite']} unité(s) · demande de ${demande['demandeur']}',
                      style: const TextStyle(color: Color(0xFF6B7280)),
                    ),
                    if (stock != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: stock <= 3
                              ? const Color(0xFFFFF7ED)
                              : const Color(0xFFEFF6FF),
                          border: Border.all(
                            color: stock <= 3
                                ? const Color(0xFFFED7AA)
                                : const Color(0xFFBFDBFE),
                          ),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'Stock actuel : $stock unités',
                          style: TextStyle(
                            color: stock <= 3
                                ? const Color(0xFF9A3412)
                                : const Color(0xFF1D4ED8),
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                  ],
                ),
                if (_proprietaire &&
                    !afficherArchivesDemandes &&
                    demande['statut'] == 'A_VALIDER') ...[
                  const SizedBox(height: 12),
                  const Divider(height: 1, color: Color(0xFFF3F4F6)),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: enCours
                              ? null
                              : () =>
                                    _traiterDemande(demande, approuver: false),
                          icon: const Icon(Icons.close, size: 18),
                          label: const Text('Refuser'),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: enCours
                              ? null
                              : () => _traiterDemande(demande, approuver: true),
                          icon: const Icon(Icons.check, size: 18),
                          label: const Text('Valider'),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
    return Card(
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Color(0xFFE5E7EB)),
      ),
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
                OutlinedButton.icon(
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

  Widget _interfaceGestionnaire({
    required bool scannerDisponible,
    required Future<void> Function() rechercherParPhoto,
  }) {
    late Widget Function() panneauSaisie;
    late bool bureau;

    Future<void> ouvrirSaisie(Produit produit) async {
      if (!mounted) return;
      setState(() => _selectionnerProduit(produit));
      if (bureau) return;

      _saisiePopupMobile = true;
      try {
        await showDialog<void>(
          context: context,
          builder: (dialogContext) {
            final media = MediaQuery.of(dialogContext);
            final largeurDialog = (media.size.width - 32)
                .clamp(280.0, 620.0)
                .toDouble();
            final hauteurDialog =
                (media.size.height - media.viewInsets.bottom - 48)
                    .clamp(280.0, 720.0)
                    .toDouble();
            return StatefulBuilder(
              builder: (popupContext, actualiserPopup) {
                _fermerPopupSaisie = () {
                  if (popupContext.mounted) Navigator.of(popupContext).pop();
                };
                _rafraichirPopupSaisie = () {
                  if (popupContext.mounted) actualiserPopup(() {});
                };
                return Dialog(
                  insetPadding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 24,
                  ),
                  backgroundColor: _proprietaire
                      ? Colors.white
                      : const Color(0xFFF8F9FA),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: SizedBox(
                    width: largeurDialog,
                    height: hauteurDialog,
                    child: panneauSaisie(),
                  ),
                );
              },
            );
          },
        );
      } finally {
        if (mounted) setState(() => _saisiePopupMobile = false);
        _fermerPopupSaisie = null;
        _rafraichirPopupSaisie = null;
      }
    }

    Widget carteProduit(Produit produit) {
      final selectionne = produitChoisi?.code == produit.code;
      final couleurStock = produit.stock >= 10
          ? const Color(0xFFDCFCE7)
          : const Color(0xFFFEF3C7);
      final couleurTexteStock = produit.stock >= 10
          ? const Color(0xFF166534)
          : const Color(0xFF92400E);
      final prix = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'PRIX DE VENTE',
            style: TextStyle(
              color: Color(0xFF6B7280),
              fontSize: 9,
              fontWeight: FontWeight.w700,
            ),
          ),
          Text(
            '${produit.prixVente} FCFA',
            style: const TextStyle(
              color: Color(0xFF111827),
              fontSize: 13,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (_proprietaire)
            Container(
              decoration: BoxDecoration(
                color: const Color(0xFFF5EFE6),
                border: Border.all(color: dore),
                borderRadius: BorderRadius.circular(8),
              ),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'PRIX D’ACHAT',
                    style: TextStyle(
                      color: bleuNuit,
                      fontSize: 9,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    prixAchatAffiche(produit),
                    style: const TextStyle(
                      color: bleuNuit,
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
      final boutonApprovisionner = OutlinedButton.icon(
        onPressed: () => ouvrirSaisie(produit),
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFF374151),
          side: const BorderSide(color: Color(0xFFD1D5DB)),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          visualDensity: VisualDensity.compact,
        ),
        icon: const Icon(Icons.add, size: 15),
        label: const Text(
          'APPROVISIONNER',
          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700),
        ),
      );
      return Card(
        margin: EdgeInsets.zero,
        color: _proprietaire
            ? Colors.white
            : selectionne
            ? const Color(0xFFF0FDF4)
            : Colors.white,
        elevation: 1,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: selectionne
                ? (_proprietaire ? dore : const Color(0xFF2E9E5B))
                : const Color(0xFFE5E7EB),
            width: selectionne ? 2 : 1,
          ),
        ),
        child: Stack(
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => ouvrirSaisie(produit),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ArticleImage(
                            chemin: produit.imageUrl,
                            code: produit.code,
                            taille: 58,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        produit.nom,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: _proprietaire
                                              ? bleuNuit
                                              : const Color(0xFF1F2937),
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                        ),
                                      ),
                                    ),
                                    if (selectionne) ...[
                                      const SizedBox(width: 4),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFDCFCE7),
                                          borderRadius: BorderRadius.circular(
                                            999,
                                          ),
                                        ),
                                        child: const Text(
                                          'SÉLECTIONNÉ',
                                          style: TextStyle(
                                            color: Color(0xFF166534),
                                            fontSize: 9,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ],
                                    const SizedBox(width: 36),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  _proprietaire
                                      ? 'Code ${produit.code}'
                                      : 'Code : ${produit.code}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Color(0xFF6B7280),
                                    fontSize: 11,
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: couleurStock,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    'Stock : ${produit.stock}',
                                    style: TextStyle(
                                      color: couleurTexteStock,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF9FAFB),
                        border: Border.all(color: const Color(0xFFF3F4F6)),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: _proprietaire
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                prix,
                                if (!selectionne) boutonApprovisionner,
                              ],
                            )
                          : Row(
                              children: [
                                Expanded(child: prix),
                                if (!selectionne) boutonApprovisionner,
                              ],
                            ),
                    ),
                  ],
                ),
              ),
            ),
            Positioned(
              top: 0,
              right: 0,
              child: AlertesArticle(
                stock: produit.stock,
                controleur: _alertesArticles,
                code: produit.code,
                role: _roleAlertes,
              ),
            ),
          ],
        ),
      );
    }

    Widget catalogue({required bool scrollable}) => GridView.builder(
      shrinkWrap: !scrollable,
      physics: scrollable
          ? const ClampingScrollPhysics()
          : const NeverScrollableScrollPhysics(),
      itemCount: resultats.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: scrollable ? 2 : 1,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
        mainAxisExtent: _proprietaire ? 300 : 190,
      ),
      itemBuilder: (context, index) => carteProduit(resultats[index]),
    );

    Widget barreRecherche(double largeur) {
      final champ = TextField(
        onChanged: (value) => setState(() => recherche = value),
        decoration: InputDecoration(
          hintText: 'Rechercher par nom, code-barres (ex: 001...)',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: scannerDisponible
              ? IconButton(
                  tooltip: 'Scanner un code-barres',
                  onPressed: scanner,
                  icon: const Icon(Icons.qr_code_scanner),
                )
              : null,
          filled: true,
          fillColor: Colors.white,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
      );
      final photo = OutlinedButton.icon(
        onPressed: rechercherParPhoto,
        style: OutlinedButton.styleFrom(
          foregroundColor: const Color(0xFF374151),
          side: const BorderSide(color: Color(0xFFD1D5DB)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        ),
        icon: const Icon(Icons.photo_camera_outlined, size: 18),
        label: const Text(
          'RECHERCHER PAR PHOTO',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
        ),
      );
      final horizontal = largeur >= 620;
      return Card(
        margin: EdgeInsets.zero,
        elevation: 1,
        color: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Color(0xFFE5E7EB)),
        ),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: horizontal
              ? Row(
                  children: [
                    Expanded(child: champ),
                    const SizedBox(width: 12),
                    photo,
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [champ, const SizedBox(height: 10), photo],
                ),
        ),
      );
    }

    panneauSaisie = () => Card(
      margin: EdgeInsets.zero,
      color: _proprietaire ? Colors.white : const Color(0xFFF8F9FA),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: Color(0xFFE5E7EB)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'SAISIE D’APPROVISIONNEMENT',
                    style: TextStyle(
                      color: _proprietaire ? bleuNuit : const Color(0xFF111827),
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
                if (_saisiePopupMobile)
                  IconButton(
                    tooltip: 'Fermer la saisie',
                    onPressed: enCours ? null : _fermerPopupSaisie,
                    icon: const Icon(Icons.close),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFF3F4F6),
                      foregroundColor: const Color(0xFF4B5563),
                    ),
                    visualDensity: VisualDensity.compact,
                  ),
                if (produitChoisi != null)
                  OutlinedButton(
                    onPressed: enCours
                        ? null
                        : () {
                            setState(() {
                              produitChoisi = null;
                              qteCtrl.clear();
                            });
                            _fermerPopupSaisie?.call();
                          },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF374151),
                      side: const BorderSide(color: Color(0xFFD1D5DB)),
                      shape: const StadiumBorder(),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text(
                      'CHANGER',
                      style: TextStyle(fontSize: 10),
                    ),
                  ),
              ],
            ),
            const Divider(height: 20, color: Color(0xFFF3F4F6)),
            Expanded(
              child: produitChoisi == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 56,
                              height: 56,
                              decoration: const BoxDecoration(
                                color: Color(0xFFF3F4F6),
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.inventory_2_outlined,
                                color: Color(0xFF9CA3AF),
                                size: 28,
                              ),
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Aucun article sélectionné',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Color(0xFF1F2937),
                                fontWeight: FontWeight.w700,
                                fontSize: 16,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Cliquez sur un article dans le catalogue à gauche ou scannez un code-barres pour enregistrer une entrée en stock.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Color(0xFF6B7280),
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(
                                color: const Color(0xFFF3F4F6),
                              ),
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x0D000000),
                                  blurRadius: 8,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ArticleImage(
                                  chemin: produitChoisi!.imageUrl,
                                  code: produitChoisi!.code,
                                  taille: 72,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        produitChoisi!.nom,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          color: Color(0xFF111827),
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        'Stock actuel : ${produitChoisi!.stock} · Prix de vente : ${produitChoisi!.prixVente} FCFA',
                                        style: const TextStyle(
                                          color: Color(0xFF6B7280),
                                          fontSize: 11,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      OutlinedButton.icon(
                                        onPressed: impressionEnCours
                                            ? null
                                            : () => _imprimerEtiquette(
                                                produitChoisi!,
                                              ),
                                        style: OutlinedButton.styleFrom(
                                          foregroundColor: const Color(
                                            0xFF374151,
                                          ),
                                          side: const BorderSide(
                                            color: Color(0xFFD1D5DB),
                                          ),
                                          shape: const StadiumBorder(),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 9,
                                            vertical: 6,
                                          ),
                                          visualDensity: VisualDensity.compact,
                                        ),
                                        icon: const Icon(
                                          Icons.print_outlined,
                                          size: 16,
                                        ),
                                        label: Text(
                                          impressionEnCours
                                              ? 'PRÉPARATION...'
                                              : 'IMPRIMER L’ÉTIQUETTE',
                                          style: const TextStyle(fontSize: 10),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: qteCtrl,
                            focusNode: _focusQuantite,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => _actualiserSaisie(() {}),
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF111827),
                            ),
                            decoration: InputDecoration(
                              labelText: 'Quantité reçue *',
                              labelStyle: TextStyle(
                                color: _proprietaire
                                    ? bleuNuit
                                    : const Color(0xFF4F46E5),
                                fontWeight: FontWeight.w600,
                              ),
                              filled: true,
                              fillColor: Colors.white,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: _proprietaire
                                      ? bleuNuit
                                      : const Color(0xFFA5B4FC),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: _proprietaire
                                      ? bleuNuit
                                      : const Color(0xFFA5B4FC),
                                  width: 2,
                                ),
                              ),
                              suffixIcon: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: 'Diminuer la quantité',
                                    onPressed: enCours
                                        ? null
                                        : () => _actualiserSaisie(() {
                                            final valeur =
                                                int.tryParse(qteCtrl.text) ?? 0;
                                            qteCtrl.text =
                                                (valeur > 0 ? valeur - 1 : 0)
                                                    .toString();
                                          }),
                                    icon: const Icon(Icons.remove),
                                  ),
                                  IconButton(
                                    tooltip: 'Augmenter la quantité',
                                    onPressed: enCours
                                        ? null
                                        : () => _actualiserSaisie(() {
                                            final valeur =
                                                int.tryParse(qteCtrl.text) ?? 0;
                                            qteCtrl.text =
                                                (valeur < 0 ? 1 : valeur + 1)
                                                    .toString();
                                          }),
                                    icon: const Icon(Icons.add),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (_proprietaire) ...[
                            const SizedBox(height: 10),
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
                                      child: Text(
                                        fournisseur['nom'].toString(),
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (valeur) => _actualiserSaisie(() {
                                fournisseurCtrl.text = valeur ?? '';
                                prixAchatCtrl.clear();
                              }),
                            ),
                            const SizedBox(height: 10),
                            TextField(
                              controller: prixAchatCtrl,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: fournisseurSelectionne == null
                                    ? 'Prix d’achat — sélectionnez un fournisseur'
                                    : 'Prix d’achat (${fournisseurSelectionne!['localisation'] == 'ETRANGER' ? 'USD' : 'FCFA'})',
                                border: const OutlineInputBorder(),
                              ),
                              enabled: fournisseurSelectionne != null,
                            ),
                          ],
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF0FDF4),
                              border: Border.all(
                                color: const Color(0xFFBBF7D0),
                              ),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Stock actuel : ${produitChoisi!.stock}',
                                    style: const TextStyle(
                                      color: Color(0xFF166534),
                                      fontSize: 11,
                                    ),
                                  ),
                                ),
                                const Text('→'),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Nouveau stock estimé : ${produitChoisi!.stock + (int.tryParse(qteCtrl.text) ?? 0)}',
                                    textAlign: TextAlign.end,
                                    style: const TextStyle(
                                      color: Color(0xFF166534),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(
                                color: const Color(0xFFF3F4F6),
                              ),
                              borderRadius: BorderRadius.circular(16),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x0D000000),
                                  blurRadius: 8,
                                  offset: Offset(0, 2),
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.calendar_today_outlined,
                                  size: 16,
                                  color: Color(0xFF6B7280),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    'Date : ${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}',
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                TextButton(
                                  onPressed: () async {
                                    final d = await showDatePicker(
                                      context: context,
                                      initialDate: date,
                                      firstDate: DateTime(2024),
                                      lastDate: DateTime(2030),
                                    );
                                    if (d != null && mounted) {
                                      _actualiserSaisie(() => date = d);
                                    }
                                  },
                                  style: TextButton.styleFrom(
                                    backgroundColor: _proprietaire
                                        ? Colors.white
                                        : const Color(0xFFEEF2FF),
                                    foregroundColor: _proprietaire
                                        ? bleuNuit
                                        : const Color(0xFF4F46E5),
                                    shape: const StadiumBorder(),
                                  ),
                                  child: const Text(
                                    'CHANGER',
                                    style: TextStyle(fontSize: 10),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: produitChoisi == null || enCours
                    ? null
                    : validerApprovisionnement,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _proprietaire
                      ? vertC
                      : const Color(0xFF059669),
                  disabledBackgroundColor: const Color(0xFFE5E7EB),
                  foregroundColor: Colors.white,
                  disabledForegroundColor: const Color(0xFF9CA3AF),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  enCours ? 'ENVOI...' : 'VALIDER APPROVISIONNEMENT',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    _ouvrirSaisieGestionnaire = ouvrirSaisie;
    return LayoutBuilder(
      builder: (context, contraintes) {
        bureau = widget.saisieSeule || contraintes.maxWidth >= 840;
        if (widget.saisieSeule) return panneauSaisie();
        if (widget.produitInitial != null &&
            !_saisieInitialeOuverte &&
            !bureau) {
          _saisieInitialeOuverte = true;
          WidgetsBinding.instance.addPostFrameCallback((_) async {
            if (mounted && produitChoisi != null) {
              await _ouvrirSaisieGestionnaire?.call(produitChoisi!);
              if (mounted &&
                  widget.fermerPageApresSaisieInitiale &&
                  ModalRoute.of(context)?.isCurrent == true) {
                Navigator.of(context).pop();
              }
            }
          });
        }
        final nbColonnes = contraintes.maxWidth >= 1000
            ? 2
            : contraintes.maxWidth >= 620
            ? 2
            : 1;
        final enteteCatalogue = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_proprietaire) ...[
              const CommandesFournisseursEnAttenteBanniere(
                role: 'PROPRIETAIRE',
              ),
              const SizedBox(height: 12),
              _demandesEnAttente(),
            ],
            LayoutBuilder(
              builder: (context, dimensions) =>
                  barreRecherche(dimensions.maxWidth),
            ),
            const SizedBox(height: 14),
            Text(
              'Produits disponibles pour l’approvisionnement (${resultats.length} articles)',
              style: const TextStyle(
                color: Color(0xFF6B7280),
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 10),
          ],
        );
        final contenuCatalogue = _proprietaire && bureau
            ? CustomScrollView(
                slivers: [
                  SliverToBoxAdapter(child: enteteCatalogue),
                  if (resultats.isEmpty)
                    const SliverToBoxAdapter(
                      child: CadreListeVide('Aucun article trouvé.'),
                    )
                  else
                    SliverGrid(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 12,
                            mainAxisSpacing: 12,
                            mainAxisExtent: 300,
                          ),
                      delegate: SliverChildBuilderDelegate(
                        (context, index) => carteProduit(resultats[index]),
                        childCount: resultats.length,
                      ),
                    ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  enteteCatalogue,
                  if (resultats.isEmpty)
                    const CadreListeVide('Aucun article trouvé.')
                  else if (bureau)
                    Expanded(child: catalogue(scrollable: true))
                  else
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: resultats.length,
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount: nbColonnes,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                        mainAxisExtent: _proprietaire ? 300 : 210,
                      ),
                      itemBuilder: (context, index) =>
                          carteProduit(resultats[index]),
                    ),
                ],
              );

        if (bureau) {
          final hauteurPanneau = (contraintes.maxHeight - 40)
              .clamp(360.0, 720.0)
              .toDouble();
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1440),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 20,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 7, child: contenuCatalogue),
                    const SizedBox(width: 20),
                    Expanded(
                      flex: 5,
                      child: SizedBox(
                        height: hauteurPanneau,
                        child: _saisiePopupMobile ? null : panneauSaisie(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [contenuCatalogue],
          ),
        );
      },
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
    final scannerDisponible = scannerCodeBarresDisponible;
    Future<void> rechercherParPhoto() async {
      final produit = await rechercherArticleParPhoto(
        context,
        Donnees.produits,
        role: _roleAlertes,
      );
      if (produit != null && mounted) {
        await _selectionnerPourApprovisionnement(produit);
      }
    }

    if (widget.saisieSeule) {
      return _interfaceGestionnaire(
        scannerDisponible: scannerDisponible,
        rechercherParPhoto: rechercherParPhoto,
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
      body: widget.role == 'Gestionnaire' || _proprietaire
          ? _interfaceGestionnaire(
              scannerDisponible: scannerDisponible,
              rechercherParPhoto: rechercherParPhoto,
            )
          : Center(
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
                      if (_proprietaire ||
                          widget.demandeInitialeId != null) ...[
                        const SizedBox(height: 12),
                        _demandesEnAttente(),
                      ],
                      TextField(
                        onChanged: (v) => setState(() => recherche = v),
                        decoration: InputDecoration(
                          hintText: 'Rechercher 001...',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: scannerDisponible
                              ? IconButton(
                                  tooltip: 'Scanner un code-barres',
                                  onPressed: scanner,
                                  icon: const Icon(Icons.qr_code_scanner),
                                )
                              : null,
                          filled: true,
                          fillColor: Colors.white,
                          border: const OutlineInputBorder(
                            borderSide: BorderSide.none,
                          ),
                        ),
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
                            actionEnHautADroite: AlertesArticle(
                              stock: p.stock,
                              controleur: _alertesArticles,
                              code: p.code,
                              role: widget.role,
                            ),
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
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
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
                                    const SizedBox(width: 48),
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
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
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
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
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
                                          child: Text(
                                            fournisseur['nom'].toString(),
                                          ),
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
                                  Text(
                                    '${date.day}/${date.month}/${date.year}',
                                  ),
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
