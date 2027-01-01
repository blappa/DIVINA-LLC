import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'messages_erreur.dart';
import 'cadre_navigation.dart';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:divina_shopping/app.dart';
import 'article_image.dart';
import 'galerie_articles.dart';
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
import 'communication.dart';
import 'commandes_fournisseur.dart';
import 'commandes_vente.dart';
import 'simulation_objectif.dart';
import 'notifications_demandes_code_barres.dart';
import 'notifications_employes.dart';
import 'liste_cinq_elements.dart';
import 'ventes_jour.dart';
import 'ventes_directes.dart';
import 'articles_stock.dart';
import 'export_articles_stock.dart';
import 'fournisseurs.dart';
import 'imports_articles_page.dart';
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
import 'journal_audit_page.dart';
import 'tableau_administrateur_groupes.dart';
import 'xlsx_import.dart';
import 'immobilier.dart';

int _entier(Object? valeur) => valeur is num ? valeur.toInt() : 0;

({int ca, int cout, int depenses}) calculerBilanMensuel({
  required List<Map<String, dynamic>> ventes,
  required List<Map<String, dynamic>> depenses,
  required DateTime mois,
}) {
  bool dansMois(Object? valeur) {
    final date = lireHeureCameroun(valeur);
    if (date == null) {
      throw const FormatException('Date comptable manquante ou invalide.');
    }
    return date.year == mois.year && date.month == mois.month;
  }

  int montant(Object? valeur) {
    if (valeur is! num ||
        !valeur.isFinite ||
        valeur < 0 ||
        valeur != valeur.truncateToDouble()) {
      throw const FormatException('Montant financier manquant ou invalide.');
    }
    return valeur.toInt();
  }

  var ca = 0;
  var cout = 0;
  var totalDepenses = 0;
  for (final vente in ventes) {
    if (vente['is_delivery_fee'] == true || vente['annulee_le'] != null) {
      continue;
    }
    if (!dansMois(vente['date_comptable'] ?? vente['created_at'])) continue;
    ca += montant(vente['total']);
    cout += montant(vente['cout']);
  }
  for (final depense in depenses) {
    final statut = depense['statut_validation'];
    if (statut != null && statut != 'VALIDEE') continue;
    if (!dansMois(depense['date_depense'] ?? depense['created_at'])) continue;
    totalDepenses += montant(depense['montant']);
  }
  return (ca: ca, cout: cout, depenses: totalDepenses);
}

class ProprietairePage extends StatefulWidget {
  const ProprietairePage({
    super.key,
    this.reconnaissance,
    this.traiterPhotoCatalogue,
    this.ouvrirScanner,
    this.cleCadre,
    this.integreAuCadre = false,
    this.administrateur = false,
  });

  final ReconnaissancePhoto? reconnaissance;
  final FutureOr<Uint8List> Function(Uint8List photo)? traiterPhotoCatalogue;
  final Future<String?> Function(BuildContext context)? ouvrirScanner;
  final GlobalKey<ScaffoldState>? cleCadre;
  final bool integreAuCadre;
  final bool administrateur;
  @override
  State<ProprietairePage> createState() => _P();
}

class _P extends State<ProprietairePage> with WidgetsBindingObserver {
  bool get _dansCadre => widget.integreAuCadre || widget.cleCadre != null;
  bool enLigne = true;
  bool synchronisationEnCours = false;
  String _rechercheAlertes = '';
  String? _codeAlerteRechercheExacte;
  final TextEditingController _controleurRechercheAlertes =
      TextEditingController();
  final GlobalKey _cleSectionAlertes = GlobalKey();
  bool _alertesEnTeteColle = false;
  bool _alertesSectionFranchie = false;
  double _dernierOffsetDashboard = 0;
  bool notificationsEnCours = false;
  int commandesFournisseursEnAttente = 0;
  int livraisonsEnAttente = 0;
  Map<String, int> _nombresPhotos = {};
  StreamSubscription<List<ConnectivityResult>>? _connectivite;
  Timer? _suiviObjectifTimer;
  Timer? _notificationsTimer;
  Timer? _actualisationJourTimer;
  Timer? _immobilierAccessTimer;
  final ScrollController _dashboardScrollController = ScrollController();
  final ScrollController _alertesScrollController = ScrollController();
  Produit? _produitAlerteSelectionne;
  String derniereSynchro = '29/11/2026 - 14:32';
  int navIndex = 0; // 0=Dashboard, 1=Statistiques, 2=Employes
  int _revisionGroupesAdministrateur = 0;
  bool _immobilierActif = false;
  bool _verificationAccesImmobilierConfirmee = false;
  String? _idProprietaireConnecte;
  bool _commerceActif = true;
  bool _verificationAccesImmobilierEnCours = false;

  @override
  void initState() {
    super.initState();
    if (widget.administrateur) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _dansCadre) CadreNavigation.actualiserMenu(context);
      });
      return;
    }
    unawaited(_verifierAccesImmobilier());
    _immobilierAccessTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_verifierAccesImmobilier()),
    );
    _dashboardScrollController.addListener(_actualiserEnteteAlertes);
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

  Future<void> _verifierAccesImmobilier() async {
    if (_verificationAccesImmobilierEnCours) return;
    _verificationAccesImmobilierEnCours = true;
    try {
      final idProprietaire =
          _idProprietaireConnecte ?? (await Supa.getEmployeConnecte())?.id;
      if (idProprietaire == null) {
        throw StateError('Profil propriétaire introuvable.');
      }
      _idProprietaireConnecte = idProprietaire;
      final droits = await Supa.droitsModules();
      final profilProprietaire = droits
          .where(
            (profil) =>
                profil['id']?.toString() == idProprietaire &&
                profil['role']?.toString().toUpperCase() == 'PROPRIETAIRE',
          )
          .firstOrNull;
      if (profilProprietaire == null) return;
      final immobilierRecu = profilProprietaire['immobilier'] == true;
      final commerceRecu = profilProprietaire['commerce'] == true;
      final verificationImmobilierConfirmee = true;
      if (mounted &&
          (_immobilierActif != immobilierRecu ||
              _commerceActif != commerceRecu ||
              _verificationAccesImmobilierConfirmee !=
                  verificationImmobilierConfirmee)) {
        setState(() {
          _immobilierActif = immobilierRecu;
          _verificationAccesImmobilierConfirmee =
              verificationImmobilierConfirmee;
          _commerceActif = commerceRecu;
        });
        CadreNavigation.actualiserMenu(context);
        if (!immobilierRecu) {
          final navigation = Navigator.of(context);
          if (navigation.canPop()) {
            navigation.popUntil((route) => route.isFirst);
          }
        }
      }
    } catch (_) {
      // Garder le dernier état confirmé et réessayer au prochain cycle.
    } finally {
      _verificationAccesImmobilierEnCours = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_connectivite?.cancel());
    _suiviObjectifTimer?.cancel();
    _notificationsTimer?.cancel();
    _actualisationJourTimer?.cancel();
    _immobilierAccessTimer?.cancel();
    _controleurRechercheAlertes.dispose();
    _alertesScrollController.dispose();
    _dashboardScrollController.removeListener(_actualiserEnteteAlertes);
    _dashboardScrollController.dispose();
    super.dispose();
  }

  void _actualiserEnteteAlertes() {
    final offset = _dashboardScrollController.hasClients
        ? _dashboardScrollController.offset
        : 0.0;
    final sectionContext = _cleSectionAlertes.currentContext;
    if (sectionContext == null) {
      _dernierOffsetDashboard = offset;
      return;
    }
    final renderBox = sectionContext.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) {
      _dernierOffsetDashboard = offset;
      return;
    }
    final seuil = MediaQuery.paddingOf(context).top + kToolbarHeight;
    final sectionEnHaut = renderBox.localToGlobal(Offset.zero).dy <= seuil;
    final scrollDescendant = offset > _dernierOffsetDashboard + 0.5;
    final scrollAscendant = offset < _dernierOffsetDashboard - 0.5;
    final listeInterneScrollable =
        _alertesScrollController.hasClients &&
        _alertesScrollController.position.maxScrollExtent > 0.5;

    if (scrollAscendant && !sectionEnHaut) {
      _alertesSectionFranchie = false;
    }

    if (_alertesEnTeteColle && scrollDescendant) {
      final positionListe = _alertesScrollController.hasClients
          ? _alertesScrollController.position
          : null;
      final listeInterneTerminee =
          positionListe == null ||
          positionListe.maxScrollExtent <= 0.5 ||
          positionListe.pixels >= positionListe.maxScrollExtent - 1;
      if (!listeInterneTerminee) {
        _dashboardScrollController.jumpTo(_dernierOffsetDashboard);
        return;
      }
      _alertesSectionFranchie = true;
      if (mounted) setState(() => _alertesEnTeteColle = false);
    } else {
      final doitEpingler =
          !_alertesSectionFranchie && listeInterneScrollable && sectionEnHaut;
      if (doitEpingler != _alertesEnTeteColle && mounted) {
        setState(() => _alertesEnTeteColle = doitEpingler);
      }
    }
    _dernierOffsetDashboard = offset;
  }

  void _appliquerRechercheAlerte(Produit? produit) {
    if (!mounted || produit == null) return;
    setState(() {
      _codeAlerteRechercheExacte = produit.code;
      _rechercheAlertes = produit.code;
      _controleurRechercheAlertes.text = produit.code;
    });
  }

  Future<void> _scannerAlerteStock() async {
    final produit = await scannerArticleCatalogue(
      context,
      Donnees.produits,
      ouvrirScanner: widget.ouvrirScanner,
    );
    _appliquerRechercheAlerte(produit);
  }

  Future<void> _rechercherAlerteParPhoto() async {
    final produit = await rechercherArticleParPhoto(
      context,
      Donnees.produits,
      reconnaissance: widget.reconnaissance,
      role: 'PROPRIETAIRE',
    );
    _appliquerRechercheAlerte(produit);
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
      unawaited(_verifierAccesImmobilier());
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
        builder: (_) => CommandesVentePage(
          role: widget.administrateur ? 'ADMINISTRATEUR' : 'PROPRIETAIRE',
        ),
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
          fermerPageApresSaisieInitiale: produitInitial != null,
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
      var ignorerRecherchePhotos = false;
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
                        CheckboxListTile(
                          value: ignorerRecherchePhotos,
                          onChanged: analyseEnCours
                              ? null
                              : (value) => setDialogState(
                                  () => ignorerRecherchePhotos = value ?? false,
                                ),
                          controlAffinity: ListTileControlAffinity.leading,
                          contentPadding: EdgeInsets.zero,
                          title: const Text(
                            'Ne pas parcourir les galeries photo',
                          ),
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
                          if (!ignorerRecherchePhotos &&
                              photos.isNotEmpty &&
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
                          final indisponibles =
                              ignorerRecherchePhotos || photos.isEmpty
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
          final octets = await image.readAsBytes();
          final traiterPhoto = widget.traiterPhotoCatalogue;
          final contenu = traiterPhoto == null
              ? await compute(preparerPhotoCatalogue, octets)
              : await traiterPhoto(octets);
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

  Future<void> _importerArticlesParCode(
    List<ProduitExcel> produits,
    Uint8List fichier,
    String nomFichier,
  ) async {
    final verifierPhotos = await showDialog<bool>(
      context: context,
      builder: (_) =>
          ImportOptionsArticlesDialog(nombreLignes: produits.length),
    );
    if (verifierPhotos == null || !mounted) return;
    final imagesTeleversees = <String>[];
    String? televersementEnCours;
    var importEnvoye = false;
    var importEnregistre = false;
    try {
      if (verifierPhotos) {
        produits = lireProduitsExcel(fichier, devise: null, miseAJour: true);
      }
      final prixPresents = produits.any(
        (produit) => produit.champs!.containsKey('prix_montant'),
      );
      final taux = prixPresents ? await Supa.getTauxChangeUsd() : null;
      if (prixPresents && taux == null) {
        throw StateError('Taux de change indisponible pour les prix d’achat.');
      }
      final lignes = <Map<String, dynamic>>[];
      final photosGalerie = <String, String>{};
      if (verifierPhotos && produits.any((produit) => produit.image != null)) {
        final chemins = await Supa.getCheminsPhotosCatalogue();
        for (var debut = 0; debut < chemins.length; debut += 6) {
          final lot = chemins.skip(debut).take(6);
          final resultats = await Future.wait(
            lot.map((chemin) async {
              try {
                final octets = await Supa.telechargerImage(chemin);
                final empreintes = await compute(
                  empreintesPhotoCatalogue,
                  octets,
                );
                return (chemin: chemin, empreintes: empreintes);
              } catch (error) {
                throw StateError(
                  'Impossible de vérifier la photo de galerie $chemin : '
                  '${texteErreur(error)}',
                );
              }
            }),
          );
          for (final resultat in resultats) {
            photosGalerie.putIfAbsent(
              resultat.empreintes.original,
              () => resultat.chemin,
            );
            photosGalerie.putIfAbsent(
              resultat.empreintes.miniature,
              () => resultat.chemin,
            );
          }
        }
      }
      for (final produit in produits) {
        String? chemin;
        String? correspondante;
        if (produit.image != null) {
          final empreintes = empreintesPhotoCatalogue(produit.image!);
          correspondante =
              photosGalerie[empreintes.original] ??
              photosGalerie[empreintes.miniature];
        }
        if (produit.image != null && correspondante == null) {
          chemin = nouveauCheminPhotoGalerie('jpg');
          final traiterPhoto = widget.traiterPhotoCatalogue;
          final contenu = traiterPhoto == null
              ? await compute(preparerPhotoCatalogue, produit.image!)
              : await traiterPhoto(produit.image!);
          televersementEnCours = chemin;
          await Supa.televerserImageCatalogue(chemin: chemin, contenu: contenu);
          imagesTeleversees.add(chemin);
          televersementEnCours = null;
        }
        lignes.add({
          'code': produit.code!,
          'nom_fichier_import': nomFichier,
          ...produit.champs!,
          if (chemin != null) 'photo_chemin': chemin,
          if (chemin != null) 'photo_identifiant': chemin,
          if (correspondante != null) 'photo_correspondante': correspondante,
        });
      }
      importEnvoye = true;
      final resultat = await Supa.importerArticlesParCode(lignes, taux: taux);
      importEnregistre = true;
      final erreursNettoyage = <String>[];
      for (final chemin in resultat.photosASupprimer) {
        if (!imagesTeleversees.contains(chemin)) {
          erreursNettoyage.add('Chemin inattendu : $chemin');
          continue;
        }
        try {
          await Supa.supprimerImage(chemin);
        } catch (error) {
          erreursNettoyage.add('$chemin : ${texteErreur(error)}');
        }
      }
      if (erreursNettoyage.isNotEmpty && mounted) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Import enregistré'),
            content: SingleChildScrollView(
              child: Text(
                'Le nettoyage de certaines photos temporaires a échoué :\n'
                '${erreursNettoyage.join('\n')}',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('FERMER'),
              ),
            ],
          ),
        );
      }
      try {
        Donnees.produits = await Supa.getArticles();
        if (mounted) setState(() {});
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Import enregistré, mais la liste n’a pas pu être actualisée : ${texteErreur(error)}',
            ),
          ),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${resultat.crees} article(s) créé(s), ${resultat.modifies} mis à jour ; '
            '${resultat.enAttente} ligne(s) en attente.',
          ),
          backgroundColor: vertC,
        ),
      );
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => ImportsArticlesPage(importId: resultat.importId),
        ),
      );
    } catch (error) {
      final erreursNettoyage = <String>[];
      if (!importEnvoye) {
        for (final chemin in imagesTeleversees) {
          try {
            await Supa.supprimerImage(chemin);
          } catch (erreur) {
            erreursNettoyage.add('$chemin : ${texteErreur(erreur)}');
          }
        }
      }
      if (!mounted) return;
      final details = importEnvoye && !importEnregistre
          ? '\nLe résultat est incertain. Vérifiez les articles et les imports en attente avant de réessayer ; les photos ont été conservées.'
          : erreursNettoyage.isEmpty
          ? ''
          : '\nNettoyage incomplet : ${erreursNettoyage.join('; ')}';
      final detailTeleversement = televersementEnCours == null
          ? ''
          : '\nRésultat du téléversement incertain : $televersementEnCours. Vérifiez le fichier avant de le supprimer.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${importEnregistre ? 'Import enregistré, mais une étape ultérieure a échoué' : 'Import Excel impossible'} : '
            '${texteErreur(error)}$details$detailTeleversement',
          ),
        ),
      );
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

      final produits = lireProduitsExcel(
        bytes,
        devise: null,
        miseAJour: true,
        lireImages: false,
      );
      if (!mounted) return;
      await _importerArticlesParCode(produits, bytes, selection.name);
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
      final groupes = await Supa.getGroupes();
      final articlesGroupes = await Supa.getArticlesGroupes();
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
      final groupeInitial = articlesGroupes
          .where((ligne) => ligne['code']?.toString() == article.code)
          .firstOrNull;
      String? groupeId = groupeInitial?['groupe_id']?.toString();
      final groupesDisponibles = [
        ...groupes.where((groupe) => groupe['actif'] == true),
        if (groupeInitial != null &&
            groupeId != null &&
            !groupes.any((groupe) => groupe['id']?.toString() == groupeId))
          {
            'id': groupeId,
            'label': groupeInitial['groupe_label']?.toString() ?? 'Groupe',
            'actif': false,
          },
      ];
      String? imageUrl = article.imageUrl;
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
                      DropdownButtonFormField<String>(
                        initialValue: groupeId ?? '',
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Groupe (facultatif)',
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: '',
                            child: Text('Aucun groupe - visible par tous'),
                          ),
                          for (final groupe in groupesDisponibles)
                            DropdownMenuItem(
                              value: groupe['id'].toString(),
                              child: Text(
                                '${groupe['label']}${groupe['actif'] == true ? '' : ' (inactif)'}',
                              ),
                            ),
                        ],
                        onChanged: (value) => setDialogState(
                          () => groupeId = value == null || value.isEmpty
                              ? null
                              : value,
                        ),
                      ),
                      const SizedBox(height: 12),
                      ArticleImage(
                        chemin: imageUrl,
                        code: article.code,
                        taille: 64,
                      ),
                      TextButton.icon(
                        onPressed: () async {
                          await Navigator.of(dialogContext).push<void>(
                            MaterialPageRoute(
                              builder: (_) => GalerieArticlePage(
                                code: article.code,
                                photoInitiale: imageUrl,
                                gestion: true,
                              ),
                            ),
                          );
                          final photos = await Supa.getPhotosArticle(
                            article.code,
                          );
                          final principale = photos
                              .where((photo) => photo.principale)
                              .firstOrNull;
                          setDialogState(
                            () => imageUrl = principale?.chemin ?? imageUrl,
                          );
                        },
                        icon: const Icon(Icons.photo_library_outlined),
                        label: const Text('Gérer les photos'),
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
                    'groupeId': groupeId,
                    'imageUrl': imageUrl,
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

      final articleModifie = await Supa.modifierArticleAvecGroupe(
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
        groupeId: valeurs['groupeId'] as String?,
        imageUrl: valeurs['imageUrl'] as String?,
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
    if (_dansCadre) CadreNavigation.fermerMenu(context, dansCadre: true);
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const ConfigurationPage(administrateur: false),
      ),
    );
  }

  Future<void> _ouvrirSimulationObjectif() async {
    final navigator = Navigator.of(context);
    CadreNavigation.fermerMenu(context, dansCadre: _dansCadre);
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) =>
            SimulationObjectifPage(administrateur: widget.administrateur),
      ),
    );
  }

  Future<void> ouvrirMenuAdmin(String entree) async {
    CadreNavigation.fermerMenu(context, dansCadre: _dansCadre);
    switch (entree) {
      case 'Tableau de bord':
      case 'Tableau de bord commerce':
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
              role: widget.administrateur ? 'ADMINISTRATEUR' : 'PROPRIETAIRE',
              onCreateArticle: creerArticle,
              onImportProducts: importerArticlesExcel,
              onEditArticle: modifierArticle,
            ),
          ),
        );
        if (mounted) await _chargerNombresPhotos();
        return;
      case 'Imports en attente':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(builder: (_) => const ImportsArticlesPage()),
        );
        return;
      case 'Annonce':
      case 'Notification':
      case 'Autre':
      case 'Annonce et Notification':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => CommunicationPage(
              role: widget.administrateur ? 'ADMINISTRATEUR' : 'PROPRIETAIRE',
              categorie: categorieMenuCommunication(entree) ?? 'ANNONCE',
            ),
          ),
        );
        return;
      case 'Immobilier':
      case 'Tableau de bord immobilier':
      case 'Immeubles et logements':
      case 'Locataires':
      case 'Dépenses et charges':
      case 'Dépenses immobilières':
      case 'Statistiques immobilières':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => ImmobilierPage(
              role: widget.administrateur ? 'ADMINISTRATEUR' : 'PROPRIETAIRE',
              section: entree == 'Immobilier'
                  ? 'Tableau de bord immobilier'
                  : entree,
            ),
          ),
        );
        return;
      case 'Fournisseurs':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => FournisseursPage(
              role: widget.administrateur ? 'ADMINISTRATEUR' : 'PROPRIETAIRE',
            ),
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
          MaterialPageRoute(
            builder: (_) =>
                SimulationObjectifPage(administrateur: widget.administrateur),
          ),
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
      case 'Mes employés':
        await _ouvrirEmployes();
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

  Widget _enteteSectionMenu(String libelle) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Row(
      children: [
        Expanded(child: Divider(color: Colors.grey.shade400)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: Text(
            libelle,
            style: TextStyle(
              color: Colors.blueGrey.shade700,
              fontSize: 10,
              fontWeight: FontWeight.w800,
              letterSpacing: .7,
            ),
          ),
        ),
        Expanded(child: Divider(color: Colors.grey.shade400)),
      ],
    ),
  );

  Widget _blocNavigationImmobilier(ValueChanged<String> selectionner) {
    final disponible =
        widget.administrateur ||
        _immobilierActif ||
        !_verificationAccesImmobilierConfirmee;
    if (!disponible) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _enteteSectionMenu('IMMOBILIER'),
        for (final (libelle, icone) in sectionsNavigationImmobilierPourRole(
          widget.administrateur ? 'ADMINISTRATEUR' : 'PROPRIETAIRE',
        ))
          ListTile(
            leading: Icon(icone),
            title: Text(libelle),
            onTap: () => selectionner(libelle),
          ),
      ],
    );
  }

  Widget _menuImmobilierProprietaire() => _blocNavigationImmobilier((libelle) {
    unawaited(ouvrirMenuAdmin(libelle));
  });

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
        await Supa.envoyerLienReinitialisationEmploye(personne.id);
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
      var desactive = suspendu;
      final confirmer = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, actualiser) => AlertDialog(
            title: Text('Livraisons · ${personne.prenom}'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Rejets depuis la dernière réactivation : ${qualification['rejets']}.',
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Désactiver l’accès aux livraisons'),
                  value: desactive,
                  onChanged: (valeur) =>
                      actualiser(() => desactive = valeur ?? false),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: desactive == suspendu
                    ? null
                    : () => Navigator.pop(dialogContext, true),
                child: const Text('ENREGISTRER'),
              ),
            ],
          ),
        ),
      );
      if (confirmer != true) return;
      if (desactive) {
        await Supa.suspendreQualificationLivraison(personne.id);
      } else {
        await Supa.reactiverQualificationLivraison(personne.id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            desactive
                ? 'Accès aux livraisons désactivé.'
                : 'Accès aux livraisons réactivé.',
          ),
        ),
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
      await envoyerLienReinitialisation(personne);
    }
  }

  Future<void> employe(Employe? e) async {
    List<Map<String, dynamic>> groupes = [];
    try {
      groupes = await Supa.getGroupes();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de charger les groupes : ${texteErreur(error)}',
            ),
          ),
        );
      }
      return;
    }
    if (!mounted) return;
    String? groupeId = e?.groupeId;
    if (!groupes.any((g) => g['id'].toString() == groupeId)) groupeId = null;
    final pr = TextEditingController(text: e?.prenom ?? '');
    final id = TextEditingController(text: e?.nom ?? '');
    final email = TextEditingController(text: e?.email ?? '');
    String role = e?.role ?? 'VENDEUR';
    final authentificationAcreer =
        e == null || e.email.isEmpty || !e.authentifie;
    String? erreurFormulaire;
    bool enregistrement = false;
    bool enregistrementReussi = false;
    ({Employe employe, String? lien, String? erreur})? invitation;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (x) => StatefulBuilder(
        builder: (x, sd) => PopScope(
          canPop: !enregistrement,
          child: AlertDialog(
            title: Text(e == null ? 'Nouvel Employé' : 'Modifier ${e.prenom}'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (e != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: AvatarEmploye(
                        employeId: e.id,
                        prenom: e.prenom,
                        rayon: 36,
                      ),
                    ),
                  if (erreurFormulaire != null)
                    Text(
                      erreurFormulaire!,
                      style: TextStyle(color: Theme.of(x).colorScheme.error),
                    ),
                  TextField(
                    controller: pr,
                    readOnly: enregistrement || invitation != null,
                    decoration: const InputDecoration(labelText: 'Prénom'),
                  ),
                  TextField(
                    controller: id,
                    readOnly: enregistrement || invitation != null,
                    decoration: const InputDecoration(labelText: 'Nom'),
                  ),
                  TextField(
                    controller: email,
                    readOnly: enregistrement || invitation != null,
                    enabled: e == null || e.email.isEmpty,
                    keyboardType: TextInputType.emailAddress,
                    decoration: InputDecoration(
                      labelText: 'E-mail',
                      helperMaxLines: 3,
                      helperText: authentificationAcreer
                          ? e == null
                                ? 'Une même personne peut avoir plusieurs profils, chacun avec un e-mail différent. Un lien à copier sera créé, sans envoi d’e-mail.'
                                : 'Un lien à copier sera créé, sans envoi d’e-mail.'
                          : 'L’e-mail du compte Auth ne se modifie pas ici.',
                    ),
                  ),
                  DropdownButton<String>(
                    value: role,
                    isExpanded: true,
                    items: [
                      const DropdownMenuItem(
                        value: 'VENDEUR',
                        child: Text('VENDEUR'),
                      ),
                      const DropdownMenuItem(
                        value: 'GESTIONNAIRE',
                        child: Text('GESTIONNAIRE'),
                      ),
                      const DropdownMenuItem(
                        value: 'PROPRIETAIRE',
                        child: Text('PROPRIETAIRE'),
                      ),
                      const DropdownMenuItem(
                        value: 'LIVREUR',
                        child: Text('LIVREUR'),
                      ),
                      if (e?.role == 'ADMINISTRATEUR')
                        const DropdownMenuItem(
                          value: 'ADMINISTRATEUR',
                          child: Text('ADMINISTRATEUR'),
                        ),
                    ],
                    onChanged:
                        enregistrement ||
                            invitation != null ||
                            e?.role == 'ADMINISTRATEUR'
                        ? null
                        : (value) => sd(() {
                            role = value ?? 'VENDEUR';
                          }),
                  ),
                  if (role != 'ADMINISTRATEUR' && groupes.isEmpty)
                    const Text(
                      'Aucun groupe disponible. Le profil sera créé en consultation seule.',
                    ),
                  if (role != 'ADMINISTRATEUR' && groupes.isNotEmpty)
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
                            enabled:
                                g['actif'] == true ||
                                g['id'].toString() == e?.groupeId,
                            child: Text(
                              '${g['label']}${g['actif'] == false ? ' (désactivé)' : ''}',
                            ),
                          ),
                      ],
                      onChanged: enregistrement || invitation != null
                          ? null
                          : (value) => sd(() => groupeId = value),
                    ),
                  if (role != 'ADMINISTRATEUR' && groupeId == null)
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Text(
                          'Sans groupe, le profil sera limité à la consultation.',
                        ),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: enregistrement ? null : () => Navigator.pop(x),
                child: const Text('ANNULER'),
              ),
              ElevatedButton(
                onPressed: enregistrement
                    ? null
                    : () async {
                        if (pr.text.trim().isEmpty ||
                            id.text.trim().isEmpty ||
                            (authentificationAcreer &&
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
                          if (authentificationAcreer) {
                            if (invitation?.lien == null) {
                              invitation = await Supa.inviterEmploye(
                                Employe(
                                  id: invitation?.employe.id ?? e?.id ?? '',
                                  prenom: pr.text.trim(),
                                  nom: id.text.trim(),
                                  email: email.text.trim().toLowerCase(),
                                  role: role,
                                  actif: e?.actif ?? true,
                                  groupeId: groupeId,
                                  dateEntree: e == null || e.dateEntree.isEmpty
                                      ? heureCameroun(
                                          DateTime.now(),
                                        ).toIso8601String().substring(0, 10)
                                      : e.dateEntree,
                                ),
                              );
                            }
                            if (invitation!.lien == null) {
                              if (!mounted || !x.mounted) return;
                              sd(
                                () => erreurFormulaire =
                                    invitation!.erreur ??
                                    'Employé créé sans authentification. Impossible de générer le lien pour le moment. Réessayez.',
                              );
                              return;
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
                            if (groupeChange) {
                              await Supa.modifierEmployeEtGroupe(
                                modification,
                                groupeId,
                              );
                            } else {
                              await Supa.modifierEmploye(modification);
                            }
                            if (!mounted) return;
                            setState(() {
                              e.prenom = modification.prenom;
                              e.nom = modification.nom;
                              e.role = modification.role;
                              e.groupeId = groupeId;
                              e.lectureSeule =
                                  role != 'ADMINISTRATEUR' && groupeId == null;
                            });
                          }
                          if (!mounted || !x.mounted) return;
                          enregistrementReussi = true;
                          Navigator.pop(x);
                        } catch (error) {
                          if (!mounted || !x.mounted) return;
                          sd(
                            () => erreurFormulaire =
                                'Impossible d’enregistrer l’employé : ${texteErreur(error)}',
                          );
                        } finally {
                          if (mounted && x.mounted)
                            sd(() => enregistrement = false);
                        }
                      },
                child: Text(
                  invitation?.lien == null && invitation != null
                      ? 'RÉESSAYER L’INVITATION'
                      : 'ENREGISTRER',
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (!mounted) return;
    if (e != null && enregistrementReussi) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Employé modifié avec succès.')),
      );
    }
    final resultat = invitation;
    if (resultat == null) return;
    setState(() {
      if (e == null) {
        GestionEmployes.liste.add(resultat.employe);
      } else {
        final index = GestionEmployes.liste.indexOf(e);
        if (index >= 0) GestionEmployes.liste[index] = resultat.employe;
      }
    });
    if (resultat.lien == null) {
      if (e == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Employé créé, mais son authentification reste à configurer.',
            ),
          ),
        );
      }
      return;
    }
    var copieManuelle = false;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => StatefulBuilder(
        builder: (dialog, actualiser) => AlertDialog(
          title: const Text('Lien d’invitation'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${resultat.employe.prenom} ${resultat.employe.nom}',
                  style: Theme.of(dialog).textTheme.titleMedium,
                ),
                Text(resultat.employe.email),
                const SizedBox(height: 12),
                const Text(
                  'Employé créé avec succès.',
                  style: TextStyle(
                    color: Color(0xFF166534),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Transmets ce lien à usage unique en privé à cet employé pour qu’il choisisse son mot de passe. Aucun e-mail n’a été envoyé.',
                ),
                if (copieManuelle) ...[
                  const SizedBox(height: 12),
                  const Text('Sélectionne et copie le lien manuellement.'),
                  SelectableText(resultat.lien!),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('FERMER'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.copy_outlined),
              label: const Text('COPIER LE LIEN'),
              onPressed: () async {
                try {
                  await Clipboard.setData(ClipboardData(text: resultat.lien!));
                  if (dialog.mounted) Navigator.pop(dialog);
                } catch (_) {
                  if (dialog.mounted) actualiser(() => copieManuelle = true);
                }
              },
            ),
          ],
        ),
      ),
    );
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Employé créé avec succès.')),
      );
    }
  }

  String _formaterFcfa(int montant) => montant.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ' ',
  );

  String _dateAujourdhui() {
    const jours = [
      'Lundi',
      'Mardi',
      'Mercredi',
      'Jeudi',
      'Vendredi',
      'Samedi',
      'Dimanche',
    ];
    final date = heureCameroun(DateTime.now());
    return '${jours[date.weekday - 1]} '
        '${date.day.toString().padLeft(2, '0')}/'
        '${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  Widget _carteKpi({
    required String titre,
    required String valeur,
    required String sousTitre,
    required IconData icone,
    required Color couleur,
  }) => carteIndicateurDashboard(
    titre: titre,
    valeur: valeur,
    sousTitre: sousTitre,
    icone: icone,
    couleur: couleur,
  );

  Widget _carteAction({
    required IconData icone,
    required String titre,
    required String sousTitre,
    required VoidCallback onTap,
    bool primaire = false,
    Color couleur = bleuC,
  }) {
    final fondCarte = primaire ? const Color(0xFFF43F5E) : Colors.white;
    final couleurTexte = primaire ? Colors.white : const Color(0xFF111827);
    return Material(
      color: fondCarte,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border.all(
              color: primaire ? fondCarte : const Color(0xFFE5E7EB),
            ),
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A111827),
                blurRadius: 12,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: primaire
                      ? Colors.white.withValues(alpha: 0.18)
                      : couleur.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  icone,
                  color: primaire ? Colors.white : couleur,
                  size: 21,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titre,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: couleurTexte,
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      sousTitre,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: primaire
                            ? Colors.white.withValues(alpha: 0.85)
                            : const Color(0xFF6B7280),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _carteRaccourci({
    required IconData icone,
    required String titre,
    required String sousTitre,
    required Color couleur,
    required VoidCallback onTap,
  }) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(14),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          border: Border.all(color: const Color(0xFFE5E7EB)),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: couleur.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icone, color: couleur, size: 21),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    titre,
                    style: const TextStyle(
                      color: Color(0xFF111827),
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    sousTitre,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Color(0xFF6B7280),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            const Icon(Icons.chevron_right, color: Color(0xFF9CA3AF)),
          ],
        ),
      ),
    ),
  );

  Widget _titreSection(String titre, {String? complement}) => Row(
    children: [
      Expanded(
        child: Text(
          titre,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Color(0xFF111827),
            fontSize: 16,
            fontWeight: FontWeight.w900,
          ),
        ),
      ),
      if (complement != null) ...[
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            complement,
            textAlign: TextAlign.right,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Color(0xFF6B7280), fontSize: 12),
          ),
        ),
      ],
    ],
  );

  Future<void> _ouvrirEmployes() async {
    String? groupeProprietaire;
    try {
      final profil = await Supa.getEmployeConnecte();
      final groupe = profil?.groupeId;
      if (widget.administrateur && profil?.role != 'ADMINISTRATEUR') {
        throw StateError('Un administrateur actif est requis.');
      }
      if (!widget.administrateur &&
          (profil?.role != 'PROPRIETAIRE' ||
              groupe == null ||
              groupe.isEmpty)) {
        throw StateError('Le propriétaire doit appartenir à un groupe.');
      }
      groupeProprietaire = groupe;
      final commerceActif = widget.administrateur || profil?.commerce == true;
      final tousLesEmployes = await Supa.getEmployes();
      final employes = commerceActif
          ? tousLesEmployes
          : tousLesEmployes
                .where(
                  (employe) =>
                      employe.role != 'VENDEUR' && employe.role != 'LIVREUR',
                )
                .toList();
      final groupes = await Supa.getGroupes();
      if (!mounted) return;
      setState(() {
        GestionEmployes.liste = employes;
        _libellesGroupes = {
          for (final groupe in groupes)
            groupe['id'].toString(): groupe['label'].toString(),
        };
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’actualiser les employés : $error'),
        ),
      );
      return;
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) => PageEmployes(
          administrateur: widget.administrateur,
          groupeProprietaire: groupeProprietaire,
          employes: () => GestionEmployes.liste,
          libellesGroupes: () => _libellesGroupes,
          onNouveau: () => employe(null),
          onModifier: employe,
          onAction: _actionEmploye,
        ),
      ),
    );
    if (!mounted) return;
    setState(() => navIndex = 0);
  }

  Widget _menuAchat(ValueChanged<String> onChoisir) => PopupMenuButton<String>(
    constraints: const BoxConstraints(minWidth: 240, maxWidth: 280),
    onSelected: onChoisir,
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
  );

  /// Même navigation que les autres profils : barre, menu latéral et barre
  /// du bas.
  Widget _interfaceAdministrateur() {
    Future<void> ouvrir(Widget page) => Navigator.of(
      context,
    ).push<void>(MaterialPageRoute<void>(builder: (_) => page));

    Future<void> ouvrirGroupes() async {
      await ouvrir(const GroupesPage());
      if (mounted) setState(() => _revisionGroupesAdministrateur++);
    }

    Future<void> ouvrirSection(String entree) => switch (entree) {
      'Articles & stock' => ouvrir(
        ArticlesStockPage(
          role: 'ADMINISTRATEUR',
          onCreateArticle: creerArticle,
          onImportProducts: importerArticlesExcel,
          onEditArticle: modifierArticle,
        ),
      ),
      'Fournisseurs' => ouvrir(const FournisseursPage(role: 'ADMINISTRATEUR')),
      'Commandes fournisseurs' => ouvrir(
        const CommandesFournisseurPage(role: 'ADMINISTRATEUR'),
      ),
      'Imports en attente' => ouvrir(const ImportsArticlesPage()),
      'Simulation d\'objectif' => ouvrir(
        const SimulationObjectifPage(administrateur: true),
      ),
      'Annonce' ||
      'Notification' ||
      'Autre' ||
      'Annonce et Notification' => ouvrir(
        CommunicationPage(
          role: 'ADMINISTRATEUR',
          categorie: categorieMenuCommunication(entree) ?? 'ANNONCE',
        ),
      ),
      'Immobilier' ||
      'Tableau de bord immobilier' ||
      'Immeubles et logements' ||
      'Locataires' ||
      'Dépenses et charges' ||
      'Dépenses immobilières' ||
      'Statistiques immobilières' => ouvrir(
        ImmobilierPage(
          role: 'ADMINISTRATEUR',
          section: entree == 'Immobilier'
              ? 'Tableau de bord immobilier'
              : entree,
        ),
      ),
      'Groupes' => ouvrirGroupes(),
      'Employés' => _ouvrirEmployes(),
      'Demandes de code-barres' => ouvrir(
        const NotificationsDemandesCodeBarresPage(role: 'ADMINISTRATEUR'),
      ),
      'Notifications' => ouvrir(
        const NotificationsEmployePage(role: 'ADMINISTRATEUR'),
      ),
      'Journal d’audit' => ouvrir(const JournalAuditPage()),
      'Configuration' => ouvrir(const ConfigurationPage(administrateur: true)),
      _ => Future<void>.value(),
    };

    void choisir(String entree) {
      CadreNavigation.fermerMenu(context, dansCadre: _dansCadre);
      if (entree == 'Tableau de bord') {
        Navigator.of(context).popUntil((route) => route.isFirst);
        return;
      }
      unawaited(ouvrirSection(entree));
    }

    Widget entree(String titre, IconData icone) => ListTile(
      leading: Icon(icone),
      title: Text(titre),
      onTap: () => choisir(titre),
    );

    Widget menuImmobilier() => _blocNavigationImmobilier(choisir);

    return Scaffold(
      key: widget.cleCadre,
      backgroundColor: const Color(0xFFF5F6F8),
      appBar: _dansCadre
          ? null
          : AppBar(
              backgroundColor: bleuNuit,
              foregroundColor: Colors.white,
              centerTitle: true,
              title: const BandeauRole('ADMINISTRATEUR'),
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
                decoration: BoxDecoration(color: bleuNuit),
                child: Center(
                  child: Text(
                    'DIVINA LLC',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              _enteteSectionMenu('COMMERCE'),
              entree('Tableau de bord commerce', Icons.dashboard),
              entree('Articles & stock', Icons.inventory),
              _menuAchat(choisir),
              entree('Imports en attente', Icons.pending_actions),
              entree('Simulation d\'objectif', Icons.track_changes),
              menuImmobilier(),
              MenuCommunication(onSelected: choisir),
              _enteteSectionMenu('ADMINISTRATION'),
              entree('Groupes', Icons.groups_outlined),
              entree('Employés', Icons.people),
              entree('Demandes de code-barres', Icons.qr_code_2),
              entree('Notifications', Icons.notifications_outlined),
              const Divider(),
              entree('Journal d’audit', Icons.history),
              _enteteSectionMenu('PROFIL ET PARAMÈTRES'),
              entree('Configuration', Icons.settings),
            ],
          ),
        ),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: 0,
        selectedItemColor: bleuNuit,
        onTap: (index) {
          if (index == 1) unawaited(ouvrirGroupes());
          if (index == 2) unawaited(_ouvrirEmployes());
        },
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.groups), label: 'Groupes'),
          BottomNavigationBarItem(icon: Icon(Icons.people), label: 'Employés'),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  'Tableau de bord commerce',
                  style: TextStyle(
                    color: Color(0xFF111827),
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              TableauAdministrateurGroupes(
                key: ValueKey(_revisionGroupesAdministrateur),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metriqueMois({
    required String titre,
    required String valeur,
    required String detail,
    Color couleurValeur = const Color(0xFF111827),
    bool badge = false,
  }) => Padding(
    padding: const EdgeInsets.all(14),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(titre, style: const TextStyle(color: Color(0xFF6B7280))),
        const SizedBox(height: 8),
        Text(
          valeur,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: couleurValeur,
            fontSize: 20,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 7),
        if (badge)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(
              color: const Color(0xFFDCFCE7),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              detail,
              style: const TextStyle(
                color: Color(0xFF166534),
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          )
        else
          Text(
            detail,
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF6B7280), fontSize: 12),
          ),
      ],
    ),
  );

  Widget _badgeStockAlerte(int stock) {
    final couleur = stock <= 1
        ? const Color(0xFFB91C1C)
        : const Color(0xFFB45309);
    final fondBadge = stock <= 1
        ? const Color(0xFFFEE2E2)
        : const Color(0xFFFFEDD5);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: fondBadge,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        'Stock : $stock',
        style: TextStyle(
          color: couleur,
          fontSize: 12,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  void onNavTap(int i) {
    if (i == 1) {
      setState(() => navIndex = 1);
      final statistique = !_commerceActif && _immobilierActif
          ? ImmobilierPage(
              role: 'PROPRIETAIRE',
              section: 'Statistiques immobilières',
            )
          : const StatistiquesPage();
      unawaited(
        Navigator.push<void>(
          context,
          MaterialPageRoute<void>(builder: (_) => statistique),
        ).then((_) {
          if (mounted) setState(() => navIndex = 0);
        }),
      );
      return;
    }
    if (i == 2) {
      setState(() => navIndex = 2);
      unawaited(_ouvrirEmployes());
      return;
    }
    setState(() => navIndex = 0);
    if (!_commerceActif && _immobilierActif) {
      unawaited(
        Navigator.push<void>(
          context,
          MaterialPageRoute<void>(
            builder: (_) => const ImmobilierPage(
              role: 'PROPRIETAIRE',
              section: 'Tableau de bord immobilier',
            ),
          ),
        ),
      );
      return;
    }
    if (_dashboardScrollController.hasClients) {
      unawaited(
        _dashboardScrollController.animateTo(
          0,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeInOut,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.administrateur) return _interfaceAdministrateur();
    final ventesAujourdhui = ventesProduitsDuJour(Donnees.ventesJour);
    final depensesAujourdhui = depensesDuJour(Donnees.depenses);
    final vendeursAvecVentes = GestionEmployes.liste.where(
      (employe) =>
          employe.role == 'VENDEUR' &&
          ventesAujourdhui.any((vente) => vente['vendeuse'] == employe.prenom),
    );
    final toutesAlertes = Donnees.produits.where((p) => p.stock < 5).toList();
    final alertes = _codeAlerteRechercheExacte == null
        ? filtrerArticles(toutesAlertes, _rechercheAlertes)
        : toutesAlertes
              .where((produit) => produit.code == _codeAlerteRechercheExacte)
              .toList();
    return Scaffold(
      key: widget.cleCadre,
      backgroundColor: const Color(0xFFF5F6F8),
      appBar: _dansCadre
          ? null
          : AppBar(
              backgroundColor: rougeC,
              foregroundColor: Colors.white,
              centerTitle: true,
              title: const BandeauRole('PROPRIETAIRE'),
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
                child: Center(
                  child: Text(
                    'DIVINA LLC',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              if (_commerceActif) ...[
                _enteteSectionMenu('COMMERCE'),
                ListTile(
                  leading: const Icon(Icons.dashboard),
                  title: const Text('Tableau de bord commerce'),
                  onTap: () => ouvrirMenuAdmin('Tableau de bord commerce'),
                ),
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
                _menuAchat(ouvrirMenuAdmin),
                PopupMenuButton(
                  constraints: const BoxConstraints(
                    minWidth: 240,
                    maxWidth: 280,
                  ),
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
                      value: 'Imports en attente',
                      child: Row(
                        children: [
                          Icon(Icons.pending_actions),
                          SizedBox(width: 8),
                          Flexible(child: Text('Imports en attente')),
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
              ],
              if (widget.administrateur ||
                  _immobilierActif ||
                  !_verificationAccesImmobilierConfirmee)
                _menuImmobilierProprietaire(),
              if (widget.administrateur ||
                  _commerceActif ||
                  _immobilierActif ||
                  !_verificationAccesImmobilierConfirmee)
                MenuCommunication(
                  onSelected: (entree) => unawaited(ouvrirMenuAdmin(entree)),
                ),
              if (widget.administrateur ||
                  _commerceActif ||
                  _immobilierActif ||
                  !_verificationAccesImmobilierConfirmee) ...[
                _enteteSectionMenu('PROFIL ET PARAMÈTRES'),
                PopupMenuButton(
                  itemBuilder: (BuildContext context) => [
                    PopupMenuItem(
                      value: 'Mes employés',
                      child: const Row(
                        children: [
                          Icon(Icons.person_add),
                          SizedBox(width: 8),
                          Expanded(child: Text('Mes employés')),
                        ],
                      ),
                      onTap: () {
                        ouvrirMenuAdmin('Mes employés');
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
      body: Stack(
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: SizedBox(
                width: double.infinity,
                child: SingleChildScrollView(
                  key: const ValueKey('owner-dashboard-scroll'),
                  controller: _dashboardScrollController,
                  padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final syncCard = Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: enLigne
                                  ? const Color(0xFFEAF8EF)
                                  : const Color(0xFFFEF2F2),
                              border: Border.all(
                                color: enLigne
                                    ? const Color(0xFFB7E4C7)
                                    : const Color(0xFFFECACA),
                              ),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  decoration: BoxDecoration(
                                    color: enLigne
                                        ? const Color(0xFF16A34A)
                                        : const Color(0xFFDC2626),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        enLigne ? 'EN LIGNE' : 'HORS LIGNE',
                                        style: TextStyle(
                                          color: enLigne
                                              ? const Color(0xFF166534)
                                              : const Color(0xFF991B1B),
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                      Text(
                                        'Dernière synchro : $derniereSynchro',
                                        style: const TextStyle(
                                          color: Color(0xFF4B5563),
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton.icon(
                                  onPressed: synchronisationEnCours
                                      ? null
                                      : sync,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFF334155),
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 10,
                                    ),
                                    textStyle: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  icon: const Icon(Icons.refresh, size: 15),
                                  label: Text(
                                    synchronisationEnCours
                                        ? 'EN COURS...'
                                        : 'SYNCHRONISER',
                                  ),
                                ),
                              ],
                            ),
                          );
                          final receptionCard =
                              commandesFournisseursEnAttente > 0
                              ? const CommandesFournisseursEnAttenteBanniere(
                                  role: 'PROPRIETAIRE',
                                  compact: true,
                                )
                              : null;
                          if (constraints.maxWidth < 768) {
                            return Column(
                              children: [
                                syncCard,
                                if (receptionCard != null) ...[
                                  const SizedBox(height: 12),
                                  receptionCard,
                                ],
                              ],
                            );
                          }
                          if (receptionCard == null) return syncCard;
                          return Row(
                            children: [
                              Expanded(child: syncCard),
                              const SizedBox(width: 16),
                              Expanded(child: receptionCard),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 24),
                      _titreSection('Actions rapides'),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, constraints) => GridView.count(
                          crossAxisCount: constraints.maxWidth >= 1024
                              ? 4
                              : constraints.maxWidth >= 600
                              ? 2
                              : 1,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          mainAxisExtent: 96,
                          children: [
                            _carteAction(
                              icone: Icons.shopping_cart_outlined,
                              titre: 'Vendre · Nouvelle commande',
                              sousTitre: 'Créer une vente client',
                              primaire: true,
                              onTap: nouvelleCommandeVente,
                            ),
                            _carteAction(
                              icone: Icons.local_shipping_outlined,
                              titre: 'Approvisionner',
                              sousTitre: 'Nouveau bon fournisseur',
                              couleur: const Color(0xFF2563EB),
                              onTap: appro,
                            ),
                            _carteAction(
                              icone: Icons.receipt_long_outlined,
                              titre: 'Ajout dépense',
                              sousTitre: 'Enregistrer une dépense',
                              couleur: const Color(0xFFD97706),
                              onTap: depense,
                            ),
                            _carteAction(
                              icone: Icons.calendar_month_outlined,
                              titre: 'Ventes du jour',
                              sousTitre: 'Historique du jour',
                              couleur: const Color(0xFF16A34A),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => VentesJourPage(
                                    role: 'PROPRIETAIRE',
                                    onRapport: rapport,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      _titreSection(
                        'AUJOURD’HUI',
                        complement: _dateAujourdhui(),
                      ),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, constraints) => GridView.count(
                          crossAxisCount: 2,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          mainAxisExtent: 190,
                          children: [
                            _carteKpi(
                              titre: 'Ventes Jour',
                              valeur: '${_formaterFcfa(ventesTotal)} FCFA',
                              sousTitre: 'Commandes livrées',
                              icone: Icons.account_balance_wallet_outlined,
                              couleur: const Color(0xFF16A34A),
                            ),
                            _carteKpi(
                              titre: 'Dépenses Jour',
                              valeur: '${_formaterFcfa(depensesTotal)} FCFA',
                              sousTitre: 'Sorties de caisse',
                              icone: Icons.receipt_long_outlined,
                              couleur: const Color(0xFFD97706),
                            ),
                            _carteKpi(
                              titre: 'Profit Jour',
                              valeur: '${_formaterFcfa(profitJour)} FCFA',
                              sousTitre: 'Bénéfice net du jour',
                              icone: Icons.trending_up,
                              couleur: const Color(0xFF2563EB),
                            ),
                            _carteKpi(
                              titre: 'Marge',
                              valeur: '${marge.toStringAsFixed(1)} %',
                              sousTitre: 'Rentabilité du jour',
                              icone: Icons.percent,
                              couleur: const Color(0xFF9333EA),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEAF8EF),
                          border: Border.all(color: const Color(0xFFB7E4C7)),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'BÉNÉFICE NET DU JOUR',
                                    style: TextStyle(
                                      color: Color(0xFF166534),
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  SizedBox(height: 3),
                                  Text(
                                    '(Profit - Dépenses + Récompenses)',
                                    style: TextStyle(
                                      color: Color(0xFF4B5563),
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.trending_up,
                              color: Color(0xFF15803D),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${_formaterFcfa(beneficeNetJour)} FCFA',
                              style: const TextStyle(
                                color: Color(0xFF15803D),
                                fontSize: 21,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          border: Border.all(color: const Color(0xFFE5E7EB)),
                          borderRadius: BorderRadius.circular(14),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x0A111827),
                              blurRadius: 12,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Row(
                              children: [
                                Icon(
                                  Icons.calendar_month_outlined,
                                  color: bleuNuit,
                                  size: 20,
                                ),
                                SizedBox(width: 8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'CHIFFRE D’AFFAIRES DU MOIS',
                                        style: TextStyle(
                                          color: Color(0xFF111827),
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                      SizedBox(height: 3),
                                      Text(
                                        'Performances du mois en cours',
                                        style: TextStyle(
                                          color: Color(0xFF6B7280),
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final maintenant = heureCameroun(
                                  DateTime.now(),
                                );
                                final ({int ca, int cout, int depenses}) bilan;
                                final int caMoisPrec;
                                try {
                                  bilan = calculerBilanMensuel(
                                    ventes: Donnees.ventesJour,
                                    depenses: Donnees.depenses,
                                    mois: maintenant,
                                  );
                                  caMoisPrec = calculerBilanMensuel(
                                    ventes: Donnees.ventesJour,
                                    depenses: const [],
                                    mois: DateTime.utc(
                                      maintenant.year,
                                      maintenant.month - 1,
                                    ),
                                  ).ca;
                                } on FormatException catch (erreur) {
                                  return Text(
                                    'Calcul mensuel indisponible : ${erreur.message}',
                                  );
                                }
                                final caMoisActuel = bilan.ca;
                                final beneficeMois =
                                    bilan.ca - bilan.cout - bilan.depenses;
                                final evolMois = caMoisPrec == 0
                                    ? 0.0
                                    : (caMoisActuel - caMoisPrec) /
                                          caMoisPrec *
                                          100;
                                final metrics = [
                                  _metriqueMois(
                                    titre: 'CA Mois',
                                    valeur:
                                        '${_formaterFcfa(caMoisActuel)} FCFA',
                                    detail:
                                        '${evolMois >= 0 ? '+' : ''}${evolMois.toStringAsFixed(1)} % vs mois précédent',
                                    couleurValeur: const Color(0xFF15803D),
                                    badge: true,
                                  ),
                                  _metriqueMois(
                                    titre: 'Mois précédent',
                                    valeur: '${_formaterFcfa(caMoisPrec)} FCFA',
                                    detail: 'Période précédente',
                                  ),
                                  _metriqueMois(
                                    titre: 'Bénéfice Net Mois',
                                    valeur:
                                        '${_formaterFcfa(beneficeMois)} FCFA',
                                    detail: 'Résultat net mensuel',
                                    couleurValeur: const Color(0xFF2563EB),
                                  ),
                                ];
                                if (constraints.maxWidth < 768) {
                                  return Column(
                                    children: [
                                      for (
                                        var index = 0;
                                        index < metrics.length;
                                        index++
                                      ) ...[
                                        metrics[index],
                                        if (index != metrics.length - 1)
                                          const Divider(
                                            height: 1,
                                            color: Color(0xFFE5E7EB),
                                          ),
                                      ],
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    for (
                                      var index = 0;
                                      index < metrics.length;
                                      index++
                                    ) ...[
                                      Expanded(child: metrics[index]),
                                      if (index != metrics.length - 1)
                                        const SizedBox(
                                          height: 92,
                                          child: VerticalDivider(
                                            width: 1,
                                            color: Color(0xFFE5E7EB),
                                          ),
                                        ),
                                    ],
                                  ],
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 20),
                      _titreSection('Analyse & Objectifs'),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, constraints) => GridView.count(
                          crossAxisCount: constraints.maxWidth >= 768 ? 2 : 1,
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          mainAxisSpacing: 12,
                          crossAxisSpacing: 12,
                          mainAxisExtent: 128,
                          children: [
                            _carteRaccourci(
                              icone: Icons.bar_chart,
                              titre: 'Voir statistiques',
                              sousTitre:
                                  'Chiffre d’affaires, top articles et tendances',
                              couleur: bleuNuit,
                              onTap: () async {
                                await Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) => const StatistiquesPage(),
                                  ),
                                );
                                if (mounted) setState(() {});
                              },
                            ),
                            _carteRaccourci(
                              icone: Icons.track_changes,
                              titre: 'Simulation d’objectif',
                              sousTitre:
                                  'Projeter vos ventes et objectifs mensuels',
                              couleur: const Color(0xFF0F766E),
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const SimulationObjectifPage(),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final depensesCard = Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(
                                color: const Color(0xFFE5E7EB),
                              ),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Row(
                                  children: [
                                    Icon(
                                      Icons.receipt_long_outlined,
                                      color: Color(0xFF6B7280),
                                      size: 19,
                                    ),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Dépenses du jour',
                                        style: TextStyle(
                                          color: Color(0xFF111827),
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                if (depensesAujourdhui.isEmpty)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 16,
                                    ),
                                    child: Column(
                                      children: [
                                        const Icon(
                                          Icons.receipt_long_outlined,
                                          color: Color(0xFF9CA3AF),
                                          size: 28,
                                        ),
                                        const SizedBox(height: 6),
                                        const Text(
                                          'Aucune dépense enregistrée aujourd’hui',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: Color(0xFF6B7280),
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        OutlinedButton.icon(
                                          onPressed: depense,
                                          icon: const Icon(Icons.add, size: 17),
                                          label: const Text('Enregistrer'),
                                        ),
                                      ],
                                    ),
                                  )
                                else
                                  (() {
                                    final groupes = depensesGroupeesParDate(
                                      depensesAujourdhui,
                                    );
                                    final dates = groupes.keys.toList()
                                      ..sort((a, b) => b.compareTo(a));
                                    return ListeCinqElements(
                                      elements: [
                                        for (final date in dates)
                                          for (final (index, depenseJour)
                                              in groupes[date]!.indexed)
                                            Column(
                                              children: [
                                                if (index == 0)
                                                  ListTile(
                                                    contentPadding:
                                                        EdgeInsets.zero,
                                                    title: Text(date),
                                                    trailing: Text(
                                                      'Total : ${_formaterFcfa(groupes[date]!.fold<int>(0, (total, depense) => total + _entier(depense['montant'])))} FCFA',
                                                      style: const TextStyle(
                                                        color: Color(
                                                          0xFF6B7280,
                                                        ),
                                                        fontSize: 12,
                                                      ),
                                                    ),
                                                  ),
                                                ListTile(
                                                  contentPadding:
                                                      EdgeInsets.zero,
                                                  title: Text(
                                                    depenseJour['libelle']
                                                            ?.toString() ??
                                                        'Dépense',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                  subtitle: Text(
                                                    libelleStatutDepense(
                                                      depenseJour['statut_validation'],
                                                    ),
                                                  ),
                                                  trailing: Text(
                                                    '-${_formaterFcfa(_entier(depenseJour['montant']))} FCFA',
                                                    style: const TextStyle(
                                                      color: Color(0xFFB91C1C),
                                                      fontWeight:
                                                          FontWeight.w800,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                      ],
                                    );
                                  })(),
                              ],
                            ),
                          );
                          final ventesVendeurCard = Container(
                            padding: const EdgeInsets.all(16),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(
                                color: const Color(0xFFE5E7EB),
                              ),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                const Row(
                                  children: [
                                    Icon(
                                      Icons.groups_outlined,
                                      color: Color(0xFF6B7280),
                                      size: 19,
                                    ),
                                    SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Ventes par vendeur',
                                        style: TextStyle(
                                          color: Color(0xFF111827),
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                if (vendeursAvecVentes.isEmpty)
                                  const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 28),
                                    child: Column(
                                      children: [
                                        Icon(
                                          Icons.groups_outlined,
                                          color: Color(0xFF9CA3AF),
                                          size: 28,
                                        ),
                                        SizedBox(height: 6),
                                        Text(
                                          'Aucune vente enregistrée aujourd’hui',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: Color(0xFF6B7280),
                                          ),
                                        ),
                                      ],
                                    ),
                                  )
                                else
                                  ListeCinqElements(
                                    elements: [
                                      for (final vendeur in vendeursAvecVentes)
                                        ListTile(
                                          contentPadding: EdgeInsets.zero,
                                          leading: CircleAvatar(
                                            radius: 17,
                                            backgroundColor: vertC.withValues(
                                              alpha: 0.12,
                                            ),
                                            child: const Icon(
                                              Icons.person_outline,
                                              color: vertC,
                                              size: 18,
                                            ),
                                          ),
                                          title: Text(
                                            vendeur.prenom,
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                          subtitle: Text(
                                            '${ventesAujourdhui.where((vente) => vente['vendeuse'] == vendeur.prenom).length} ventes',
                                          ),
                                          trailing: Text(
                                            '${_formaterFcfa(ventesAujourdhui.where((vente) => vente['vendeuse'] == vendeur.prenom).fold<int>(0, (total, vente) => total + _entier(vente['total'])))} FCFA',
                                            style: const TextStyle(
                                              color: Color(0xFF15803D),
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                              ],
                            ),
                          );
                          if (constraints.maxWidth < 768) {
                            return Column(
                              children: [
                                depensesCard,
                                const SizedBox(height: 12),
                                ventesVendeurCard,
                              ],
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: depensesCard),
                              const SizedBox(width: 12),
                              Expanded(child: ventesVendeurCard),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 20),
                      LayoutBuilder(
                        builder: (context, contraintesAlertes) {
                          final coteACote = contraintesAlertes.maxWidth >= 840;
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                flex: 7,
                                child: Container(
                                  key: _cleSectionAlertes,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    border: Border.all(
                                      color: const Color(0xFFE5E7EB),
                                    ),
                                    borderRadius: BorderRadius.circular(14),
                                    boxShadow: const [
                                      BoxShadow(
                                        color: Color(0x0A111827),
                                        blurRadius: 12,
                                        offset: Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: Column(
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.all(14),
                                        child: LayoutBuilder(
                                          builder: (context, constraints) {
                                            final search = SizedBox(
                                              width: constraints.maxWidth >= 620
                                                  ? 290
                                                  : double.infinity,
                                              child: TextField(
                                                key: const ValueKey(
                                                  'dashboard-stock-search',
                                                ),
                                                controller:
                                                    _controleurRechercheAlertes,
                                                onChanged: (valeur) => setState(
                                                  () {
                                                    _rechercheAlertes = valeur;
                                                    _codeAlerteRechercheExacte =
                                                        null;
                                                  },
                                                ),
                                                decoration: InputDecoration(
                                                  hintText:
                                                      'Rechercher un article ou un code-barres...',
                                                  prefixIcon: const Icon(
                                                    Icons.search,
                                                  ),
                                                  isDense: true,
                                                  border:
                                                      const OutlineInputBorder(),
                                                  suffixIcon:
                                                      scannerCodeBarresDisponible
                                                      ? Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            IconButton(
                                                              tooltip:
                                                                  'Scanner un article',
                                                              onPressed:
                                                                  _scannerAlerteStock,
                                                              icon: const Icon(
                                                                Icons
                                                                    .qr_code_scanner,
                                                              ),
                                                            ),
                                                            IconButton(
                                                              tooltip:
                                                                  'Rechercher par photo',
                                                              onPressed:
                                                                  _rechercherAlerteParPhoto,
                                                              icon: const Icon(
                                                                Icons
                                                                    .add_a_photo_outlined,
                                                              ),
                                                            ),
                                                          ],
                                                        )
                                                      : null,
                                                ),
                                              ),
                                            );
                                            final heading = Row(
                                              children: [
                                                const Icon(
                                                  Icons.warning_amber_rounded,
                                                  color: Color(0xFFDC2626),
                                                ),
                                                const SizedBox(width: 8),
                                                const Expanded(
                                                  child: Text(
                                                    'Alertes Stock',
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      color: Color(0xFF111827),
                                                      fontWeight:
                                                          FontWeight.w900,
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Flexible(
                                                  child: Container(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 9,
                                                          vertical: 4,
                                                        ),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                        0xFFFEE2E2,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                            20,
                                                          ),
                                                    ),
                                                    child: Text(
                                                      '${toutesAlertes.length} articles',
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        color: Color(
                                                          0xFFB91C1C,
                                                        ),
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            );
                                            if (constraints.maxWidth >= 760) {
                                              return Row(
                                                children: [
                                                  Expanded(child: heading),
                                                  search,
                                                ],
                                              );
                                            }
                                            return Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                heading,
                                                const SizedBox(height: 10),
                                                search,
                                              ],
                                            );
                                          },
                                        ),
                                      ),
                                      const Divider(
                                        height: 1,
                                        color: Color(0xFFE5E7EB),
                                      ),
                                      if (alertes.isEmpty)
                                        Padding(
                                          padding: const EdgeInsets.all(20),
                                          child: CadreListeVide(
                                            toutesAlertes.isEmpty
                                                ? 'Aucune alerte'
                                                : 'Aucun article trouvé.',
                                          ),
                                        )
                                      else
                                        SizedBox(
                                          height:
                                              (MediaQuery.sizeOf(
                                                        context,
                                                      ).height -
                                                      MediaQuery.paddingOf(
                                                        context,
                                                      ).top -
                                                      kToolbarHeight -
                                                      kBottomNavigationBarHeight -
                                                      190)
                                                  .clamp(220.0, 720.0),
                                          child: Scrollbar(
                                            controller:
                                                _alertesScrollController,
                                            thumbVisibility: true,
                                            child: ListView.separated(
                                              key: const ValueKey(
                                                'dashboard-stock-alerts-list',
                                              ),
                                              controller:
                                                  _alertesScrollController,
                                              itemCount: alertes.length,
                                              separatorBuilder:
                                                  (context, index) =>
                                                      const Divider(
                                                        height: 1,
                                                        indent: 14,
                                                        endIndent: 14,
                                                        color: Color(
                                                          0xFFF3F4F6,
                                                        ),
                                                      ),
                                              itemBuilder: (context, index) => Builder(
                                                builder: (context) {
                                                  final produit =
                                                      alertes[index];
                                                  return Padding(
                                                    padding:
                                                        const EdgeInsets.symmetric(
                                                          horizontal: 14,
                                                          vertical: 10,
                                                        ),
                                                    child: LayoutBuilder(
                                                      builder: (context, constraints) {
                                                        final details = Row(
                                                          children: [
                                                            ArticleImage(
                                                              chemin: produit
                                                                  .imageUrl,
                                                              code:
                                                                  produit.code,
                                                              nombrePhotos:
                                                                  _nombresPhotos[produit
                                                                      .code],
                                                              taille: 40,
                                                            ),
                                                            const SizedBox(
                                                              width: 10,
                                                            ),
                                                            Expanded(
                                                              child: Column(
                                                                crossAxisAlignment:
                                                                    CrossAxisAlignment
                                                                        .start,
                                                                children: [
                                                                  Text(
                                                                    produit.nom,
                                                                    maxLines: 1,
                                                                    overflow:
                                                                        TextOverflow
                                                                            .ellipsis,
                                                                    style: const TextStyle(
                                                                      color: Color(
                                                                        0xFF111827,
                                                                      ),
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .w800,
                                                                    ),
                                                                  ),
                                                                  const SizedBox(
                                                                    height: 2,
                                                                  ),
                                                                  Text(
                                                                    'Code : ${produit.code}',
                                                                    maxLines: 1,
                                                                    overflow:
                                                                        TextOverflow
                                                                            .ellipsis,
                                                                    style: const TextStyle(
                                                                      color: Color(
                                                                        0xFF6B7280,
                                                                      ),
                                                                      fontFamily:
                                                                          'monospace',
                                                                      fontSize:
                                                                          12,
                                                                    ),
                                                                  ),
                                                                ],
                                                              ),
                                                            ),
                                                            const SizedBox(
                                                              width: 8,
                                                            ),
                                                            _badgeStockAlerte(
                                                              produit.stock,
                                                            ),
                                                          ],
                                                        );
                                                        final action = OutlinedButton(
                                                          onPressed: () {
                                                            if (coteACote) {
                                                              setState(() {
                                                                _produitAlerteSelectionne =
                                                                    produit;
                                                              });
                                                            } else {
                                                              _approvisionner(
                                                                produitInitial:
                                                                    produit,
                                                              );
                                                            }
                                                          },
                                                          style: OutlinedButton.styleFrom(
                                                            foregroundColor:
                                                                const Color(
                                                                  0xFF374151,
                                                                ),
                                                            side:
                                                                const BorderSide(
                                                                  color: Color(
                                                                    0xFFD1D5DB,
                                                                  ),
                                                                ),
                                                            padding:
                                                                const EdgeInsets.symmetric(
                                                                  horizontal:
                                                                      12,
                                                                  vertical: 9,
                                                                ),
                                                          ),
                                                          child: const Text(
                                                            'Approvisionner',
                                                          ),
                                                        );
                                                        if (constraints
                                                                .maxWidth <
                                                            620) {
                                                          return Column(
                                                            children: [
                                                              details,
                                                              const SizedBox(
                                                                height: 8,
                                                              ),
                                                              Align(
                                                                alignment: Alignment
                                                                    .centerRight,
                                                                child: action,
                                                              ),
                                                            ],
                                                          );
                                                        }
                                                        return Row(
                                                          children: [
                                                            Expanded(
                                                              child: details,
                                                            ),
                                                            const SizedBox(
                                                              width: 12,
                                                            ),
                                                            action,
                                                          ],
                                                        );
                                                      },
                                                    ),
                                                  );
                                                },
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              if (coteACote) ...[
                                const SizedBox(width: 16),
                                Expanded(
                                  flex: 5,
                                  child: SizedBox(
                                    height:
                                        (MediaQuery.sizeOf(context).height -
                                                180)
                                            .clamp(360.0, 720.0),
                                    child: _produitAlerteSelectionne == null
                                        ? const Card(
                                            child: Center(
                                              child: Text(
                                                'Sélectionnez un article à approvisionner.',
                                                textAlign: TextAlign.center,
                                              ),
                                            ),
                                          )
                                        : ApprovisionnementPage(
                                            key: ValueKey(
                                              _produitAlerteSelectionne!.code,
                                            ),
                                            role: 'Propriétaire',
                                            produitInitial:
                                                _produitAlerteSelectionne,
                                            saisieSeule: true,
                                            apresApprovisionnement: () {
                                              setState(() {});
                                              unawaited(
                                                _actualiserNotifications(),
                                              );
                                            },
                                          ),
                                  ),
                                ),
                              ],
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_alertesEnTeteColle)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Material(
                elevation: 4,
                color: Colors.white,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.warning_amber_rounded,
                            color: Color(0xFFDC2626),
                          ),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text(
                              'Alertes Stock',
                              style: TextStyle(
                                color: Color(0xFF111827),
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                          Text(
                            '${toutesAlertes.length} articles',
                            style: const TextStyle(
                              color: Color(0xFFB91C1C),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _controleurRechercheAlertes,
                        onChanged: (valeur) => setState(() {
                          _rechercheAlertes = valeur;
                          _codeAlerteRechercheExacte = null;
                        }),
                        decoration: InputDecoration(
                          hintText: 'Rechercher un article...',
                          prefixIcon: Icon(Icons.search),
                          isDense: true,
                          border: const OutlineInputBorder(),
                          suffixIcon: scannerCodeBarresDisponible
                              ? Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Scanner un article',
                                      onPressed: _scannerAlerteStock,
                                      icon: const Icon(Icons.qr_code_scanner),
                                    ),
                                    IconButton(
                                      tooltip: 'Rechercher par photo',
                                      onPressed: _rechercherAlerteParPhoto,
                                      icon: const Icon(
                                        Icons.add_a_photo_outlined,
                                      ),
                                    ),
                                  ],
                                )
                              : null,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          if (!_commerceActif && _immobilierActif)
            const Positioned.fill(
              child: ImmobilierPage(
                role: 'PROPRIETAIRE',
                section: 'Tableau de bord immobilier',
              ),
            ),
        ],
      ),
    );
  }
}
