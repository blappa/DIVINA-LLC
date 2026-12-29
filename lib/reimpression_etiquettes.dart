import 'dart:typed_data';
import 'messages_erreur.dart';

import 'package:barcode/barcode.dart' as code_barres;
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'app.dart';
import 'article_image.dart';
import 'details_article.dart';
import 'cadre_liste_vide.dart';
import 'etiquettes_pdf.dart';
import 'notifications_employes.dart';
import 'police_pdf.dart';
import 'recherche_article.dart';
import 'supabase_service.dart';

Future<void> enregistrerFormatEtiquettes(
  PdfPageFormat? format, {
  String? groupeId,
}) => Supa.enregistrerFormatEtiquettes(
  largeurMm: format == null ? null : format.width / PdfPageFormat.mm,
  hauteurMm: format == null ? null : format.height / PdfPageFormat.mm,
  groupeId: groupeId,
);

// Page simple pour configuration des dimensions d'étiquettes
class DimensionsEtiquettesPageSimple extends StatefulWidget {
  const DimensionsEtiquettesPageSimple();

  @override
  State<DimensionsEtiquettesPageSimple> createState() =>
      _DimensionsEtiquettesPageSimpleState();
}

class _DimensionsEtiquettesPageSimpleState
    extends State<DimensionsEtiquettesPageSimple> {
  late Future<PdfPageFormat?> _format;

  @override
  void initState() {
    super.initState();
    _format = chargerFormatEtiquettes();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Dimensions des étiquettes')),
    body: FutureBuilder<PdfPageFormat?>(
      future: _format,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Impossible de charger le format : ${texteErreur(snapshot.error!)}',
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _format = chargerFormatEtiquettes();
                  }),
                  child: const Text('RÉESSAYER'),
                ),
              ],
            ),
          );
        }
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: FormulaireFormatEtiquettes(
            formatEnregistre: snapshot.data,
            onEnregistrerFormat: enregistrerFormatEtiquettes,
          ),
        );
      },
    ),
  );
}

pw.Document creerFichierCodesBarres(
  List<Produit> produits,
  pw.Font police, {
  PdfPageFormat? formatEtiquette,
  Map<String, pw.MemoryImage> photos = const {},
  bool afficherPrix = true,
  bool afficherNom = true,
}) {
  if (produits.isEmpty) {
    throw ArgumentError('Sélectionnez au moins un article.');
  }
  final barcode = pw.Barcode.code128();
  for (final produit in produits) {
    try {
      barcode.verify(produit.code);
    } catch (error) {
      throw FormatException(
        'Code-barres invalide pour ${produit.nom} : ${texteErreur(error)}',
      );
    }
  }
  final document = pw.Document(
    theme: pw.ThemeData.withFont(base: police, bold: police),
  );
  if (formatEtiquette != null) {
    if (!formatEtiquette.width.isFinite ||
        !formatEtiquette.height.isFinite ||
        formatEtiquette.width <= 2 * PdfPageFormat.mm ||
        formatEtiquette.height <= 2 * PdfPageFormat.mm) {
      throw ArgumentError('Chaque dimension doit être supérieure à 2 mm.');
    }
    for (final produit in produits) {
      document.addPage(
        pw.Page(
          pageFormat: formatEtiquette,
          margin: const pw.EdgeInsets.all(1 * PdfPageFormat.mm),
          build: (_) => pw.Center(
            child: pw.FittedBox(
              child: _contenuCodeBarres(
                produit,
                barcode,
                photos[produit.code],
                afficherPrix: afficherPrix,
                afficherNom: afficherNom,
              ),
            ),
          ),
        ),
      );
    }
    return document;
  }
  const parPage = 21;
  for (var debut = 0; debut < produits.length; debut += parPage) {
    final articles = produits.skip(debut).take(parPage).toList();
    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(10 * PdfPageFormat.mm),
        build: (_) => pw.Wrap(
          spacing: 4 * PdfPageFormat.mm,
          runSpacing: 3 * PdfPageFormat.mm,
          children: [
            for (final produit in articles)
              _contenuCodeBarres(
                produit,
                barcode,
                photos[produit.code],
                afficherPrix: afficherPrix,
                afficherNom: afficherNom,
              ),
          ],
        ),
      ),
    );
  }
  return document;
}

pw.Widget _contenuCodeBarres(
  Produit produit,
  pw.Barcode barcode,
  pw.ImageProvider? photo, {
  required bool afficherPrix,
  required bool afficherNom,
}) => pw.Container(
  width: 60 * PdfPageFormat.mm,
  height: 36 * PdfPageFormat.mm,
  padding: const pw.EdgeInsets.all(1 * PdfPageFormat.mm),
  decoration: pw.BoxDecoration(
    border: pw.Border.all(color: PdfColors.grey400, width: 0.4),
  ),
  child: pw.Column(
    mainAxisAlignment: pw.MainAxisAlignment.center,
    children: [
      pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.center,
        children: [
          if (photo != null)
            pw.Padding(
              padding: const pw.EdgeInsets.only(right: 1.5 * PdfPageFormat.mm),
              child: pw.SizedBox(
                width: 6 * PdfPageFormat.mm,
                height: 6 * PdfPageFormat.mm,
                child: pw.Image(photo, fit: pw.BoxFit.contain),
              ),
            ),
          pw.Text(
            'DIVINA LLC',
            style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
          ),
        ],
      ),
      if (afficherNom)
        pw.Text(
          produit.nom,
          maxLines: 2,
          textAlign: pw.TextAlign.center,
          style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold),
        ),
      pw.SizedBox(height: 1 * PdfPageFormat.mm),
      pw.BarcodeWidget(
        barcode: barcode,
        data: produit.code,
        width: 54 * PdfPageFormat.mm,
        height: 14 * PdfPageFormat.mm,
        drawText: false,
      ),
      pw.Text(produit.code, style: const pw.TextStyle(fontSize: 8)),
      if (afficherPrix)
        pw.Text(
          '${produit.prixVente.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ')} FCFA',
          style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
        ),
    ],
  ),
);

class ReimpressionEtiquettesPage extends StatefulWidget {
  const ReimpressionEtiquettesPage({
    super.key,
    required this.role,
    this.demandeInitialeId,
  });

  final String role;
  final String? demandeInitialeId;

  @override
  State<ReimpressionEtiquettesPage> createState() =>
      _ReimpressionEtiquettesPageState();
}

class _ReimpressionEtiquettesPageState
    extends State<ReimpressionEtiquettesPage> {
  List<Map<String, dynamic>> demandes = [];
  List<Employe> gestionnaires = [];
  bool chargement = true;
  String? erreur;
  String? impressionEnCours;
  String? suppressionEnCours;
  String? _demandeSelectionneeId;

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      chargement = true;
      erreur = null;
    });
    try {
      var liste = await Supa.getDemandesReimpressionEtiquette();
      if (widget.demandeInitialeId != null) {
        liste = liste
            .where(
              (d) =>
                  d['id'].toString() == widget.demandeInitialeId ||
                  d['lot_id']?.toString() == widget.demandeInitialeId,
            )
            .toList();
        if (liste.isEmpty) {
          throw StateError('Demande d’impression introuvable ou inaccessible.');
        }
      }
      final employes = _proprietaire ? await Supa.getEmployes() : <Employe>[];
      if (!mounted) return;
      setState(() {
        demandes = liste;
        gestionnaires = employes
            .where(
              (e) =>
                  e.actif && (e.role == 'GESTIONNAIRE' || e.role == 'VENDEUR'),
            )
            .toList();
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

  Future<String?> _choisirDestinataire({String? conserver}) async {
    if (gestionnaires.isEmpty && conserver == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Aucun gestionnaire ou vendeur actif à affecter.'),
        ),
      );
      return null;
    }
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text(conserver == null ? 'Affecter à' : 'Valider et affecter à'),
        children: [
          if (conserver != null)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, ''),
              child: Text('$conserver (demandeur)'),
            ),
          for (final employe in gestionnaires)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, employe.id),
              child: Text('${employe.prenom} ${employe.nom} · ${employe.role}'),
            ),
        ],
      ),
    );
  }

  Future<void> _demander(Produit produit) async {
    String? destinataire;
    if (_proprietaire) {
      destinataire = await _choisirDestinataire();
      if (destinataire == null) return;
    }
    try {
      final demande = await Supa.demanderReimpressionEtiquette(
        code: produit.code,
        destinataireId: destinataire,
      );
      if (!mounted) return;
      if (!_proprietaire) {
        setState(() => _demandeSelectionneeId = demande['id']?.toString());
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _proprietaire
                ? 'Demande de réimpression ${demande['id']} affectée.'
                : 'Demande envoyée au propriétaire pour validation.',
          ),
        ),
      );
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de demander l’impression : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<bool> _demanderLot(List<Produit> produits) async {
    if (produits.isEmpty) return false;
    String? destinataire;
    if (_proprietaire) {
      destinataire = await _choisirDestinataire();
      if (destinataire == null) return false;
    }
    try {
      final lot = await Supa.demanderLotReimpressionEtiquette(
        codes: produits.map((produit) => produit.code).toList(),
        destinataireId: destinataire,
      );
      final lotId = lot['lot_id']?.toString();
      if (!_proprietaire && lotId != null && mounted) {
        setState(() => _demandeSelectionneeId = lotId);
      }
      if (!mounted) return true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _proprietaire
                ? 'Lot de ${produits.length} étiquette(s) affecté.'
                : 'Lot de ${produits.length} demande(s) envoyé au propriétaire.',
          ),
        ),
      );
      await _charger();
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible d’envoyer le lot : ${texteErreur(error)}',
            ),
          ),
        );
      }
      return false;
    }
  }

  Future<void> _valider(Map<String, dynamic> demande) async {
    final choix = await _choisirDestinataire(
      conserver: demande['demandeur_nom']?.toString().trim().isNotEmpty == true
          ? demande['demandeur_nom'].toString()
          : 'Demandeur',
    );
    if (choix == null || !mounted) return;
    try {
      await Supa.validerDemandeReimpression(
        demande['id'].toString(),
        destinataireId: choix.isEmpty ? null : choix,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Demande validée.')));
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de valider : ${texteErreur(error)}'),
        ),
      );
    }
  }

  Future<Uint8List> _genererEtiquette(
    String nom,
    String code,
    PdfPageFormat? format,
  ) async {
    final police = format == null ? null : await chargerPolicePdf();
    final document = pw.Document(
      theme: police == null
          ? null
          : pw.ThemeData.withFont(base: police, bold: police),
    );
    document.addPage(pageCodeBarres(nom, code, format));
    return document.save();
  }

  Future<void> _imprimer({
    required String code,
    required String nom,
    required String demandeId,
  }) async {
    setState(() => impressionEnCours = demandeId);
    try {
      final demandesActuelles = await Supa.getDemandesReimpressionEtiquette();
      if (!demandesActuelles.any(
        (demande) =>
            demande['id'].toString() == demandeId &&
            demande['statut'] == 'A_IMPRIMER',
      )) {
        throw StateError(
          'Cette demande n’est plus en attente. Actualisez la liste.',
        );
      }
      final format = await chargerFormatEtiquettes();
      final pdf = await _genererEtiquette(nom, code, format);
      final imprime = await Printing.layoutPdf(
        name: 'etiquette-$code.pdf',
        format: format ?? PdfPageFormat.a4,
        forceCustomPrintPaper: format != null,
        onLayout: (_) async => pdf,
      );
      if (!imprime) return;
      await Supa.terminerDemandeReimpression(demandeId);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Étiquette réimprimée.')));
      await _charger();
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
      if (mounted) setState(() => impressionEnCours = null);
    }
  }

  Future<void> _supprimerDemande(Map<String, dynamic> demande) async {
    final enAttente = demande['statut'] != 'TERMINEE';
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(
          enAttente ? 'Annuler la demande ?' : 'Supprimer la demande ?',
        ),
        content: Text(
          enAttente
              ? 'La demande de ${demande['produit']} sera annulée. Une impression déjà en cours ne peut pas être arrêtée.'
              : 'La demande imprimée de ${demande['produit']} sera supprimée.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('RETOUR'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(enAttente ? 'ANNULER LA DEMANDE' : 'SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirmer != true || !mounted) return;
    setState(() => suppressionEnCours = demande['id'].toString());
    try {
      await Supa.supprimerDemandeReimpression(
        demande['id'].toString(),
        demande['statut'].toString(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(enAttente ? 'Demande annulée.' : 'Demande supprimée.'),
        ),
      );
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible ${enAttente ? 'd’annuler' : 'de supprimer'} la demande : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => suppressionEnCours = null);
    }
  }

  Future<void> _imprimerDemande(Map<String, dynamic> demande) => _imprimer(
    code: demande['code'].toString(),
    nom: demande['produit'].toString(),
    demandeId: demande['id'].toString(),
  );

  Future<void> _imprimerLot(List<Map<String, dynamic>> lot) async {
    final enAttente = lot
        .where((demande) => demande['statut'] == 'A_IMPRIMER')
        .toList();
    if (enAttente.isEmpty) return;
    final lotId = enAttente.first['lot_id']?.toString();
    if (lotId == null || lotId.isEmpty) {
      await _imprimerDemande(enAttente.first);
      return;
    }
    setState(() => impressionEnCours = lotId);
    try {
      final actuelles = await Supa.getDemandesReimpressionEtiquette();
      final codes = enAttente
          .map((demande) => demande['id'].toString())
          .toSet();
      final valides = actuelles
          .where(
            (demande) =>
                codes.contains(demande['id'].toString()) &&
                demande['statut'] == 'A_IMPRIMER',
          )
          .toList();
      if (valides.length != codes.length) {
        throw StateError(
          'Certaines demandes du lot ont déjà été traitées. Actualisez la liste.',
        );
      }
      final format = await chargerFormatEtiquettes();
      final police = format == null ? null : await chargerPolicePdf();
      final pdf = pw.Document(
        theme: police == null
            ? null
            : pw.ThemeData.withFont(base: police, bold: police),
      );
      for (final demande in valides) {
        pdf.addPage(
          pageCodeBarres(
            demande['produit'].toString(),
            demande['code'].toString(),
            format,
          ),
        );
      }
      final bytes = await pdf.save();
      final imprime = await Printing.layoutPdf(
        name: 'lot-etiquettes-${lotId.substring(0, 8)}.pdf',
        format: format ?? PdfPageFormat.a4,
        forceCustomPrintPaper: format != null,
        onLayout: (_) async => bytes,
      );
      if (!imprime) return;
      await Supa.terminerLotReimpression(lotId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${valides.length} étiquette(s) imprimée(s).')),
      );
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’imprimer le lot : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => impressionEnCours = null);
    }
  }

  Widget _listeDemandes(List<Map<String, dynamic>> liste, String titre) {
    final lots = <String, List<Map<String, dynamic>>>{};
    if (!_proprietaire) {
      for (final demande in liste.where(
        (demande) => demande['statut'] == 'A_IMPRIMER',
      )) {
        final cle = demande['lot_id']?.toString() ?? demande['id'].toString();
        lots.putIfAbsent(cle, () => []).add(demande);
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            titre,
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
        ),
        if (lots.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final lot in lots.values)
                  OutlinedButton.icon(
                    key: ValueKey(
                      'print-lot-${lot.first['lot_id'] ?? lot.first['id']}',
                    ),
                    onPressed: impressionEnCours == null
                        ? () => _imprimerLot(lot)
                        : null,
                    icon: const Icon(Icons.print_outlined),
                    label: Text(
                      lot.length == 1
                          ? 'Imprimer l’étiquette'
                          : 'Imprimer le lot (${lot.length})',
                    ),
                  ),
              ],
            ),
          ),
        SizedBox(
          height: liste.length > 10 ? 620 : null,
          child: Scrollbar(
            thumbVisibility: liste.length > 10,
            child: ListView.builder(
              shrinkWrap: liste.length <= 10,
              physics: liste.length > 10
                  ? const ClampingScrollPhysics()
                  : const NeverScrollableScrollPhysics(),
              itemCount: liste.length,
              itemBuilder: (context, index) {
                final demande = liste[index];
                final id = demande['id'].toString();
                final statut = demande['statut'];
                final aValider = statut == 'A_VALIDER';
                final enAttente = statut != 'TERMINEE';
                final personne = _proprietaire
                    ? (aValider
                          ? demande['demandeur_nom']
                          : demande['destinataire_nom'])
                    : null;
                final produit = produitCatalogueParCode(
                  demande['code']?.toString(),
                );
                final iconeSuppression = IconButton(
                  tooltip: enAttente
                      ? 'Annuler la demande'
                      : 'Supprimer la demande',
                  onPressed: suppressionEnCours == null
                      ? () => _supprimerDemande(demande)
                      : null,
                  icon: suppressionEnCours == id
                      ? const CircularProgressIndicator()
                      : const Icon(Icons.delete_outline),
                );
                return Card(
                  child: ListTile(
                    leading: ArticleImage(
                      chemin: demande['image_url']?.toString(),
                      code: demande['code']?.toString(),
                      conserverPhotoHistorique: true,
                    ),
                    title: Text(demande['produit'].toString()),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Code-barres : ${demande['code']}'
                          '${personne == null || '$personne'.isEmpty ? '' : '\n${aValider ? 'Demandé par' : 'Affecté à'} : $personne'}'
                          '${aValider && !_proprietaire ? '\nEn attente de validation du propriétaire' : ''}',
                        ),
                        if (produit != null)
                          DetailsArticle(
                            produit: produit,
                            role: _proprietaire ? 'PROPRIETAIRE' : 'VENDEUR',
                          ),
                      ],
                    ),
                    trailing: aValider && _proprietaire
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Valider la demande',
                                onPressed: () => _valider(demande),
                                icon: const Icon(
                                  Icons.check_circle_outline,
                                  color: Colors.green,
                                ),
                              ),
                              iconeSuppression,
                            ],
                          )
                        : statut == 'A_IMPRIMER' && !_proprietaire
                        ? IconButton(
                            tooltip: 'Imprimer',
                            onPressed: impressionEnCours == null
                                ? () => _imprimer(
                                    code: demande['code'].toString(),
                                    nom: demande['produit'].toString(),
                                    demandeId: id,
                                  )
                                : null,
                            icon: impressionEnCours == id
                                ? const CircularProgressIndicator()
                                : const Icon(Icons.print),
                          )
                        : statut == 'TERMINEE'
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Checkbox(
                                value: true,
                                onChanged: null, // Disabled - cannot uncheck
                                checkColor: Colors.white,
                                activeColor: Colors.green,
                              ),
                              iconeSuppression,
                            ],
                          )
                        : Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(enAttente ? 'En attente' : 'État inconnu'),
                              iconeSuppression,
                            ],
                          ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _imprimerFichier(
    List<Produit> produits, {
    required PdfPageFormat formatEtiquette,
    required bool afficherPrix,
    required bool afficherNom,
  }) async {
    setState(() => impressionEnCours = 'fichier');
    try {
      final police = await chargerPolicePdf();
      final photos = await chargerPhotosEtiquettes(produits);
      final pdf = await creerFichierCodesBarres(
        produits,
        police,
        formatEtiquette: formatEtiquette,
        photos: photos,
        afficherPrix: afficherPrix,
        afficherNom: afficherNom,
      ).save();
      await Printing.layoutPdf(
        name: 'codes-barres.pdf',
        format: formatEtiquette,
        forceCustomPrintPaper: true,
        onLayout: (_) async => pdf,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’imprimer les codes-barres : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => impressionEnCours = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final demandesAValider = demandes
        .where((demande) => demande['statut'] == 'A_VALIDER')
        .toList();
    final demandesAImprimer = demandes
        .where((demande) => demande['statut'] == 'A_IMPRIMER')
        .toList();
    final demandesImprimees = demandes
        .where((demande) => demande['statut'] == 'TERMINEE')
        .toList();
    final splitDesktop =
        MediaQuery.sizeOf(context).width >= 960 &&
        widget.demandeInitialeId == null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Réimprimer étiquette'),
        actions: [
          IconButton(
            tooltip: 'Notifications de codes-barres',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => NotificationsEmployePage(role: widget.role),
              ),
            ),
            icon: const Icon(Icons.notifications_outlined),
          ),
        ],
      ),
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Impossible de charger les articles : ${texteErreur(erreur)}',
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _charger,
              child: ListView(
                padding: const EdgeInsets.all(12),
                children: [
                  if (demandesAValider.isNotEmpty &&
                      (_proprietaire || !splitDesktop))
                    _listeDemandes(
                      demandesAValider,
                      _proprietaire
                          ? 'DEMANDES À VALIDER'
                          : 'EN ATTENTE DE VALIDATION',
                    ),
                  if (demandesAImprimer.isNotEmpty &&
                      (_proprietaire || !splitDesktop))
                    _listeDemandes(demandesAImprimer, 'DEMANDES À IMPRIMER')
                  else if (!_proprietaire &&
                      !splitDesktop &&
                      demandesAImprimer.isEmpty &&
                      demandesAValider.isEmpty)
                    const CadreListeVide('Aucune demande à imprimer.'),
                  if (demandesImprimees.isNotEmpty)
                    _listeDemandes(
                      demandesImprimees,
                      _proprietaire
                          ? 'DEMANDES IMPRIMÉES'
                          : 'HISTORIQUE DES IMPRESSIONS',
                    ),
                  if (widget.demandeInitialeId == null)
                    CatalogueReimpressionEtiquettes(
                      produits: Donnees.produits,
                      proprietaire: _proprietaire,
                      impressionEnCours: impressionEnCours != null,
                      onDemander: _demander,
                      onDemanderLot: _demanderLot,
                      onImprimer: _imprimerFichier,
                      demandesAImprimer: splitDesktop && !_proprietaire
                          ? [...demandesAValider, ...demandesAImprimer]
                          : const [],
                      demandeSelectionneeId: _demandeSelectionneeId,
                      onImprimerDemande: _imprimerDemande,
                      onSupprimerDemande: _supprimerDemande,
                    ),
                ],
              ),
            ),
    );
  }
}

typedef ImpressionEtiquettesCallback =
    void Function(
      List<Produit> produits, {
      required PdfPageFormat formatEtiquette,
      required bool afficherPrix,
      required bool afficherNom,
    });

class CatalogueReimpressionEtiquettes extends StatefulWidget {
  const CatalogueReimpressionEtiquettes({
    super.key,
    required this.produits,
    required this.proprietaire,
    required this.impressionEnCours,
    required this.onDemander,
    this.onDemanderLot,
    required this.onImprimer,
    this.demandesAImprimer = const [],
    this.demandeSelectionneeId,
    this.onImprimerDemande,
    this.onSupprimerDemande,
    this.ouvrirScanner,
    this.rechercherParPhoto,
  });

  final List<Produit> produits;
  final bool proprietaire;
  final bool impressionEnCours;
  final ValueChanged<Produit> onDemander;
  final Future<bool> Function(List<Produit> produits)? onDemanderLot;
  final ImpressionEtiquettesCallback onImprimer;
  final List<Map<String, dynamic>> demandesAImprimer;
  final String? demandeSelectionneeId;
  final Future<void> Function(Map<String, dynamic> demande)? onImprimerDemande;
  final Future<void> Function(Map<String, dynamic> demande)? onSupprimerDemande;
  final Future<String?> Function(BuildContext context)? ouvrirScanner;
  final Future<Produit?> Function(
    BuildContext context,
    List<Produit> catalogue,
  )?
  rechercherParPhoto;

  @override
  State<CatalogueReimpressionEtiquettes> createState() =>
      _CatalogueReimpressionEtiquettesState();
}

class FormulaireFormatEtiquettes extends StatefulWidget {
  const FormulaireFormatEtiquettes({
    super.key,
    required this.formatEnregistre,
    required this.onEnregistrerFormat,
    this.indisponible = false,
    this.avecBoutonEnregistrer = true,
    this.compact = false,
    this.onModification,
  });

  final PdfPageFormat? formatEnregistre;
  final Future<void> Function(PdfPageFormat?) onEnregistrerFormat;
  final bool indisponible;
  final bool avecBoutonEnregistrer;
  final bool compact;
  final VoidCallback? onModification;

  @override
  State<FormulaireFormatEtiquettes> createState() =>
      FormulaireFormatEtiquettesState();
}

class FormulaireFormatEtiquettesState
    extends State<FormulaireFormatEtiquettes> {
  final _formKey = GlobalKey<FormState>();
  final _largeur = TextEditingController();
  final _hauteur = TextEditingController();
  bool _formatPersonnalise = false;
  String _formatChoisi = 'A4';
  bool _enregistrement = false;

  @override
  void initState() {
    super.initState();
    _appliquerFormat(widget.formatEnregistre);
  }

  void _appliquerFormat(PdfPageFormat? format) {
    _formatPersonnalise = format != null;
    if (format == null) {
      _formatChoisi = 'A4';
    } else {
      final largeurMm = format.width / PdfPageFormat.mm;
      final hauteurMm = format.height / PdfPageFormat.mm;
      _formatChoisi =
          (largeurMm - 50).abs() < 0.01 && (hauteurMm - 30).abs() < 0.01
          ? '50x30'
          : (largeurMm - 40).abs() < 0.01 && (hauteurMm - 25).abs() < 0.01
          ? '40x25'
          : 'PERSONNALISE';
    }
    _largeur.text = format == null
        ? ''
        : (format.width / PdfPageFormat.mm)
              .toStringAsFixed(2)
              .replaceAll(RegExp(r'\.?0+$'), '');
    _hauteur.text = format == null
        ? ''
        : (format.height / PdfPageFormat.mm)
              .toStringAsFixed(2)
              .replaceAll(RegExp(r'\.?0+$'), '');
  }

  @override
  void dispose() {
    _largeur.dispose();
    _hauteur.dispose();
    super.dispose();
  }

  double? _dimension(String? valeur) =>
      double.tryParse((valeur ?? '').trim().replaceAll(',', '.'));

  String? _validerDimension(String? valeur) {
    final dimension = _dimension(valeur);
    if (dimension == null || !dimension.isFinite || dimension <= 2) {
      return 'Entrez une valeur supérieure à 2 mm.';
    }
    return null;
  }

  /// Valide la saisie ; renvoie false si le format personnalisé est incomplet.
  bool lireFormat(void Function(PdfPageFormat?) recevoir) {
    if (widget.compact) {
      if (_formatChoisi == 'A4') {
        recevoir(null);
        return true;
      }
      if (_formatChoisi == '50x30') {
        recevoir(PdfPageFormat(50 * PdfPageFormat.mm, 30 * PdfPageFormat.mm));
        return true;
      }
      if (_formatChoisi == '40x25') {
        recevoir(PdfPageFormat(40 * PdfPageFormat.mm, 25 * PdfPageFormat.mm));
        return true;
      }
    }
    if (!_formatPersonnalise) {
      recevoir(null);
      return true;
    }
    if (!_formKey.currentState!.validate()) return false;
    recevoir(
      PdfPageFormat(
        _dimension(_largeur.text)! * PdfPageFormat.mm,
        _dimension(_hauteur.text)! * PdfPageFormat.mm,
      ),
    );
    return true;
  }

  void _choisirFormat(String? valeur) {
    if (valeur == null) return;
    setState(() {
      _formatChoisi = valeur;
      _formatPersonnalise = valeur != 'A4';
      if (valeur == '50x30') {
        _largeur.text = '50';
        _hauteur.text = '30';
      } else if (valeur == '40x25') {
        _largeur.text = '40';
        _hauteur.text = '25';
      } else if (valeur == 'PERSONNALISE' &&
          _largeur.text.trim().isEmpty &&
          _hauteur.text.trim().isEmpty) {
        _largeur.text = '50';
        _hauteur.text = '30';
      }
    });
    widget.onModification?.call();
  }

  Widget _champsDimensions() => Form(
    key: _formKey,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            SizedBox(
              width: 170,
              child: TextFormField(
                controller: _largeur,
                enabled: !widget.indisponible && !_enregistrement,
                onChanged: (_) => widget.onModification?.call(),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Largeur (mm)'),
                validator: _validerDimension,
              ),
            ),
            SizedBox(
              width: 170,
              child: TextFormField(
                controller: _hauteur,
                enabled: !widget.indisponible && !_enregistrement,
                onChanged: (_) => widget.onModification?.call(),
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Hauteur (mm)'),
                validator: _validerDimension,
              ),
            ),
          ],
        ),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Text(
            'Une étiquette par page. Choisissez le même format dans les réglages de l’imprimante et imprimez à taille réelle.',
          ),
        ),
      ],
    ),
  );

  Future<void> _enregistrer() async {
    PdfPageFormat? format;
    if (!lireFormat((valeur) => format = valeur)) return;
    setState(() => _enregistrement = true);
    try {
      await widget.onEnregistrerFormat(format);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Format des étiquettes enregistré pour tous.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer le format : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  @override
  void didUpdateWidget(covariant FormulaireFormatEtiquettes oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.formatEnregistre != widget.formatEnregistre) {
      _appliquerFormat(widget.formatEnregistre);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dimensionsPersonnalisees = widget.compact
        ? _formatChoisi == 'PERSONNALISE'
        : _formatPersonnalise;
    if (widget.compact) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _formatChoisi,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Format',
              border: OutlineInputBorder(),
              isDense: true,
            ),
            items: const [
              DropdownMenuItem(value: 'A4', child: Text('PDF A4 (par défaut)')),
              DropdownMenuItem(
                value: '50x30',
                child: Text('50 × 30 mm (Standard)'),
              ),
              DropdownMenuItem(value: '40x25', child: Text('40 × 25 mm')),
              DropdownMenuItem(
                value: 'PERSONNALISE',
                child: Text('Personnalisé'),
              ),
            ],
            onChanged: widget.indisponible || _enregistrement
                ? null
                : _choisirFormat,
          ),
          if (dimensionsPersonnalisees) _champsDimensions(),
          if (widget.avecBoutonEnregistrer)
            FilledButton.icon(
              onPressed: widget.indisponible || _enregistrement
                  ? null
                  : _enregistrer,
              icon: const Icon(Icons.save_outlined),
              label: const Text('ENREGISTRER LE FORMAT DU GROUPE'),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          title: const Text('Format d’étiquette personnalisé'),
          subtitle: const Text(
            'Enregistrez pour appliquer au groupe. Désactivé : PDF A4.',
          ),
          value: _formatPersonnalise,
          onChanged: widget.indisponible || _enregistrement
              ? null
              : (value) {
                  setState(() {
                    _formatPersonnalise = value;
                    _formatChoisi = value ? 'PERSONNALISE' : 'A4';
                  });
                  widget.onModification?.call();
                },
        ),
        if (dimensionsPersonnalisees) _champsDimensions(),
        if (widget.avecBoutonEnregistrer)
          FilledButton.icon(
            onPressed: widget.indisponible || _enregistrement
                ? null
                : _enregistrer,
            icon: const Icon(Icons.save_outlined),
            label: const Text('ENREGISTRER LE FORMAT DU GROUPE'),
          ),
      ],
    );
  }
}

class _CatalogueReimpressionEtiquettesState
    extends State<CatalogueReimpressionEtiquettes> {
  final Set<String> selection = {};
  final List<Produit> _produitsAjoutes = [];
  final Map<String, int> _copies = {};
  final ScrollController _tableScrollController = ScrollController();
  String recherche = '';
  final _rechercheCtrl = TextEditingController();
  String? _apercuCode;
  String _formatSelectionne = '50x30';
  bool _afficherPrix = true;
  bool _afficherNom = true;

  @override
  void initState() {
    super.initState();
    final demandeSelectionnee = widget.demandeSelectionneeId;
    if (demandeSelectionnee != null &&
        widget.demandesAImprimer.any(
          (demande) => demande['id']?.toString() == demandeSelectionnee,
        )) {
      _apercuCode = demandeSelectionnee;
    }
  }

  PdfPageFormat get _formatEtiquette => _formatSelectionne == '40x25'
      ? PdfPageFormat(40 * PdfPageFormat.mm, 25 * PdfPageFormat.mm)
      : PdfPageFormat(50 * PdfPageFormat.mm, 30 * PdfPageFormat.mm);

  @override
  void dispose() {
    _rechercheCtrl.dispose();
    _tableScrollController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CatalogueReimpressionEtiquettes oldWidget) {
    super.didUpdateWidget(oldWidget);
    _produitsAjoutes.removeWhere(
      (ajoute) => widget.produits.any((produit) => produit.code == ajoute.code),
    );
    selection.retainAll(_produits.map((produit) => produit.code).toSet());
    _copies.removeWhere(
      (code, _) => !_produits.any((produit) => produit.code == code),
    );
    if (selection.isEmpty) {
      _apercuCode = null;
    } else if (!_produits.any((produit) => produit.code == _apercuCode)) {
      _apercuCode = _premierCodeSelectionne();
    }
    final demandeSelectionnee = widget.demandeSelectionneeId;
    if (demandeSelectionnee != null &&
        widget.demandesAImprimer.any(
          (demande) => demande['id']?.toString() == demandeSelectionnee,
        )) {
      _apercuCode = demandeSelectionnee;
    }
  }

  List<Produit> get _produits => [...widget.produits, ..._produitsAjoutes];

  String? _premierCodeSelectionne() {
    for (final produit in _produits) {
      if (selection.contains(produit.code)) return produit.code;
    }
    return null;
  }

  void _modifierSelection(Produit produit, bool selectionner) {
    setState(() {
      if (selectionner) {
        selection.add(produit.code);
        _copies.putIfAbsent(produit.code, () => 1);
        _apercuCode = produit.code;
      } else {
        selection.remove(produit.code);
        if (_apercuCode == produit.code) {
          _apercuCode = _premierCodeSelectionne();
        }
      }
    });
  }

  Future<void> _envoyerSelection(List<Produit> selectionnes) async {
    final reussite = await widget.onDemanderLot?.call(selectionnes) ?? false;
    if (!reussite || !mounted) return;
    setState(() {
      selection.clear();
      _copies.clear();
      _apercuCode = null;
    });
  }

  void _definirCopies(Produit produit, int nombre) {
    setState(() => _copies[produit.code] = nombre);
  }

  int _nombreCopies(Produit produit) => _copies[produit.code] ?? 1;

  int _nombreEtiquettes(List<Produit> selectionnes) =>
      selectionnes.fold(0, (total, produit) => total + _nombreCopies(produit));

  void _imprimer(List<Produit> selectionnes) {
    final produitsImprimer = <Produit>[];
    for (final produit in selectionnes) {
      for (var copie = 0; copie < _nombreCopies(produit); copie++) {
        produitsImprimer.add(produit);
      }
    }
    if (produitsImprimer.isEmpty) return;
    widget.onImprimer(
      produitsImprimer,
      formatEtiquette: _formatEtiquette,
      afficherPrix: _afficherPrix,
      afficherNom: _afficherNom,
    );
  }

  void _selectionner(Produit? produit) {
    if (produit == null || !mounted) return;
    if (!widget.proprietaire && widget.onDemanderLot == null) {
      widget.onDemander(produit);
      return;
    }
    setState(() {
      if (!_produits.any((existant) => existant.code == produit.code)) {
        _produitsAjoutes.add(produit);
      }
      selection.add(produit.code);
      _copies.putIfAbsent(produit.code, () => 1);
      _apercuCode = produit.code;
      _rechercheCtrl.clear();
      recherche = '';
    });
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('${produit.nom} ajouté au lot.')));
  }

  Future<void> _scanner() async => _selectionner(
    await scannerArticleCatalogue(
      context,
      _produits,
      ouvrirScanner: widget.ouvrirScanner,
    ),
  );

  Future<void> _photo() async => _selectionner(
    await (widget.rechercherParPhoto ?? rechercherArticleParPhoto)(
      context,
      _produits,
    ),
  );

  Widget _champRecherche(bool scannerDisponible) => TextField(
    controller: _rechercheCtrl,
    onChanged: (valeur) => setState(() => recherche = valeur),
    decoration: InputDecoration(
      hintText: 'Rechercher par nom ou code-barres…',
      prefixIcon: const Icon(Icons.search),
      suffixIcon: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (scannerDisponible)
            IconButton(
              tooltip: 'Scanner un code-barres',
              onPressed: widget.impressionEnCours ? null : _scanner,
              icon: const Icon(Icons.qr_code_scanner),
            ),
          IconButton(
            tooltip: 'Rechercher par photo',
            onPressed: widget.impressionEnCours ? null : _photo,
            icon: const Icon(Icons.add_a_photo_outlined),
          ),
        ],
      ),
      filled: true,
      fillColor: Colors.white,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide.none,
      ),
    ),
  );

  Widget _catalogueCompact(
    List<Produit> produits,
    List<Produit> selectionnes,
    bool scannerDisponible,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Padding(
        padding: EdgeInsets.all(8),
        child: Text(
          'ARTICLES EN STOCK',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
      ),
      _champRecherche(scannerDisponible),
      if (selectionnes.isNotEmpty) ...[
        const SizedBox(height: 8),
        if (widget.proprietaire)
          FilledButton.tonalIcon(
            key: const ValueKey('assign-selected'),
            onPressed: widget.impressionEnCours
                ? null
                : () => _envoyerSelection(selectionnes),
            icon: const Icon(Icons.send_outlined),
            label: Text('AFFECTER LA SÉLECTION (${selectionnes.length})'),
          )
        else
          FilledButton.tonalIcon(
            key: const ValueKey('request-selected'),
            onPressed: widget.impressionEnCours
                ? null
                : () => _envoyerSelection(selectionnes),
            icon: const Icon(Icons.send_outlined),
            label: Text('DEMANDER (${selectionnes.length})'),
          ),
        if (widget.proprietaire) const SizedBox(height: 6),
        if (widget.proprietaire)
          FilledButton.tonalIcon(
            key: const ValueKey('print-selected'),
            onPressed: widget.impressionEnCours || selectionnes.isEmpty
                ? null
                : () => _imprimer(selectionnes),
            icon: const Icon(Icons.print),
            label: Text(
              'IMPRIMER LA SÉLECTION (${_nombreEtiquettes(selectionnes)})',
            ),
          ),
      ],
      if (produits.isEmpty) const CadreListeVide('Aucun article disponible.'),
      SizedBox(
        height: produits.length > 10 ? 620 : null,
        child: Scrollbar(
          controller: _tableScrollController,
          thumbVisibility: produits.length > 10,
          child: ListView.builder(
            controller: _tableScrollController,
            shrinkWrap: produits.length <= 10,
            physics: produits.length > 10
                ? const ClampingScrollPhysics()
                : const NeverScrollableScrollPhysics(),
            itemCount: produits.length,
            itemBuilder: (context, index) {
              final produit = produits[index];
              return Card(
                child: ListTile(
                  leading: SizedBox(
                    width: 104,
                    child: Row(
                      children: [
                        Checkbox(
                          key: ValueKey('select-${produit.code}'),
                          value: selection.contains(produit.code),
                          onChanged: widget.impressionEnCours
                              ? null
                              : (value) =>
                                    _modifierSelection(produit, value == true),
                        ),
                        ArticleImage(
                          chemin: produit.imageUrl,
                          code: produit.code,
                        ),
                      ],
                    ),
                  ),
                  onTap: widget.impressionEnCours
                      ? null
                      : () => _modifierSelection(
                          produit,
                          !selection.contains(produit.code),
                        ),
                  title: Text(produit.nom),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Code-barres : ${produit.code}'),
                      DetailsArticle(
                        produit: produit,
                        role: widget.proprietaire
                            ? 'PROPRIETAIRE'
                            : 'GESTIONNAIRE',
                      ),
                    ],
                  ),
                  trailing: widget.proprietaire || widget.onDemanderLot == null
                      ? IconButton(
                          tooltip: widget.proprietaire
                              ? 'Affecter l’impression'
                              : 'Demander l’impression',
                          onPressed: widget.impressionEnCours
                              ? null
                              : () => widget.onDemander(produit),
                          icon: const Icon(Icons.send_outlined),
                        )
                      : null,
                ),
              );
            },
          ),
        ),
      ),
    ],
  );

  Widget _catalogueSplitDesktop(
    List<Produit> visibles,
    bool scannerDisponible,
    List<Produit> selectionnes,
  ) {
    const accent = Color(0xFF1B4332);
    return SizedBox(
      height: 620,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 6,
            child: Card(
              margin: EdgeInsets.zero,
              clipBehavior: Clip.antiAlias,
              color: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
                side: const BorderSide(color: Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'ARTICLES EN STOCK',
                            style: TextStyle(
                              fontWeight: FontWeight.w800,
                              letterSpacing: .2,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            '${widget.produits.length} article${widget.produits.length == 1 ? '' : 's'}',
                            style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF475569),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: _champRecherche(scannerDisponible),
                  ),
                  const Divider(height: 1),
                  Expanded(
                    child: visibles.isEmpty
                        ? const Center(
                            child: CadreListeVide('Aucun article disponible.'),
                          )
                        : Scrollbar(
                            controller: _tableScrollController,
                            thumbVisibility: true,
                            child: ListView.separated(
                              controller: _tableScrollController,
                              itemCount: visibles.length,
                              separatorBuilder: (_, _) => const Divider(
                                height: 1,
                                indent: 16,
                                endIndent: 16,
                                color: Color(0xFFF1F5F9),
                              ),
                              itemBuilder: (context, index) {
                                final produit = visibles[index];
                                final estSelectionne = selection.contains(
                                  produit.code,
                                );
                                return InkWell(
                                  onTap: widget.impressionEnCours
                                      ? null
                                      : () {
                                          if (!widget.proprietaire &&
                                              widget.onDemanderLot == null) {
                                            widget.onDemander(produit);
                                          } else if (estSelectionne) {
                                            setState(
                                              () => _apercuCode = produit.code,
                                            );
                                          } else {
                                            _modifierSelection(produit, true);
                                          }
                                        },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      children: [
                                        ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          child: SizedBox(
                                            width: 56,
                                            height: 56,
                                            child: ArticleImage(
                                              chemin: produit.imageUrl,
                                              code: produit.code,
                                              taille: 56,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                produit.nom,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  color: Color(0xFF111827),
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                'Code-barres : ${produit.code}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: Color(0xFF64748B),
                                                ),
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                'Stock : ${produit.stock}  ·  Vente : ${produit.prixVente.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ')} FCFA',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                  color: Color(0xFF475569),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        OutlinedButton.icon(
                                          key: ValueKey(
                                            'queue-${produit.code}',
                                          ),
                                          onPressed: widget.impressionEnCours
                                              ? null
                                              : () {
                                                  if (!widget.proprietaire &&
                                                      widget.onDemanderLot ==
                                                          null) {
                                                    widget.onDemander(produit);
                                                  } else {
                                                    _modifierSelection(
                                                      produit,
                                                      !estSelectionne,
                                                    );
                                                  }
                                                },
                                          icon: Icon(
                                            estSelectionne
                                                ? Icons.check
                                                : Icons.add,
                                            size: 17,
                                          ),
                                          label: Text(
                                            !widget.proprietaire &&
                                                    widget.onDemanderLot == null
                                                ? 'Demander'
                                                : estSelectionne
                                                ? 'Ajouté'
                                                : 'Ajouter',
                                          ),
                                          style: OutlinedButton.styleFrom(
                                            foregroundColor: accent,
                                            side: BorderSide(
                                              color: estSelectionne
                                                  ? accent
                                                  : const Color(0xFF94A3B8),
                                            ),
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 10,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(flex: 4, child: _panneauFileImpression(selectionnes)),
        ],
      ),
    );
  }

  Widget _panneauFileImpression(List<Produit> selectionnes) {
    if (!widget.proprietaire) {
      return _panneauDemandesGestionnaire(selectionnes);
    }
    const accent = Color(0xFF1B4332);
    final nombreEtiquettes = _nombreEtiquettes(selectionnes);
    final produitApercu = selectionnes.cast<Produit?>().firstWhere(
      (produit) => produit?.code == _apercuCode,
      orElse: () => selectionnes.isEmpty ? null : selectionnes.first,
    );
    return Card(
      margin: EdgeInsets.zero,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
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
                    'DEMANDES À IMPRIMER (${selectionnes.length})',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (selectionnes.isNotEmpty)
                  TextButton(
                    onPressed: widget.impressionEnCours
                        ? null
                        : () => setState(() {
                            selection.clear();
                            _copies.clear();
                            _apercuCode = null;
                          }),
                    child: const Text('Tout effacer'),
                  ),
              ],
            ),
            const Divider(height: 12),
            if (selectionnes.isEmpty)
              CustomPaint(
                painter: _BordurePointillee(const Color(0xFFCBD5E1)),
                child: SizedBox(
                  height: 124,
                  width: double.infinity,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: const [
                      Icon(
                        Icons.local_print_shop_outlined,
                        size: 31,
                        color: Color(0xFF94A3B8),
                      ),
                      SizedBox(height: 5),
                      Text(
                        'Aucune demande à imprimer',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Sélectionnez un article à gauche ou scannez un code-barres pour prévisualiser et imprimer son étiquette.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              SizedBox(
                height: (selectionnes.length * 58).clamp(58, 145).toDouble(),
                child: Scrollbar(
                  thumbVisibility: selectionnes.length > 2,
                  child: ListView.separated(
                    itemCount: selectionnes.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final produit = selectionnes[index];
                      return InkWell(
                        onTap: () => setState(() => _apercuCode = produit.code),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      produit.nom,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      '${produit.code} · ${produit.prixVente} FCFA',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                key: ValueKey('copies-minus-${produit.code}'),
                                tooltip: 'Diminuer le nombre de copies',
                                visualDensity: VisualDensity.compact,
                                onPressed:
                                    widget.impressionEnCours ||
                                        _nombreCopies(produit) <= 1
                                    ? null
                                    : () => _definirCopies(
                                        produit,
                                        _nombreCopies(produit) - 1,
                                      ),
                                icon: const Icon(Icons.remove, size: 16),
                              ),
                              Text(
                                '${_nombreCopies(produit)}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              IconButton(
                                key: ValueKey('copies-plus-${produit.code}'),
                                tooltip: 'Augmenter le nombre de copies',
                                visualDensity: VisualDensity.compact,
                                onPressed: widget.impressionEnCours
                                    ? null
                                    : () => _definirCopies(
                                        produit,
                                        _nombreCopies(produit) + 1,
                                      ),
                                icon: const Icon(Icons.add, size: 16),
                              ),
                              IconButton(
                                key: ValueKey('copies-remove-${produit.code}'),
                                tooltip: 'Retirer de la file',
                                visualDensity: VisualDensity.compact,
                                onPressed: widget.impressionEnCours
                                    ? null
                                    : () => _modifierSelection(produit, false),
                                icon: const Icon(
                                  Icons.close,
                                  size: 18,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            const SizedBox(height: 8),
            const Text(
              'PREVIEW',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 5),
            Container(
              height: 150,
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                border: Border.all(color: const Color(0xFFE2E8F0)),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Center(
                child: produitApercu == null
                    ? Container(
                        width: 220,
                        height: 105,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Column(
                          children: [
                            const Text(
                              'BOUTIQUE DIVINA LLC',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Expanded(
                              child: CustomPaint(
                                painter: const _BarcodePainter('000000000000'),
                                child: const SizedBox.expand(),
                              ),
                            ),
                            const Text(
                              'Code : 000000000000',
                              style: TextStyle(fontSize: 8),
                            ),
                            const Text(
                              'PRIX : -- FCFA',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      )
                    : SizedBox(
                        width: 210,
                        child: AspectRatio(
                          aspectRatio: _formatSelectionne == '40x25'
                              ? 40 / 25
                              : 50 / 30,
                          child: _ApercuEtiquette(
                            produit: produitApercu,
                            afficherNom: _afficherNom,
                            afficherPrix: _afficherPrix,
                            largeurMm: _formatSelectionne == '40x25' ? 40 : 50,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              initialValue: _formatSelectionne,
              decoration: const InputDecoration(
                labelText: 'Format',
                isDense: true,
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
              ),
              items: const [
                DropdownMenuItem(value: '50x30', child: Text('50 × 30 mm')),
                DropdownMenuItem(value: '40x25', child: Text('40 × 25 mm')),
              ],
              onChanged: widget.impressionEnCours
                  ? null
                  : (value) {
                      if (value != null) {
                        setState(() => _formatSelectionne = value);
                      }
                    },
            ),
            Row(
              children: [
                Expanded(
                  child: CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Afficher le prix',
                      style: TextStyle(fontSize: 11),
                    ),
                    value: _afficherPrix,
                    onChanged: widget.impressionEnCours
                        ? null
                        : (value) =>
                              setState(() => _afficherPrix = value == true),
                  ),
                ),
                Expanded(
                  child: CheckboxListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Afficher le nom',
                      style: TextStyle(fontSize: 11),
                    ),
                    value: _afficherNom,
                    onChanged: widget.impressionEnCours
                        ? null
                        : (value) =>
                              setState(() => _afficherNom = value == true),
                  ),
                ),
              ],
            ),
            Text(
              '$nombreEtiquettes ${nombreEtiquettes > 1 ? 'étiquettes' : 'étiquette'} au total',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 7),
            if (selectionnes.isNotEmpty) ...[
              OutlinedButton.icon(
                key: const ValueKey('assign-selected'),
                onPressed: widget.impressionEnCours
                    ? null
                    : () => _envoyerSelection(selectionnes),
                icon: const Icon(Icons.send_outlined, size: 18),
                label: Text('Affecter le lot (${selectionnes.length})'),
              ),
              const SizedBox(height: 6),
            ],
            FilledButton.icon(
              key: const ValueKey('print-selected'),
              onPressed: widget.impressionEnCours || nombreEtiquettes == 0
                  ? null
                  : () => _imprimer(selectionnes),
              icon: const Icon(Icons.print_outlined, size: 18),
              label: Text('Imprimer les étiquettes ($nombreEtiquettes)'),
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                disabledBackgroundColor: const Color(0xFFE2E8F0),
                disabledForegroundColor: const Color(0xFF94A3B8),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _panneauDemandesGestionnaire(List<Produit> selectionnes) {
    const accent = Color(0xFF1B4332);
    final demandes = widget.demandesAImprimer;
    final demandeApercu = demandes.cast<Map<String, dynamic>?>().firstWhere(
      (demande) => demande?['id'].toString() == _apercuCode,
      orElse: () => demandes.isEmpty ? null : demandes.first,
    );
    final code = demandeApercu?['code']?.toString() ?? '';
    final produitApercu = produitCatalogueParCode(code);
    final peutImprimer = demandeApercu?['statut'] == 'A_IMPRIMER';
    return Card(
      margin: EdgeInsets.zero,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (selectionnes.isNotEmpty) ...[
              Text(
                'SÉLECTION À DEMANDER (${selectionnes.length})',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 5),
              Text(
                selectionnes.map((produit) => produit.nom).join(' · '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
              ),
              const SizedBox(height: 8),
              FilledButton.icon(
                key: const ValueKey('request-selected'),
                onPressed: widget.impressionEnCours
                    ? null
                    : () => _envoyerSelection(selectionnes),
                icon: const Icon(Icons.send_outlined, size: 18),
                label: Text('Envoyer au propriétaire (${selectionnes.length})'),
              ),
              const Divider(height: 22),
            ],
            Text(
              'DEMANDES À IMPRIMER (${demandes.length})',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
            ),
            const Divider(height: 12),
            if (demandes.isEmpty)
              CustomPaint(
                painter: _BordurePointillee(const Color(0xFFCBD5E1)),
                child: SizedBox(
                  height: 122,
                  width: double.infinity,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: const [
                      Icon(
                        Icons.local_print_shop_outlined,
                        size: 31,
                        color: Color(0xFF94A3B8),
                      ),
                      SizedBox(height: 5),
                      Text(
                        'Aucune demande à imprimer',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Sélectionnez un article à gauche ou scannez un code-barres pour prévisualiser et imprimer son étiquette.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              SizedBox(
                height: (demandes.length * 76).clamp(76, 190).toDouble(),
                child: Scrollbar(
                  thumbVisibility: demandes.length > 2,
                  child: ListView.separated(
                    itemCount: demandes.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (context, index) {
                      final demande = demandes[index];
                      final demandeId = demande['id'].toString();
                      final codeDemande = demande['code'].toString();
                      final produit = produitCatalogueParCode(codeDemande);
                      final estSelectionnee =
                          demandeApercu?['id'].toString() == demandeId;
                      return InkWell(
                        onTap: () => setState(() => _apercuCode = demandeId),
                        child: Container(
                          color: estSelectionnee
                              ? const Color(0xFFF0FDF4)
                              : Colors.transparent,
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(5),
                                child: SizedBox(
                                  width: 48,
                                  height: 48,
                                  child: ArticleImage(
                                    chemin: demande['image_url']?.toString(),
                                    code: codeDemande,
                                    conserverPhotoHistorique: true,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      demande['produit'].toString(),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    Text(
                                      'Code-barres : $codeDemande',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: 10,
                                        color: Color(0xFF64748B),
                                      ),
                                    ),
                                    if (demande['statut'] == 'A_VALIDER')
                                      const Text(
                                        'En attente de validation',
                                        style: TextStyle(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color: Color(0xFFB45309),
                                        ),
                                      ),
                                    if (produit != null)
                                      Text(
                                        'Stock : ${produit.stock} · Vente : ${produit.prixVente} FCFA',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: Color(0xFF64748B),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (demande['statut'] == 'A_IMPRIMER')
                                IconButton(
                                  tooltip: 'Imprimer cette étiquette',
                                  visualDensity: VisualDensity.compact,
                                  onPressed: widget.impressionEnCours
                                      ? null
                                      : () => widget.onImprimerDemande?.call(
                                          demande,
                                        ),
                                  icon: const Icon(
                                    Icons.print_outlined,
                                    color: accent,
                                    size: 19,
                                  ),
                                ),
                              IconButton(
                                tooltip: 'Supprimer la demande',
                                visualDensity: VisualDensity.compact,
                                onPressed: widget.impressionEnCours
                                    ? null
                                    : () => widget.onSupprimerDemande?.call(
                                        demande,
                                      ),
                                icon: const Icon(
                                  Icons.close,
                                  size: 18,
                                  color: Color(0xFF64748B),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
            const SizedBox(height: 8),
            const Text(
              'PREVIEW',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w800,
                color: Color(0xFF475569),
              ),
            ),
            const SizedBox(height: 5),
            Container(
              height: 150,
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: const Color(0xFFF8FAFC),
                border: Border.all(color: const Color(0xFFE2E8F0)),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Center(
                child: produitApercu == null
                    ? Container(
                        width: 220,
                        height: 105,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: const Color(0xFFCBD5E1)),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Column(
                          children: [
                            const Text(
                              'BOUTIQUE DIVINA LLC',
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Expanded(
                              child: CustomPaint(
                                painter: const _BarcodePainter('000000000000'),
                                child: const SizedBox.expand(),
                              ),
                            ),
                            const Text(
                              'Code : 000000000000',
                              style: TextStyle(fontSize: 8),
                            ),
                            const Text(
                              'PRIX : -- FCFA',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      )
                    : SizedBox(
                        width: 210,
                        child: AspectRatio(
                          aspectRatio: 50 / 30,
                          child: _ApercuEtiquette(
                            produit: produitApercu,
                            afficherNom: true,
                            afficherPrix: true,
                            largeurMm: 50,
                          ),
                        ),
                      ),
              ),
            ),
            const Spacer(),
            FilledButton.icon(
              key: const ValueKey('print-selected'),
              onPressed: widget.impressionEnCours || !peutImprimer
                  ? null
                  : () => widget.onImprimerDemande?.call(demandeApercu!),
              icon: const Icon(Icons.print_outlined, size: 18),
              label: Text('Imprimer les étiquettes (${peutImprimer ? 1 : 0})'),
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                disabledBackgroundColor: const Color(0xFFE2E8F0),
                disabledForegroundColor: const Color(0xFF94A3B8),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final produits = filtrerArticles(_produits, recherche);
    final selectionnes = _produits
        .where((produit) => selection.contains(produit.code))
        .toList();
    final scannerDisponible = scannerCodeBarresDisponible;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 960) {
          return _catalogueSplitDesktop(
            produits,
            scannerDisponible,
            selectionnes,
          );
        }
        return _catalogueCompact(produits, selectionnes, scannerDisponible);
      },
    );
  }
}

class _ApercuEtiquette extends StatelessWidget {
  const _ApercuEtiquette({
    required this.produit,
    required this.afficherPrix,
    required this.afficherNom,
    required this.largeurMm,
  });

  final Produit produit;
  final bool afficherPrix;
  final bool afficherNom;
  final double largeurMm;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(10),
    decoration: BoxDecoration(
      color: Colors.white,
      border: Border.all(color: Colors.blueGrey.shade300),
      borderRadius: BorderRadius.circular(8),
      boxShadow: const [
        BoxShadow(
          color: Color(0x18000000),
          blurRadius: 8,
          offset: Offset(0, 3),
        ),
      ],
    ),
    child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          children: [
            if (produit.imageUrl != null && produit.imageUrl!.isNotEmpty)
              SizedBox(
                width: 26,
                height: 26,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: ArticleImage(
                    chemin: produit.imageUrl,
                    code: produit.code,
                    taille: 26,
                  ),
                ),
              ),
            Expanded(
              child: Text(
                'DIVINA LLC',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: largeurMm <= 40 ? 10 : 12,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.6,
                ),
              ),
            ),
          ],
        ),
        if (afficherNom)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              produit.nom,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: largeurMm <= 40 ? 9 : 10,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        const SizedBox(height: 5),
        Expanded(
          child: code_barres.Barcode.code128().isValid(produit.code)
              ? CustomPaint(
                  painter: _BarcodePainter(produit.code),
                  child: const SizedBox.expand(),
                )
              : const Center(
                  child: Text(
                    'Code-barres invalide',
                    style: TextStyle(color: Colors.deepOrange, fontSize: 10),
                  ),
                ),
        ),
        Text(
          produit.code,
          maxLines: 1,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 9),
        ),
        if (afficherPrix)
          Text(
            '${produit.prixVente.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ')} FCFA',
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900),
          ),
      ],
    ),
  );
}

class _BarcodePainter extends CustomPainter {
  const _BarcodePainter(this.data);

  final String data;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black;
    final bars = code_barres.Barcode.code128()
        .make(data, width: size.width, height: size.height)
        .whereType<code_barres.BarcodeBar>();
    for (final bar in bars) {
      if (!bar.black) continue;
      canvas.drawRect(
        Rect.fromLTWH(bar.left, bar.top, bar.width, bar.height),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BarcodePainter oldDelegate) =>
      oldDelegate.data != data;
}

class _BordurePointillee extends CustomPainter {
  const _BordurePointillee(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final path = Path()
      ..addRRect(
        RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12)),
      );
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        canvas.drawPath(
          metric.extractPath(
            distance,
            (distance + 6).clamp(0.0, metric.length).toDouble(),
          ),
          paint,
        );
        distance += 10;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BordurePointillee oldDelegate) =>
      oldDelegate.color != color;
}
