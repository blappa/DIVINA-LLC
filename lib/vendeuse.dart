import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'messages_erreur.dart';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:divina_shopping/app.dart';
import 'avatar_profil.dart';
import 'cadre_navigation.dart';
import 'article_image.dart';
import 'details_article.dart';
import 'galerie_articles.dart';
import 'indicateurs_article.dart';
import 'ligne_copiable.dart';
import 'heure_cameroun.dart';
import 'cadre_liste_vide.dart';
import 'commandes_vente.dart';
import 'suivi_ventes_jour.dart';
import 'notifications_employes.dart';
import 'promotion_prix.dart';
import 'recherche_article.dart';
import 'reimpression_etiquettes.dart';
import 'supabase_service.dart';
import 'ventes_jour.dart';

const _brouillonsActifs = bool.fromEnvironment('BROUILLONS_VENTE');

class _OperationPanier {
  const _OperationPanier(this.id, this.code, this.action, this.archive);
  final String id;
  final String code;
  final String action;
  final bool archive;
}

String _nouvelIdentifiantOperation() {
  final random = math.Random.secure();
  final octets = List<int>.generate(16, (_) => random.nextInt(256));
  octets[6] = (octets[6] & 0x0f) | 0x40;
  octets[8] = (octets[8] & 0x3f) | 0x80;
  final texte = octets
      .map((octet) => octet.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${texte.substring(0, 8)}-${texte.substring(8, 12)}-'
      '${texte.substring(12, 16)}-${texte.substring(16, 20)}-${texte.substring(20)}';
}

class ResultatScanCaisse {
  const ResultatScanCaisse(
    this.message, {
    this.alerte = false,
    this.introuvable = false,
    this.emettreSignal = true,
    this.succes = false,
  });

  final String message;
  final bool alerte;
  final bool introuvable;
  final bool emettreSignal;
  final bool succes;
}

class VendeusePage extends StatefulWidget {
  const VendeusePage({
    super.key,
    this.role = 'VENDEUR',
    this.afficherActionsCompte = true,
    this.ouvrirScanner,
    this.suivrePanier,
  });
  final String role;
  final bool afficherActionsCompte;
  final Future<String?> Function(BuildContext)? ouvrirScanner;
  final Stream<void> Function(String)? suivrePanier;
  @override
  State<VendeusePage> createState() => _VendeusePageState();
}

class _VendeusePageState extends State<VendeusePage> {
  final _alertesArticles = ControleurAlertesArticles();
  String recherche = '';
  List<Map<String, dynamic>> panier = [];
  final Map<String, String> _photosSelectionnees = {};
  Map<String, double>? _remises;
  Map<String, int> _nombresPhotos = {};
  int onglet = 0;
  List<Map<String, dynamic>> mesVentes = [];
  List<Map<String, dynamic>> mesCommandes = [];
  bool chargementMesVentes = false;
  String? erreurMesVentes;
  int _generationChargementVentes = 0;
  int livraisonsEnAttente = 0;
  int etiquettesEnAttente = 0;
  Future<int>? _nombreBrouillons;
  StreamSubscription<List<ConnectivityResult>>? _connectivite;
  Timer? _notificationsTimer;
  final ScrollController _produitsScrollController = ScrollController();
  final TextEditingController _rechercheController = TextEditingController();
  final ValueNotifier<int> _revisionAffichagePanier = ValueNotifier(0);
  String? _panierPartageId;
  String? _invitationPanier;
  String? _cleFermeturePanier;
  String? _erreurPanierPartage;
  bool _createurPanier = false;
  bool _panierFerme = false;
  bool _connexionPanierActive = false;
  bool _scannerVenteOuvert = false;
  bool _panierOuvert = false;
  bool _panierBureauVisible = false;
  bool _recherchePhotoEnCours = false;
  bool _operationPanierEnCours = false;
  bool _fermeturePanierEnCours = false;
  bool _fermeturePanierAConfirmer = false;
  bool _envoiCommandeEnCours = false;
  bool _rafraichissementPanierDiffere = false;
  int _revisionPanierPartage = -1;
  _OperationPanier? _operationPanier;
  StreamSubscription<void>? _suiviPanier;
  String _tamponCodeBarresUsb = '';
  DateTime? _derniereToucheCodeBarresUsb;
  final List<String> _scansUsbEnAttente = [];
  bool _traitementScansUsbEnCours = false;
  VoidCallback? _effacerRecherchePanier;
  final TextEditingController _recherchePanierController =
      TextEditingController();
  late final KeyEventResult Function(KeyEvent) _gestionnaireClavierUsb =
      _intercepterToucheScannerUsb;

  @override
  void initState() {
    super.initState();
    _alertesArticles.demarrer();
    FocusManager.instance.addEarlyKeyEventHandler(_gestionnaireClavierUsb);
    unawaited(_actualiserProfil());
    unawaited(_chargerRemises());
    unawaited(_chargerNombresPhotos());
    if (_panierPartageId != null) unawaited(_resynchroniserPanier());
    unawaited(chargerMesVentes());
    if (_brouillonsActifs) {
      _nombreBrouillons = Future.sync(Supa.compterBrouillonsVente);
    }
    _notificationsTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(verifierNotificationsTelephone());
      if (_brouillonsActifs) _actualiserBrouillons();
    });
    _connectivite = Connectivity().onConnectivityChanged.listen((resultats) {
      if (resultats.any((resultat) => resultat != ConnectivityResult.none)) {
        unawaited(_actualiserProfil());
        unawaited(_chargerRemises());
        unawaited(_chargerNombresPhotos());
      }
    });
  }

  @override
  void dispose() {
    _alertesArticles.dispose();
    FocusManager.instance.removeEarlyKeyEventHandler(_gestionnaireClavierUsb);
    unawaited(_connectivite?.cancel());
    unawaited(_suiviPanier?.cancel());
    _notificationsTimer?.cancel();
    _revisionAffichagePanier.dispose();
    _produitsScrollController.dispose();
    _rechercheController.dispose();
    _recherchePanierController.dispose();
    super.dispose();
  }

  Future<void> _actualiserProfil() async {
    try {
      final commandes = await Supa.getCommandesVente();
      final suivis = await Supa.getSuiviCommandesVente();
      final suivisParCommande = {
        for (final suivi in suivis) suivi['commande_id'].toString(): suivi,
      };
      await notifierNouveauxCodesBarres();
      final notifications = await Supa.getNotificationsEmploye();
      if (!mounted) return;
      setState(() {
        livraisonsEnAttente = commandes
            .where(
              (commande) => commandeEnAttenteDeLivraison(
                commande,
                statutLivraison:
                    suivisParCommande[commande['id']
                            .toString()]?['livraison_statut']
                        ?.toString(),
              ),
            )
            .length;
        etiquettesEnAttente = notifications
            .where((notification) => notification['imprime_le'] == null)
            .length;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de synchroniser le profil : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _ouvrirLivraisons() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const CommandesVentePage(
          role: 'VENDEUR',
          livraisonsSeulement: true,
        ),
      ),
    );
    await _actualiserProfil();
  }

  void _actualiserBrouillons() {
    setState(() {
      _nombreBrouillons = Future.sync(Supa.compterBrouillonsVente);
    });
  }

  Future<void> _ouvrirBrouillons() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => BrouillonsVentePage(role: widget.role)),
    );
    if (mounted) _actualiserBrouillons();
  }

  Future<void> _nouvelleCommande() async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NouvelleCommandeVentePage(role: widget.role),
      ),
    );
    if (mounted) {
      if (_brouillonsActifs) _actualiserBrouillons();
      unawaited(_chargerRemises());
    }
  }

  Future<void> _ouvrirEtiquettes() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const NotificationsEmployePage(role: 'VENDEUR'),
      ),
    );
    await _actualiserProfil();
  }

  List<Produit> get resultats {
    if (recherche.isEmpty) return Donnees.produits;
    List<Produit> liste = [];
    for (var p in Donnees.produits) {
      if (p.nom.toLowerCase().contains(recherche.toLowerCase()) ||
          p.code.contains(recherche))
        liste.add(p);
    }
    return liste;
  }

  Future<void> _rechercherParPhoto() async {
    if (_recherchePhotoEnCours) return;
    setState(() => _recherchePhotoEnCours = true);
    try {
      final produit = await rechercherArticleParPhoto(
        context,
        Donnees.produits,
        role: widget.role,
      );
      if (!mounted || produit == null) return;
      setState(() {
        _rechercheController.text = produit.code;
        recherche = produit.code;
      });
      if (_produitsScrollController.hasClients) {
        _produitsScrollController.jumpTo(0);
      }
    } finally {
      if (mounted) setState(() => _recherchePhotoEnCours = false);
    }
  }

  Future<void> _chargerRemises() async {
    try {
      final remises = await Supa.getRemisesArticles();
      if (mounted) setState(() => _remises = remises);
    } catch (error) {
      if (!mounted) return;
      setState(() => _remises = null);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Promotions indisponibles : ${texteErreur(error)}'),
        ),
      );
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

  int? _prix(Produit produit) => _remises == null
      ? null
      : prixApresPromotion(produit.prixVente, _remises![produit.code] ?? 0);

  int? get total {
    if (_remises == null) return null;
    int s = 0;
    for (var e in panier) {
      s = s + _prix(e['produit'] as Produit)! * (e['qte'] as int);
    }
    return s;
  }

  int get nombreArticles =>
      panier.fold(0, (nombre, ligne) => nombre + (ligne['qte'] as int));

  int get totalMesVentesDuJour =>
      totalVentesConfirmeesDuJour(mesCommandes, DateTime.now());

  int _cleMesVentes = 0;

  Future<void> chargerMesVentes() async {
    final generation = ++_generationChargementVentes;
    setState(() {
      _cleMesVentes++;
      chargementMesVentes = true;
      erreurMesVentes = null;
    });
    try {
      if (widget.role == 'GESTIONNAIRE') {
        final employe = await Supa.getEmployeConnecte();
        if (employe == null || !employe.actif || employe.groupeId == null) {
          throw StateError('Aucun groupe attribué à ce gestionnaire.');
        }
      }
      final ventes = await Supa.getMesVentesDuJour();
      final debut = debutJourCameroun(DateTime.now());
      final commandes = await Supa.getCommandesVentesJour(
        debut,
        debut.add(const Duration(days: 1)),
      );
      if (!mounted || generation != _generationChargementVentes) return;
      setState(() {
        mesVentes = ventes;
        mesCommandes = commandes;
        chargementMesVentes = false;
      });
    } catch (error) {
      if (!mounted || generation != _generationChargementVentes) return;
      setState(() {
        erreurMesVentes = texteErreur(error);
        chargementMesVentes = false;
      });
    }
  }

  bool _estDansPanier(Produit produit) =>
      panier.any((ligne) => (ligne['produit'] as Produit).code == produit.code);

  void _notifierPanier() {
    if (!mounted) return;
    setState(() {});
    _revisionAffichagePanier.value++;
  }

  bool get _pageVenteAccepteScanUsb {
    if (!mounted || onglet != 0 || _scannerVenteOuvert) return false;
    if (_panierOuvert || _panierBureauVisible) return true;
    final route = ModalRoute.of(context);
    return route == null || route.isCurrent;
  }

  bool get _peutValiderVente => _panierPartageId == null || _createurPanier;

  void _viderTamponCodeBarresUsb() {
    _tamponCodeBarresUsb = '';
    _derniereToucheCodeBarresUsb = null;
  }

  KeyEventResult _intercepterToucheScannerUsb(KeyEvent event) {
    if (!_pageVenteAccepteScanUsb) {
      _viderTamponCodeBarresUsb();
      return KeyEventResult.ignored;
    }
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final toucheFin =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if (toucheFin) {
      final code = _tamponCodeBarresUsb.trim();
      final derniereTouche = _derniereToucheCodeBarresUsb;
      final scanRapide =
          code.length >= 3 &&
          derniereTouche != null &&
          DateTime.now().difference(derniereTouche) <=
              const Duration(milliseconds: 500);
      _viderTamponCodeBarresUsb();
      if (!scanRapide) return KeyEventResult.ignored;
      _scansUsbEnAttente.add(code);
      unawaited(_traiterScansUsb());
      return KeyEventResult.handled;
    }

    final caractere = event.character;
    if (event.logicalKey == LogicalKeyboardKey.backspace ||
        event.logicalKey == LogicalKeyboardKey.delete ||
        event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      _viderTamponCodeBarresUsb();
      return KeyEventResult.ignored;
    }
    if (caractere == null ||
        caractere.isEmpty ||
        caractere.runes.any((rune) => rune < 0x20)) {
      return KeyEventResult.ignored;
    }

    final maintenant = DateTime.now();
    final derniereTouche = _derniereToucheCodeBarresUsb;
    if (derniereTouche != null &&
        maintenant.difference(derniereTouche) >
            const Duration(milliseconds: 200)) {
      _tamponCodeBarresUsb = '';
    }
    if (_tamponCodeBarresUsb.length + caractere.length > 128) {
      _viderTamponCodeBarresUsb();
      return KeyEventResult.ignored;
    }
    _tamponCodeBarresUsb += caractere;
    _derniereToucheCodeBarresUsb = maintenant;
    return KeyEventResult.ignored;
  }

  Future<void> _traiterScansUsb() async {
    if (_traitementScansUsbEnCours) return;
    _traitementScansUsbEnCours = true;
    try {
      while (mounted && _scansUsbEnAttente.isNotEmpty) {
        await _traiterCodeBarresUsb(_scansUsbEnAttente.removeAt(0));
      }
    } finally {
      _traitementScansUsbEnCours = false;
      if (mounted && _scansUsbEnAttente.isNotEmpty) {
        unawaited(_traiterScansUsb());
      }
    }
  }

  Future<void> _traiterCodeBarresUsb(String code) async {
    if (!mounted || code.isEmpty) return;
    setState(() {
      recherche = code;
      _rechercheController.value = TextEditingValue(
        text: code,
        selection: TextSelection.collapsed(offset: code.length),
      );
    });
    if (_produitsScrollController.hasClients) {
      _produitsScrollController.jumpTo(0);
    }
    _effacerRecherchePanier?.call();

    if (_panierOuvert || _panierBureauVisible || panier.isNotEmpty) {
      final resultat = await ajouterParCode(code);
      if (mounted && resultat.emettreSignal && resultat.message.isNotEmpty) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(resultat.message)));
      }
      return;
    }

    try {
      final article = await Supa.rechercherArticleScanVente(code);
      if (!mounted) return;
      if (article == null) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('Article introuvable pour le code « $code ».'),
            ),
          );
        return;
      }
      if (article.archive) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text('${article.produit.nom} est archivé ou supprimé.'),
            ),
          );
        return;
      }
      if (!Donnees.produits.any(
        (produit) => produit.code == article.produit.code,
      )) {
        setState(
          () => Donnees.produits = [...Donnees.produits, article.produit],
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text('Recherche impossible : ${texteErreur(error)}'),
          ),
        );
    }
  }

  void _appliquerPanierPartage(Map<String, dynamic> etat) {
    final revision = etat['revision'];
    final lignes = etat['lignes'];
    if (revision is! int ||
        lignes is! List ||
        etat['ferme'] is! bool ||
        etat['createur'] is! bool) {
      throw const FormatException('Réponse du panier partagé invalide.');
    }
    if (revision < _revisionPanierPartage) return;
    final nouveauPanier = <Map<String, dynamic>>[];
    for (final valeur in lignes) {
      if (valeur is! Map ||
          valeur['code'] is! String ||
          valeur['nom'] is! String ||
          valeur['prix_vente'] is! int ||
          valeur['quantite_stock'] is! int ||
          valeur['quantite'] is! int ||
          valeur['archive_confirme'] is! bool) {
        throw const FormatException('Article du panier partagé invalide.');
      }
      nouveauPanier.add({
        'produit': Produit(
          valeur['code'] as String,
          valeur['nom'] as String,
          valeur['prix_vente'] as int,
          valeur['quantite_stock'] as int,
          valeur['categorie']?.toString() ?? '',
          0,
          imageUrl: valeur['image_url']?.toString(),
        ),
        'qte': valeur['quantite'] as int,
        'archive': valeur['archive_confirme'] as bool,
      });
    }
    _revisionPanierPartage = revision;
    _createurPanier = etat['createur'] == true && _cleFermeturePanier != null;
    _panierFerme = etat['ferme'] as bool;
    panier = nouveauPanier;
    _notifierPanier();
  }

  Future<void> _resynchroniserPanier() async {
    final id = _panierPartageId;
    if (id == null) return;
    if (_operationPanierEnCours || _fermeturePanierEnCours) {
      _rafraichissementPanierDiffere = true;
      return;
    }
    try {
      if (_operationPanier != null && !_scannerVenteOuvert) {
        await _executerOperationPanier(_operationPanier!);
      } else {
        final etat = await Supa.lirePanierPartage(id);
        if (!mounted || id != _panierPartageId) return;
        _appliquerPanierPartage(etat);
      }
      if (!mounted || id != _panierPartageId) return;
      if (_operationPanier == null && _connexionPanierActive) {
        _erreurPanierPartage = null;
      }
      _notifierPanier();
    } catch (error) {
      if (!mounted || id != _panierPartageId) return;
      _erreurPanierPartage = texteErreur(error);
      _notifierPanier();
    }
  }

  Future<void> _executerOperationPanier(_OperationPanier operation) async {
    final id = _panierPartageId;
    if (id == null || _operationPanierEnCours) {
      throw StateError('Une opération du panier est déjà en cours.');
    }
    _operationPanierEnCours = true;
    _notifierPanier();
    try {
      final etat = await Supa.modifierPanierPartage(
        panierId: id,
        operationId: operation.id,
        code: operation.code,
        action: operation.action,
        archiveConfirme: operation.archive,
      );
      if (!mounted || id != _panierPartageId) return;
      _appliquerPanierPartage(etat);
      _operationPanier = null;
    } on PostgrestException catch (error) {
      if (const {
        '22023',
        '23503',
        '23505',
        '23514',
        '42501',
        '55000',
        'P0002',
      }.contains(error.code)) {
        _operationPanier = null;
      }
      rethrow;
    } finally {
      _operationPanierEnCours = false;
      _notifierPanier();
      if (_rafraichissementPanierDiffere) {
        _rafraichissementPanierDiffere = false;
        unawaited(_resynchroniserPanier());
      }
    }
  }

  Future<bool> _modifierPanierPartage(
    String code,
    String action, {
    bool archive = false,
  }) async {
    if (_operationPanierEnCours ||
        _fermeturePanierEnCours ||
        _fermeturePanierAConfirmer ||
        (_panierFerme && _operationPanier == null)) {
      _erreurPanierPartage =
          'Synchronisez le panier avant une nouvelle opération.';
      _notifierPanier();
      return false;
    }
    final attente = _operationPanier;
    if (attente != null &&
        (attente.code != code ||
            attente.action != action ||
            attente.archive != archive)) {
      _erreurPanierPartage =
          'Confirmez l’opération précédente avant de continuer.';
      _notifierPanier();
      return false;
    }
    final operation =
        attente ??
        _OperationPanier(_nouvelIdentifiantOperation(), code, action, archive);
    _operationPanier = operation;
    try {
      await _executerOperationPanier(operation);
      if (_connexionPanierActive) _erreurPanierPartage = null;
      _notifierPanier();
      return true;
    } catch (error) {
      _erreurPanierPartage = 'Opération non confirmée : ${texteErreur(error)}';
      _notifierPanier();
      return false;
    }
  }

  Future<void> _choisirPhotoArticle(Produit produit) async {
    final photo = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: produit.code,
          photoInitiale: _photosSelectionnees[produit.code] ?? produit.imageUrl,
          selectionCommande: true,
          confirmerSelectionCommande: true,
        ),
      ),
    );
    if (!mounted || photo == null) return;
    setState(() => _photosSelectionnees[produit.code] = photo);
    _notifierPanier();
    if (!_estDansPanier(produit)) {
      await ajouterAuPanier(produit);
    }
  }

  Future<bool> ajouterAuPanier(Produit produit) async {
    if (_estDansPanier(produit)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '${produit.nom} est déjà dans le panier. '
              'Ouvrez le panier pour modifier la quantité.',
            ),
          ),
        );
      return false;
    }
    if (_panierPartageId != null) {
      return _modifierPanierPartage(produit.code, 'AJOUTER_UNIQUE');
    }
    setState(() => panier.add({'produit': produit, 'qte': 1}));
    return true;
  }

  Future<void> _connecterPanier(
    String id, {
    String? invitation,
    String? cleFermeture,
  }) async {
    _panierPartageId = id;
    _invitationPanier = invitation;
    _cleFermeturePanier = cleFermeture;
    _revisionPanierPartage = -1;
    _connexionPanierActive = false;
    _suiviPanier = (widget.suivrePanier ?? Supa.suivrePanierPartage)(id).listen(
      (_) {
        _connexionPanierActive = true;
        unawaited(_resynchroniserPanier());
      },
      onError: (Object error) {
        if (!mounted || id != _panierPartageId) return;
        _connexionPanierActive = false;
        _erreurPanierPartage = texteErreur(error);
        _notifierPanier();
      },
    );
    await _resynchroniserPanier();
  }

  Future<void> _gererPartagePanier() async {
    if (_panierPartageId != null) {
      if (_invitationPanier != null && !_panierFerme) {
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Code du panier partagé'),
            content: SelectableText(_invitationPanier!),
            actions: [
              TextButton(
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: _invitationPanier!),
                  );
                  if (context.mounted) Navigator.pop(context);
                },
                child: const Text('COPIER'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('FERMER'),
              ),
            ],
          ),
        );
        return;
      }
      return;
    }
    if (panier.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Videz le panier avant de le partager ou d’en rejoindre un.',
          ),
        ),
      );
      return;
    }
    final controleur = TextEditingController();
    final route = DialogRoute<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Panier partagé'),
        content: TextField(
          controller: controleur,
          decoration: const InputDecoration(
            labelText: 'Code d’invitation (4 chiffres)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, ''),
            child: const Text('CRÉER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controleur.text.trim()),
            child: const Text('REJOINDRE'),
          ),
        ],
      ),
    );
    final choix = await Navigator.of(context, rootNavigator: true).push(route);
    await route.completed;
    controleur.dispose();
    if (choix == null || !mounted) return;
    try {
      if (choix.isEmpty) {
        final resultat = await Supa.creerPanierPartage();
        final id = resultat['id'];
        final invitation = resultat['invitation'];
        final cle = resultat['cle_fermeture'];
        if (id is! String || invitation is! String || cle is! String) {
          throw const FormatException('Invitation du panier invalide.');
        }
        if (!mounted) return;
        await _connecterPanier(id, invitation: invitation, cleFermeture: cle);
        if (mounted) await _gererPartagePanier();
      } else {
        final id = await Supa.rejoindrePanierPartage(choix);
        if (!mounted) return;
        if (id == null) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Code invalide, expiré ou trop de tentatives. Vérifiez le code ou réessayez plus tard.',
              ),
            ),
          );
          return;
        }
        await _connecterPanier(id);
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Partage impossible : ${texteErreur(error)}')),
      );
    }
  }

  Future<void> _quitterPanierPartage({bool conserver = false}) async {
    await _suiviPanier?.cancel();
    _suiviPanier = null;
    _panierPartageId = null;
    _invitationPanier = null;
    _cleFermeturePanier = null;
    _erreurPanierPartage = null;
    _panierFerme = false;
    _connexionPanierActive = false;
    _createurPanier = false;
    _fermeturePanierAConfirmer = false;
    _rafraichissementPanierDiffere = false;
    _revisionPanierPartage = -1;
    if (!conserver) panier.clear();
    _notifierPanier();
  }

  Future<ResultatScanCaisse> ajouterParCode(String code) async {
    try {
      final article = await Supa.rechercherArticleScanVente(code);
      if (!mounted) return const ResultatScanCaisse('');
      if (article == null) {
        return const ResultatScanCaisse(
          'Article introuvable. Recherchez-le manuellement ou consultez l’inventaire.',
          alerte: true,
          introuvable: true,
        );
      }
      final produit = article.produit;
      final index = panier.indexWhere(
        (ligne) => (ligne['produit'] as Produit).code == produit.code,
      );
      if (article.archive && (index < 0 || panier[index]['archive'] != true)) {
        final confirme = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Article archivé'),
            content: Text(
              '${produit.nom} est archivé ou supprimé. L’ajouter à la commande ?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Annuler'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Ajouter'),
              ),
            ],
          ),
        );
        if (confirme != true || !mounted) {
          return const ResultatScanCaisse(
            'Ajout annulé.',
            emettreSignal: false,
          );
        }
      }
      if (_panierPartageId != null) {
        final succes = await _modifierPanierPartage(
          produit.code,
          'AJOUTER',
          archive: article.archive,
        );
        if (!succes) {
          return ResultatScanCaisse(
            _erreurPanierPartage ?? 'Impossible de synchroniser le panier.',
            alerte: true,
          );
        }
        final ligne = panier
            .where(
              (ligne) => (ligne['produit'] as Produit).code == produit.code,
            )
            .firstOrNull;
        final quantite = ligne?['qte'] as int?;
        return ResultatScanCaisse(
          '${produit.nom} ajouté au panier'
          '${quantite == null ? '.' : ' (quantité : $quantite).'}',
          alerte: quantite != null && quantite > produit.stock,
          succes: true,
        );
      }
      final quantite = index >= 0 ? (panier[index]['qte'] as int) + 1 : 1;
      setState(() {
        if (index >= 0) {
          panier[index] = {
            'produit': produit,
            'qte': quantite,
            'archive': article.archive,
          };
        } else {
          panier.add({
            'produit': produit,
            'qte': 1,
            'archive': article.archive,
          });
        }
      });
      _notifierPanier();
      final rupture = quantite > produit.stock;
      return ResultatScanCaisse(
        rupture
            ? '${produit.nom} ajouté : stock insuffisant, validation du propriétaire requise.'
            : '${produit.nom} ajouté au panier (quantité : $quantite).',
        alerte: rupture,
        succes: true,
      );
    } catch (error) {
      return ResultatScanCaisse(
        'Recherche impossible : ${texteErreur(error)}',
        alerte: true,
      );
    }
  }

  Future<void> ouvrirScanner() async {
    if (widget.ouvrirScanner != null) {
      final code = await widget.ouvrirScanner!(context);
      if (code == null || !mounted) return;
      final resultat = await ajouterParCode(code);
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(resultat.message)));
      }
      return;
    }
    _scannerVenteOuvert = true;
    ResultatScanCaisse? resultat;
    try {
      resultat = await Navigator.push<ResultatScanCaisse>(
        context,
        MaterialPageRoute(
          builder: (_) => ScannerPage(
            traiterCode: ajouterParCode,
            fermerApresSucces: true,
            clavierPhysique: true,
            cadrageCentral: true,
            rechercherManuellement: () => Navigator.pop(context),
          ),
        ),
      );
    } finally {
      _scannerVenteOuvert = false;
      if (_operationPanier != null) unawaited(_resynchroniserPanier());
    }
    if (resultat != null && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(resultat.message)));
    }
  }

  Future<void> envoyerCommande() async {
    if (_envoiCommandeEnCours) return;
    _envoiCommandeEnCours = true;
    _notifierPanier();
    try {
      await _envoyerCommande();
    } finally {
      _envoiCommandeEnCours = false;
      _notifierPanier();
    }
  }

  Future<void> _envoyerCommande() async {
    final id = _panierPartageId;
    if (id != null) {
      if (!_createurPanier ||
          _operationPanier != null ||
          _operationPanierEnCours ||
          _fermeturePanierEnCours ||
          (_panierFerme && !_fermeturePanierAConfirmer)) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Seul le créateur peut valider un panier partagé synchronisé.',
            ),
          ),
        );
        return;
      }
      if (panier.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Panier vide !')));
        return;
      }
      _fermeturePanierAConfirmer = true;
      _fermeturePanierEnCours = true;
      _notifierPanier();
      try {
        final etat = await Supa.fermerPanierPartage(id, _cleFermeturePanier!);
        if (!mounted || id != _panierPartageId) return;
        _appliquerPanierPartage(etat);
        await _quitterPanierPartage(conserver: true);
      } catch (error) {
        if (!mounted) return;
        _erreurPanierPartage =
            'Fermeture non confirmée : ${texteErreur(error)}. Réessayez.';
        _notifierPanier();
        return;
      } finally {
        _fermeturePanierEnCours = false;
        _notifierPanier();
        if (_rafraichissementPanierDiffere) {
          _rafraichissementPanierDiffere = false;
          unawaited(_resynchroniserPanier());
        }
      }
    }
    if (panier.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Panier vide !')));
      return;
    }
    final creee = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NouvelleCommandeVentePage(
          role: widget.role,
          quantitesInitiales: {
            for (final ligne in panier)
              (ligne['produit'] as Produit).code: ligne['qte'] as int,
          },
          photosInitiales: {
            for (final ligne in panier)
              if (_photosSelectionnees[(ligne['produit'] as Produit).code]
                  case final String photo)
                (ligne['produit'] as Produit).code: photo,
          },
          articlesScannes: {
            for (final ligne in panier)
              (ligne['produit'] as Produit).code: ligne['produit'] as Produit,
          },
          codesArchivesConfirmes: {
            for (final ligne in panier)
              if (ligne['archive'] == true) (ligne['produit'] as Produit).code,
          },
        ),
      ),
    );
    if (creee == true && mounted) {
      setState(() {
        panier.clear();
        _photosSelectionnees.clear();
      });
    }
  }

  Future<void> ouvrirPanier() async {
    if (_panierOuvert) return;
    setState(() => _panierOuvert = true);
    var recherchePanier = '';
    _recherchePanierController.clear();
    try {
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (sheetContext) => StatefulBuilder(
          builder: (context, setPanierState) {
            _effacerRecherchePanier = () {
              if (!sheetContext.mounted) return;
              _recherchePanierController.clear();
              setPanierState(() => recherchePanier = '');
            };
            return ListenableBuilder(
              listenable: _revisionAffichagePanier,
              builder: (context, _) {
                final indices = [
                  for (var i = 0; i < panier.length; i++)
                    if (correspondRechercheArticle(
                      '${(panier[i]['produit'] as Produit).nom} ${(panier[i]['produit'] as Produit).code}',
                      recherchePanier,
                    ))
                      i,
                ];
                Future<void> modifierPanier(String code, String action) async {
                  await _modifierPanierVenteBureau(code, action);
                  if (sheetContext.mounted) setPanierState(() {});
                }

                return SizedBox(
                  height: MediaQuery.sizeOf(context).height * 0.85,
                  child: SafeArea(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 700),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  const Expanded(
                                    child: Text(
                                      'Mon panier',
                                      style: TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.w900,
                                        color: bleuNuit,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Partager le panier',
                                    onPressed: _gererPartagePanier,
                                    icon: const Icon(Icons.share_outlined),
                                  ),
                                  if (_panierPartageId != null &&
                                      !_createurPanier)
                                    IconButton(
                                      tooltip: 'Quitter le panier partagé',
                                      onPressed:
                                          _operationPanier != null ||
                                              _operationPanierEnCours
                                          ? null
                                          : () => _quitterPanierPartage(),
                                      icon: const Icon(Icons.link_off),
                                    ),
                                  IconButton(
                                    tooltip: 'Fermer le panier',
                                    onPressed: () =>
                                        Navigator.pop(sheetContext),
                                    icon: const Icon(Icons.close),
                                  ),
                                ],
                              ),
                              if (_panierPartageId != null)
                                Text(
                                  _panierFerme
                                      ? 'Panier partagé fermé.'
                                      : _createurPanier
                                      ? 'Panier partagé · créateur'
                                      : 'Panier partagé · participant',
                                ),
                              if (_erreurPanierPartage != null)
                                TextButton(
                                  onPressed: _resynchroniserPanier,
                                  child: Text(
                                    '$_erreurPanierPartage — RÉESSAYER',
                                  ),
                                ),
                              TextField(
                                controller: _recherchePanierController,
                                onChanged: (valeur) => setPanierState(
                                  () => recherchePanier = valeur,
                                ),
                                decoration: InputDecoration(
                                  labelText:
                                      'Rechercher un article ou un code-barres',
                                  prefixIcon: const Icon(Icons.search),
                                  suffixIcon: scannerCodeBarresDisponible
                                      ? IconButton(
                                          tooltip: 'Scanner un code-barres',
                                          onPressed: ouvrirScanner,
                                          icon: const Icon(
                                            Icons.qr_code_scanner,
                                          ),
                                        )
                                      : null,
                                ),
                              ),
                              Expanded(
                                child: panier.isEmpty
                                    ? const Align(
                                        alignment: Alignment.topCenter,
                                        child: CadreListeVide(
                                          'Votre panier est vide.',
                                        ),
                                      )
                                    : indices.isEmpty
                                    ? const Center(
                                        child: Text('Aucun article trouvé.'),
                                      )
                                    : ListView.builder(
                                        key: const ValueKey('panier-vente'),
                                        itemCount: indices.length,
                                        itemBuilder: (context, index) {
                                          final i = indices[index];
                                          final produit =
                                              panier[i]['produit'] as Produit;
                                          final qte = panier[i]['qte'] as int;
                                          return Container(
                                            margin: const EdgeInsets.only(
                                              bottom: 8,
                                            ),
                                            padding: const EdgeInsets.all(12),
                                            decoration: BoxDecoration(
                                              color: fond,
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                Row(
                                                  children: [
                                                    ArticleImage(
                                                      chemin:
                                                          _photosSelectionnees[produit
                                                              .code] ??
                                                          produit.imageUrl,
                                                      code: produit.code,
                                                      nombrePhotos:
                                                          _nombresPhotos[produit
                                                              .code],
                                                      taille: 48,
                                                      onTap: () =>
                                                          _choisirPhotoArticle(
                                                            produit,
                                                          ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Expanded(
                                                      child: Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Text(
                                                            '${produit.nom} x$qte',
                                                          ),
                                                          LigneCopiable(
                                                            valeur:
                                                                produit.code,
                                                            libelle:
                                                                'le code-barres',
                                                            enfant: Text(
                                                              'Code-barres : ${produit.code}',
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style:
                                                                  const TextStyle(
                                                                    fontSize:
                                                                        12,
                                                                    color: Colors
                                                                        .grey,
                                                                  ),
                                                            ),
                                                          ),
                                                          DetailsArticle(
                                                            produit: produit,
                                                            role: widget.role,
                                                            quantite: qte,
                                                          ),
                                                          if (panier[i]['archive'] ==
                                                              true)
                                                            const Text(
                                                              'Article archivé',
                                                              style: TextStyle(
                                                                color: rougeC,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                              ),
                                                            ),
                                                          if (qte >
                                                              produit.stock)
                                                            const Text(
                                                              'Stock insuffisant · validation du propriétaire',
                                                              style: TextStyle(
                                                                color: rougeC,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                              ),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                    const SizedBox(width: 8),
                                                    Flexible(
                                                      child: Text(
                                                        _prix(produit) == null
                                                            ? 'Prix indisponible'
                                                            : '${_prix(produit)! * qte} FCFA',
                                                        textAlign:
                                                            TextAlign.end,
                                                        style: const TextStyle(
                                                          fontWeight:
                                                              FontWeight.w900,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.end,
                                                  children: [
                                                    IconButton(
                                                      tooltip:
                                                          'Retirer une unité',
                                                      icon: const Icon(
                                                        Icons
                                                            .remove_circle_outline,
                                                      ),
                                                      onPressed: () =>
                                                          modifierPanier(
                                                            produit.code,
                                                            'RETIRER',
                                                          ),
                                                    ),
                                                    IconButton(
                                                      tooltip:
                                                          'Ajouter une unité',
                                                      icon: const Icon(
                                                        Icons
                                                            .add_circle_outline,
                                                      ),
                                                      onPressed: () =>
                                                          modifierPanier(
                                                            produit.code,
                                                            'AJOUTER',
                                                          ),
                                                    ),
                                                    IconButton(
                                                      tooltip:
                                                          'Supprimer l’article',
                                                      icon: const Icon(
                                                        Icons.close,
                                                        size: 18,
                                                      ),
                                                      onPressed: () =>
                                                          modifierPanier(
                                                            produit.code,
                                                            'SUPPRIMER',
                                                          ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                              ),
                              Text(
                                total == null
                                    ? 'TOTAL : indisponible'
                                    : 'TOTAL : $total FCFA',
                                style: const TextStyle(
                                  color: bleuNuit,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                ),
                                textAlign: TextAlign.center,
                              ),
                              const SizedBox(height: 8),
                              Text(
                                widget.role == 'PROPRIETAIRE'
                                    ? 'La vente sera préparée comme une commande de livraison.'
                                    : 'La vente sera proposée pour livraison ou soumise au propriétaire selon vos autorisations.',
                                textAlign: TextAlign.center,
                              ),
                              if (_peutValiderVente) ...[
                                const SizedBox(height: 10),
                                SizedBox(
                                  width: double.infinity,
                                  height: 56,
                                  child: ElevatedButton(
                                    onPressed:
                                        panier.isEmpty || _envoiCommandeEnCours
                                        ? null
                                        : () async {
                                            await envoyerCommande();
                                            if (sheetContext.mounted) {
                                              setPanierState(() {});
                                            }
                                          },
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: vertC,
                                      foregroundColor: Colors.white,
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                    ),
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        total == null
                                            ? 'VALIDER LA VENTE'
                                            : 'VALIDER LA VENTE - $total FCFA',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            );
          },
        ),
      );
    } finally {
      _effacerRecherchePanier = null;
      if (mounted) {
        _recherchePanierController.clear();
        setState(() => _panierOuvert = false);
      } else {
        _panierOuvert = false;
      }
    }
  }

  Future<void> _modifierPanierVenteBureau(String code, String action) async {
    if (_panierPartageId != null) {
      await _modifierPanierPartage(code, action);
      return;
    }
    final index = panier.indexWhere(
      (ligne) => (ligne['produit'] as Produit).code == code,
    );
    if (index < 0) return;
    final quantite = panier[index]['qte'] as int;
    if (action == 'SUPPRIMER' || (action == 'RETIRER' && quantite == 1)) {
      panier.removeAt(index);
      _photosSelectionnees.remove(code);
    } else {
      panier[index]['qte'] = quantite + (action == 'AJOUTER' ? 1 : -1);
    }
    _notifierPanier();
  }

  Widget _carteArticleVente(Produit produit, {required bool enGrille}) {
    final dansPanier = _estDansPanier(produit);
    final boutonAjout = TextButton.icon(
      onPressed: () => ajouterAuPanier(produit),
      style: dansPanier || enGrille
          ? TextButton.styleFrom(
              foregroundColor: dansPanier ? Colors.grey : null,
              visualDensity: enGrille ? VisualDensity.compact : null,
              padding: enGrille
                  ? const EdgeInsets.symmetric(horizontal: 8, vertical: 2)
                  : null,
              minimumSize: enGrille ? Size.zero : null,
              tapTargetSize: enGrille ? MaterialTapTargetSize.shrinkWrap : null,
            )
          : null,
      icon: Icon(
        dansPanier ? Icons.shopping_cart : Icons.add_shopping_cart,
        size: enGrille ? 16 : null,
      ),
      label: Text(
        dansPanier ? 'Déjà dans le panier' : 'Ajouter au panier',
        maxLines: enGrille ? 1 : null,
        overflow: enGrille ? TextOverflow.ellipsis : null,
      ),
    );
    final Widget contenu;
    if (enGrille) {
      contenu = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: ArticleImage(
              chemin: _photosSelectionnees[produit.code] ?? produit.imageUrl,
              code: produit.code,
              nombrePhotos: _nombresPhotos[produit.code],
              taille: 48,
              onTap: () => _choisirPhotoArticle(produit),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            produit.nom,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          BadgeStockArticle(stock: produit.stock),
          const Spacer(),
          BadgePrixVenteArticle(prix: _prix(produit)),
          Align(alignment: Alignment.center, child: boutonAjout),
        ],
      );
    } else {
      contenu = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ArticleImage(
                chemin: _photosSelectionnees[produit.code] ?? produit.imageUrl,
                code: produit.code,
                nombrePhotos: _nombresPhotos[produit.code],
                taille: 64,
                onTap: () => _choisirPhotoArticle(produit),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      produit.nom,
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 16,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Code ${produit.code}',
                      style: const TextStyle(fontSize: 12, color: Colors.grey),
                    ),
                    const SizedBox(height: 4),
                    BadgeStockArticle(stock: produit.stock),
                  ],
                ),
              ),
              const SizedBox(width: 48),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              BadgePrixVenteArticle(prix: _prix(produit)),
              boutonAjout,
            ],
          ),
        ],
      );
    }

    return CarteArticle(
      color: Colors.white,
      margin: enGrille ? EdgeInsets.zero : const EdgeInsets.only(bottom: 10),
      actionEnHautADroite: AlertesArticle(
        stock: produit.stock,
        controleur: _alertesArticles,
        code: produit.code,
        role: widget.role,
      ),
      child: contenu,
    );
  }

  Widget _buildPanierBureau() => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      boxShadow: const [
        BoxShadow(color: Colors.black12, blurRadius: 8, offset: Offset(0, 2)),
      ],
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Panier',
                style: TextStyle(
                  color: bleuNuit,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            if (_panierPartageId != null && !_createurPanier)
              IconButton(
                tooltip: 'Quitter le panier partagé',
                onPressed: _operationPanier != null || _operationPanierEnCours
                    ? null
                    : () => _quitterPanierPartage(),
                icon: const Icon(Icons.link_off),
              ),
            IconButton(
              tooltip: 'Partager le panier',
              onPressed: _gererPartagePanier,
              icon: const Icon(Icons.share_outlined),
            ),
          ],
        ),
        if (_erreurPanierPartage != null)
          TextButton(
            onPressed: _resynchroniserPanier,
            child: Text('$_erreurPanierPartage — RÉESSAYER'),
          ),
        Expanded(
          child: panier.isEmpty
              ? const Center(child: Text('Votre panier est vide.'))
              : ListView.separated(
                  itemCount: panier.length,
                  separatorBuilder: (context, index) => const Divider(),
                  itemBuilder: (context, index) {
                    final ligne = panier[index];
                    final produit = ligne['produit'] as Produit;
                    final quantite = ligne['qte'] as int;
                    final prix = _prix(produit);
                    final ligneModifiable =
                        !(_panierPartageId != null && _panierFerme) &&
                        !_operationPanierEnCours;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ArticleImage(
                            chemin:
                                _photosSelectionnees[produit.code] ??
                                produit.imageUrl,
                            code: produit.code,
                            nombrePhotos: _nombresPhotos[produit.code],
                            taille: 48,
                            onTap: () => _choisirPhotoArticle(produit),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  produit.nom,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  '$quantite x ${prix == null ? '—' : '${_formatFcfa(prix)} FCFA'}',
                                ),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    IconButton(
                                      tooltip: 'Retirer une unité',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: ligneModifiable
                                          ? () => _modifierPanierVenteBureau(
                                              produit.code,
                                              'RETIRER',
                                            )
                                          : null,
                                      icon: const Icon(
                                        Icons.remove_circle_outline,
                                      ),
                                    ),
                                    Text('$quantite'),
                                    IconButton(
                                      tooltip: 'Ajouter une unité',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: ligneModifiable
                                          ? () => _modifierPanierVenteBureau(
                                              produit.code,
                                              'AJOUTER',
                                            )
                                          : null,
                                      icon: const Icon(
                                        Icons.add_circle_outline,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Supprimer l’article',
                                      visualDensity: VisualDensity.compact,
                                      onPressed: ligneModifiable
                                          ? () => _modifierPanierVenteBureau(
                                              produit.code,
                                              'SUPPRIMER',
                                            )
                                          : null,
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
        ),
        const Divider(),
        Text(
          total == null
              ? 'Total : indisponible'
              : 'Total : ${_formatFcfa(total!)} FCFA',
          style: const TextStyle(
            color: bleuNuit,
            fontSize: 20,
            fontWeight: FontWeight.w900,
          ),
        ),
        if (_peutValiderVente) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 52,
            child: ElevatedButton(
              onPressed: panier.isEmpty || _envoiCommandeEnCours
                  ? null
                  : envoyerCommande,
              style: ElevatedButton.styleFrom(
                backgroundColor: vertC,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const Text(
                'VALIDER LA VENTE',
                style: TextStyle(fontWeight: FontWeight.w900),
              ),
            ),
          ),
        ],
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final produits = resultats;
    final cameraScannerDisponible =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    final afficherActionsCompte =
        widget.afficherActionsCompte &&
        !CadreNavigation.actionsCompteDejaAffichees(context);
    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F8),
      appBar: AppBar(
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: Text(
          const ['Vendre', 'Mes ventes', 'Menu'][onglet],
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
        actions: [
          if (onglet == 0)
            IconButton(
              tooltip: 'Ouvrir le panier',
              onPressed: ouvrirPanier,
              icon: Badge(
                isLabelVisible: panier.isNotEmpty,
                label: Text('$nombreArticles'),
                child: const Icon(Icons.shopping_cart_outlined),
              ),
            ),
          if (afficherActionsCompte) ...[
            const AvatarProfil(),
            IconButton(
              icon: const Icon(Icons.logout),
              tooltip: 'Déconnexion',
              onPressed: () => fermerSession(context),
            ),
          ],
        ],
      ),
      body: IndexedStack(
        index: onglet,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: SizedBox(
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final estGrandEcran = constraints.maxWidth >= 900;
                      _panierBureauVisible =
                          estGrandEcran && onglet == 0 && !_panierOuvert;
                      final catalogue = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ConstrainedBox(
                            constraints: BoxConstraints(
                              maxHeight: constraints.maxHeight * 0.65,
                            ),
                            child: SingleChildScrollView(
                              primary: false,
                              child: Column(
                                children: [
                                  if (cameraScannerDisponible)
                                    const SizedBox(height: 16),
                                  if (cameraScannerDisponible)
                                    InkWell(
                                      onTap: ouvrirScanner,
                                      child: Container(
                                        width: double.infinity,
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 22,
                                        ),
                                        decoration: BoxDecoration(
                                          gradient: const LinearGradient(
                                            colors: [
                                              bleuNuit,
                                              Color(0xFF1E4A9A),
                                            ],
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            20,
                                          ),
                                        ),
                                        child: const Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.center,
                                          children: [
                                            Icon(
                                              Icons.qr_code_scanner_rounded,
                                              color: Colors.white,
                                              size: 42,
                                            ),
                                            Text(
                                              'SCANNER L ARTICLE',
                                              textAlign: TextAlign.center,
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontWeight: FontWeight.w900,
                                                fontSize: 16,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  const SizedBox(height: 8),
                                  TextField(
                                    controller: _rechercheController,
                                    onChanged: (v) =>
                                        setState(() => recherche = v),
                                    decoration: InputDecoration(
                                      hintText: 'Rechercher : 001, Dentelle...',
                                      prefixIcon: const Icon(
                                        Icons.search_rounded,
                                      ),
                                      suffixIcon: IconButton(
                                        tooltip: 'Rechercher par photo',
                                        onPressed: _recherchePhotoEnCours
                                            ? null
                                            : _rechercherParPhoto,
                                        icon: _recherchePhotoEnCours
                                            ? const SizedBox(
                                                width: 20,
                                                height: 20,
                                                child:
                                                    CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                    ),
                                              )
                                            : const Icon(
                                                Icons.photo_camera_outlined,
                                              ),
                                      ),
                                      filled: true,
                                      fillColor: Colors.white,
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(16),
                                        borderSide: BorderSide.none,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 20),
                                  const Text(
                                    'Produits disponibles',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w900,
                                      color: bleuNuit,
                                    ),
                                  ),
                                  const SizedBox(height: 10),
                                ],
                              ),
                            ),
                          ),
                          Expanded(
                            child: produits.isEmpty
                                ? const Align(
                                    alignment: Alignment.topCenter,
                                    child: CadreListeVide(
                                      'Aucun article trouvé.',
                                    ),
                                  )
                                : Scrollbar(
                                    controller: _produitsScrollController,
                                    thumbVisibility: true,
                                    child: estGrandEcran
                                        ? GridView.builder(
                                            key: const ValueKey(
                                              'liste-articles-vente',
                                            ),
                                            controller:
                                                _produitsScrollController,
                                            padding: EdgeInsets.zero,
                                            gridDelegate:
                                                const SliverGridDelegateWithMaxCrossAxisExtent(
                                                  maxCrossAxisExtent: 190,
                                                  mainAxisExtent: 270,
                                                  crossAxisSpacing: 10,
                                                  mainAxisSpacing: 10,
                                                ),
                                            itemCount: produits.length,
                                            itemBuilder: (context, index) =>
                                                _carteArticleVente(
                                                  produits[index],
                                                  enGrille: true,
                                                ),
                                          )
                                        : ListView.builder(
                                            key: const ValueKey(
                                              'liste-articles-vente',
                                            ),
                                            controller:
                                                _produitsScrollController,
                                            padding: EdgeInsets.zero,
                                            itemCount: produits.length,
                                            itemBuilder: (context, index) =>
                                                _carteArticleVente(
                                                  produits[index],
                                                  enGrille: false,
                                                ),
                                          ),
                                  ),
                          ),
                        ],
                      );
                      if (!estGrandEcran || _panierOuvert) return catalogue;
                      return Row(
                        children: [
                          Expanded(child: catalogue),
                          const SizedBox(width: 14),
                          SizedBox(width: 360, child: _buildPanierBureau()),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
          _buildMesVentes(),
          _buildProfil(),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: onglet,
        selectedItemColor: bleuC,
        unselectedItemColor: Colors.grey,
        onTap: (index) {
          setState(() => onglet = index);
          if (index == 1) unawaited(chargerMesVentes());
          if (index == 2 && _brouillonsActifs) _actualiserBrouillons();
        },
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.point_of_sale),
            label: 'Vendre',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.receipt_long),
            label: 'Mes ventes',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.menu), label: 'Menu'),
        ],
      ),
    );
  }

  Widget _buildMesVentes() => CommandesVentePage(
    key: ValueKey('mes-ventes-$_cleMesVentes'),
    role: widget.role,
    integre: true,
  );

  String _formatFcfa(int montant) => montant.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (match) => ' ',
  );

  Widget _buildProfil() => LayoutBuilder(
    builder: (context, constraints) {
      final largeur = math.min(constraints.maxWidth, 1180.0);
      final largeurContenu = largeur - 32;
      final colonnes = largeurContenu >= 680 ? 2 : 1;
      final largeurCarte = (largeurContenu - (colonnes - 1) * 12) / colonnes;
      final montantVentes = chargementMesVentes || erreurMesVentes != null
          ? '—'
          : '${_formatFcfa(totalMesVentesDuJour)} FCFA';
      final nombreLivraisons = chargementMesVentes || erreurMesVentes != null
          ? '—'
          : '${commandesConfirmeesDuJour(mesCommandes, DateTime.now()).length}';
      final cartesActions = <Widget>[
        _buildMenuCard(
          icon: Icons.add_shopping_cart_rounded,
          title: 'PLACER UNE COMMANDE',
          subtitle: 'Créer une commande de vente',
          onTap: _nouvelleCommande,
          compact: true,
        ),
        _buildMenuCard(
          icon: Icons.receipt_long_outlined,
          title: 'Ventes du jour',
          subtitle: 'Ventes et frais des commandes qui vous sont attribuées',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => VentesJourPage(role: widget.role),
            ),
          ),
          compact: true,
        ),
        _buildMenuCard(
          icon: Icons.account_balance_wallet_outlined,
          title: 'Dépenses du jour',
          subtitle: 'Soumettre et suivre vos dépenses',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) =>
                  const DepensesJourPage(role: 'VENDEUR', modeJour: true),
            ),
          ),
          compact: true,
        ),
        _buildMenuCard(
          icon: Icons.description_outlined,
          title: 'Mes ventes',
          subtitle: '${_formatFcfa(totalMesVentesDuJour)} FCFA',
          onTap: () {
            setState(() => onglet = 1);
            unawaited(chargerMesVentes());
          },
          compact: true,
        ),
        _buildMenuCard(
          icon: Icons.local_shipping_outlined,
          title: 'Livraisons à effectuer',
          onTap: _ouvrirLivraisons,
          badge: livraisonsEnAttente,
          compact: true,
        ),
        if (_brouillonsActifs)
          FutureBuilder<int>(
            future: _nombreBrouillons,
            builder: (context, snapshot) => _buildMenuCard(
              icon: Icons.drafts_outlined,
              title: 'Mes catalogues',
              subtitle: snapshot.hasError
                  ? 'Nombre indisponible'
                  : 'Consulter mes catalogues de vente',
              onTap: _ouvrirBrouillons,
              badge: snapshot.hasError ? null : snapshot.data,
              erreurBadge: snapshot.hasError,
              compact: true,
            ),
          ),
        _buildMenuCard(
          icon: Icons.qr_code_2_rounded,
          title: 'Étiquettes à imprimer',
          onTap: _ouvrirEtiquettes,
          badge: etiquettesEnAttente,
          compact: true,
        ),
        _buildMenuCard(
          icon: Icons.print_outlined,
          title: 'Réimprimer étiquette',
          subtitle: 'Demander une impression et imprimer les validées',
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => const ReimpressionEtiquettesPage(role: 'VENDEUR'),
            ),
          ),
          compact: true,
        ),
      ];

      return Container(
        color: const Color(0xFFF5F6F8),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: SizedBox(
                width: double.infinity,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: const Color(0xFFEAF1FF),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(
                            Icons.point_of_sale_rounded,
                            color: bleuNuit,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'AUJOURD’HUI',
                                style: TextStyle(
                                  color: Color(0xFF111827),
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                Donnees.vendeuseActive.isEmpty
                                    ? widget.role
                                    : Donnees.vendeuseActive,
                                style: const TextStyle(
                                  color: Color(0xFF6B7280),
                                  fontSize: 13,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            widget.role,
                            style: const TextStyle(
                              color: Color(0xFF1D4ED8),
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        SizedBox(
                          width: largeurCarte,
                          child: _buildVendeurKpi(
                            title: 'Ventes du jour',
                            value: montantVentes,
                            subtitle: 'Vos ventes attribuées',
                            icon: Icons.account_balance_wallet_outlined,
                            color: const Color(0xFF15803D),
                          ),
                        ),
                        SizedBox(
                          width: largeurCarte,
                          child: _buildVendeurKpi(
                            title: 'Livraisons confirmées',
                            value: nombreLivraisons,
                            subtitle: 'Commandes du jour',
                            icon: Icons.local_shipping_outlined,
                            color: const Color(0xFF2563EB),
                          ),
                        ),
                      ],
                    ),
                    if (erreurMesVentes != null) ...[
                      const SizedBox(height: 10),
                      const Text(
                        'Impossible de charger les ventes du jour.',
                        style: TextStyle(color: Color(0xFFB91C1C)),
                      ),
                    ],
                    const SizedBox(height: 24),
                    const Text(
                      'Actions rapides',
                      style: TextStyle(
                        color: Color(0xFF111827),
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        for (final carte in cartesActions)
                          SizedBox(width: largeurCarte, child: carte),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _buildVendeurKpi({
    required String title,
    required String value,
    required String subtitle,
    required IconData icon,
    required Color color,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A111827),
            blurRadius: 10,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 21),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Color(0xFF6B7280),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF111827),
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Color(0xFF9CA3AF),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMenuCard({
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
    int? badge,
    bool erreurBadge = false,
    bool compact = false,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: compact ? 84 : 96),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE8EDF3)),
            boxShadow: [
              BoxShadow(
                color: bleuNuit.withValues(alpha: 0.06),
                blurRadius: 16,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF1FF),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: bleuNuit, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: subtitle == null
                    ? Text(
                        title,
                        style: const TextStyle(
                          color: bleuNuit,
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              color: bleuNuit,
                              fontSize: 14,
                              height: 1.15,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Color(0xFF6B7280),
                              fontSize: 11,
                              height: 1.15,
                            ),
                          ),
                        ],
                      ),
              ),
              if (erreurBadge || (badge != null && badge > 0))
                Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE53935),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    erreurBadge ? '!' : '$badge',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                )
              else
                const Icon(
                  Icons.chevron_right,
                  color: Color(0xFF9CA3AF),
                  size: 22,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ================= SCANNER CORRIGE - WEBCAM PC =================
class ScannerPage extends StatefulWidget {
  const ScannerPage({
    super.key,
    this.traiterCode,
    this.rechercherManuellement,
    this.fermerApresSucces = false,
    this.clavierPhysique = false,
    this.fileScansClavier = false,
    this.cadrageCentral = false,
    this.integre = false,
    this.fermer,
    this.delaiEntreScans = Duration.zero,
  });
  final Future<ResultatScanCaisse> Function(String)? traiterCode;
  final VoidCallback? rechercherManuellement;
  final bool fermerApresSucces;
  final bool clavierPhysique;
  final bool fileScansClavier;
  final bool cadrageCentral;
  final bool integre;
  final VoidCallback? fermer;
  final Duration delaiEntreScans;
  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> {
  final MobileScannerController controller = MobileScannerController(
    facing: CameraFacing.back,
    detectionSpeed: DetectionSpeed.normal,
    autoStart: true,
  );
  final codeCtrl = TextEditingController();
  bool dejaScanne = false;
  bool showManuel = false;
  bool _traitementEnCours = false;
  String? _dernierCode;
  Timer? _rearmement;
  Timer? _expirationClavier;
  Timer? _pauseScanner;
  bool _scannerEnPause = false;
  final StringBuffer _codeClavier = StringBuffer();
  final Queue<String> _scansEnAttente = Queue<String>();
  final List<String> _erreursScans = [];
  ResultatScanCaisse? _resultat;
  int _animation = 0;

  @override
  void dispose() {
    controller.dispose();
    codeCtrl.dispose();
    _rearmement?.cancel();
    _expirationClavier?.cancel();
    _pauseScanner?.cancel();
    super.dispose();
  }

  void validerManuel() {
    final code = codeCtrl.text.trim();
    if (code.isEmpty || (_traitementEnCours && !widget.fileScansClavier))
      return;
    if (widget.traiterCode == null) {
      Navigator.pop(context, code);
    } else {
      codeCtrl.clear();
      if (widget.clavierPhysique) {
        _detecter(code, clavier: true);
      } else {
        unawaited(_traiter(code));
      }
    }
  }

  Future<void> _traiter(String code) async {
    if (_traitementEnCours) return;
    setState(() => _traitementEnCours = true);
    try {
      final resultat = await widget.traiterCode!(code);
      if (!mounted) return;
      String? erreurSignal;
      try {
        if (resultat.emettreSignal &&
            !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android) {
          await const MethodChannel(
            'divina/scan_feedback',
          ).invokeMethod<void>('feedback', {'alert': resultat.alerte});
        } else if (resultat.emettreSignal) {
          await SystemSound.play(
            resultat.alerte ? SystemSoundType.alert : SystemSoundType.click,
          );
          if (resultat.alerte) await HapticFeedback.vibrate();
        }
      } on PlatformException catch (error) {
        erreurSignal =
            'Signal sonore ou vibration indisponible : ${error.message ?? error.code}';
      } on MissingPluginException {
        erreurSignal = 'Signal sonore ou vibration indisponible.';
      }
      if (!mounted) return;
      if (widget.fileScansClavier && !resultat.succes) {
        _erreursScans.add(resultat.message);
      }
      if (widget.fermerApresSucces && resultat.succes) {
        Navigator.pop(
          context,
          erreurSignal == null
              ? resultat
              : ResultatScanCaisse(
                  '${resultat.message}\n$erreurSignal',
                  alerte: resultat.alerte,
                  succes: true,
                ),
        );
        return;
      }
      setState(() {
        _resultat = erreurSignal == null
            ? resultat
            : ResultatScanCaisse(
                '${resultat.message}\n$erreurSignal',
                alerte: resultat.alerte,
                introuvable: resultat.introuvable,
                emettreSignal: resultat.emettreSignal,
                succes: resultat.succes,
              );
        _animation++;
      });
    } finally {
      _traitementEnCours = false;
      if (mounted && _scansEnAttente.isNotEmpty) {
        unawaited(_traiter(_scansEnAttente.removeFirst()));
      } else if (mounted) {
        setState(() {});
      }
    }
  }

  void _detecter(String code, {bool clavier = false}) {
    if (widget.traiterCode == null) {
      if (dejaScanne) return;
      dejaScanne = true;
      Navigator.pop(context, code);
      return;
    }
    if (clavier && widget.fileScansClavier) {
      if (_traitementEnCours) {
        setState(() => _scansEnAttente.addLast(code));
      } else {
        unawaited(_traiter(code));
      }
      return;
    }
    if (code == _dernierCode) {
      _rearmement?.cancel();
      _rearmement = Timer(
        const Duration(milliseconds: 1500),
        () => _dernierCode = null,
      );
      return;
    }
    if (_scannerEnPause) return;
    if (_traitementEnCours) return;
    _dernierCode = code;
    _rearmement?.cancel();
    _rearmement = Timer(
      const Duration(milliseconds: 1500),
      () => _dernierCode = null,
    );
    if (widget.delaiEntreScans > Duration.zero) {
      setState(() => _scannerEnPause = true);
      _pauseScanner?.cancel();
      _pauseScanner = Timer(widget.delaiEntreScans, () {
        if (mounted) setState(() => _scannerEnPause = false);
      });
    }
    unawaited(_traiter(code));
  }

  KeyEventResult _lireClavierPhysique(FocusNode node, KeyEvent event) {
    if (!widget.clavierPhysique || showManuel || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _expirationClavier?.cancel();
      final code = _codeClavier.toString().trim();
      _codeClavier.clear();
      if (code.isEmpty) return KeyEventResult.ignored;
      _detecter(code, clavier: true);
      return KeyEventResult.handled;
    }
    final caractere = event.character;
    if (caractere == null ||
        caractere.length != 1 ||
        caractere.codeUnitAt(0) < 32 ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.ignored;
    }
    _codeClavier.write(caractere);
    _expirationClavier?.cancel();
    _expirationClavier = Timer(const Duration(seconds: 2), _codeClavier.clear);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !widget.fileScansClavier || !_traitementEnCours,
      child: Focus(
        autofocus: widget.clavierPhysique,
        onKeyEvent: _lireClavierPhysique,
        child: Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
            centerTitle: true,
            toolbarHeight: widget.integre ? 44 : null,
            automaticallyImplyLeading: !widget.integre,
            leading: widget.integre
                ? IconButton(
                    tooltip: 'Fermer le scanner de réception',
                    onPressed: _traitementEnCours || _scansEnAttente.isNotEmpty
                        ? null
                        : widget.fermer,
                    icon: const Icon(Icons.close),
                  )
                : null,
            title: Text(
              'Scanner le code-barres',
              style: widget.integre ? const TextStyle(fontSize: 14) : null,
            ),
            actions: [
              IconButton(
                onPressed: () => controller.toggleTorch(),
                icon: const Icon(Icons.flash_on),
              ),
              IconButton(
                onPressed: () => controller.switchCamera(),
                icon: const Icon(Icons.cameraswitch),
              ),
            ],
          ),
          body: LayoutBuilder(
            builder: (context, contraintes) => Stack(
              children: [
                MobileScanner(
                  controller: controller,
                  scanWindow: widget.cadrageCentral
                      ? Rect.fromCenter(
                          center: contraintes.biggest.center(Offset.zero),
                          width: math.min(280, contraintes.maxWidth),
                          height: math.min(180, contraintes.maxHeight),
                        )
                      : null,
                  errorBuilder: (context, error) {
                    return Center(
                      child: SingleChildScrollView(
                        padding: EdgeInsets.all(widget.integre ? 8 : 20),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.videocam_off,
                              color: Colors.white,
                              size: widget.integre ? 30 : 60,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'Caméra bloquée ou pas de webcam',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Erreur : ${error.errorCode}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Colors.white70),
                            ),
                            const SizedBox(height: 8),
                            if (!widget.integre)
                              const Text(
                                'Chrome : cadenas 🔒 > Caméra > Autoriser, puis F5.\nSinon utilise TAPER LE CODE ci-dessous.',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.white70),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                  onDetect: (capture) {
                    if (capture.barcodes.isEmpty) return;
                    String? code = capture.barcodes.first.rawValue;
                    if (code != null && code.isNotEmpty) {
                      _detecter(code);
                    }
                  },
                ),
                if (!showManuel)
                  Center(
                    child: Container(
                      width: math.min(280, contraintes.maxWidth),
                      height: math.min(
                        widget.integre ? 100 : 180,
                        contraintes.maxHeight,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: dore, width: 3),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Center(
                        child: Text(
                          'Place le code-barres ici',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                            backgroundColor: Colors.black54,
                          ),
                        ),
                      ),
                    ),
                  ),
                if (widget.integre)
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 4,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_traitementEnCours)
                          Text(
                            'Traitement en cours · ${_scansEnAttente.length} en attente',
                            style: const TextStyle(
                              color: Colors.white,
                              backgroundColor: Colors.black87,
                            ),
                          ),
                        if (_scannerEnPause)
                          const Text(
                            'Pause entre les scans : repositionnez le code.',
                            style: TextStyle(
                              color: Colors.white,
                              backgroundColor: Colors.black87,
                            ),
                          ),
                        if (_resultat != null)
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(6),
                            color: _resultat!.alerte
                                ? Colors.red.shade100
                                : Colors.green.shade100,
                            child: Text(
                              _resultat!.message,
                              textAlign: TextAlign.center,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        if (_erreursScans.isNotEmpty)
                          TextButton(
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (dialogContext) => AlertDialog(
                                title: const Text('Scans non réceptionnés'),
                                content: SingleChildScrollView(
                                  child: Text(_erreursScans.join('\n\n')),
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(dialogContext),
                                    child: const Text('FERMER'),
                                  ),
                                ],
                              ),
                            ),
                            child: Text(
                              '${_erreursScans.length} scan(s) non réceptionné(s)',
                              style: const TextStyle(color: Colors.redAccent),
                            ),
                          ),
                      ],
                    ),
                  )
                else
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 20,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 500),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Column(
                            children: [
                              if (widget.fileScansClavier && _traitementEnCours)
                                Text(
                                  'Traitement en cours · ${_scansEnAttente.length} en attente',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    backgroundColor: Colors.black87,
                                  ),
                                ),
                              if (_erreursScans.isNotEmpty)
                                TextButton(
                                  onPressed: () => showDialog<void>(
                                    context: context,
                                    builder: (dialogContext) => AlertDialog(
                                      title: const Text(
                                        'Scans non réceptionnés',
                                      ),
                                      content: SingleChildScrollView(
                                        child: Text(_erreursScans.join('\n\n')),
                                      ),
                                      actions: [
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(dialogContext),
                                          child: const Text('FERMER'),
                                        ),
                                      ],
                                    ),
                                  ),
                                  child: Text(
                                    '${_erreursScans.length} scan(s) non réceptionné(s)',
                                    style: const TextStyle(
                                      color: Colors.redAccent,
                                    ),
                                  ),
                                ),
                              if (_resultat != null)
                                TweenAnimationBuilder<double>(
                                  key: ValueKey(_animation),
                                  tween: Tween(begin: 0, end: 1),
                                  duration: const Duration(milliseconds: 700),
                                  builder: (context, progress, child) =>
                                      Transform.translate(
                                        offset: Offset(
                                          math.sin(progress * math.pi * 6) *
                                              (1 - progress) *
                                              5,
                                          0,
                                        ),
                                        child: Container(
                                          padding: const EdgeInsets.all(12),
                                          decoration: BoxDecoration(
                                            color: _resultat!.alerte
                                                ? Colors.red.shade100
                                                : !_resultat!.emettreSignal
                                                ? Colors.white
                                                : Color.lerp(
                                                    Colors.green.shade100,
                                                    Colors.white,
                                                    progress,
                                                  ),
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                          ),
                                          child: child,
                                        ),
                                      ),
                                  child: Text(
                                    _resultat!.message,
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              if (_resultat?.introuvable == true &&
                                  widget.rechercherManuellement != null)
                                TextButton(
                                  onPressed: widget.rechercherManuellement,
                                  child: const Text(
                                    'RECHERCHER MANUELLEMENT',
                                    style: TextStyle(color: Colors.white),
                                  ),
                                ),
                              if (showManuel)
                                Container(
                                  padding: const EdgeInsets.all(16),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Column(
                                    children: [
                                      const Text(
                                        'Taper le code à la main',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      TextField(
                                        controller: codeCtrl,
                                        autofocus: widget.clavierPhysique,
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          hintText: 'Ex: 001',
                                          border: OutlineInputBorder(),
                                        ),
                                        onEditingComplete:
                                            widget.clavierPhysique
                                            ? () {}
                                            : null,
                                        onSubmitted: (_) => validerManuel(),
                                      ),
                                      const SizedBox(height: 8),
                                      SizedBox(
                                        width: double.infinity,
                                        child: ElevatedButton(
                                          onPressed: validerManuel,
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: bleuNuit,
                                            foregroundColor: Colors.white,
                                          ),
                                          child: const Text('VALIDER LE CODE'),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        alignment: WrapAlignment.center,
                                        spacing: 6,
                                        children:
                                            [
                                                  '001',
                                                  '002',
                                                  '003',
                                                  '004',
                                                  '005',
                                                  '006',
                                                ]
                                                .map(
                                                  (c) => ActionChip(
                                                    label: Text(c),
                                                    onPressed: () {
                                                      codeCtrl.text = c;
                                                      validerManuel();
                                                    },
                                                  ),
                                                )
                                                .toList(),
                                      ),
                                    ],
                                  ),
                                ),
                              const SizedBox(height: 10),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton.icon(
                                  onPressed: () =>
                                      setState(() => showManuel = !showManuel),
                                  icon: const Icon(Icons.keyboard),
                                  label: Text(
                                    showManuel
                                        ? 'CACHER CLAVIER'
                                        : 'TAPER LE CODE MANUELLEMENT',
                                  ),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: dore,
                                    foregroundColor: Colors.black,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 14,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
