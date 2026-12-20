import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'messages_erreur.dart';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:divina_shopping/app.dart';
import 'article_image.dart';
import 'galerie_articles.dart';
import 'indicateurs_article.dart';
import 'doublons_article.dart';
import 'reconnaissance_photo.dart';
import 'recherche_article.dart';
import 'avatar_profil.dart';
import 'cadre_liste_vide.dart';
import 'photo_commande.dart';
import 'vendeuse.dart';
import 'statistiques.dart';
import 'approvisionnement.dart';
import 'supabase_service.dart';
import 'commandes_fournisseur.dart';
import 'commandes_vente.dart';
import 'simulation_objectif.dart';
import 'notifications_employes.dart';
import 'liste_cinq_elements.dart';
import 'ventes_jour.dart';
import 'ventes_directes.dart';
import 'articles_stock.dart';
import 'fournisseurs.dart';
import 'import_fournisseur_dialog.dart';
import 'selection_fournisseur.dart';
import 'montants.dart';
import 'prix_achat.dart';
import 'heure_cameroun.dart';
import 'reimpression_etiquettes.dart';
import 'publicites.dart';
import 'livreur.dart';
import 'configuration_page.dart';
import 'promotions.dart';
import 'employes_page.dart';
import 'groupes.dart';
import 'xlsx_import.dart';

int _entier(Object? valeur) => valeur is num ? valeur.toInt() : 0;

class ProprietairePage extends StatefulWidget {
  const ProprietairePage({
    super.key,
    this.reconnaissance,
    this.cleCadre,
    this.integreAuCadre = false,
  });

  final ReconnaissancePhoto? reconnaissance;
  final GlobalKey<ScaffoldState>? cleCadre;
  final bool integreAuCadre;
  @override
  State<ProprietairePage> createState() => _P();
}

class _P extends State<ProprietairePage> with WidgetsBindingObserver {
  bool get _dansCadre => widget.integreAuCadre || widget.cleCadre != null;
  String filtre = 'TOUS', rech = '';
  bool enLigne = true;
  bool synchronisationEnCours = false;
  String _rechercheAlertes = '';
  bool notificationsEnCours = false;
  int commandesFournisseursEnAttente = 0;
  int livraisonsEnAttente = 0;
  Map<String, int> _nombresPhotos = {};
  StreamSubscription<List<ConnectivityResult>>? _connectivite;
  Timer? _suiviObjectifTimer;
  Timer? _notificationsTimer;
  Timer? _actualisationJourTimer;
  final ScrollController _dashboardScrollController = ScrollController();
  final GlobalKey _employesSectionKey = GlobalKey();
  String derniereSynchro = '29/11/2026 - 14:32';
  int navIndex = 0; // 0=Dashboard, 1=Statistiques, 2=Employes

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_actualiserNotifications());
    if (Donnees.produits.isNotEmpty) unawaited(_chargerNombresPhotos());
    _programmerSuiviObjectif();
    _programmerActualisationJour();
    _notificationsTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(verifierNotificationsTelephone()),
    );
    _connectivite = Connectivity().onConnectivityChanged.listen((resultats) {
      if (resultats.any((resultat) => resultat != ConnectivityResult.none)) {
        unawaited(_actualiserNotifications());
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_connectivite?.cancel());
    _suiviObjectifTimer?.cancel();
    _notificationsTimer?.cancel();
    _actualisationJourTimer?.cancel();
    _dashboardScrollController.dispose();
    super.dispose();
  }

  void _programmerSuiviObjectif() {
    final maintenant = DateTime.now();
    final prochainJour = debutJourCameroun(
      maintenant,
    ).add(const Duration(days: 1, minutes: 1));
    _suiviObjectifTimer = Timer(prochainJour.difference(maintenant), () {
      if (!mounted) return;
      unawaited(_actualiserNotifications());
      _programmerSuiviObjectif();
    });
  }

  void _programmerActualisationJour() {
    _actualisationJourTimer?.cancel();
    final maintenant = DateTime.now();
    final prochainJour = debutJourCameroun(
      maintenant,
    ).add(const Duration(days: 1));
    _actualisationJourTimer = Timer(prochainJour.difference(maintenant), () {
      if (!mounted) return;
      setState(() {});
      _programmerActualisationJour();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      setState(() {});
      _programmerActualisationJour();
      unawaited(_actualiserNotifications());
    }
  }

  Future<void> _actualiserNotifications() async {
    if (notificationsEnCours) return;
    notificationsEnCours = true;
    try {
      final commandesFournisseurs = await Supa.getCommandesFournisseurs();
      final livraisons = await Supa.getCommandesVente();
      await notifierNouveauxCodesBarres();
      await synchroniserObjectifEtNotifier();
      if (!mounted) return;
      setState(() {
        commandesFournisseursEnAttente = commandesFournisseurs
            .where(
              (commande) =>
                  commande['statut'] == 'EN_ATTENTE' ||
                  commande['statut'] == 'PARTIELLE',
            )
            .length;
        livraisonsEnAttente = livraisons
            .where(
              (commande) =>
                  commande['statut'] == 'EN_ATTENTE' ||
                  commande['statut'] == 'EN_LIVRAISON' ||
                  commande['statut'] == 'A_VALIDER',
            )
            .length;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de synchroniser les notifications : ${texteErreur(error)}',
            ),
          ),
        );
      }
    } finally {
      notificationsEnCours = false;
    }
  }

  Future<void> _chargerNombresPhotos() async {
    try {
      final nombres = await Supa.getNombresPhotosArticles();
      if (mounted) setState(() => _nombresPhotos = nombres);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Compteurs de photos indisponibles : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> nouvelleCommandeVente() async {
    final enregistrer = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const NouvelleCommandeVentePage(role: 'PROPRIETAIRE'),
      ),
    );
    if (enregistrer == true && mounted) {
      await ouvrirCommandesVente();
    }
  }

  Future<void> ouvrirCommandesVente() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const CommandesVentePage(role: 'PROPRIETAIRE'),
      ),
    );
    if (mounted) await _actualiserNotifications();
  }

  int get ventesTotal {
    int s = 0;
    for (var v in ventesProduitsDuJour(Donnees.ventesJour)) {
      s += _entier(v['total']);
    }
    return s;
  }

  int get coutTotal {
    int s = 0;
    for (var v in ventesProduitsDuJour(Donnees.ventesJour)) {
      s += _entier(v['cout']);
    }
    return s;
  }

  int get depensesTotal {
    int s = 0;
    for (var d in depensesValideesDuJour(Donnees.depenses)) {
      s += _entier(d['montant']);
    }
    return s;
  }

  int get fraisLivraisonTotal => fraisLivraisonDuJour(
    Donnees.ventesJour,
  ).fold<int>(0, (total, vente) => total + _entier(vente['total']));

  int get profitJour => ventesTotal - coutTotal;
  int get recompensesTotal => recompensesValideesDuJour(Donnees.depenses);
  int get beneficeNetJour => profitJour - depensesTotal + recompensesTotal;
  double get marge => ventesTotal == 0 ? 0 : profitJour / ventesTotal * 100;
  int get caMoisActuel =>
      Donnees.caMois.isEmpty ? 0 : _entier(Donnees.caMois.last['ca']);
  int get caMoisPrec => Donnees.caMois.length < 2
      ? 0
      : _entier(Donnees.caMois[Donnees.caMois.length - 2]['ca']);
  double get evolMois =>
      caMoisPrec == 0 ? 0 : (caMoisActuel - caMoisPrec) / caMoisPrec * 100;
  int get beneficeMois {
    final maintenant = heureCameroun(DateTime.now());
    final ventesDuMois = Donnees.ventesJour
        .where((vente) {
          final instant = DateTime.tryParse(
            (vente['date_comptable'] ?? vente['created_at'])?.toString() ?? '',
          );
          final date = instant == null ? null : heureCameroun(instant);
          return vente['is_delivery_fee'] != true &&
              date != null &&
              date.year == maintenant.year &&
              date.month == maintenant.month;
        })
        .fold<int>(0, (total, vente) => total + _entier(vente['total']));
    return ventesDuMois - (depensesTotal - recompensesTotal) * 30;
  }

  String get topProduit {
    final ventes = ventesProduitsDuJour(Donnees.ventesJour);
    if (ventes.isEmpty) return 'Aucune vente';
    Map<String, int> q = {}, ca = {};
    for (var v in ventes) {
      String p = v['produit'];
      q[p] = (q[p] ?? 0) + _entier(v['qte']);
      ca[p] = (ca[p] ?? 0) + _entier(v['total']);
    }
    String top = q.entries.reduce((a, b) => a.value > b.value ? a : b).key;
    return '$top - ${q[top]} ventes - ${ca[top]} FCFA';
  }

  String get topClient {
    final ventes = ventesProduitsDuJour(Donnees.ventesJour);
    if (ventes.isEmpty) return 'Aucun client';
    Map<String, int> nb = {}, tot = {};
    for (var v in ventes) {
      String c = v['client'];
      nb[c] = (nb[c] ?? 0) + 1;
      tot[c] = (tot[c] ?? 0) + _entier(v['total']);
    }
    String top = tot.entries.reduce((a, b) => a.value > b.value ? a : b).key;
    return '$top - ${nb[top]} achats - ${tot[top]} FCFA';
  }

  Future<void> sync() async {
    if (synchronisationEnCours) return;
    setState(() => synchronisationEnCours = true);
    try {
      Donnees.produits = await Supa.getArticles();
      await _chargerNombresPhotos();
      Donnees.ventesJour = await Supa.getVentes();
      Donnees.depenses = await Supa.getDepenses();
      Donnees.approvisionnements = await Supa.getApprovisionnements();
      GestionEmployes.liste = await Supa.getEmployes();
      try {
        _libellesGroupes = {
          for (final g in await Supa.getGroupes())
            g['id'].toString(): g['label'].toString(),
        };
      } catch (_) {}

      await actualiserCaNet();

      await _actualiserNotifications();
      if (!mounted) return;
      setState(() {
        enLigne = true;
        derniereSynchro = 'Maintenant';
        synchronisationEnCours = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Synchronisation reussie !'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        enLigne = false;
        synchronisationEnCours = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Synchronisation impossible : ${texteErreur(error)}'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void depense() => unawaited(_ajouterDepense());

  Future<void> _ajouterDepense() async {
    final saisie = await saisirNouvelleDepense(
      context,
      autoriserRecompense: true,
    );
    if (saisie == null) return;
    try {
      await Supa.ajouterDepense(
        saisie.libelle,
        saisie.montant,
        saisie.modeRetrait,
        description: saisie.description,
        recompensee: saisie.recompensee,
      );
      Donnees.depenses = await Supa.getDepenses();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dépense enregistrée et validée.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer la dépense : ${texteErreur(error)}',
          ),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> appro() async {
    await _approvisionner();
  }

  Future<void> _approvisionner({Produit? produitInitial}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ApprovisionnementPage(
          role: 'Propriétaire',
          produitInitial: produitInitial,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    await _actualiserNotifications();
  }

  Future<void> creerArticle() async {
    final formulaire = GlobalKey<FormState>();
    final code = TextEditingController();
    final description = TextEditingController();
    final prixAchat = TextEditingController();
    final photos = <({XFile fichier, Uint8List octets})>[];

    try {
      final fournisseurs = await Supa.getFournisseursDetails();
      final taux = await Supa.getTauxChangeUsd();
      if (!mounted) return;
      if (fournisseurs.isEmpty) {
        throw StateError('Aucun fournisseur actif n’est disponible.');
      }
      if (taux == null) {
        throw StateError(
          'Définissez le taux global USD/FCFA avant de saisir un prix.',
        );
      }
      var fournisseurChoisi = fournisseurParDefaut(fournisseurs)!;
      var analyseEnCours = false;
      var selectionPhotosEnCours = false;
      double? progressionAnalyse;
      String? erreurAnalyse;
      String? erreurPhotos;
      final reconnaissance = widget.reconnaissance ?? ReconnaissancePhoto();
      final navigator = Navigator.of(context);
      final route = DialogRoute<Map<String, Object?>>(
        context: context,
        barrierDismissible: false,
        themes: InheritedTheme.capture(from: context, to: navigator.context),
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('Créer un article'),
            content: AbsorbPointer(
              absorbing: analyseEnCours,
              child: SizedBox(
                width: 420,
                child: Form(
                  key: formulaire,
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        TextFormField(
                          controller: code,
                          decoration: InputDecoration(
                            labelText: 'Code-barres',
                            hintText:
                                'Laisser vide pour générer un code unique',
                            suffixIcon: IconButton(
                              onPressed: () => genererCodeBarres(code),
                              tooltip: 'Générer un code-barres',
                              icon: const Icon(Icons.qr_code),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            if (photos.isNotEmpty)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: Image.memory(
                                  photos.first.octets,
                                  width: 64,
                                  height: 64,
                                  fit: BoxFit.cover,
                                ),
                              )
                            else
                              const ArticleImage(chemin: null, taille: 64),
                            const SizedBox(width: 12),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: selectionPhotosEnCours
                                    ? null
                                    : () async {
                                        setDialogState(() {
                                          selectionPhotosEnCours = true;
                                          erreurPhotos = null;
                                        });
                                        try {
                                          final fichiers = await ImagePicker()
                                              .pickMultiImage(
                                                imageQuality: 85,
                                                maxWidth: 1400,
                                                requestFullMetadata: false,
                                              );
                                          final selection =
                                              <
                                                ({
                                                  XFile fichier,
                                                  Uint8List octets,
                                                })
                                              >[];
                                          for (final fichier in fichiers) {
                                            final extension = fichier.name
                                                .split('.')
                                                .last
                                                .toLowerCase();
                                            if (!const {
                                              'jpg',
                                              'jpeg',
                                              'png',
                                              'webp',
                                            }.contains(extension)) {
                                              throw FormatException(
                                                '« ${fichier.name} » : choisissez des images JPEG, PNG ou WebP.',
                                              );
                                            }
                                            selection.add((
                                              fichier: fichier,
                                              octets: await fichier
                                                  .readAsBytes(),
                                            ));
                                          }
                                          if (!dialogContext.mounted) return;
                                          setDialogState(
                                            () => photos.addAll(selection),
                                          );
                                        } catch (error) {
                                          if (!dialogContext.mounted) return;
                                          setDialogState(
                                            () => erreurPhotos =
                                                'Impossible de sélectionner les photos : ${texteErreur(error)}',
                                          );
                                        } finally {
                                          if (dialogContext.mounted) {
                                            setDialogState(
                                              () => selectionPhotosEnCours =
                                                  false,
                                            );
                                          }
                                        }
                                      },
                                icon: const Icon(Icons.image_outlined),
                                label: const Text('Photo (facultative)'),
                              ),
                            ),
                          ],
                        ),
                        if (photos.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(
                              '${photos.length} photo(s) sélectionnée(s) · La première est principale',
                            ),
                          ),
                          Wrap(
                            spacing: 8,
                            children: [
                              for (
                                var index = 0;
                                index < photos.length;
                                index++
                              )
                                Stack(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.all(8),
                                      child: Image.memory(
                                        photos[index].octets,
                                        width: 56,
                                        height: 56,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                    Positioned(
                                      right: 0,
                                      top: 0,
                                      child: IconButton.filledTonal(
                                        tooltip:
                                            'Retirer la photo ${index + 1}',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: () => setDialogState(
                                          () => photos.removeAt(index),
                                        ),
                                        icon: const Icon(Icons.close, size: 16),
                                      ),
                                    ),
                                  ],
                                ),
                            ],
                          ),
                        ],
                        if (erreurPhotos != null)
                          Text(
                            erreurPhotos!,
                            style: TextStyle(color: Colors.red.shade800),
                          ),
                        TextFormField(
                          controller: description,
                          decoration: const InputDecoration(
                            labelText: 'Description de l’article',
                          ),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                              ? 'La description est obligatoire'
                              : null,
                        ),
                        DropdownButtonFormField<String>(
                          initialValue: fournisseurChoisi['id'].toString(),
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
                          onChanged: (value) {
                            if (value != null) {
                              setDialogState(() {
                                fournisseurChoisi = fournisseurs.firstWhere(
                                  (fournisseur) =>
                                      fournisseur['id'].toString() == value,
                                );
                                prixAchat.clear();
                              });
                            }
                          },
                          validator: (value) => value == null
                              ? 'Sélectionne un fournisseur'
                              : null,
                        ),
                        TextFormField(
                          controller: prixAchat,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText:
                                'Prix d’achat (${fournisseurChoisi['localisation'] == 'ETRANGER' ? 'USD' : 'FCFA'})',
                            helperText:
                                fournisseurChoisi['localisation'] == null
                                ? 'Localisation inconnue : prix saisi en FCFA.'
                                : null,
                          ),
                          validator: (value) => validerPrixFournisseur(
                            value,
                            fournisseurChoisi['localisation']?.toString(),
                          ),
                        ),
                        if (erreurAnalyse != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: Text(
                              erreurAnalyse!,
                              style: TextStyle(color: Colors.red.shade800),
                            ),
                          ),
                        if (analyseEnCours)
                          Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: LinearProgressIndicator(
                              value: progressionAnalyse,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: analyseEnCours || selectionPhotosEnCours
                    ? null
                    : () async {
                        if (!formulaire.currentState!.validate()) return;
                        setDialogState(() {
                          analyseEnCours = true;
                          progressionAnalyse = null;
                          erreurAnalyse = null;
                        });
                        try {
                          final actifs = await Supa.getArticlesStock(
                            archives: false,
                          );
                          final archives = await Supa.getArticlesStock(
                            archives: true,
                          );
                          final catalogueActif = actifs
                              .map((a) => a.produit)
                              .toList();
                          final catalogueArchive = archives
                              .map((a) => a.produit)
                              .toList();
                          ResultatReconnaissancePhoto? resultatPhoto;
                          if (photos.isNotEmpty &&
                              [
                                ...catalogueActif,
                                ...catalogueArchive,
                              ].any((p) => p.imageUrl?.isNotEmpty == true)) {
                            resultatPhoto = await reconnaissance.rechercher(
                              photos.first.octets,
                              [...catalogueActif, ...catalogueArchive],
                              limite: null,
                              progression: (fait, total) {
                                if (dialogContext.mounted && total > 0) {
                                  setDialogState(
                                    () => progressionAnalyse = fait / total,
                                  );
                                }
                              },
                            );
                          }
                          if (!dialogContext.mounted) return;
                          final correspondances = trouverDoublonsArticles(
                            nom: description.text,
                            actifs: catalogueActif,
                            archives: catalogueArchive,
                            photos: resultatPhoto?.propositions ?? const [],
                          );
                          final indisponibles = photos.isEmpty
                              ? 0
                              : resultatPhoto?.imagesIndisponibles ??
                                    catalogueActif.length +
                                        catalogueArchive.length;
                          if (correspondances.isNotEmpty || indisponibles > 0) {
                            final continuer =
                                await confirmerCreationMalgreDoublons(
                                  dialogContext,
                                  correspondances,
                                  imagesIndisponibles: indisponibles,
                                );
                            if (!dialogContext.mounted) return;
                            if (!continuer) {
                              Navigator.pop(dialogContext);
                              return;
                            }
                          }
                          if (!dialogContext.mounted) return;
                          Navigator.pop(dialogContext, {
                            'code': code.text.trim(),
                            'description': description.text.trim(),
                            'prixAchat': prixAchat.text.trim(),
                            'fournisseurId': fournisseurChoisi['id'].toString(),
                            'localisation': fournisseurChoisi['localisation'],
                            'photos': photos
                                .map((photo) => photo.fichier)
                                .toList(),
                          });
                        } catch (error) {
                          if (!dialogContext.mounted) return;
                          setDialogState(
                            () => erreurAnalyse =
                                'Impossible de vérifier les doublons : ${texteErreur(error)}',
                          );
                        } finally {
                          if (dialogContext.mounted) {
                            setDialogState(() => analyseEnCours = false);
                          }
                        }
                      },
                child: analyseEnCours
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('ENREGISTRER'),
              ),
            ],
          ),
        ),
      );
      final valeurs = await navigator.push(route);
      await route.completed;
      if (!mounted) return;
      if (valeurs == null) return;

      var article = await Supa.creerArticle(
        code: valeurs['code']! as String,
        description: valeurs['description']! as String,
        montant: normaliserDecimal(
          valeurs['prixAchat']! as String,
          positif: false,
        )!,
        fournisseurId: valeurs['fournisseurId']! as String,
        localisation: valeurs['localisation'] as String?,
        taux: taux,
      );
      final images = valeurs['photos']! as List<XFile>;
      var nombrePhotos = 0;
      String? cheminEnCours;
      String? erreurEnregistrementPhotos;
      try {
        for (final image in images) {
          cheminEnCours = nouveauCheminPhotoGalerie('jpg');
          final contenu = await compute(
            preparerPhotoCatalogue,
            await image.readAsBytes(),
          );
          await Supa.televerserImageCatalogue(
            chemin: cheminEnCours,
            contenu: contenu,
          );
          article.imageUrl = await Supa.gererPhotoArticle(
            code: article.code,
            chemin: cheminEnCours,
            action: 'ajouter',
          );
          nombrePhotos++;
          cheminEnCours = null;
        }
      } catch (error) {
        erreurEnregistrementPhotos =
            'Article créé : $nombrePhotos/${images.length} photo(s) confirmée(s). '
            'Impossible de terminer l’ajout : ${texteErreur(error)}. '
            'Vérifiez la galerie avant de réessayer'
            '${cheminEnCours == null ? '.' : ' (fichier : $cheminEnCours).'}';
      }
      if (!mounted) return;
      setState(() => Donnees.produits.insert(0, article));
      unawaited(_chargerNombresPhotos());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            erreurEnregistrementPhotos ??
                'Article enregistré avec un code-barres unique.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de créer l’article : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      code.dispose();
      description.dispose();
      prixAchat.dispose();
    }
  }

  Future<void> importerArticlesExcel() async {
    try {
      final selection = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
      );
      if (selection == null) return;
      final bytes = await selection.readAsBytes();
      if (bytes.isEmpty) {
        throw StateError('Le fichier Excel est vide ou illisible.');
      }

      var produits = lireProduitsExcel(bytes, devise: null);
      final imagesTeleversees = <String>[];
      var importEnregistre = false;
      var importEnvoye = false;
      try {
        final fournisseurs = await Supa.getFournisseursDetails();
        if (!mounted) return;
        if (fournisseurs.isEmpty) {
          throw StateError(
            'Aucun fournisseur actif. Ajoutez un fournisseur avant l’import.',
          );
        }
        final tauxActuel = await Supa.getTauxChangeUsd();
        if (!mounted) return;
        final selectionImport =
            await showDialog<({String fournisseurId, String taux})>(
              context: context,
              builder: (_) => ImportFournisseurDialog(
                fournisseurs: fournisseurs,
                nombreArticles: produits.length,
                nombreImages: produits.where((p) => p.image != null).length,
                tauxInitial: tauxActuel,
              ),
            );
        if (selectionImport == null || !mounted) return;
        final fournisseur = fournisseurs.firstWhere(
          (element) =>
              element['id'].toString() == selectionImport.fournisseurId,
        );
        final localisation = fournisseur['localisation']?.toString();
        produits = lireProduitsExcel(
          bytes,
          devise: localisation == 'ETRANGER' ? 'USD' : 'FCFA',
        );

        final lignes = <Map<String, dynamic>>[];
        final codesUtilises = Donnees.produits.map((p) => p.code).toSet();
        for (final produit in produits) {
          var code = _nouveauCodeBarres();
          while (!codesUtilises.add(code)) {
            code = _nouveauCodeBarres();
          }
          String? imageUrl;
          if (produit.image != null && produit.extensionImage != null) {
            final codeFichier = code;
            final chemin =
                'articles/import/${codeFichier}_${DateTime.now().microsecondsSinceEpoch}.jpg';
            final contenu = await compute(
              preparerPhotoCatalogue,
              produit.image!,
            );
            await Supa.televerserImageCatalogue(
              chemin: chemin,
              contenu: contenu,
            );
            imagesTeleversees.add(chemin);
            imageUrl = chemin;
          }
          lignes.add({
            'code': code,
            'nom': produit.nom,
            'quantite': produit.quantite,
            'prix_montant': produit.prixAchatUsd,
            'image_url': imageUrl,
          });
        }

        importEnvoye = true;
        final nombre = await Supa.importerArticles(
          lignes,
          fournisseurId: selectionImport.fournisseurId,
          taux: selectionImport.taux,
          localisation: localisation,
        );
        importEnregistre = true;
        try {
          Donnees.produits = await Supa.getArticles();
          if (mounted) setState(() {});
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '$nombre article(s) importé(s) avec succès, ${imagesTeleversees.length} image(s) enregistrée(s).',
              ),
              backgroundColor: vertC,
            ),
          );
        } catch (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '$nombre article(s) importé(s), mais la liste n’a pas pu être actualisée : ${texteErreur(error)}',
              ),
            ),
          );
        }
      } catch (error) {
        final erreursNettoyage = <String>[];
        if (!importEnregistre && !importEnvoye) {
          for (final chemin in imagesTeleversees) {
            try {
              await Supa.supprimerImage(chemin);
            } catch (erreur) {
              erreursNettoyage.add('$chemin : $erreur');
            }
          }
        }
        if (!mounted) return;
        final detailNettoyage = importEnvoye && !importEnregistre
            ? '\nLe résultat est incertain. Vérifiez les articles avant de réessayer ; les photos ont été conservées.'
            : erreursNettoyage.isEmpty
            ? ''
            : '\nNettoyage incomplet : ${erreursNettoyage.join('; ')}';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Import Excel impossible : ${texteErreur(error)}$detailNettoyage',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de lire le fichier Excel : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> modifierArticle(Produit article) async {
    final formulaire = GlobalKey<FormState>();
    final nom = TextEditingController(text: article.nom);
    final prixAchat = TextEditingController();
    final prixVente = TextEditingController(text: '${article.prixVente}');
    try {
      final taux = await Supa.getTauxChangeUsd();
      final fournisseurs = await Supa.getFournisseursDetails();
      final associations = await Supa.getFournisseursArticlesSimulation();
      if (!mounted) return;
      if (taux == null) {
        throw StateError(
          'Définissez le taux global USD/FCFA avant de saisir un prix.',
        );
      }
      String? fournisseurInitial;
      for (final association in associations) {
        if (association['code']?.toString() == article.code) {
          fournisseurInitial = association['fournisseur_id']?.toString();
          break;
        }
      }
      String? fournisseurId = fournisseurInitial;
      Map<String, dynamic>? fournisseurChoisi;
      for (final fournisseur in fournisseurs) {
        if (fournisseur['id'].toString() == fournisseurId) {
          fournisseurChoisi = fournisseur;
          break;
        }
      }
      if (fournisseurInitial != null && fournisseurChoisi == null) {
        fournisseurId = null;
      }
      final etranger = fournisseurChoisi?['localisation'] == 'ETRANGER';
      prixAchat.text = etranger
          ? (article.prixAchatUsd == null
                ? ''
                : formaterUsd(article.prixAchatUsd!))
          : '${article.prixAchat}';
      final navigator = Navigator.of(context);
      final route = DialogRoute<Map<String, Object?>>(
        context: context,
        themes: InheritedTheme.capture(from: context, to: navigator.context),
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text('Modifier ${article.nom}'),
            content: SizedBox(
              width: 420,
              child: Form(
                key: formulaire,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: nom,
                        decoration: const InputDecoration(
                          labelText: 'Nom / description',
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'Le nom est obligatoire'
                            : null,
                      ),
                      DropdownButtonFormField<String>(
                        initialValue: fournisseurId,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Fournisseur',
                        ),
                        hint: Text(
                          fournisseurInitial == null
                              ? 'Aucun fournisseur'
                              : 'Sélectionnez un fournisseur actif',
                        ),
                        items: fournisseurs
                            .map(
                              (fournisseur) => DropdownMenuItem<String>(
                                value: fournisseur['id'].toString(),
                                child: Text(fournisseur['nom'].toString()),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value == null) return;
                          setDialogState(() {
                            final ancienneLocalisation =
                                fournisseurChoisi?['localisation']
                                    ?.toString() ??
                                (fournisseurId == fournisseurInitial
                                    ? article.localisationFournisseur
                                    : null);
                            fournisseurId = value;
                            fournisseurChoisi = fournisseurs.firstWhere(
                              (fournisseur) =>
                                  fournisseur['id'].toString() == value,
                            );
                            if (ancienneLocalisation !=
                                fournisseurChoisi?['localisation']
                                    ?.toString()) {
                              prixAchat.clear();
                            }
                          });
                        },
                        validator: (value) =>
                            fournisseurInitial != null && value == null
                            ? 'Sélectionnez un fournisseur actif'
                            : null,
                      ),
                      TextFormField(
                        controller: prixAchat,
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                        ),
                        decoration: InputDecoration(
                          labelText:
                              'Prix d’achat (${fournisseurChoisi?['localisation'] == 'ETRANGER' ? 'USD' : 'FCFA'})',
                          helperText:
                              fournisseurId == fournisseurInitial &&
                                  etranger &&
                                  article.prixAchatUsd == null
                              ? 'Prix USD manquant ; prix existant : ${article.prixAchat} FCFA. Saisissez le prix USD.'
                              : fournisseurChoisi?['localisation'] == null
                              ? 'Localisation inconnue : prix saisi en FCFA.'
                              : null,
                        ),
                        validator: (value) => validerPrixFournisseur(
                          value,
                          fournisseurChoisi?['localisation']?.toString(),
                        ),
                      ),
                      TextFormField(
                        controller: prixVente,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Prix de vente par défaut (FCFA)',
                        ),
                        validator: (value) =>
                            _validerEntierNonNegatif(value, 'Le prix de vente'),
                      ),
                      const SizedBox(height: 12),
                      ArticleImage(
                        chemin: article.imageUrl,
                        code: article.code,
                        taille: 64,
                      ),
                      const Text('Gérez les photos depuis Articles & stock.'),
                    ],
                  ),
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
                  if (!formulaire.currentState!.validate()) return;
                  Navigator.pop(dialogContext, {
                    'nom': nom.text.trim(),
                    'prixAchat': prixAchat.text.trim(),
                    'prixVente': prixVente.text.trim(),
                    'fournisseurId': fournisseurId,
                    'localisation': fournisseurChoisi?['localisation'],
                  });
                },
                child: const Text('ENREGISTRER'),
              ),
            ],
          ),
        ),
      );
      final valeurs = await navigator.push(route);
      await route.completed;
      if (!mounted) return;
      if (valeurs == null) return;

      final articleModifie = await Supa.modifierArticleFournisseur(
        code: article.code,
        nom: valeurs['nom']! as String,
        montant: normaliserDecimal(
          valeurs['prixAchat']! as String,
          positif: false,
        )!,
        prixVente: int.parse(valeurs['prixVente']! as String),
        fournisseurId: valeurs['fournisseurId'] as String?,
        fournisseurIdAttendu: fournisseurInitial,
        localisation: valeurs['localisation'] as String?,
        taux: taux,
      );
      if (!mounted) return;
      setState(() {
        final index = Donnees.produits.indexWhere(
          (element) => element.code == article.code,
        );
        if (index >= 0) Donnees.produits[index] = articleModifie;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier l’article : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      nom.dispose();
      prixAchat.dispose();
      prixVente.dispose();
    }
  }

  String? _validerEntierNonNegatif(String? valeur, String champ) {
    final nombre = int.tryParse(valeur?.trim() ?? '');
    if (nombre == null || nombre < 0) {
      return '$champ doit être un nombre positif ou nul';
    }
    return null;
  }

  String _nouveauCodeBarres() {
    final random = Random.secure();
    final chiffres = List.generate(12, (_) => random.nextInt(10));
    final somme = chiffres.indexed.fold<int>(
      0,
      (total, chiffre) => total + chiffre.$2 * (chiffre.$1.isOdd ? 3 : 1),
    );
    final cle = (10 - somme % 10) % 10;
    return '${chiffres.join()}$cle';
  }

  void genererCodeBarres(TextEditingController code) {
    code.text = _nouveauCodeBarres();
  }

  Future<void> _ouvrirConfiguration() async {
    if (_dansCadre) Navigator.of(context, rootNavigator: true).pop();
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const ConfigurationPage()),
    );
  }

  Future<void> _ouvrirSimulationObjectif() async {
    final navigator = Navigator.of(context);
    if (_dansCadre) {
      Navigator.of(context, rootNavigator: true).pop();
    } else {
      navigator.pop();
    }
    await navigator.push(
      MaterialPageRoute<void>(builder: (_) => const SimulationObjectifPage()),
    );
  }

  Future<void> ouvrirMenuAdmin(String entree) async {
    Navigator.of(context, rootNavigator: _dansCadre).pop();
    switch (entree) {
      case 'Tableau de bord':
        if (_dansCadre && ModalRoute.of(context)?.isCurrent == false) {
          await Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const ProprietairePage(integreAuCadre: true),
            ),
          );
        } else {
          onNavTap(0);
        }
        return;
      case 'Articles & stock':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ArticlesStockPage(
              role: 'PROPRIETAIRE',
              onCreateArticle: creerArticle,
              onImportProducts: importerArticlesExcel,
              onEditArticle: modifierArticle,
            ),
          ),
        );
        if (mounted) await _chargerNombresPhotos();
        return;
      case 'Fournisseurs':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const FournisseursPage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Réimprimer étiquette':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                const ReimpressionEtiquettesPage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Publicité':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const PublicitesPage()),
        );
        return;
      case 'Historique des livraisons':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const LivreurPage(
              role: 'PROPRIETAIRE',
              afficherActionsCompte: false,
            ),
          ),
        );
        return;
      case 'Ventes du jour':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                VentesJourPage(role: 'PROPRIETAIRE', onRapport: rapport),
          ),
        );
        return;
      case 'Dépenses':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const DepensesJourPage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Vendre':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const VendeusePage(
              role: 'PROPRIETAIRE',
              afficherActionsCompte: false,
            ),
          ),
        );
        return;
      case 'Mes catalogues':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const BrouillonsVentePage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Approvisionner le stock':
        appro();
        return;
      case 'Commandes fournisseurs':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                const CommandesFournisseurPage(role: 'PROPRIETAIRE'),
          ),
        );
        if (mounted) await _actualiserNotifications();
        return;
      case 'Commandes de vente':
        await ouvrirCommandesVente();
        return;
      case 'Simulation d\'objectif':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const SimulationObjectifPage()),
        );
        return;
      case 'Statistiques':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const StatistiquesPage()),
        );
        if (mounted) setState(() {});
        return;
      case 'Promotions':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const PromotionsPage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Créer un profil / Utilisateurs':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => PageEmployes(
              employes: () => GestionEmployes.liste,
              libellesGroupes: () => _libellesGroupes,
              onNouveau: () => employe(null),
              onModifier: employe,
              onAction: _actionEmploye,
            ),
          ),
        );
        return;
      case 'Groupe':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const GroupesPage()),
        );
        try {
          final groupes = await Supa.getGroupes();
          if (mounted) {
            setState(
              () => _libellesGroupes = {
                for (final g in groupes)
                  g['id'].toString(): g['label'].toString(),
              },
            );
          }
        } catch (_) {}
        return;
      case 'Validation des ventes':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const VentesDirectesPage()),
        );
        return;
      case 'Taux USD et coefficient de vente':
        await actualiserPrixArticles(
          context,
          onMiseAJour: () {
            if (mounted) setState(() {});
          },
        );
        return;
      case 'Dimensions Etiquettes':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => const DimensionsEtiquettesPageSimple(),
          ),
        );
        return;
      default:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$entree sera disponible dans une prochaine mise à jour.',
            ),
          ),
        );
    }
  }

  void rapport() {
    showDialog(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('RAPPORT DU JOUR'),
        content: Text(
          'Ventes produits : $ventesTotal FCFA\nFrais de livraison (livreur) : $fraisLivraisonTotal FCFA\nCout : $coutTotal FCFA\nProfit : $profitJour FCFA\nDepenses : $depensesTotal FCFA\nRécompenses : $recompensesTotal FCFA\nBenefice Net : $beneficeNetJour FCFA\nNb ventes : ${ventesProduitsDuJour(Donnees.ventesJour).length}',
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('FERMER'),
          ),
        ],
      ),
    );
  }

  Future<void> envoyerLienReinitialisation(Employe personne) async {
    if (personne.email.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Aucune adresse e-mail n’est enregistrée pour cet employé.',
          ),
        ),
      );
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Réinitialiser le mot de passe'),
        content: Text(
          'Choisis comment transmettre le lien à ${personne.prenom}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, 'email'),
            child: const Text('PAR E-MAIL'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'partager'),
            child: const Text('WHATSAPP / AUTRE'),
          ),
        ],
      ),
    );
    if (action == null) return;
    try {
      if (action == 'email') {
        await Supa.demanderLienReinitialisation(personne.email);
      } else {
        final lien = await Supa.creerLienReinitialisationEmploye(personne.id);
        await SharePlus.instance.share(
          ShareParams(
            title: 'Réinitialisation du mot de passe DIVINA LLC',
            text:
                'Bonjour ${personne.prenom}, voici ton lien sécurisé à usage unique pour choisir un nouveau mot de passe :\n$lien',
          ),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            action == 'email'
                ? 'Lien de réinitialisation envoyé à ${personne.email}.'
                : 'Le lien sécurisé est prêt à être partagé.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’envoyer le lien : ${texteErreur(error)}'),
        ),
      );
    }
  }

  Future<void> gererQualificationLivraison(Employe personne) async {
    try {
      final qualification = await Supa.getQualificationLivraison(personne.id);
      if (!mounted) return;
      final suspendu = qualification['suspendu'] == true;
      final reactiver = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Livraisons · ${personne.prenom}'),
          content: Text(
            'Rejets depuis la dernière réactivation : ${qualification['rejets']}.\n'
            '${suspendu ? 'Accès aux livraisons suspendu.' : 'Accès aux livraisons autorisé.'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('FERMER'),
            ),
            if (suspendu)
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('RÉACTIVER LES LIVRAISONS'),
              ),
          ],
        ),
      );
      if (reactiver != true) return;
      await Supa.reactiverQualificationLivraison(personne.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Accès aux livraisons réactivé.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de gérer les livraisons : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Map<String, String> _libellesGroupes = {};
  String? _groupeEmployes;

  Future<void> _actionEmploye(String action, Employe personne) async {
    if (action == 'modifier') {
      await employe(personne);
    } else if (action == 'livraisons') {
      await gererQualificationLivraison(personne);
    } else if (action == 'basculer_acces') {
      final ancien = personne.actif;
      personne.actif = !ancien;
      try {
        await Supa.modifierEmploye(personne);
      } catch (error) {
        personne.actif = ancien;
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Impossible de modifier l’accès : ')),
        );
      }
      if (!mounted) return;
      setState(() {});
    } else {
      await envoyerLienReinitialisation(personne);
    }
  }

  Future<void> employe(Employe? e) async {
    List<Map<String, dynamic>> groupes = [];
    try {
      groupes = await Supa.getGroupes();
    } catch (_) {}
    if (!mounted) return;
    String? groupeId = e?.groupeId;
    if (!groupes.any((g) => g['id'].toString() == groupeId)) groupeId = null;
    final pr = TextEditingController(text: e?.prenom ?? '');
    final id = TextEditingController(text: e?.nom ?? '');
    final email = TextEditingController(text: e?.email ?? '');
    String role = e?.role ?? 'VENDEUR';
    String? erreurFormulaire;
    bool enregistrement = false;
    await showDialog<void>(
      context: context,
      builder: (x) => StatefulBuilder(
        builder: (x, sd) => AlertDialog(
          title: Text(e == null ? 'Nouvel Employé' : 'Modifier ${e.prenom}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (erreurFormulaire != null)
                  Text(
                    erreurFormulaire!,
                    style: TextStyle(color: Theme.of(x).colorScheme.error),
                  ),
                TextField(
                  controller: pr,
                  decoration: const InputDecoration(labelText: 'Prénom'),
                ),
                TextField(
                  controller: id,
                  decoration: const InputDecoration(labelText: 'Nom'),
                ),
                TextField(
                  controller: email,
                  enabled: e == null || e.email.isEmpty,
                  keyboardType: TextInputType.emailAddress,
                  decoration: InputDecoration(
                    labelText: 'E-mail',
                    helperText: e == null || e.email.isEmpty
                        ? 'Une invitation sera envoyée à cette adresse.'
                        : 'L’e-mail du compte Auth ne se modifie pas ici.',
                  ),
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
                    DropdownMenuItem(value: 'LIVREUR', child: Text('LIVREUR')),
                  ],
                  onChanged: (value) => sd(() {
                    role = value ?? 'VENDEUR';
                    if (role == 'PROPRIETAIRE') groupeId = null;
                  }),
                ),
                if (role != 'PROPRIETAIRE' && groupes.isNotEmpty)
                  DropdownButtonFormField<String?>(
                    key: const Key('employe-groupe'),
                    initialValue: groupeId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Groupe Entité',
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Aucun groupe'),
                      ),
                      for (final g in groupes)
                        DropdownMenuItem<String?>(
                          value: g['id'].toString(),
                          child: Text(g['label'].toString()),
                        ),
                    ],
                    onChanged: (value) => sd(() => groupeId = value),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(x),
              child: const Text('ANNULER'),
            ),
            ElevatedButton(
              onPressed: enregistrement
                  ? null
                  : () async {
                      if (pr.text.trim().isEmpty ||
                          id.text.trim().isEmpty ||
                          ((e == null || e.email.isEmpty) &&
                              email.text.trim().isEmpty)) {
                        sd(
                          () => erreurFormulaire =
                              'Prénom, nom et e-mail sont requis.',
                        );
                        return;
                      }
                      sd(() {
                        erreurFormulaire = null;
                        enregistrement = true;
                      });
                      try {
                        if (e == null) {
                          final nouvelEmploye = Employe(
                            id: '',
                            prenom: pr.text.trim(),
                            nom: id.text.trim(),
                            email: email.text.trim().toLowerCase(),
                            role: role,
                            actif: true,
                            dateEntree: heureCameroun(
                              DateTime.now(),
                            ).toIso8601String().substring(0, 10),
                          );
                          final employeInvite = await Supa.inviterEmploye(
                            nouvelEmploye,
                          );
                          if (groupeId != null) {
                            await Supa.definirGroupeEmploye(
                              employeInvite.id,
                              groupeId,
                            );
                            employeInvite.groupeId = groupeId;
                          }
                          if (!mounted) return;
                          setState(
                            () => GestionEmployes.liste.add(employeInvite),
                          );
                        } else if (e.email.isEmpty &&
                            email.text.trim().isNotEmpty) {
                          final employeInvite = await Supa.inviterEmploye(
                            Employe(
                              id: e.id,
                              prenom: pr.text.trim(),
                              nom: id.text.trim(),
                              email: email.text.trim().toLowerCase(),
                              role: role,
                              actif: e.actif,
                              dateEntree: e.dateEntree.isEmpty
                                  ? heureCameroun(
                                      DateTime.now(),
                                    ).toIso8601String().substring(0, 10)
                                  : e.dateEntree,
                            ),
                          );
                          if (groupeId != e.groupeId) {
                            await Supa.definirGroupeEmploye(
                              employeInvite.id,
                              groupeId,
                            );
                          }
                          employeInvite.groupeId = groupeId;
                          if (!mounted) return;
                          final index = GestionEmployes.liste.indexOf(e);
                          if (index >= 0) {
                            setState(
                              () =>
                                  GestionEmployes.liste[index] = employeInvite,
                            );
                          }
                        } else {
                          final modification = Employe(
                            id: e.id,
                            prenom: pr.text.trim(),
                            nom: id.text.trim(),
                            email: e.email,
                            role: role,
                            actif: e.actif,
                            dateEntree: e.dateEntree,
                          );
                          final groupeChange = groupeId != e.groupeId;
                          if (groupeChange && groupeId == null) {
                            await Supa.definirGroupeEmploye(e.id, null);
                          }
                          await Supa.modifierEmploye(modification);
                          if (groupeChange && groupeId != null) {
                            await Supa.definirGroupeEmploye(e.id, groupeId);
                          }
                          if (!mounted) return;
                          setState(() {
                            e.prenom = modification.prenom;
                            e.nom = modification.nom;
                            e.role = modification.role;
                            e.groupeId = groupeId;
                          });
                        }
                        if (!mounted || !x.mounted) return;
                        Navigator.pop(x);
                      } catch (error) {
                        debugPrint(
                          'Échec de l’enregistrement de l’employé : $error',
                        );
                        if (!mounted || !x.mounted) return;
                        sd(
                          () => erreurFormulaire =
                              'Impossible d’enregistrer ou d’inviter cet employé : ${texteErreur(error)}',
                        );
                      } finally {
                        if (mounted && x.mounted)
                          sd(() => enregistrement = false);
                      }
                    },
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
  }

  // CENTRÉ : titre + stat centrés
  Widget stat(String t, String v, Color c) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          t,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.grey, fontSize: 12),
        ),
        const SizedBox(height: 4),
        Text(
          v,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: c),
        ),
      ],
    ),
  );
  Widget titre(String t) => Center(
    child: Text(
      t,
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w900,
        color: bleuNuit,
      ),
    ),
  );

  void onNavTap(int i) {
    if (i == 1) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const StatistiquesPage()),
      ).then((_) {
        if (mounted) setState(() {});
      });
      return;
    }
    setState(() => navIndex = i);
    if (i == 0) {
      if (_dashboardScrollController.hasClients) {
        unawaited(
          _dashboardScrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeInOut,
          ),
        );
      }
      return;
    }
    if (i == 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final sectionContext = _employesSectionKey.currentContext;
        if (sectionContext == null) return;
        unawaited(
          Scrollable.ensureVisible(
            sectionContext,
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeInOut,
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ventesAujourdhui = ventesProduitsDuJour(Donnees.ventesJour);
    final depensesAujourdhui = depensesDuJour(Donnees.depenses);
    final vendeursAvecVentes = GestionEmployes.liste.where(
      (employe) =>
          employe.role == 'VENDEUR' &&
          ventesAujourdhui.any((vente) => vente['vendeuse'] == employe.prenom),
    );
    List<Employe> lf = GestionEmployes.liste
        .where(
          (e) =>
              (filtre == 'TOUS' || e.role == filtre) &&
              correspondGroupe(_groupeEmployes, e.groupeId) &&
              (rech.isEmpty ||
                  e.prenom.toLowerCase().contains(rech.toLowerCase())),
        )
        .toList();
    final toutesAlertes = Donnees.produits.where((p) => p.stock < 5).toList();
    final alertes = filtrerArticles(toutesAlertes, _rechercheAlertes);
    return Scaffold(
      key: widget.cleCadre,
      backgroundColor: fond,
      appBar: _dansCadre
          ? null
          : AppBar(
              backgroundColor: rougeC,
              foregroundColor: Colors.white,
              centerTitle: true,
              title: const Text(
                'PROPRIETAIRE - Grace - Yaounde',
                textAlign: TextAlign.center,
              ),
              actions: [
                const AvatarProfil(),
                IconButton(
                  icon: const Icon(Icons.logout),
                  tooltip: 'Déconnexion',
                  onPressed: () => fermerSession(context),
                ),
              ],
            ),
      drawer: Drawer(
        child: SafeArea(
          top: false,
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              const DrawerHeader(
                decoration: BoxDecoration(color: rougeC),
                child: Text(
                  'DIVINA LLC\nADMIN',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 22,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.dashboard),
                title: const Text('Tableau de bord'),
                onTap: () => ouvrirMenuAdmin('Tableau de bord'),
              ),
              Divider(),
              PopupMenuButton(
                onSelected: (value) => ouvrirMenuAdmin(value),
                itemBuilder: (BuildContext context) => [
                  const PopupMenuItem(
                    value: 'Vendre',
                    child: Row(
                      children: [
                        Icon(Icons.point_of_sale),
                        SizedBox(width: 8),
                        Text('Vendre'),
                      ],
                    ),
                  ),
                  if (const bool.fromEnvironment('BROUILLONS_VENTE'))
                    const PopupMenuItem(
                      value: 'Mes catalogues',
                      child: Row(
                        children: [
                          Icon(Icons.drafts_outlined),
                          SizedBox(width: 8),
                          Flexible(child: Text('Mes catalogues')),
                        ],
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'Commandes de vente',
                    child: Row(
                      children: [
                        Icon(Icons.local_shipping),
                        SizedBox(width: 8),
                        Flexible(child: Text('Commandes de vente')),
                      ],
                    ),
                  ),
                ],
                child: ListTile(
                  leading: const Icon(Icons.shopping_cart),
                  title: const Text('Vente'),
                  trailing: const Icon(Icons.arrow_right),
                ),
              ),
              PopupMenuButton(
                constraints: const BoxConstraints(minWidth: 240, maxWidth: 280),
                onSelected: (value) => ouvrirMenuAdmin(value),
                itemBuilder: (BuildContext context) => [
                  const PopupMenuItem(
                    value: 'Commandes fournisseurs',
                    child: Row(
                      children: [
                        Icon(Icons.pending_actions),
                        SizedBox(width: 8),
                        Flexible(child: Text('Commandes fournisseurs')),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'Fournisseurs',
                    child: Row(
                      children: [
                        Icon(Icons.location_city),
                        SizedBox(width: 8),
                        Text('Fournisseurs'),
                      ],
                    ),
                  ),
                ],
                child: ListTile(
                  leading: const Icon(Icons.shopping_bag),
                  title: const Text('Achat'),
                  trailing: const Icon(Icons.arrow_right),
                ),
              ),
              PopupMenuButton(
                constraints: const BoxConstraints(minWidth: 240, maxWidth: 280),
                onSelected: (value) => ouvrirMenuAdmin(value),
                itemBuilder: (BuildContext context) => [
                  const PopupMenuItem(
                    value: 'Articles & stock',
                    child: Row(
                      children: [
                        Icon(Icons.category),
                        SizedBox(width: 8),
                        Flexible(child: Text('Articles & stock')),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'Approvisionner le stock',
                    child: Row(
                      children: [
                        Icon(Icons.inventory_2),
                        SizedBox(width: 8),
                        Flexible(child: Text('Approvisionner le stock')),
                      ],
                    ),
                  ),
                ],
                child: ListTile(
                  leading: const Icon(Icons.inventory),
                  title: const Text('Stock'),
                  trailing: const Icon(Icons.arrow_right),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.local_printshop),
                title: const Text('Réimprimer étiquette'),
                onTap: () => ouvrirMenuAdmin('Réimprimer étiquette'),
              ),
              ListTile(
                leading: const Icon(Icons.history),
                title: const Text('Historique des livraisons'),
                onTap: () => ouvrirMenuAdmin('Historique des livraisons'),
              ),
              ListTile(
                leading: const Icon(Icons.payments),
                title: const Text('Dépenses'),
                onTap: () => ouvrirMenuAdmin('Dépenses'),
              ),
              ListTile(
                leading: const Icon(Icons.track_changes),
                title: const Text('Simulation d\'objectif'),
                onTap: () => _ouvrirSimulationObjectif(),
              ),
              Divider(),
              for (final entree in const [
                ('Statistiques', Icons.bar_chart),
                ('Promotions', Icons.local_offer),
                ('Publicité', Icons.campaign),
              ])
                ListTile(
                  leading: Icon(entree.$2),
                  title: Text(entree.$1),
                  onTap: () => ouvrirMenuAdmin(entree.$1),
                ),
              PopupMenuButton(
                itemBuilder: (BuildContext context) => [
                  PopupMenuItem(
                    value: 'Créer un profil / Utilisateurs',
                    child: const Row(
                      children: [
                        Icon(Icons.person_add),
                        SizedBox(width: 8),
                        Expanded(child: Text('Créer un profil / Utilisateurs')),
                      ],
                    ),
                    onTap: () {
                      ouvrirMenuAdmin('Créer un profil / Utilisateurs');
                    },
                  ),
                  PopupMenuItem(
                    value: 'Groupe',
                    child: const Row(
                      children: [
                        Icon(Icons.groups),
                        SizedBox(width: 8),
                        Expanded(child: Text('Groupe')),
                      ],
                    ),
                    onTap: () {
                      ouvrirMenuAdmin('Groupe');
                    },
                  ),
                  PopupMenuItem(
                    value: 'Configuration',
                    child: const Row(
                      children: [
                        Icon(Icons.tune),
                        SizedBox(width: 8),
                        Text('Configuration'),
                      ],
                    ),
                    onTap: () async {
                      // Laisser le PopupMenuButton se fermer naturellement
                      Future.delayed(Duration.zero, () {
                        _ouvrirConfiguration();
                      });
                    },
                  ),
                ],
                child: const ListTile(
                  leading: Icon(Icons.settings),
                  title: Text('Paramètres'),
                  trailing: Icon(Icons.arrow_right),
                ),
              ),
            ],
          ),
        ),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: navIndex,
        selectedItemColor: rougeC,
        onTap: onNavTap,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.bar_chart),
            label: 'Statistiques',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.people), label: 'Employés'),
        ],
      ),
      body: Center(
        child: SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(
            controller: _dashboardScrollController,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 112),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: enLigne ? Colors.green.shade50 : Colors.red.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: enLigne ? Colors.green : Colors.red,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        enLigne ? Icons.wifi : Icons.wifi_off,
                        color: enLigne ? Colors.green : Colors.red,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              enLigne ? 'EN LIGNE' : 'HORS LIGNE',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: enLigne ? Colors.green : Colors.red,
                              ),
                            ),
                            Text(
                              'Derniere synchro : $derniereSynchro',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        onPressed: synchronisationEnCours ? null : sync,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.black87,
                          foregroundColor: Colors.white,
                        ),
                        child: Text(
                          synchronisationEnCours
                              ? 'EN COURS...'
                              : 'SYNCHRONISER',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const CommandesFournisseursEnAttenteBanniere(
                  role: 'PROPRIETAIRE',
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const StatistiquesPage(),
                        ),
                      );
                      if (mounted) setState(() {});
                    },
                    icon: const Icon(Icons.bar_chart),
                    label: const Text('VOIR STATISTIQUES'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: bleuNuit,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SimulationObjectifPage(),
                      ),
                    ),
                    icon: const Icon(Icons.track_changes),
                    label: const Text('SIMULATION D’OBJECTIF'),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const VendeusePage(
                              role: 'PROPRIETAIRE',
                              afficherActionsCompte: false,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.point_of_sale),
                        label: const Text('VENDRE'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.black87,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 50),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: appro,
                        icon: const Icon(Icons.inventory),
                        label: const Text('APPROVISIONNER'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: bleuC,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 50),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: depense,
                        icon: const Icon(Icons.money_off),
                        label: const Text('AJOUT DEPENSE'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.orange,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => VentesJourPage(
                              role: 'PROPRIETAIRE',
                              onRapport: rapport,
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.receipt_long),
                        label: const Text('VENTES DU JOUR'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: vertC,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const SizedBox(height: 20),
                titre('AUJOURD HUI'), const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: stat('Ventes Jour', '$ventesTotal FCFA', rougeC),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: stat(
                        'Depenses Jour',
                        '$depensesTotal FCFA',
                        Colors.orange,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: stat(
                        'Profit Jour',
                        '$profitJour FCFA',
                        Colors.green,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: stat(
                        'Marge',
                        '${marge.toStringAsFixed(1)} %',
                        bleuC,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.green,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    'BENEFICE NET DU JOUR : $beneficeNetJour FCFA  (Profit - Depenses + Récompenses)',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 15,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                titre('DEPENSES DU JOUR'), const SizedBox(height: 10),
                if (depensesAujourdhui.isEmpty)
                  const CadreListeVide('Aucune dépense.')
                else
                  (() {
                    final groupes = depensesGroupeesParDate(depensesAujourdhui);
                    final dates = groupes.keys.toList()
                      ..sort((a, b) => b.compareTo(a));
                    return ListeCinqElements(
                      elements: [
                        for (final date in dates) ...[
                          for (final (index, depense) in groupes[date]!.indexed)
                            Column(
                              children: [
                                if (index == 0)
                                  ListTile(
                                    title: Text(date),
                                    trailing: Text(
                                      'Total: ${groupes[date]!.fold<int>(0, (total, depense) => total + _entier(depense['montant']))} FCFA',
                                    ),
                                  ),
                                Card(
                                  child: ListTile(
                                    title: Text(
                                      depense['libelle']?.toString() ??
                                          'Dépense',
                                    ),
                                    subtitle: Text(
                                      libelleStatutDepense(
                                        depense['statut_validation'],
                                      ),
                                    ),
                                    trailing: Text(
                                      '-${_entier(depense['montant'])} FCFA',
                                      style: const TextStyle(
                                        color: Colors.red,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ],
                    );
                  })(),
                const SizedBox(height: 20),
                titre('CHIFFRE D AFFAIRES DU MOIS'), const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: stat('CA Mois', '$caMoisActuel FCFA', bleuNuit),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: stat(
                        'Mois precedent',
                        '$caMoisPrec FCFA',
                        Colors.grey,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        'Evolution : +${evolMois.toStringAsFixed(1)} % vs mois precedent',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: Colors.green,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Benefice Net Mois: $beneficeMois FCFA',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                titre('VENTES PAR VENDEUR'), const SizedBox(height: 10),
                if (vendeursAvecVentes.isEmpty)
                  const CadreListeVide('Aucune vente'),
                if (vendeursAvecVentes.isNotEmpty)
                  ListeCinqElements(
                    elements: [
                      for (var v in vendeursAvecVentes)
                        Card(
                          child: ListTile(
                            title: Text(
                              v.prenom,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            subtitle: Text(
                              '${ventesAujourdhui.where((e) => e['vendeuse'] == v.prenom).length} ventes',
                            ),
                            trailing: Text(
                              '${ventesAujourdhui.where((e) => e['vendeuse'] == v.prenom).fold<int>(0, (s, e) => s + _entier(e['total']))} FCFA',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                color: vertC,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                const SizedBox(height: 20),
                titre('ALERTES STOCK'), const SizedBox(height: 10),
                TextField(
                  onChanged: (valeur) =>
                      setState(() => _rechercheAlertes = valeur),
                  decoration: const InputDecoration(
                    labelText: 'Rechercher un article ou un code-barres',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
                if (alertes.isEmpty)
                  CadreListeVide(
                    toutesAlertes.isEmpty
                        ? 'Aucune alerte'
                        : 'Aucun article trouvé.',
                  ),
                if (alertes.isNotEmpty)
                  _listeAvecDefilement(
                    nombre: alertes.length,
                    hauteurElement: 140,
                    construire: (context, index) {
                      final produit = alertes[index];
                      return Card(
                        color: const Color(0xFFFFEBEE),
                        child: ListTile(
                          leading: ArticleImage(
                            chemin: produit.imageUrl,
                            code: produit.code,
                            nombrePhotos: _nombresPhotos[produit.code],
                            taille: 48,
                          ),
                          title: Text(produit.nom),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text('Achat : ${prixAchatAffiche(produit)}'),
                              const SizedBox(height: 4),
                              Wrap(
                                spacing: 6,
                                runSpacing: 4,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  BadgeStockArticle(stock: produit.stock),
                                ],
                              ),
                            ],
                          ),
                          trailing: ElevatedButton(
                            onPressed: () =>
                                _approvisionner(produitInitial: produit),
                            child: const Text('APPRO.'),
                          ),
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 20),
                // ===== EMPLOYÉS CENTRÉ =====
                Row(
                  key: _employesSectionKey,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'EMPLOYES',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: bleuNuit,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  onChanged: (v) => setState(() => rech = v),
                  decoration: InputDecoration(
                    hintText: 'Rechercher...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Center(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('TOUS'),
                        selected: filtre == 'TOUS',
                        onSelected: (_) => setState(() => filtre = 'TOUS'),
                      ),
                      ChoiceChip(
                        label: const Text('VENDEUR'),
                        selected: filtre == 'VENDEUR',
                        onSelected: (_) => setState(() => filtre = 'VENDEUR'),
                      ),
                      ChoiceChip(
                        label: const Text('GESTIONNAIRE'),
                        selected: filtre == 'GESTIONNAIRE',
                        onSelected: (_) =>
                            setState(() => filtre = 'GESTIONNAIRE'),
                      ),
                    ],
                  ),
                ),
                FiltreGroupe(
                  valeur: _groupeEmployes,
                  onChanged: (v) => setState(() => _groupeEmployes = v),
                ),
                const SizedBox(height: 12),
                if (lf.isEmpty)
                  const CadreListeVide('Aucun employé trouvé.')
                else
                  _listeAvecDefilement(
                    nombre: lf.length,
                    hauteurElement: 82,
                    construire: (context, index) {
                      final personne = lf[index];
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: personne.role == 'PROPRIETAIRE'
                                ? rougeC
                                : personne.role == 'GESTIONNAIRE'
                                ? vertC
                                : bleuC,
                            child: Text(
                              personne.prenom.isEmpty
                                  ? '?'
                                  : personne.prenom[0],
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          title: Text(
                            '${personne.prenom} - ${personne.role}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'Nom: ${personne.nom} | ${personne.email}'
                            '${_libellesGroupes[personne.groupeId] == null ? '' : '\nGroupe : ${_libellesGroupes[personne.groupeId]}'}'
                            '${personne.actif ? '' : '\nAccès bloqué'}',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PopupMenuButton<String>(
                                tooltip: 'Actions sur l’employé',
                                onSelected: (action) async {
                                  if (action == 'modifier') {
                                    employe(personne);
                                  } else if (action == 'livraisons') {
                                    await gererQualificationLivraison(personne);
                                  } else if (action == 'basculer_acces') {
                                    final ancien = personne.actif;
                                    personne.actif = !ancien;
                                    try {
                                      await Supa.modifierEmploye(personne);
                                    } catch (error) {
                                      personne.actif = ancien;
                                      if (!mounted) return;
                                      ScaffoldMessenger.of(
                                        this.context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Impossible de modifier l’accès : ${texteErreur(error)}',
                                          ),
                                        ),
                                      );
                                    }
                                    if (!mounted) return;
                                    setState(() {});
                                  } else {
                                    envoyerLienReinitialisation(personne);
                                  }
                                },
                                itemBuilder: (context) => [
                                  const PopupMenuItem(
                                    value: 'modifier',
                                    child: Text('Modifier'),
                                  ),
                                  if (personne.role != 'PROPRIETAIRE')
                                    const PopupMenuItem(
                                      value: 'livraisons',
                                      child: Text('Accès aux livraisons'),
                                    ),
                                  PopupMenuItem(
                                    value: 'basculer_acces',
                                    child: Text(
                                      personne.actif ? 'Bloquer' : 'Activer',
                                    ),
                                  ),
                                  const PopupMenuItem(
                                    value: 'reinitialiser',
                                    child: Text(
                                      'Réinitialiser le mot de passe',
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: nouvelleCommandeVente,
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_shopping_cart),
        label: const Text('NOUVELLE COMMANDE'),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
    );
  }

  Widget _listeAvecDefilement({
    required int nombre,
    required double hauteurElement,
    required Widget Function(BuildContext, int) construire,
  }) {
    final defilable = nombre > 5;
    return SizedBox(
      height: defilable ? hauteurElement * 5 : null,
      child: Scrollbar(
        thumbVisibility: defilable,
        child: ListView.builder(
          itemCount: nombre,
          shrinkWrap: !defilable,
          physics: defilable
              ? const ClampingScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          itemBuilder: construire,
        ),
      ),
    );
  }
}
