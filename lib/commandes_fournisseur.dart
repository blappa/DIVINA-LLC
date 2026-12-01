import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'app.dart';
import 'supabase_service.dart';
import 'vendeuse.dart';
import 'xlsx_export.dart';

Future<Uint8List> _genererPdfCommande({
  required String reference,
  required String fournisseur,
  required String contact,
  required String datePrevue,
  required List<List<String>> articles,
  required String total,
}) async {
  final document = pw.Document();
  document.addPage(
    pw.MultiPage(
      build: (_) => [
        pw.Text(
          'DIVINA LLC',
          style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 8),
        pw.Text('BON DE COMMANDE $reference'),
        pw.Text('Fournisseur : $fournisseur'),
        if (contact.isNotEmpty) pw.Text('WhatsApp fournisseur : $contact'),
        pw.Text('Livraison prévue : $datePrevue'),
        pw.SizedBox(height: 18),
        pw.TableHelper.fromTextArray(
          headers: const [
            'Article',
            'Code-barres',
            'Qté',
            'Prix achat',
            'Total',
          ],
          data: articles,
        ),
        pw.SizedBox(height: 16),
        pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            'TOTAL : $total FCFA',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          ),
        ),
        pw.SizedBox(height: 24),
        pw.Text(
          'Bon de commande - les étiquettes produits ne portent aucun prix.',
        ),
      ],
    ),
  );
  return document.save();
}

String _extensionImage(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4e &&
      bytes[3] == 0x47) {
    return 'png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff) {
    return 'jpeg';
  }
  throw const FormatException(
    'Le format d’image doit être PNG ou JPEG pour l’export Excel.',
  );
}

Future<Uint8List> _genererPdfEtiquettesCommande({
  required String reference,
  required List<Map<String, dynamic>> lignes,
}) async {
  final etiquettes = <Map<String, String>>[];
  for (final ligne in lignes) {
    final quantiteRestante =
        (ligne['qte_commandee'] as num).toInt() -
        (ligne['qte_recue'] as num).toInt();
    for (var index = 0; index < quantiteRestante; index++) {
      etiquettes.add({
        'produit': ligne['produit'].toString(),
        'code': ligne['code'].toString(),
      });
    }
  }
  if (etiquettes.isEmpty) {
    throw StateError('Aucune quantité restante à étiqueter.');
  }

  final document = pw.Document();
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(8 * PdfPageFormat.mm),
      build: (_) => [
        pw.Text(
          'ÉTIQUETTES DE RÉCEPTION · $reference',
          style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6 * PdfPageFormat.mm),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
          children: [
            for (var debut = 0; debut < etiquettes.length; debut += 3)
              pw.TableRow(
                children: [
                  for (var colonne = 0; colonne < 3; colonne++)
                    if (debut + colonne < etiquettes.length)
                      pw.Container(
                        height: 35 * PdfPageFormat.mm,
                        padding: const pw.EdgeInsets.all(2 * PdfPageFormat.mm),
                        child: pw.Column(
                          mainAxisAlignment: pw.MainAxisAlignment.center,
                          children: [
                            pw.Text(
                              etiquettes[debut + colonne]['produit']!,
                              maxLines: 1,
                              textAlign: pw.TextAlign.center,
                              style: pw.TextStyle(
                                fontSize: 8,
                                fontWeight: pw.FontWeight.bold,
                              ),
                            ),
                            pw.SizedBox(height: 2 * PdfPageFormat.mm),
                            pw.BarcodeWidget(
                              barcode: pw.Barcode.code128(),
                              data: etiquettes[debut + colonne]['code']!,
                              width: 52 * PdfPageFormat.mm,
                              height: 15 * PdfPageFormat.mm,
                            ),
                            pw.Text(
                              etiquettes[debut + colonne]['code']!,
                              style: const pw.TextStyle(fontSize: 7),
                            ),
                          ],
                        ),
                      )
                    else
                      pw.SizedBox(height: 35 * PdfPageFormat.mm),
                ],
              ),
          ],
        ),
      ],
    ),
  );
  return document.save();
}

Future<void> _imprimerEtiquettesCommande(
  String reference,
  List<Map<String, dynamic>> lignes,
) async {
  final pdf = await _genererPdfEtiquettesCommande(
    reference: reference,
    lignes: lignes,
  );
  await Printing.layoutPdf(
    name: 'etiquettes-$reference.pdf',
    onLayout: (_) async => pdf,
  );
}

class CommandesFournisseurPage extends StatefulWidget {
  const CommandesFournisseurPage({super.key, required this.role});

  final String role;

  @override
  State<CommandesFournisseurPage> createState() =>
      _CommandesFournisseurPageState();
}

class CommandesFournisseursEnAttenteBanniere extends StatefulWidget {
  const CommandesFournisseursEnAttenteBanniere({super.key, required this.role});

  final String role;

  @override
  State<CommandesFournisseursEnAttenteBanniere> createState() =>
      _CommandesFournisseursEnAttenteBanniereState();
}

class _CommandesFournisseursEnAttenteBanniereState
    extends State<CommandesFournisseursEnAttenteBanniere> {
  late Future<List<Map<String, dynamic>>> _commandes;

  @override
  void initState() {
    super.initState();
    _commandes = Supa.getCommandesFournisseurs();
  }

  Future<void> _ouvrirReception() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CommandesFournisseurPage(role: widget.role),
      ),
    );
    if (mounted) setState(() => _commandes = Supa.getCommandesFournisseurs());
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _commandes,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Card(
          color: Colors.orange.shade50,
          child: ListTile(
            leading: const Icon(Icons.sync_problem, color: Colors.orange),
            title: const Text(
              'Impossible de vérifier les commandes en attente.',
            ),
            trailing: IconButton(
              tooltip: 'Réessayer',
              onPressed: () =>
                  setState(() => _commandes = Supa.getCommandesFournisseurs()),
              icon: const Icon(Icons.refresh),
            ),
          ),
        );
      }
      if (!snapshot.hasData) return const SizedBox.shrink();
      final nombre = snapshot.data!
          .where(
            (commande) =>
                commande['statut'] == 'EN_ATTENTE' ||
                commande['statut'] == 'PARTIELLE',
          )
          .length;
      if (nombre == 0) return const SizedBox.shrink();
      return Card(
        color: Colors.orange.shade100,
        child: ListTile(
          leading: const Icon(Icons.pending_actions, color: Colors.deepOrange),
          title: Text(
            'Commande en attente ($nombre)',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          trailing: FilledButton(
            onPressed: _ouvrirReception,
            style: FilledButton.styleFrom(backgroundColor: Colors.deepOrange),
            child: const Text('RÉCEPTIONNER'),
          ),
        ),
      );
    },
  );
}

class _CommandesFournisseurPageState extends State<CommandesFournisseurPage> {
  List<Map<String, dynamic>> commandes = [];
  List<Map<String, dynamic>> fournisseurs = [];
  bool chargement = true;
  String? erreur;
  String statutFiltre = 'TOUS';

  @override
  void initState() {
    super.initState();
    unawaited(charger());
  }

  Future<void> charger() async {
    setState(() {
      chargement = true;
      erreur = null;
    });
    try {
      final donneesFournisseurs = widget.role == 'PROPRIETAIRE'
          ? await Supa.getFournisseursDetails()
          : <Map<String, dynamic>>[];
      final donneesCommandes = await Supa.getCommandesFournisseurs();
      if (!mounted) return;
      setState(() {
        fournisseurs = donneesFournisseurs;
        commandes = donneesCommandes;
        chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        erreur = error.toString();
        chargement = false;
      });
    }
  }

  Future<void> nouvelleCommande() async {
    final enregistrer = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const NouveauBonCommandePage()),
    );
    if (enregistrer == true && mounted) await charger();
  }

  Future<void> ouvrirReception(Map<String, dynamic> commande) async {
    final actualisee = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ReceptionCommandePage(commande: commande, role: widget.role),
      ),
    );
    if (actualisee == true && mounted) await charger();
  }

  String nomFournisseur(Object? id) {
    if (widget.role != 'PROPRIETAIRE') return 'Fournisseur';
    for (final fournisseur in fournisseurs) {
      if (fournisseur['id'].toString() == id?.toString()) {
        return fournisseur['nom']?.toString() ?? 'Fournisseur';
      }
    }
    return 'Fournisseur';
  }

  Future<void> ouvrirPdf(Map<String, dynamic> commande) async {
    try {
      final lignes = await Supa.getLignesCommandeFournisseur(
        commande['id'].toString(),
      );
      if (!mounted) return;
      final fournisseur = fournisseurs.firstWhere(
        (item) =>
            item['id'].toString() == commande['fournisseur_id'].toString(),
      );
      final bytes = await _genererPdfCommande(
        reference: commande['reference'].toString(),
        fournisseur: fournisseur['nom'].toString(),
        contact: fournisseur['contact']?.toString() ?? '',
        datePrevue: commande['date_prevue']?.toString() ?? 'Non définie',
        articles: lignes
            .map(
              (ligne) => [
                ligne['produit'].toString(),
                ligne['code'].toString(),
                ligne['qte_commandee'].toString(),
                ligne['prix_achat'] == null
                    ? '—'
                    : '${ligne['prix_achat']} FCFA',
                ligne['prix_achat'] == null
                    ? '—'
                    : '${(ligne['prix_achat'] as num) * (ligne['qte_commandee'] as num)} FCFA',
              ],
            )
            .toList(),
        total: commande['total']?.toString() ?? '—',
      );
      await Printing.layoutPdf(
        name: '${commande['reference']}.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de générer le PDF : $error')),
      );
    }
  }

  Future<void> exporterExcel(Map<String, dynamic> commande) async {
    try {
      final lignes = await Supa.getLignesCommandeFournisseur(
        commande['id'].toString(),
      );
      final fournisseur = fournisseurs.firstWhere(
        (item) =>
            item['id'].toString() == commande['fournisseur_id'].toString(),
      );
      final images = <XlsxEmbeddedImage>[];
      final rows = <List<Object?>>[];
      for (var index = 0; index < lignes.length; index++) {
        final ligne = lignes[index];
        Produit? produit;
        for (final candidat in Donnees.produits) {
          if (candidat.code == ligne['code'].toString()) {
            produit = candidat;
            break;
          }
        }
        final imagePath = produit?.imageUrl;
        if (imagePath != null && imagePath.trim().isNotEmpty) {
          final bytes = await Supa.telechargerImage(imagePath);
          images.add(
            XlsxEmbeddedImage(
              rowIndex: index,
              bytes: bytes,
              extension: _extensionImage(bytes),
            ),
          );
        }
        final quantite = (ligne['qte_commandee'] as num).toInt();
        final prixAchat = (ligne['prix_achat'] as num?)?.toInt();
        rows.add([
          '',
          ligne['produit'].toString(),
          ligne['code'].toString(),
          quantite,
          prixAchat,
          prixAchat == null ? null : prixAchat * quantite,
        ]);
      }

      final bytes = creerClasseurExcel(
        headers: const [
          'Image',
          'Article',
          'Code-barres',
          'Quantité',
          'Prix d’achat (FCFA)',
          'Total (FCFA)',
        ],
        rows: rows,
        images: images,
      );
      final nom = '${commande['reference']}.xlsx';
      await SharePlus.instance.share(
        ShareParams(
          title: 'Bon de commande ${commande['reference']}',
          text: 'Fournisseur : ${fournisseur['nom']}',
          files: [
            XFile.fromData(
              bytes,
              mimeType:
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
              name: nom,
            ),
          ],
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’exporter le fichier Excel : $error'),
        ),
      );
    }
  }

  Future<void> imprimerEtiquettes(Map<String, dynamic> commande) async {
    try {
      final lignes = await Supa.getLignesCommandeFournisseur(
        commande['id'].toString(),
      );
      await _imprimerEtiquettesCommande(
        commande['reference'].toString(),
        lignes,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de générer la fiche d’étiquettes : $error'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final peutCreer = widget.role == 'PROPRIETAIRE';
    final commandesFiltrees = statutFiltre == 'TOUS'
        ? commandes
        : commandes
              .where((commande) => commande['statut'] == statutFiltre)
              .toList();
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('BONS DE COMMANDE'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      floatingActionButton: peutCreer
          ? FloatingActionButton.extended(
              onPressed: nouvelleCommande,
              backgroundColor: rougeC,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('NOUVEAU BON'),
            )
          : null,
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Impossible de charger les commandes : $erreur'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: charger,
                      child: const Text('RÉESSAYER'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: charger,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final statut in const [
                        'TOUS',
                        'EN_ATTENTE',
                        'PARTIELLE',
                        'RECUE',
                      ])
                        ChoiceChip(
                          label: Text(statut),
                          selected: statutFiltre == statut,
                          onSelected: (_) =>
                              setState(() => statutFiltre = statut),
                        ),
                    ],
                  ),
                  if (commandesFiltrees.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 80),
                      child: Text(
                        'Aucun bon de commande pour le moment.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  for (final commande in commandesFiltrees)
                    Card(
                      child: Column(
                        children: [
                          ListTile(
                            onTap: () => ouvrirReception(commande),
                            title: Text(
                              commande['reference'].toString(),
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            subtitle: Text(
                              '${nomFournisseur(commande['fournisseur_id'])} · '
                              'Livraison prévue : ${commande['date_prevue'] ?? 'Non définie'}\n'
                              '${widget.role == 'PROPRIETAIRE' ? 'Total : ${commande['total']} FCFA' : 'Réception du stock'}',
                            ),
                            isThreeLine: true,
                            trailing: _StatutCommande(
                              statut: commande['statut'].toString(),
                            ),
                          ),
                          if (peutCreer ||
                              (widget.role == 'GESTIONNAIRE' &&
                                  [
                                    'EN_ATTENTE',
                                    'PARTIELLE',
                                  ].contains(commande['statut'])))
                            Wrap(
                              alignment: WrapAlignment.end,
                              children: [
                                if (peutCreer)
                                  Wrap(
                                    children: [
                                      TextButton.icon(
                                        onPressed: () => ouvrirPdf(commande),
                                        icon: const Icon(Icons.picture_as_pdf),
                                        label: const Text('VOIR LE PDF'),
                                      ),
                                      TextButton.icon(
                                        onPressed: () =>
                                            exporterExcel(commande),
                                        icon: const Icon(Icons.table_view),
                                        label: const Text('EXPORTER EXCEL'),
                                      ),
                                    ],
                                  ),
                                if ([
                                  'EN_ATTENTE',
                                  'PARTIELLE',
                                ].contains(commande['statut']))
                                  TextButton.icon(
                                    onPressed: () =>
                                        imprimerEtiquettes(commande),
                                    icon: const Icon(Icons.local_print_shop),
                                    label: const Text('FICHE CODES-BARRES'),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

class NouveauBonCommandePage extends StatefulWidget {
  const NouveauBonCommandePage({super.key, this.initialQuantites = const {}});

  final Map<String, int> initialQuantites;

  @override
  State<NouveauBonCommandePage> createState() => _NouveauBonCommandePageState();
}

class _NouveauBonCommandePageState extends State<NouveauBonCommandePage> {
  final formulaire = GlobalKey<FormState>();
  final quantiteController = TextEditingController(text: '1');
  final prixAchatController = TextEditingController();
  final Map<String, _LigneCommande> lignes = {};
  List<Map<String, dynamic>> fournisseurs = [];
  String? fournisseurId;
  String? codeSelectionne;
  DateTime datePrevue = DateTime.now().add(const Duration(days: 7));
  bool chargement = true;
  bool enregistrement = false;
  String? erreur;

  int get total => lignes.values.fold(0, (somme, ligne) => somme + ligne.total);

  @override
  void initState() {
    super.initState();
    unawaited(chargerFournisseurs());
  }

  @override
  void dispose() {
    quantiteController.dispose();
    prixAchatController.dispose();
    super.dispose();
  }

  Future<void> chargerFournisseurs() async {
    try {
      final resultat = await Supa.getFournisseursDetails();
      if (!mounted) return;
      setState(() {
        fournisseurs = resultat;
        fournisseurId = resultat.isEmpty
            ? null
            : resultat.first['id'].toString();
        for (final entree in widget.initialQuantites.entries) {
          final produits = Donnees.produits
              .where((produit) => produit.code == entree.key)
              .toList();
          if (produits.isEmpty || entree.value <= 0) continue;
          final produit = produits.first;
          lignes[produit.code] = _LigneCommande(
            produit: produit,
            quantite: entree.value,
            prixAchat: produit.prixAchat,
          );
        }
        chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        erreur = error.toString();
        chargement = false;
      });
    }
  }

  Produit? produitSelectionne() {
    for (final produit in Donnees.produits) {
      if (produit.code == codeSelectionne) return produit;
    }
    return null;
  }

  Map<String, dynamic>? get fournisseurSelectionne {
    for (final fournisseur in fournisseurs) {
      if (fournisseur['id'].toString() == fournisseurId) return fournisseur;
    }
    return null;
  }

  void ajouterLigne() {
    final produit = produitSelectionne();
    final quantite = int.tryParse(quantiteController.text.trim());
    final prixAchat = int.tryParse(prixAchatController.text.trim());
    if (produit == null || quantite == null || quantite <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sélectionne un article et une quantité valide.'),
        ),
      );
      return;
    }
    if (prixAchat == null || prixAchat < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Le prix d’achat est invalide.')),
      );
      return;
    }
    setState(() {
      final ligne = lignes[produit.code];
      if (ligne == null) {
        lignes[produit.code] = _LigneCommande(
          produit: produit,
          quantite: quantite,
          prixAchat: prixAchat,
        );
      } else {
        ligne.quantite += quantite;
        ligne.prixAchat = prixAchat;
      }
      quantiteController.text = '1';
    });
  }

  Future<void> choisirDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: datePrevue,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (date != null && mounted) setState(() => datePrevue = date);
  }

  Future<void> enregistrer() async {
    if (fournisseurId == null || lignes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Choisis un fournisseur et ajoute au moins un article.',
          ),
        ),
      );
      return;
    }
    setState(() => enregistrement = true);
    Map<String, dynamic> commande;
    try {
      commande = await Supa.creerCommandeFournisseur(
        fournisseurId: fournisseurId!,
        datePrevue: datePrevue,
        lignes: lignes.values
            .map(
              (ligne) => {
                'code': ligne.produit.code,
                'quantite': ligne.quantite,
                'prix_achat': ligne.prixAchat,
              },
            )
            .toList(),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d’enregistrer le bon : $error')),
      );
      setState(() => enregistrement = false);
      return;
    }
    if (!mounted) return;
    setState(() => enregistrement = false);

    final fournisseur = fournisseurSelectionne;
    if (fournisseur == null) return;
    final reference = commande['reference'].toString();
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Bon enregistré'),
        content: Text(
          '$reference est prêt. Tu peux générer son PDF ou le partager '
          'avec le fournisseur. La fiche de codes-barres peut être imprimée '
          'maintenant ou retrouvée par le gestionnaire dans les commandes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'fermer'),
            child: const Text('FERMER'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, 'pdf'),
            child: const Text('GÉNÉRER LE PDF'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, 'etiquettes'),
            child: const Text('FICHE CODES-BARRES'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'partager'),
            child: const Text('ENVOYER VIA WHATSAPP'),
          ),
        ],
      ),
    );
    try {
      if (action == 'pdf' || action == 'partager') {
        final pdf = await genererPdf(
          reference,
          fournisseur['nom'].toString(),
          fournisseur['contact']?.toString() ?? '',
        );
        if (action == 'pdf') {
          await Printing.layoutPdf(
            name: '$reference.pdf',
            onLayout: (_) async => pdf,
          );
        } else {
          await Printing.sharePdf(bytes: pdf, filename: '$reference.pdf');
        }
      } else if (action == 'etiquettes') {
        final lignesCommande = await Supa.getLignesCommandeFournisseur(
          commande['id'].toString(),
        );
        await _imprimerEtiquettesCommande(reference, lignesCommande);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Le bon est enregistré, mais l’export a échoué : $error',
            ),
          ),
        );
      }
    }
    if (mounted) Navigator.pop(context, true);
  }

  Future<Uint8List> genererPdf(
    String reference,
    String nomFournisseur,
    String contactFournisseur,
  ) async {
    return _genererPdfCommande(
      reference: reference,
      fournisseur: nomFournisseur,
      contact: contactFournisseur,
      datePrevue: datePrevue.toIso8601String().substring(0, 10),
      articles: lignes.values
          .map(
            (ligne) => [
              ligne.produit.nom,
              ligne.produit.code,
              ligne.quantite.toString(),
              '${ligne.prixAchat} FCFA',
              '${ligne.total} FCFA',
            ],
          )
          .toList(),
      total: total.toString(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final produits = Donnees.produits;
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('NOUVEAU BON DE COMMANDE'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(
              child: Text('Impossible de charger les fournisseurs : $erreur'),
            )
          : fournisseurs.isEmpty
          ? const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Aucun fournisseur actif. Ajoute un fournisseur avant de créer un bon.',
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : Form(
              key: formulaire,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          DropdownButtonFormField<String>(
                            initialValue: fournisseurId,
                            decoration: const InputDecoration(
                              labelText: 'Fournisseur',
                            ),
                            items: fournisseurs
                                .map(
                                  (fournisseur) => DropdownMenuItem(
                                    value: fournisseur['id'].toString(),
                                    child: Text(fournisseur['nom'].toString()),
                                  ),
                                )
                                .toList(),
                            onChanged: (value) =>
                                setState(() => fournisseurId = value),
                          ),
                          if (fournisseurSelectionne?['contact'] != null)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.chat),
                              title: const Text('WhatsApp fournisseur'),
                              subtitle: Text(
                                fournisseurSelectionne!['contact'].toString(),
                              ),
                            ),
                          const SizedBox(height: 8),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Date prévue de livraison'),
                            subtitle: Text(
                              '${datePrevue.day.toString().padLeft(2, '0')}/'
                              '${datePrevue.month.toString().padLeft(2, '0')}/'
                              '${datePrevue.year}',
                            ),
                            trailing: const Icon(Icons.calendar_month),
                            onTap: choisirDate,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          if (produits.isEmpty)
                            const Text('Aucun article enregistré.')
                          else
                            DropdownButtonFormField<String>(
                              key: ValueKey(codeSelectionne),
                              initialValue: codeSelectionne,
                              decoration: const InputDecoration(
                                labelText: 'Article',
                              ),
                              items: produits
                                  .map(
                                    (produit) => DropdownMenuItem(
                                      value: produit.code,
                                      child: Text(
                                        '${produit.nom} · ${produit.code}',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (code) {
                                Produit? produit;
                                for (final item in produits) {
                                  if (item.code == code) {
                                    produit = item;
                                    break;
                                  }
                                }
                                setState(() {
                                  codeSelectionne = code;
                                  prixAchatController.text =
                                      produit?.prixAchat.toString() ?? '';
                                });
                              },
                            ),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: quantiteController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Quantité',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TextFormField(
                                  controller: prixAchatController,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Prix d’achat unitaire',
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed: produits.isEmpty ? null : ajouterLigne,
                              icon: const Icon(Icons.add),
                              label: const Text('AJOUTER À LA COMMANDE'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  for (final ligne in lignes.values)
                    Card(
                      child: ListTile(
                        title: Text(ligne.produit.nom),
                        subtitle: Text(
                          'Code ${ligne.produit.code} · ${ligne.quantite} × '
                          '${ligne.prixAchat} FCFA',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('${ligne.total} F'),
                            IconButton(
                              onPressed: () => setState(
                                () => lignes.remove(ligne.produit.code),
                              ),
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Retirer',
                            ),
                          ],
                        ),
                      ),
                    ),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        'TOTAL : $total FCFA',
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: enregistrement ? null : enregistrer,
                    icon: enregistrement
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.save),
                    label: const Text('ENREGISTRER LE BON'),
                    style: FilledButton.styleFrom(
                      backgroundColor: bleuNuit,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class ReceptionCommandePage extends StatefulWidget {
  const ReceptionCommandePage({
    super.key,
    required this.commande,
    required this.role,
  });

  final Map<String, dynamic> commande;
  final String role;

  @override
  State<ReceptionCommandePage> createState() => _ReceptionCommandePageState();
}

class _ReceptionCommandePageState extends State<ReceptionCommandePage> {
  List<Map<String, dynamic>> lignes = [];
  bool chargement = true;
  bool scanEnCours = false;
  String? erreur;

  String get commandeId => widget.commande['id'].toString();
  bool get receptionOuverte =>
      ['EN_ATTENTE', 'PARTIELLE'].contains(widget.commande['statut']);

  @override
  void initState() {
    super.initState();
    unawaited(chargerLignes());
  }

  Future<void> chargerLignes() async {
    try {
      final resultat = await Supa.getLignesCommandeFournisseur(commandeId);
      if (!mounted) return;
      setState(() {
        lignes = resultat;
        chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        erreur = error.toString();
        chargement = false;
      });
    }
  }

  Future<void> scannerArticle() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerPage()),
    );
    if (code == null || !mounted) return;
    await receptionner(code);
  }

  Future<void> saisirCode() async {
    final controleur = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Saisie manuelle du code'),
        content: TextField(
          controller: controleur,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Code-barres'),
          onSubmitted: (value) => Navigator.pop(dialogContext, value.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controleur.text.trim()),
            child: const Text('VALIDER'),
          ),
        ],
      ),
    );
    controleur.dispose();
    if (code == null || code.isEmpty || !mounted) return;
    await receptionner(code);
  }

  Future<void> receptionner(String code) async {
    setState(() => scanEnCours = true);
    try {
      final resultat = await Supa.receptionnerLigneCommande(commandeId, code);
      final index = lignes.indexWhere(
        (ligne) => ligne['code'].toString() == resultat['code'].toString(),
      );
      if (index >= 0) {
        lignes[index] = {...lignes[index], 'qte_recue': resultat['qte_recue']};
      }
      for (final produit in Donnees.produits) {
        if (produit.code == resultat['code'].toString()) {
          produit.stock = (resultat['stock'] as num).toInt();
          break;
        }
      }
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${resultat['produit']} : ${resultat['qte_recue']}/'
            '${resultat['qte_commandee']} reçu(s)',
          ),
          backgroundColor: vertC,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Réception impossible : $error')));
    } finally {
      if (mounted) setState(() => scanEnCours = false);
    }
  }

  Future<void> terminerReception() async {
    final ecarts = lignes.where((ligne) {
      final recu = (ligne['qte_recue'] as num).toInt();
      final commande = (ligne['qte_commandee'] as num).toInt();
      return recu < commande;
    }).toList();
    if (!lignes.any((ligne) => (ligne['qte_recue'] as num).toInt() > 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Scanne au moins un article reçu.')),
      );
      return;
    }
    var accepterEcart = false;
    if (ecarts.isNotEmpty) {
      final confirmer = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Écarts de réception'),
          content: Text(
            ecarts
                .map(
                  (ligne) =>
                      '${ligne['produit']} : ${ligne['qte_recue']}/'
                      '${ligne['qte_commandee']}',
                )
                .join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('CONTINUER À SCANNER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('VALIDER LES ÉCARTS'),
            ),
          ],
        ),
      );
      if (confirmer != true || !mounted) return;
      accepterEcart = true;
    }

    setState(() => scanEnCours = true);
    try {
      await Supa.terminerReceptionCommande(
        commandeId,
        accepterEcart: accepterEcart,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Réception terminée, stock validé.')),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de terminer la réception : $error')),
      );
    } finally {
      if (mounted) setState(() => scanEnCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('RÉCEPTION PAR SCAN'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(child: Text('Impossible de charger les lignes : $erreur'))
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: ListTile(
                    title: Text(
                      widget.commande['reference'].toString(),
                      style: const TextStyle(fontWeight: FontWeight.w900),
                    ),
                    subtitle: Text(
                      'Statut : ${widget.commande['statut']}\n'
                      'Livraison prévue : ${widget.commande['date_prevue'] ?? 'Non définie'}',
                    ),
                  ),
                ),
                if (receptionOuverte) ...[
                  FilledButton.icon(
                    onPressed: scanEnCours ? null : scannerArticle,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('SCANNER UN ARTICLE'),
                    style: FilledButton.styleFrom(
                      backgroundColor: bleuNuit,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: scanEnCours ? null : saisirCode,
                    icon: const Icon(Icons.keyboard),
                    label: const Text('Saisie manuelle de secours'),
                  ),
                  if (scanEnCours) const LinearProgressIndicator(),
                  const SizedBox(height: 8),
                ],
                const Text(
                  'POINTAGE DE LA COMMANDE',
                  style: TextStyle(fontWeight: FontWeight.w900),
                ),
                for (final ligne in lignes)
                  Card(
                    child: ListTile(
                      title: Text(ligne['produit'].toString()),
                      subtitle: Text(
                        'Code : ${ligne['code']}\n'
                        'Reçu : ${ligne['qte_recue']} / ${ligne['qte_commandee']}',
                      ),
                      isThreeLine: true,
                      trailing: Icon(
                        (ligne['qte_recue'] as num) ==
                                (ligne['qte_commandee'] as num)
                            ? Icons.check_circle
                            : Icons.pending,
                        color:
                            (ligne['qte_recue'] as num) ==
                                (ligne['qte_commandee'] as num)
                            ? vertC
                            : Colors.orange,
                      ),
                    ),
                  ),
                if (receptionOuverte)
                  FilledButton(
                    onPressed: scanEnCours ? null : terminerReception,
                    style: FilledButton.styleFrom(
                      backgroundColor: vertC,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: const Text('TERMINER LA RÉCEPTION'),
                  ),
              ],
            ),
    );
  }
}

class _LigneCommande {
  _LigneCommande({
    required this.produit,
    required this.quantite,
    required this.prixAchat,
  });

  final Produit produit;
  int quantite;
  int prixAchat;

  int get total => quantite * prixAchat;
}

class _StatutCommande extends StatelessWidget {
  const _StatutCommande({required this.statut});

  final String statut;

  @override
  Widget build(BuildContext context) {
    final couleur = switch (statut) {
      'RECUE' => vertC,
      'PARTIELLE' => Colors.orange.shade800,
      'ANNULEE' => Colors.red,
      _ => bleuC,
    };
    return Chip(
      label: Text(statut),
      labelStyle: const TextStyle(color: Colors.white, fontSize: 10),
      backgroundColor: couleur,
      side: BorderSide.none,
    );
  }
}
