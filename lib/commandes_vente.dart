import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'messages_erreur.dart';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:divina_shopping/article_image.dart';
import 'package:share_plus/share_plus.dart';

import 'app.dart';
import 'cadre_liste_vide.dart';
import 'etiquettes_pdf.dart';
import 'photo_commande.dart';
import 'police_pdf.dart';
import 'prix_achat.dart';
import 'reconnaissance_photo.dart';
import 'recherche_article.dart';
import 'retraits_livraison.dart';
import 'supabase_service.dart';
import 'vendeuse.dart' show ScannerPage;

const _brouillonsActifs = bool.fromEnvironment('BROUILLONS_VENTE');
const _reconnaissanceActive = bool.fromEnvironment('RECONNAISSANCE_PHOTO');

Uint8List _marquerPhoto((Uint8List, String) arguments) =>
    photoAvecCodeBarres(arguments.$1, arguments.$2);

Map<String, Uint8List> _associerPhotos(
  (List<Uint8List>, Set<String>) arguments,
) => associerPhotosSelection(arguments.$1, arguments.$2);

Uint8List _preparerPhoto((Uint8List, String) arguments) =>
    preparerPhotoSelection(arguments.$1, arguments.$2);

class NouvelleCommandeVentePage extends StatefulWidget {
  const NouvelleCommandeVentePage({
    super.key,
    required this.role,
    this.quantitesInitiales = const {},
    this.brouillon,
    this.reconnaissancePhoto,
    this.clientInitial,
    this.publiciteId,
  });

  final String role;
  final Map<String, int> quantitesInitiales;
  final Map<String, dynamic>? brouillon;
  final ReconnaissancePhoto? reconnaissancePhoto;
  final String? clientInitial;
  final String? publiciteId;

  @override
  State<NouvelleCommandeVentePage> createState() =>
      _NouvelleCommandeVentePageState();
}

class _NouvelleCommandeVentePageState extends State<NouvelleCommandeVentePage> {
  final _formKey = GlobalKey<FormState>();
  final _clientCtrl = TextEditingController();
  final _telephoneCtrl = TextEditingController();
  final _adresseCtrl = TextEditingController();
  final _livraisonCtrl = TextEditingController(text: '0');
  final Map<String, int> _quantites = {};
  final Map<String, int> _prixUnitaires = {};
  final Map<String, String> _photosProposition = {};
  final Map<String, String> _photosSelection = {};
  final Map<String, Uint8List> _photosEnAttente = {};
  final Map<String, Uint8List> _photosOriginalesEnAttente = {};
  final Map<String, String> _photosOriginales = {};
  final Set<String> _assignees = {};
  List<Employe> _employes = [];
  bool _chargement = true;
  bool _enregistrement = false;
  bool _selectionClientConfirmee = false;
  String? _brouillonId;
  int? _versionBrouillon;
  String? _erreur;
  String? _erreurPhoto;
  String? _progressionPhoto;
  String? _modePaiementBrouillon;
  late final ReconnaissancePhoto _reconnaissance =
      widget.reconnaissancePhoto ?? ReconnaissancePhoto();

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';
  bool get _creationProprietaire =>
      (widget.brouillon?['role_creation'] ?? widget.role) == 'PROPRIETAIRE';
  bool get _prixModifiables => _proprietaire && _creationProprietaire;

  int get _sousTotal => Donnees.produits.fold<int>(0, (total, produit) {
    final prix = _creationProprietaire
        ? (_prixUnitaires[produit.code] ?? produit.prixVente)
        : produit.prixVente;
    return total + prix * (_quantites[produit.code] ?? 0);
  });

  int get _fraisLivraison => int.tryParse(_livraisonCtrl.text.trim()) ?? 0;

  @override
  void initState() {
    super.initState();
    if (widget.brouillon != null) {
      try {
        _chargerBrouillon(widget.brouillon!);
      } on FormatException catch (error) {
        _erreur = error.message.toString();
        _chargement = false;
        return;
      }
    } else {
      _quantites.addAll(widget.quantitesInitiales);
      // Pre-fill client name if provided from advertisement
      if (widget.clientInitial != null && widget.clientInitial!.isNotEmpty) {
        _clientCtrl.text = widget.clientInitial!;
      }
    }
    for (final produit in Donnees.produits) {
      if (_quantites.containsKey(produit.code)) {
        _prixUnitaires.putIfAbsent(produit.code, () => produit.prixVente);
      }
    }
    if (_prixModifiables) {
      unawaited(_chargerEmployes());
    } else {
      _chargement = false;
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
        donnees['lignes'] is! List ||
        donnees['assignees'] is! List) {
      throw const FormatException('Les données du brouillon sont invalides.');
    }
    _clientCtrl.text = donnees['client'] as String;
    _telephoneCtrl.text = donnees['telephone'] as String;
    _adresseCtrl.text = donnees['adresse'] as String;
    _livraisonCtrl.text = '${donnees['frais_livraison']}';
    _modePaiementBrouillon = donnees['mode_paiement'] as String?;
    _brouillonId = brouillon['id'] as String;
    _versionBrouillon = brouillon['version'] as int;
    _selectionClientConfirmee = donnees['selection_client_confirmee'] == true;
    for (final assignee in donnees['assignees'] as List) {
      if (assignee is! String || !_assignees.add(assignee)) {
        throw const FormatException(
          'Les affectations du brouillon sont invalides.',
        );
      }
    }
    for (final ligne in donnees['lignes'] as List) {
      if (ligne is! Map ||
          ligne['code'] is! String ||
          ligne['quantite'] is! int ||
          (ligne['quantite'] as int) <= 0 ||
          _quantites.containsKey(ligne['code']) ||
          (ligne.containsKey('photo_proposition') &&
              ligne['photo_proposition'] is! String) ||
          (ligne.containsKey('photo_selection_client') &&
              ligne['photo_selection_client'] is! String) ||
          (ligne.containsKey('photo_catalogue_source') &&
              ligne['photo_catalogue_source'] is! String) ||
          (_creationProprietaire &&
              (ligne['prix_unitaire'] is! int ||
                  (ligne['prix_unitaire'] as int) < 0))) {
        throw const FormatException(
          'Les articles du brouillon sont invalides.',
        );
      }
      final code = ligne['code'] as String;
      if (!Donnees.produits.any((produit) => produit.code == code)) {
        throw FormatException('L’article $code du brouillon est indisponible.');
      }
      _quantites[code] = ligne['quantite'] as int;
      if (ligne['photo_proposition'] case final String chemin) {
        _photosProposition[code] = chemin;
      }
      if (ligne['photo_selection_client'] case final String chemin) {
        _photosSelection[code] = chemin;
      }
      if (ligne['photo_catalogue_source'] case final String chemin) {
        _photosOriginales[code] = chemin;
      }
      if (_creationProprietaire) {
        _prixUnitaires[code] = ligne['prix_unitaire'] as int;
      }
    }
    if (_selectionClientConfirmee &&
        (_quantites.isEmpty ||
            _quantites.keys.any(
              (code) =>
                  !_photosProposition.containsKey(code) ||
                  !_photosSelection.containsKey(code),
            ))) {
      throw const FormatException(
        'Les photos confirmées du brouillon sont incomplètes.',
      );
    }
  }

  @override
  void dispose() {
    _clientCtrl.dispose();
    _telephoneCtrl.dispose();
    _adresseCtrl.dispose();
    _livraisonCtrl.dispose();
    super.dispose();
  }

  Future<void> _chargerEmployes() async {
    try {
      final employes = await Supa.getEmployes();
      if (!mounted) return;
      setState(() {
        _employes = employes
            .where(
              (employe) =>
                  employe.actif &&
                  (employe.role == 'GESTIONNAIRE' || employe.role == 'VENDEUR'),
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

  Future<void> _ajouterArticle() async {
    final article = await showModalBottomSheet<Produit>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        String? erreurScan;
        return StatefulBuilder(
          builder: (context, actualiser) => SafeArea(
            child: SizedBox(
              height: MediaQuery.sizeOf(context).height * 0.7,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text(
                    'Choisir un article',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final code = await Navigator.push<String>(
                        sheetContext,
                        MaterialPageRoute(builder: (_) => const ScannerPage()),
                      );
                      if (code == null || !sheetContext.mounted) return;
                      final articles = Donnees.produits.where(
                        (produit) => produit.code == code.trim(),
                      );
                      if (articles.isEmpty) {
                        actualiser(() {
                          erreurScan =
                              'Article introuvable pour le code $code.';
                        });
                      } else {
                        Navigator.pop(sheetContext, articles.first);
                      }
                    },
                    icon: const Icon(Icons.qr_code_scanner),
                    label: const Text('SCANNER UN ARTICLE'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final produit = await rechercherArticleParPhoto(
                        sheetContext,
                        Donnees.produits,
                      );
                      if (produit != null && sheetContext.mounted) {
                        Navigator.pop(sheetContext, produit);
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
                  if (Donnees.produits.isEmpty)
                    const CadreListeVide('Aucun article disponible.'),
                  for (final produit in Donnees.produits)
                    ListTile(
                      leading: ArticleImage(
                        chemin: produit.imageUrl,
                        code: produit.code,
                      ),
                      title: Text(produit.nom),
                      subtitle: Text(
                        'Code ${produit.code} · Stock ${produit.stock}',
                      ),
                      trailing: Text('${produit.prixVente} FCFA'),
                      onTap: () => Navigator.pop(sheetContext, produit),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (article == null || !mounted) return;
    setState(() {
      if (!_quantites.containsKey(article.code)) {
        _selectionClientConfirmee = false;
      }
      _prixUnitaires.putIfAbsent(article.code, () => article.prixVente);
      _quantites[article.code] = (_quantites[article.code] ?? 0) + 1;
    });
  }

  void _retirerArticle(String code) {
    _selectionClientConfirmee = false;
    _quantites.remove(code);
    _photosProposition.remove(code);
    _photosSelection.remove(code);
    _photosEnAttente.remove(code);
    _photosOriginalesEnAttente.remove(code);
    _photosOriginales.remove(code);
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
      _quantites.putIfAbsent(produit.code, () => 1);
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
      _selectionClientConfirmee = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Photo prête pour la commande.')),
    );
  }

  Future<void> _ajouterPhotoProposition(Produit produit) async {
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
      await _enregistrerPhotoProposition(produit, await photo.readAsBytes());
    } catch (error) {
      if (!mounted) return;
      _signalerErreurPhoto(
        'Impossible d’ajouter la photo : ${texteErreur(error)}',
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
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
      ResultatReconnaissancePhoto? resultat;
      String? erreurReconnaissance;
      if (_reconnaissanceActive) {
        setState(() => _progressionPhoto = 'Analyse de la photo…');
        try {
          resultat = await _reconnaissance.rechercher(
            contenu,
            Donnees.produits,
            progression: (termine, total) {
              if (mounted) {
                setState(
                  () => _progressionPhoto =
                      'Analyse des articles : $termine / $total',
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
      var afficherCatalogue = resultat == null || resultat.propositions.isEmpty;
      var aucuneCorrespondance = false;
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
                      !_reconnaissanceActive
                          ? 'Choisissez l’article correspondant à la photo. La reconnaissance automatique n’est pas encore disponible.'
                          : erreurReconnaissance ??
                                (resultat == null ||
                                        resultat.propositions.isEmpty
                                    ? 'Aucune proposition disponible. Choisissez manuellement l’article.'
                                    : 'Propositions expérimentales : vérifiez la photo et choisissez l’article correspondant.'),
                      style: TextStyle(
                        color:
                            _reconnaissanceActive &&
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
                  Expanded(
                    child: ListView(
                      children: [
                        if (_reconnaissanceActive &&
                            resultat != null &&
                            resultat.propositions.isNotEmpty &&
                            !afficherCatalogue) ...[
                          for (final proposition in resultat.propositions)
                            ListTile(
                              leading: ArticleImage(
                                chemin: proposition.produit.imageUrl,
                                code: proposition.produit.code,
                              ),
                              title: Text(proposition.produit.nom),
                              subtitle: Text(
                                'Code ${proposition.produit.code}',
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
      final photos = <Uint8List>[];
      for (final fichier in fichiers) {
        photos.add(await fichier.readAsBytes());
      }
      final selection = await compute(_associerPhotos, (
        photos,
        _quantites.keys.toSet(),
      ));
      final codesSansProposition = selection.keys
          .where((code) => !_photosProposition.containsKey(code))
          .toList();
      if (codesSansProposition.isNotEmpty) {
        throw FormatException(
          'Ajoutez d’abord une photo proposée pour : ${codesSansProposition.join(', ')}.',
        );
      }
      final jpeg = <String, Uint8List>{};
      for (final entree in selection.entries) {
        jpeg[entree.key] = await compute(_preparerPhoto, (
          entree.value,
          entree.key,
        ));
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
                    'Vérifiez chaque photo et son article. Les autres articles seront retirés du brouillon ; choisissez ensuite les quantités.',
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
      final chemins = <String, String>{};
      for (final entree in jpeg.entries) {
        final chemin = _cheminNouvellePhoto();
        await Supa.televerserPhotoBrouillon(
          chemin: chemin,
          contenu: entree.value,
        );
        chemins[entree.key] = chemin;
      }
      if (!mounted) return;
      setState(() {
        for (final code in _quantites.keys.toList()) {
          if (!chemins.containsKey(code)) _retirerArticle(code);
        }
        for (final code in chemins.keys) {
          _quantites[code] = 1;
        }
        _photosSelection
          ..clear()
          ..addAll(chemins);
        _selectionClientConfirmee = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Choisissez les quantités, puis enregistrez le brouillon.',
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
    final brouillon = await Supa.sauverBrouillonVente(
      id: _brouillonId,
      version: _versionBrouillon,
      donnees: {
        'client': _clientCtrl.text.trim(),
        'telephone': _telephoneCtrl.text.trim(),
        'adresse': _adresseCtrl.text.trim(),
        'frais_livraison': _fraisLivraison,
        'mode_paiement': _modePaiementBrouillon,
        'publicite_id': widget.publiciteId,
        'assignees': _creationProprietaire ? _assignees.toList() : <String>[],
        'lignes': _quantites.entries
            .map(
              (entry) => {
                'code': entry.key,
                'quantite': entry.value,
                if (_creationProprietaire)
                  'prix_unitaire': _prixUnitaires[entry.key]!,
                if (_photosProposition[entry.key] case final String chemin)
                  'photo_proposition': chemin,
                if (_photosSelection[entry.key] case final String chemin)
                  'photo_selection_client': chemin,
                if (_photosOriginales[entry.key] case final String chemin)
                  'photo_catalogue_source': chemin,
              },
            )
            .toList(),
        'selection_client_confirmee': _selectionClientConfirmee,
      },
    );
    if (brouillon['id'] is! String ||
        brouillon['version'] is! int ||
        (_brouillonId != null && brouillon['id'] != _brouillonId) ||
        (_versionBrouillon != null &&
            (brouillon['version'] as int) <= _versionBrouillon!)) {
      throw StateError(
        'Réponse de sauvegarde invalide. Actualisez le brouillon.',
      );
    }
    _brouillonId = brouillon['id'] as String;
    _versionBrouillon = brouillon['version'] as int;
    return brouillon;
  }

  Future<void> _sauverBrouillon() async {
    if (!_formKey.currentState!.validate()) return;
    if (_quantites.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ajoutez un article au brouillon.')),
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
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Brouillon ${brouillon['reference']} enregistré.'),
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            brouillonEnregistre
                ? 'Brouillon enregistré, mais les photos ne sont pas toutes confirmées : ${texteErreur(error)}. Vérifiez le brouillon avant de réessayer.'
                : 'Enregistrement non confirmé : ${texteErreur(error)}. Vérifiez et actualisez la liste des brouillons avant de réessayer.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  Future<void> _soumettreBrouillon() async {
    if (!_formKey.currentState!.validate()) return;
    if (_quantites.isEmpty) {
      _signalerErreurPhoto('Ajoutez un article avant de soumettre.');
      return;
    }
    if (_creationProprietaire && _assignees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Affectez le suivi à un employé.')),
      );
      return;
    }
    if (_modePaiementBrouillon == null) {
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
              for (final produit in Donnees.produits)
                if (_quantites.containsKey(produit.code))
                  Text(
                    '${produit.nom} · ${produit.code} × ${_quantites[produit.code]}',
                  ),
              const SizedBox(height: 8),
              Text('Total : ${_sousTotal + _fraisLivraison} FCFA'),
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
      await _sauvegarderBrouillon();
      sauvegardeReussie = true;
      if (!mounted) return;
      final photos = await _preparerPhotosCatalogue();
      final commande = await Supa.soumettreBrouillonVente(
        id: _brouillonId!,
        version: _versionBrouillon!,
        photos: photos,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            commande['statut'] == 'EN_ATTENTE'
                ? 'Commande ${commande['reference']} créée et proposée pour livraison.'
                : 'Commande ${commande['reference']} soumise pour validation.',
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
            sauvegardeReussie
                ? 'Soumission non confirmée : ${texteErreur(error)}. Vérifiez la liste des commandes avant de réessayer.'
                : 'Enregistrement non confirmé : ${texteErreur(error)}. Vérifiez et actualisez la liste des brouillons avant de réessayer.',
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
        final uri = Uri.tryParse(photo.chemin);
        final Uint8List existante;
        if (uri != null && uri.hasScheme) {
          if (uri.scheme != 'http' && uri.scheme != 'https') {
            throw const FormatException('Adresse de photo invalide.');
          }
          final reponse = await http
              .get(uri)
              .timeout(const Duration(seconds: 30));
          if (reponse.statusCode != 200) {
            throw StateError(
              'Photo du catalogue indisponible : HTTP ${reponse.statusCode}.',
            );
          }
          existante = reponse.bodyBytes;
        } else {
          existante = await Supa.telechargerImage(photo.chemin);
        }
        if (await compute(photosCatalogueSemblables, (contenu, existante))) {
          semblable = true;
          break;
        }
      }
      if (semblable) continue;
      final aleatoire = math.Random.secure();
      final identifiant = List.generate(
        16,
        (_) => aleatoire.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      final chemin = 'articles/commandes/$utilisateur/$identifiant.jpg';
      await Supa.televerserImage(
        chemin: chemin,
        contenu: contenu,
        typeContenu: 'image/jpeg',
      );
      photos.add({
        'code': code,
        'chemin': chemin,
        'empreinte': sha256.convert(contenu).toString(),
      });
    }
    return photos;
  }

  Future<void> _enregistrer() async {
    if (!_formKey.currentState!.validate()) return;
    if (_quantites.isEmpty || (_proprietaire && _assignees.isEmpty)) {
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
      final photos = await _preparerPhotosCatalogue();
      final commande = await Supa.creerCommandeVente(
        nomClient: _clientCtrl.text.trim(),
        telephone: _telephoneCtrl.text.trim(),
        adresse: _adresseCtrl.text.trim(),
        fraisLivraison: _fraisLivraison,
        lignes: _quantites.entries
            .map(
              (entry) => {
                'code': entry.key,
                'quantite': entry.value,
                if (_proprietaire) 'prix_unitaire': _prixUnitaires[entry.key]!,
              },
            )
            .toList(),
        assignees: _proprietaire ? _assignees.toList() : const [],
        photos: photos,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            commande['statut'] == 'EN_ATTENTE'
                ? 'Commande ${commande['reference']} créée et proposée aux livreurs actifs.'
                : 'Commande ${commande['reference']} soumise pour validation.',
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
    final produitsChoisis = Donnees.produits
        .where((produit) => _quantites.containsKey(produit.code))
        .toList();
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: Text(
          widget.brouillon == null
              ? 'NOUVELLE COMMANDE DE VENTE'
              : 'MODIFIER LE BROUILLON',
        ),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: [
          if (_brouillonsActifs) _NotificationBrouillons(role: widget.role),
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
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Form(
                  key: _formKey,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      TextFormField(
                        controller: _clientCtrl,
                        enabled: !_enregistrement,
                        decoration: const InputDecoration(
                          labelText: 'Nom du client *',
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'Le nom du client est obligatoire'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _telephoneCtrl,
                        enabled: !_enregistrement,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Téléphone',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _adresseCtrl,
                        enabled: !_enregistrement,
                        decoration: const InputDecoration(
                          labelText: 'Adresse de livraison *',
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'L’adresse de livraison est obligatoire'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<String>(
                        initialValue: _modePaiementBrouillon,
                        decoration: const InputDecoration(
                          labelText: 'Mode de paiement *',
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
                        onChanged: (value) =>
                            setState(() => _modePaiementBrouillon = value),
                        validator: (value) =>
                            value == null || value.isEmpty
                            ? 'Le mode de paiement est obligatoire'
                            : null,
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _creationProprietaire
                                  ? 'Articles et prix de cette commande'
                                  : 'Articles au prix par défaut',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 17,
                              ),
                            ),
                          ),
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
                      for (final produit in produitsChoisis)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              children: [
                                ArticleImage(
                                  chemin: produit.imageUrl,
                                  code: produit.code,
                                  taille: 52,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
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
                                      if (_prixModifiables)
                                        SizedBox(
                                          width: 150,
                                          child: TextFormField(
                                            key: ValueKey(produit.code),
                                            enabled: !_enregistrement,
                                            initialValue:
                                                '${_prixUnitaires[produit.code] ?? produit.prixVente}',
                                            keyboardType: TextInputType.number,
                                            decoration: const InputDecoration(
                                              labelText: 'Prix de vente',
                                              suffixText: 'FCFA',
                                            ),
                                            onChanged: (value) {
                                              final prix = int.tryParse(
                                                value.trim(),
                                              );
                                              if (prix != null && prix >= 0) {
                                                setState(
                                                  () =>
                                                      _prixUnitaires[produit
                                                              .code] =
                                                          prix,
                                                );
                                              }
                                            },
                                            validator: (value) {
                                              final prix = int.tryParse(
                                                value?.trim() ?? '',
                                              );
                                              return prix == null || prix < 0
                                                  ? 'Prix invalide'
                                                  : null;
                                            },
                                          ),
                                        )
                                      else
                                        Text(
                                          _creationProprietaire
                                              ? 'Prix : ${_prixUnitaires[produit.code]} FCFA'
                                              : 'Prix par défaut : ${produit.prixVente} FCFA',
                                        ),
                                      Text(
                                        'Quantité : ${_quantites[produit.code]}',
                                      ),
                                      if (_proprietaire)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 6),
                                          child: Column(
                                            crossAxisAlignment: CrossAxisAlignment.start,
                                            children: [
                                              if (produit.fournisseur?.isNotEmpty ?? false)
                                                Padding(
                                                  padding: const EdgeInsets.only(bottom: 6),
                                                  child: Container(
                                                    padding: const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 4,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: Colors.purple.shade50,
                                                      borderRadius:
                                                          BorderRadius.circular(4),
                                                      border: Border.all(
                                                        color: Colors.purple.shade200,
                                                      ),
                                                    ),
                                                    child: Text(
                                                      'Fournisseur : ${produit.fournisseur}',
                                                      style: TextStyle(
                                                        fontSize: 12,
                                                        color: Colors.purple.shade800,
                                                        fontWeight: FontWeight.w600,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                  horizontal: 8,
                                                  vertical: 4,
                                                ),
                                                decoration: BoxDecoration(
                                                  color: Colors.blue.shade50,
                                                  borderRadius:
                                                      BorderRadius.circular(4),
                                                  border: Border.all(
                                                    color: Colors.blue.shade200,
                                                  ),
                                                ),
                                                child: Text(
                                                  'Prix achat : ${prixAchatAffiche(produit)}',
                                                  style: TextStyle(
                                                    fontSize: 12,
                                                    color: Colors.blue.shade800,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      if (widget.brouillon != null) ...[
                                        TextButton.icon(
                                          onPressed: _enregistrement
                                              ? null
                                              : () => _ajouterPhotoProposition(
                                                  produit,
                                                ),
                                          icon: const Icon(
                                            Icons.add_a_photo_outlined,
                                          ),
                                          label: Text(
                                            _photosProposition.containsKey(
                                                  produit.code,
                                                )
                                                ? 'Changer la photo proposée'
                                                : 'Ajouter une photo proposée',
                                          ),
                                        ),
                                        if (_photosSelection.containsKey(
                                          produit.code,
                                        ))
                                          const Text('Photo client importée'),
                                      ] else if (_photosEnAttente.containsKey(
                                            produit.code,
                                          ) ||
                                          _photosProposition.containsKey(
                                            produit.code,
                                          ))
                                        const Text('Photo prête à enregistrer'),
                                    ],
                                  ),
                                ),
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Ajouter une unité',
                                      onPressed: _enregistrement
                                          ? null
                                          : () => setState(
                                              () => _quantites[produit.code] =
                                                  _quantites[produit.code]! + 1,
                                            ),
                                      icon: const Icon(
                                        Icons.add_circle_outline,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Retirer une unité',
                                      onPressed: _enregistrement
                                          ? null
                                          : () => setState(() {
                                              final quantite =
                                                  _quantites[produit.code]!;
                                              if (quantite == 1) {
                                                _retirerArticle(produit.code);
                                              } else {
                                                _quantites[produit.code] =
                                                    quantite - 1;
                                              }
                                            }),
                                      icon: const Icon(
                                        Icons.remove_circle_outline,
                                      ),
                                    ),
                                  ],
                                ),
                                IconButton(
                                  tooltip: 'Supprimer l’article',
                                  onPressed: _enregistrement
                                      ? null
                                      : () => setState(
                                          () => _retirerArticle(produit.code),
                                        ),
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                          ),
                        ),
                      if (widget.brouillon != null ||
                          (_brouillonsActifs && _reconnaissanceActive)) ...[
                        if (_progressionPhoto != null) Text(_progressionPhoto!),
                        OutlinedButton.icon(
                          onPressed: _enregistrement
                              ? null
                              : _ajouterArticleDepuisPhoto,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          label: const Text(
                            'AJOUTER UN ARTICLE DEPUIS UNE PHOTO',
                          ),
                        ),
                      ],
                      if (widget.brouillon != null) ...[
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
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _livraisonCtrl,
                        enabled: !_enregistrement,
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
                      Card(
                        color: const Color(0xFFF0ECFF),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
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
                      ),
                      if (_prixModifiables) ...[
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
                        for (final employe in _employes)
                          CheckboxListTile(
                            value: _assignees.contains(employe.id),
                            title: Text('${employe.prenom} ${employe.nom}'),
                            subtitle: Text(employe.role),
                            onChanged: _enregistrement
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
                            'Une offre reste disponible pendant 1 heure. Les livreurs peuvent accepter de 8 h à 14 h, heure du Cameroun. Après acceptation, le retrait doit être confirmé dans les 2 heures, puis la livraison effectuée en 4 heures.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ] else if (!_creationProprietaire)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            'Le prix et les frais seront validés avant de proposer la livraison aux livreurs actifs.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      const SizedBox(height: 20),
                      if (_brouillonsActifs || widget.brouillon != null) ...[
                        OutlinedButton.icon(
                          onPressed: _enregistrement ? null : _sauverBrouillon,
                          icon: const Icon(Icons.save_outlined),
                          label: const Text('ENREGISTRER EN BROUILLON'),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (widget.brouillon == null)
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
                          onPressed: _enregistrement
                              ? null
                              : _soumettreBrouillon,
                          child: const Text('SOUMETTRE LA COMMANDE'),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _ligneTotal(String libelle, int montant, {bool gras = false}) {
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
            '$montant FCFA',
            style: TextStyle(fontWeight: gras ? FontWeight.w900 : null),
          ),
        ],
      ),
    );
  }
}

class CommandesVentePage extends StatefulWidget {
  const CommandesVentePage({super.key, required this.role});

  final String role;

  @override
  State<CommandesVentePage> createState() => _CommandesVentePageState();
}

String dateHeureCommandeVente(Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (date == null) return '';
  String deux(int n) => n.toString().padLeft(2, '0');
  return '${deux(date.day)}/${deux(date.month)}/${date.year} '
      'à ${deux(date.hour)}:${deux(date.minute)}';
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
  try {
    final suivis = await Supa.getSuiviCommandesVente();
    return {for (final s in suivis) s['commande_id'].toString(): s};
  } catch (error) {
    debugPrint('Suivi des commandes indisponible : $error');
    return {};
  }
}

class _CommandesVentePageState extends State<CommandesVentePage> {
  List<Map<String, dynamic>> _commandes = [];
  Map<String, Map<String, dynamic>> _suivis = {};
  bool _chargement = true;
  String? _erreur;
  String _filtre = 'TOUS';
  int? _nombreBrouillons;
  bool _erreurNombreBrouillons = false;
  int _requeteBrouillons = 0;
  Timer? _timerBrouillons;

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
    if (_brouillonsActifs) {
      _timerBrouillons = Timer.periodic(
        const Duration(minutes: 1),
        (_) => unawaited(_chargerNombreBrouillons()),
      );
    }
  }

  @override
  void dispose() {
    _timerBrouillons?.cancel();
    super.dispose();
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
      final suivis = await _chargerSuivis();
      if (!mounted) return;
      setState(() {
        _commandes = commandes;
        _suivis = suivis;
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
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            DetailCommandeVentePage(commande: commande, role: widget.role),
      ),
    );
    if (mounted) await _charger();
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

  Future<void> _ouvrirBrouillons() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => BrouillonsVentePage(role: widget.role)),
    );
    if (mounted) await _charger();
  }

  @override
  Widget build(BuildContext context) {
    String statutAffiche(Map<String, dynamic> commande) =>
        statutAfficheCommandeVente(
          commande['statut'].toString(),
          _suivis[commande['id'].toString()]?['livraison_statut']?.toString(),
        );
    final commandesFiltrees = _filtre == 'TOUS'
        ? _commandes
        : _commandes
              .where((commande) => statutAffiche(commande) == _filtre)
              .toList();
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('COMMANDES DE VENTE'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Retraits à confirmer',
            icon: const Icon(Icons.inventory_2_outlined),
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(builder: (_) => const RetraitsLivraisonPage()),
            ),
          ),
          if (_brouillonsActifs)
            IconButton(
              tooltip: _erreurNombreBrouillons
                  ? 'Brouillons : nombre indisponible'
                  : 'Brouillons',
              icon: Badge(
                backgroundColor: Colors.red,
                isLabelVisible:
                    _erreurNombreBrouillons || (_nombreBrouillons ?? 0) > 0,
                label: Text(
                  _erreurNombreBrouillons ? '!' : '$_nombreBrouillons',
                ),
                child: const Icon(Icons.drafts_outlined),
              ),
              onPressed: _ouvrirBrouillons,
            ),
        ],
      ),
      floatingActionButton: _proprietaire
          ? FloatingActionButton.extended(
              onPressed: _nouvelleCommande,
              icon: const Icon(Icons.add_shopping_cart),
              label: const Text('NOUVELLE COMMANDE'),
            )
          : null,
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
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
              child: Scrollbar(
                thumbVisibility: true,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  children: [
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final filtre in const [
                          'TOUS',
                          'A_VALIDER',
                          'EN_ATTENTE',
                          'EN_LIVRAISON',
                          'NON_LIVREE',
                          'EN_PAIEMENT',
                          'LIVREE',
                          'RETOUR_DEMANDE',
                          'IMPRESSION_CODE_BARRE',
                          'ANNULEE',
                        ])
                          ChoiceChip(
                            label: Text(_libelleStatut(filtre)),
                            selected: _filtre == filtre,
                            onSelected: (_) => setState(() => _filtre = filtre),
                          ),
                      ],
                    ),
                    if (commandesFiltrees.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 16),
                        child: CadreListeVide('Aucune commande de livraison.'),
                      ),
                    for (final commande in commandesFiltrees)
                      Card(
                        child: ListTile(
                          onTap: () => _ouvrirCommande(commande),
                          title: Text(
                            '${commande['reference']} · ${commande['client']}',
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${commande['adresse_livraison']}'),
                              Container(
                                margin: const EdgeInsets.symmetric(vertical: 6),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.pink.shade50,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: Colors.pink.shade200,
                                  ),
                                ),
                                child: Text(
                                  'Total : ${commande['total']} FCFA',
                                  style: TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w900,
                                    color: Colors.pink.shade800,
                                  ),
                                ),
                              ),
                              ..._lignesSuiviCommande(
                                _suivis[commande['id'].toString()],
                              ).map(Text.new),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // Afficher le statut UNIQUEMENT dans la liste
                              StatutCommandeVente(
                                statut: statutAffiche(commande),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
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
    tooltip: _erreur ? 'Brouillons : nombre indisponible' : 'Brouillons',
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
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            NouvelleCommandeVentePage(role: widget.role, brouillon: brouillon),
      ),
    );
    if (mounted) setState(_actualiser);
  }

  Future<void> _supprimer(Map<String, dynamic> brouillon) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer le brouillon ?'),
        content: Text(
          'Le brouillon ${brouillon['reference']} et ses photos seront supprimés. '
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
      ).showSnackBar(const SnackBar(content: Text('Brouillon supprimé.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Suppression non confirmée : ${texteErreur(error)}. Actualisez et réessayez.',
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
      if (donnees is! Map ||
          donnees['lignes'] is! List ||
          (donnees['lignes'] as List).isEmpty) {
        throw const FormatException('Le brouillon ne contient aucun article.');
      }
      final fichiers = <XFile>[];
      final noms = <String>[];
      for (final ligne in donnees['lignes'] as List) {
        if (ligne is! Map ||
            ligne['code'] is! String ||
            ligne['photo_proposition'] is! String) {
          throw const FormatException(
            'Ajoutez et enregistrez une photo pour chaque article.',
          );
        }
        final bytes = await Supa.telechargerPhotoBrouillon(
          ligne['photo_proposition'] as String,
        );
        fichiers.add(XFile.fromData(bytes, mimeType: 'image/jpeg'));
        noms.add('article_${fichiers.length}.jpg');
      }
      if (!mounted) return;
      final confirme = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Partager les photos'),
          content: Text(
            '${fichiers.length} photo(s) du brouillon ${actuel['reference']} sont prêtes. Choisissez WhatsApp dans le menu ; sur le Web, elles peuvent être téléchargées.',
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
      await SharePlus.instance.share(
        ShareParams(
          title: 'Photos de la commande ${actuel['reference']}',
          files: fichiers,
          fileNameOverrides: noms,
          sharePositionOrigin: origine,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de partager les photos : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _partageEnCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('BROUILLONS DE VENTE'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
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
                'Impossible de charger les brouillons : ${snapshot.error}',
              ),
            );
          }
          final brouillons = snapshot.requireData;
          if (brouillons.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topCenter,
                child: CadreListeVide('Aucun brouillon de vente.'),
              ),
            );
          }
          return ListView.builder(
            itemCount: brouillons.length,
            itemBuilder: (context, index) {
              final brouillon = brouillons[index];
              final donnees = brouillon['donnees'];
              final client = donnees is Map ? donnees['client'] : null;
              final suppression = brouillon['suppression_en_cours'] == true;
              final peutSupprimer = {
                'PROPRIETAIRE',
                'GESTIONNAIRE',
                'VENDEUR',
              }.contains(widget.role);
              return Card(
                child: ListTile(
                  title: Text('${brouillon['reference']} · ${client ?? ''}'),
                  subtitle: Text(
                    suppression
                        ? 'Suppression incomplète : réessayez.'
                        : 'Modifié le ${dateHeureCommandeVente(brouillon['modifie_le'])}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Partager les photos',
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
                          tooltip: 'Supprimer le brouillon',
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
  List<Employe> _employes = [];
  List<Map<String, dynamic>> _livreurs = [];
  Map<String, dynamic>? _livraison;
  Map<String, dynamic>? _suivi;
  String? _monId;
  final Map<String, TextEditingController> _prixControllers = {};
  final Set<String> _assignees = {};
  bool _chargement = true;
  bool _actionEnCours = false;
  bool _livraisonDirectePermise = false;
  String? _paiement;
  int? _fraisModifies;
  int? _totalModifie;

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';
  bool get _attenteValidation => widget.commande['statut'] == 'A_VALIDER';
  bool get _retourDemande => widget.commande['statut'] == 'RETOUR_DEMANDE';
  bool get _impressionRetour =>
      widget.commande['statut'] == 'IMPRESSION_CODE_BARRE';
  bool get _ouverte =>
      widget.commande['statut'] == 'EN_ATTENTE' ||
      widget.commande['statut'] == 'EN_LIVRAISON';
  @override
  void initState() {
    super.initState();
    unawaited(_chargerLignes());
  }

  @override
  void dispose() {
    for (final controller in _prixControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _chargerLignes() async {
    try {
      final lignes = await Supa.getLignesCommandeVente(
        widget.commande['id'].toString(),
        inclurePhotosBrouillon: _brouillonsActifs,
      );
      final employes = _proprietaire && (_attenteValidation || _ouverte)
          ? await Supa.getEmployes()
          : <Employe>[];
      final livreurs = widget.role != 'LIVREUR' && _ouverte
          ? await Supa.getLivreursActifs()
          : <Map<String, dynamic>>[];
      final livraison = await Supa.getLivraisonCommandeVente(
        widget.commande['id'].toString(),
      );
      final livraisonDirectePermise =
          _ouverte &&
              (livraison?['statut'] == 'A_ACCEPTER' ||
                  livraison?['statut'] == 'EXPIREE') &&
              livraison?['livreur_id'] == null
          ? await Supa.peutLivrerDirectement(widget.commande['id'].toString())
          : false;
      final suivis = await _chargerSuivis();
      final moi = await Supa.getEmployeConnecte();
      if (!mounted) return;
      setState(() {
        _lignes = lignes;
        _employes = employes
            .where(
              (employe) =>
                  employe.actif &&
                  (employe.role == 'GESTIONNAIRE' || employe.role == 'VENDEUR'),
            )
            .toList();
        if (_attenteValidation && _assignees.isEmpty) {
          final createur = widget.commande['cree_par']?.toString();
          if (_employes.any((employe) => employe.id == createur)) {
            _assignees.add(createur!);
          }
        }
        _livraison = livraison;
        _livreurs = livreurs;
        _livraisonDirectePermise = livraisonDirectePermise;
        _suivi = suivis[widget.commande['id'].toString()];
        _monId = moi?.id;
        for (final ligne in lignes) {
          final id = ligne['id'].toString();
          _prixControllers.putIfAbsent(
            id,
            () =>
                TextEditingController(text: ligne['prix_unitaire'].toString()),
          );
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

  Future<void> _ajouterArticleACommande() async {
    final articles = Donnees.produits;
    if (!mounted || articles.isEmpty) return;

    final produit = await scannerArticleCatalogue(context, articles);
    if (produit == null || !mounted) return;

    setState(() {
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      final devise = produit.localisationFournisseur == 'ETRANGER' ? 'USD' : 'FCFA';
      _lignes.add({
        'id': id,
        'code': produit.code,
        'produit': produit.nom,
        'quantite': 1,
        'prix_unitaire': produit.prixVente,
        'prix_achat': produit.prixAchat,
        'devise_achat': devise,
        'fournisseur': produit.fournisseur,
        'image_produit_url': produit.imageUrl,
      });
      _prixControllers[id] = TextEditingController(
        text: produit.prixVente.toString(),
      );
    });
  }

  Future<void> _rejeterCommande() async {
    final motifCtrl = TextEditingController();
    final rejet = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Rejeter la commande'),
        content: TextField(
          controller: motifCtrl,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Raison du rejet *',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: motifCtrl.text.trim().isEmpty
                ? null
                : () => Navigator.pop(dialogContext, true),
            child: const Text('REJETER'),
          ),
        ],
      ),
    );
    
    if (rejet != true || !mounted) {
      motifCtrl.dispose();
      return;
    }
    
    final motif = motifCtrl.text.trim();
    motifCtrl.dispose();
    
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
    if (frais == null || frais < 0 || _assignees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Vérifiez le coût de livraison et attribuez le suivi à un employé.',
          ),
        ),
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
      lignesAvecPrix.add({'id': ligne['id'].toString(), 'prix_unitaire': prix});
    }
    setState(() => _actionEnCours = true);
    try {
      // First, sync any line modifications
      await Supa.modifierLignesCommandeAValider(
        commandeId: widget.commande['id'].toString(),
        lignes: _lignes,
      );
      
      // Then validate the order
      await Supa.validerCommandeVente(
        commandeId: widget.commande['id'].toString(),
        fraisLivraison: frais,
        lignes: lignesAvecPrix,
        assignees: _assignees.toList(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Commande validée et proposée aux livreurs actifs.'),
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

  Map<String, dynamic> _creerBrouillonDepuisCommande() {
    return {
      'donnees': {
        'client': widget.commande['client'] ?? '',
        'telephone': widget.commande['client_telephone'] ?? '',
        'adresse': widget.commande['adresse_livraison'] ?? '',
        'frais_livraison': widget.commande['frais_livraison'] ?? 0,
        'lignes': _lignes.map((ligne) {
          return {
            'code': ligne['code'],
            'quantite': ligne['quantite'],
            'prix_unitaire': ligne['prix_unitaire'] ?? ligne['prix'],
          };
        }).toList(),
        'assignees': _assignees.toList(),
      },
    };
  }

  Future<void> _modifierCommande() async {
    final brouillon = _creerBrouillonDepuisCommande();
    final commandeId = widget.commande['id'].toString();
    
    if (!mounted) return;
    final resultat = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (context) => NouvelleCommandeVentePage(
          role: widget.role,
          brouillon: brouillon,
        ),
      ),
    );
    
    if (resultat == true && mounted) {
      await Supa.supprimerCommandeVente(commandeId);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Commande modifiée et l\'ancienne supprimée.'),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    }
  }

  Future<void> _modifierFraisLivraison() async {
    final fraisActuels = _fraisModifies ?? widget.commande['frais_livraison'] ?? 0;
    final fraisCtrl = TextEditingController(text: fraisActuels.toString());
    
    final nouveauxFrais = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Modifier les frais de livraison'),
        content: TextField(
          controller: fraisCtrl,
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
              final frais = int.tryParse(fraisCtrl.text.trim());
              if (frais == null || frais < 0) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Entrez un montant valide.'),
                  ),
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
    
    fraisCtrl.dispose();
    if (nouveauxFrais == null) return;
    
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
      widget.role != 'LIVREUR' &&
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
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Annuler la commande ?'),
        content: const Text(
          'La commande non livrée sera annulée. Le stock n’a pas été sorti : les articles restent disponibles.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('RETOUR'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('ANNULER LA COMMANDE'),
          ),
        ],
      ),
    );
    if (confirme != true) return;
    setState(() => _actionEnCours = true);
    try {
      await Supa.annulerCommandeVenteNonLivree(
        widget.commande['id'].toString(),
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
                  for (final ligne in _lignes)
                    Padding(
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
                                  style: const TextStyle(fontWeight: FontWeight.bold),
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
                                apercus[ligne['id'].toString()] =
                                    await photo.readAsBytes();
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
        const SnackBar(
          content: Text('Demande de retour soumise pour validation.'),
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
            'Étiquettes imprimées, stock réintégré et vente annulée.',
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

  @override
  Widget build(BuildContext context) {
    final commande = widget.commande;
    final livraisonConfirmee = commande['statut'] == 'LIVREE' || 
        (_livraison?['statut'] == 'LIVREE_CONFIRMEE');
    
    // Check if return button should be enabled (within 2 days of delivery)
    bool peutDemanderRetour = false;
    if (commande['statut'] == 'LIVREE' && widget.role == 'PROPRIETAIRE') {
      final deliveryDate = _suivi?['livree_le'];
      if (deliveryDate != null) {
        final delivery = DateTime.tryParse(deliveryDate.toString());
        if (delivery != null) {
          final now = DateTime.now();
          final daysDiff = now.difference(delivery).inDays;
          peutDemanderRetour = daysDiff < 2; // Can request return within 2 days
        }
      } else {
        peutDemanderRetour = true; // If no delivery date, allow
      }
    }

    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: Text(commande['reference'].toString()),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: [
          // Hide menu entirely if confirmed delivery and not proprietaire
          if (!(livraisonConfirmee && widget.role != 'PROPRIETAIRE'))
            PopupMenuButton(
              itemBuilder: (BuildContext context) => [
                // Bouton Modifier - visible pour propriétaire si commande EN_ATTENTE
                if (commande['statut'] == 'EN_ATTENTE' &&
                    widget.role == 'PROPRIETAIRE')
                  PopupMenuItem(
                    child: const Text('Modifier'),
                    onTap: () {
                      if (!_actionEnCours) {
                        _modifierCommande();
                      }
                    },
                  ),
                // Bouton Retour - visible si LIVREE et propriétaire, within 2 days
                if (commande['statut'] == 'LIVREE' &&
                    widget.role == 'PROPRIETAIRE' &&
                    peutDemanderRetour)
                  PopupMenuItem(
                    child: const Text('Demander le retour'),
                    onTap: () {
                      if (!_actionEnCours) {
                        _demanderRetour();
                      }
                    },
                  ),
                // Bouton Supprimer - visible pour propriétaire si EN_ATTENTE
                //                     visible pour gestionnaire si EN_ATTENTE uniquement
                if (commande['statut'] == 'EN_ATTENTE' &&
                    (widget.role == 'PROPRIETAIRE' ||
                        widget.role == 'GESTIONNAIRE'))
                  PopupMenuItem(
                    child: const Text('Supprimer', style: TextStyle(color: Colors.red)),
                    onTap: () {
                      if (!_actionEnCours) {
                        _supprimerCommande();
                      }
                    },
                  ),
              ],
            ),
        ],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : ListView(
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
                        if ((commande['client_telephone'] ?? '')
                            .toString()
                            .isNotEmpty)
                          Text('Téléphone : ${commande['client_telephone']}'),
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
                          Text('Annulée le : ${commande['annulee_le']}'),
                        _total('Marchandise', commande['montant_marchandise']),
                        _total(
                          'Livraison',
                          _fraisModifies ?? commande['frais_livraison'],
                        ),
                        _total(
                          'TOTAL',
                          _totalModifie ?? commande['total'],
                          bold: true,
                        ),
                        if (_proprietaire && (_attenteValidation || _ouverte))
                          OutlinedButton.icon(
                            onPressed: _actionEnCours
                                ? null
                                : _modifierFraisLivraison,
                            icon: const Icon(Icons.edit_outlined),
                            label: const Text('MODIFIER LE COÛT DE LIVRAISON'),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                for (final ligne in _lignes)
                  Card(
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
                                    Text('Code-barres : ${ligne['code']}'),
                                    Text('Quantité : ${ligne['quantite']}'),
                                    if (_attenteValidation && _proprietaire)
                                      TextFormField(
                                        controller:
                                            _prixControllers[ligne['id']
                                                .toString()],
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          labelText: 'Prix de vente validé',
                                          suffixText: 'FCFA',
                                        ),
                                        validator: (value) {
                                          final prix = int.tryParse(
                                            value?.trim() ?? '',
                                          );
                                          return prix == null || prix < 0
                                              ? 'Prix invalide'
                                              : null;
                                        },
                                      )
                                    else
                                      Text(
                                        'Prix de vente : ${ligne['prix_unitaire']} FCFA',
                                      ),
                                  ],
                                ),
                              ),
                              if (_attenteValidation && _proprietaire)
                                IconButton(
                                  icon: const Icon(Icons.delete_outlined),
                                  color: rougeC,
                                  onPressed: _actionEnCours ? null : () {
                                    setState(() {
                                      _lignes.removeWhere((l) => l['id'] == ligne['id']);
                                      _prixControllers.remove(ligne['id'].toString());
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
                if (_attenteValidation && _proprietaire) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _actionEnCours ? null : _ajouterArticleACommande,
                    icon: const Icon(Icons.add),
                    label: const Text('AJOUTER UN ARTICLE'),
                  ),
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
                      onChanged: (value) => setState(() {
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
                      'Après validation, l’offre reste disponible pendant 1 heure. Les livreurs peuvent accepter de 8 h à 14 h, heure du Cameroun. Après acceptation, le retrait doit être confirmé dans les 2 heures, puis la livraison effectuée en 4 heures.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  FilledButton(
                    onPressed: _actionEnCours ? null : _validerCommande,
                    child: Text(
                      _actionEnCours
                          ? 'VALIDATION...'
                          : 'VALIDER ET ENVOYER POUR LIVRAISON',
                    ),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: _actionEnCours ? null : _rejeterCommande,
                    child: const Text('REJETER LA COMMANDE'),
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
                if (_impressionRetour && !_proprietaire) ...[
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
                  OutlinedButton.icon(
                    onPressed: _actionEnCours
                        ? null
                        : _annulerCommandeNonLivree,
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('ANNULER LA COMMANDE'),
                  ),
                  if (_proprietaire)
                    OutlinedButton.icon(
                      onPressed: _actionEnCours ? null : _supprimerCommande,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('SUPPRIMER LE BON'),
                    ),
                ],
                if (_peutGererEnvoiLivreur) ...[
                  const SizedBox(height: 12),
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
                  if (_livraison?['livrer_avant'] == null)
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
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Après confirmation de la livraison, sélectionnez le mode de paiement encaissé pour enregistrer la vente.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
                if (commande['statut'] == 'LIVREE' && !_proprietaire) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    // Grisé: le système n'accepte pas de retour une fois livrée.
                    onPressed:
                        (_actionEnCours || commande['statut'] == 'LIVREE')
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
                    onChanged: (value) => setState(() => _paiement = value),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _actionEnCours || _paiement == null
                        ? null
                        : _livraisonDirectePermise
                        ? _terminerDirectement
                        : _terminer,
                    style: FilledButton.styleFrom(
                      backgroundColor: vertC,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: _actionEnCours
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
    );
  }

  Widget _total(String label, Object? amount, {bool bold = false}) {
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
            style: TextStyle(fontWeight: bold ? FontWeight.w900 : null),
          ),
        ],
      ),
    );
  }
}

class StatutCommandeVente extends StatelessWidget {
  const StatutCommandeVente({super.key, required this.statut});

  final String statut;

  @override
  Widget build(BuildContext context) {
    final couleur = switch (statut) {
      'A_VALIDER' ||
      'RETOUR_DEMANDE' ||
      'RETOUR_A_CONFIRMER' => Colors.deepOrange,
      'EN_ATTENTE' => Colors.orange.shade800,
      'EN_LIVRAISON' => bleuC,
      'NON_LIVREE' || 'EXPIREE' => Colors.red,
      'EN_PAIEMENT' => Colors.amber.shade800,
      'LIVREE' => vertC,
      'IMPRESSION_CODE_BARRE' => Colors.purple,
      'ANNULEE' => Colors.red,
      _ => Colors.grey,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: couleur.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        _libelleStatut(statut),
        style: TextStyle(
          color: couleur,
          fontSize: 11,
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
  'EN_ATTENTE' => 'En attente',
  'EN_LIVRAISON' => 'En livraison',
  'NON_LIVREE' => 'Non livrée',
  'RETOUR_A_CONFIRMER' => 'Retour des articles à confirmer',
  'EXPIREE' => 'Expirée',
  'EN_PAIEMENT' => 'En paiement',
  'LIVREE' => 'Livrée et confirmée',
  'RETOUR_DEMANDE' => 'Retour à valider',
  'IMPRESSION_CODE_BARRE' => 'Impression code-barres',
  'ANNULEE' => 'Annulée',
  'TOUS' => 'Toutes',
  _ => statut,
};
