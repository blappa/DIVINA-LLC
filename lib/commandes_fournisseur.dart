import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'messages_erreur.dart';

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'app.dart';
import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'etiquettes_pdf.dart';
import 'montants.dart';
import 'prix_achat.dart';
import 'photo_commande.dart';
import 'police_pdf.dart';
import 'reconnaissance_photo.dart';
import 'simulation_objectif.dart';
import 'supabase_service.dart';
import 'vendeuse.dart';
import 'xlsx_export.dart';

const _devisesBon = {'FCFA', 'USD'};

String _deviseBon(Map<String, dynamic> commande) {
  final devise = commande['devise']?.toString();
  return _devisesBon.contains(devise) ? devise! : 'USD';
}

Map<String, dynamic> _fournisseurDuBon(
  List<Map<String, dynamic>> fournisseurs,
  Map<String, dynamic> commande,
) {
  for (final fournisseur in fournisseurs) {
    if (fournisseur['id'].toString() == commande['fournisseur_id'].toString()) {
      return fournisseur;
    }
  }
  return {'nom': 'Fournisseur inconnu', 'contact': ''};
}

Future<Uint8List> _genererPdfCommande({
  required String reference,
  required String fournisseur,
  required String contact,
  required String datePrevue,
  required List<List<String>> articles,
  required String total,
  required String devise,
  required bool afficherPrix,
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
          headers: [
            'Article',
            'Code-barres',
            'Qté',
            if (afficherPrix) 'Prix achat',
            if (afficherPrix) 'Total',
          ],
          data: afficherPrix
              ? articles
              : articles.map((ligne) => ligne.take(3).toList()).toList(),
        ),
        if (afficherPrix) ...[
          pw.SizedBox(height: 16),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'TOTAL : $total $devise',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
          ),
        ],
        pw.SizedBox(height: 24),
        pw.Text(
          'Bon de commande - les étiquettes produits ne portent aucun prix.',
        ),
      ],
    ),
  );
  return document.save();
}

List<List<String>> _lignesPdf(
  List<Map<String, dynamic>> lignes,
  String devise,
) => lignes.map((ligne) {
  final prix = ligne['prix_devise'] as num?;
  final quantite = (ligne['qte_commandee'] as num).toInt();
  final micros = prix == null ? null : decimalEnMicros(prix.toString());
  return [
    ligne['produit'].toString(),
    ligne['code'].toString(),
    quantite.toString(),
    micros == null ? '—' : '${formaterMicros(micros)} $devise',
    micros == null
        ? '—'
        : '${formaterMicros(micros * BigInt.from(quantite))} $devise',
  ];
}).toList();

Future<bool?> _choisirAffichagePrix(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    title: const Text('Prix sur le bon PDF'),
    content: const Text('Afficher les prix d’achat et le total sur le bon ?'),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(dialogContext),
        child: const Text('ANNULER'),
      ),
      OutlinedButton(
        onPressed: () => Navigator.pop(dialogContext, false),
        child: const Text('SANS PRIX'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(dialogContext, true),
        child: const Text('AVEC PRIX'),
      ),
    ],
  ),
);

enum _ChoixPetiteQuantite { modifier, verrouiller }

Future<_ChoixPetiteQuantite?> _proposerPetiteQuantite(
  BuildContext context, {
  required int quantite,
  required bool modification,
}) => showDialog<_ChoixPetiteQuantite>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    title: const Text('Petite quantité à commander'),
    content: Text(
      'Ce bon contient $quantite unités, soit moins de 100. '
      'Vous pouvez verrouiller la simulation avec une nouvelle date de début, '
      '${modification ? 'ou modifier les quantités du bon' : 'ou augmenter l’objectif'} '
      'pour viser environ 200 unités.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(dialogContext),
        child: const Text('ANNULER'),
      ),
      OutlinedButton(
        onPressed: () =>
            Navigator.pop(dialogContext, _ChoixPetiteQuantite.modifier),
        child: Text(
          modification ? 'CONTINUER À MODIFIER' : 'AUGMENTER L’OBJECTIF',
        ),
      ),
      FilledButton(
        onPressed: () =>
            Navigator.pop(dialogContext, _ChoixPetiteQuantite.verrouiller),
        child: const Text('CHOISIR LA DATE ET VERROUILLER'),
      ),
    ],
  ),
);

Future<DateTime?> _choisirDebutSimulation(BuildContext context) {
  final maintenant = DateTime.now();
  final aujourdhui = DateTime(
    maintenant.year,
    maintenant.month,
    maintenant.day,
  );
  return showDatePicker(
    context: context,
    initialDate: aujourdhui,
    firstDate: aujourdhui,
    lastDate: aujourdhui.add(const Duration(days: 730)),
    helpText: 'Nouvelle date de début de la simulation',
  );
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
  PdfPageFormat? formatEtiquette,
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

  final police = formatEtiquette == null ? null : await chargerPolicePdf();
  final document = pw.Document(
    theme: police == null
        ? null
        : pw.ThemeData.withFont(base: police, bold: police),
  );
  if (formatEtiquette != null) {
    for (final etiquette in etiquettes) {
      document.addPage(
        pageCodeBarres(
          etiquette['produit']!,
          etiquette['code']!,
          formatEtiquette,
        ),
      );
    }
    return document.save();
  }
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
  final format = await chargerFormatEtiquettes();
  final pdf = await _genererPdfEtiquettesCommande(
    reference: reference,
    lignes: lignes,
    formatEtiquette: format,
  );
  await Printing.layoutPdf(
    name: 'etiquettes-$reference.pdf',
    format: format ?? PdfPageFormat.a4,
    forceCustomPrintPaper: format != null,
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
        erreur = texteErreur(error);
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

  Future<void> modifierBon(Map<String, dynamic> commande) async {
    final modifie = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ModifierBonCommandePage(commande: commande),
      ),
    );
    if (modifie == true && mounted) await charger();
  }

  Future<void> marquerPaye(Map<String, dynamic> commande) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Marquer ce bon payé ?'),
        content: Text(
          commande['simulation_id'] == null
              ? 'Confirmez que ce bon a été payé.'
              : 'Confirmez que ce bon a été payé. La simulation associée '
                    'sera verrouillée, mais les modifications du bon continueront '
                    'de mettre à jour le rapport.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('MARQUER PAYÉ'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    try {
      await Supa.marquerBonFournisseurPaye(commande['id'].toString());
      await charger();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Bon marqué payé.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de marquer le bon payé : ${texteErreur(error)}',
          ),
        ),
      );
    }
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
      final fournisseur = _fournisseurDuBon(fournisseurs, commande);
      final devise = _deviseBon(commande);
      final bytes = await _genererPdfCommande(
        reference: commande['reference'].toString(),
        fournisseur: fournisseur['nom'].toString(),
        contact: fournisseur['contact']?.toString() ?? '',
        datePrevue: commande['date_prevue']?.toString() ?? 'Non définie',
        articles: _lignesPdf(lignes, devise),
        total: commande['total_devise']?.toString() ?? '—',
        devise: devise,
        afficherPrix: true,
      );
      await Printing.layoutPdf(
        name: '${commande['reference']}.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de générer le PDF : ${texteErreur(error)}'),
        ),
      );
    }
  }

  Future<void> exporterExcel(Map<String, dynamic> commande) async {
    try {
      final lignes = await Supa.getLignesCommandeFournisseur(
        commande['id'].toString(),
      );
      final fournisseur = _fournisseurDuBon(fournisseurs, commande);
      final images = <XlsxEmbeddedImage>[];
      final rows = <List<Object?>>[];
      final devise = _deviseBon(commande);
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
        final prixAchat = ligne['prix_devise'] as num?;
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
        headers: [
          'Image',
          'Article',
          'Code-barres',
          'Quantité',
          'Prix d’achat ($devise)',
          'Total ($devise)',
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
          content: Text(
            'Impossible d’exporter le fichier Excel : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> repousserLivraison(Map<String, dynamic> commande) async {
    final prevue = DateTime.tryParse(commande['date_prevue']?.toString() ?? '');
    final aujourdhui = DateTime.now();
    final minimum = DateTime(aujourdhui.year, aujourdhui.month, aujourdhui.day);
    final apresPrevue = prevue == null
        ? minimum
        : DateTime(prevue.year, prevue.month, prevue.day + 1);
    final premiere = apresPrevue.isAfter(minimum) ? apresPrevue : minimum;
    final date = await showDatePicker(
      context: context,
      initialDate: premiere,
      firstDate: premiere,
      lastDate: premiere.add(const Duration(days: 365)),
      helpText: 'Nouvelle date de livraison',
    );
    if (date == null || !mounted) return;
    try {
      await Supa.repousserBonFournisseur(commande['id'].toString(), date);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            commande['simulation_id'] == null
                ? 'Livraison repoussée.'
                : 'Livraison repoussée. La période de la simulation est ajustée.',
          ),
        ),
      );
      await charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de repousser la livraison : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> annulerBon(Map<String, dynamic> commande) async {
    final avecSimulation = commande['simulation_id'] != null;
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Annuler ce bon de commande ?'),
        content: Text(
          avecSimulation
              ? 'Le bon ${commande['reference']} sera annulé et la simulation '
                    'n° ${commande['simulation_numero']} sera annulée. Vous '
                    'pourrez ensuite la supprimer ou la re-simuler.'
              : 'Le bon ${commande['reference']} sera annulé.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('RETOUR'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('ANNULER LE BON'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    try {
      await Supa.annulerBonFournisseur(commande['id'].toString());
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Bon annulé.')));
      await charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’annuler le bon : ${texteErreur(error)}'),
        ),
      );
    }
  }

  bool _livraisonDepassee(Map<String, dynamic> commande) {
    final prevue = DateTime.tryParse(commande['date_prevue']?.toString() ?? '');
    if (prevue == null) return false;
    final maintenant = DateTime.now();
    return DateTime(
      prevue.year,
      prevue.month,
      prevue.day,
    ).isBefore(DateTime(maintenant.year, maintenant.month, maintenant.day));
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
          content: Text(
            'Impossible de générer la fiche d’étiquettes : ${texteErreur(error)}',
          ),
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
                    Text(
                      'Impossible de charger les commandes : ${texteErreur(erreur)}',
                    ),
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
                      padding: EdgeInsets.only(top: 16),
                      child: CadreListeVide(
                        'Aucun bon de commande pour le moment.',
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
                              'Livraison prévue : ${commande['date_prevue'] ?? 'Non définie'}'
                              '${commande['statut'] == 'EN_ATTENTE' && _livraisonDepassee(commande) ? ' · DÉPASSÉE' : ''}\n'
                              '${widget.role == 'PROPRIETAIRE' ? 'Total : ${commande['total_devise']} ${_deviseBon(commande)}' : 'Réception du stock'}',
                            ),
                            isThreeLine: true,
                            trailing: _StatutCommande(
                              statut: commande['statut'].toString(),
                            ),
                          ),
                          if (commande['issue_de_simulation'] == true)
                            widget.role == 'PROPRIETAIRE' &&
                                    commande['simulation_id'] != null
                                ? TextButton.icon(
                                    onPressed: () => Navigator.push(
                                      context,
                                      MaterialPageRoute(
                                        builder: (_) => SimulationObjectifPage(
                                          simulationInitialeId:
                                              commande['simulation_id']
                                                  .toString(),
                                        ),
                                      ),
                                    ),
                                    icon: const Icon(Icons.link),
                                    label: Text(
                                      'Simulation n° ${commande['simulation_numero']}',
                                    ),
                                  )
                                : Text(
                                    'Simulation n° ${commande['simulation_numero']}',
                                  ),
                          if (peutCreer)
                            Text(
                              commande['payee'] == true
                                  ? 'PAYÉE'
                                  : commande['payee'] == false
                                  ? 'NON PAYÉE'
                                  : 'Statut de paiement indisponible',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: commande['payee'] == true
                                    ? Colors.green.shade700
                                    : Colors.deepOrange,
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
                                if (commande['statut'] != 'ANNULEE' &&
                                    commande['updated_at'] != null)
                                  TextButton.icon(
                                    onPressed: () => modifierBon(commande),
                                    icon: const Icon(Icons.edit_outlined),
                                    label: const Text('MODIFIER LE BON'),
                                  ),
                                if (commande['statut'] != 'ANNULEE' &&
                                    commande['payee'] == false)
                                  TextButton.icon(
                                    onPressed: () => marquerPaye(commande),
                                    icon: const Icon(Icons.paid_outlined),
                                    label: const Text('MARQUER PAYÉ'),
                                  ),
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
                                      if (commande['statut'] ==
                                          'EN_ATTENTE') ...[
                                        TextButton.icon(
                                          onPressed: () =>
                                              repousserLivraison(commande),
                                          icon: const Icon(Icons.event_repeat),
                                          label: const Text(
                                            'REPOUSSER LA LIVRAISON',
                                          ),
                                        ),
                                        TextButton.icon(
                                          onPressed: () => annulerBon(commande),
                                          style: TextButton.styleFrom(
                                            foregroundColor: Colors.red,
                                          ),
                                          icon: const Icon(Icons.cancel),
                                          label: const Text('ANNULER LE BON'),
                                        ),
                                      ],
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

class _LigneBonModifiable {
  _LigneBonModifiable({
    required this.code,
    required this.nom,
    required this.recue,
    required this.quantiteCommandee,
    required String prix,
  }) : quantite = TextEditingController(text: quantiteCommandee.toString()),
       prix = TextEditingController(text: prix);

  final String code;
  final String nom;
  final int recue;
  final int quantiteCommandee;
  final TextEditingController quantite;
  final TextEditingController prix;

  void dispose() {
    quantite.dispose();
    prix.dispose();
  }
}

class ModifierBonCommandePage extends StatefulWidget {
  const ModifierBonCommandePage({super.key, required this.commande});

  final Map<String, dynamic> commande;

  @override
  State<ModifierBonCommandePage> createState() =>
      _ModifierBonCommandePageState();
}

class _ModifierBonCommandePageState extends State<ModifierBonCommandePage> {
  final _formulaire = GlobalKey<FormState>();
  final _lignes = <_LigneBonModifiable>[];
  Map<String, Map<String, dynamic>> _fournisseurs = {};
  String? _codeAjout;
  String? _erreur;
  bool _chargement = true;
  bool _enregistrement = false;
  int _quantiteInitiale = 0;

  String get _devise => _deviseBon(widget.commande);

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
  }

  @override
  void dispose() {
    for (final ligne in _lignes) {
      ligne.dispose();
    }
    super.dispose();
  }

  Future<void> _charger() async {
    final nouvellesLignes = <_LigneBonModifiable>[];
    var adoptees = false;
    try {
      final lignes = await Supa.getLignesCommandeFournisseur(
        widget.commande['id'].toString(),
      );
      final fournisseurs = await Supa.getFournisseursArticlesSimulation();
      if (lignes.isEmpty || widget.commande['updated_at'] == null) {
        throw StateError('Le bon ou sa version est indisponible.');
      }
      for (final ligne in lignes) {
        final prix = ligne['prix_devise'];
        if (prix is! num ||
            ligne['qte_commandee'] is! num ||
            ligne['qte_recue'] is! num) {
          throw StateError('Les quantités ou prix du bon sont indisponibles.');
        }
        nouvellesLignes.add(
          _LigneBonModifiable(
            code: ligne['code'].toString(),
            nom: ligne['produit'].toString(),
            recue: (ligne['qte_recue'] as num).toInt(),
            quantiteCommandee: (ligne['qte_commandee'] as num).toInt(),
            prix: formaterMicros(decimalEnMicros(prix.toString())),
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _lignes.addAll(nouvellesLignes);
        adoptees = true;
        _quantiteInitiale = nouvellesLignes.fold(
          0,
          (total, ligne) => total + ligne.quantiteCommandee,
        );
        _fournisseurs = {for (final f in fournisseurs) f['code'].toString(): f};
        _chargement = false;
        _erreur = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _chargement = false;
        _erreur = texteErreur(error);
      });
    } finally {
      if (!adoptees) {
        for (final ligne in nouvellesLignes) {
          ligne.dispose();
        }
      }
    }
  }

  String? _validerQuantite(_LigneBonModifiable ligne, String? valeur) {
    final nombre = int.tryParse(valeur?.trim() ?? '');
    if (nombre == null ||
        nombre <= 0 ||
        nombre > 2147483647 ||
        nombre < ligne.recue ||
        (widget.commande['statut'] == 'RECUE' &&
            nombre > ligne.quantiteCommandee)) {
      return 'Quantité incompatible avec la réception.';
    }
    return null;
  }

  String? _validerPrix(String? valeur) {
    final prix = normaliserDecimal(valeur ?? '', positif: false);
    if (prix == null || (_devise == 'FCFA' && prix.contains('.'))) {
      return 'Prix $_devise invalide.';
    }
    return null;
  }

  String _prixCatalogue(Produit produit) {
    if (_devise == 'FCFA') return '${produit.prixAchat} FCFA';
    final prixUsd = produit.prixAchatUsd;
    return prixUsd == null
        ? 'Prix USD manquant'
        : '${formaterUsd(prixUsd)} USD';
  }

  void _ajouterArticle() {
    final produit = Donnees.produits
        .where((p) => p.code == _codeAjout)
        .firstOrNull;
    if (produit == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Sélectionnez un article.')));
      return;
    }
    final prixUsd = produit.prixAchatUsd;
    if (_devise == 'USD' && prixUsd == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Renseignez le prix USD de cet article avant de l’ajouter.',
          ),
        ),
      );
      return;
    }
    setState(() {
      _lignes.add(
        _LigneBonModifiable(
          code: produit.code,
          nom: produit.nom,
          recue: 0,
          quantiteCommandee: 1,
          prix: _devise == 'USD'
              ? formaterUsd(prixUsd!)
              : produit.prixAchat.toString(),
        ),
      );
      _codeAjout = null;
    });
  }

  Future<void> _enregistrer() async {
    if (_lignes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Le bon doit contenir au moins un article.'),
        ),
      );
      return;
    }
    for (final ligne in _lignes) {
      final erreur =
          _validerQuantite(ligne, ligne.quantite.text) ??
          _validerPrix(ligne.prix.text);
      if (erreur != null) {
        _formulaire.currentState!.validate();
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${ligne.nom} : $erreur')));
        return;
      }
    }
    DateTime? nouveauDebut;
    final quantiteTotale = _lignes.fold<int>(
      0,
      (total, ligne) => total + int.parse(ligne.quantite.text.trim()),
    );
    if (widget.commande['simulation_id'] != null &&
        _quantiteInitiale >= 100 &&
        quantiteTotale < 100) {
      final choix = await _proposerPetiteQuantite(
        context,
        quantite: quantiteTotale,
        modification: true,
      );
      if (!mounted || choix != _ChoixPetiteQuantite.verrouiller) return;
      nouveauDebut = await _choisirDebutSimulation(context);
      if (!mounted || nouveauDebut == null) return;
    }
    setState(() => _enregistrement = true);
    try {
      await Supa.modifierBonFournisseur(
        commandeId: widget.commande['id'].toString(),
        version: widget.commande['updated_at'].toString(),
        nouveauDebutSimulation: nouveauDebut,
        lignes: [
          for (final ligne in _lignes)
            {
              'code': ligne.code,
              'quantite': int.parse(ligne.quantite.text.trim()),
              'prix_devise': normaliserDecimal(
                ligne.prix.text,
                positif: false,
              )!,
            },
        ],
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _enregistrement = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier le bon : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final codes = _lignes.map((l) => l.code).toSet();
    final produitsParCode = {for (final p in Donnees.produits) p.code: p};
    final candidats = Donnees.produits.where(
      (p) =>
          !codes.contains(p.code) &&
          _fournisseurs[p.code]?['fournisseur_id']?.toString() ==
              widget.commande['fournisseur_id']?.toString(),
    );
    return Scaffold(
      appBar: AppBar(title: Text('Modifier ${widget.commande['reference']}')),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(child: Text('Impossible de charger le bon : $_erreur'))
          : Form(
              key: _formulaire,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (widget.commande['payee'] == true)
                    const Text('Ce bon restera payé après modification.'),
                  if (widget.commande['simulation_id'] != null)
                    const Text(
                      'Le rapport et l’objectif seront recalculés à partir '
                      'des quantités commandées et du stock enregistré.',
                    ),
                  for (final ligne in _lignes)
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                ArticleImage(
                                  chemin: produitsParCode[ligne.code]?.imageUrl,
                                  code: ligne.code,
                                  taille: 48,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text('${ligne.nom} · ${ligne.code}'),
                                ),
                              ],
                            ),
                            Text('Déjà reçu : ${ligne.recue}'),
                            TextFormField(
                              controller: ligne.quantite,
                              enabled: !_enregistrement,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Quantité commandée',
                              ),
                              validator: (value) =>
                                  _validerQuantite(ligne, value),
                            ),
                            TextFormField(
                              controller: ligne.prix,
                              enabled: !_enregistrement,
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              decoration: InputDecoration(
                                labelText: 'Prix d’achat',
                                suffixText: _devise,
                              ),
                              validator: _validerPrix,
                            ),
                            TextButton.icon(
                              onPressed: ligne.recue > 0 || _enregistrement
                                  ? null
                                  : () {
                                      setState(() => _lignes.remove(ligne));
                                      ligne.dispose();
                                    },
                              icon: const Icon(Icons.delete_outline),
                              label: const Text('RETIRER'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (widget.commande['statut'] != 'RECUE') ...[
                    DropdownButtonFormField<String>(
                      key: ValueKey(_codeAjout),
                      initialValue: _codeAjout,
                      isExpanded: true,
                      isDense: false,
                      decoration: const InputDecoration(
                        labelText: 'Ajouter un article du fournisseur',
                      ),
                      items: [
                        for (final produit in candidats)
                          DropdownMenuItem(
                            value: produit.code,
                            child: Row(
                              children: [
                                IgnorePointer(
                                  child: ArticleImage(
                                    chemin: produit.imageUrl,
                                    taille: 48,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${produit.nom} · ${produit.code}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Text(
                                        _prixCatalogue(produit),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      onChanged: _enregistrement
                          ? null
                          : (value) => setState(() => _codeAjout = value),
                    ),
                    TextButton.icon(
                      onPressed: _enregistrement ? null : _ajouterArticle,
                      icon: const Icon(Icons.add),
                      label: const Text('AJOUTER AU BON'),
                    ),
                  ],
                  FilledButton(
                    onPressed: _enregistrement ? null : _enregistrer,
                    child: const Text('ENREGISTRER LES MODIFICATIONS'),
                  ),
                ],
              ),
            ),
    );
  }
}

class NouveauBonCommandePage extends StatefulWidget {
  const NouveauBonCommandePage({
    super.key,
    this.initialQuantites = const {},
    this.ouvrirScanner,
    this.simulationId,
  });

  final Map<String, int> initialQuantites;
  final Future<String?> Function(BuildContext context)? ouvrirScanner;
  final String? simulationId;

  @override
  State<NouveauBonCommandePage> createState() => _NouveauBonCommandePageState();
}

class _NouveauBonCommandePageState extends State<NouveauBonCommandePage> {
  final formulaire = GlobalKey<FormState>();
  final quantiteController = TextEditingController(text: '1');
  final Map<String, _LigneCommande> lignes = {};
  List<Map<String, dynamic>> fournisseurs = [];
  String? fournisseurId;
  String? codeSelectionne;
  String? taux;
  DateTime datePrevue = DateTime.now().add(const Duration(days: 7));
  bool chargement = true;
  bool enregistrement = false;
  bool operationPhoto = false;
  String? progressionPhoto;
  final _reconnaissance = ReconnaissancePhoto();
  String? erreur;

  String get devise => switch (fournisseurSelectionne?['localisation']) {
    'CAMEROUN' => 'FCFA',
    _ => 'USD',
  };

  BigInt? prixUnitaire(Produit produit) {
    final prixUsd = produit.prixAchatUsd;
    if (prixUsd == null) return null;
    final micros = decimalEnMicros(formaterUsd(prixUsd));
    if (devise == 'USD') return micros;
    if (taux == null) return null;
    return convertirUsdEnFcfa(micros, decimalEnMicros(taux!));
  }

  String afficherMontant(BigInt montant) =>
      devise == 'USD' ? formaterMicros(montant) : montant.toString();

  BigInt? get total {
    var somme = BigInt.zero;
    for (final ligne in lignes.values) {
      final prix = prixUnitaire(ligne.produit);
      if (prix == null) return null;
      somme += prix * BigInt.from(ligne.quantite);
    }
    return somme;
  }

  @override
  void initState() {
    super.initState();
    unawaited(chargerFournisseurs());
  }

  @override
  void dispose() {
    quantiteController.dispose();
    super.dispose();
  }

  Future<void> chargerFournisseurs() async {
    try {
      final resultat = await Supa.getFournisseursDetails();
      final tauxActuel = await Supa.getTauxChangeUsd();
      if (!mounted) return;
      setState(() {
        fournisseurs = resultat;
        taux = tauxActuel;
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
          );
        }
        chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        erreur = texteErreur(error);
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
    if (produit == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Sélectionnez un article.')));
      return;
    }
    _ajouterProduit(produit);
  }

  void _ajouterProduit(Produit produit) {
    final quantite = int.tryParse(quantiteController.text.trim());
    if (quantite == null || quantite <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sélectionne un article et une quantité valide.'),
        ),
      );
      return;
    }
    if (prixUnitaire(produit) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Renseignez la localisation, le taux si nécessaire et le prix USD de l’article.',
          ),
        ),
      );
      return;
    }
    setState(() {
      final ligne = lignes[produit.code];
      if (ligne == null) {
        lignes[produit.code] = _LigneCommande(
          produit: produit,
          quantite: quantite,
        );
      } else {
        ligne.quantite += quantite;
      }
      quantiteController.text = '1';
    });
  }

  Future<void> _scannerArticle() async {
    final code =
        await (widget.ouvrirScanner?.call(context) ??
            Navigator.push<String>(
              context,
              MaterialPageRoute(builder: (_) => const ScannerPage()),
            ));
    if (code == null || !mounted) return;
    final articles = Donnees.produits.where((item) => item.code == code.trim());
    if (articles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Article introuvable pour le code $code.')),
      );
      return;
    }
    _ajouterProduit(articles.first);
  }

  Future<void> _ajouterDepuisPhoto() async {
    if (operationPhoto) return;
    setState(() {
      operationPhoto = true;
      progressionPhoto = null;
    });
    try {
      final fichier = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        requestFullMetadata: false,
      );
      if (fichier == null || !mounted) return;
      final contenu = await fichier.readAsBytes();
      ResultatReconnaissancePhoto? resultat;
      String? erreurReconnaissance;
      if (const bool.fromEnvironment('RECONNAISSANCE_PHOTO')) {
        try {
          resultat = await _reconnaissance.rechercher(
            contenu,
            Donnees.produits,
            progression: (termine, total) {
              if (mounted) {
                setState(
                  () => progressionPhoto = 'Analyse : $termine / $total',
                );
              }
            },
          );
        } on Exception catch (error) {
          erreurReconnaissance =
              'Reconnaissance indisponible : ${texteErreur(error)}';
          debugPrint(erreurReconnaissance);
        }
      }
      if (!mounted) return;
      final choix = await showModalBottomSheet<Object>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => SafeArea(
          child: SizedBox(
            height: MediaQuery.sizeOf(sheetContext).height * 0.8,
            child: Column(
              children: [
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'Vérifiez les propositions ou choisissez un article. '
                    'Créez un article seulement s’il est absent du catalogue.',
                  ),
                ),
                if (erreurReconnaissance != null) Text(erreurReconnaissance),
                if (resultat != null && resultat.imagesIndisponibles > 0)
                  Text(
                    '${resultat.imagesIndisponibles} photo(s) indisponible(s).',
                  ),
                Image.memory(contenu, height: 90, fit: BoxFit.contain),
                TextButton.icon(
                  onPressed: () => Navigator.pop(sheetContext, 'creer'),
                  icon: const Icon(Icons.add),
                  label: const Text('CRÉER UN NOUVEL ARTICLE'),
                ),
                Expanded(
                  child: ListView(
                    children: [
                      if (resultat != null && resultat.propositions.isNotEmpty)
                        const ListTile(title: Text('Propositions à vérifier')),
                      if (resultat != null)
                        for (final proposition in resultat.propositions)
                          ListTile(
                            leading: ArticleImage(
                              chemin: proposition.produit.imageUrl,
                              code: proposition.produit.code,
                            ),
                            title: Text(proposition.produit.nom),
                            subtitle: Text('Code ${proposition.produit.code}'),
                            onTap: () => Navigator.pop(
                              sheetContext,
                              proposition.produit,
                            ),
                          ),
                      const ListTile(title: Text('Tous les articles')),
                      if (Donnees.produits.isEmpty)
                        const CadreListeVide('Aucun article disponible.'),
                      for (final produit in Donnees.produits)
                        ListTile(
                          leading: ArticleImage(
                            chemin: produit.imageUrl,
                            code: produit.code,
                          ),
                          title: Text(produit.nom),
                          subtitle: Text('Code ${produit.code}'),
                          onTap: () => Navigator.pop(sheetContext, produit),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      if (!mounted || choix == null) return;
      if (choix is Produit) {
        _ajouterProduit(choix);
      } else if (choix == 'creer') {
        await _creerArticleDepuisPhoto(contenu);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de traiter la photo : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          operationPhoto = false;
          progressionPhoto = null;
        });
      }
    }
  }

  Future<void> _creerArticleDepuisPhoto(Uint8List photo) async {
    if (fournisseurId == null) {
      throw StateError('Choisissez d’abord le fournisseur.');
    }
    final quantite = int.tryParse(quantiteController.text.trim());
    if (quantite == null || quantite <= 0) {
      throw StateError('Entrez une quantité valide avant de créer l’article.');
    }
    if (taux == null) {
      await modifierTaux();
      if (!mounted || taux == null) return;
    }
    final nom = TextEditingController();
    final prixAchat = TextEditingController();
    final prixVente = TextEditingController();
    final form = GlobalKey<FormState>();
    final localisation = fournisseurSelectionne!['localisation'].toString();
    final route = DialogRoute<({String nom, String montant, int vente})>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Créer l’article'),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.memory(photo, height: 90),
                Text('Stock initial : 0 · 1 USD = $taux FCFA'),
                TextFormField(
                  controller: nom,
                  decoration: const InputDecoration(
                    labelText: 'Nom de l’article',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Le nom est obligatoire.'
                      : null,
                ),
                TextFormField(
                  controller: prixAchat,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Prix d’achat $devise',
                  ),
                  validator: (value) =>
                      validerPrixFournisseur(value, localisation),
                ),
                TextFormField(
                  controller: prixVente,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Prix de vente FCFA',
                  ),
                  validator: (value) {
                    final montant = int.tryParse(value?.trim() ?? '');
                    return montant == null ||
                            montant < 0 ||
                            montant > 2147483647
                        ? 'Prix de vente invalide.'
                        : null;
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              Navigator.pop(dialogContext, (
                nom: nom.text.trim(),
                montant: normaliserDecimal(prixAchat.text, positif: false)!,
                vente: int.parse(prixVente.text.trim()),
              ));
            },
            child: const Text('CRÉER ET AJOUTER'),
          ),
        ],
      ),
    );
    final valeurs = await Navigator.of(
      context,
      rootNavigator: true,
    ).push(route);
    await route.completed;
    nom.dispose();
    prixAchat.dispose();
    prixVente.dispose();
    if (valeurs == null || !mounted) return;
    final fournisseur = fournisseurId!;
    final tauxUtilise = taux!;
    final image = await compute(preparerPhotoCatalogue, photo);
    final random = math.Random.secure();
    final identifiant = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((octet) => octet.toRadixString(16).padLeft(2, '0')).join();
    final chemin = 'articles/galerie/$identifiant.jpg';
    await Supa.televerserImage(
      chemin: chemin,
      contenu: image,
      typeContenu: 'image/jpeg',
    );
    Produit article;
    try {
      article = await Supa.creerArticlePhotoBon(
        fournisseurId: fournisseur,
        nom: valeurs.nom,
        montant: valeurs.montant,
        prixVente: valeurs.vente,
        taux: tauxUtilise,
        localisation: localisation,
        photo: chemin,
      );
    } catch (error) {
      throw StateError(
        'Création non confirmée : ${texteErreur(error)}. Actualisez le catalogue avant de réessayer.',
      );
    }
    if (!mounted) return;
    setState(() {
      Donnees.produits.add(article);
      lignes[article.code] = _LigneCommande(
        produit: article,
        quantite: quantite,
      );
      codeSelectionne = article.code;
      quantiteController.text = '1';
    });
  }

  Future<void> modifierTaux() async {
    final controller = TextEditingController(text: taux ?? '');
    final form = GlobalKey<FormState>();
    final route = DialogRoute<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Taux global USD / FCFA'),
        content: Form(
          key: form,
          child: TextFormField(
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: '1 USD en FCFA'),
            validator: (value) {
              final nombre = normaliserDecimal(value ?? '', positif: true);
              return nombre == null || double.parse(nombre) > 1000000000
                  ? 'Entrez un taux positif (6 décimales maximum).'
                  : null;
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () {
              if (!form.currentState!.validate()) return;
              Navigator.pop(
                dialogContext,
                normaliserDecimal(controller.text, positif: true),
              );
            },
            child: const Text('ENREGISTRER'),
          ),
        ],
      ),
    );
    final valeur = await Navigator.of(context, rootNavigator: true).push(route);
    await route.completed;
    controller.dispose();
    if (valeur == null || !mounted) return;
    try {
      await Supa.definirTauxChangeUsd(valeur);
      if (mounted) setState(() => taux = valeur);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer le taux : ${texteErreur(error)}',
          ),
        ),
      );
    }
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
    if (total == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Renseignez le taux si nécessaire et le prix USD de chaque article.',
          ),
        ),
      );
      return;
    }
    DateTime? nouveauDebut;
    final quantiteTotale = lignes.values.fold<int>(
      0,
      (total, ligne) => total + ligne.quantite,
    );
    if (widget.simulationId != null && quantiteTotale < 100) {
      final choix = await _proposerPetiteQuantite(
        context,
        quantite: quantiteTotale,
        modification: false,
      );
      if (!mounted || choix == null) return;
      if (choix == _ChoixPetiteQuantite.modifier) {
        Navigator.pop(context, false);
        return;
      }
      nouveauDebut = await _choisirDebutSimulation(context);
      if (nouveauDebut == null || !mounted) return;
    }
    final fournisseur = fournisseurSelectionne!;
    final dateCommande = datePrevue.toIso8601String().substring(0, 10);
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
                'prix_usd': formaterUsd(ligne.produit.prixAchatUsd!),
              },
            )
            .toList(),
        tauxAttendu: devise == 'FCFA' ? taux : null,
        simulationId: widget.simulationId,
        nouveauDebutSimulation: nouveauDebut,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer le bon : ${texteErreur(error)}',
          ),
        ),
      );
      setState(() => enregistrement = false);
      return;
    }
    if (!mounted) return;
    setState(() => enregistrement = false);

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
    if (!mounted) return;
    try {
      if (action == 'pdf' || action == 'partager') {
        final afficherPrix = await _choisirAffichagePrix(context);
        if (!mounted) return;
        if (afficherPrix == null) {
          Navigator.pop(context, true);
          return;
        }
        final lignesCommande = await Supa.getLignesCommandeFournisseur(
          commande['id'].toString(),
        );
        final pdf = await _genererPdfCommande(
          reference: reference,
          fournisseur: fournisseur['nom'].toString(),
          contact: fournisseur['contact']?.toString() ?? '',
          datePrevue: dateCommande,
          articles: _lignesPdf(lignesCommande, _deviseBon(commande)),
          total: commande['total_devise'].toString(),
          devise: _deviseBon(commande),
          afficherPrix: afficherPrix,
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
              'Le bon est enregistré, mais l’export a échoué : ${texteErreur(error)}',
            ),
          ),
        );
      }
    }
    if (mounted) Navigator.pop(context, true);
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
              child: Text(
                'Impossible de charger les fournisseurs : ${texteErreur(erreur)}',
              ),
            )
          : fournisseurs.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topCenter,
                child: CadreListeVide(
                  'Aucun fournisseur actif. Ajoute un fournisseur avant de créer un bon.',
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
                            onChanged: enregistrement || operationPhoto
                                ? null
                                : (value) =>
                                      setState(() => fournisseurId = value),
                          ),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text('Devise du bon : $devise'),
                            subtitle: Text(
                              devise == 'USD'
                                  ? 'Dollar américain par défaut'
                                  : taux == null
                                  ? 'Taux global à renseigner'
                                  : '1 USD = $taux FCFA',
                            ),
                            trailing: TextButton(
                              onPressed: operationPhoto || enregistrement
                                  ? null
                                  : modifierTaux,
                              child: const Text('TAUX'),
                            ),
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
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Article',
                              ),
                              items: produits
                                  .map(
                                    (produit) => DropdownMenuItem(
                                      value: produit.code,
                                      child: Row(
                                        children: [
                                          IgnorePointer(
                                            child: ArticleImage(
                                              chemin: produit.imageUrl,
                                              taille: 24,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              '${produit.nom} · ${produit.code}',
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: operationPhoto || enregistrement
                                  ? null
                                  : (code) {
                                      setState(() {
                                        codeSelectionne = code;
                                      });
                                    },
                            ),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: quantiteController,
                                  enabled: !operationPhoto && !enregistrement,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Quantité',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  produitSelectionne() == null ||
                                          prixUnitaire(produitSelectionne()!) ==
                                              null
                                      ? 'Prix indisponible'
                                      : 'Prix unitaire : ${afficherMontant(prixUnitaire(produitSelectionne()!)!)} $devise',
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (progressionPhoto != null) Text(progressionPhoto!),
                          Wrap(
                            spacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: operationPhoto || enregistrement
                                    ? null
                                    : _scannerArticle,
                                icon: const Icon(Icons.qr_code_scanner),
                                label: const Text('SCANNER'),
                              ),
                              OutlinedButton.icon(
                                onPressed: operationPhoto || enregistrement
                                    ? null
                                    : _ajouterDepuisPhoto,
                                icon: const Icon(
                                  Icons.add_photo_alternate_outlined,
                                ),
                                label: const Text('AJOUTER PAR PHOTO'),
                              ),
                            ],
                          ),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed:
                                  produits.isEmpty ||
                                      operationPhoto ||
                                      enregistrement
                                  ? null
                                  : ajouterLigne,
                              icon: const Icon(Icons.add),
                              label: const Text('AJOUTER À LA COMMANDE'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (lignes.isEmpty)
                    const CadreListeVide('Aucun article dans ce bon.')
                  else
                    for (final ligne in lignes.values)
                      Card(
                        child: ListTile(
                          leading: ArticleImage(
                            chemin: ligne.produit.imageUrl,
                            code: ligne.produit.code,
                          ),
                          title: Text(ligne.produit.nom),
                          subtitle: Text(
                            'Code ${ligne.produit.code} · ${ligne.quantite} × '
                            '${prixUnitaire(ligne.produit) == null ? 'Prix indisponible' : '${afficherMontant(prixUnitaire(ligne.produit)!)} $devise'}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                prixUnitaire(ligne.produit) == null
                                    ? '—'
                                    : '${afficherMontant(prixUnitaire(ligne.produit)! * BigInt.from(ligne.quantite))} $devise',
                              ),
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
                        'TOTAL : ${total == null ? '—' : afficherMontant(total!)} $devise',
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
                    onPressed: enregistrement || operationPhoto
                        ? null
                        : enregistrer,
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
        erreur = texteErreur(error);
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Réception impossible : ${texteErreur(error)}')),
      );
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
        SnackBar(
          content: Text(
            'Impossible de terminer la réception : ${texteErreur(error)}',
          ),
        ),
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
          ? Center(
              child: Text(
                'Impossible de charger les lignes : ${texteErreur(erreur)}',
              ),
            )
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
                      leading: ArticleImage(
                        chemin: Donnees.produits
                            .where((produit) => produit.code == ligne['code'])
                            .firstOrNull
                            ?.imageUrl,
                        code: ligne['code']?.toString(),
                      ),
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
  _LigneCommande({required this.produit, required this.quantite});

  final Produit produit;
  int quantite;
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
