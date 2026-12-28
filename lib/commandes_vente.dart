import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'messages_erreur.dart';

import 'package:crypto/crypto.dart';
import 'package:barcode/barcode.dart' as code_barres;
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import 'app.dart';
import 'cadre_liste_vide.dart';
import 'details_article.dart';
import 'elements_import_manquants.dart';
import 'etiquettes_pdf.dart';
import 'facture_vente_pdf.dart';
import 'galerie_articles.dart';
import 'groupes.dart';
import 'whatsapp.dart';
import 'partage_recu.dart';
import 'heure_cameroun.dart';
import 'justificatif_paiement.dart';
import 'liens_partage.dart';
import 'ligne_copiable.dart';
import 'photo_commande.dart';
import 'police_pdf.dart';
import 'position_liste.dart';
import 'prix_achat.dart';
import 'promotion_prix.dart';
import 'reconnaissance_photo.dart';
import 'recherche_article.dart';
import 'retraits_livraison.dart';
import 'supabase_service.dart';
import 'vendeuse.dart' show ScannerPage;

const _brouillonsActifs = bool.fromEnvironment('BROUILLONS_VENTE');
const _reconnaissanceActive = bool.fromEnvironment('RECONNAISSANCE_PHOTO');
const _taillesVente = ['S', 'M', 'L', 'XL', '2XL', '3XL', '4XL', '5XL'];

String _erreurCatalogue(Object error) => texteErreur(error)
    .replaceAll('BROUILLONS', 'CATALOGUES')
    .replaceAll('BROUILLON', 'CATALOGUE')
    .replaceAll('Brouillons', 'Catalogues')
    .replaceAll('Brouillon', 'Catalogue')
    .replaceAll('brouillons', 'catalogues')
    .replaceAll('brouillon', 'catalogue');

bool retourDansDelai(DateTime? livraison, DateTime maintenant) {
  if (livraison == null || livraison.isAfter(maintenant)) return false;
  return maintenant.isBefore(livraison.add(const Duration(days: 2)));
}

Uint8List _marquerPhoto((Uint8List, String) arguments) =>
    photoAvecCodeBarres(arguments.$1, arguments.$2);

Map<String, Uint8List> _associerPhotos(
  (List<Uint8List>, Set<String>) arguments,
) => associerPhotosSelection(arguments.$1, arguments.$2);

Future<Uint8List> _telechargerPhotoCatalogue(String chemin) async {
  final uri = Uri.tryParse(chemin);
  if (uri == null || !uri.hasScheme) return Supa.telechargerImage(chemin);
  if (uri.scheme != 'http' && uri.scheme != 'https') {
    throw const FormatException('Adresse de photo invalide.');
  }
  final reponse = await http.get(uri).timeout(const Duration(seconds: 30));
  if (reponse.statusCode != 200) {
    throw StateError(
      'Photo du catalogue indisponible : HTTP ${reponse.statusCode}.',
    );
  }
  return reponse.bodyBytes;
}

Object? _prixInitialVente(Map<String, dynamic> ligne) {
  final prix = ligne['prix_propose'] ?? ligne['prix_recu_client'];
  final prixReference = ligne['prix_unitaire'];
  final prixEffectif = ligne['prix_propose'] != null
      ? ligne['prix_recu_client'] ?? prix
      : prix;
  if (prixEffectif is num &&
      prixReference is num &&
      prixEffectif == prixReference) {
    return null;
  }
  return prix;
}

int _prixEnValidation(Map<String, dynamic> ligne) =>
    (ligne['prix_a_valider'] ??
            (ligne['prix_propose'] != null
                ? ligne['prix_recu_client']
                : null) ??
            _prixInitialVente(ligne) ??
            ligne['prix_unitaire'])
        as int;

class _LigneSelectionVente {
  _LigneSelectionVente({
    required this.code,
    required this.quantite,
    required this.prix,
    this.id,
    this.prixInitial,
    this.photo,
    this.prixRecuClientTexte = '',
    this.prixRecuClientInitialTexte = '',
    this.prixRecuClientInitial,
    String? prixRecuClientConfirmeTexte,
    int? prixConfirme,
    String? idTemporaire,
    this.taille,
  }) : idTemporaire = idTemporaire ?? const Uuid().v4(),
       prixRecuClientConfirmeTexte =
           prixRecuClientConfirmeTexte ?? prixRecuClientTexte,
       prixConfirme = prixConfirme ?? prix,
       prixTexte = '$prix';

  final String code;
  final String? id;
  final String idTemporaire;
  final int? prixInitial;
  int quantite;
  int prix;
  String? photo;
  String prixRecuClientTexte;
  final String prixRecuClientInitialTexte;
  final int? prixRecuClientInitial;
  String prixRecuClientConfirmeTexte;
  int prixConfirme;
  String prixTexte;
  Object cleChampPrix = Object();
  int versionPrixRecu = 0;
  String? taille;
}

class NouvelleCommandeVentePage extends StatefulWidget {
  const NouvelleCommandeVentePage({
    super.key,
    required this.role,
    this.quantitesInitiales = const {},
    this.photosInitiales = const {},
    this.articlesScannes = const {},
    this.codesArchivesConfirmes = const {},
    this.brouillon,
    this.reconnaissancePhoto,
    this.clientInitial,
    this.publiciteId,
    this.elementsManquantsInitiaux = const [],
    this.photosClientInitiales = const [],
    this.commandeExistante,
    this.lignesExistantes = const [],
  });

  final String role;
  final Map<String, int> quantitesInitiales;
  final Map<String, String> photosInitiales;
  final Map<String, Produit> articlesScannes;
  final Set<String> codesArchivesConfirmes;
  final Map<String, dynamic>? brouillon;
  final ReconnaissancePhoto? reconnaissancePhoto;
  final String? clientInitial;
  final String? publiciteId;
  final List<ElementImportManquant> elementsManquantsInitiaux;
  final List<PhotoClientAssociee> photosClientInitiales;
  final Map<String, dynamic>? commandeExistante;
  final List<Map<String, dynamic>> lignesExistantes;

  @override
  State<NouvelleCommandeVentePage> createState() =>
      _NouvelleCommandeVentePageState();
}

class _NouvelleCommandeVentePageState extends State<NouvelleCommandeVentePage> {
  static final Map<String, Map<String, dynamic>> _saisiesLocales = {};
  final _formKey = GlobalKey<FormState>();
  final _clientCtrl = TextEditingController();
  final _telephoneCtrl = TextEditingController();
  final _commentaireCtrl = TextEditingController();
  final _adresseCtrl = TextEditingController();
  final _livraisonCtrl = TextEditingController(text: '0');
  final _articlesScrollController = ScrollController();
  final _assigneesScrollController = ScrollController();
  final Map<String, int> _quantites = {};
  final Map<String, List<_LigneSelectionVente>> _lignesParCode = {};
  final Map<String, int> _prixUnitaires = {};
  final Map<String, int> _prixInitiauxCommande = {};
  Map<String, double> _remises = {};
  Map<String, int> _nombresPhotos = {};
  final Map<String, Produit> _produitsHistoriques = {};
  final Map<String, String> _photosProposition = {};
  final Map<String, String> _photosSelection = {};
  final Map<String, List<String>> _photosSupplementaires = {};
  final List<PhotoClientAssociee> _photosPubliciteEnAttente = [];
  final Map<String, Uint8List> _photosEnAttente = {};
  final Map<String, Uint8List> _photosOriginalesEnAttente = {};
  final Map<String, String> _photosOriginales = {};
  final Map<String, String> _photosCommande = {};
  final List<ElementImportManquant> _elementsManquants = [];
  final Set<String> _assignees = {};
  List<Employe> _employes = [];
  bool _chargement = true;
  bool _verificationStockEnCours = false;
  bool _enregistrement = false;
  bool _selectionClientConfirmee = false;
  bool _autoriserElementsManquants = false;
  String? _brouillonId;
  int? _versionBrouillon;
  String? _erreur;
  String? _erreurPhoto;
  bool _analysePhotoEnCours = false;
  double? _progressionPhoto;
  String? _modePaiementBrouillon;
  ({Uint8List contenu, String extension, String typeContenu})? _preuveChoisie;
  bool _retraitALaLivraison = false;
  String? _publiciteId;
  bool _saisieLocaleRestauree = false;
  bool _saisieLocaleFinalisee = false;
  late final ReconnaissancePhoto _reconnaissance =
      widget.reconnaissancePhoto ?? ReconnaissancePhoto();

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';
  bool get _scannerCameraDisponible => scannerCodeBarresDisponible;
  bool get _editionCommande => widget.commandeExistante != null;
  bool get _creationProprietaire =>
      (widget.brouillon?['role_creation'] ?? widget.role) == 'PROPRIETAIRE';
  bool get _prixModifiables =>
      _proprietaire &&
      (_editionCommande
          ? const {
              'A_VALIDER',
              'EN_ATTENTE',
            }.contains(widget.commandeExistante!['statut'])
          : _creationProprietaire);
  bool get _prixRecuClientVisible =>
      (!_editionCommande ||
          widget.commandeExistante!['statut'] == 'A_VALIDER') &&
      const {'VENDEUR', 'GESTIONNAIRE'}.contains(widget.role);
  bool get _choixGestionnairePublicite =>
      _publiciteId != null && widget.role == 'GESTIONNAIRE';
  bool get _nouvelleSaisieLocale =>
      !_editionCommande && widget.brouillon == null && _brouillonId == null;
  String get _cleSaisieLocale =>
      '${Supa.client.auth.currentUser?.id ?? widget.role}:${widget.role}:${widget.publiciteId ?? 'vente'}';

  Iterable<Produit> get _catalogueAvecHistorique => [
    ...widget.articlesScannes.values,
    ...Donnees.produits.where(
      (produit) => !widget.articlesScannes.containsKey(produit.code),
    ),
    ..._produitsHistoriques.values.where(
      (produit) =>
          !widget.articlesScannes.containsKey(produit.code) &&
          !Donnees.produits.any((p) => p.code == produit.code),
    ),
  ];

  int get _sousTotal => _montantArticles();

  int _montantArticles({bool validerPrix = false}) {
    _synchroniserLignes();
    return _catalogueAvecHistorique.fold<int>(0, (total, produit) {
      if (!_quantites.containsKey(produit.code)) return total;
      for (final ligne
          in _lignesParCode[produit.code] ?? <_LigneSelectionVente>[]) {
        final prix = _prixRecuClientVisible || (validerPrix && _proprietaire)
            ? _prixApresRemise(produit, ligne)
            : _prixReference(produit, ligne);
        total += prix * ligne.quantite;
      }
      return total;
    });
  }

  int _prixReference(Produit produit, _LigneSelectionVente ligne) {
    if (ligne.prixInitial != null) return ligne.prixInitial!;
    final tarif = _creationProprietaire && !_proprietaire
        ? ligne.prix
        : produit.prixVente;
    return prixApresPromotion(tarif, _remises[produit.code] ?? 0);
  }

  int _prixApresRemise(Produit produit, [_LigneSelectionVente? ligne]) {
    if (_prixRecuClientVisible && ligne != null) {
      if (_editionCommande &&
          ligne.prixInitial != null &&
          ligne.prixRecuClientTexte.trim() ==
              ligne.prixRecuClientInitialTexte.trim()) {
        return ligne.prixRecuClientInitial ?? ligne.prixInitial!;
      }
      final saisi = int.tryParse(ligne.prixRecuClientTexte.trim());
      if (saisi != null) {
        return prixApresPromotion(saisi, _remises[produit.code] ?? 0);
      }
    }
    final prix = _creationProprietaire || _editionCommande
        ? (ligne?.prix ?? _prixUnitaires[produit.code] ?? produit.prixVente)
        : produit.prixVente;
    if (_editionCommande &&
        (ligne == null
            ? _prixInitiauxCommande.containsKey(produit.code)
            : ligne.prixInitial != null)) {
      return prix;
    }
    return prixApresPromotion(prix, _remises[produit.code] ?? 0);
  }

  void _synchroniserLignes() {
    _lignesParCode.removeWhere(
      (code, _) =>
          !_quantites.containsKey(code) &&
          !_elementsManquants.any(
            (element) =>
                element.type == TypeElementManquant.articleAbsentSelection &&
                element.code == code,
          ),
    );
    for (final entree in _quantites.entries) {
      final lignes = _lignesParCode.putIfAbsent(entree.key, () => []);
      var difference =
          entree.value -
          lignes.fold<int>(0, (total, ligne) => total + ligne.quantite);
      if (difference > 0) {
        if (lignes.isEmpty) {
          final produit = _catalogueAvecHistorique.firstWhere(
            (produit) => produit.code == entree.key,
          );
          lignes.add(
            _LigneSelectionVente(
              code: entree.key,
              quantite: difference,
              prix: _prixUnitaires[entree.key] ?? produit.prixVente,
              prixInitial: _prixInitiauxCommande[entree.key],
              photo: _photosCommande[entree.key],
            ),
          );
        } else {
          lignes.last.quantite += difference;
        }
      } else {
        while (difference < 0 && lignes.isNotEmpty) {
          final ligne = lignes.last;
          final diminution = math.min(-difference, ligne.quantite);
          ligne.quantite -= diminution;
          difference += diminution;
          if (ligne.quantite == 0) lignes.removeLast();
        }
      }
    }
  }

  Future<void> _verifierRemises() async {
    _synchroniserLignes();
    final actualisees = await Supa.getRemisesArticles();
    final modifiees = _quantites.keys.any(
      (code) =>
          _lignesParCode[code]!.any((ligne) => ligne.prixInitial == null) &&
          (_remises[code] ?? 0) != (actualisees[code] ?? 0),
    );
    if (!mounted) return;
    setState(() => _remises = actualisees);
    if (modifiees) {
      throw StateError(
        'Les promotions ont changé. Vérifiez les prix avant de réessayer.',
      );
    }
  }

  int get _fraisLivraison => int.tryParse(_livraisonCtrl.text.trim()) ?? 0;

  String _commentaireAvecTailles() {
    final details = <String>[];
    for (final entree in _lignesParCode.entries) {
      final produit = _catalogueAvecHistorique
          .where((element) => element.code == entree.key)
          .firstOrNull;
      for (final ligne in entree.value) {
        final taille = ligne.taille;
        if (taille != null) {
          details.add(
            '${produit?.nom ?? entree.key} ($taille) x${ligne.quantite}',
          );
        }
      }
    }
    final commentaire = _commentaireCtrl.text.trim();
    if (details.isEmpty) return commentaire;
    final tailles = 'Tailles : ${details.join(', ')}';
    return commentaire.isEmpty ? tailles : '$commentaire\n$tailles';
  }

  bool _validerCommentaireAvecTailles() {
    if (_commentaireAvecTailles().length <= 500) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Le commentaire et les tailles dépassent la limite de 500 caractères. Réduisez le commentaire ou le nombre de lignes.',
        ),
      ),
    );
    return false;
  }

  Future<void> _choisirPreuvePaiement() async {
    try {
      final preuve = await choisirJustificatifPaiement();
      if (preuve != null && mounted) setState(() => _preuveChoisie = preuve);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’importer la preuve : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<String?> _enregistrerPreuvePaiement(String commandeId) async {
    final preuve = _preuveChoisie;
    if (preuve == null) return null;
    try {
      await Supa.televerserPreuvePaiement(
        commandeId: commandeId,
        contenu: preuve.contenu,
        typeContenu: preuve.typeContenu,
        remplacer: false,
      );
      return null;
    } catch (error) {
      return texteErreur(error);
    }
  }

  @override
  void initState() {
    super.initState();
    _publiciteId = widget.publiciteId;
    if (_editionCommande) {
      try {
        _chargerCommandeExistante();
      } on FormatException catch (error) {
        _erreur = error.message.toString();
        _chargement = false;
        return;
      }
    } else if (widget.brouillon != null) {
      try {
        _chargerBrouillon(widget.brouillon!);
      } on FormatException catch (error) {
        _erreur = error.message.toString();
        _chargement = false;
        return;
      }
    } else {
      _quantites.addAll(widget.quantitesInitiales);
      _photosCommande.addAll(widget.photosInitiales);
      _elementsManquants.addAll(widget.elementsManquantsInitiaux);
      _photosPubliciteEnAttente.addAll(widget.photosClientInitiales);
      // Pre-fill client name if provided from advertisement
      if (widget.clientInitial != null && widget.clientInitial!.isNotEmpty) {
        _clientCtrl.text = widget.clientInitial!;
      }
      _restaurerSaisieLocale();
    }
    if (!_editionCommande) _exclureArticlesAbsents();
    _photosPubliciteEnAttente.removeWhere(
      (photo) => !_quantites.containsKey(photo.code),
    );
    for (final produit in _catalogueAvecHistorique) {
      if (_quantites.containsKey(produit.code) ||
          _elementsManquants.any(
            (element) =>
                element.type == TypeElementManquant.articleAbsentSelection &&
                element.code == produit.code,
          )) {
        _prixUnitaires.putIfAbsent(produit.code, () => produit.prixVente);
      }
    }
    unawaited(_chargerDonnees());
  }

  void _restaurerSaisieLocale() {
    final saisie = _saisiesLocales[_cleSaisieLocale];
    if (saisie == null) return;
    _clientCtrl.text = saisie['client'] as String? ?? '';
    _telephoneCtrl.text = saisie['telephone'] as String? ?? '';
    _commentaireCtrl.text = saisie['commentaire'] as String? ?? '';
    _adresseCtrl.text = saisie['adresse'] as String? ?? '';
    _livraisonCtrl.text = saisie['livraison'] as String? ?? '0';
    _quantites
      ..clear()
      ..addAll(Map<String, int>.from(saisie['quantites'] as Map? ?? {}));
    _prixUnitaires
      ..clear()
      ..addAll(Map<String, int>.from(saisie['prix_unitaires'] as Map? ?? {}));
    _prixInitiauxCommande
      ..clear()
      ..addAll(Map<String, int>.from(saisie['prix_initiaux'] as Map? ?? {}));
    _photosCommande
      ..clear()
      ..addAll(
        Map<String, String>.from(saisie['photos_commande'] as Map? ?? {}),
      );
    _photosProposition
      ..clear()
      ..addAll(
        Map<String, String>.from(saisie['photos_proposition'] as Map? ?? {}),
      );
    _photosSelection
      ..clear()
      ..addAll(
        Map<String, String>.from(saisie['photos_selection'] as Map? ?? {}),
      );
    _photosSupplementaires
      ..clear()
      ..addAll({
        for (final entry in Map<String, dynamic>.from(
          saisie['photos_supplementaires'] as Map? ?? {},
        ).entries)
          entry.key: List<String>.from(entry.value as List),
      });
    _photosOriginales
      ..clear()
      ..addAll(
        Map<String, String>.from(saisie['photos_originales'] as Map? ?? {}),
      );
    _photosEnAttente
      ..clear()
      ..addAll(
        Map<String, Uint8List>.from(saisie['photos_en_attente'] as Map? ?? {}),
      );
    _photosOriginalesEnAttente
      ..clear()
      ..addAll(
        Map<String, Uint8List>.from(
          saisie['photos_originales_en_attente'] as Map? ?? {},
        ),
      );
    _nombresPhotos
      ..clear()
      ..addAll(Map<String, int>.from(saisie['nombres_photos'] as Map? ?? {}));
    _produitsHistoriques
      ..clear()
      ..addAll(
        Map<String, Produit>.from(saisie['produits_historiques'] as Map? ?? {}),
      );
    _lignesParCode.clear();
    final lignes = saisie['lignes'] as Map? ?? {};
    for (final entry in lignes.entries) {
      final code = entry.key as String;
      _lignesParCode[code] = [
        for (final raw in entry.value as List)
          _LigneSelectionVente(
              code: code,
              id: raw['id'] as String?,
              idTemporaire: raw['id_temporaire'] as String?,
              quantite: raw['quantite'] as int,
              prix: raw['prix'] as int,
              prixInitial: raw['prix_initial'] as int?,
              photo: raw['photo'] as String?,
              prixRecuClientTexte: raw['prix_recu_client'] as String? ?? '',
              prixRecuClientInitialTexte:
                  raw['prix_recu_client_initial'] as String? ?? '',
              prixRecuClientInitial: raw['prix_recu_client_valeur'] as int?,
              prixRecuClientConfirmeTexte:
                  raw['prix_recu_client_confirme'] as String?,
              prixConfirme: raw['prix_confirme'] as int?,
            )
            ..prixTexte = raw['prix_texte'] as String? ?? '${raw['prix']}'
            ..taille = raw['taille'] as String?,
      ];
    }
    _elementsManquants
      ..clear()
      ..addAll(lireElementsImportManquants(saisie['elements_manquants']));
    _photosPubliciteEnAttente
      ..clear()
      ..addAll(
        lirePhotosClientAssociees(saisie['photos_publicite_en_attente']),
      );
    _assignees
      ..clear()
      ..addAll(List<String>.from(saisie['assignees'] as List? ?? const []));
    _remises = Map<String, double>.from(saisie['remises'] as Map? ?? {});
    _selectionClientConfirmee = saisie['selection_client_confirmee'] == true;
    _autoriserElementsManquants =
        saisie['autoriser_elements_manquants'] == true;
    _modePaiementBrouillon = saisie['mode_paiement'] as String?;
    _retraitALaLivraison = saisie['retrait_a_la_livraison'] == true;
    _saisieLocaleRestauree = true;
    final preuve = saisie['preuve'] as Map?;
    if (preuve != null) {
      _preuveChoisie = (
        contenu: preuve['contenu'] as Uint8List,
        extension: preuve['extension'] as String,
        typeContenu: preuve['type_contenu'] as String,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _saisieLocaleRestauree) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Votre saisie précédente a été reprise. Elle reste non enregistrée.',
            ),
          ),
        );
      }
    });
  }

  void _sauvegarderSaisieLocale() {
    if (!_nouvelleSaisieLocale || _saisieLocaleFinalisee) return;
    final aDuContenu =
        _clientCtrl.text.trim().isNotEmpty ||
        _telephoneCtrl.text.trim().isNotEmpty ||
        _commentaireCtrl.text.trim().isNotEmpty ||
        _adresseCtrl.text.trim().isNotEmpty ||
        _quantites.isNotEmpty ||
        _elementsManquants.isNotEmpty ||
        _photosEnAttente.isNotEmpty ||
        _photosPubliciteEnAttente.isNotEmpty ||
        _preuveChoisie != null;
    if (!aDuContenu) {
      _saisiesLocales.remove(_cleSaisieLocale);
      return;
    }
    _synchroniserLignes();
    final preuve = _preuveChoisie;
    _saisiesLocales[_cleSaisieLocale] = {
      'client': _clientCtrl.text,
      'telephone': _telephoneCtrl.text,
      'commentaire': _commentaireCtrl.text,
      'adresse': _adresseCtrl.text,
      'livraison': _livraisonCtrl.text,
      'quantites': Map<String, int>.of(_quantites),
      'prix_unitaires': Map<String, int>.of(_prixUnitaires),
      'prix_initiaux': Map<String, int>.of(_prixInitiauxCommande),
      'photos_commande': Map<String, String>.of(_photosCommande),
      'photos_proposition': Map<String, String>.of(_photosProposition),
      'photos_selection': Map<String, String>.of(_photosSelection),
      'photos_supplementaires': {
        for (final entry in _photosSupplementaires.entries)
          entry.key: List<String>.of(entry.value),
      },
      'photos_originales': Map<String, String>.of(_photosOriginales),
      'photos_en_attente': Map<String, Uint8List>.of(_photosEnAttente),
      'photos_originales_en_attente': Map<String, Uint8List>.of(
        _photosOriginalesEnAttente,
      ),
      'nombres_photos': Map<String, int>.of(_nombresPhotos),
      'produits_historiques': Map<String, Produit>.of(_produitsHistoriques),
      'lignes': {
        for (final entry in _lignesParCode.entries)
          entry.key: [
            for (final ligne in entry.value)
              {
                'id': ligne.id,
                'id_temporaire': ligne.idTemporaire,
                'quantite': ligne.quantite,
                'prix': ligne.prix,
                'prix_initial': ligne.prixInitial,
                'photo': ligne.photo,
                'prix_recu_client': ligne.prixRecuClientTexte,
                'prix_recu_client_initial': ligne.prixRecuClientInitialTexte,
                'prix_recu_client_valeur': ligne.prixRecuClientInitial,
                'prix_recu_client_confirme': ligne.prixRecuClientConfirmeTexte,
                'prix_confirme': ligne.prixConfirme,
                'prix_texte': ligne.prixTexte,
                'taille': ligne.taille,
              },
          ],
      },
      'elements_manquants': _elementsManquants
          .map((element) => element.toJson())
          .toList(),
      'photos_publicite_en_attente': _photosPubliciteEnAttente
          .map((photo) => photo.toJson())
          .toList(),
      'assignees': _assignees.toList(),
      'remises': Map<String, double>.of(_remises),
      'selection_client_confirmee': _selectionClientConfirmee,
      'autoriser_elements_manquants': _autoriserElementsManquants,
      'mode_paiement': _modePaiementBrouillon,
      'retrait_a_la_livraison': _retraitALaLivraison,
      if (preuve != null)
        'preuve': {
          'contenu': preuve.contenu,
          'extension': preuve.extension,
          'type_contenu': preuve.typeContenu,
        },
    };
  }

  void _effacerSaisieLocale() {
    _saisiesLocales.remove(_cleSaisieLocale);
    _saisieLocaleFinalisee = false;
    _clientCtrl.clear();
    _telephoneCtrl.clear();
    _commentaireCtrl.clear();
    _adresseCtrl.clear();
    _livraisonCtrl.text = '0';
    _quantites.clear();
    _lignesParCode.clear();
    _prixUnitaires.clear();
    _prixInitiauxCommande.clear();
    _photosProposition.clear();
    _photosSelection.clear();
    _photosSupplementaires.clear();
    _photosPubliciteEnAttente.clear();
    _photosEnAttente.clear();
    _photosOriginalesEnAttente.clear();
    _photosOriginales.clear();
    _photosCommande.clear();
    _nombresPhotos.clear();
    _elementsManquants.clear();
    _assignees.clear();
    _selectionClientConfirmee = false;
    _autoriserElementsManquants = false;
    _modePaiementBrouillon = null;
    _preuveChoisie = null;
    _retraitALaLivraison = false;
    if (mounted) setState(() {});
  }

  Future<void> _confirmerEffacementSaisieLocale() async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Vider le formulaire ?'),
        content: const Text(
          'Les informations saisies et les photos non enregistrées seront effacées de ce formulaire.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('GARDER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('VIDER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    _effacerSaisieLocale();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Le formulaire a été vidé.')));
  }

  void _oublierSaisieLocale() {
    _saisieLocaleFinalisee = true;
    _saisiesLocales.remove(_cleSaisieLocale);
  }

  void _exclureArticlesAbsents() {
    for (var index = 0; index < _elementsManquants.length; index++) {
      final element = _elementsManquants[index];
      if (element.type != TypeElementManquant.articleAbsentSelection ||
          element.code == null) {
        continue;
      }
      final quantite = _quantites.remove(element.code);
      if (quantite != null) {
        _elementsManquants[index] = element.avecQuantite(quantite);
      }
    }
  }

  int? _resoudreAbsence(String code) {
    final index = _elementsManquants.indexWhere(
      (element) =>
          element.type == TypeElementManquant.articleAbsentSelection &&
          element.code == code,
    );
    if (index < 0) return null;
    final quantite = _elementsManquants[index].quantite ?? 1;
    _elementsManquants.removeWhere(
      (element) =>
          element.type == TypeElementManquant.articleAbsentSelection &&
          element.code == code,
    );
    return quantite;
  }

  void _chargerCommandeExistante() {
    final commande = widget.commandeExistante!;
    if (commande['id'] is! String ||
        commande['updated_at'] is! String ||
        commande['client'] is! String ||
        commande['adresse_livraison'] is! String ||
        commande['frais_livraison'] is! int ||
        widget.lignesExistantes.isEmpty) {
      throw const FormatException('Les données de la commande sont invalides.');
    }
    _clientCtrl.text = commande['client'] as String;
    if (_proprietaire) {
      _telephoneCtrl.text = commande['client_telephone']?.toString() ?? '';
    }
    _commentaireCtrl.text = commande['commentaire']?.toString() ?? '';
    _adresseCtrl.text = commande['adresse_livraison'] as String;
    _livraisonCtrl.text = '${commande['frais_livraison']}';
    for (final ligne in widget.lignesExistantes) {
      final code = ligne['code'];
      final quantite = ligne['quantite'];
      final prix = ligne['prix_unitaire'];
      if (ligne['id'] is! String ||
          (ligne['id'] as String).isEmpty ||
          code is! String ||
          code.isEmpty ||
          quantite is! int ||
          quantite <= 0 ||
          prix is! int ||
          prix < 0 ||
          ligne['produit'] is! String) {
        throw const FormatException(
          'Les articles de la commande sont invalides.',
        );
      }
      _quantites[code] = (_quantites[code] ?? 0) + quantite;
      final prixSaisi = _prixModifiables ? _prixEnValidation(ligne) : prix;
      _prixUnitaires.putIfAbsent(code, () => prixSaisi);
      _prixInitiauxCommande.putIfAbsent(code, () => prix);
      if (ligne['image_produit_url'] case final String chemin) {
        _photosCommande.putIfAbsent(code, () => chemin);
      }
      _lignesParCode
          .putIfAbsent(code, () => [])
          .add(
            _LigneSelectionVente(
              code: code,
              id: ligne['id']?.toString(),
              quantite: quantite,
              prix: prixSaisi,
              prixInitial: prix,
              prixRecuClientTexte: _prixInitialVente(ligne)?.toString() ?? '',
              prixRecuClientInitialTexte:
                  _prixInitialVente(ligne)?.toString() ?? '',
              prixRecuClientInitial:
                  (ligne['prix_a_valider'] ?? ligne['prix_recu_client'] ?? prix)
                      as int,
              photo: ligne['image_produit_url']?.toString(),
            ),
          );
      if (!Donnees.produits.any((p) => p.code == code)) {
        _produitsHistoriques[code] = Produit(
          code,
          ligne['produit'] as String,
          prix,
          0,
          '',
          0,
          imageUrl: ligne['image_produit_url']?.toString(),
        );
      }
    }
  }

  void _chargerBrouillon(Map<String, dynamic> brouillon) {
    final donnees = brouillon['donnees'];
    if (brouillon['id'] is! String ||
        brouillon['version'] is! int ||
        !const [
          'PROPRIETAIRE',
          'GESTIONNAIRE',
          'VENDEUR',
        ].contains(brouillon['role_creation']) ||
        donnees is! Map ||
        donnees['client'] is! String ||
        donnees['telephone'] is! String ||
        donnees['adresse'] is! String ||
        donnees['frais_livraison'] is! int ||
        (donnees.containsKey('selection_client_confirmee') &&
            donnees['selection_client_confirmee'] is! bool) ||
        (donnees.containsKey('mode_paiement') &&
            donnees['mode_paiement'] is! String) ||
        (donnees.containsKey('retrait_a_la_livraison') &&
            donnees['retrait_a_la_livraison'] is! bool) ||
        (donnees.containsKey('publicite_id') &&
            donnees['publicite_id'] is! String) ||
        donnees['lignes'] is! List ||
        donnees['assignees'] is! List) {
      throw const FormatException('Les données du catalogue sont invalides.');
    }
    _clientCtrl.text = donnees['client'] as String;
    _telephoneCtrl.text = donnees['telephone'] as String;
    _commentaireCtrl.text = donnees['commentaire']?.toString() ?? '';
    _adresseCtrl.text = donnees['adresse'] as String;
    _livraisonCtrl.text = '${donnees['frais_livraison']}';
    _modePaiementBrouillon = donnees['mode_paiement'] as String?;
    _retraitALaLivraison = donnees['retrait_a_la_livraison'] == true;
    _publiciteId = donnees['publicite_id'] as String?;
    _brouillonId = brouillon['id'] as String;
    _versionBrouillon = brouillon['version'] as int;
    _selectionClientConfirmee = donnees['selection_client_confirmee'] == true;
    _elementsManquants.addAll(
      lireElementsImportManquants(donnees['elements_import_manquants']),
    );
    _photosPubliciteEnAttente.addAll(
      lirePhotosClientAssociees(donnees['photos_client_publicite_en_attente']),
    );
    for (final assignee in donnees['assignees'] as List) {
      if (assignee is! String || !_assignees.add(assignee)) {
        throw const FormatException(
          'Les affectations du catalogue sont invalides.',
        );
      }
    }
    for (final ligne in donnees['lignes'] as List) {
      if (ligne is! Map ||
          ligne['code'] is! String ||
          ligne['quantite'] is! int ||
          (ligne['quantite'] as int) <= 0 ||
          (ligne.containsKey('photo_proposition') &&
              ligne['photo_proposition'] is! String) ||
          (ligne.containsKey('photo_selection_client') &&
              ligne['photo_selection_client'] is! String) ||
          (ligne.containsKey('photo_catalogue_source') &&
              ligne['photo_catalogue_source'] is! String) ||
          (ligne.containsKey('photo_commande') &&
              ligne['photo_commande'] is! String) ||
          (ligne.containsKey('taille') &&
              ![..._taillesVente].contains(ligne['taille'])) ||
          (_creationProprietaire &&
              (ligne['prix_unitaire'] is! int ||
                  (ligne['prix_unitaire'] as int) < 0))) {
        throw const FormatException(
          'Les articles du catalogue sont invalides.',
        );
      }
      final code = ligne['code'] as String;
      if (!Donnees.produits.any((produit) => produit.code == code)) {
        throw FormatException('L’article $code du catalogue est indisponible.');
      }
      final quantite = ligne['quantite'] as int;
      _quantites[code] = (_quantites[code] ?? 0) + quantite;
      if (ligne['photo_commande'] case final String chemin) {
        _photosCommande.putIfAbsent(code, () => chemin);
      }
      if (ligne['photo_proposition'] case final String chemin) {
        _photosProposition[code] = chemin;
      }
      if (ligne['photo_selection_client'] case final String chemin) {
        _photosSelection[code] = chemin;
      }
      if (ligne['photos_selection_client_supplementaires']
          case final List photos) {
        if (photos.any((photo) => photo is! String || photo.isEmpty) ||
            !_photosSelection.containsKey(code)) {
          throw const FormatException('Les photos client sont invalides.');
        }
        _photosSupplementaires[code] = photos.cast<String>().toList();
      } else if (ligne.containsKey('photos_selection_client_supplementaires')) {
        throw const FormatException('Les photos client sont invalides.');
      }
      if (ligne['photo_catalogue_source'] case final String chemin) {
        _photosOriginales[code] = chemin;
      }
      if (_creationProprietaire) {
        _prixUnitaires.putIfAbsent(code, () => ligne['prix_unitaire'] as int);
      }
      final produit = Donnees.produits.firstWhere(
        (produit) => produit.code == code,
      );
      _lignesParCode
          .putIfAbsent(code, () => [])
          .add(
            _LigneSelectionVente(
              code: code,
              quantite: quantite,
              prix: _creationProprietaire
                  ? ligne['prix_unitaire'] as int
                  : produit.prixVente,
              prixRecuClientTexte:
                  ligne['prix_recu_client'] == 0 && ligne['prix_saisi'] != true
                  ? ''
                  : ligne['prix_recu_client']?.toString() ?? '',
              photo: ligne['photo_commande']?.toString(),
              taille: ligne['taille'] as String?,
            ),
          );
    }
    if (_selectionClientConfirmee &&
        (_quantites.isEmpty ||
            _quantites.keys.any(
              (code) => !_photosSelection.containsKey(code),
            ))) {
      throw const FormatException(
        'Les photos confirmées du catalogue sont incomplètes.',
      );
    }
  }

  @override
  void dispose() {
    _sauvegarderSaisieLocale();
    _clientCtrl.dispose();
    _telephoneCtrl.dispose();
    _commentaireCtrl.dispose();
    _adresseCtrl.dispose();
    _livraisonCtrl.dispose();
    _articlesScrollController.dispose();
    _assigneesScrollController.dispose();
    super.dispose();
  }

  Future<void> _chargerDonnees() async {
    try {
      final remises = await Supa.getRemisesArticles();
      final employes =
          !_editionCommande && (_prixModifiables || _choixGestionnairePublicite)
          ? (_choixGestionnairePublicite
                ? await Supa.getGestionnairesPourCommande()
                : await Supa.getEmployes())
          : <Employe>[];
      String? groupeProprietaire;
      if (_proprietaire && !_editionCommande) {
        final proprietaireConnecte = await Supa.getEmployeConnecte();
        if (proprietaireConnecte == null) {
          throw StateError('Propriétaire connecté introuvable.');
        }
        final employeProprietaire = employes
            .where((employe) => employe.id == proprietaireConnecte.id)
            .firstOrNull;
        if (employeProprietaire == null) {
          throw StateError('Groupe du propriétaire connecté introuvable.');
        }
        groupeProprietaire = employeProprietaire.groupeId;
      }
      await _chargerNombresPhotos();
      if (!mounted) return;
      setState(() {
        _remises = remises;
        _employes = employes
            .where(
              (employe) =>
                  employe.actif &&
                  (employe.role == 'GESTIONNAIRE' ||
                      employe.role == 'VENDEUR') &&
                  (!_proprietaire ||
                      groupeProprietaire == null ||
                      employe.groupeId == groupeProprietaire),
            )
            .toList();
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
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

  Widget _tuileEmployeSuivi(Employe employe) => CheckboxListTile(
    value: _assignees.contains(employe.id),
    title: Text('${employe.prenom} ${employe.nom}'),
    subtitle: Text(employe.role),
    onChanged: _enregistrement
        ? null
        : (value) => setState(() {
            if (value == true) {
              if (_choixGestionnairePublicite) _assignees.clear();
              _assignees.add(employe.id);
            } else {
              _assignees.remove(employe.id);
            }
          }),
  );

  Widget _listeEmployesSuivi() {
    if (_employes.length <= 5) {
      return Column(
        children: [
          for (final employe in _employes) _tuileEmployeSuivi(employe),
        ],
      );
    }
    return SizedBox(
      height: 380,
      child: Scrollbar(
        controller: _assigneesScrollController,
        thumbVisibility: true,
        child: ListView.builder(
          controller: _assigneesScrollController,
          itemCount: _employes.length,
          itemBuilder: (context, index) => _tuileEmployeSuivi(_employes[index]),
        ),
      ),
    );
  }

  Future<bool> _verifierStockAjout(
    Produit produit,
    int ajout, {
    bool verifierTotal = false,
  }) async {
    if (_verificationStockEnCours) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vérification du stock en cours.')),
      );
      return false;
    }
    setState(() => _verificationStockEnCours = true);
    try {
      final article = await Supa.rechercherArticleScanVente(produit.code);
      if (!mounted) return false;
      if (article == null ||
          (article.archive &&
              !widget.codesArchivesConfirmes.contains(produit.code))) {
        throw StateError('Cet article est archivé ou introuvable.');
      }
      produit.stock = article.produit.stock;
      produit.imageUrl = article.produit.imageUrl;
      final quantite = _quantites[produit.code] ?? 0;
      final disponible = math.max(0, article.produit.stock - quantite);
      if (ajout > disponible ||
          (verifierTotal && quantite > article.produit.stock)) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              verifierTotal && quantite > article.produit.stock
                  ? 'Stock insuffisant. Quantité disponible : ${article.produit.stock}'
                  : disponible == 0
                  ? 'Stock épuisé pour cet article'
                  : 'Stock insuffisant. Quantité disponible : $disponible',
            ),
          ),
        );
        return false;
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Vérification du stock impossible : ${texteErreur(error)}',
            ),
          ),
        );
      }
      return false;
    } finally {
      if (mounted) setState(() => _verificationStockEnCours = false);
    }
  }

  Future<void> _ajouterArticle() async {
    final resultat =
        await showModalBottomSheet<({Produit produit, List<String>? photos})>(
          context: context,
          isScrollControlled: true,
          builder: (sheetContext) {
            String? erreurScan;
            var recherche = '';
            Future<void> choisirPhotos(Produit produit) async {
              final photos = await Navigator.of(sheetContext)
                  .push<List<String>>(
                    MaterialPageRoute(
                      builder: (_) => GalerieArticlePage(
                        code: produit.code,
                        photoInitiale:
                            _photosCommande[produit.code] ?? produit.imageUrl,
                        selectionCommande: true,
                        selectionMultipleCommande: true,
                        confirmerSelectionCommande: true,
                      ),
                    ),
                  );
              if (photos != null && sheetContext.mounted) {
                Navigator.pop(sheetContext, (produit: produit, photos: photos));
              }
            }

            return StatefulBuilder(
              builder: (context, actualiser) => SafeArea(
                child: SizedBox(
                  height: MediaQuery.sizeOf(context).height * 0.7,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text(
                        'Choisir un article',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Text(
                        'Touchez un article pour ajouter sa photo principale, ou son image pour choisir ses photos.',
                      ),
                      TextField(
                        onChanged: (valeur) =>
                            actualiser(() => recherche = valeur),
                        decoration: InputDecoration(
                          labelText: 'Rechercher un article ou un code-barres',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: _scannerCameraDisponible
                              ? IconButton(
                                  tooltip: 'Scanner un code-barres',
                                  onPressed: () async {
                                    final code = await ouvrirScannerCodeBarres(
                                      sheetContext,
                                    );
                                    if (code == null || !sheetContext.mounted) {
                                      return;
                                    }
                                    final articles = Donnees.produits.where(
                                      (produit) => produit.code == code.trim(),
                                    );
                                    if (articles.isEmpty) {
                                      actualiser(() {
                                        erreurScan =
                                            'Article introuvable pour le code $code.';
                                      });
                                    } else {
                                      Navigator.pop(sheetContext, (
                                        produit: articles.first,
                                        photos: null,
                                      ));
                                    }
                                  },
                                  icon: const Icon(Icons.qr_code_scanner),
                                )
                              : null,
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final selection =
                              await rechercherSelectionArticleParPhoto(
                                sheetContext,
                                Donnees.produits,
                                reconnaissance: _reconnaissance,
                                role: widget.role,
                                choixPhotosCommande: true,
                              );
                          if (selection != null && sheetContext.mounted) {
                            Navigator.pop(sheetContext, selection);
                          }
                        },
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: const Text('RECHERCHER PAR PHOTO'),
                      ),
                      if (erreurScan != null)
                        Text(
                          erreurScan!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      if (filtrerArticles(Donnees.produits, recherche).isEmpty)
                        const CadreListeVide('Aucun article trouvé.'),
                      for (final produit in filtrerArticles(
                        Donnees.produits,
                        recherche,
                      ))
                        ListTile(
                          leading: ArticleImage(
                            chemin: produit.imageUrl,
                            code: produit.code,
                            nombrePhotos: _nombresPhotos[produit.code],
                            onTap: () => choisirPhotos(produit),
                          ),
                          title: Text(produit.nom),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Code ${produit.code}'),
                              DetailsArticle(
                                produit: produit,
                                role: widget.role,
                              ),
                            ],
                          ),
                          trailing: Text('${_prixApresRemise(produit)} FCFA'),
                          onTap: () => Navigator.pop(sheetContext, (
                            produit: produit,
                            photos: null,
                          )),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
    if (resultat == null || !mounted) return;
    await _ajouterSelectionArticle(resultat.produit, resultat.photos);
  }

  Future<void> _ajouterSelectionArticle(
    Produit article,
    List<String>? photos,
  ) async {
    _synchroniserLignes();
    final absence = _elementsManquants
        .where(
          (element) =>
              element.type == TypeElementManquant.articleAbsentSelection &&
              element.code == article.code,
        )
        .firstOrNull;
    final nombrePhotos = photos?.length ?? 0;
    final ajout =
        (absence?.quantite ?? 1) + (nombrePhotos > 0 ? nombrePhotos - 1 : 0);
    if (!await _verifierStockAjout(article, ajout) || !mounted) return;
    setState(() {
      if (!_quantites.containsKey(article.code)) {
        _selectionClientConfirmee = false;
      }
      _prixUnitaires.putIfAbsent(
        article.code,
        () => _prixInitiauxCommande[article.code] ?? article.prixVente,
      );
      final quantiteAbsente = _resoudreAbsence(article.code);
      final lignes = _lignesParCode.putIfAbsent(article.code, () => []);
      if (quantiteAbsente != null &&
          !_quantites.containsKey(article.code) &&
          lignes.isNotEmpty) {
        _quantites[article.code] = quantiteAbsente;
        return;
      }
      final selection = photos == null || photos.isEmpty
          ? <String?>[article.imageUrl]
          : photos.cast<String?>();
      for (var index = 0; index < selection.length; index++) {
        final photo = selection[index];
        final ajout = index == 0 ? quantiteAbsente ?? 1 : 1;
        final existante = lignes
            .where((ligne) => (ligne.photo ?? article.imageUrl) == photo)
            .firstOrNull;
        if (existante == null) {
          lignes.add(
            _LigneSelectionVente(
              code: article.code,
              quantite: ajout,
              prix: article.prixVente,
              photo: photo,
            ),
          );
        } else {
          existante.quantite += ajout;
        }
        _quantites[article.code] = (_quantites[article.code] ?? 0) + ajout;
        if (lignes.length == 1 && photo != null) {
          _photosCommande[article.code] = photo;
        }
      }
    });
  }

  void _retirerArticle(String code) {
    _selectionClientConfirmee = false;
    _elementsManquants.removeWhere(
      (element) =>
          element.type == TypeElementManquant.articleAbsentSelection &&
          element.code == code,
    );
    _autoriserElementsManquants = false;
    _quantites.remove(code);
    _lignesParCode.remove(code);
    _photosProposition.remove(code);
    _photosSelection.remove(code);
    _photosSupplementaires.remove(code);
    _photosPubliciteEnAttente.removeWhere((photo) => photo.code == code);
    _photosEnAttente.remove(code);
    _photosOriginalesEnAttente.remove(code);
    _photosOriginales.remove(code);
    _photosCommande.remove(code);
  }

  void _retirerLigneSelection(_LigneSelectionVente ligne) {
    final lignes = _lignesParCode[ligne.code]!;
    lignes.remove(ligne);
    if (lignes.isEmpty) {
      _retirerArticle(ligne.code);
      return;
    }
    _quantites[ligne.code] = _quantites[ligne.code]! - ligne.quantite;
    final photo = lignes.first.photo;
    if (photo == null) {
      _photosCommande.remove(ligne.code);
    } else {
      _photosCommande[ligne.code] = photo;
    }
  }

  Future<void> _choisirPhotoCommande(
    Produit produit,
    _LigneSelectionVente ligne,
  ) async {
    final chemin = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: produit.code,
          photoInitiale: ligne.photo ?? produit.imageUrl,
          selectionCommande: true,
          confirmerSelectionCommande: true,
        ),
      ),
    );
    if (!mounted ||
        chemin == null ||
        !(_lignesParCode[produit.code]?.contains(ligne) ?? false)) {
      return;
    }
    if ((ligne.photo ?? produit.imageUrl) == chemin) return;
    final lignes = _lignesParCode[produit.code]!;
    final identique = lignes
        .where(
          (autre) =>
              autre != ligne && (autre.photo ?? produit.imageUrl) == chemin,
        )
        .firstOrNull;
    if (identique != null) {
      final fusionner = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Photo déjà utilisée'),
          content: const Text(
            'Cette photo est déjà utilisée dans une autre ligne de cette commande. Voulez-vous fusionner les deux lignes ?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('NON, CONSERVER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('OUI, FUSIONNER'),
            ),
          ],
        ),
      );
      if (!mounted ||
          fusionner == null ||
          !lignes.contains(ligne) ||
          !lignes.contains(identique)) {
        return;
      }
      if (!fusionner) {
        setState(() {
          ligne.photo = chemin;
          if (lignes.first == ligne) _photosCommande[produit.code] = chemin;
        });
        return;
      }
    }
    final conflitPrix =
        identique != null &&
        (identique.prix != ligne.prix ||
            _prixApresRemise(produit, identique) !=
                _prixApresRemise(produit, ligne) ||
            (identique.prixInitial == null) != (ligne.prixInitial == null));
    int? prixChoisi;
    if (conflitPrix) {
      if (!_prixModifiables) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Seul le propriétaire peut choisir le prix pour fusionner ces lignes.',
            ),
          ),
        );
        return;
      }
      final autre = identique;
      final valeurLigne =
          _editionCommande && (ligne.id != null || autre.id != null)
          ? _prixApresRemise(produit, ligne)
          : ligne.prix;
      final valeurAutre =
          _editionCommande && (ligne.id != null || autre.id != null)
          ? _prixApresRemise(produit, autre)
          : autre.prix;
      prixChoisi = await showDialog<int>(
        context: context,
        builder: (context) => SimpleDialog(
          title: const Text('Choisir le prix de la ligne fusionnée'),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, valeurLigne),
              child: Text('Prix de cette ligne : $valeurLigne FCFA'),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, valeurAutre),
              child: Text('Prix de l’autre ligne : $valeurAutre FCFA'),
            ),
          ],
        ),
      );
      if (!mounted ||
          prixChoisi == null ||
          !lignes.contains(ligne) ||
          !lignes.contains(autre)) {
        return;
      }
    }
    setState(() {
      if (identique != null) {
        if (prixChoisi == null) {
          identique.quantite += ligne.quantite;
          lignes.remove(ligne);
        } else {
          final conservee = identique.id != null ? identique : ligne;
          final index = lignes.indexOf(conservee);
          lignes[index] = _LigneSelectionVente(
            code: conservee.code,
            id: conservee.id,
            idTemporaire: conservee.idTemporaire,
            prixInitial: conservee.prixInitial,
            quantite: ligne.quantite + identique.quantite,
            prix: prixChoisi,
            prixRecuClientTexte: conservee.prixRecuClientTexte,
            prixRecuClientInitialTexte: conservee.prixRecuClientInitialTexte,
            prixRecuClientInitial: conservee.prixRecuClientInitial,
            prixRecuClientConfirmeTexte: conservee.prixRecuClientConfirmeTexte,
            prixConfirme: prixChoisi,
            photo: chemin,
          );
          lignes.remove(conservee == ligne ? identique : ligne);
          if (!_editionCommande) _prixUnitaires[produit.code] = prixChoisi;
        }
      } else {
        ligne.photo = chemin;
      }
      final photoPremiere = lignes.first.photo;
      if (photoPremiere == null) {
        _photosCommande.remove(produit.code);
      } else {
        _photosCommande[produit.code] = photoPremiere;
      }
    });
  }

  bool _verifierElementsManquants() {
    if (_elementsManquants.isEmpty || _autoriserElementsManquants) return true;
    _signalerErreurPhoto(
      'Résolvez ou supprimez les éléments en rouge, ou autorisez explicitement la commande.',
    );
    return false;
  }

  Future<void> _associerElementManquant(
    ElementImportManquant element, {
    required bool scanner,
  }) async {
    if (element.photo == null) {
      _signalerErreurPhoto(
        'Associez une photo non associée à cet article pour le confirmer.',
      );
      return;
    }
    final produit = scanner
        ? await scannerArticleCatalogue(context, Donnees.produits)
        : await choisirArticleManquant(
            context,
            Donnees.produits,
            role: widget.role,
          );
    if (!mounted || produit == null) return;
    final codeAttendu = element.codeBarres ?? element.code;
    if (codeAttendu != null && codeAttendu != produit.code) {
      _signalerErreurPhoto('Sélectionnez l’article $codeAttendu.');
      return;
    }
    if (!_quantites.containsKey(produit.code) &&
        !await _verifierStockAjout(produit, element.quantite ?? 1)) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _quantites.putIfAbsent(
        produit.code,
        () => _resoudreAbsence(produit.code) ?? element.quantite ?? 1,
      );
      _prixUnitaires.putIfAbsent(produit.code, () => produit.prixVente);
      if (element.photo != null) {
        if (element.photoBucket == 'photos-publicites-import') {
          _photosPubliciteEnAttente.add(
            PhotoClientAssociee(code: produit.code, photo: element.photo!),
          );
        } else {
          _ajouterPhotoSelection(produit.code, element.photo!);
        }
      }
      _selectionClientConfirmee =
          _quantites.isNotEmpty &&
          !_elementsManquants.any(
            (autre) =>
                autre != element &&
                autre.type == TypeElementManquant.articleAbsentSelection,
          ) &&
          _quantites.keys.every(_photosSelection.containsKey);
      _elementsManquants.remove(element);
      if (element.photo != null) {
        _elementsManquants.removeWhere(
          (autre) =>
              autre.type == TypeElementManquant.articleAbsentSelection &&
              autre.code == produit.code,
        );
      }
    });
  }

  void _ajouterPhotoSelection(String code, String chemin) {
    if (!_photosSelection.containsKey(code)) {
      _photosSelection[code] = chemin;
    } else {
      _photosSupplementaires.putIfAbsent(code, () => []).add(chemin);
    }
  }

  List<({String chemin, bool publicite})> _photosAssociees(String code) => [
    if (_photosSelection[code] case final String chemin)
      (chemin: chemin, publicite: false),
    for (final chemin in _photosSupplementaires[code] ?? <String>[])
      (chemin: chemin, publicite: false),
    for (final photo in _photosPubliciteEnAttente)
      if (photo.code == code) (chemin: photo.photo, publicite: true),
  ];

  void _supprimerElementManquant(ElementImportManquant element) {
    setState(() {
      if (element.type == TypeElementManquant.articleAbsentSelection &&
          element.code != null &&
          _quantites.containsKey(element.code)) {
        _retirerArticle(element.code!);
      } else {
        _elementsManquants.remove(element);
        _autoriserElementsManquants = false;
      }
    });
  }

  String _cheminNouvellePhoto() {
    final aleatoire = math.Random.secure();
    final identifiant = List.generate(
      16,
      (_) => aleatoire.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    return '$_brouillonId/$identifiant.jpg';
  }

  void _signalerErreurPhoto(String message) {
    setState(() => _erreurPhoto = message);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red.shade800),
    );
  }

  Future<void> _enregistrerPhotoProposition(
    Produit produit,
    Uint8List contenu,
  ) async {
    if (!_quantites.containsKey(produit.code)) {
      final absence = _elementsManquants
          .where(
            (element) =>
                element.type == TypeElementManquant.articleAbsentSelection &&
                element.code == produit.code,
          )
          .firstOrNull;
      if (!await _verifierStockAjout(produit, absence?.quantite ?? 1)) return;
    }
    final originale = await compute(preparerPhotoCatalogue, contenu);
    final marquee = await compute(_marquerPhoto, (contenu, produit.code));
    if (marquee.length > 5242880) {
      throw const FormatException('La photo marquée dépasse 5 Mo.');
    }
    final relue = await compute(_associerPhotos, ([marquee], {produit.code}));
    if (!relue.containsKey(produit.code)) {
      throw const FormatException('Le code de la photo est illisible.');
    }
    String? chemin;
    String? cheminOriginal;
    if (_brouillonId != null) {
      chemin = _cheminNouvellePhoto();
      await Supa.televerserPhotoBrouillon(chemin: chemin, contenu: marquee);
      cheminOriginal = _cheminNouvellePhoto();
      await Supa.televerserPhotoBrouillon(
        chemin: cheminOriginal,
        contenu: originale,
      );
    }
    if (!mounted) return;
    setState(() {
      _quantites.putIfAbsent(
        produit.code,
        () => _resoudreAbsence(produit.code) ?? 1,
      );
      _prixUnitaires.putIfAbsent(produit.code, () => produit.prixVente);
      if (chemin == null) {
        _photosEnAttente[produit.code] = marquee;
        _photosOriginalesEnAttente[produit.code] = originale;
      } else {
        _photosProposition[produit.code] = chemin;
        _photosOriginales[produit.code] = cheminOriginal!;
        _photosEnAttente.remove(produit.code);
        _photosOriginalesEnAttente.remove(produit.code);
      }
      _photosSelection.remove(produit.code);
      _photosSupplementaires.remove(produit.code);
      _photosPubliciteEnAttente.removeWhere(
        (photo) => photo.code == produit.code,
      );
      _selectionClientConfirmee = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Photo prête pour la commande.')),
    );
  }

  Future<void> _ajouterArticleDepuisPhoto() async {
    setState(() {
      _enregistrement = true;
      _erreurPhoto = null;
    });
    try {
      final photo = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 1600,
        maxHeight: 1600,
        requestFullMetadata: false,
      );
      if (photo == null || !mounted) return;
      final contenu = await photo.readAsBytes();
      if (!mounted) return;
      final analyse = await analyserCodeArticlePhoto(contenu);
      if (!mounted) return;
      if (analyse.produit != null) {
        final produit =
            Donnees.produits
                .where((p) => p.code == analyse.produit!.code)
                .firstOrNull ??
            analyse.produit!;
        if (!Donnees.produits.any((p) => p.code == produit.code)) {
          Donnees.produits.add(produit);
        }
        await _ajouterSelectionArticle(produit, null);
        return;
      }
      ResultatReconnaissancePhoto? resultat;
      String? erreurReconnaissance;
      {
        setState(() {
          _analysePhotoEnCours = true;
          _progressionPhoto = null;
        });
        try {
          resultat = await _reconnaissance.rechercher(
            contenu,
            Donnees.produits,
            progression: (termine, total) {
              if (mounted) {
                setState(
                  () => _progressionPhoto = total > 0
                      ? (termine / total).clamp(0.0, 1.0)
                      : null,
                );
              }
            },
          );
        } on Exception catch (error) {
          erreurReconnaissance =
              'Reconnaissance indisponible : ${texteErreur(error)}';
          debugPrint(erreurReconnaissance);
        } finally {
          if (mounted) setState(() => _analysePhotoEnCours = false);
        }
      }
      if (!mounted) return;
      var afficherCatalogue = resultat == null || resultat.propositions.isEmpty;
      var aucuneCorrespondance = false;
      var recherche = '';
      final produit = await showModalBottomSheet<Produit>(
        context: context,
        isScrollControlled: true,
        builder: (context) => StatefulBuilder(
          builder: (context, actualiser) => SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.8,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      erreurReconnaissance ??
                          (resultat == null || resultat.propositions.isEmpty
                              ? 'Aucune proposition disponible. Choisissez manuellement l’article.'
                              : 'Propositions expérimentales : vérifiez la photo et choisissez l’article correspondant.'),
                      style: TextStyle(
                        color:
                            (erreurReconnaissance != null ||
                                resultat == null ||
                                resultat.propositions.isEmpty)
                            ? Colors.red.shade800
                            : null,
                      ),
                    ),
                  ),
                  if (resultat != null && resultat.imagesIndisponibles > 0)
                    Text(
                      '${resultat.imagesIndisponibles} photo(s) du catalogue n’ont pas pu être analysées.',
                      style: TextStyle(color: Colors.red.shade800),
                    ),
                  if (aucuneCorrespondance)
                    Text(
                      'Aucune correspondance confirmée : choisissez manuellement un article.',
                      style: TextStyle(color: Colors.red.shade800),
                    ),
                  Image.memory(
                    contenu,
                    height: 100,
                    cacheWidth: 400,
                    fit: BoxFit.contain,
                    errorBuilder: (context, error, stackTrace) =>
                        const Text('Impossible de lire la photo sélectionnée.'),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: TextField(
                      onChanged: (valeur) => actualiser(() {
                        recherche = valeur;
                        if (valeur.trim().isNotEmpty) afficherCatalogue = true;
                      }),
                      decoration: InputDecoration(
                        labelText: 'Rechercher un article ou un code-barres',
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _scannerCameraDisponible
                            ? IconButton(
                                tooltip: 'Scanner un code-barres',
                                onPressed: () async {
                                  final code = await ouvrirScannerCodeBarres(
                                    context,
                                  );
                                  if (code != null && context.mounted) {
                                    actualiser(() {
                                      recherche = code.trim();
                                      afficherCatalogue = true;
                                    });
                                  }
                                },
                                icon: const Icon(Icons.qr_code_scanner),
                              )
                            : null,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      children: [
                        if (resultat != null &&
                            resultat.propositions.isNotEmpty &&
                            !afficherCatalogue) ...[
                          for (final proposition in resultat.propositions)
                            ListTile(
                              leading: ArticleImage(
                                chemin: proposition.produit.imageUrl,
                                code: proposition.produit.code,
                                nombrePhotos:
                                    _nombresPhotos[proposition.produit.code],
                              ),
                              title: Text(proposition.produit.nom),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Code ${proposition.produit.code}'),
                                  DetailsArticle(
                                    produit: proposition.produit,
                                    role: widget.role,
                                  ),
                                ],
                              ),
                              onTap: () =>
                                  Navigator.pop(context, proposition.produit),
                            ),
                          TextButton(
                            onPressed: () => actualiser(() {
                              afficherCatalogue = true;
                              aucuneCorrespondance = true;
                            }),
                            child: Text(
                              'AUCUNE CORRESPONDANCE — CHOISIR MANUELLEMENT',
                              style: TextStyle(color: Colors.red.shade800),
                            ),
                          ),
                        ] else ...[
                          if (filtrerArticles(
                            Donnees.produits,
                            recherche,
                          ).isEmpty)
                            const CadreListeVide('Aucun article trouvé.'),
                          for (final produit in filtrerArticles(
                            Donnees.produits,
                            recherche,
                          ))
                            ListTile(
                              leading: ArticleImage(
                                chemin: produit.imageUrl,
                                code: produit.code,
                                nombrePhotos: _nombresPhotos[produit.code],
                              ),
                              title: Text(produit.nom),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Code ${produit.code}'),
                                  DetailsArticle(
                                    produit: produit,
                                    role: widget.role,
                                  ),
                                ],
                              ),
                              onTap: () => Navigator.pop(context, produit),
                            ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (produit == null || !mounted) return;
      await _enregistrerPhotoProposition(produit, contenu);
    } catch (error) {
      if (!mounted) return;
      _signalerErreurPhoto(
        'Impossible d’ajouter la photo : ${texteErreur(error)}',
      );
    } finally {
      if (mounted) {
        setState(() {
          _enregistrement = false;
          _analysePhotoEnCours = false;
          _progressionPhoto = null;
        });
      }
    }
  }

  Future<void> _importerSelectionClient() async {
    setState(() {
      _enregistrement = true;
      _erreurPhoto = null;
    });
    try {
      final fichiers = await ImagePicker().pickMultiImage(
        requestFullMetadata: false,
      );
      if (fichiers.isEmpty || !mounted) return;
      final jpeg = <String, Uint8List>{};
      final echecs = <ElementImportManquant>[];
      final photosNonAssociees = <String, Uint8List>{};
      final codesImportables = {
        ..._quantites.keys,
        for (final element in _elementsManquants)
          if (element.type == TypeElementManquant.articleAbsentSelection &&
              element.code != null)
            element.code!,
      };
      for (var index = 0; index < fichiers.length; index++) {
        final fichier = fichiers[index];
        void signalerEchec(
          String libelle, {
          String? code,
          String? codeBarres,
          Uint8List? photo,
        }) {
          final element = ElementImportManquant(
            id: 'photo-${DateTime.now().microsecondsSinceEpoch}-$index',
            type: TypeElementManquant.photoNonAssociee,
            libelle: libelle,
            code: code,
            codeBarres: codeBarres,
          );
          echecs.add(element);
          if (photo != null) photosNonAssociees[element.id] = photo;
        }

        try {
          final contenu = await fichier.readAsBytes();
          if (!mounted) return;
          final analyse = await analyserCodeArticlePhoto(contenu);
          if (!mounted) return;
          final codeBarres = analyse.produit?.code;
          if (codeBarres != null) {
            final photo = await compute(preparerPhotoCatalogue, contenu);
            if (!codesImportables.contains(codeBarres) ||
                jpeg.containsKey(codeBarres) ||
                _photosAssociees(codeBarres).isNotEmpty) {
              signalerEchec(
                codesImportables.contains(codeBarres)
                    ? '${fichier.name} : article déjà associé'
                    : fichier.name,
                codeBarres: codeBarres,
                photo: photo,
              );
            } else {
              if (!Donnees.produits.any((p) => p.code == codeBarres)) {
                Donnees.produits.add(analyse.produit!);
              }
              jpeg[codeBarres] = photo;
            }
            continue;
          }
          final produit = await choisirArticleSurPhoto(
            context,
            contenu,
            Donnees.produits
                .where((produit) => codesImportables.contains(produit.code))
                .toList(),
            reconnaissance: _reconnaissance,
            role: widget.role,
            catalogueRestreint: true,
            analyseCode: analyse,
          );
          if (!mounted) return;
          if (produit == null) {
            signalerEchec(
              fichier.name,
              photo: await compute(preparerPhotoCatalogue, contenu),
            );
          } else if (jpeg.containsKey(produit.code) ||
              _photosAssociees(produit.code).isNotEmpty) {
            signalerEchec(
              '${fichier.name} : article déjà associé',
              photo: await compute(preparerPhotoCatalogue, contenu),
            );
          } else {
            jpeg[produit.code] = await compute(preparerPhotoCatalogue, contenu);
          }
        } on Exception catch (error) {
          signalerEchec('${fichier.name} : ${texteErreur(error)}');
        }
      }
      if (!mounted) return;
      final confirme = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Vérifier la sélection du client'),
          content: SizedBox(
            width: 450,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text(
                    'Vérifiez chaque photo et son article. Les éléments non importés seront signalés en rouge. Le catalogue sera enregistré.',
                  ),
                  for (final entree in jpeg.entries)
                    ListTile(
                      leading: Image.memory(
                        entree.value,
                        width: 56,
                        height: 56,
                        fit: BoxFit.cover,
                      ),
                      title: Text(
                        Donnees.produits
                            .firstWhere((produit) => produit.code == entree.key)
                            .nom,
                      ),
                      subtitle: Text('Code ${entree.key}'),
                    ),
                  if (echecs.isNotEmpty)
                    Text(
                      '${echecs.length} photo(s) n’ont pas pu être associées.',
                      style: TextStyle(color: Colors.red.shade800),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('CONFIRMER LA SÉLECTION'),
            ),
          ],
        ),
      );
      if (confirme != true || !mounted) return;
      final chemins = <String, String>{..._photosSelection};
      for (final entree in jpeg.entries) {
        final chemin = _cheminNouvellePhoto();
        try {
          await Supa.televerserPhotoBrouillon(
            chemin: chemin,
            contenu: entree.value,
          );
          chemins[entree.key] = chemin;
        } on Exception catch (error) {
          final element = ElementImportManquant(
            id: 'televersement-${entree.key}-${DateTime.now().microsecondsSinceEpoch}',
            type: TypeElementManquant.photoNonAssociee,
            libelle: '${entree.key} : ${texteErreur(error)}',
            code: entree.key,
            codeBarres: entree.key,
          );
          echecs.add(element);
          photosNonAssociees[element.id] = entree.value;
        }
      }
      for (var index = 0; index < echecs.length; index++) {
        final element = echecs[index];
        final photo = photosNonAssociees[element.id];
        if (photo == null) continue;
        try {
          final chemin = _cheminNouvellePhoto();
          await Supa.televerserPhotoBrouillon(chemin: chemin, contenu: photo);
          echecs[index] = element.avecPhoto(chemin);
        } on Exception catch (error) {
          echecs[index] = ElementImportManquant(
            id: element.id,
            type: element.type,
            libelle: '${element.libelle} : ${texteErreur(error)}',
            code: element.code,
            codeBarres: element.codeBarres,
            photo: element.photo,
            photoBucket: element.photoBucket,
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _photosSelection
          ..clear()
          ..addAll(chemins);
        for (final produit in Donnees.produits) {
          if (!chemins.containsKey(produit.code)) continue;
          final quantite = _resoudreAbsence(produit.code);
          if (quantite != null) {
            _quantites[produit.code] = quantite;
            _prixUnitaires.putIfAbsent(produit.code, () => produit.prixVente);
          }
        }
        _selectionClientConfirmee =
            _quantites.isNotEmpty &&
            !_elementsManquants.any(
              (element) =>
                  element.type == TypeElementManquant.articleAbsentSelection,
            ) &&
            _quantites.keys.every(chemins.containsKey);
        _elementsManquants.addAll(echecs);
        for (final code in _quantites.keys.where(
          (code) =>
              !chemins.containsKey(code) &&
              !_photosPubliciteEnAttente.any((photo) => photo.code == code),
        )) {
          final produit = Donnees.produits
              .where((p) => p.code == code)
              .firstOrNull;
          _elementsManquants.add(
            ElementImportManquant(
              id: 'absent-$code',
              type: TypeElementManquant.articleAbsentSelection,
              libelle: produit?.nom ?? code,
              code: code,
            ),
          );
        }
        _exclureArticlesAbsents();
        _autoriserElementsManquants = false;
      });
      await _sauvegarderBrouillon();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Choisissez les quantités, puis enregistrez le catalogue.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      _signalerErreurPhoto(
        'Impossible d’importer la sélection : ${texteErreur(error)}',
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  Future<Map<String, dynamic>> _sauvegarderBrouillon() async {
    final photosPublicite =
        _photosPubliciteEnAttente.isNotEmpty ||
        _elementsManquants.any(
          (element) =>
              element.photo != null &&
              element.photoBucket == 'photos-publicites-import',
        );
    if (photosPublicite) {
      await _sauvegarderBrouillonBrut(sansPhotosPublicite: true);
    }
    for (final photo in _photosPubliciteEnAttente.toList()) {
      final contenu = await Supa.telechargerPhotoImportPublicite(photo.photo);
      final chemin = _cheminNouvellePhoto();
      await Supa.televerserPhotoBrouillon(chemin: chemin, contenu: contenu);
      _ajouterPhotoSelection(photo.code, chemin);
      _photosPubliciteEnAttente.remove(photo);
    }
    for (var index = 0; index < _elementsManquants.length; index++) {
      final element = _elementsManquants[index];
      if (element.photo == null ||
          element.photoBucket != 'photos-publicites-import') {
        continue;
      }
      final contenu = await Supa.telechargerPhotoImportPublicite(
        element.photo!,
      );
      final chemin = _cheminNouvellePhoto();
      await Supa.televerserPhotoBrouillon(chemin: chemin, contenu: contenu);
      _elementsManquants[index] = element.avecPhoto(
        chemin,
        bucket: 'brouillons-vente',
      );
    }
    return _sauvegarderBrouillonBrut();
  }

  Future<Map<String, dynamic>> _sauvegarderBrouillonBrut({
    bool sansPhotosPublicite = false,
  }) async {
    _synchroniserLignes();
    final lignes = <String, int>{
      ..._quantites,
      for (final element in _elementsManquants)
        if (element.type == TypeElementManquant.articleAbsentSelection &&
            element.code != null &&
            element.quantite != null)
          element.code!: element.quantite!,
    };
    final brouillon = await Supa.sauverBrouillonVente(
      id: _brouillonId,
      version: _versionBrouillon,
      donnees: {
        'client': _clientCtrl.text.trim(),
        'telephone': _telephoneCtrl.text.trim(),
        'commentaire': _commentaireCtrl.text.trim(),
        'adresse': _adresseCtrl.text.trim(),
        'frais_livraison': _fraisLivraison,
        if (_modePaiementBrouillon != null)
          'mode_paiement': _modePaiementBrouillon,
        if (_proprietaire) 'retrait_a_la_livraison': _retraitALaLivraison,
        if (_publiciteId != null) 'publicite_id': _publiciteId,
        'elements_import_manquants': _elementsManquants.map((element) {
          final donnees = element.toJson();
          if (sansPhotosPublicite &&
              element.photoBucket == 'photos-publicites-import') {
            if (element.photo != null) {
              donnees['photo_source_publicite'] = element.photo!;
            }
            donnees.remove('photo');
            donnees.remove('photo_bucket');
          }
          return donnees;
        }).toList(),
        'autoriser_elements_manquants': _autoriserElementsManquants,
        if (sansPhotosPublicite && _photosPubliciteEnAttente.isNotEmpty)
          'photos_client_publicite_en_attente': _photosPubliciteEnAttente
              .map((photo) => photo.toJson())
              .toList(),
        'assignees': (_creationProprietaire || _choixGestionnairePublicite)
            ? _assignees.toList()
            : <String>[],
        'lignes': [
          for (final entry in lignes.entries)
            if (_lignesParCode[entry.key] case final lignes?)
              for (final ligne in lignes)
                _donneesLigneBrouillon(
                  ligne.code,
                  ligne.quantite,
                  ligne.prix,
                  ligne.photo,
                  ligne.prixRecuClientTexte,
                  ligne.taille,
                )
            else
              _donneesLigneBrouillon(
                entry.key,
                entry.value,
                _prixUnitaires[entry.key],
                _photosCommande[entry.key],
                '',
                null,
              ),
        ],
        'selection_client_confirmee': _selectionClientConfirmee,
      },
    );
    if (brouillon['id'] is! String ||
        brouillon['version'] is! int ||
        (_brouillonId != null && brouillon['id'] != _brouillonId) ||
        (_versionBrouillon != null &&
            (brouillon['version'] as int) <= _versionBrouillon!)) {
      throw StateError(
        'Réponse de sauvegarde invalide. Actualisez le catalogue.',
      );
    }
    _brouillonId = brouillon['id'] as String;
    _versionBrouillon = brouillon['version'] as int;
    return brouillon;
  }

  Map<String, dynamic> _donneesLigneBrouillon(
    String code,
    int quantite,
    int? prix,
    String? photo,
    String prixRecuClientTexte,
    String? taille,
  ) => {
    'code': code,
    'quantite': quantite,
    if (taille != null) 'taille': taille,
    if (_creationProprietaire)
      'prix_unitaire': prix ?? (throw StateError('Prix manquant pour $code.')),
    if (_prixRecuClientVisible)
      'prix_recu_client': int.tryParse(prixRecuClientTexte.trim()) ?? 0,
    if (_prixRecuClientVisible && int.tryParse(prixRecuClientTexte.trim()) == 0)
      'prix_saisi': true,
    if (_photosProposition[code] case final String chemin)
      'photo_proposition': chemin,
    if (_photosSelection[code] case final String chemin)
      'photo_selection_client': chemin,
    if (_photosSupplementaires[code] case final List<String> photos
        when photos.isNotEmpty)
      'photos_selection_client_supplementaires': photos,
    if (_photosOriginales[code] case final String chemin)
      'photo_catalogue_source': chemin,
    if (photo != null) 'photo_commande': photo,
  };

  Future<void> _sauverBrouillon() async {
    if (!_formKey.currentState!.validate()) return;
    if (_quantites.isEmpty &&
        !(_autoriserElementsManquants && _elementsManquants.isNotEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ajoutez un article au catalogue.')),
      );
      return;
    }
    setState(() => _enregistrement = true);
    var brouillonEnregistre = false;
    try {
      var brouillon = await _sauvegarderBrouillon();
      brouillonEnregistre = true;
      var photosAjoutees = false;
      for (final entree in _photosEnAttente.entries.toList()) {
        final chemin = _cheminNouvellePhoto();
        await Supa.televerserPhotoBrouillon(
          chemin: chemin,
          contenu: entree.value,
        );
        final originale = _photosOriginalesEnAttente[entree.key];
        if (originale == null) {
          throw StateError('Photo originale manquante pour ${entree.key}.');
        }
        final cheminOriginal = _cheminNouvellePhoto();
        await Supa.televerserPhotoBrouillon(
          chemin: cheminOriginal,
          contenu: originale,
        );
        _photosProposition[entree.key] = chemin;
        _photosOriginales[entree.key] = cheminOriginal;
        _photosEnAttente.remove(entree.key);
        _photosOriginalesEnAttente.remove(entree.key);
        photosAjoutees = true;
      }
      if (photosAjoutees) brouillon = await _sauvegarderBrouillon();
      _oublierSaisieLocale();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Catalogue ${brouillon['reference']} enregistré.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            brouillonEnregistre
                ? 'Catalogue enregistré, mais les photos ne sont pas toutes confirmées : ${_erreurCatalogue(error)}. Vérifiez le catalogue avant de réessayer.'
                : 'Enregistrement non confirmé : ${_erreurCatalogue(error)}. Vérifiez et actualisez la liste des catalogues avant de réessayer.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  Future<void> _soumettreBrouillon() async {
    if (!_verifierElementsManquants()) return;
    if (!_formKey.currentState!.validate()) return;
    if (!_validerCommentaireAvecTailles()) return;
    if (_quantites.isEmpty) {
      _signalerErreurPhoto('Ajoutez un article avant de soumettre.');
      return;
    }
    if ((_creationProprietaire || _choixGestionnairePublicite) &&
        _assignees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Affectez le suivi à un employé.')),
      );
      return;
    }
    if (_proprietaire && _modePaiementBrouillon == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sélectionnez un mode de paiement.')),
      );
      return;
    }
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmer la commande'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Client : ${_clientCtrl.text.trim()}'),
              ...Donnees.produits
                  .where((produit) => _quantites.containsKey(produit.code))
                  .map(
                    (produit) => Text(
                      '${produit.nom} · ${produit.code} × ${_quantites[produit.code]}',
                    ),
                  ),
              const SizedBox(height: 8),
              Text(
                'Total : ${_montantArticles(validerPrix: true) + _fraisLivraison} FCFA',
              ),
              const SizedBox(height: 8),
              Text(
                _creationProprietaire
                    ? 'La commande sera proposée pour livraison.'
                    : 'La commande sera proposée pour livraison ou soumise au propriétaire selon vos autorisations.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('CONFIRMER ET SOUMETTRE'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    setState(() => _enregistrement = true);
    var sauvegardeReussie = false;
    try {
      await _verifierRemises();
      await _sauvegarderBrouillon();
      sauvegardeReussie = true;
      if (!mounted) return;
      final photos = await _preparerPhotosCatalogue();
      final commande = await Supa.soumettreBrouillonVente(
        id: _brouillonId!,
        version: _versionBrouillon!,
        photos: photos,
        paiement: _proprietaire ? _modePaiementBrouillon : null,
        publiciteId: _publiciteId,
        retraitALaLivraison: _proprietaire && _retraitALaLivraison,
      );
      final erreurPreuve = await _enregistrerPreuvePaiement(
        commande['id'].toString(),
      );
      await _enregistrerSuitesCommande(commande['id'].toString());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${commande['statut'] == 'EN_ATTENTE' ? 'Commande ${commande['reference']} créée et proposée pour livraison.' : 'Commande ${commande['reference']} soumise pour validation.'} '
            'Total enregistré : ${commande['total']} FCFA. '
            'Montant réellement encaissé : ${commande['total_reel_encaisse'] ?? commande['total']} FCFA.'
            '${erreurPreuve == null ? '' : ' Preuve non importée : $erreurPreuve. Importez-la depuis la commande.'}',
          ),
          backgroundColor: erreurPreuve == null ? vertC : rougeC,
        ),
      );
      _oublierSaisieLocale();
      _ouvrirDetailCommande(commande);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            sauvegardeReussie
                ? 'Soumission non confirmée : ${_erreurCatalogue(error)}. Vérifiez la liste des commandes avant de réessayer.'
                : 'Enregistrement non confirmé : ${_erreurCatalogue(error)}. Vérifiez et actualisez la liste des catalogues avant de réessayer.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  Future<List<Map<String, String>>> _preparerPhotosCatalogue() async {
    final codes = {
      ..._photosOriginales.keys,
      ..._photosOriginalesEnAttente.keys,
    }..removeWhere((code) => !_quantites.containsKey(code));
    if (codes.isEmpty) return [];
    final utilisateur = Supa.client.auth.currentUser?.id;
    if (utilisateur == null) {
      throw StateError('Aucune session active pour enregistrer les photos.');
    }
    final photos = <Map<String, String>>[];
    for (final code in codes) {
      final contenu =
          _photosOriginalesEnAttente[code] ??
          await Supa.telechargerPhotoBrouillon(_photosOriginales[code]!);
      final galerie = await Supa.getPhotosArticle(code);
      var semblable = false;
      for (final photo in galerie) {
        final existante = await _telechargerPhotoCatalogue(photo.chemin);
        if (await compute(photosCatalogueSemblables, (contenu, existante))) {
          semblable = true;
          break;
        }
      }
      if (semblable) continue;
      final contenuCompresse = await compute(preparerPhotoCatalogue, contenu);
      final aleatoire = math.Random.secure();
      final identifiant = List.generate(
        16,
        (_) => aleatoire.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final chemin = 'articles/commandes/$utilisateur/$identifiant.jpg';
      await Supa.televerserImageCatalogue(
        chemin: chemin,
        contenu: contenuCompresse,
      );
      photos.add({
        'code': code,
        'chemin': chemin,
        'empreinte': sha256.convert(contenuCompresse).toString(),
      });
    }
    return photos;
  }

  Future<void> _enregistrerSuitesCommande(String commandeId) async {
    final problemes = <String>[];
    final commentaire = _commentaireAvecTailles();
    if (commentaire.isNotEmpty) {
      try {
        await Supa.definirCommentaireCommandeVente(commandeId, commentaire);
      } catch (error) {
        problemes.add('le commentaire (${texteErreur(error)})');
      }
    }
    if (_proprietaire) {
      final nouveauxPrix = <String, int>{};
      final produits = <Produit>[];
      for (final produit in _catalogueAvecHistorique) {
        final prix = _prixUnitaires[produit.code];
        if (_quantites.containsKey(produit.code) &&
            prix != null &&
            prix != produit.prixVente) {
          nouveauxPrix[produit.code] = prix;
          produits.add(produit);
        }
      }
      try {
        await Supa.memoriserPrixVenteArticles(nouveauxPrix);
        for (final produit in produits) {
          produit.prixVente = nouveauxPrix[produit.code]!;
        }
      } catch (error) {
        problemes.add('le nouveau prix de vente (${texteErreur(error)})');
      }
    }
    if (problemes.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Commande enregistrée, mais ${problemes.join(' et ')} n’a pas été enregistré.',
          ),
        ),
      );
    }
  }

  Future<void> _enregistrerCommandeExistante() async {
    if (!_formKey.currentState!.validate()) return;
    if (!_validerCommentaireAvecTailles()) return;
    if (_quantites.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ajoutez au moins un article.')),
      );
      return;
    }
    setState(() => _enregistrement = true);
    try {
      _synchroniserLignes();
      for (final code in _quantites.keys) {
        final quantiteInitiale = widget.lignesExistantes
            .where((ligne) => ligne['code'] == code)
            .fold<int>(0, (total, ligne) => total + (ligne['quantite'] as int));
        if (_quantites[code]! > quantiteInitiale) {
          final produit = _catalogueAvecHistorique.firstWhere(
            (produit) => produit.code == code,
          );
          if (!await _verifierStockAjout(produit, 0, verifierTotal: true)) {
            return;
          }
        }
      }
      await _verifierRemises();
      await Supa.modifierCommandeVenteEnAttente(
        id: widget.commandeExistante!['id'] as String,
        version: widget.commandeExistante!['updated_at'] as String,
        client: _clientCtrl.text.trim(),
        telephone: _telephoneCtrl.text.trim(),
        adresse: _adresseCtrl.text.trim(),
        frais: _fraisLivraison,
        lignes: [
          for (final code in _quantites.keys)
            for (final ligne in _lignesParCode[code]!)
              {
                if (ligne.id != null) 'id': ligne.id,
                if (ligne.id == null) 'nouvelle_ligne': true,
                'code': ligne.code,
                'quantite': ligne.quantite,
                'prix_unitaire': ligne.prix,
                if (_prixRecuClientVisible &&
                    (ligne.id == null ||
                        ligne.prixRecuClientTexte.trim() !=
                            ligne.prixRecuClientInitialTexte.trim()))
                  'prix_recu_client': int.tryParse(
                    ligne.prixRecuClientTexte.trim(),
                  ),
                if (ligne.photo case final String chemin)
                  'photo_commande': chemin,
              },
        ],
      );
      if (_commentaireAvecTailles() !=
          (widget.commandeExistante!['commentaire']?.toString() ?? '')) {
        await Supa.definirCommentaireCommandeVente(
          widget.commandeExistante!['id'] as String,
          _commentaireAvecTailles(),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            !_proprietaire && _telephoneCtrl.text.trim().isNotEmpty
                ? 'Commande modifiée. Numéro envoyé au propriétaire pour validation.'
                : 'Commande modifiée.',
          ),
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Modification non confirmée : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  void _ouvrirDetailCommande(Map<String, dynamic> resultat) {
    final commande = <String, dynamic>{
      ...resultat,
      'client': resultat['client'] ?? _clientCtrl.text.trim(),
      'client_telephone': _proprietaire
          ? resultat['client_telephone'] ?? _telephoneCtrl.text.trim()
          : null,
      'adresse_livraison':
          resultat['adresse_livraison'] ?? _adresseCtrl.text.trim(),
      'paiement':
          resultat['paiement'] ??
          (_proprietaire ? _modePaiementBrouillon : null),
    };
    unawaited(
      Navigator.pushReplacement<bool, bool>(
        context,
        MaterialPageRoute<bool>(
          builder: (_) =>
              DetailCommandeVentePage(commande: commande, role: widget.role),
        ),
        result: true,
      ),
    );
  }

  Future<void> _enregistrer() async {
    if (_photosPubliciteEnAttente.isNotEmpty ||
        _elementsManquants.any(
          (element) => element.photoBucket == 'photos-publicites-import',
        )) {
      await _soumettreBrouillon();
      return;
    }
    if (!_verifierElementsManquants()) return;
    if (!_formKey.currentState!.validate()) return;
    if (!_validerCommentaireAvecTailles()) return;
    if (_quantites.isEmpty ||
        ((_proprietaire || _choixGestionnairePublicite) &&
            _assignees.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Ajoutez un article et attribuez le suivi à un employé.',
          ),
        ),
      );
      return;
    }

    setState(() => _enregistrement = true);
    try {
      _synchroniserLignes();
      for (final code in _quantites.keys) {
        final produit = _catalogueAvecHistorique.firstWhere(
          (produit) => produit.code == code,
        );
        if (!await _verifierStockAjout(produit, 0, verifierTotal: true)) return;
      }
      await _verifierRemises();
      if (!mounted) return;
      if (_proprietaire && _montantArticles(validerPrix: true) != _sousTotal) {
        final total = _montantArticles(validerPrix: true) + _fraisLivraison;
        final confirme = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Valider la commande'),
            content: Text('Total après validation : $total FCFA'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('CONFIRMER LA VALIDATION'),
              ),
            ],
          ),
        );
        if (confirme != true || !mounted) return;
      }
      final photos = await _preparerPhotosCatalogue();
      final commande = await Supa.creerCommandeVente(
        nomClient: _clientCtrl.text.trim(),
        telephone: _telephoneCtrl.text.trim(),
        adresse: _adresseCtrl.text.trim(),
        fraisLivraison: _fraisLivraison,
        lignes: [
          for (final code in _quantites.keys)
            for (final ligne in _lignesParCode[code]!)
              {
                'code': ligne.code,
                'quantite': ligne.quantite,
                if (widget.codesArchivesConfirmes.contains(ligne.code))
                  'archive_confirme': true,
                if (_proprietaire) 'prix_unitaire': ligne.prix,
                if (_prixRecuClientVisible)
                  'prix_recu_client':
                      int.tryParse(ligne.prixRecuClientTexte.trim()) ?? 0,
                if (_prixRecuClientVisible &&
                    int.tryParse(ligne.prixRecuClientTexte.trim()) == 0)
                  'prix_saisi': true,
                if (ligne.photo case final String chemin)
                  'photo_commande': chemin,
              },
        ],
        assignees: (_proprietaire || _choixGestionnairePublicite)
            ? _assignees.toList()
            : const [],
        photos: photos,
        paiement: _proprietaire ? _modePaiementBrouillon : null,
        publiciteId: _publiciteId,
        retraitALaLivraison: _proprietaire && _retraitALaLivraison,
      );
      final erreurPreuve = await _enregistrerPreuvePaiement(
        commande['id'].toString(),
      );
      await _enregistrerSuitesCommande(commande['id'].toString());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${commande['statut'] == 'EN_ATTENTE' ? 'Commande ${commande['reference']} créée, en attente d’attribution à un livreur.' : 'Commande ${commande['reference']} soumise pour validation.'} '
            'Total enregistré : ${commande['total']} FCFA. '
            'Montant réellement encaissé : ${commande['total_reel_encaisse'] ?? commande['total']} FCFA.'
            '${erreurPreuve == null ? '' : ' Preuve non importée : $erreurPreuve. Importez-la depuis la commande.'}',
          ),
          backgroundColor: erreurPreuve == null ? vertC : rougeC,
        ),
      );
      _oublierSaisieLocale();
      _ouvrirDetailCommande(commande);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Création non confirmée : ${texteErreur(error)}. Vérifiez la liste des commandes avant de réessayer.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_chargement && _erreur == null) _synchroniserLignes();
    final produitsChoisis = _catalogueAvecHistorique
        .where((produit) => _quantites.containsKey(produit.code))
        .toList();
    final produitsParCode = {
      for (final produit in produitsChoisis) produit.code: produit,
    };
    final lignesChoisies = [
      for (final produit in produitsChoisis) ...?_lignesParCode[produit.code],
    ];
    return Scaffold(
      backgroundColor: fond,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: Text(
          _editionCommande
              ? 'MODIFIER LA COMMANDE'
              : widget.brouillon == null
              ? 'NOUVELLE COMMANDE DE VENTE'
              : 'MODIFIER LE CATALOGUE',
        ),
        actions: [
          if (_nouvelleSaisieLocale)
            IconButton(
              tooltip: 'Vider le formulaire',
              onPressed: _enregistrement
                  ? null
                  : _confirmerEffacementSaisieLocale,
              icon: const Icon(Icons.delete_sweep_outlined),
            ),
          if (_brouillonsActifs && !_editionCommande)
            _NotificationBrouillons(role: widget.role),
        ],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Impossible de charger la commande : $_erreur'),
              ),
            )
          : LayoutBuilder(
              builder: (context, constraints) {
                const clientEndKey = ValueKey<String>('vente-client-end');
                const articlesEndKey = ValueKey<String>('vente-articles-end');
                const livraisonEndKey = ValueKey<String>('vente-livraison-end');
                const recapStartKey = ValueKey<String>('vente-recap-start');
                const actionsStartKey = ValueKey<String>('vente-actions-start');
                final contenu = <Widget>[
                  TextFormField(
                    controller: _clientCtrl,
                    enabled: !_enregistrement,
                    decoration: const InputDecoration(
                      labelText: 'Nom du client *',
                      border: OutlineInputBorder(),
                    ),
                    validator: (value) => value == null || value.trim().isEmpty
                        ? 'Le nom du client est obligatoire'
                        : null,
                  ),
                  const SizedBox(height: 8),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: TextFormField(
                          controller: _telephoneCtrl,
                          enabled: !_enregistrement,
                          keyboardType: TextInputType.phone,
                          validator: (value) =>
                              (value ?? '').trim().isNotEmpty &&
                                  lienWhatsApp(value) == null
                              ? 'Numéro invalide'
                              : null,
                          decoration: InputDecoration(
                            labelText: _editionCommande && !_proprietaire
                                ? 'Proposer un numéro'
                                : 'Téléphone (facultatif)',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextFormField(
                          controller: _adresseCtrl,
                          enabled: !_enregistrement,
                          decoration: const InputDecoration(
                            labelText: 'Adresse de livraison *',
                            border: OutlineInputBorder(),
                            isDense: true,
                          ),
                          validator: (value) =>
                              value == null || value.trim().isEmpty
                              ? 'L’adresse de livraison est obligatoire'
                              : null,
                        ),
                      ),
                    ],
                  ),
                  if (_editionCommande && !_proprietaire)
                    const Text(
                      'Laissez le numéro vide pour conserver le contact actuel. Tout nouveau numéro sera soumis au propriétaire.',
                    ),
                  const SizedBox.shrink(key: clientEndKey),
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Text(
                        _creationProprietaire || _editionCommande
                            ? 'Articles et prix de cette commande'
                            : 'Articles et prix de vente',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 17,
                        ),
                      ),
                      if (lignesChoisies.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 9,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${lignesChoisies.length} article(s) sélectionné(s)',
                            style: const TextStyle(
                              color: Color(0xFF1D4ED8),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                      FilledButton.icon(
                        onPressed: _enregistrement ? null : _ajouterArticle,
                        icon: const Icon(Icons.add),
                        label: const Text('ARTICLE'),
                      ),
                    ],
                  ),
                  if (produitsChoisis.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: CadreListeVide(
                        'Ajoutez les articles de la commande.',
                      ),
                    ),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 210),
                    child: Scrollbar(
                      controller: _articlesScrollController,
                      thumbVisibility: true,
                      child: SingleChildScrollView(
                        controller: _articlesScrollController,
                        primary: false,
                        child: ListeArticlesFiltrable<_LigneSelectionVente>(
                          articles: lignesChoisies,
                          scannerRecherche: true,
                          texteRecherche: (ligne) =>
                              '${produitsParCode[ligne.code]!.nom} ${ligne.code}',
                          construire: (context, ligne) {
                            final produit = produitsParCode[ligne.code]!;
                            final prixSaisi = _prixModifiables
                                ? int.tryParse(ligne.prixTexte.trim())
                                : int.tryParse(
                                    ligne.prixRecuClientTexte.trim(),
                                  );
                            final prixCompare = prixSaisi ?? produit.prixVente;
                            final couleurPrix = prixCompare < produit.prixVente
                                ? rougeC
                                : prixCompare > produit.prixVente
                                ? vertC
                                : Colors.amber;
                            final bordurePrix = OutlineInputBorder(
                              borderSide: BorderSide(
                                color: couleurPrix,
                                width: 2,
                              ),
                            );
                            return Card(
                              key: ValueKey(ligne.idTemporaire),
                              child: InkWell(
                                onTap: _enregistrement
                                    ? null
                                    : () =>
                                          _choisirPhotoCommande(produit, ligne),
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      ArticleImage(
                                        chemin: ligne.photo ?? produit.imageUrl,
                                        code: produit.code,
                                        conserverPhotoHistorique:
                                            ligne.photo != null,
                                        nombrePhotos:
                                            _nombresPhotos[produit.code],
                                        taille: 52,
                                        onTap: _enregistrement
                                            ? null
                                            : () => _choisirPhotoCommande(
                                                produit,
                                                ligne,
                                              ),
                                      ),
                                      const SizedBox(width: 10),
                                      SizedBox(
                                        width: 300,
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              produit.nom,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                            Text('Code ${produit.code}'),
                                            if (widget.codesArchivesConfirmes
                                                .contains(produit.code))
                                              const Text(
                                                'Article archivé',
                                                style: TextStyle(
                                                  color: rougeC,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            if (widget.articlesScannes
                                                    .containsKey(
                                                      produit.code,
                                                    ) &&
                                                (_quantites[produit.code] ??
                                                        0) >
                                                    produit.stock)
                                              const Text(
                                                'Stock insuffisant · validation du propriétaire',
                                                style: TextStyle(
                                                  color: rougeC,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            if ((_remises[produit.code] ?? 0) >
                                                    0 &&
                                                !(_editionCommande &&
                                                    ligne.prixInitial != null))
                                              Text(
                                                'Promotion : -${_remises[produit.code]} % · '
                                                '${_prixApresRemise(produit, _prixRecuClientVisible ? null : ligne)} FCFA',
                                                style: const TextStyle(
                                                  color: Colors.deepOrange,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            Text(
                                              'Quantité : ${ligne.quantite}',
                                            ),
                                            if (!_editionCommande) ...[
                                              const SizedBox(height: 6),
                                              SizedBox(
                                                width: 160,
                                                child: DropdownButtonFormField<String>(
                                                  initialValue:
                                                      ligne.taille ?? '',
                                                  decoration:
                                                      const InputDecoration(
                                                        labelText:
                                                            'Taille (facultatif)',
                                                        isDense: true,
                                                        border:
                                                            OutlineInputBorder(),
                                                      ),
                                                  items: [
                                                    const DropdownMenuItem(
                                                      value: '',
                                                      child: Text(
                                                        'Sans taille',
                                                      ),
                                                    ),
                                                    for (final taille
                                                        in _taillesVente)
                                                      DropdownMenuItem(
                                                        value: taille,
                                                        child: Text(taille),
                                                      ),
                                                  ],
                                                  onChanged: _enregistrement
                                                      ? null
                                                      : (value) => setState(
                                                          () => ligne.taille =
                                                              value == null ||
                                                                  value.isEmpty
                                                              ? null
                                                              : value,
                                                        ),
                                                ),
                                              ),
                                            ],
                                            DetailsArticle(
                                              produit: produit,
                                              role: widget.role,
                                            ),
                                            if (_editionCommande) ...[
                                              if (!_prixModifiables &&
                                                  !_prixRecuClientVisible)
                                                Text(
                                                  'Prix de vente : ${ligne.prix} FCFA',
                                                ),
                                              if (!_prixModifiables &&
                                                  !_prixRecuClientVisible &&
                                                  ligne
                                                      .prixRecuClientTexte
                                                      .isNotEmpty)
                                                Text(
                                                  'Prix initial : ${ligne.prixRecuClientTexte} FCFA',
                                                ),
                                            ],
                                            if (_prixModifiables ||
                                                _prixRecuClientVisible)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 4,
                                                ),
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    const Text(
                                                      'Prix de vente',
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 3),
                                                    ConstrainedBox(
                                                      constraints:
                                                          const BoxConstraints(
                                                            maxWidth: 170,
                                                          ),
                                                      child: Semantics(
                                                        label: 'Prix de vente',
                                                        child: _prixModifiables
                                                            ? TextFormField(
                                                                key: ObjectKey(
                                                                  ligne
                                                                      .cleChampPrix,
                                                                ),
                                                                enabled:
                                                                    !_enregistrement,
                                                                initialValue:
                                                                    '${ligne.prix}',
                                                                keyboardType:
                                                                    TextInputType
                                                                        .number,
                                                                inputFormatters: [
                                                                  FilteringTextInputFormatter
                                                                      .digitsOnly,
                                                                ],
                                                                decoration: InputDecoration(
                                                                  suffixText:
                                                                      'FCFA',
                                                                  isDense: true,
                                                                  enabledBorder:
                                                                      bordurePrix,
                                                                  focusedBorder:
                                                                      bordurePrix,
                                                                ),
                                                                onChanged: (value) {
                                                                  final prix =
                                                                      int.tryParse(
                                                                        value
                                                                            .trim(),
                                                                      );
                                                                  setState(() {
                                                                    ligne.prixTexte =
                                                                        value;
                                                                    if (prix !=
                                                                            null &&
                                                                        prix >=
                                                                            0) {
                                                                      ligne.prix =
                                                                          prix;
                                                                      _prixUnitaires[produit
                                                                              .code] =
                                                                          prix;
                                                                    }
                                                                  });
                                                                },
                                                                validator: (value) {
                                                                  final prix =
                                                                      int.tryParse(
                                                                        value?.trim() ??
                                                                            '',
                                                                      );
                                                                  return prix ==
                                                                              null ||
                                                                          prix <
                                                                              0
                                                                      ? 'Prix invalide'
                                                                      : null;
                                                                },
                                                              )
                                                            : TextFormField(
                                                                key: ValueKey(
                                                                  'prix-recu-${ligne.idTemporaire}-${ligne.versionPrixRecu}',
                                                                ),
                                                                enabled:
                                                                    !_enregistrement,
                                                                initialValue: ligne
                                                                    .prixRecuClientTexte,
                                                                keyboardType:
                                                                    TextInputType
                                                                        .number,
                                                                inputFormatters: [
                                                                  FilteringTextInputFormatter
                                                                      .digitsOnly,
                                                                ],
                                                                decoration: InputDecoration(
                                                                  hintText:
                                                                      '${_prixApresRemise(produit)}',
                                                                  suffixText:
                                                                      'FCFA',
                                                                  isDense: true,
                                                                  enabledBorder:
                                                                      bordurePrix,
                                                                  focusedBorder:
                                                                      bordurePrix,
                                                                ),
                                                                onChanged:
                                                                    (
                                                                      value,
                                                                    ) => setState(
                                                                      () => ligne.prixRecuClientTexte =
                                                                          value,
                                                                    ),
                                                                validator: (value) {
                                                                  final texte =
                                                                      value
                                                                          ?.trim() ??
                                                                      '';
                                                                  if (texte
                                                                      .isEmpty) {
                                                                    return null;
                                                                  }
                                                                  final prix =
                                                                      int.tryParse(
                                                                        texte,
                                                                      );
                                                                  return prix ==
                                                                              null ||
                                                                          prix <
                                                                              0
                                                                      ? 'Prix invalide'
                                                                      : null;
                                                                },
                                                              ),
                                                      ),
                                                    ),
                                                    if (_prixModifiables)
                                                      Wrap(
                                                        spacing: 8,
                                                        children: [
                                                          IconButton(
                                                            tooltip:
                                                                'Valider le prix saisi',
                                                            onPressed:
                                                                _enregistrement ||
                                                                    prixSaisi ==
                                                                        null
                                                                ? null
                                                                : () => setState(() {
                                                                    ligne.prixConfirme =
                                                                        ligne
                                                                            .prix;
                                                                    FocusScope.of(
                                                                      context,
                                                                    ).unfocus();
                                                                  }),
                                                            icon: const Icon(
                                                              Icons
                                                                  .check_circle,
                                                              color: vertC,
                                                            ),
                                                          ),
                                                          IconButton(
                                                            tooltip:
                                                                'Annuler la modification du prix',
                                                            onPressed:
                                                                _enregistrement
                                                                ? null
                                                                : () => setState(() {
                                                                    ligne.prix =
                                                                        ligne
                                                                            .prixConfirme;
                                                                    ligne.prixTexte =
                                                                        '${ligne.prixConfirme}';
                                                                    _prixUnitaires[produit
                                                                        .code] = ligne
                                                                        .prixConfirme;
                                                                    ligne.cleChampPrix =
                                                                        Object();
                                                                  }),
                                                            icon: const Icon(
                                                              Icons.cancel,
                                                              color: rougeC,
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            if (_proprietaire)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  top: 6,
                                                ),
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    if (produit
                                                            .fournisseur
                                                            ?.isNotEmpty ??
                                                        false)
                                                      Padding(
                                                        padding:
                                                            const EdgeInsets.only(
                                                              bottom: 6,
                                                            ),
                                                        child: Container(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal: 8,
                                                                vertical: 4,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: Colors
                                                                .purple
                                                                .shade50,
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  4,
                                                                ),
                                                            border: Border.all(
                                                              color: Colors
                                                                  .purple
                                                                  .shade200,
                                                            ),
                                                          ),
                                                          child: Text(
                                                            'Fournisseur : ${produit.fournisseur}',
                                                            style: TextStyle(
                                                              fontSize: 12,
                                                              color: Colors
                                                                  .purple
                                                                  .shade800,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    Container(
                                                      padding:
                                                          const EdgeInsets.symmetric(
                                                            horizontal: 8,
                                                            vertical: 4,
                                                          ),
                                                      decoration: BoxDecoration(
                                                        color:
                                                            Colors.blue.shade50,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              4,
                                                            ),
                                                        border: Border.all(
                                                          color: Colors
                                                              .blue
                                                              .shade200,
                                                        ),
                                                      ),
                                                      child: Text(
                                                        'Prix achat : ${prixAchatAffiche(produit)}',
                                                        style: TextStyle(
                                                          fontSize: 12,
                                                          color: Colors
                                                              .blue
                                                              .shade800,
                                                          fontWeight:
                                                              FontWeight.w600,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            if (_photosAssociees(
                                              produit.code,
                                            ).isNotEmpty) ...[
                                              Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  const Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Icon(
                                                        Icons.check_circle,
                                                        color: vertC,
                                                        size: 18,
                                                      ),
                                                      SizedBox(width: 4),
                                                      Flexible(
                                                        child: Text(
                                                          'Article confirmé par le client',
                                                          style: TextStyle(
                                                            color: vertC,
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                  TextButton.icon(
                                                    onPressed: () => showDialog<void>(
                                                      context: context,
                                                      builder: (_) =>
                                                          _PhotosClientAssocieesDialog(
                                                            photos:
                                                                _photosAssociees(
                                                                  produit.code,
                                                                ),
                                                          ),
                                                    ),
                                                    icon: const Icon(
                                                      Icons.photo_outlined,
                                                    ),
                                                    label: const Text(
                                                      'Photos associé',
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ] else if (_photosEnAttente
                                                    .containsKey(
                                                      produit.code,
                                                    ) ||
                                                _photosProposition.containsKey(
                                                  produit.code,
                                                ))
                                              const Text(
                                                'Photo prête à enregistrer',
                                              ),
                                          ],
                                        ),
                                      ),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            tooltip: 'Ajouter une unité',
                                            padding: EdgeInsets.zero,
                                            visualDensity:
                                                VisualDensity.compact,
                                            constraints: const BoxConstraints(
                                              minWidth: 30,
                                              minHeight: 30,
                                            ),
                                            onPressed:
                                                _enregistrement ||
                                                    _verificationStockEnCours
                                                ? null
                                                : () async {
                                                    if (!await _verifierStockAjout(
                                                          produit,
                                                          1,
                                                        ) ||
                                                        !mounted) {
                                                      return;
                                                    }
                                                    if (!(_lignesParCode[produit
                                                                .code]
                                                            ?.contains(ligne) ??
                                                        false)) {
                                                      return;
                                                    }
                                                    setState(() {
                                                      ligne.quantite++;
                                                      _quantites[produit.code] =
                                                          _quantites[produit
                                                              .code]! +
                                                          1;
                                                    });
                                                  },
                                            icon: const Icon(
                                              Icons.add_circle_outline,
                                              size: 20,
                                            ),
                                          ),
                                          SizedBox(
                                            width: 24,
                                            child: Text(
                                              '${ligne.quantite}',
                                              textAlign: TextAlign.center,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Retirer une unité',
                                            padding: EdgeInsets.zero,
                                            visualDensity:
                                                VisualDensity.compact,
                                            constraints: const BoxConstraints(
                                              minWidth: 30,
                                              minHeight: 30,
                                            ),
                                            onPressed: _enregistrement
                                                ? null
                                                : () => setState(() {
                                                    if (ligne.quantite == 1) {
                                                      _retirerLigneSelection(
                                                        ligne,
                                                      );
                                                    } else {
                                                      ligne.quantite--;
                                                      _quantites[produit.code] =
                                                          _quantites[produit
                                                              .code]! -
                                                          1;
                                                    }
                                                  }),
                                            icon: const Icon(
                                              Icons.remove_circle_outline,
                                              size: 20,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        '${_prixReference(produit, ligne) * ligne.quantite} FCFA',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12,
                                        ),
                                      ),
                                      IconButton(
                                        tooltip: 'Supprimer l’article',
                                        padding: EdgeInsets.zero,
                                        visualDensity: VisualDensity.compact,
                                        constraints: const BoxConstraints(
                                          minWidth: 30,
                                          minHeight: 30,
                                        ),
                                        onPressed: _enregistrement
                                            ? null
                                            : () => setState(
                                                () => _retirerLigneSelection(
                                                  ligne,
                                                ),
                                              ),
                                        icon: const Icon(Icons.close, size: 18),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                  ),
                  ListeElementsImportManquants(
                    elements: _elementsManquants,
                    catalogue: _catalogueAvecHistorique,
                    occupe: _enregistrement,
                    autorise: _autoriserElementsManquants,
                    onAutorise: (value) =>
                        setState(() => _autoriserElementsManquants = value),
                    onSupprimer: _supprimerElementManquant,
                    onAssocier: (element) =>
                        _associerElementManquant(element, scanner: false),
                    onScanner: (element) =>
                        _associerElementManquant(element, scanner: true),
                  ),
                  if (widget.brouillon != null ||
                      (_brouillonsActifs && _reconnaissanceActive)) ...[
                    if (_analysePhotoEnCours)
                      BarreProgressionArticles(progression: _progressionPhoto),
                    OutlinedButton.icon(
                      onPressed: _enregistrement
                          ? null
                          : _ajouterArticleDepuisPhoto,
                      icon: const Icon(Icons.add_photo_alternate_outlined),
                      label: const Text('AJOUTER UN ARTICLE DEPUIS UNE PHOTO'),
                    ),
                  ],
                  if (_brouillonId != null) ...[
                    OutlinedButton.icon(
                      onPressed: _enregistrement
                          ? null
                          : _importerSelectionClient,
                      icon: const Icon(Icons.photo_library_outlined),
                      label: const Text('IMPORTER LES PHOTOS DU CLIENT'),
                    ),
                  ],
                  if (_erreurPhoto != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        _erreurPhoto!,
                        style: TextStyle(color: Colors.red.shade800),
                      ),
                    ),
                  const SizedBox.shrink(key: articlesEndKey),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _livraisonCtrl,
                    enabled:
                        !_enregistrement &&
                        (!_editionCommande || _proprietaire),
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Coût de la livraison (FCFA) *',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() {}),
                    validator: (value) {
                      final montant = int.tryParse(value?.trim() ?? '');
                      return montant == null || montant < 0
                          ? 'Entrez un coût valide (0 ou plus)'
                          : null;
                    },
                  ),
                  const SizedBox(height: 12),
                  if (_proprietaire && !_editionCommande) ...[
                    DropdownButtonFormField<String>(
                      initialValue: _modePaiementBrouillon,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Mode de paiement',
                        border: OutlineInputBorder(),
                      ),
                      hint: const Text('Choisir le mode de paiement'),
                      items: const [
                        DropdownMenuItem(
                          value: 'ESPECES',
                          child: Text('Espèces'),
                        ),
                        DropdownMenuItem(
                          value: 'MOMO',
                          child: Text('Mobile Money'),
                        ),
                        DropdownMenuItem(
                          value: 'ORANGE_MONEY',
                          child: Text('Orange Money'),
                        ),
                      ],
                      onChanged: _proprietaire && !_enregistrement
                          ? (value) =>
                                setState(() => _modePaiementBrouillon = value)
                          : null,
                      validator: (value) => _proprietaire && value == null
                          ? 'Le mode de paiement est obligatoire'
                          : null,
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (!_editionCommande &&
                      const {
                        'PROPRIETAIRE',
                        'GESTIONNAIRE',
                        'VENDEUR',
                      }.contains(widget.role)) ...[
                    OutlinedButton.icon(
                      onPressed: _enregistrement
                          ? null
                          : _choisirPreuvePaiement,
                      icon: const Icon(Icons.upload_file),
                      label: Text(
                        _preuveChoisie == null
                            ? 'IMPORTER LA PREUVE DE PAIEMENT CLIENT'
                            : 'CHANGER LA PREUVE DE PAIEMENT CLIENT',
                      ),
                    ),
                    if (_preuveChoisie != null) ...[
                      const Text(
                        'Preuve sélectionnée. Elle sera enregistrée lors de la création de la commande, pas dans le catalogue.',
                      ),
                      TextButton(
                        onPressed: _enregistrement
                            ? null
                            : () => setState(() => _preuveChoisie = null),
                        child: const Text('RETIRER LA PREUVE SÉLECTIONNÉE'),
                      ),
                    ],
                    const SizedBox(height: 12),
                  ],
                  if (_proprietaire && !_editionCommande)
                    CheckboxListTile(
                      value: _retraitALaLivraison,
                      onChanged: _enregistrement
                          ? null
                          : (value) => setState(
                              () => _retraitALaLivraison = value ?? false,
                            ),
                      title: const Text('Associer un retrait à la livraison'),
                      subtitle: const Text(
                        'Montant des articles uniquement, sur le compte du paiement choisi.',
                      ),
                    ),
                  const SizedBox.shrink(key: livraisonEndKey),
                  const SizedBox.shrink(key: recapStartKey),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      children: [
                        _ligneTotal(
                          'Nombre d’articles',
                          _quantites.values.fold<int>(
                            0,
                            (total, quantite) => total + quantite,
                          ),
                          unite: '',
                        ),
                        _ligneTotal('Marchandise', _sousTotal),
                        _ligneTotal('Livraison', _fraisLivraison),
                        const Divider(),
                        _ligneTotal(
                          'TOTAL FIXE',
                          _sousTotal + _fraisLivraison,
                          gras: true,
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _commentaireCtrl,
                    enabled: !_enregistrement,
                    maxLength: 500,
                    minLines: 1,
                    maxLines: 3,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Commentaire (optionnel)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (!_editionCommande &&
                      (_prixModifiables || _choixGestionnairePublicite)) ...[
                    const SizedBox(height: 20),
                    const Text(
                      'Attribuer le suivi de la commande à',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 17,
                      ),
                    ),
                    if (_employes.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: CadreListeVide(
                          'Aucun gestionnaire ou vendeur actif à affecter.',
                        ),
                      ),
                    if (_employes.isNotEmpty) _listeEmployesSuivi(),
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Une offre reste disponible pendant 1 heure. Les livreurs peuvent accepter de 6 h à 15 h, heure du Cameroun. Après acceptation, le retrait doit être confirmé dans les 2 heures, puis la livraison effectuée en 4 heures.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ] else if (!_creationProprietaire && !_editionCommande)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'Le propriétaire validera le prix, les frais et le numéro de téléphone renseigné.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  const SizedBox.shrink(key: actionsStartKey),
                  const SizedBox(height: 8),
                  if (!_editionCommande &&
                      (_brouillonsActifs || widget.brouillon != null)) ...[
                    OutlinedButton.icon(
                      onPressed: _enregistrement ? null : _sauverBrouillon,
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('ENREGISTRER EN BROUILLON'),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (_editionCommande)
                    FilledButton(
                      onPressed: _enregistrement
                          ? null
                          : _enregistrerCommandeExistante,
                      child: const Text('ENREGISTRER LES MODIFICATIONS'),
                    )
                  else if (_brouillonId == null)
                    FilledButton(
                      onPressed: _enregistrement ? null : _enregistrer,
                      style: FilledButton.styleFrom(
                        backgroundColor: vertC,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                      ),
                      child: _enregistrement
                          ? const CircularProgressIndicator()
                          : Text(
                              _proprietaire
                                  ? 'CRÉER ET ENVOYER POUR LIVRAISON'
                                  : 'SOUMETTRE POUR VALIDATION',
                            ),
                    )
                  else ...[
                    FilledButton(
                      onPressed: _enregistrement ? null : _soumettreBrouillon,
                      child: const Text('SOUMETTRE LA COMMANDE'),
                    ),
                  ],
                  OutlinedButton(
                    onPressed: _enregistrement
                        ? null
                        : () => Navigator.of(context).maybePop(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF374151),
                      side: const BorderSide(color: Color(0xFFD1D5DB)),
                      padding: const EdgeInsets.symmetric(vertical: 11),
                    ),
                    child: const Text('ANNULER'),
                  ),
                ];
                int indexOf(Key key) =>
                    contenu.indexWhere((widget) => widget.key == key);
                List<Widget> entre(int debut, int fin) =>
                    contenu.sublist(debut, fin);

                final clientEnd = indexOf(clientEndKey);
                final articlesEnd = indexOf(articlesEndKey);
                final livraisonEnd = indexOf(livraisonEndKey);
                final recapStart = indexOf(recapStartKey);
                final actionsStart = indexOf(actionsStartKey);
                final infosClient = entre(0, clientEnd);
                final articles = entre(clientEnd + 1, articlesEnd);
                final livraison = entre(articlesEnd + 1, livraisonEnd);
                final recap = entre(recapStart + 1, actionsStart);
                final actions = entre(actionsStart + 1, contenu.length);

                Widget panneau(String? titre, List<Widget> enfants) => Card(
                  margin: EdgeInsets.zero,
                  color: Colors.white,
                  elevation: 1,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: Color(0xFFE5E7EB)),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (titre != null) ...[
                          Text(
                            titre,
                            style: const TextStyle(
                              color: Color(0xFF263238),
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 10),
                        ],
                        ...enfants,
                      ],
                    ),
                  ),
                );

                final contenuGauche = <Widget>[
                  panneau('INFORMATIONS CLIENT', infosClient),
                  const SizedBox(height: 10),
                  panneau(null, articles),
                  const SizedBox(height: 10),
                  panneau('LIVRAISON & PAIEMENT', livraison),
                ];
                final contenuRecap = <Widget>[...recap, ...actions];
                final bureau = constraints.maxWidth >= 1000;

                return Form(
                  key: _formKey,
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1440),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 12,
                        ),
                        child: bureau
                            ? Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(
                                    flex: 8,
                                    child: SingleChildScrollView(
                                      primary: false,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: contenuGauche,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    flex: 4,
                                    child: panneau(
                                      'RÉCAPITULATIF',
                                      contenuRecap,
                                    ),
                                  ),
                                ],
                              )
                            : SingleChildScrollView(
                                primary: false,
                                keyboardDismissBehavior:
                                    ScrollViewKeyboardDismissBehavior.onDrag,
                                padding: EdgeInsets.only(
                                  bottom:
                                      MediaQuery.viewInsetsOf(context).bottom +
                                      20,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    ...contenuGauche,
                                    const SizedBox(height: 10),
                                    panneau('RÉCAPITULATIF', contenuRecap),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ),
                );
              },
            ),
    );
  }

  Widget _ligneTotal(
    String libelle,
    int montant, {
    bool gras = false,
    String unite = 'FCFA',
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              libelle,
              style: TextStyle(fontWeight: gras ? FontWeight.w900 : null),
            ),
          ),
          Text(
            '$montant${unite.isEmpty ? '' : ' $unite'}',
            style: TextStyle(fontWeight: gras ? FontWeight.w900 : null),
          ),
        ],
      ),
    );
  }
}

bool commandeEnAttenteDeLivraison(
  Map<String, dynamic> commande, {
  String? statutLivraison,
}) =>
    const {'EN_ATTENTE', 'EN_LIVRAISON'}.contains(commande['statut']) &&
    statutLivraison != 'LIVREE';

DateTime _ilYaUnMois(DateTime maintenant) {
  final utc = maintenant.toUtc();
  final dernierJour = DateTime.utc(utc.year, utc.month, 0).day;
  return DateTime.utc(
    utc.year,
    utc.month - 1,
    utc.day < dernierJour ? utc.day : dernierJour,
    utc.hour,
    utc.minute,
    utc.second,
    utc.millisecond,
    utc.microsecond,
  );
}

/// Une commande est archivée automatiquement un mois après sa création.
bool commandeArchivee(Map<String, dynamic> commande, DateTime maintenant) {
  if (commande['archive_le'] != null) return true;
  if (commande['archive_restauree_le'] != null) return false;
  final creation = DateTime.tryParse(commande['cree_le']?.toString() ?? '');
  return creation != null && creation.isBefore(_ilYaUnMois(maintenant));
}

/// Les commandes archivées à valider ou annulées sont supprimables sans délai.
bool commandeSupprimable(Map<String, dynamic> commande, DateTime maintenant) {
  if (commandeArchivee(commande, maintenant) &&
      const {'A_VALIDER', 'ANNULEE'}.contains(commande['statut'])) {
    return true;
  }
  final creation = DateTime.tryParse(commande['cree_le']?.toString() ?? '');
  return creation != null &&
      !creation.isAfter(
        DateTime(maintenant.year - 1, maintenant.month, maintenant.day),
      );
}

class CommandesVentePage extends StatefulWidget {
  const CommandesVentePage({
    super.key,
    required this.role,
    this.livraisonsSeulement = false,
    this.archives = false,
    this.integre = false,
  });

  final String role;
  final bool livraisonsSeulement;
  final bool archives;

  /// Affichée dans un onglet : sans barre d'application.
  final bool integre;

  @override
  State<CommandesVentePage> createState() => _CommandesVentePageState();
}

String dateHeureCommandeVente(Object? value) {
  final instant = DateTime.tryParse(value?.toString() ?? '');
  if (instant == null) return '';
  final date = heureCameroun(instant);
  String deux(int n) => n.toString().padLeft(2, '0');
  return '${deux(date.day)}/${deux(date.month)}/${date.year} '
      'à ${deux(date.hour)}:${deux(date.minute)}';
}

String _dateCivileCommande(DateTime date) =>
    '${date.day.toString().padLeft(2, '0')}/'
    '${date.month.toString().padLeft(2, '0')}/${date.year}';

Future<String?> _saisirMotifCommande({
  required BuildContext context,
  required String titre,
  required String action,
}) {
  var motif = '';
  return showDialog<String>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, actualiser) => AlertDialog(
        title: Text(titre),
        content: TextField(
          autofocus: true,
          maxLines: 3,
          onChanged: (value) => actualiser(() => motif = value),
          decoration: const InputDecoration(
            labelText: 'Motif obligatoire',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('RETOUR'),
          ),
          FilledButton(
            onPressed: motif.trim().isEmpty
                ? null
                : () => Navigator.pop(dialogContext, motif.trim()),
            child: Text(action),
          ),
        ],
      ),
    ),
  );
}

List<String> _lignesSuiviCommande(Map<String, dynamic>? suivi) {
  if (suivi == null) return const [];
  final lignes = <String>[];
  final noms = (suivi['suivi'] as List? ?? const [])
      .map((e) => (e as Map)['nom']?.toString() ?? '')
      .where((nom) => nom.isNotEmpty)
      .toList();
  if (noms.isNotEmpty) {
    lignes.add('Suivi par : ${noms.join(', ')}');
  } else if ((suivi['cree_par_nom'] ?? '').toString().isNotEmpty) {
    lignes.add('Créée par : ${suivi['cree_par_nom']}');
  }
  final livreur = (suivi['livreur_nom'] ?? '').toString();
  if (livreur.isNotEmpty && suivi['acceptee_le'] != null) {
    final role = switch (suivi['livreur_role']) {
      'LIVREUR' => 'Livreur',
      'VENDEUR' => 'Vendeur',
      'GESTIONNAIRE' => 'Gestionnaire',
      'PROPRIETAIRE' => 'Propriétaire',
      _ => 'Livreur',
    };
    lignes.add(
      '$role : $livreur — accepté le ${dateHeureCommandeVente(suivi['acceptee_le'])}',
    );
  }
  return lignes;
}

Future<Map<String, Map<String, dynamic>>> _chargerSuivis() async {
  final suivis = await Supa.getSuiviCommandesVente();
  return {for (final s in suivis) s['commande_id'].toString(): s};
}

Map<String, String> _employesDuSuivi(Map<String, dynamic>? suivi) {
  if (suivi == null) return {};
  final employes = <String, String>{};
  for (final element in suivi['suivi'] as List? ?? const []) {
    final employe = element as Map;
    final id = employe['id']?.toString();
    if (id == null || id.isEmpty) continue;
    final nom = employe['nom']?.toString().trim();
    employes[id] = nom == null || nom.isEmpty ? 'Employé inconnu ($id)' : nom;
  }
  final livreurId = suivi['livreur_id']?.toString();
  if (livreurId != null && livreurId.isNotEmpty) {
    final nom = suivi['livreur_nom']?.toString().trim();
    employes[livreurId] = nom == null || nom.isEmpty
        ? 'Employé inconnu ($livreurId)'
        : nom;
  }
  return employes;
}

class _CommandesVentePageState extends State<CommandesVentePage>
    with WidgetsBindingObserver {
  List<Map<String, dynamic>> _commandes = [];
  Map<String, Map<String, dynamic>> _suivis = {};
  Map<String, Map<String, dynamic>> _commissionsCommandes = {};
  final Set<String> _paiementsCommissionEnCours = {};
  bool _chargement = true;
  String? _erreur;
  String _filtre = 'TOUS';
  String _filtreRapide = 'TOUTES';
  String _filtreCommission = 'TOUTES';
  String? _createur;
  String? _employeFiltre;
  String? _groupeFiltre;
  DateTimeRange? _periode;
  int? _nombreBrouillons;
  bool _erreurNombreBrouillons = false;
  int _requeteBrouillons = 0;
  Timer? _timerBrouillons;
  Timer? _timerRetraits;
  Timer? _timerSurbrillanceRetour;
  String? _commandeEnSurbrillance;
  int? _nombreRetraits;
  bool _erreurNombreRetraits = false;
  int _requeteRetraits = 0;
  final _rechercheCommande = TextEditingController();
  final _positionCommandes = PositionListe();
  Set<String> _commandesAvecDocument = {};
  final Set<String> _archivagesEnCours = {};

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';
  bool get _gestionnaire => widget.role == 'GESTIONNAIRE';
  bool get _voitAffiliation => _proprietaire || _gestionnaire;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_charger());
    unawaited(_chargerNombreRetraits());
    _timerRetraits = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_chargerNombreRetraits()),
    );
    if (_brouillonsActifs) {
      _timerBrouillons = Timer.periodic(
        const Duration(minutes: 1),
        (_) => unawaited(_chargerNombreBrouillons()),
      );
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timerBrouillons?.cancel();
    _timerRetraits?.cancel();
    _timerSurbrillanceRetour?.cancel();
    _rechercheCommande.dispose();
    _positionCommandes.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_chargerNombreRetraits());
      unawaited(_charger());
    }
  }

  Future<void> _chargerNombreRetraits() async {
    final requete = ++_requeteRetraits;
    try {
      final retraits = await Supa.getRetraitsLivraison();
      if (!mounted || requete != _requeteRetraits) return;
      setState(() {
        _nombreRetraits = retraits.where((r) => r['type'] != 'RETOUR').length;
        _erreurNombreRetraits = false;
      });
    } catch (error) {
      debugPrint('Nombre de retraits indisponible : $error');
      if (!mounted || requete != _requeteRetraits) return;
      setState(() {
        _nombreRetraits = null;
        _erreurNombreRetraits = true;
      });
    }
  }

  Future<void> _ouvrirRetraits() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => const RetraitsLivraisonPage()),
    );
    if (mounted) await _chargerNombreRetraits();
  }

  Future<void> _chargerNombreBrouillons() async {
    final requete = ++_requeteBrouillons;
    try {
      final nombre = await Supa.compterBrouillonsVente();
      if (!mounted || requete != _requeteBrouillons) return;
      setState(() {
        _nombreBrouillons = nombre;
        _erreurNombreBrouillons = false;
      });
    } catch (error) {
      debugPrint('Nombre de brouillons indisponible : $error');
      if (!mounted || requete != _requeteBrouillons) return;
      setState(() {
        _nombreBrouillons = null;
        _erreurNombreBrouillons = true;
      });
    }
  }

  Future<void> _charger() async {
    if (_brouillonsActifs) unawaited(_chargerNombreBrouillons());
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final commandes = await Supa.getCommandesVente();
      final documents = await Supa.commandesAvecDocument();
      final suivis = await _chargerSuivis();
      Map<String, Map<String, dynamic>> commissions = {};
      if (_voitAffiliation) {
        try {
          commissions = await Supa.getCommissionsCommandesVente();
        } catch (error) {
          debugPrint('Commissions de vente indisponibles : $error');
        }
      }
      if (!mounted) return;
      setState(() {
        _commandes = commandes;
        _commandesAvecDocument = documents;
        _suivis = suivis;
        _commissionsCommandes = commissions;
        if (_createur != null &&
            !commandes.any(
              (commande) => commande['cree_par']?.toString() == _createur,
            )) {
          _createur = null;
        }
        if (_employeFiltre != null &&
            !commandes.any(
              (commande) => _employesDuSuivi(
                suivis[commande['id'].toString()],
              ).containsKey(_employeFiltre),
            )) {
          _employeFiltre = null;
        }
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  Future<void> _ouvrirCommande(Map<String, dynamic> commande) async {
    final position = _positionCommandes.capturer(commande['id'].toString());
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            DetailCommandeVentePage(commande: commande, role: widget.role),
      ),
    );
    if (!mounted) return;
    await _charger();
    if (mounted && _erreur == null)
      await _positionCommandes.restaurer(position);
    if (mounted) _surbrillerCommandeAuRetour(commande['id'].toString());
  }

  void _surbrillerCommandeAuRetour(String id) {
    _timerSurbrillanceRetour?.cancel();
    setState(() => _commandeEnSurbrillance = id);
    _timerSurbrillanceRetour = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() => _commandeEnSurbrillance = null);
    });
  }

  Future<void> _nouvelleCommande() async {
    final creee = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NouvelleCommandeVentePage(role: widget.role),
      ),
    );
    if (!mounted) return;
    if (creee == true) {
      await _charger();
    } else if (_brouillonsActifs) {
      await _chargerNombreBrouillons();
    }
  }

  Future<void> _ouvrirArchives() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => CommandesVentePage(role: widget.role, archives: true),
      ),
    );
    if (mounted) await _charger();
  }

  Future<void> _ouvrirBrouillons() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => BrouillonsVentePage(role: widget.role)),
    );
    if (mounted) await _charger();
  }

  Future<void> _choisirPeriode() async {
    final periode = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1970),
      lastDate: DateTime(2100),
      initialDateRange: _periode,
    );
    if (periode != null && mounted) setState(() => _periode = periode);
  }

  Future<void> _scannerCommande() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    setState(() {
      _rechercheCommande.text = code.trim();
      _createur = null;
      _employeFiltre = null;
      _groupeFiltre = null;
      _periode = null;
      _filtre = 'TOUS';
      _filtreRapide = 'TOUTES';
      _filtreCommission = 'TOUTES';
    });
  }

  Future<void> _archiverCommande(Map<String, dynamic> commande) async {
    final id = commande['id'].toString();
    if (widget.archives || _archivagesEnCours.contains(id)) return;
    setState(() => _archivagesEnCours.add(id));
    try {
      await Supa.archiverCommandeVente(id);
      if (!mounted) return;
      await _charger();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Commande archivée.')));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’archiver la commande : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _archivagesEnCours.remove(id));
    }
  }

  Future<void> _restaurerCommande(Map<String, dynamic> commande) async {
    final id = commande['id'].toString();
    if (!widget.archives || _archivagesEnCours.contains(id)) return;
    setState(() => _archivagesEnCours.add(id));
    try {
      await Supa.restaurerCommandeVente(id);
      if (!mounted) return;
      await _charger();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Commande restaurée.')));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de restaurer la commande : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _archivagesEnCours.remove(id));
    }
  }

  Future<void> _supprimerCommandeArchivee(Map<String, dynamic> commande) async {
    final id = commande['id'].toString();
    if (!widget.archives ||
        !const {'PROPRIETAIRE', 'VENDEUR'}.contains(widget.role) ||
        _archivagesEnCours.contains(id)) {
      return;
    }
    if (widget.role == 'VENDEUR' &&
        !const {'A_VALIDER', 'ANNULEE'}.contains(commande['statut'])) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Suppression interdite : seuls les statuts À valider et Annulée '
            'peuvent être supprimés par un vendeur.',
          ),
        ),
      );
      return;
    }
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer définitivement ?'),
        content: Text(
          'La commande ${commande['reference']} sera supprimée définitivement. '
          'Cette action ne peut pas être annulée.',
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
    if (confirme != true || !mounted) return;
    setState(() => _archivagesEnCours.add(id));
    try {
      await Supa.supprimerCommandeVente(id);
      if (!mounted) return;
      await _charger();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Commande supprimée définitivement.')),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer la commande : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _archivagesEnCours.remove(id));
    }
  }

  Future<void> _imprimerRecuDepuisListe(Map<String, dynamic> commande) async {
    try {
      await imprimerFactureVente(
        commande['id'].toString(),
        afficherTelephone: widget.role == 'PROPRIETAIRE',
        avertir: (message) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(message)));
          }
        },
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’imprimer le reçu : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  String _statutAffiche(Map<String, dynamic> commande) =>
      statutAfficheCommandeVente(
        commande['statut'].toString(),
        _suivis[commande['id'].toString()]?['livraison_statut']?.toString(),
      );

  String _createurCommande(Map<String, dynamic> commande) {
    final suivi = _suivis[commande['id'].toString()];
    final nom = suivi?['cree_par_nom']?.toString();
    if (nom != null && nom.isNotEmpty) return nom;
    final id = commande['cree_par']?.toString();
    return id == null || id.isEmpty ? '—' : 'Créateur inconnu ($id)';
  }

  Future<void> _payerCommissionHistorique(
    Map<String, dynamic> affiliation,
  ) async {
    if (!_proprietaire) return;
    final affiliationId = affiliation['affiliation_id']?.toString();
    final restant = (affiliation['commission_restante'] as num?)?.toInt() ?? 0;
    if (affiliationId == null ||
        restant <= 0 ||
        _paiementsCommissionEnCours.contains(affiliationId)) {
      return;
    }
    final montantController = TextEditingController(text: '$restant');
    String? erreurMontant;
    final resultat = await showDialog<({String mode, int montant})>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          void confirmer(String mode) {
            final montant = int.tryParse(montantController.text.trim());
            if (montant == null || montant <= 0 || montant > restant) {
              setDialogState(
                () => erreurMontant =
                    'Saisissez un montant entre 1 et $restant FCFA.',
              );
              return;
            }
            Navigator.pop(context, (mode: mode, montant: montant));
          }

          return AlertDialog(
            title: const Text('Régler la commission'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Reste à payer : $restant FCFA.'),
                const SizedBox(height: 12),
                TextField(
                  controller: montantController,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Montant à verser (FCFA)',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (erreurMontant != null) ...[
                  const SizedBox(height: 6),
                  Text(
                    erreurMontant!,
                    style: const TextStyle(color: Colors.red),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('ANNULER'),
              ),
              TextButton(
                onPressed: () => confirmer('ESPECE'),
                child: const Text('ESPÈCES'),
              ),
              FilledButton(
                onPressed: () => confirmer('MOMO'),
                child: const Text('MOMO'),
              ),
            ],
          );
        },
      ),
    );
    montantController.dispose();
    if (resultat == null || !mounted) return;
    setState(() => _paiementsCommissionEnCours.add(affiliationId));
    try {
      await Supa.payerCommissionAffiliation(
        affiliationId: affiliationId,
        modeRetrait: resultat.mode,
        montant: resultat.montant,
      );
      await _charger();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Versement enregistré en trésorerie.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Paiement impossible : ${texteErreur(error)}'),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _paiementsCommissionEnCours.remove(affiliationId));
      }
    }
  }

  Widget _commissionCommande(Map<String, dynamic> commande) {
    final affiliation = _commissionsCommandes[commande['id']?.toString()];
    if (affiliation == null) return const Text('—');
    final telephone = _proprietaire
        ? affiliation['telephone']?.toString() ?? ''
        : '';
    final code = affiliation['code']?.toString() ?? '';
    final jetonAcces = _proprietaire
        ? affiliation['jeton_acces']?.toString()
        : null;
    final jetonPublic = _proprietaire
        ? affiliation['jeton_public']?.toString()
        : null;
    final active = affiliation['commission_active'] == true;
    final commission = (affiliation['commission'] as num?)?.toInt() ?? 0;
    final payee = (affiliation['commission_payee'] as num?)?.toInt() ?? 0;
    final restante = (affiliation['commission_restante'] as num?)?.toInt() ?? 0;
    final statutCommande = affiliation['commande_statut']?.toString();
    final affiliationId = affiliation['affiliation_id']?.toString();
    final paiementEnCours =
        affiliationId != null &&
        _paiementsCommissionEnCours.contains(affiliationId);
    final lienDashboard = jetonAcces == null
        ? null
        : lienCommissionAffiliation(jetonAcces).toString();
    final statutCommission = switch (statutCommande) {
      'ANNULEE' || 'RETOURNEE' => 'Commande annulée : commission retirée',
      _ when !active => 'En attente de livraison et de paiement',
      _ when restante > 0 && payee > 0 =>
        'Payée partiellement : $payee FCFA · reste $restante FCFA',
      _ when restante > 0 => 'Non payée : $restante FCFA à régler',
      _ => 'Payée intégralement : $payee FCFA',
    };
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 190, maxWidth: 280),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Affilié · code $code',
            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
          ),
          if (_proprietaire && telephone.isNotEmpty)
            TextButton.icon(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: lienWhatsApp(telephone) == null
                  ? null
                  : () => ecrireSurWhatsApp(
                      context,
                      telephone,
                      message:
                          'Bonjour, au sujet de votre affiliation DIVINA LLC ($code).',
                    ),
              icon: const Icon(Icons.chat, color: Color(0xFF25D366), size: 16),
              label: Text(
                telephone,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          Text('Commission : $commission FCFA'),
          Text(
            statutCommission,
            style: const TextStyle(fontSize: 11, color: Color(0xFF66606A)),
          ),
          if (_proprietaire && active && restante > 0)
            OutlinedButton.icon(
              onPressed: paiementEnCours
                  ? null
                  : () => _payerCommissionHistorique(affiliation),
              icon: paiementEnCours
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.payments_outlined, size: 16),
              label: const Text('Payer tout ou partie'),
            ),
          if (lienDashboard != null)
            TextButton.icon(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: lienDashboard)),
              icon: const Icon(Icons.dashboard_outlined, size: 16),
              label: const Text('Copier l’accès affilié'),
            ),
          if (jetonPublic != null)
            TextButton.icon(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                visualDensity: VisualDensity.compact,
              ),
              onPressed: () => Clipboard.setData(
                ClipboardData(text: lienRecuPublic(jetonPublic).toString()),
              ),
              icon: const Icon(Icons.campaign_outlined, size: 16),
              label: const Text('Copier la publicité'),
            ),
        ],
      ),
    );
  }

  Widget _menuCommande(Map<String, dynamic> commande) {
    return PopupMenuButton<String>(
      tooltip: 'Options de la commande',
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 240, maxWidth: 280),
      enabled: !_archivagesEnCours.contains(commande['id'].toString()),
      onSelected: (action) {
        switch (action) {
          case 'archiver':
            unawaited(_archiverCommande(commande));
            break;
          case 'recu':
            unawaited(_imprimerRecuDepuisListe(commande));
            break;
          case 'supprimer':
            unawaited(_supprimerCommandeArchivee(commande));
            break;
        }
      },
      itemBuilder: (_) => [
        if (const {
              'PROPRIETAIRE',
              'GESTIONNAIRE',
              'VENDEUR',
            }.contains(widget.role) &&
            const {
              'EN_ATTENTE',
              'EN_LIVRAISON',
              'LIVREE',
            }.contains(commande['statut']))
          const PopupMenuItem(
            value: 'recu',
            child: Text('Imprimer le reçu PDF'),
          ),
        if (!widget.archives)
          const PopupMenuItem(value: 'archiver', child: Text('Archiver')),
        if (widget.archives &&
            const {'PROPRIETAIRE', 'VENDEUR'}.contains(widget.role))
          const PopupMenuItem(
            value: 'supprimer',
            child: Text('Supprimer définitivement'),
          ),
      ],
    );
  }

  Widget _actionsCommande(Map<String, dynamic> commande) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Voir la commande',
          visualDensity: VisualDensity.compact,
          onPressed: () => _ouvrirCommande(commande),
          icon: const Icon(Icons.visibility_outlined),
        ),
        if (widget.archives)
          IconButton(
            tooltip: 'Restaurer la commande',
            visualDensity: VisualDensity.compact,
            onPressed: _archivagesEnCours.contains(commande['id'].toString())
                ? null
                : () => _restaurerCommande(commande),
            icon: const Icon(Icons.restore),
          ),
        if (const {
          'PROPRIETAIRE',
          'GESTIONNAIRE',
          'VENDEUR',
        }.contains(widget.role))
          _menuCommande(commande),
      ],
    );
  }

  Widget _tableauCommandes(
    List<Map<String, dynamic>> commandes,
    double largeurDisponible,
  ) {
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      color: const Color(0xFFFFFBFD),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: ConstrainedBox(
          constraints: BoxConstraints(minWidth: largeurDisponible),
          child: DataTable(
            showCheckboxColumn: false,
            headingRowHeight: 42,
            dataRowMinHeight: 56,
            dataRowMaxHeight: _voitAffiliation ? 164 : 72,
            horizontalMargin: 14,
            columnSpacing: 20,
            headingTextStyle: const TextStyle(
              color: Color(0xFF645A66),
              fontSize: 12,
              fontWeight: FontWeight.w700,
            ),
            columns: [
              DataColumn(label: Text('RÉFÉRENCE / DATE')),
              DataColumn(
                label: Text('CLIENT'),
                columnWidth: IntrinsicColumnWidth(flex: 1),
              ),
              DataColumn(
                label: Text('CRÉATEUR'),
                columnWidth: IntrinsicColumnWidth(flex: 1),
              ),
              DataColumn(label: Text('STATUT')),
              DataColumn(label: Text('TOTAL')),
              if (_voitAffiliation)
                const DataColumn(label: Text('AFFILIATION / COMMISSION')),
              DataColumn(label: Text('ACTIONS')),
            ],
            rows: [
              for (final commande in commandes)
                DataRow(
                  color: _commandeEnSurbrillance == commande['id'].toString()
                      ? const WidgetStatePropertyAll(Color(0xFFEAF8EE))
                      : null,
                  onSelectChanged: (selected) {
                    if (selected == true) _ouvrirCommande(commande);
                  },
                  cells: [
                    DataCell(
                      KeyedSubtree(
                        key: _positionCommandes.cle(commande['id'].toString()),
                        child: SizedBox(
                          width: 145,
                          child: Row(
                            children: [
                              if (_commandesAvecDocument.contains(
                                commande['id'].toString(),
                              ))
                                const Padding(
                                  padding: EdgeInsets.only(right: 5),
                                  child: Tooltip(
                                    message: 'Document associé disponible',
                                    child: Icon(
                                      Icons.star,
                                      color: Color(0xFFFFB900),
                                      size: 15,
                                    ),
                                  ),
                                ),
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    LigneCopiable(
                                      valeur: commande['reference']?.toString(),
                                      libelle: 'la référence',
                                      enfant: Text(
                                        '${commande['reference']}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      'Créée le ${dateHeureCommandeVente(commande['cree_le'])}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFF777078),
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
                    ),
                    DataCell(
                      SizedBox(
                        width: 150,
                        child: Text(
                          '${commande['client']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    DataCell(
                      SizedBox(
                        width: 130,
                        child: Text(
                          _createurCommande(commande),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    DataCell(
                      StatutCommandeVente(statut: _statutAffiche(commande)),
                    ),
                    DataCell(
                      Text(
                        '${commande['total'].toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ')} FCFA',
                        maxLines: 1,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    if (_voitAffiliation)
                      DataCell(_commissionCommande(commande)),
                    DataCell(_actionsCommande(commande)),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _cartesCommandes(List<Map<String, dynamic>> commandes) {
    return Column(
      children: [
        for (final commande in commandes)
          Card(
            key: _positionCommandes.cle(commande['id'].toString()),
            color: _commandeEnSurbrillance == commande['id'].toString()
                ? const Color(0xFFEAF8EE)
                : const Color(0xFFFFFBFD),
            margin: const EdgeInsets.only(bottom: 8),
            child: InkWell(
              onTap: () => _ouvrirCommande(commande),
              borderRadius: BorderRadius.circular(12),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 9, 6, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        if (_commandesAvecDocument.contains(
                          commande['id'].toString(),
                        )) ...[
                          const Tooltip(
                            message: 'Document associé disponible',
                            child: Icon(
                              Icons.star,
                              color: Color(0xFFFFB900),
                              size: 18,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: LigneCopiable(
                            valeur: commande['reference']?.toString(),
                            libelle: 'la référence',
                            enfant: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '${commande['reference']}',
                                maxLines: 1,
                                style: const TextStyle(
                                  color: Color(0xFF17131A),
                                  fontSize: 15,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      '${commande['client']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${commande['adresse_livraison']}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF777078),
                        fontSize: 11,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Créée le ${dateHeureCommandeVente(commande['cree_le'])}',
                          style: const TextStyle(
                            color: Color(0xFF777078),
                            fontSize: 11,
                          ),
                        ),
                        Text(
                          _createurCommande(commande),
                          style: const TextStyle(
                            color: Color(0xFF777078),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    for (final ligne in _lignesSuiviCommande(
                      _suivis[commande['id'].toString()],
                    ))
                      Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: Text(
                          ligne,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF777078),
                            fontSize: 10,
                          ),
                        ),
                      ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          'Total : ${commande['total'].toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ')} FCFA',
                          style: const TextStyle(
                            color: Color(0xFFD41979),
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        StatutCommandeVente(statut: _statutAffiche(commande)),
                      ],
                    ),
                    if (_voitAffiliation &&
                        _commissionsCommandes.containsKey(
                          commande['id']?.toString(),
                        )) ...[
                      const SizedBox(height: 7),
                      _commissionCommande(commande),
                    ],
                    const SizedBox(height: 4),
                    Align(
                      alignment: Alignment.centerRight,
                      child: _actionsCommande(commande),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final createurs = <String, String>{};
    final employes = <String, String>{};
    for (final commande in _commandes) {
      employes.addAll(_employesDuSuivi(_suivis[commande['id'].toString()]));
      final id = commande['cree_par']?.toString();
      if (id == null || id.isEmpty) continue;
      final nom = _suivis[commande['id'].toString()]?['cree_par_nom']
          ?.toString();
      if (nom != null && nom.isNotEmpty) {
        createurs[id] = nom;
      } else {
        createurs.putIfAbsent(id, () => 'Créateur inconnu ($id)');
      }
    }
    final createursTries = createurs.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final employesTries = employes.entries.toList()
      ..sort((a, b) => a.value.compareTo(b.value));
    final maintenant = DateTime.now();
    final commandesFiltrees = _commandes.where((commande) {
      final recherche = _rechercheCommande.text.trim().toLowerCase();
      if (recherche.isNotEmpty &&
          !commande['reference'].toString().toLowerCase().contains(recherche) &&
          !commande['client'].toString().toLowerCase().contains(recherche)) {
        return false;
      }
      if (widget.archives) {
        if (!commandeArchivee(commande, maintenant)) return false;
      } else if (widget.livraisonsSeulement) {
        if (!commandeEnAttenteDeLivraison(
          commande,
          statutLivraison:
              _suivis[commande['id'].toString()]?['livraison_statut']
                  ?.toString(),
        )) {
          return false;
        }
      } else if (commandeArchivee(commande, maintenant)) {
        return false;
      }
      final statut = _statutAffiche(commande);
      if (_filtre != 'TOUS' && statut != _filtre) return false;
      if (_filtreRapide == 'EN_ATTENTE' &&
          statut != 'EN_ATTENTE' &&
          statut != 'A_VALIDER') {
        return false;
      }
      if (_filtreRapide == 'EXPEDIEES' &&
          !const {
            'EN_LIVRAISON',
            'NON_LIVREE',
            'RETOUR_A_CONFIRMER',
            'EXPIREE',
            'EN_PAIEMENT',
            'LIVREE',
            'RETOURNEE',
          }.contains(statut)) {
        return false;
      }
      if (_filtreRapide == 'ANNULEES' &&
          statut != 'ANNULEE' &&
          statut != 'REJETEE') {
        return false;
      }
      if (_filtreCommission != 'TOUTES') {
        final commission = _commissionsCommandes[commande['id']?.toString()];
        if (commission == null) return false;
        final active = commission['commission_active'] == true;
        final payee = (commission['commission_payee'] as num?)?.toInt() ?? 0;
        final restante =
            (commission['commission_restante'] as num?)?.toInt() ?? 0;
        final correspond = switch (_filtreCommission) {
          'NON_PAYEE' => active && restante > 0 && payee == 0,
          'PARTIELLE' => active && restante > 0 && payee > 0,
          'PAYEE' => active && restante == 0 && payee > 0,
          _ => true,
        };
        if (!correspond) return false;
      }
      if (_createur != null && commande['cree_par']?.toString() != _createur) {
        return false;
      }
      if (_employeFiltre != null &&
          !_employesDuSuivi(
            _suivis[commande['id'].toString()],
          ).containsKey(_employeFiltre)) {
        return false;
      }
      if (!correspondGroupe(_groupeFiltre, commande['groupe_id'])) return false;
      if (_periode != null) {
        final date = DateTime.tryParse(commande['cree_le']?.toString() ?? '');
        if (date == null) return false;
        final debut = debutDateCameroun(_periode!.start);
        final fin = debutDateCameroun(
          _periode!.end,
        ).add(const Duration(days: 1));
        if (date.isBefore(debut) || !date.isBefore(fin)) return false;
      }
      return true;
    }).toList();
    _positionCommandes.ids = [
      for (final commande in commandesFiltrees) commande['id'].toString(),
    ];
    final titrePage = widget.archives
        ? 'ARCHIVES DES COMMANDES'
        : widget.livraisonsSeulement
        ? 'LIVRAISONS À EFFECTUER'
        : 'COMMANDES DE VENTE';
    final creationAutorisee =
        !widget.archives &&
        !widget.livraisonsSeulement &&
        const {'PROPRIETAIRE', 'VENDEUR', 'GESTIONNAIRE'}.contains(widget.role);
    final placerCommande = MediaQuery.sizeOf(context).width >= 900
        ? FilledButton.icon(
            style: FilledButton.styleFrom(
              backgroundColor: bleuNuit,
              foregroundColor: Colors.white,
              shape: const StadiumBorder(),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            onPressed: _nouvelleCommande,
            icon: const Icon(Icons.add_shopping_cart, size: 18),
            label: const Text(
              'Placer une commande',
              style: TextStyle(fontSize: 12),
            ),
          )
        : IconButton(
            tooltip: 'Placer une commande',
            icon: const Icon(Icons.add_shopping_cart),
            onPressed: _nouvelleCommande,
          );
    final retraits = IconButton(
      tooltip: _erreurNombreRetraits
          ? 'Retraits : nombre indisponible'
          : 'Retraits à confirmer',
      icon: Badge(
        isLabelVisible: _erreurNombreRetraits || (_nombreRetraits ?? 0) > 0,
        label: Text(_erreurNombreRetraits ? '!' : '$_nombreRetraits'),
        child: const Icon(Icons.inventory_2_outlined),
      ),
      onPressed: _ouvrirRetraits,
    );
    final filtres = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.integre)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    titrePage,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (creationAutorisee) placerCommande,
                if (!widget.archives && !widget.livraisonsSeulement) retraits,
                if (!widget.archives && !widget.livraisonsSeulement)
                  IconButton(
                    tooltip: 'Archives',
                    onPressed: _ouvrirArchives,
                    icon: const Icon(Icons.archive_outlined),
                  ),
              ],
            ),
          ),
        TextField(
          controller: _rechercheCommande,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'Rechercher une référence ou un client',
            border: const OutlineInputBorder(),
            prefixIcon: const Icon(Icons.search),
            suffixIcon: scannerCodeBarresDisponible
                ? IconButton(
                    tooltip: 'Scanner un reçu',
                    onPressed: _scannerCommande,
                    icon: const Icon(Icons.qr_code_scanner),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final filtre in const {
              'TOUTES': 'Toutes',
              'EN_ATTENTE': 'En attente',
              'EXPEDIEES': 'Expédiées',
              'ANNULEES': 'Annulées',
            }.entries)
              ChoiceChip(
                label: Text(filtre.value),
                selected: _filtreRapide == filtre.key,
                onSelected: (_) => setState(() {
                  _filtreRapide = filtre.key;
                  _filtre = 'TOUS';
                }),
                visualDensity: VisualDensity.compact,
              ),
          ],
        ),
        const SizedBox(height: 4),
        ExpansionTile(
          leading: const Icon(Icons.tune),
          title: const Text('Filtres'),
          childrenPadding: const EdgeInsets.only(bottom: 8),
          children: [
            DropdownButtonFormField<String>(
              key: ValueKey(_createur),
              initialValue: _createur,
              decoration: const InputDecoration(
                labelText: 'Créé par',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final createur in createursTries)
                  DropdownMenuItem(
                    value: createur.key,
                    child: Text(createur.value),
                  ),
              ],
              onChanged: (value) => setState(() => _createur = value),
            ),
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              key: ValueKey('employe-$_employeFiltre'),
              initialValue: _employeFiltre,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Employé affecté',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final employe in employesTries)
                  DropdownMenuItem(
                    value: employe.key,
                    child: Text(employe.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (value) => setState(() => _employeFiltre = value),
            ),
            FiltreGroupe(
              visible: _proprietaire,
              valeur: _groupeFiltre,
              onChanged: (v) => setState(() => _groupeFiltre = v),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _choisirPeriode,
                  icon: const Icon(Icons.date_range),
                  label: Text(
                    _periode == null
                        ? 'Date de création'
                        : '${_dateCivileCommande(_periode!.start)} – ${_dateCivileCommande(_periode!.end)}',
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() {
                    _createur = null;
                    _employeFiltre = null;
                    _groupeFiltre = null;
                    _periode = null;
                    _filtre = 'TOUS';
                    _filtreRapide = 'TOUTES';
                    _filtreCommission = 'TOUTES';
                    _rechercheCommande.clear();
                  }),
                  child: const Text('RÉINITIALISER LES FILTRES'),
                ),
              ],
            ),
            DropdownButtonFormField<String>(
              key: ValueKey('statut-$_filtre'),
              initialValue: _filtre,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Statut',
                border: OutlineInputBorder(),
              ),
              items: [
                for (final filtre
                    in widget.livraisonsSeulement
                        ? const ['TOUS', 'EN_ATTENTE', 'EN_LIVRAISON']
                        : const [
                            'TOUS',
                            'A_VALIDER',
                            'VALIDEE',
                            'EN_PREPARATION',
                            'EN_ATTENTE',
                            'EN_LIVRAISON',
                            'NON_LIVREE',
                            'EN_PAIEMENT',
                            'LIVREE',
                            'RETOUR_DEMANDE',
                            'IMPRESSION_CODE_BARRE',
                            'RETOURNEE',
                            'ANNULEE',
                            'REJETEE',
                          ])
                  DropdownMenuItem(
                    value: filtre,
                    child: Text(
                      _libelleStatut(filtre),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (value) {
                if (value != null)
                  setState(() {
                    _filtre = value;
                    _filtreRapide = 'TOUTES';
                  });
              },
            ),
            if (_voitAffiliation) ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                key: ValueKey('commission-$_filtreCommission'),
                initialValue: _filtreCommission,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Paiement des commissions',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'TOUTES', child: Text('Toutes')),
                  DropdownMenuItem(
                    value: 'NON_PAYEE',
                    child: Text('Commissions non payées'),
                  ),
                  DropdownMenuItem(
                    value: 'PARTIELLE',
                    child: Text('Commissions payées partiellement'),
                  ),
                  DropdownMenuItem(
                    value: 'PAYEE',
                    child: Text('Commissions payées'),
                  ),
                ],
                onChanged: (value) =>
                    setState(() => _filtreCommission = value ?? 'TOUTES'),
              ),
            ],
          ],
        ),
      ],
    );
    return Scaffold(
      backgroundColor: const Color(0xFFF5E7F5),
      appBar: widget.integre
          ? null
          : AppBar(
              title: Text(titrePage),
              actions: [
                if (creationAutorisee) placerCommande,
                if (!widget.archives && !widget.livraisonsSeulement) retraits,
                if (!widget.archives && !widget.livraisonsSeulement)
                  IconButton(
                    tooltip: 'Archives',
                    icon: const Icon(Icons.archive_outlined),
                    onPressed: _ouvrirArchives,
                  ),
                if (_brouillonsActifs)
                  IconButton(
                    tooltip: _erreurNombreBrouillons
                        ? 'Catalogues : nombre indisponible'
                        : 'Catalogues',
                    icon: Badge(
                      backgroundColor: Colors.red,
                      isLabelVisible:
                          _erreurNombreBrouillons ||
                          (_nombreBrouillons ?? 0) > 0,
                      label: Text(
                        _erreurNombreBrouillons ? '!' : '$_nombreBrouillons',
                      ),
                      child: const Icon(Icons.drafts_outlined),
                    ),
                    onPressed: _ouvrirBrouillons,
                  ),
              ],
            ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Impossible de charger les commandes : $_erreur'),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _charger,
                    child: const Text('RÉESSAYER'),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _charger,
              child: Column(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * 0.45,
                    ),
                    child: Material(
                      color: Colors.white,
                      child: SingleChildScrollView(
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                          child: filtres,
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: NotificationListener<UserScrollNotification>(
                      onNotification: _positionCommandes.notifierDefilement,
                      child: Scrollbar(
                        controller: _positionCommandes.controller,
                        thumbVisibility: true,
                        child: ListView(
                          controller: _positionCommandes.controller,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                          children: [
                            if (commandesFiltrees.isEmpty)
                              const Padding(
                                padding: EdgeInsets.only(top: 16),
                                child: CadreListeVide(
                                  'Aucune commande ne correspond aux filtres.',
                                ),
                              ),
                            if (commandesFiltrees.isNotEmpty)
                              LayoutBuilder(
                                builder: (context, constraints) =>
                                    constraints.maxWidth >= 840
                                    ? _tableauCommandes(
                                        commandesFiltrees,
                                        constraints.maxWidth,
                                      )
                                    : _cartesCommandes(commandesFiltrees),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _NotificationBrouillons extends StatefulWidget {
  const _NotificationBrouillons({required this.role});
  final String role;

  @override
  State<_NotificationBrouillons> createState() =>
      _NotificationBrouillonsState();
}

class _NotificationBrouillonsState extends State<_NotificationBrouillons> {
  int? _nombre;
  bool _erreur = false;
  Timer? _timer;
  int _requete = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
    _timer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(_charger()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _charger() async {
    final requete = ++_requete;
    try {
      final nombre = await Supa.compterBrouillonsVente();
      if (!mounted || requete != _requete) return;
      setState(() {
        _nombre = nombre;
        _erreur = false;
      });
    } catch (error) {
      debugPrint('Nombre de brouillons indisponible : $error');
      if (!mounted || requete != _requete) return;
      setState(() {
        _nombre = null;
        _erreur = true;
      });
    }
  }

  Future<void> _ouvrir() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => BrouillonsVentePage(role: widget.role)),
    );
    if (mounted) await _charger();
  }

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: _erreur ? 'Catalogues : nombre indisponible' : 'Catalogues',
    onPressed: _ouvrir,
    icon: Badge(
      backgroundColor: Colors.red,
      isLabelVisible: _erreur || (_nombre ?? 0) > 0,
      label: Text(_erreur ? '!' : '$_nombre'),
      child: const Icon(Icons.drafts_outlined),
    ),
  );
}

class BrouillonsVentePage extends StatefulWidget {
  const BrouillonsVentePage({super.key, required this.role});

  final String role;

  @override
  State<BrouillonsVentePage> createState() => _BrouillonsVentePageState();
}

class _BrouillonsVentePageState extends State<BrouillonsVentePage> {
  late Future<List<Map<String, dynamic>>> _brouillons;
  bool _partageEnCours = false;
  bool _suppressionEnCours = false;

  @override
  void initState() {
    super.initState();
    _actualiser();
  }

  void _actualiser() {
    _brouillons = Supa.getBrouillonsVente();
  }

  Future<void> _ouvrir(Map<String, dynamic> brouillon) async {
    try {
      final details = await Supa.getBrouillonVente(brouillon['id'].toString());
      if (!mounted) return;
      await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              NouvelleCommandeVentePage(role: widget.role, brouillon: details),
        ),
      );
      if (mounted) setState(_actualiser);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’ouvrir le catalogue : ${_erreurCatalogue(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _supprimer(Map<String, dynamic> brouillon) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer le catalogue ?'),
        content: Text(
          'Le catalogue ${brouillon['reference']} et ses photos seront supprimés. '
          'Les photos du catalogue seront conservées.',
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
    if (confirme != true || !mounted) return;
    setState(() => _suppressionEnCours = true);
    try {
      await Supa.supprimerBrouillonVente(
        id: brouillon['id'] as String,
        version: brouillon['version'] as int,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Catalogue supprimé.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Suppression non confirmée : ${_erreurCatalogue(error)}. Actualisez et réessayez.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _suppressionEnCours = false;
          _actualiser();
        });
      }
    }
  }

  Future<void> _partager(Map<String, dynamic> brouillon) async {
    final boite = context.findRenderObject() as RenderBox?;
    final origine = boite == null
        ? null
        : boite.localToGlobal(Offset.zero) & boite.size;
    setState(() => _partageEnCours = true);
    try {
      final actuel = await Supa.getBrouillonVente(brouillon['id'].toString());
      final donnees = actuel['donnees'];
      if (donnees is! Map || donnees['lignes'] is! List) {
        throw const FormatException('Les données du catalogue sont invalides.');
      }
      final fichiers = <XFile>[];
      final noms = <String>[];
      final lignesResume = <String>[];
      final sansPhoto = <ElementImportManquant>[];
      for (final ligne in donnees['lignes'] as List) {
        if (ligne is! Map ||
            ligne['code'] is! String ||
            ligne['quantite'] is! int ||
            (ligne['quantite'] as int) <= 0) {
          throw const FormatException(
            'Les articles du catalogue sont invalides.',
          );
        }
        final code = ligne['code'] as String;
        final produit = Donnees.produits
            .where((p) => p.code == code)
            .firstOrNull;
        lignesResume.add(
          '- ${produit == null ? code : '${produit.nom} ($code)'} × ${ligne['quantite']}',
        );
        try {
          final galerie = await Supa.getPhotosArticle(code);
          if (galerie.isEmpty) {
            throw const FormatException('Aucune photo disponible.');
          }
          final photo =
              galerie.where((photo) => photo.principale).firstOrNull ??
              galerie.first;
          final bytes = await _telechargerPhotoCatalogue(photo.chemin);
          final jpeg = await compute(_marquerPhoto, (bytes, code));
          final relue = await compute(_associerPhotos, ([jpeg], {code}));
          if (!relue.containsKey(code)) {
            throw const FormatException('Code-barres illisible.');
          }
          fichiers.add(XFile.fromData(jpeg, mimeType: 'image/jpeg'));
          noms.add('article_${fichiers.length}.jpg');
        } on Exception catch (error) {
          sansPhoto.add(
            ElementImportManquant(
              id: 'export-$code',
              type: TypeElementManquant.photoNonExportee,
              libelle: '${produit?.nom ?? code} : ${texteErreur(error)}',
              code: code,
            ),
          );
        }
      }
      if (!mounted) return;
      final confirme = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Partager le catalogue'),
          content: Text(
            'Le résumé du catalogue ${actuel['reference']} et ${fichiers.length} photo(s) disponible(s) sont prêts à être partagés.'
            '${sansPhoto.isEmpty ? '' : '\n${sansPhoto.length} article(s) sans photo exportable seront signalés en rouge.'}',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('PARTAGER'),
            ),
          ],
        ),
      );
      if (confirme != true || !mounted) return;
      final elements = lireElementsImportManquants(
        donnees['elements_import_manquants'],
      );
      final anciensEchecs = elements.any(
        (element) => element.type == TypeElementManquant.photoNonExportee,
      );
      if (anciensEchecs || sansPhoto.isNotEmpty) {
        elements
          ..removeWhere(
            (element) => element.type == TypeElementManquant.photoNonExportee,
          )
          ..addAll(sansPhoto);
        final donneesEnregistrees = Map<String, dynamic>.from(donnees);
        donneesEnregistrees['elements_import_manquants'] = elements
            .map((element) => element.toJson())
            .toList();
        donneesEnregistrees['autoriser_elements_manquants'] = false;
        await Supa.sauverBrouillonVente(
          id: actuel['id'] as String,
          version: actuel['version'] as int,
          donnees: donneesEnregistrees,
        );
        if (!mounted) return;
      }
      await SharePlus.instance.share(
        ShareParams(
          title: 'Catalogue de commande ${actuel['reference']}',
          text:
              'Catalogue de commande ${actuel['reference']}\n'
              '${lignesResume.isEmpty ? 'Aucun article renseigné.' : lignesResume.join('\n')}',
          files: fichiers.isEmpty ? null : fichiers,
          fileNameOverrides: fichiers.isEmpty ? null : noms,
          sharePositionOrigin: origine,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de partager le catalogue : ${_erreurCatalogue(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _partageEnCours = false;
          _actualiser();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('CATALOGUES DE VENTE'),
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            onPressed: () => setState(_actualiser),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _brouillons,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Text(
                'Impossible de charger les catalogues : ${_erreurCatalogue(snapshot.error!)}',
              ),
            );
          }
          final brouillons = snapshot.requireData;
          if (brouillons.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topCenter,
                child: CadreListeVide('Aucun catalogue de vente.'),
              ),
            );
          }
          return ListView.builder(
            itemCount: brouillons.length,
            itemBuilder: (context, index) {
              final brouillon = brouillons[index];
              final suppression = brouillon['suppression_en_cours'] == true;
              final peutSupprimer = {
                'PROPRIETAIRE',
                'GESTIONNAIRE',
                'VENDEUR',
              }.contains(widget.role);
              return Card(
                child: ListTile(
                  title: Text(
                    '${brouillon['reference']} · ${brouillon['client'] ?? ''}',
                  ),
                  subtitle: Text(
                    suppression
                        ? 'Suppression incomplète : réessayez.'
                        : 'Modifié le ${dateHeureCommandeVente(brouillon['modifie_le'])}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Partager le catalogue',
                        onPressed:
                            _partageEnCours ||
                                _suppressionEnCours ||
                                suppression
                            ? null
                            : () => _partager(brouillon),
                        icon: const Icon(Icons.share_outlined),
                      ),
                      if (peutSupprimer)
                        IconButton(
                          tooltip: 'Supprimer le catalogue',
                          onPressed: _suppressionEnCours || _partageEnCours
                              ? null
                              : () => _supprimer(brouillon),
                          icon: const Icon(Icons.delete_outline),
                        ),
                    ],
                  ),
                  onTap: _suppressionEnCours || suppression
                      ? null
                      : () => _ouvrir(brouillon),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _PhotosClientAssocieesDialog extends StatefulWidget {
  const _PhotosClientAssocieesDialog({required this.photos});

  final List<({String chemin, bool publicite})> photos;

  @override
  State<_PhotosClientAssocieesDialog> createState() =>
      _PhotosClientAssocieesDialogState();
}

class _PhotosClientAssocieesDialogState
    extends State<_PhotosClientAssocieesDialog> {
  late final List<Future<Uint8List>> _photos;

  @override
  void initState() {
    super.initState();
    _photos = [
      for (final photo in widget.photos)
        photo.publicite
            ? Supa.telechargerPhotoImportPublicite(photo.chemin)
            : Supa.telechargerPhotoBrouillon(photo.chemin),
    ];
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Photo confirmée par le client'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final photo in _photos)
              FutureBuilder<Uint8List>(
                future: photo,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const CircularProgressIndicator();
                  }
                  if (snapshot.hasError) {
                    return Text(
                      'Impossible de charger la photo : ${snapshot.error}',
                    );
                  }
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Image.memory(
                      snapshot.requireData,
                      fit: BoxFit.contain,
                      errorBuilder: (context, error, stackTrace) =>
                          const Text('Impossible de lire la photo.'),
                    ),
                  );
                },
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('FERMER'),
      ),
    ],
  );
}

class _PhotoCommandeDialog extends StatefulWidget {
  const _PhotoCommandeDialog({required this.chemin, required this.titre});

  final String chemin;
  final String titre;

  @override
  State<_PhotoCommandeDialog> createState() => _PhotoCommandeDialogState();
}

class _PhotoCommandeDialogState extends State<_PhotoCommandeDialog> {
  late final Future<Uint8List> _photo;

  @override
  void initState() {
    super.initState();
    _photo = Supa.telechargerPhotoBrouillon(widget.chemin);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.titre),
      content: SizedBox(
        width: 420,
        child: FutureBuilder<Uint8List>(
          future: _photo,
          builder: (context, snapshot) {
            if (snapshot.connectionState != ConnectionState.done) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Text('Impossible de charger la photo : ${snapshot.error}');
            }
            return SingleChildScrollView(
              child: Image.memory(
                snapshot.requireData,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) =>
                    const Text('Impossible de lire la photo.'),
              ),
            );
          },
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('FERMER'),
        ),
      ],
    );
  }
}

class _CodeBarresCommande extends StatelessWidget {
  const _CodeBarresCommande({required this.reference});

  final String reference;

  @override
  Widget build(BuildContext context) {
    try {
      code_barres.Barcode.code128().verify(reference);
    } on code_barres.BarcodeException {
      return const Text('Code-barres de commande indisponible.');
    }
    return Semantics(
      label: 'Code-barres de commande $reference',
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.all(8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 220,
              height: 45,
              child: CustomPaint(painter: _DessinerCodeCommande(reference)),
            ),
            LigneCopiable(
              valeur: reference,
              libelle: 'le code-barres',
              enfant: Text(reference),
            ),
          ],
        ),
      ),
    );
  }
}

class _DessinerCodeCommande extends CustomPainter {
  const _DessinerCodeCommande(this.reference);

  final String reference;

  @override
  void paint(Canvas canvas, Size size) {
    final peinture = Paint()..color = Colors.black;
    for (final barre
        in code_barres.Barcode.code128()
            .make(reference, width: size.width, height: size.height)
            .whereType<code_barres.BarcodeBar>()) {
      if (barre.black) {
        canvas.drawRect(
          Rect.fromLTWH(barre.left, 0, barre.width, size.height),
          peinture,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_DessinerCodeCommande oldDelegate) =>
      oldDelegate.reference != reference;
}

class DetailCommandeVentePage extends StatefulWidget {
  const DetailCommandeVentePage({
    super.key,
    required this.commande,
    required this.role,
  });

  final Map<String, dynamic> commande;
  final String role;

  @override
  State<DetailCommandeVentePage> createState() =>
      _DetailCommandeVentePageState();
}

class _DetailCommandeVentePageState extends State<DetailCommandeVentePage> {
  List<Map<String, dynamic>> _lignes = [];
  Map<String, Map<String, dynamic>> _statutsArticles = {};
  List<Map<String, dynamic>> _modifications = [];
  String _rechercheHistorique = '';
  List<Employe> _employes = [];
  List<Map<String, dynamic>> _livreurs = [];
  Map<String, dynamic>? _livraison;
  Map<String, dynamic>? _suivi;
  String? _monId;
  final Map<String, TextEditingController> _prixControllers = {};
  final Map<String, int> _prixValides = {};
  String? _prixEnSaisie;
  Map<String, double> _remisesNouveauxArticles = {};
  final Set<String> _assignees = {};
  bool _chargement = true;
  bool _actionEnCoursReelle = false;
  bool get _actionEnCours => _actionEnCoursReelle || _archivee;
  set _actionEnCours(bool valeur) => _actionEnCoursReelle = valeur;
  bool _recuEnCours = false;
  bool _livraisonDirectePermise = false;
  final _paiementGestionnaireKey = GlobalKey<FormFieldState<String>>();
  String? _paiement;
  int? _fraisModifies;
  int? _totalModifie;
  List<DocumentCommande>? _documents;
  final Map<String, Future<Uint8List>> _contenusDocuments = {};
  String? _erreurDocuments;
  bool _documentEnCours = false;
  bool _contactEnCours = false;
  bool _contactCharge = false;
  bool _contactEnAttente = false;
  bool _telephonePresent = false;
  String? _telephonePropose;
  String? _erreurContact;
  late String _telephoneClient;
  late bool _contactGestionnaireAutorise;

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';
  bool get _administrateur => widget.role == 'ADMINISTRATEUR';
  bool get _responsableContact => _proprietaire;
  bool get _archivee => commandeArchivee(widget.commande, DateTime.now());
  bool get _commandePayee =>
      widget.commande['livree_le'] != null ||
      const {
        'LIVREE',
        'RETOUR_DEMANDE',
        'IMPRESSION_CODE_BARRE',
        'RETOURNEE',
      }.contains(widget.commande['statut']);
  bool get _contactModifiable =>
      !_administrateur &&
      (_responsableContact
          ? (!_archivee || _commandePayee)
          : (!_archivee && !_commandePayee));
  bool get _recuEnvoyable =>
      _contactCharge &&
      (_responsableContact ||
          (widget.role == 'GESTIONNAIRE' &&
              _contactGestionnaireAutorise &&
              !_contactEnAttente)) &&
      lienWhatsApp(_telephoneClient) != null;
  bool get _refonteDetail => const {
    'PROPRIETAIRE',
    'GESTIONNAIRE',
    'VENDEUR',
    'ADMINISTRATEUR',
  }.contains(widget.role);
  bool get _attenteValidation => widget.commande['statut'] == 'A_VALIDER';
  bool get _retourDemande => widget.commande['statut'] == 'RETOUR_DEMANDE';
  bool get _impressionRetour =>
      widget.commande['statut'] == 'IMPRESSION_CODE_BARRE';
  bool get _ouverte =>
      widget.commande['statut'] == 'EN_ATTENTE' ||
      widget.commande['statut'] == 'EN_LIVRAISON';

  Widget _champPrixVenteAvecValidation(Map<String, dynamic> ligne) {
    final id = ligne['id'].toString();
    final controleur = _prixControllers[id]!;
    final saisi = int.tryParse(controleur.text.trim());
    final modifie = saisi != null && saisi != ligne['prix_unitaire'];
    final valide = modifie && _prixValides[id] == saisi;
    final verrouille = modifie && _prixEnSaisie != id;
    final couleur = valide ? vertC : rougeC;
    final bordure = OutlineInputBorder(
      borderSide: BorderSide(color: couleur, width: 2),
    );
    final actif = !_actionEnCours && !_commandePayee;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Focus(
            canRequestFocus: false,
            skipTraversal: true,
            onFocusChange: (focus) {
              if (!focus && _prixEnSaisie == id && mounted) {
                setState(() => _prixEnSaisie = null);
              }
            },
            child: TextFormField(
              key: ValueKey('prix-validation-$id'),
              controller: controleur,
              enabled: actif,
              readOnly: verrouille,
              onChanged: (_) => setState(() => _prixEnSaisie = id),
              onFieldSubmitted: (_) => setState(() => _prixEnSaisie = null),
              onTapOutside: (_) =>
                  FocusManager.instance.primaryFocus?.unfocus(),
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Prix de vente',
                suffixText: 'FCFA',
                helperText: !modifie
                    ? null
                    : valide
                    ? 'Prix validé'
                    : 'Validation obligatoire (✓) ou rejet (✕)',
                filled: verrouille,
                fillColor: modifie ? couleur.withValues(alpha: 0.08) : null,
                enabledBorder: modifie ? bordure : null,
                focusedBorder: modifie ? bordure : null,
                disabledBorder: modifie ? bordure : null,
                isDense: true,
              ),
            ),
          ),
          if (modifie)
            Wrap(
              spacing: 8,
              children: [
                IconButton(
                  tooltip: 'Valider le prix saisi',
                  onPressed: actif && !valide
                      ? () => _deciderPrix(ligne, accepte: true)
                      : null,
                  icon: const Icon(Icons.check_circle),
                  color: vertC,
                ),
                IconButton(
                  tooltip: 'Rejeter le prix saisi',
                  onPressed: actif
                      ? () => _deciderPrix(ligne, accepte: false)
                      : null,
                  icon: const Icon(Icons.cancel),
                  color: rougeC,
                ),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _deciderPrix(
    Map<String, dynamic> ligne, {
    required bool accepte,
  }) async {
    final id = ligne['id'].toString();
    final controleur = _prixControllers[id]!;
    final prix = int.tryParse(controleur.text.trim());
    if (accepte && prix == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _actionEnCours = true;
      _prixEnSaisie = null;
    });
    try {
      // Un article ajouté sur cette page n'existe en base qu'après validation.
      if (ligne['_quantite_initiale'] != null) {
        widget.commande['updated_at'] = await Supa.deciderPrixLigneVente(
          ligneId: id,
          accepte: accepte,
          prix: prix,
        );
      }
      if (!mounted) return;
      setState(() {
        if (accepte) {
          _prixValides[id] = prix!;
          ligne['prix_a_valider'] = prix;
        } else {
          _prixValides.remove(id);
          ligne['prix_a_valider'] = ligne['prix_unitaire'];
          controleur.text = '${ligne['prix_unitaire']}';
        }
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer la décision : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  int? get _montantValidation => _montantArticlesCommande(validerPrix: true);

  int? _montantArticlesCommande({bool validerPrix = false}) {
    var montant = 0;
    for (final ligne in _lignes) {
      final prix = validerPrix
          ? int.tryParse(
              _prixControllers[ligne['id'].toString()]?.text.trim() ?? '',
            )
          : int.tryParse('${ligne['prix_unitaire']}');
      if (prix == null || prix < 0) return null;
      final remise = ligne['article_id'] == null
          ? _remisesNouveauxArticles[ligne['code']] ?? 0
          : 0.0;
      montant +=
          prixApresPromotion(prix, remise) * (ligne['quantite'] as num).toInt();
    }
    return montant;
  }

  int? _prixPromotionNouvelArticle(Map<String, dynamic> ligne) {
    final remise = _remisesNouveauxArticles[ligne['code']] ?? 0;
    final prix = int.tryParse(
      _prixControllers[ligne['id'].toString()]?.text.trim() ?? '',
    );
    if (ligne['article_id'] != null ||
        remise <= 0 ||
        prix == null ||
        prix < 0) {
      return null;
    }
    return prixApresPromotion(prix, remise);
  }

  @override
  void initState() {
    super.initState();
    _telephoneClient = widget.commande['client_telephone']?.toString() ?? '';
    _telephonePresent = _telephoneClient.trim().isNotEmpty;
    _contactGestionnaireAutorise =
        widget.commande['contact_gestionnaire_autorise'] == true;
    final paiement = widget.commande['paiement']?.toString();
    if (const {'ESPECES', 'MOMO', 'ORANGE_MONEY'}.contains(paiement)) {
      _paiement = paiement;
    }
    unawaited(_chargerLignes());
    unawaited(_chargerDocuments());
    if (_responsableContact ||
        _administrateur ||
        widget.role == 'GESTIONNAIRE') {
      unawaited(_chargerDemandeContact());
    }
  }

  @override
  void dispose() {
    for (final controller in _prixControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _chargerDocuments() async {
    setState(() {
      _documents = null;
      _erreurDocuments = null;
      _contenusDocuments.clear();
    });
    try {
      final id = widget.commande['id'].toString();
      final documents = await Supa.documentsCommande(id);
      if (!mounted) return;
      setState(() {
        _documents = documents;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _erreurDocuments = texteErreur(error));
    }
  }

  Future<void> _importerDocument() async {
    if (_documentEnCours || _documents == null || _documents!.isNotEmpty)
      return;
    final type = await showDialog<TypeDocumentCommande>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Type de document'),
        children: [
          for (final type in TypeDocumentCommande.values)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, type),
              child: Text(type.libelle),
            ),
        ],
      ),
    );
    if (type == null || !mounted) return;
    setState(() => _documentEnCours = true);
    try {
      final fichier = await choisirJustificatifPaiement();
      if (fichier == null) return;
      await Supa.ajouterDocumentCommande(
        commandeId: widget.commande['id'].toString(),
        type: type,
        contenu: fichier.contenu,
        typeContenu: fichier.typeContenu,
      );
      if (!mounted) return;
      await _chargerDocuments();
      if (mounted && _erreurDocuments == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Document enregistré.')));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’importer le document : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _documentEnCours = false);
    }
  }

  Future<void> _ouvrirDocument(DocumentCommande document) async {
    try {
      final url = await Supa.urlDocumentCommande(document.chemin);
      if (!await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        throw StateError('Le document ne peut pas être ouvert.');
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’ouvrir le document : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _supprimerDocument(DocumentCommande document) async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer ce document ?'),
        content: Text(document.type.libelle),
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
    setState(() => _documentEnCours = true);
    try {
      await Supa.supprimerDocumentCommande(document.chemin);
      if (!mounted) return;
      setState(() {
        _documents!.remove(document);
        _contenusDocuments.remove(document.chemin);
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Document supprimé.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer le document : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _documentEnCours = false);
    }
  }

  Widget _sectionDocumentsClassique() {
    final peutImporter = const {
      'PROPRIETAIRE',
      'GESTIONNAIRE',
      'VENDEUR',
    }.contains(widget.role);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Documents associés',
              style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
            ),
            if (_erreurDocuments != null) ...[
              Text('Impossible de charger les documents : $_erreurDocuments'),
              TextButton(
                onPressed: _chargerDocuments,
                child: const Text('RÉESSAYER'),
              ),
            ] else if (_documents == null)
              const CircularProgressIndicator()
            else if (_documents!.isEmpty)
              const Text('Aucun document.')
            else
              for (final document in _documents!)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(document.type.libelle),
                    FutureBuilder<Uint8List>(
                      future: _contenusDocuments.putIfAbsent(
                        document.chemin,
                        () => Supa.telechargerDocumentCommande(document.chemin),
                      ),
                      builder: (context, snapshot) {
                        if (snapshot.hasError) {
                          return Text(
                            'Impossible de charger le document : ${texteErreur(snapshot.error!)}',
                          );
                        }
                        final contenu = snapshot.data;
                        if (contenu == null)
                          return const CircularProgressIndicator();
                        final pdf =
                            contenu.length >= 5 &&
                            contenu[0] == 0x25 &&
                            contenu[1] == 0x50 &&
                            contenu[2] == 0x44 &&
                            contenu[3] == 0x46 &&
                            contenu[4] == 0x2d;
                        if (pdf) {
                          return TextButton.icon(
                            onPressed: () => _ouvrirDocument(document),
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('OUVRIR LE DOCUMENT PDF'),
                          );
                        }
                        return InkWell(
                          onTap: () => showDialog<void>(
                            context: context,
                            builder: (context) => Dialog(
                              child: InteractiveViewer(
                                child: Image.memory(contenu),
                              ),
                            ),
                          ),
                          child: Image.memory(
                            contenu,
                            height: 200,
                            fit: BoxFit.contain,
                            errorBuilder: (_, _, _) => const Text(
                              'Impossible d’afficher cette image.',
                            ),
                          ),
                        );
                      },
                    ),
                    if (_proprietaire)
                      TextButton.icon(
                        onPressed: _documentEnCours || _archivee
                            ? null
                            : () => _supprimerDocument(document),
                        icon: const Icon(Icons.delete_outline, color: rougeC),
                        label: const Text('SUPPRIMER LE DOCUMENT'),
                      ),
                  ],
                ),
            if (_documents != null && peutImporter)
              OutlinedButton.icon(
                onPressed:
                    _archivee || _documentEnCours || _documents!.isNotEmpty
                    ? null
                    : _importerDocument,
                icon: const Icon(Icons.upload_file),
                label: const Text('IMPORTER UN DOCUMENT'),
              ),
          ],
        ),
      ),
    );
  }

  Widget _sectionDocuments() {
    if (!_refonteDetail) return _sectionDocumentsClassique();
    final peutImporter = const {
      'PROPRIETAIRE',
      'GESTIONNAIRE',
      'VENDEUR',
    }.contains(widget.role);
    return _carteDetail(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 4,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.folder_outlined, size: 20),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Documents associés',
                      style: TextStyle(
                        fontWeight: FontWeight.w900,
                        fontSize: 17,
                      ),
                    ),
                  ),
                ],
              ),
              if (_documents != null && peutImporter)
                OutlinedButton.icon(
                  onPressed:
                      _archivee || _documentEnCours || _documents!.isNotEmpty
                      ? null
                      : _importerDocument,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Ajouter un document'),
                ),
            ],
          ),
          if (_erreurDocuments != null) ...[
            Text('Impossible de charger les documents : $_erreurDocuments'),
            TextButton(
              onPressed: _chargerDocuments,
              child: const Text('RÉESSAYER'),
            ),
          ] else if (_documents == null)
            const CircularProgressIndicator()
          else if (_documents!.isEmpty)
            const Text('Aucun document associé')
          else
            for (final document in _documents!)
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(document.type.libelle),
                  FutureBuilder<Uint8List>(
                    future: _contenusDocuments.putIfAbsent(
                      document.chemin,
                      () => Supa.telechargerDocumentCommande(document.chemin),
                    ),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return Text(
                          'Impossible de charger le document : ${texteErreur(snapshot.error!)}',
                        );
                      }
                      final contenu = snapshot.data;
                      if (contenu == null)
                        return const CircularProgressIndicator();
                      final pdf =
                          contenu.length >= 5 &&
                          contenu[0] == 0x25 &&
                          contenu[1] == 0x50 &&
                          contenu[2] == 0x44 &&
                          contenu[3] == 0x46 &&
                          contenu[4] == 0x2d;
                      if (pdf) {
                        return TextButton.icon(
                          onPressed: () => _ouvrirDocument(document),
                          icon: const Icon(Icons.picture_as_pdf_outlined),
                          label: const Text('OUVRIR LE DOCUMENT PDF'),
                        );
                      }
                      return InkWell(
                        onTap: () => showDialog<void>(
                          context: context,
                          builder: (context) => Dialog(
                            child: InteractiveViewer(
                              child: Image.memory(contenu),
                            ),
                          ),
                        ),
                        child: Image.memory(
                          contenu,
                          height: 200,
                          fit: BoxFit.contain,
                          errorBuilder: (_, _, _) =>
                              const Text('Impossible d’afficher cette image.'),
                        ),
                      );
                    },
                  ),
                  if (_proprietaire)
                    TextButton.icon(
                      onPressed: _documentEnCours || _archivee
                          ? null
                          : () => _supprimerDocument(document),
                      icon: const Icon(Icons.delete_outline, color: rougeC),
                      label: const Text('SUPPRIMER LE DOCUMENT'),
                    ),
                ],
              ),
        ],
      ),
    );
  }

  Future<void> _chargerLignes() async {
    try {
      final lignes = await Supa.getLignesCommandeVente(
        widget.commande['id'].toString(),
        inclurePhotosBrouillon: _brouillonsActifs,
      );
      final statutsArticles = _proprietaire && _attenteValidation
          ? await Supa.getStatutsArticlesCommandeVente(
              widget.commande['id'].toString(),
            )
          : <Map<String, dynamic>>[];
      final employes = _proprietaire && (_attenteValidation || _ouverte)
          ? await Supa.getEmployes()
          : <Employe>[];
      final livreurs = widget.role != 'LIVREUR' && !_administrateur && _ouverte
          ? await Supa.getLivreursActifs()
          : <Map<String, dynamic>>[];
      final livraison = await Supa.getLivraisonCommandeVente(
        widget.commande['id'].toString(),
      );
      final livraisonDirectePermise =
          !_administrateur &&
              _ouverte &&
              (livraison?['statut'] == 'A_ACCEPTER' ||
                  livraison?['statut'] == 'EXPIREE') &&
              livraison?['livreur_id'] == null
          ? await Supa.peutLivrerDirectement(widget.commande['id'].toString())
          : false;
      final suivis = await _chargerSuivis();
      final moi = await Supa.getEmployeConnecte();
      final modifications =
          const {'PROPRIETAIRE', 'GESTIONNAIRE'}.contains(widget.role)
          ? await Supa.getModificationsCommandeVente(
              widget.commande['id'].toString(),
            )
          : <Map<String, dynamic>>[];
      if (!mounted) return;
      setState(() {
        _lignes = [
          for (final ligne in lignes)
            {...ligne, '_quantite_initiale': ligne['quantite']},
        ];
        _statutsArticles = {
          for (final statut in statutsArticles)
            statut['code'] as String: statut,
        };
        _modifications = modifications;
        _employes = employes
            .where(
              (employe) =>
                  employe.actif &&
                  (employe.role == 'GESTIONNAIRE' || employe.role == 'VENDEUR'),
            )
            .toList();
        if (_attenteValidation && _assignees.isEmpty) {
          final affectations =
              suivis[widget.commande['id'].toString()]?['suivi'];
          if (affectations is List) {
            for (final affectation in affectations) {
              if (affectation is Map &&
                  _employes.any((employe) => employe.id == affectation['id'])) {
                _assignees.add(affectation['id'].toString());
              }
            }
          }
          if (_assignees.isEmpty) {
            final createur = widget.commande['cree_par']?.toString();
            if (_employes.any((employe) => employe.id == createur)) {
              _assignees.add(createur!);
            }
          }
        }
        _livraison = livraison;
        _livreurs = livreurs;
        _livraisonDirectePermise = livraisonDirectePermise;
        _suivi = suivis[widget.commande['id'].toString()];
        _monId = moi?.id;
        for (final ligne in lignes) {
          final id = ligne['id'].toString();
          final prix = _attenteValidation
              ? (_commandePayee
                    ? ligne['prix_recu_client']
                    : _prixEnValidation(ligne))
              : ligne['prix_unitaire'];
          _prixControllers.putIfAbsent(
            id,
            () => TextEditingController(text: '$prix'),
          );
          if (ligne['prix_valide'] case final int valide) {
            _prixValides.putIfAbsent(id, () => valide);
          }
        }
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _chargement = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de charger les articles : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  void _afficherPhotoCommande(String chemin, String titre) {
    showDialog<void>(
      context: context,
      builder: (context) => _PhotoCommandeDialog(chemin: chemin, titre: titre),
    );
  }

  Future<void> _scannerArticleACommande() async {
    final articles = Donnees.produits;
    if (!mounted || articles.isEmpty) return;
    await _ajouterProduitACommande(
      await scannerArticleCatalogue(context, articles),
    );
  }

  Future<void> _importerArticleACommande() async {
    if (!mounted || Donnees.produits.isEmpty) return;
    final selection = await rechercherSelectionArticleParPhoto(
      context,
      Donnees.produits,
      role: widget.role,
      choixPhotosCommande: true,
      selectionMultiple: false,
    );
    await _ajouterProduitACommande(
      selection?.produit,
      photo: selection?.photos?.firstOrNull,
    );
  }

  Future<void> _rechercherArticleACommande() async {
    final selection =
        await showModalBottomSheet<({Produit produit, String? photo})>(
          context: context,
          isScrollControlled: true,
          builder: (sheetContext) {
            var recherche = '';
            final photos = <String, String>{};
            return StatefulBuilder(
              builder: (context, actualiser) => SafeArea(
                child: SizedBox(
                  height: MediaQuery.sizeOf(context).height * 0.7,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      const Text(
                        'Ajouter un article',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextField(
                        autofocus: true,
                        onChanged: (valeur) =>
                            actualiser(() => recherche = valeur),
                        decoration: InputDecoration(
                          labelText: 'Rechercher un article ou un code-barres',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: scannerCodeBarresDisponible
                              ? IconButton(
                                  tooltip: 'Scanner un code-barres',
                                  onPressed: () async {
                                    final code = await ouvrirScannerCodeBarres(
                                      sheetContext,
                                    );
                                    if (code != null && sheetContext.mounted) {
                                      actualiser(() => recherche = code.trim());
                                    }
                                  },
                                  icon: const Icon(Icons.qr_code_scanner),
                                )
                              : null,
                        ),
                      ),
                      if (filtrerArticles(Donnees.produits, recherche).isEmpty)
                        const CadreListeVide('Aucun article trouvé.'),
                      for (final produit in filtrerArticles(
                        Donnees.produits,
                        recherche,
                      ))
                        ListTile(
                          leading: ArticleImage(
                            chemin: photos[produit.code] ?? produit.imageUrl,
                            code: produit.code,
                            onTap: () async {
                              final photo = await Navigator.of(sheetContext)
                                  .push<String>(
                                    MaterialPageRoute(
                                      builder: (_) => GalerieArticlePage(
                                        code: produit.code,
                                        photoInitiale:
                                            photos[produit.code] ??
                                            produit.imageUrl,
                                        selectionCommande: true,
                                      ),
                                    ),
                                  );
                              if (photo != null && sheetContext.mounted) {
                                actualiser(() => photos[produit.code] = photo);
                              }
                            },
                          ),
                          title: Text(produit.nom),
                          subtitle: Text('Code ${produit.code}'),
                          trailing: Text('${produit.prixVente} FCFA'),
                          onTap: () => Navigator.pop(sheetContext, (
                            produit: produit,
                            photo: photos[produit.code],
                          )),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
    await _ajouterProduitACommande(selection?.produit, photo: selection?.photo);
  }

  Future<void> _ajouterProduitACommande(
    Produit? produit, {
    String? photo,
  }) async {
    if (produit == null || !mounted) return;

    late final Map<String, double> remises;
    try {
      remises = await Supa.getRemisesArticles();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de charger les promotions : ${texteErreur(error)}',
          ),
        ),
      );
      return;
    }
    if (!mounted) return;
    setState(() {
      _remisesNouveauxArticles = remises;
      final photoChoisie = photo ?? produit.imageUrl;
      final identique = _lignes
          .where(
            (ligne) =>
                ligne['code'] == produit.code &&
                (ligne['image_produit_url'] ?? produit.imageUrl) ==
                    photoChoisie,
          )
          .firstOrNull;
      if (identique != null) {
        identique['quantite'] = (identique['quantite'] as num).toInt() + 1;
        return;
      }
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      final devise = produit.localisationFournisseur == 'ETRANGER'
          ? 'USD'
          : 'FCFA';
      _lignes.add({
        'id': id,
        'code': produit.code,
        'produit': produit.nom,
        'quantite': 1,
        'prix_unitaire': produit.prixVente,
        'prix_achat': produit.prixAchat,
        'devise_achat': devise,
        'fournisseur': produit.fournisseur,
        'image_produit_url': photoChoisie,
      });
      _prixControllers[id] = TextEditingController(
        text: produit.prixVente.toString(),
      );
    });
  }

  Future<void> _rejeterCommande() async {
    final motif = await _saisirMotifCommande(
      context: context,
      titre: 'Rejeter la commande',
      action: 'REJETER',
    );
    if (motif == null || !mounted) return;
    setState(() => _actionEnCours = true);
    try {
      await Supa.rejeterCommandeVenteAValider(
        commandeId: widget.commande['id'].toString(),
        motifRejet: motif,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Commande rejetée.'),
          backgroundColor: rougeC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de rejeter la commande : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _validerCommande() async {
    final frais = int.tryParse(
      (_fraisModifies ?? widget.commande['frais_livraison'])?.toString() ?? '0',
    );
    if (_paiement == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sélectionnez un mode de paiement.')),
      );
      return;
    }
    if (frais == null || frais < 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vérifiez le coût de livraison.')),
      );
      return;
    }
    if (_assignees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Attribuez le suivi à un employé.')),
      );
      return;
    }
    final lignesAvecPrix = <Map<String, dynamic>>[];
    for (final ligne in _lignes) {
      final prix = int.tryParse(
        _prixControllers[ligne['id'].toString()]!.text.trim(),
      );
      if (prix == null || prix < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Entrez un prix valide pour ${ligne['produit']}.'),
          ),
        );
        return;
      }
      if (prix != ligne['prix_unitaire'] &&
          _prixValides[ligne['id'].toString()] != prix) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Validez (✓) ou rejetez (✕) le prix de ${ligne['produit']}.',
            ),
          ),
        );
        return;
      }
      lignesAvecPrix.add({
        if (ligne['_quantite_initiale'] != null) ...{
          'id': ligne['id'].toString(),
          'quantite_initiale': ligne['_quantite_initiale'],
        },
        'code': ligne['code'],
        'quantite': ligne['quantite'],
        'prix_unitaire': prix,
        if (ligne['_quantite_initiale'] == null)
          if (ligne['image_produit_url'] case final String chemin)
            'photo_commande': chemin,
      });
    }
    setState(() => _actionEnCours = true);
    try {
      final statuts = await Supa.getStatutsArticlesCommandeVente(
        widget.commande['id'].toString(),
      );
      final actualises = {
        for (final statut in statuts) statut['code'] as String: statut,
      };
      final etatModifie = _lignes
          .where((ligne) => ligne['article_id'] != null)
          .any((ligne) {
            final ancien = _statutsArticles[ligne['code']];
            final nouveau = actualises[ligne['code']];
            return ancien == null ||
                nouveau == null ||
                ancien['quantite'] != nouveau['quantite'] ||
                ancien['actif'] != nouveau['actif'] ||
                ancien['supprime_definitivement'] !=
                    nouveau['supprime_definitivement'];
          });
      if (!mounted) return;
      if (etatModifie) {
        setState(() => _statutsArticles = actualises);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Le stock ou l’état des articles a changé. Vérifiez la commande avant de valider.',
            ),
          ),
        );
        return;
      }
      final nouvellesLignes = _lignes.where(
        (ligne) => ligne['article_id'] == null,
      );
      if (nouvellesLignes.isNotEmpty) {
        final remises = await Supa.getRemisesArticles();
        if (!mounted) return;
        final changees = nouvellesLignes.any(
          (ligne) =>
              (_remisesNouveauxArticles[ligne['code']] ?? 0) !=
              (remises[ligne['code']] ?? 0),
        );
        if (changees) {
          setState(() => _remisesNouveauxArticles = remises);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Les promotions ont changé. Vérifiez les prix avant de valider.',
              ),
            ),
          );
          return;
        }
      }
      var retraitALaLivraison = false;
      final confirme = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (context, actualiser) => AlertDialog(
            title: const Text('Valider la commande'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Total après validation : ${_montantArticlesCommande(validerPrix: true)! + frais} FCFA',
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: retraitALaLivraison,
                    onChanged: (value) =>
                        actualiser(() => retraitALaLivraison = value ?? false),
                    title: const Text('Associer un retrait à la livraison'),
                    subtitle: const Text(
                      'Montant des articles uniquement, sur le compte du paiement choisi.',
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('CONFIRMER LA VALIDATION'),
              ),
            ],
          ),
        ),
      );
      if (confirme != true || !mounted) return;
      await Supa.validerCommandeVente(
        commandeId: widget.commande['id'].toString(),
        fraisLivraison: frais,
        lignes: lignesAvecPrix,
        assignees: _assignees.toList(),
        paiement: _paiement!,
        retraitALaLivraison: retraitALaLivraison,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Commande validée, en attente d’attribution à un livreur.',
          ),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de valider la commande : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _modifierCommande() async {
    setState(() => _actionEnCours = true);
    try {
      final id = widget.commande['id'].toString();
      final commande = await Supa.getCommandeVente(id);
      final lignes = await Supa.getLignesCommandeVente(id);
      if (_proprietaire) {
        final contact = await Supa.getDemandeContactCommandeVente(id);
        commande['client_telephone'] = contact['telephone_actuel'];
      }
      if (!mounted) return;
      final resultat = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => NouvelleCommandeVentePage(
            role: widget.role,
            commandeExistante: commande,
            lignesExistantes: lignes,
          ),
        ),
      );
      if (resultat == true && mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de charger la commande : ${texteErreur(error)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _modifierFraisLivraison() async {
    final fraisActuels =
        _fraisModifies ?? widget.commande['frais_livraison'] ?? 0;
    var saisie = fraisActuels.toString();

    final nouveauxFrais = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Modifier les frais de livraison'),
        content: TextFormField(
          initialValue: saisie,
          onChanged: (value) => saisie = value,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Frais de livraison (FCFA)',
            hintText: '0',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () {
              final frais = int.tryParse(saisie.trim());
              if (frais == null || frais < 0) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Entrez un montant valide.')),
                );
                return;
              }
              Navigator.pop(context, frais);
            },
            child: const Text('MODIFIER'),
          ),
        ],
      ),
    );

    if (nouveauxFrais == null || !mounted) return;

    setState(() => _actionEnCours = true);
    try {
      await Supa.modifierFraisLivraisonCommandeVente(
        widget.commande['id'].toString(),
        nouveauxFrais,
      );
      if (!mounted) return;
      setState(() {
        _fraisModifies = nouveauxFrais;
        _totalModifie = widget.commande['montant_marchandise'] + nouveauxFrais;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Frais de livraison modifiés.'),
          backgroundColor: vertC,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier les frais : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _modifierPaiement() async {
    final paiement = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Choisir le mode de paiement'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'ESPECES'),
            child: const Text('Espèces'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'MOMO'),
            child: const Text('Mobile Money'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, 'ORANGE_MONEY'),
            child: const Text('Orange Money'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
        ],
      ),
    );
    if (paiement == null || !mounted) return;
    setState(() => _actionEnCours = true);
    try {
      await Supa.modifierPaiementCommandeVente(
        widget.commande['id'].toString(),
        paiement,
      );
      if (!mounted) return;
      setState(() {
        _paiement = paiement;
        widget.commande['paiement'] = paiement;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mode de paiement enregistré.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier le paiement : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _modifierPaiementAvantValidation(String? paiement) async {
    if (paiement == null || paiement == _paiement) return;
    setState(() => _actionEnCours = true);
    try {
      await Supa.modifierPaiementCommandeAValider(
        widget.commande['id'].toString(),
        paiement,
      );
      if (!mounted) return;
      setState(() {
        _paiement = paiement;
        widget.commande['paiement'] = paiement;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mode de paiement enregistré.')),
      );
    } catch (error) {
      if (!mounted) return;
      _paiementGestionnaireKey.currentState?.didChange(_paiement);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier le paiement : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  bool get _peutAccepterLivraison {
    final livraison = _livraison;
    if (livraison == null || widget.role == 'LIVREUR' || !_ouverte) {
      return false;
    }
    final limite = DateTime.tryParse(
      livraison['accepter_avant']?.toString() ?? '',
    );
    return livraison['statut'] == 'A_ACCEPTER' &&
        livraison['livreur_id'] == null &&
        limite != null &&
        limite.isAfter(DateTime.now());
  }

  bool get _jeLivre =>
      _ouverte &&
      widget.role != 'LIVREUR' &&
      _livraison?['statut'] == 'EN_COURS' &&
      _monId != null &&
      _livraison?['livreur_id']?.toString() == _monId;

  Future<void> _actionLivraison(
    Future<void> Function() action,
    String confirmation,
  ) async {
    setState(() => _actionEnCours = true);
    try {
      await action();
      await _chargerLignes();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(confirmation), backgroundColor: vertC),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Action impossible : ${texteErreur(error)}')),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  bool get _peutGererEnvoiLivreur =>
      const {'PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR'}.contains(widget.role) &&
      widget.commande['statut'] == 'EN_ATTENTE' &&
      (_livraison == null ||
          _livraison?['statut'] == 'A_ACCEPTER' ||
          _livraison?['statut'] == 'EXPIREE' ||
          _livraison?['statut'] == 'NON_LIVREE');

  bool get _livreurAssigneNonAccepte => _livraison?['statut'] == 'A_ACCEPTER';

  static const _tousLesLivreurs = '__tous__';

  Future<void> _envoyerAuLivreur() async {
    final choix = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Envoyer la commande à'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, _tousLesLivreurs),
            child: const Text(
              'Tous les livreurs (offre ouverte)',
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          for (final livreur in _livreurs)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, livreur['id'].toString()),
              child: Text('${livreur['prenom']} ${livreur['nom']}'),
            ),
        ],
      ),
    );
    if (choix == null) return;
    final commandeId = widget.commande['id'].toString();
    await _actionLivraison(
      () => choix == _tousLesLivreurs
          ? Supa.proposerCommandeATousLivreurs(commandeId)
          : Supa.assignerLivreurCommandeVente(commandeId, choix),
      choix == _tousLesLivreurs
          ? 'Commande disponible pour tous les livreurs.'
          : 'Commande envoyée au livreur.',
    );
  }

  Future<void> _retirerAuLivreur() => _actionLivraison(
    () => Supa.retirerLivreurCommandeVente(widget.commande['id'].toString()),
    'Commande retirée : aucun livreur ne peut plus l’accepter.',
  );

  Future<void> _accepterLivraison() => _actionLivraison(
    () => Supa.accepterLivraisonCommandeVente(widget.commande['id'].toString()),
    'Livraison acceptée. Scannez les articles à la boutique.',
  );

  Future<void> _ouvrirRetrait() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            RetraitLivraisonPage(commandeId: widget.commande['id'].toString()),
      ),
    );
    if (mounted) await _chargerLignes();
  }

  Future<void> _rejeterMaLivraison() async {
    final confirme = await confirmerRejetLivraison(
      context,
      retraitConfirme: _livraison?['livrer_avant'] != null,
    );
    if (!confirme || !mounted) return;
    setState(() => _actionEnCours = true);
    try {
      final resultat = await Supa.rejeterLivraisonCommandeVente(
        widget.commande['id'].toString(),
      );
      await _chargerLignes();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(messageRejetLivraison(resultat))));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de rejeter la livraison : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _terminerMaLivraison(bool livree) async {
    String? motif;
    if (!livree) {
      final controller = TextEditingController();
      motif = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Signaler une non-livraison'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Motif obligatoire'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () {
                if (controller.text.trim().isEmpty) return;
                Navigator.pop(dialogContext, controller.text.trim());
              },
              child: const Text('ENVOYER'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (motif == null) return;
    }
    await _actionLivraison(
      () => Supa.terminerLivraisonCommandeVente(
        commandeId: widget.commande['id'].toString(),
        livree: livree,
        motif: motif,
      ),
      livree
          ? 'Livraison marquée comme effectuée. Enregistrez le paiement.'
          : 'Non-livraison signalée.',
    );
  }

  Future<void> _reactiverLivraison() async {
    setState(() => _actionEnCours = true);
    try {
      await Supa.reactiverLivraisonCommandeVente(
        widget.commande['id'].toString(),
      );
      await _chargerLignes();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Livraison remise à disposition des livreurs actifs.'),
          backgroundColor: vertC,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de réactiver la livraison : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _annulerCommandeNonLivree() async {
    final motif = await _saisirMotifCommande(
      context: context,
      titre: 'Annuler la commande',
      action: 'ANNULER LA COMMANDE',
    );
    if (motif == null || !mounted) return;
    setState(() => _actionEnCours = true);
    try {
      await Supa.annulerCommandeVenteNonLivree(
        widget.commande['id'].toString(),
        motif,
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’annuler la commande : ${texteErreur(error)}',
          ),
        ),
      );
      setState(() => _actionEnCours = false);
    }
  }

  Future<void> _deciderRetour(bool confirmer) async {
    String? motifRefus;
    if (!confirmer) {
      final controller = TextEditingController();
      motifRefus = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Refuser le retour'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Motif du refus'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () {
                if (controller.text.trim().isEmpty) return;
                FocusScope.of(dialogContext).unfocus();
                Navigator.pop(dialogContext, controller.text.trim());
              },
              child: const Text('REFUSER'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (motifRefus == null) return;
    } else {
      final confirmerAction = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Autoriser le retour ?'),
          content: const Text(
            'Le vendeur ou le gestionnaire devra imprimer les étiquettes avant que le stock soit réintégré.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('AUTORISER'),
            ),
          ],
        ),
      );
      if (confirmerAction != true) return;
    }

    setState(() => _actionEnCours = true);
    try {
      await Supa.deciderRetourCommandeVente(
        commandeId: widget.commande['id'].toString(),
        confirmer: confirmer,
        motifRefus: motifRefus,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            confirmer
                ? 'Retour autorisé. Les employés peuvent imprimer les codes-barres.'
                : 'Demande de retour refusée.',
          ),
          backgroundColor: confirmer ? vertC : Colors.orange,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de traiter le retour : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _supprimerCommande() async {
    final confirmation = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer le bon de vente ?'),
        content: Text(
          'Le bon ${widget.commande['reference']} sera supprimé définitivement. Cette action ne peut pas être annulée.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirmation != true) return;

    setState(() => _actionEnCours = true);
    try {
      await Supa.supprimerCommandeVente(widget.commande['id'].toString());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bon de vente supprimé.'),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer le bon : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _demanderRetour() async {
    final motifCtrl = TextEditingController();
    final photos = <String, XFile>{};
    final apercus = <String, Uint8List>{};
    String? erreurPhoto;
    final demande = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Retour · ${widget.commande['reference']}'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: motifCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Description du retour *',
                    ),
                  ),
                  const SizedBox(height: 12),
                  ListeArticlesFiltrable<Map<String, dynamic>>(
                    articles: _lignes,
                    scannerRecherche: true,
                    texteRecherche: (ligne) =>
                        '${ligne['produit']} ${ligne['code']}',
                    construire: (context, ligne) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Product info with original photo
                          Row(
                            children: [
                              ArticleImage(
                                chemin: ligne['image_produit_url']?.toString(),
                                code: ligne['code']?.toString(),
                                taille: 56,
                                conserverPhotoHistorique: true,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  '${ligne['produit']} × ${ligne['quantite']}',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          // Return photos section
                          if (apercus[ligne['id'].toString()] != null)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Photo de retour',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: Colors.grey,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child: Image.memory(
                                      apercus[ligne['id'].toString()]!,
                                      width: double.infinity,
                                      height: 150,
                                      fit: BoxFit.cover,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          // Button to add/change photo
                          SizedBox(
                            width: double.infinity,
                            child: ElevatedButton.icon(
                              onPressed: () async {
                                final photo = await ImagePicker().pickImage(
                                  source: ImageSource.gallery,
                                  imageQuality: 85,
                                  maxWidth: 1400,
                                );
                                if (photo == null) return;
                                photos[ligne['id'].toString()] = photo;
                                apercus[ligne['id'].toString()] = await photo
                                    .readAsBytes();
                                setDialogState(() => erreurPhoto = null);
                              },
                              icon: const Icon(Icons.image_outlined),
                              label: Text(
                                apercus[ligne['id'].toString()] != null
                                    ? 'Changer la photo'
                                    : 'Importer une photo',
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (erreurPhoto != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        erreurPhoto!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () {
                if (motifCtrl.text.trim().isEmpty) {
                  setDialogState(
                    () => erreurPhoto = 'La description du retour est requise.',
                  );
                  return;
                }
                if (photos.length != _lignes.length) {
                  setDialogState(
                    () => erreurPhoto =
                        'Importez une photo pour chaque produit retourné.',
                  );
                  return;
                }
                FocusScope.of(dialogContext).unfocus();
                Navigator.pop(dialogContext, true);
              },
              child: const Text('SOUMETTRE POUR VALIDATION'),
            ),
          ],
        ),
      ),
    );
    final motif = motifCtrl.text.trim();
    motifCtrl.dispose();
    if (demande != true) return;

    final commandeId = widget.commande['id'].toString();
    final chemins = <String>[];
    setState(() => _actionEnCours = true);
    try {
      final photosLignes = <Map<String, String>>[];
      for (final ligne in _lignes) {
        final ligneId = ligne['id'].toString();
        final photo = photos[ligneId]!;
        final extension = photo.name.split('.').last.toLowerCase();
        final typeContenu = switch (extension) {
          'png' => 'image/png',
          'webp' => 'image/webp',
          _ => 'image/jpeg',
        };
        final chemin =
            'retours/$commandeId/$ligneId/${DateTime.now().microsecondsSinceEpoch}.$extension';
        await Supa.televerserImage(
          chemin: chemin,
          contenu: await photo.readAsBytes(),
          typeContenu: typeContenu,
        );
        chemins.add(chemin);
        photosLignes.add({'ligne_id': ligneId, 'photo': chemin});
      }
      await Supa.demanderRetourCommandeVente(
        commandeId: commandeId,
        motif: motif,
        photos: photosLignes,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _proprietaire
                ? 'Retour autorisé. Imprimez les étiquettes pour le terminer.'
                : 'Demande de retour soumise pour validation.',
          ),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      for (final chemin in chemins) {
        await Supa.supprimerImage(chemin);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de demander le retour : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _imprimerRetour() async {
    setState(() => _actionEnCours = true);
    try {
      final format = await chargerFormatEtiquettes();
      final police = format == null ? null : await chargerPolicePdf();
      final document = pw.Document(
        theme: police == null
            ? null
            : pw.ThemeData.withFont(base: police, bold: police),
      );
      for (final ligne in _lignes) {
        final quantite = (ligne['quantite'] as num).toInt();
        for (var index = 0; index < quantite; index++) {
          document.addPage(
            pageCodeBarres(
              ligne['produit'].toString(),
              ligne['code'].toString(),
              format,
            ),
          );
        }
      }
      final bytes = await document.save();
      final imprime = await Printing.layoutPdf(
        name: 'retour-${widget.commande['reference']}.pdf',
        format: format ?? PdfPageFormat.a4,
        forceCustomPrintPaper: format != null,
        onLayout: (_) async => bytes,
      );
      if (!imprime) return;
      await Supa.terminerImpressionRetourCommandeVente(
        widget.commande['id'].toString(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Étiquettes imprimées, stock réintégré et vente retournée.',
          ),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de terminer le retour : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _terminer() async {
    if (_paiement == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sélectionnez le paiement encaissé.')),
      );
      return;
    }

    setState(() => _actionEnCours = true);
    try {
      await Supa.confirmerLivraisonCommandeVente(
        widget.commande['id'].toString(),
        _paiement!,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Livraison confirmée et vente enregistrée.'),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de confirmer la livraison : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _terminerDirectement() async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmer la livraison directe ?'),
        content: const Text(
          'Confirmez que le client a reçu les articles et payé. La commande ne sera plus proposée aux livreurs.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('RETOUR'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('CONFIRMER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted || _paiement == null) return;
    setState(() => _actionEnCours = true);
    try {
      await Supa.confirmerLivraisonDirecte(
        widget.commande['id'].toString(),
        _paiement!,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Livraison confirmée et vente enregistrée.'),
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Livraison non confirmée : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _imprimerRecu() async {
    setState(() => _recuEnCours = true);
    try {
      await imprimerFactureVente(
        widget.commande['id'].toString(),
        afficherTelephone:
            _proprietaire ||
            (widget.role == 'GESTIONNAIRE' &&
                _contactGestionnaireAutorise &&
                !_contactEnAttente),
        avertir: (message) {
          if (mounted) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(SnackBar(content: Text(message)));
          }
        },
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’imprimer le reçu : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _recuEnCours = false);
    }
  }

  Future<void> _modifierTelephoneClient() async {
    final formulaire = GlobalKey<FormState>();
    var numero = _responsableContact || _contactGestionnaireAutorise
        ? _telephoneClient
        : '';
    final nouveau = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Numéro du client'),
        content: Form(
          key: formulaire,
          child: TextFormField(
            initialValue: numero,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Téléphone'),
            onChanged: (valeur) => numero = valeur,
            validator: (valeur) => lienWhatsApp(valeur) == null
                ? 'Saisissez un numéro de téléphone valide.'
                : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () {
              if (formulaire.currentState!.validate()) {
                Navigator.pop(dialogContext, numero.trim());
              }
            },
            child: const Text('ENREGISTRER'),
          ),
        ],
      ),
    );
    if (nouveau == null || !mounted) return;
    final numeroInchangeArchive = _archivee && nouveau == _telephoneClient;
    setState(() => _contactEnCours = true);
    try {
      await Supa.modifierContactCommandeVente(
        widget.commande['id'].toString(),
        nouveau,
      );
      if (!mounted) return;
      setState(() {
        if (_responsableContact) {
          if (nouveau != _telephoneClient) _contactGestionnaireAutorise = false;
          _telephoneClient = nouveau;
          _telephonePresent = true;
          if (!numeroInchangeArchive) {
            _contactEnAttente = false;
            _telephonePropose = null;
          }
        } else {
          _contactEnAttente = true;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _responsableContact
                ? 'Numéro du client enregistré.'
                : 'Demande envoyée au propriétaire pour validation.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Numéro non enregistré : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _contactEnCours = false);
    }
  }

  Future<void> _envoyerRecuClient({bool copier = false}) async {
    if (!_recuEnvoyable || _contactEnCours) return;
    setState(() => _contactEnCours = true);
    try {
      await envoyerRecuClient(
        context,
        widget.commande['id'].toString(),
        copier: copier,
      );
    } finally {
      if (mounted) setState(() => _contactEnCours = false);
    }
  }

  Widget _lienRecuClient() => _administrateur
      ? const SizedBox.shrink()
      : Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              onPressed: _contactEnCours || !_recuEnvoyable
                  ? null
                  : _envoyerRecuClient,
              icon: const Icon(Icons.send_outlined, size: 16),
              label: const Text(
                'Envoyer le reçu au client',
                style: TextStyle(decoration: TextDecoration.underline),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.copy_outlined, size: 18),
              tooltip: 'Copier le lien du reçu',
              onPressed: _contactEnCours || !_recuEnvoyable
                  ? null
                  : () => _envoyerRecuClient(copier: true),
            ),
          ],
        );

  Future<void> _chargerDemandeContact() async {
    try {
      final demande = await Supa.getDemandeContactCommandeVente(
        widget.commande['id'].toString(),
      );
      if (!mounted) return;
      setState(() {
        _contactEnAttente = demande['en_attente'] == true;
        _telephonePropose = demande['telephone']?.toString();
        _telephoneClient = demande['telephone_actuel']?.toString() ?? '';
        _telephonePresent = demande['telephone_present'] == true;
        _contactGestionnaireAutorise = demande['autorise'] == true;
        _erreurContact = null;
        _contactCharge = true;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _erreurContact = texteErreur(error));
    }
  }

  Future<void> _traiterDemandeContact(bool accepter) async {
    setState(() => _contactEnCours = true);
    try {
      await Supa.traiterDemandeContactCommandeVente(
        widget.commande['id'].toString(),
        accepter,
      );
      if (!mounted) return;
      setState(() {
        if (accepter && _telephonePropose != null) {
          if (_telephoneClient != _telephonePropose) {
            _contactGestionnaireAutorise = false;
          }
          _telephoneClient = _telephonePropose!;
          _telephonePresent = true;
        }
        _contactEnAttente = false;
        _telephonePropose = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(accepter ? 'Contact validé.' : 'Demande refusée.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Décision non enregistrée : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _contactEnCours = false);
    }
  }

  Future<void> _autoriserContactGestionnaire(bool autorise) async {
    setState(() => _contactEnCours = true);
    try {
      await Supa.autoriserContactCommandeVente(
        widget.commande['id'].toString(),
        autorise,
      );
      if (!mounted) return;
      setState(() => _contactGestionnaireAutorise = autorise);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Autorisation non enregistrée : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _contactEnCours = false);
    }
  }

  Widget _carteDetail(Widget enfant) => Card(
    margin: EdgeInsets.zero,
    color: Colors.white,
    elevation: 1,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(12),
      side: const BorderSide(color: Color(0xFFE2E8F0)),
    ),
    child: Padding(padding: const EdgeInsets.all(16), child: enfant),
  );

  Widget _carteContact(Map<String, dynamic> commande) {
    final contactVisible =
        _telephonePresent &&
        (_responsableContact ||
            _administrateur ||
            (widget.role == 'GESTIONNAIRE' &&
                _contactGestionnaireAutorise &&
                _contactCharge &&
                !_contactEnAttente));
    return _carteDetail(
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: _CodeBarresCommande(
                    reference: commande['reference'].toString(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3B82F6),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    commande['client'].toString(),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
          _lienRecuClient(),
          if (contactVisible ||
              ((_responsableContact || widget.role == 'GESTIONNAIRE') &&
                  _contactCharge))
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (contactVisible) ...[
                  const Icon(Icons.phone_outlined, size: 18),
                  const SizedBox(width: 6),
                  Text('Téléphone : $_telephoneClient'),
                ],
                if ((_responsableContact || widget.role == 'GESTIONNAIRE') &&
                    _contactCharge)
                  TextButton.icon(
                    onPressed: _contactEnCours || !_contactModifiable
                        ? null
                        : _modifierTelephoneClient,
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: Text(
                      _telephonePresent
                          ? 'Modifier le numéro'
                          : 'Ajouter le numéro du client',
                    ),
                  ),
              ],
            ),
          if (_responsableContact && _telephonePresent) ...[
            const Divider(height: 24, color: Color(0xFFF1F5F9)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Autoriser le gestionnaire à contacter le client',
              ),
              activeThumbColor: Colors.white,
              activeTrackColor: const Color(0xFF0F172A),
              value: _contactGestionnaireAutorise,
              onChanged: _archivee || _contactEnCours || !_contactCharge
                  ? null
                  : _autoriserContactGestionnaire,
            ),
          ],
          if (_erreurContact != null) ...[
            Text('Demande de contact indisponible : $_erreurContact'),
            TextButton(
              onPressed: _chargerDemandeContact,
              child: const Text('RÉESSAYER'),
            ),
          ],
          if (_contactEnAttente)
            Text(
              _responsableContact
                  ? 'Numéro proposé : ${_telephonePropose ?? 'indisponible'}'
                  : 'Contact en attente de validation du propriétaire.',
            ),
          if (_responsableContact &&
              _contactEnAttente &&
              _telephonePropose != null)
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: _contactEnCours || _archivee
                      ? null
                      : () => _traiterDemandeContact(true),
                  child: const Text('VALIDER LE CONTACT'),
                ),
                TextButton(
                  onPressed: _contactEnCours || _archivee
                      ? null
                      : () => _traiterDemandeContact(false),
                  child: const Text('REFUSER'),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _carteRecapitulatif(Map<String, dynamic> commande) => _carteDetail(
    Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Récapitulatif & Paiement',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
        ),
        const SizedBox(height: 12),
        _total(
          'Sous-total',
          _attenteValidation && _proprietaire
              ? _montantValidation ?? '—'
              : commande['montant_marchandise'],
        ),
        _total('Livraison', _fraisModifies ?? commande['frais_livraison']),
        const Divider(height: 24, color: Color(0xFFE2E8F0)),
        _total(
          'TOTAL',
          _attenteValidation && _proprietaire
              ? (_montantValidation == null
                    ? '—'
                    : _montantValidation! +
                          (_fraisModifies ??
                              int.parse(
                                (commande['frais_livraison'] ?? 0).toString(),
                              )))
              : _totalModifie ?? commande['total'],
          bold: true,
          couleurMontant: const Color(0xFFDC2626),
        ),
        const Divider(height: 24, color: Color(0xFFE2E8F0)),
        if (const {'PROPRIETAIRE', 'VENDEUR'}.contains(widget.role) &&
            !_attenteValidation &&
            commande['statut'] != 'REJETEE' &&
            _paiement != null)
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                'Mode de paiement : ${switch (_paiement) {
                  'ESPECES' => 'Espèces',
                  'MOMO' => 'Mobile Money',
                  'ORANGE_MONEY' => 'Orange Money',
                  _ => _paiement!,
                }}',
                style: const TextStyle(color: Color(0xFF1D4ED8)),
              ),
            ),
          ),
        if (widget.role == 'GESTIONNAIRE' &&
            (_attenteValidation ||
                (commande['statut'] != 'REJETEE' && _paiement != null)))
          DropdownButtonFormField<String>(
            key: _paiementGestionnaireKey,
            initialValue: _paiement,
            decoration: const InputDecoration(
              labelText: 'Mode de paiement',
              border: OutlineInputBorder(),
            ),
            hint: const Text('Choisir le mode de paiement'),
            items: const [
              DropdownMenuItem(value: 'ESPECES', child: Text('Espèces')),
              DropdownMenuItem(value: 'MOMO', child: Text('Mobile Money')),
              DropdownMenuItem(
                value: 'ORANGE_MONEY',
                child: Text('Orange Money'),
              ),
            ],
            onChanged: _attenteValidation && !_actionEnCours && !_commandePayee
                ? (value) => unawaited(_modifierPaiementAvantValidation(value))
                : null,
          ),
        if (_attenteValidation && _proprietaire)
          DropdownButtonFormField<String>(
            initialValue: _paiement,
            decoration: const InputDecoration(labelText: 'Mode de paiement *'),
            items: const [
              DropdownMenuItem(value: 'ESPECES', child: Text('Espèces')),
              DropdownMenuItem(value: 'MOMO', child: Text('Mobile Money')),
              DropdownMenuItem(
                value: 'ORANGE_MONEY',
                child: Text('Orange Money'),
              ),
            ],
            onChanged: _actionEnCours || _commandePayee
                ? null
                : (value) => setState(() => _paiement = value),
          ),
        const SizedBox(height: 12),
        if (const {
              'PROPRIETAIRE',
              'GESTIONNAIRE',
              'VENDEUR',
            }.contains(widget.role) &&
            const {
              'EN_ATTENTE',
              'EN_LIVRAISON',
              'LIVREE',
            }.contains(commande['statut']))
          FilledButton.icon(
            onPressed: _recuEnCours || _actionEnCoursReelle
                ? null
                : _imprimerRecu,
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFF4F46E5),
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            icon: const Icon(Icons.print_outlined),
            label: const Text('IMPRIMER LE REÇU CLIENT'),
          ),
      ],
    ),
  );

  Widget _carteClientLivraison(Map<String, dynamic> commande) => _carteDetail(
    Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Client & Livraison',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
        ),
        const SizedBox(height: 12),
        _ligneDetail('Client', commande['client']?.toString() ?? '—'),
        _ligneDetail(
          'Adresse',
          commande['adresse_livraison']?.toString() ?? '—',
        ),
        _ligneDetail(
          'Ville / Destination',
          (commande['ville'] ?? commande['destination'])?.toString() ?? '—',
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('Statut de livraison'),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                _libelleStatut(
                  statutAfficheCommandeVente(
                    commande['statut'].toString(),
                    (_livraison?['statut'] ?? _suivi?['livraison_statut'])
                        ?.toString(),
                  ),
                ),
                style: const TextStyle(
                  color: Color(0xFF1D4ED8),
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        if ((commande['commentaire'] ?? '').toString().isNotEmpty)
          Text('Commentaire : ${commande['commentaire']}'),
        if (commande['groupe'] is Map &&
            (commande['groupe']['label'] ?? '').toString().isNotEmpty)
          Text('Groupe : ${commande['groupe']['label']}'),
        for (final ligneSuivi in _lignesSuiviCommande(_suivi))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(ligneSuivi),
          ),
        if (_retourDemande &&
            (commande['motif_retour'] ?? '').toString().isNotEmpty)
          Text('Motif du retour : ${commande['motif_retour']}'),
        if ((commande['annulee_le'] ?? '').toString().isNotEmpty)
          Text(
            'Annulée le : ${dateHeureCommandeVente(commande['annulee_le'])}',
          ),
      ],
    ),
  );

  Widget _ligneDetail(String libelle, String valeur) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            libelle,
            style: const TextStyle(color: Color(0xFF64748B)),
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          child: Text(
            valeur,
            textAlign: TextAlign.right,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );

  Widget _carteProduits() => _carteDetail(
    ListeArticlesFiltrable<Map<String, dynamic>>(
      scannerRecherche: !(_attenteValidation && _proprietaire),
      actionsRecherche: _attenteValidation && _proprietaire && !_commandePayee
          ? [
              IconButton(
                tooltip: 'Ajouter par recherche',
                onPressed: _actionEnCours ? null : _rechercherArticleACommande,
                icon: const Icon(Icons.add_circle_outline),
              ),
              if (scannerCodeBarresDisponible)
                IconButton(
                  tooltip: 'Scanner un article',
                  onPressed: _actionEnCours ? null : _scannerArticleACommande,
                  icon: const Icon(Icons.qr_code_scanner),
                ),
              IconButton(
                tooltip: 'Importer une photo',
                onPressed: _actionEnCours ? null : _importerArticleACommande,
                icon: const Icon(Icons.add_a_photo_outlined),
              ),
            ]
          : const [],
      enteteResultats: Padding(
        padding: const EdgeInsets.only(top: 12),
        child: LayoutBuilder(
          builder: (context, contraintes) => Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            color: const Color(0xFFF8FAFC),
            child: Row(
              children: [
                const Expanded(child: Text('Produit')),
                if (contraintes.maxWidth >= 500 &&
                    !(_attenteValidation && _proprietaire)) ...[
                  const SizedBox(
                    width: 110,
                    child: Text('Prix unitaire', textAlign: TextAlign.right),
                  ),
                  const SizedBox(
                    width: 110,
                    child: Text('Sous-total', textAlign: TextAlign.right),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      articles: _lignes,
      texteRecherche: (ligne) => '${ligne['produit']} ${ligne['code']}',
      construire: (context, ligne) => _ligneProduit(ligne),
    ),
  );

  Widget _ligneProduit(Map<String, dynamic> ligne) {
    final editionPrix = _attenteValidation && _proprietaire;
    final prixSaisi = editionPrix
        ? int.tryParse(_prixControllers[ligne['id'].toString()]?.text ?? '')
        : null;
    final prix = editionPrix
        ? _prixPromotionNouvelArticle(ligne) ?? prixSaisi
        : ligne['prix_unitaire'];
    final quantite = ligne['quantite'];
    final total = editionPrix
        ? (prix is num && quantite is num ? prix * quantite : null)
        : ligne['total'];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: Color(0xFFE2E8F0))),
      ),
      child: LayoutBuilder(
        builder: (context, contraintes) {
          final large = contraintes.maxWidth >= 484;
          final montants = [
            SizedBox(
              width: large ? 110 : null,
              child: Text(
                large
                    ? '${prix ?? '—'} FCFA'
                    : 'Prix de vente : ${prix ?? '—'} FCFA',
                textAlign: large ? TextAlign.right : TextAlign.left,
              ),
            ),
            SizedBox(
              width: large ? 110 : null,
              child: Text(
                large
                    ? '${total ?? '—'} FCFA'
                    : 'Sous-total : ${total ?? '—'} FCFA',
                textAlign: large ? TextAlign.right : TextAlign.left,
              ),
            ),
          ];
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ArticleImage(
                    chemin: ligne['image_produit_url']?.toString(),
                    code: ligne['code']?.toString(),
                    taille: 48,
                    conserverPhotoHistorique: true,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          ligne['produit'].toString(),
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        LigneCopiable(
                          valeur: ligne['code']?.toString(),
                          libelle: 'le code-barres',
                          enfant: Text(
                            '${ligne['code']}',
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFF64748B)),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF1F5F9),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text('Quantité : ${ligne['quantite']}'),
                        ),
                        if (produitCatalogueParCode(ligne['code']?.toString())
                            case final produit?)
                          DetailsArticle(
                            produit: produit,
                            role: _proprietaire ? 'PROPRIETAIRE' : widget.role,
                          ),
                        if (!editionPrix && _prixInitialVente(ligne) != null)
                          Text(
                            'Prix initial : ${_prixInitialVente(ligne)} FCFA',
                          ),
                        if (_attenteValidation &&
                            _proprietaire &&
                            !_commandePayee)
                          _champPrixVenteAvecValidation(ligne),
                        if (_statutsArticles[ligne['code']]?['actif'] == false)
                          const Text(
                            'Article archivé',
                            style: TextStyle(
                              color: rougeC,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        if (_statutsArticles[ligne['code']]?['quantite']
                                is int &&
                            (ligne['quantite'] as num) >
                                (_statutsArticles[ligne['code']]!['quantite']
                                    as int))
                          const Text(
                            'Stock insuffisant',
                            style: TextStyle(
                              color: rougeC,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        if (_attenteValidation &&
                            _proprietaire &&
                            _prixPromotionNouvelArticle(ligne) != null)
                          Text(
                            'Promotion : -${_remisesNouveauxArticles[ligne['code']]} % · '
                            '${_prixPromotionNouvelArticle(ligne)} FCFA',
                          ),
                      ],
                    ),
                  ),
                  if (large && !editionPrix) ...montants,
                  if (_attenteValidation && _proprietaire)
                    IconButton(
                      icon: const Icon(Icons.delete_outlined),
                      color: rougeC,
                      onPressed: _actionEnCours
                          ? null
                          : () {
                              setState(() {
                                _lignes.removeWhere(
                                  (l) => l['id'] == ligne['id'],
                                );
                                final id = ligne['id'].toString();
                                _prixControllers.remove(id)?.dispose();
                                _prixValides.remove(id);
                              });
                            },
                    ),
                ],
              ),
              if (!large && !editionPrix)
                Padding(
                  padding: const EdgeInsets.only(left: 58, top: 6),
                  child: Wrap(spacing: 12, runSpacing: 4, children: montants),
                ),
              if (_brouillonsActifs) ...[
                if (ligne['photo_proposition_url'] case final String chemin
                    when chemin.isNotEmpty)
                  TextButton.icon(
                    onPressed: () =>
                        _afficherPhotoCommande(chemin, 'Photo proposée'),
                    icon: const Icon(Icons.photo_outlined),
                    label: const Text('Voir la photo proposée'),
                  ),
                if (ligne['photo_selection_client_url'] case final String chemin
                    when chemin.isNotEmpty)
                  TextButton.icon(
                    onPressed: () => _afficherPhotoCommande(
                      chemin,
                      'Photo confirmée par le client',
                    ),
                    icon: const Icon(Icons.photo_outlined),
                    label: const Text('Voir la photo du client'),
                  ),
              ],
              if ((ligne['photo_retour_url'] ?? '').toString().isNotEmpty) ...[
                const Divider(),
                const Text('Photo du produit retourné'),
                const SizedBox(height: 6),
                ArticleImage(
                  chemin: ligne['photo_retour_url'].toString(),
                  taille: 120,
                ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _historiqueModifications() => Card(
    child: ExpansionTile(
      title: const Text('Historique des modifications'),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TextField(
            decoration: const InputDecoration(
              labelText: 'Rechercher dans l’historique',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (valeur) =>
                setState(() => _rechercheHistorique = valeur),
          ),
        ),
        for (final modification in _modifications)
          Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${modification['acteur_nom']} · ${dateHeureCommandeVente(modification['created_at'])}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                if (modification['action'] == 'REJET' ||
                    modification['action'] == 'ANNULATION')
                  Text(
                    '${modification['action'] == 'REJET' ? 'Rejet' : 'Annulation'} : ${modification['motif']}',
                  )
                else
                  for (final entree in [
                    ('Avant', modification['avant'] as Map),
                    ('Après', modification['apres'] as Map),
                  ]) ...[
                    const SizedBox(height: 6),
                    Text(
                      entree.$1,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    for (final ligne
                        in List<Map<String, dynamic>>.from(
                          entree.$2['lignes'] as List,
                        ).where(
                          (ligne) => correspondRechercheArticle(
                            '${ligne['produit']} ${ligne['code']}',
                            _rechercheHistorique,
                          ),
                        ))
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${ligne['produit']} (${ligne['code']}) · ${ligne['quantite']} × ${ligne['prix_unitaire']} FCFA',
                          ),
                          if (ligne['prix_propose'] case final num propose)
                            Text(
                              'Prix proposé : $propose FCFA'
                              '${ligne['prix_propose_net'] != null && ligne['prix_propose_net'] != propose ? ' · après remise : ${ligne['prix_propose_net']} FCFA' : ''}',
                            ),
                        ],
                      ),
                    Text('Livraison : ${entree.$2['frais_livraison']} FCFA'),
                  ],
              ],
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final commande = widget.commande;
    final livraisonConfirmee =
        commande['statut'] == 'LIVREE' ||
        (_livraison?['statut'] == 'LIVREE_CONFIRMEE');

    final livraisonLe = DateTime.tryParse(
      (commande['livree_le'] ?? _suivi?['livree_le'])?.toString() ?? '',
    );
    final peutDemanderRetour = retourDansDelai(livraisonLe, DateTime.now());
    final peutAnnuler =
        (_ouverte || _attenteValidation) &&
        (widget.role == 'PROPRIETAIRE' || widget.role == 'GESTIONNAIRE') &&
        (_livraison == null ||
            (_livraison?['retrait_confirme_le'] == null &&
                const {
                  'A_ACCEPTER',
                  'EN_COURS',
                  'EXPIREE',
                  'NON_LIVREE',
                }.contains(_livraison?['statut'])));
    final peutModifier =
        !_chargement &&
        !_commandePayee &&
        (_attenteValidation || commande['statut'] == 'EN_ATTENTE') &&
        (_proprietaire ||
            (const {'GESTIONNAIRE', 'VENDEUR'}.contains(widget.role) &&
                _monId != null &&
                commande['cree_par']?.toString() == _monId)) &&
        (_livraison == null ||
            (const {'A_ACCEPTER', 'EXPIREE'}.contains(_livraison?['statut']) &&
                _livraison?['livreur_id'] == null &&
                _livraison?['retrait_confirme_le'] == null));
    final aMenu =
        !_archivee &&
        (peutModifier ||
            peutAnnuler ||
            (_proprietaire &&
                (_attenteValidation ||
                    _ouverte ||
                    commande['statut'] == 'LIVREE')));
    final menu = PopupMenuButton(
      itemBuilder: (_) => [
        if (_attenteValidation && _proprietaire)
          PopupMenuItem(
            onTap: _actionEnCours ? null : _rejeterCommande,
            child: const Text('Rejeter'),
          ),
        if (peutAnnuler)
          PopupMenuItem(
            onTap: _actionEnCours ? null : _annulerCommandeNonLivree,
            child: const Text('Annuler'),
          ),
        if (_proprietaire &&
            _ouverte &&
            !_commandePayee &&
            !(commande['statut'] == 'EN_ATTENTE' && peutModifier))
          PopupMenuItem(
            onTap: _actionEnCours ? null : _modifierPaiement,
            child: const Text('Modifier le mode de paiement'),
          ),
        if (peutModifier)
          PopupMenuItem(
            onTap: _actionEnCours ? null : _modifierCommande,
            child: const Text('Modifier'),
          ),
        if (!_chargement &&
            _proprietaire &&
            !_commandePayee &&
            (_attenteValidation || _ouverte) &&
            !peutModifier)
          PopupMenuItem(
            onTap: _actionEnCours ? null : _modifierFraisLivraison,
            child: const Text('Modifier le coût de livraison'),
          ),
        // Le propriétaire peut demander le retour sans limite de temps.
        if (commande['statut'] == 'LIVREE' && widget.role == 'PROPRIETAIRE')
          PopupMenuItem(
            child: const Text('Demander le retour'),
            onTap: () {
              if (!_actionEnCours) {
                _demanderRetour();
              }
            },
          ),
        if (commande['statut'] == 'EN_ATTENTE' &&
            _proprietaire &&
            commandeSupprimable(commande, DateTime.now()) &&
            !livraisonConfirmee &&
            commande['livree_le'] == null &&
            _livraison?['statut'] != 'LIVREE')
          PopupMenuItem(
            child: const Text('Supprimer', style: TextStyle(color: Colors.red)),
            onTap: () {
              if (!_actionEnCours) {
                _supprimerCommande();
              }
            },
          ),
      ],
    );
    return Scaffold(
      backgroundColor: _refonteDetail ? const Color(0xFFF8FAFC) : fond,
      appBar: AppBar(
        title: LigneCopiable(
          valeur: commande['reference']?.toString(),
          libelle: 'la référence',
          enfant: Text(
            commande['reference'].toString(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        actions: [if (aMenu) menu],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : !_refonteDetail
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          commande['client'].toString(),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        const SizedBox(height: 8),
                        _CodeBarresCommande(
                          reference: commande['reference'].toString(),
                        ),
                        _lienRecuClient(),
                        if ((_responsableContact ||
                                widget.role == 'GESTIONNAIRE') &&
                            _contactCharge)
                          TextButton.icon(
                            onPressed: _contactEnCours || !_contactModifiable
                                ? null
                                : _modifierTelephoneClient,
                            icon: const Icon(Icons.add_call),
                            label: Text(
                              _telephonePresent
                                  ? 'Modifier le numéro'
                                  : 'Ajouter le numéro du client',
                            ),
                          ),
                        if (_telephonePresent &&
                            (_responsableContact ||
                                (widget.role == 'GESTIONNAIRE' &&
                                    _contactGestionnaireAutorise &&
                                    _contactCharge &&
                                    !_contactEnAttente))) ...[
                          Text('Téléphone : $_telephoneClient'),
                        ],
                        if (_responsableContact && _telephonePresent)
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Autoriser le gestionnaire à contacter le client',
                            ),
                            value: _contactGestionnaireAutorise,
                            onChanged:
                                _archivee || _contactEnCours || !_contactCharge
                                ? null
                                : (valeur) => _autoriserContactGestionnaire(
                                    valeur == true,
                                  ),
                          ),
                        if (_erreurContact != null) ...[
                          Text(
                            'Demande de contact indisponible : $_erreurContact',
                          ),
                          TextButton(
                            onPressed: _chargerDemandeContact,
                            child: const Text('RÉESSAYER'),
                          ),
                        ],
                        if (_contactEnAttente)
                          Text(
                            _responsableContact
                                ? 'Numéro proposé : ${_telephonePropose ?? 'indisponible'}'
                                : 'Contact en attente de validation du propriétaire.',
                          ),
                        if (_responsableContact &&
                            _contactEnAttente &&
                            _telephonePropose != null)
                          Wrap(
                            spacing: 8,
                            children: [
                              FilledButton(
                                onPressed: _contactEnCours || _archivee
                                    ? null
                                    : () => _traiterDemandeContact(true),
                                child: const Text('VALIDER LE CONTACT'),
                              ),
                              TextButton(
                                onPressed: _contactEnCours || _archivee
                                    ? null
                                    : () => _traiterDemandeContact(false),
                                child: const Text('REFUSER'),
                              ),
                            ],
                          ),
                        if ((commande['commentaire'] ?? '')
                            .toString()
                            .isNotEmpty)
                          Text('Commentaire : ${commande['commentaire']}'),
                        if (commande['groupe'] is Map &&
                            (commande['groupe']['label'] ?? '')
                                .toString()
                                .isNotEmpty)
                          Text('Groupe : ${commande['groupe']['label']}'),
                        Text('Adresse : ${commande['adresse_livraison']}'),
                        const Divider(),
                        StatutCommandeVente(
                          statut: statutAfficheCommandeVente(
                            commande['statut'].toString(),
                            (_livraison?['statut'] ??
                                    _suivi?['livraison_statut'])
                                ?.toString(),
                          ),
                        ),
                        for (final ligneSuivi in _lignesSuiviCommande(_suivi))
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(ligneSuivi),
                          ),
                        if (_retourDemande &&
                            (commande['motif_retour'] ?? '')
                                .toString()
                                .isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text('Motif du retour : ${commande['motif_retour']}'),
                        ],
                        if ((commande['annulee_le'] ?? '')
                            .toString()
                            .isNotEmpty)
                          Text(
                            'Annulée le : ${dateHeureCommandeVente(commande['annulee_le'])}',
                          ),
                        _total(
                          'Marchandise',
                          _attenteValidation && _proprietaire
                              ? _montantValidation ?? '—'
                              : commande['montant_marchandise'],
                        ),
                        _total(
                          'Livraison',
                          _fraisModifies ?? commande['frais_livraison'],
                        ),
                        _total(
                          'TOTAL',
                          _attenteValidation && _proprietaire
                              ? (_montantValidation == null
                                    ? '—'
                                    : _montantValidation! +
                                          (_fraisModifies ??
                                              int.parse(
                                                (commande['frais_livraison'] ??
                                                        0)
                                                    .toString(),
                                              )))
                              : _totalModifie ?? commande['total'],
                          bold: true,
                        ),
                        if (const {
                              'PROPRIETAIRE',
                              'GESTIONNAIRE',
                              'VENDEUR',
                            }.contains(widget.role) &&
                            const {
                              'EN_ATTENTE',
                              'EN_LIVRAISON',
                              'LIVREE',
                            }.contains(commande['statut']))
                          OutlinedButton.icon(
                            onPressed: _recuEnCours || _actionEnCoursReelle
                                ? null
                                : _imprimerRecu,
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('IMPRIMER LE REÇU CLIENT'),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (_modifications.isNotEmpty) _historiqueModifications(),
                ListeArticlesFiltrable<Map<String, dynamic>>(
                  scannerRecherche: !(_attenteValidation && _proprietaire),
                  actionsRecherche:
                      _attenteValidation && _proprietaire && !_commandePayee
                      ? [
                          IconButton(
                            tooltip: 'Ajouter par recherche',
                            onPressed: _actionEnCours
                                ? null
                                : _rechercherArticleACommande,
                            icon: const Icon(Icons.add_circle_outline),
                          ),
                          if (scannerCodeBarresDisponible)
                            IconButton(
                              tooltip: 'Scanner un article',
                              onPressed: _actionEnCours
                                  ? null
                                  : _scannerArticleACommande,
                              icon: const Icon(Icons.qr_code_scanner),
                            ),
                          IconButton(
                            tooltip: 'Importer une photo',
                            onPressed: _actionEnCours
                                ? null
                                : _importerArticleACommande,
                            icon: const Icon(Icons.add_a_photo_outlined),
                          ),
                        ]
                      : const [],
                  articles: _lignes,
                  texteRecherche: (ligne) =>
                      '${ligne['produit']} ${ligne['code']}',
                  construire: (context, ligne) => Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ArticleImage(
                                chemin: ligne['image_produit_url']?.toString(),
                                code: ligne['code']?.toString(),
                                conserverPhotoHistorique: true,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ligne['produit'].toString(),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    LigneCopiable(
                                      valeur: ligne['code']?.toString(),
                                      libelle: 'le code-barres',
                                      enfant: Text(
                                        'Code-barres : ${ligne['code']}',
                                      ),
                                    ),
                                    Text('Quantité : ${ligne['quantite']}'),
                                    if (produitCatalogueParCode(
                                          ligne['code']?.toString(),
                                        )
                                        case final produit?)
                                      DetailsArticle(
                                        produit: produit,
                                        role: _proprietaire
                                            ? 'PROPRIETAIRE'
                                            : widget.role,
                                      ),
                                    if (!(_attenteValidation &&
                                            _proprietaire) &&
                                        _prixInitialVente(ligne) != null)
                                      Text(
                                        'Prix initial : ${_prixInitialVente(ligne)} FCFA',
                                      ),
                                    if (_attenteValidation &&
                                        _proprietaire &&
                                        !_commandePayee)
                                      _champPrixVenteAvecValidation(ligne)
                                    else
                                      Text(
                                        'Prix de vente : ${ligne['prix_unitaire']} FCFA',
                                      ),
                                    if (_statutsArticles[ligne['code']]?['actif'] ==
                                        false)
                                      const Text(
                                        'Article archivé',
                                        style: TextStyle(
                                          color: rougeC,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    if (_statutsArticles[ligne['code']]?['quantite']
                                            is int &&
                                        (ligne['quantite'] as num) >
                                            (_statutsArticles[ligne['code']]!['quantite']
                                                as int))
                                      const Text(
                                        'Stock insuffisant',
                                        style: TextStyle(
                                          color: rougeC,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    if (_attenteValidation &&
                                        _proprietaire &&
                                        _prixPromotionNouvelArticle(ligne) !=
                                            null)
                                      Text(
                                        'Promotion : -${_remisesNouveauxArticles[ligne['code']]} % · '
                                        '${_prixPromotionNouvelArticle(ligne)} FCFA',
                                      ),
                                  ],
                                ),
                              ),
                              if (_attenteValidation && _proprietaire)
                                IconButton(
                                  icon: const Icon(Icons.delete_outlined),
                                  color: rougeC,
                                  onPressed: _actionEnCours
                                      ? null
                                      : () {
                                          setState(() {
                                            _lignes.removeWhere(
                                              (l) => l['id'] == ligne['id'],
                                            );
                                            final id = ligne['id'].toString();
                                            _prixControllers
                                                .remove(id)
                                                ?.dispose();
                                            _prixValides.remove(id);
                                          });
                                        },
                                ),
                            ],
                          ),
                          if (_brouillonsActifs) ...[
                            if (ligne['photo_proposition_url']
                                case final String chemin when chemin.isNotEmpty)
                              TextButton.icon(
                                onPressed: () => _afficherPhotoCommande(
                                  chemin,
                                  'Photo proposée',
                                ),
                                icon: const Icon(Icons.photo_outlined),
                                label: const Text('Voir la photo proposée'),
                              ),
                            if (ligne['photo_selection_client_url']
                                case final String chemin when chemin.isNotEmpty)
                              TextButton.icon(
                                onPressed: () => _afficherPhotoCommande(
                                  chemin,
                                  'Photo confirmée par le client',
                                ),
                                icon: const Icon(Icons.photo_outlined),
                                label: const Text('Voir la photo du client'),
                              ),
                          ],
                          if ((ligne['photo_retour_url'] ?? '')
                              .toString()
                              .isNotEmpty) ...[
                            const Divider(),
                            const Text('Photo du produit retourné'),
                            const SizedBox(height: 6),
                            ArticleImage(
                              chemin: ligne['photo_retour_url'].toString(),
                              taille: 120,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
                if (const {'PROPRIETAIRE', 'VENDEUR'}.contains(widget.role) &&
                    !_attenteValidation &&
                    commande['statut'] != 'REJETEE' &&
                    _paiement != null)
                  Text(
                    'Mode de paiement : ${switch (_paiement) {
                      'ESPECES' => 'Espèces',
                      'MOMO' => 'Mobile Money',
                      'ORANGE_MONEY' => 'Orange Money',
                      _ => _paiement!,
                    }}',
                  ),
                if (widget.role == 'GESTIONNAIRE' &&
                    (_attenteValidation ||
                        (commande['statut'] != 'REJETEE' &&
                            _paiement != null))) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    key: _paiementGestionnaireKey,
                    initialValue: _paiement,
                    decoration: const InputDecoration(
                      labelText: 'Mode de paiement',
                      border: OutlineInputBorder(),
                    ),
                    hint: const Text('Choisir le mode de paiement'),
                    items: const [
                      DropdownMenuItem(
                        value: 'ESPECES',
                        child: Text('Espèces'),
                      ),
                      DropdownMenuItem(
                        value: 'MOMO',
                        child: Text('Mobile Money'),
                      ),
                      DropdownMenuItem(
                        value: 'ORANGE_MONEY',
                        child: Text('Orange Money'),
                      ),
                    ],
                    onChanged:
                        _attenteValidation && !_actionEnCours && !_commandePayee
                        ? (value) =>
                              unawaited(_modifierPaiementAvantValidation(value))
                        : null,
                  ),
                ],
                if (_attenteValidation && _proprietaire) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _paiement,
                    decoration: const InputDecoration(
                      labelText: 'Mode de paiement *',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'ESPECES',
                        child: Text('Espèces'),
                      ),
                      DropdownMenuItem(
                        value: 'MOMO',
                        child: Text('Mobile Money'),
                      ),
                      DropdownMenuItem(
                        value: 'ORANGE_MONEY',
                        child: Text('Orange Money'),
                      ),
                    ],
                    onChanged: _actionEnCours || _commandePayee
                        ? null
                        : (value) => setState(() => _paiement = value),
                  ),
                ],
                _sectionDocuments(),
                if (_attenteValidation && _proprietaire) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Attribuer le suivi de la commande à',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
                  ),
                  if (_employes.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: CadreListeVide(
                        'Aucun gestionnaire ou vendeur actif à affecter.',
                      ),
                    ),
                  for (final employe in _employes)
                    CheckboxListTile(
                      value: _assignees.contains(employe.id),
                      title: Text('${employe.prenom} ${employe.nom}'),
                      subtitle: Text(employe.role),
                      onChanged: _actionEnCours
                          ? null
                          : (value) => setState(() {
                              if (value == true) {
                                _assignees.add(employe.id);
                              } else {
                                _assignees.remove(employe.id);
                              }
                            }),
                    ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Après validation, l’offre reste disponible pendant 1 heure. Les livreurs peuvent accepter de 6 h à 15 h, heure du Cameroun. Après acceptation, le retrait doit être confirmé dans les 2 heures, puis la livraison effectuée en 4 heures.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  FilledButton(
                    onPressed: _actionEnCours ? null : _validerCommande,
                    child: Text(
                      _actionEnCoursReelle
                          ? 'VALIDATION...'
                          : 'VALIDER ET ENVOYER POUR LIVRAISON',
                    ),
                  ),
                ],
                if (_retourDemande && _proprietaire) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _actionEnCours
                        ? null
                        : () => _deciderRetour(true),
                    icon: const Icon(Icons.qr_code_2),
                    label: const Text('AUTORISER L’IMPRESSION DES ÉTIQUETTES'),
                  ),
                  OutlinedButton(
                    onPressed: _actionEnCours
                        ? null
                        : () => _deciderRetour(false),
                    child: const Text('REFUSER LE RETOUR'),
                  ),
                ],
                if (_impressionRetour &&
                    (_proprietaire ||
                        widget.role == 'GESTIONNAIRE' ||
                        widget.role == 'VENDEUR')) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _actionEnCours ? null : _imprimerRetour,
                    icon: const Icon(Icons.print),
                    label: const Text(
                      'IMPRIMER LES ÉTIQUETTES ET TERMINER LE RETOUR',
                    ),
                  ),
                  const Text(
                    'Après confirmation de l’impression, le stock sera réintégré et la vente annulée.',
                    textAlign: TextAlign.center,
                  ),
                ],
                if (_ouverte &&
                    (widget.role == 'PROPRIETAIRE' ||
                        widget.role == 'GESTIONNAIRE') &&
                    (_livraison?['statut'] == 'EXPIREE' ||
                        _livraison?['statut'] == 'NON_LIVREE')) ...[
                  if (_livraison?['statut'] == 'NON_LIVREE' ||
                      (_livraison?['reactivation_count'] as num? ?? 0) == 0)
                    OutlinedButton.icon(
                      onPressed: _actionEnCours ? null : _reactiverLivraison,
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('RÉACTIVER LA LIVRAISON'),
                    ),
                  if (_proprietaire &&
                      commandeSupprimable(commande, DateTime.now()) &&
                      commande['livree_le'] == null &&
                      !livraisonConfirmee)
                    OutlinedButton.icon(
                      onPressed: _actionEnCours ? null : _supprimerCommande,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('SUPPRIMER LE BON'),
                    ),
                ],
                if (_peutGererEnvoiLivreur) ...[
                  const SizedBox(height: 12),
                  if (_livraison == null)
                    const Text('En attente d’attribution à un livreur.'),
                  OutlinedButton.icon(
                    onPressed: _actionEnCours ? null : _envoyerAuLivreur,
                    icon: const Icon(Icons.send),
                    label: Text(
                      _livreurAssigneNonAccepte
                          ? 'CHANGER L’ENVOI'
                          : 'ENVOYER AU LIVREUR',
                    ),
                  ),
                  if (_livreurAssigneNonAccepte)
                    OutlinedButton.icon(
                      onPressed: _actionEnCours ? null : _retirerAuLivreur,
                      icon: const Icon(Icons.undo),
                      label: const Text('RETIRER AU LIVREUR'),
                    ),
                ],
                if (_peutAccepterLivraison) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _actionEnCours ? null : _accepterLivraison,
                    icon: const Icon(Icons.delivery_dining),
                    label: const Text('ACCEPTER DE LIVRER'),
                  ),
                ],
                if (_jeLivre) ...[
                  const SizedBox(height: 12),
                  if (_livraison?['livrer_avant'] == null &&
                      scannerCodeBarresDisponible)
                    FilledButton.icon(
                      onPressed: _actionEnCours ? null : _ouvrirRetrait,
                      icon: const Icon(Icons.qr_code_scanner),
                      label: const Text('SCANNER LE RETRAIT'),
                    ),
                  FilledButton.icon(
                    onPressed:
                        _actionEnCours || _livraison?['livrer_avant'] == null
                        ? null
                        : () => _terminerMaLivraison(true),
                    icon: const Icon(Icons.check),
                    label: const Text('LIVRÉE'),
                  ),
                  if (_livraison?['livrer_avant'] != null)
                    OutlinedButton(
                      onPressed: _actionEnCours
                          ? null
                          : () => _terminerMaLivraison(false),
                      child: const Text('NON LIVRÉE'),
                    ),
                  OutlinedButton(
                    onPressed: _actionEnCours ? null : _rejeterMaLivraison,
                    child: const Text('REJETER LA LIVRAISON'),
                  ),
                ],
                if (!_jeLivre &&
                    _ouverte &&
                    _livraison?['statut'] == 'EN_COURS' &&
                    _livraison?['livrer_avant'] == null)
                  OutlinedButton.icon(
                    onPressed: _actionEnCours ? null : _ouvrirRetrait,
                    icon: const Icon(Icons.inventory_2_outlined),
                    label: const Text('VÉRIFIER LE RETRAIT'),
                  ),
                if (_ouverte &&
                    _livraison != null &&
                    _livraison?['statut'] != 'LIVREE' &&
                    !_livraisonDirectePermise) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      _proprietaire
                          ? 'Après confirmation de la livraison, sélectionnez le mode de paiement encaissé pour enregistrer la vente.'
                          : 'Le propriétaire renseigne le mode de paiement pour enregistrer la vente.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
                if (commande['statut'] == 'LIVREE' &&
                    widget.role == 'GESTIONNAIRE') ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _actionEnCours || !peutDemanderRetour
                        ? null
                        : _demanderRetour,
                    icon: const Icon(Icons.assignment_return),
                    label: const Text('DEMANDER LE RETOUR DE LA VENTE'),
                  ),
                ],
                if (_ouverte &&
                    (_livraison == null ||
                        _livraison?['statut'] == 'LIVREE' ||
                        _livraisonDirectePermise)) ...[
                  const SizedBox(height: 12),
                  if (_proprietaire) ...[
                    const Text(
                      'Mode de paiement *',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 8),
                    DropdownButtonFormField<String>(
                      initialValue: _paiement,
                      decoration: const InputDecoration(
                        labelText: 'Choisir le mode',
                        border: OutlineInputBorder(),
                      ),
                      hint: const Text('Choisir le mode de paiement'),
                      items: const [
                        DropdownMenuItem(
                          value: 'ESPECES',
                          child: Text('Espèces'),
                        ),
                        DropdownMenuItem(
                          value: 'MOMO',
                          child: Text('Mobile Money'),
                        ),
                        DropdownMenuItem(
                          value: 'ORANGE_MONEY',
                          child: Text('Orange Money'),
                        ),
                      ],
                      onChanged: _proprietaire && !_actionEnCours
                          ? (value) => setState(() => _paiement = value)
                          : null,
                    ),
                    const SizedBox(height: 12),
                  ],
                  FilledButton(
                    onPressed: _actionEnCours || _paiement == null
                        ? null
                        : _livraisonDirectePermise
                        ? _terminerDirectement
                        : _terminer,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF1E293B),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: _actionEnCoursReelle
                        ? const CircularProgressIndicator()
                        : Text(
                            _livraisonDirectePermise
                                ? 'ENREGISTRER LE PAIEMENT ET LA LIVRAISON DIRECTE'
                                : 'ENREGISTRER LE PAIEMENT ET LA LIVRAISON',
                          ),
                  ),
                ],
              ],
            )
          : LayoutBuilder(
              builder: (context, contraintes) => ListView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 24,
                ),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1152),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          LayoutBuilder(
                            builder: (context, largeur) {
                              final gauche = Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _carteContact(commande),
                                  const SizedBox(height: 24),
                                  _carteProduits(),
                                  const SizedBox(height: 24),
                                  _sectionDocuments(),
                                ],
                              );
                              final droite = Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _carteRecapitulatif(commande),
                                  const SizedBox(height: 24),
                                  _carteClientLivraison(commande),
                                ],
                              );
                              if (contraintes.maxWidth < 1024) {
                                return Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    gauche,
                                    const SizedBox(height: 24),
                                    droite,
                                  ],
                                );
                              }
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(flex: 8, child: gauche),
                                  const SizedBox(width: 24),
                                  Expanded(flex: 4, child: droite),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 12),
                          if (_modifications.isNotEmpty)
                            _historiqueModifications(),
                          if (_attenteValidation && _proprietaire) ...[
                            const SizedBox(height: 12),
                            const Text(
                              'Attribuer le suivi de la commande à',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 17,
                              ),
                            ),
                            if (_employes.isEmpty)
                              const Padding(
                                padding: EdgeInsets.symmetric(vertical: 12),
                                child: CadreListeVide(
                                  'Aucun gestionnaire ou vendeur actif à affecter.',
                                ),
                              ),
                            for (final employe in _employes)
                              CheckboxListTile(
                                value: _assignees.contains(employe.id),
                                title: Text('${employe.prenom} ${employe.nom}'),
                                subtitle: Text(employe.role),
                                onChanged: _actionEnCours
                                    ? null
                                    : (value) => setState(() {
                                        if (value == true) {
                                          _assignees.add(employe.id);
                                        } else {
                                          _assignees.remove(employe.id);
                                        }
                                      }),
                              ),
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                'Après validation, l’offre reste disponible pendant 1 heure. Les livreurs peuvent accepter de 6 h à 15 h, heure du Cameroun. Après acceptation, le retrait doit être confirmé dans les 2 heures, puis la livraison effectuée en 4 heures.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                            FilledButton(
                              onPressed: _actionEnCours
                                  ? null
                                  : _validerCommande,
                              child: Text(
                                _actionEnCoursReelle
                                    ? 'VALIDATION...'
                                    : 'VALIDER ET ENVOYER POUR LIVRAISON',
                              ),
                            ),
                          ],
                          if (_retourDemande && _proprietaire) ...[
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: _actionEnCours
                                  ? null
                                  : () => _deciderRetour(true),
                              icon: const Icon(Icons.qr_code_2),
                              label: const Text(
                                'AUTORISER L’IMPRESSION DES ÉTIQUETTES',
                              ),
                            ),
                            OutlinedButton(
                              onPressed: _actionEnCours
                                  ? null
                                  : () => _deciderRetour(false),
                              child: const Text('REFUSER LE RETOUR'),
                            ),
                          ],
                          if (_impressionRetour &&
                              (_proprietaire ||
                                  widget.role == 'GESTIONNAIRE' ||
                                  widget.role == 'VENDEUR')) ...[
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: _actionEnCours
                                  ? null
                                  : _imprimerRetour,
                              icon: const Icon(Icons.print),
                              label: const Text(
                                'IMPRIMER LES ÉTIQUETTES ET TERMINER LE RETOUR',
                              ),
                            ),
                            const Text(
                              'Après confirmation de l’impression, le stock sera réintégré et la vente annulée.',
                              textAlign: TextAlign.center,
                            ),
                          ],
                          if (_ouverte &&
                              (widget.role == 'PROPRIETAIRE' ||
                                  widget.role == 'GESTIONNAIRE') &&
                              (_livraison?['statut'] == 'EXPIREE' ||
                                  _livraison?['statut'] == 'NON_LIVREE')) ...[
                            if (_livraison?['statut'] == 'NON_LIVREE' ||
                                (_livraison?['reactivation_count'] as num? ??
                                        0) ==
                                    0)
                              OutlinedButton.icon(
                                onPressed: _actionEnCours
                                    ? null
                                    : _reactiverLivraison,
                                icon: const Icon(Icons.restart_alt),
                                label: const Text('RÉACTIVER LA LIVRAISON'),
                              ),
                            if (_proprietaire &&
                                commandeSupprimable(commande, DateTime.now()) &&
                                commande['livree_le'] == null &&
                                !livraisonConfirmee)
                              OutlinedButton.icon(
                                onPressed: _actionEnCours
                                    ? null
                                    : _supprimerCommande,
                                icon: const Icon(Icons.delete_outline),
                                label: const Text('SUPPRIMER LE BON'),
                              ),
                          ],
                          if (_peutGererEnvoiLivreur) ...[
                            const SizedBox(height: 12),
                            if (_livraison == null)
                              const Text(
                                'En attente d’attribution à un livreur.',
                              ),
                            OutlinedButton.icon(
                              onPressed: _actionEnCours
                                  ? null
                                  : _envoyerAuLivreur,
                              icon: const Icon(Icons.send),
                              label: Text(
                                _livreurAssigneNonAccepte
                                    ? 'CHANGER L’ENVOI'
                                    : 'ENVOYER AU LIVREUR',
                              ),
                            ),
                            if (_livreurAssigneNonAccepte)
                              OutlinedButton.icon(
                                onPressed: _actionEnCours
                                    ? null
                                    : _retirerAuLivreur,
                                icon: const Icon(Icons.undo),
                                label: const Text('RETIRER AU LIVREUR'),
                              ),
                          ],
                          if (_peutAccepterLivraison) ...[
                            const SizedBox(height: 12),
                            FilledButton.icon(
                              onPressed: _actionEnCours
                                  ? null
                                  : _accepterLivraison,
                              icon: const Icon(Icons.delivery_dining),
                              label: const Text('ACCEPTER DE LIVRER'),
                            ),
                          ],
                          if (_jeLivre) ...[
                            const SizedBox(height: 12),
                            if (_livraison?['livrer_avant'] == null &&
                                scannerCodeBarresDisponible)
                              FilledButton.icon(
                                onPressed: _actionEnCours
                                    ? null
                                    : _ouvrirRetrait,
                                icon: const Icon(Icons.qr_code_scanner),
                                label: const Text('SCANNER LE RETRAIT'),
                              ),
                            FilledButton.icon(
                              onPressed:
                                  _actionEnCours ||
                                      _livraison?['livrer_avant'] == null
                                  ? null
                                  : () => _terminerMaLivraison(true),
                              icon: const Icon(Icons.check),
                              label: const Text('LIVRÉE'),
                            ),
                            if (_livraison?['livrer_avant'] != null)
                              OutlinedButton(
                                onPressed: _actionEnCours
                                    ? null
                                    : () => _terminerMaLivraison(false),
                                child: const Text('NON LIVRÉE'),
                              ),
                            OutlinedButton(
                              onPressed: _actionEnCours
                                  ? null
                                  : _rejeterMaLivraison,
                              child: const Text('REJETER LA LIVRAISON'),
                            ),
                          ],
                          if (!_jeLivre &&
                              _ouverte &&
                              _livraison?['statut'] == 'EN_COURS' &&
                              _livraison?['livrer_avant'] == null)
                            OutlinedButton.icon(
                              onPressed: _actionEnCours ? null : _ouvrirRetrait,
                              icon: const Icon(Icons.inventory_2_outlined),
                              label: const Text('VÉRIFIER LE RETRAIT'),
                            ),
                          if (_ouverte &&
                              _livraison != null &&
                              _livraison?['statut'] != 'LIVREE' &&
                              !_livraisonDirectePermise) ...[
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Text(
                                _proprietaire
                                    ? 'Après confirmation de la livraison, sélectionnez le mode de paiement encaissé pour enregistrer la vente.'
                                    : 'Le propriétaire renseigne le mode de paiement pour enregistrer la vente.',
                                textAlign: TextAlign.center,
                              ),
                            ),
                          ],
                          if (commande['statut'] == 'LIVREE' &&
                              widget.role == 'GESTIONNAIRE') ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: _actionEnCours || !peutDemanderRetour
                                  ? null
                                  : _demanderRetour,
                              icon: const Icon(Icons.assignment_return),
                              label: const Text(
                                'DEMANDER LE RETOUR DE LA VENTE',
                              ),
                            ),
                          ],
                          if (_ouverte &&
                              (_livraison == null ||
                                  _livraison?['statut'] == 'LIVREE' ||
                                  _livraisonDirectePermise)) ...[
                            const SizedBox(height: 12),
                            if (_proprietaire) ...[
                              const Text(
                                'Mode de paiement *',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 8),
                              DropdownButtonFormField<String>(
                                initialValue: _paiement,
                                decoration: const InputDecoration(
                                  labelText: 'Choisir le mode',
                                  border: OutlineInputBorder(),
                                ),
                                hint: const Text('Choisir le mode de paiement'),
                                items: const [
                                  DropdownMenuItem(
                                    value: 'ESPECES',
                                    child: Text('Espèces'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'MOMO',
                                    child: Text('Mobile Money'),
                                  ),
                                  DropdownMenuItem(
                                    value: 'ORANGE_MONEY',
                                    child: Text('Orange Money'),
                                  ),
                                ],
                                onChanged: _proprietaire && !_actionEnCours
                                    ? (value) =>
                                          setState(() => _paiement = value)
                                    : null,
                              ),
                              const SizedBox(height: 12),
                            ],
                            FilledButton(
                              onPressed: _actionEnCours || _paiement == null
                                  ? null
                                  : _livraisonDirectePermise
                                  ? _terminerDirectement
                                  : _terminer,
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF1E293B),
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                              ),
                              child: _actionEnCoursReelle
                                  ? const CircularProgressIndicator()
                                  : Text(
                                      _livraisonDirectePermise
                                          ? 'ENREGISTRER LE PAIEMENT ET LA LIVRAISON DIRECTE'
                                          : 'ENREGISTRER LE PAIEMENT ET LA LIVRAISON',
                                    ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _total(
    String label,
    Object? amount, {
    bool bold = false,
    Color? couleurMontant,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontWeight: bold ? FontWeight.w900 : null),
            ),
          ),
          Text(
            '${amount ?? 0} FCFA',
            style: TextStyle(
              fontWeight: bold ? FontWeight.w900 : null,
              color: couleurMontant,
            ),
          ),
        ],
      ),
    );
  }
}

class StatutCommandeVente extends StatelessWidget {
  const StatutCommandeVente({
    super.key,
    required this.statut,
    this.styleCarte = false,
  });

  final String statut;
  final bool styleCarte;

  @override
  Widget build(BuildContext context) {
    final couleur = switch (statut) {
      'A_VALIDER' ||
      'RETOUR_DEMANDE' ||
      'RETOUR_A_CONFIRMER' => Colors.deepOrange,
      'EN_ATTENTE' => Colors.orange.shade800,
      'VALIDEE' || 'EN_PREPARATION' => bleuC,
      'EN_LIVRAISON' => bleuC,
      'NON_LIVREE' || 'EXPIREE' => Colors.red,
      'EN_PAIEMENT' => Colors.amber.shade800,
      'LIVREE' => vertC,
      'IMPRESSION_CODE_BARRE' => Colors.purple,
      'RETOURNEE' => Colors.purple,
      'ANNULEE' || 'REJETEE' => Colors.red,
      _ => Colors.grey,
    };
    return Container(
      padding: styleCarte
          ? const EdgeInsets.symmetric(horizontal: 12, vertical: 9)
          : const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: styleCarte && statut == 'LIVREE'
            ? const Color(0xFFDBF3E2)
            : couleur.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(styleCarte ? 18 : 12),
      ),
      child: Text(
        _libelleStatut(statut),
        style: TextStyle(
          color: styleCarte && statut == 'LIVREE'
              ? const Color(0xFF14532D)
              : couleur,
          fontSize: styleCarte ? 12 : 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

String statutAfficheCommandeVente(String statut, String? livraisonStatut) {
  if (statut != 'EN_LIVRAISON' && statut != 'EN_ATTENTE') return statut;
  return switch (livraisonStatut) {
    'NON_LIVREE' => 'NON_LIVREE',
    'RETOUR_A_CONFIRMER' => 'RETOUR_A_CONFIRMER',
    'EXPIREE' => 'EXPIREE',
    'LIVREE' => 'EN_PAIEMENT',
    _ => statut,
  };
}

String _libelleStatut(String statut) => switch (statut) {
  'A_VALIDER' => 'À valider',
  'VALIDEE' => 'Validée',
  'EN_PREPARATION' => 'En préparation',
  'EN_ATTENTE' => 'En attente',
  'EN_LIVRAISON' => 'En livraison',
  'NON_LIVREE' => 'Non livrée',
  'RETOUR_A_CONFIRMER' => 'Retour des articles à confirmer',
  'EXPIREE' => 'Expirée',
  'EN_PAIEMENT' => 'En paiement',
  'LIVREE' => 'Livrée et confirmée',
  'RETOUR_DEMANDE' => 'Retour à valider',
  'IMPRESSION_CODE_BARRE' => 'Impression code-barres',
  'RETOURNEE' => 'Retournée',
  'ANNULEE' => 'Annulée',
  'REJETEE' => 'Rejetée',
  'TOUS' => 'Toutes',
  _ => statut,
};
