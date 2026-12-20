import 'dart:typed_data';
import 'messages_erreur.dart';

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, TargetPlatform;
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

Future<void> enregistrerFormatEtiquettes(PdfPageFormat? format) =>
    Supa.enregistrerFormatEtiquettes(
      largeurMm: format == null ? null : format.width / PdfPageFormat.mm,
      hauteurMm: format == null ? null : format.height / PdfPageFormat.mm,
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
    appBar: AppBar(
      title: const Text('Dimensions des étiquettes'),
      backgroundColor: rougeC,
      foregroundColor: Colors.white,
    ),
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
              child: _contenuCodeBarres(produit, barcode, photos[produit.code]),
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
              _contenuCodeBarres(produit, barcode, photos[produit.code]),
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
  pw.ImageProvider? photo,
) => photo != null
    ? contenuCodeBarresAvecPhoto(
        produit.nom,
        produit.code,
        photo,
        largeur: 60 * PdfPageFormat.mm,
        hauteur: 36 * PdfPageFormat.mm,
      )
    : pw.SizedBox(
        width: 60 * PdfPageFormat.mm,
        height: 36 * PdfPageFormat.mm,
        child: pw.Column(
          mainAxisAlignment: pw.MainAxisAlignment.center,
          children: [
            pw.Text(
              produit.nom,
              maxLines: 2,
              textAlign: pw.TextAlign.center,
              style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 2 * PdfPageFormat.mm),
            pw.BarcodeWidget(
              barcode: barcode,
              data: produit.code,
              width: 50 * PdfPageFormat.mm,
              height: 15 * PdfPageFormat.mm,
              drawText: false,
            ),
            pw.Text(produit.code, style: const pw.TextStyle(fontSize: 9)),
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
            .where((d) => d['id'].toString() == widget.demandeInitialeId)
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

  Widget _listeDemandes(List<Map<String, dynamic>> liste, String titre) {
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

  Future<void> _imprimerFichier(List<Produit> produits) async {
    setState(() => impressionEnCours = 'fichier');
    try {
      final police = await chargerPolicePdf();
      final formatEtiquette = await chargerFormatEtiquettes();
      final photos = await chargerPhotosEtiquettes(produits);
      final pdf = await creerFichierCodesBarres(
        produits,
        police,
        formatEtiquette: formatEtiquette,
        photos: photos,
      ).save();
      await Printing.layoutPdf(
        name: 'codes-barres.pdf',
        format: formatEtiquette ?? PdfPageFormat.a4,
        forceCustomPrintPaper: formatEtiquette != null,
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Réimprimer étiquette'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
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
                  if (demandesAValider.isNotEmpty)
                    _listeDemandes(
                      demandesAValider,
                      _proprietaire
                          ? 'DEMANDES À VALIDER'
                          : 'EN ATTENTE DE VALIDATION',
                    ),
                  if (demandesAImprimer.isNotEmpty)
                    _listeDemandes(demandesAImprimer, 'DEMANDES À IMPRIMER')
                  else if (!_proprietaire && demandesAValider.isEmpty)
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
                      onImprimer: _imprimerFichier,
                    ),
                ],
              ),
            ),
    );
  }
}

class CatalogueReimpressionEtiquettes extends StatefulWidget {
  const CatalogueReimpressionEtiquettes({
    super.key,
    required this.produits,
    required this.proprietaire,
    required this.impressionEnCours,
    required this.onDemander,
    required this.onImprimer,
    this.ouvrirScanner,
    this.rechercherParPhoto,
  });

  final List<Produit> produits;
  final bool proprietaire;
  final bool impressionEnCours;
  final ValueChanged<Produit> onDemander;
  final ValueChanged<List<Produit>> onImprimer;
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
  });

  final PdfPageFormat? formatEnregistre;
  final Future<void> Function(PdfPageFormat?) onEnregistrerFormat;
  final bool indisponible;
  final bool avecBoutonEnregistrer;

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
  bool _enregistrement = false;

  @override
  void initState() {
    super.initState();
    _appliquerFormat(widget.formatEnregistre);
  }

  void _appliquerFormat(PdfPageFormat? format) {
    _formatPersonnalise = format != null;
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

  /// Valide la saisie ; renvoie false si elle est invalide. Les champs
  /// vides équivalent à aucun format personnalisé.
  bool lireFormat(void Function(PdfPageFormat?) recevoir) {
    if (!_formatPersonnalise ||
        (_largeur.text.trim().isEmpty && _hauteur.text.trim().isEmpty)) {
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

  Future<void> _enregistrer() async {
    PdfPageFormat? format;
    if (_formatPersonnalise) {
      if (!_formKey.currentState!.validate()) return;
      format = PdfPageFormat(
        _dimension(_largeur.text)! * PdfPageFormat.mm,
        _dimension(_hauteur.text)! * PdfPageFormat.mm,
      );
    }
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          title: const Text('Format d’étiquette personnalisé'),
          subtitle: const Text(
            'Enregistrez pour appliquer à tous. Désactivé : PDF A4.',
          ),
          value: _formatPersonnalise,
          onChanged: widget.indisponible || _enregistrement
              ? null
              : (value) => setState(() => _formatPersonnalise = value),
        ),
        if (_formatPersonnalise)
          Form(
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
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Largeur (mm)',
                        ),
                        validator: _validerDimension,
                      ),
                    ),
                    SizedBox(
                      width: 170,
                      child: TextFormField(
                        controller: _hauteur,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Hauteur (mm)',
                        ),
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
          ),
        if (widget.avecBoutonEnregistrer)
          FilledButton.icon(
            onPressed: widget.indisponible || _enregistrement
                ? null
                : _enregistrer,
            icon: const Icon(Icons.save_outlined),
            label: const Text('ENREGISTRER LE FORMAT POUR TOUS'),
          ),
      ],
    );
  }
}

class _CatalogueReimpressionEtiquettesState
    extends State<CatalogueReimpressionEtiquettes> {
  final Set<String> selection = {};
  final List<Produit> _produitsAjoutes = [];
  String recherche = '';
  final _rechercheCtrl = TextEditingController();

  @override
  void dispose() {
    _rechercheCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant CatalogueReimpressionEtiquettes oldWidget) {
    super.didUpdateWidget(oldWidget);
    _produitsAjoutes.removeWhere(
      (ajoute) => widget.produits.any((produit) => produit.code == ajoute.code),
    );
    selection.retainAll(_produits.map((produit) => produit.code).toSet());
  }

  List<Produit> get _produits => [...widget.produits, ..._produitsAjoutes];

  void _selectionner(Produit? produit) {
    if (produit == null || !mounted) return;
    if (!widget.proprietaire) {
      widget.onDemander(produit);
      return;
    }
    setState(() {
      if (!_produits.any((existant) => existant.code == produit.code)) {
        _produitsAjoutes.add(produit);
      }
      selection.add(produit.code);
      _rechercheCtrl.clear();
      recherche = '';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('${produit.nom} ajouté à la sélection.')),
    );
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

  @override
  Widget build(BuildContext context) {
    final produits = filtrerArticles(_produits, recherche);
    final selectionnes = _produits
        .where((produit) => selection.contains(produit.code))
        .toList();
    final scannerDisponible =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.all(8),
          child: Text(
            'ARTICLES EN STOCK',
            style: TextStyle(fontWeight: FontWeight.w900),
          ),
        ),
        TextField(
          controller: _rechercheCtrl,
          onChanged: (valeur) => setState(() => recherche = valeur),
          decoration: InputDecoration(
            hintText: 'Rechercher par nom ou code-barres…',
            prefixIcon: const Icon(Icons.search),
            filled: true,
            fillColor: Colors.white,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (scannerDisponible)
              OutlinedButton.icon(
                onPressed: widget.impressionEnCours ? null : _scanner,
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('SCANNER'),
              ),
            OutlinedButton.icon(
              onPressed: widget.impressionEnCours ? null : _photo,
              icon: const Icon(Icons.add_a_photo_outlined),
              label: const Text('PHOTO'),
            ),
            if (widget.proprietaire)
              FilledButton.tonalIcon(
                onPressed: widget.impressionEnCours || selectionnes.isEmpty
                    ? null
                    : () => widget.onImprimer(selectionnes),
                icon: const Icon(Icons.print),
                label: Text('IMPRIMER LA SÉLECTION (${selectionnes.length})'),
              ),
          ],
        ),
        if (produits.isEmpty) const CadreListeVide('Aucun article disponible.'),
        SizedBox(
          height: produits.length > 10 ? 620 : null,
          child: Scrollbar(
            thumbVisibility: produits.length > 10,
            child: ListView.builder(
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
                      width: widget.proprietaire ? 104 : 56,
                      child: Row(
                        children: [
                          if (widget.proprietaire)
                            Checkbox(
                              value: selection.contains(produit.code),
                              onChanged: widget.impressionEnCours
                                  ? null
                                  : (value) => setState(() {
                                      if (value == true) {
                                        selection.add(produit.code);
                                      } else {
                                        selection.remove(produit.code);
                                      }
                                    }),
                            ),
                          ArticleImage(
                            chemin: produit.imageUrl,
                            code: produit.code,
                          ),
                        ],
                      ),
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
                    trailing: IconButton(
                      tooltip: widget.proprietaire
                          ? 'Affecter l’impression'
                          : 'Demander l’impression',
                      onPressed: widget.impressionEnCours
                          ? null
                          : () => widget.onDemander(produit),
                      icon: const Icon(Icons.send_outlined),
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
}
