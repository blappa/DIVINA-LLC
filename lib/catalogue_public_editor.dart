import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'catalogue_indicateurs.dart';
import 'messages_erreur.dart';
import 'presence_catalogue.dart';
import 'supabase_service.dart';
import 'telechargement_photo_publique.dart';

const _rougeCatalogue = Color(0xFF9F2034);
const _encreCatalogue = Color(0xFF202637);
const _bordCatalogue = Color(0xFFE1E5EC);
const _vertCatalogue = Color(0xFF16824A);

class CataloguePublicEditorPage extends StatefulWidget {
  const CataloguePublicEditorPage({
    super.key,
    required this.partageId,
    this.requete,
  });

  final String partageId;
  @visibleForTesting
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)? requete;

  @override
  State<CataloguePublicEditorPage> createState() =>
      _CataloguePublicEditorPageState();
}

class _PhotoCataloguePublic {
  const _PhotoCataloguePublic({
    required this.id,
    required this.url,
    required this.principale,
  });

  final String id;
  final String url;
  final bool principale;
}

class _ArticleCataloguePublic {
  _ArticleCataloguePublic({
    required this.id,
    required this.codeBarres,
    required this.nom,
    required this.prix,
    required this.photos,
    required this.champsModifies,
  });

  final String id;
  final String codeBarres;
  String nom;
  int prix;
  List<_PhotoCataloguePublic> photos;
  final Set<String> champsModifies;
}

enum _FiltreCataloguePublic {
  tous('Tous les articles'),
  modifies('Articles modifiés'),
  sansPhoto('Sans photo'),
  sansPrix('Sans prix de vente'),
  sansNom('Sans nom');

  const _FiltreCataloguePublic(this.libelle);
  final String libelle;
}

class _CataloguePublicEditorPageState extends State<CataloguePublicEditorPage> {
  Future<Map<String, dynamic>> _requete(Map<String, dynamic> body) =>
      (widget.requete ?? Supa.requeteCataloguePublic)(body);
  final _codeController = TextEditingController();
  final Map<String, TextEditingController> _nomControllers = {};
  final Map<String, TextEditingController> _prixControllers = {};
  final Map<String, Timer> _saveTimers = {};
  final Map<String, String> _fieldStates = {};
  final Set<String> _articlesOccupes = {};
  final Map<String, Set<String>> _photosSelectionnees = {};
  final List<_ArticleCataloguePublic> _articles = [];
  Timer? _timerCompteARebours;
  PresenceCatalogue? _presenceCatalogue;
  String? _code;
  String? _erreur;
  DateTime? _expirationCatalogue;
  DateTime _instantCourant = DateTime.now().toUtc();
  bool _chargement = false;
  bool _catalogueOuvert = false;
  _FiltreCataloguePublic _filtre = _FiltreCataloguePublic.tous;

  @override
  void initState() {
    super.initState();
    _timerCompteARebours = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _instantCourant = DateTime.now().toUtc());
        _actualiserExpirationPresence();
      }
    });
  }

  @override
  void dispose() {
    for (final timer in _saveTimers.values) {
      timer.cancel();
    }
    _timerCompteARebours?.cancel();
    _presenceCatalogue?.dispose();
    _codeController.dispose();
    for (final controller in [
      ..._nomControllers.values,
      ..._prixControllers.values,
    ]) {
      controller.dispose();
    }
    super.dispose();
  }

  List<_ArticleCataloguePublic> get _articlesFiltres =>
      _articles.where((article) {
        return switch (_filtre) {
          _FiltreCataloguePublic.tous => true,
          _FiltreCataloguePublic.modifies => article.champsModifies.isNotEmpty,
          _FiltreCataloguePublic.sansPhoto => article.photos.isEmpty,
          _FiltreCataloguePublic.sansPrix => article.prix <= 0,
          _FiltreCataloguePublic.sansNom => article.nom.trim().isEmpty,
        };
      }).toList();

  Future<void> _ouvrirCatalogue() async {
    final code = _codeController.text.trim();
    if (!RegExp(r'^\d{4}$').hasMatch(code)) {
      setState(
        () =>
            _erreur = 'Entrez le code d’accès à 4 chiffres reçu avec le lien.',
      );
      return;
    }
    setState(() {
      _chargement = true;
      _erreur = null;
      _code = code;
    });
    await _chargerArticles(initial: true);
  }

  Future<void> _chargerArticles({bool initial = false}) async {
    final code = _code;
    if (code == null) return;
    try {
      final result = await _requete({
        'action': 'charger',
        'partage_id': widget.partageId,
        'code': code,
      });
      final raw = result['articles'];
      if (raw is! List) {
        throw const FormatException('Liste des articles invalide.');
      }
      final expiration = DateTime.tryParse(
        result['expire_le']?.toString() ?? '',
      );
      if (expiration == null) {
        throw const FormatException('Date d’expiration du lien invalide.');
      }
      final articles = raw.map(_lireArticle).toList();
      if (!mounted) return;
      setState(() {
        _articles
          ..clear()
          ..addAll(articles);
        _catalogueOuvert = true;
        _chargement = false;
        _erreur = null;
        _expirationCatalogue = expiration.toUtc();
        _instantCourant = DateTime.now().toUtc();
        for (final article in articles) {
          _nomControllers.putIfAbsent(
            article.id,
            () => TextEditingController(text: article.nom),
          );
          _prixControllers.putIfAbsent(
            article.id,
            () => TextEditingController(text: article.prix.toString()),
          );
        }
      });
      _demarrerPresence(result['presence_canal']);
    } catch (error) {
      if (!mounted) return;
      _presenceCatalogue?.dispose();
      _presenceCatalogue = null;
      setState(() {
        _chargement = false;
        _catalogueOuvert = false;
        _erreur = texteErreur(error);
      });
    }
  }

  void _demarrerPresence(dynamic canal) {
    if (canal is! String ||
        !RegExp(r'^catalogue-presence-[a-f0-9]{64}$').hasMatch(canal)) {
      return;
    }
    if (_presenceCatalogue?.canal == canal) {
      _actualiserExpirationPresence();
      return;
    }
    _presenceCatalogue?.dispose();
    _presenceCatalogue = PresenceCatalogue(client: Supa.client, canal: canal)
      ..demarrer();
    _actualiserExpirationPresence();
  }

  void _actualiserExpirationPresence() {
    final expiration = _expirationCatalogue;
    if (expiration != null) {
      _presenceCatalogue?.definirExpire(!_instantCourant.isBefore(expiration));
    }
  }

  _ArticleCataloguePublic _lireArticle(dynamic value) {
    if (value is! Map ||
        value['id'] is! String ||
        value['code_barres'] is! String ||
        value['nom'] is! String ||
        value['prix_vente'] is! num ||
        value['photos'] is! List ||
        value['champs_modifies'] is! List) {
      throw const FormatException('Données d’article invalides.');
    }
    final photos = <_PhotoCataloguePublic>[];
    for (final rawPhoto in value['photos'] as List) {
      if (rawPhoto is! Map ||
          rawPhoto['id'] is! String ||
          rawPhoto['url'] is! String ||
          rawPhoto['principale'] is! bool) {
        throw const FormatException('Données de photo invalides.');
      }
      final url = Uri.tryParse(rawPhoto['url'] as String);
      if (url == null || url.scheme != 'https' || !url.hasAuthority) {
        throw const FormatException('Adresse de photo invalide.');
      }
      photos.add(
        _PhotoCataloguePublic(
          id: rawPhoto['id'] as String,
          url: rawPhoto['url'] as String,
          principale: rawPhoto['principale'] as bool,
        ),
      );
    }
    return _ArticleCataloguePublic(
      id: value['id'] as String,
      codeBarres: value['code_barres'] as String,
      nom: value['nom'] as String,
      prix: (value['prix_vente'] as num).toInt(),
      photos: photos,
      champsModifies: (value['champs_modifies'] as List)
          .whereType<String>()
          .toSet(),
    );
  }

  String _libelleChamp(String champ) => switch (champ) {
    'NOM' => 'Nom modifié',
    'PRIX_VENTE' => 'Prix de vente modifié',
    'PHOTOS' => 'Photo modifiée',
    _ => 'Modifié',
  };

  void _programmerEnregistrement(
    _ArticleCataloguePublic article,
    String champ,
  ) {
    final cle = '${article.id}:$champ';
    _saveTimers.remove(cle)?.cancel();
    setState(() => _fieldStates[cle] = 'Enregistrement…');
    _saveTimers[cle] = Timer(const Duration(milliseconds: 700), () {
      unawaited(_enregistrerChamp(article, champ));
    });
  }

  Future<void> _enregistrerChamp(
    _ArticleCataloguePublic article,
    String champ,
  ) async {
    final cle = '${article.id}:$champ';
    _saveTimers.remove(cle)?.cancel();
    final Map<String, dynamic> body;
    if (champ == 'NOM') {
      final nom = _nomControllers[article.id]?.text.trim() ?? '';
      if (nom.isEmpty) {
        if (mounted) {
          setState(() => _fieldStates[cle] = 'Le nom ne peut pas être vide.');
        }
        return;
      }
      if (nom == article.nom) {
        if (mounted) setState(() => _fieldStates.remove(cle));
        return;
      }
      body = {'action': 'modifier_nom', 'nom': nom};
    } else {
      final text = _prixControllers[article.id]?.text.trim() ?? '';
      final prix = int.tryParse(text);
      if (prix == null || prix < 0) {
        if (mounted) {
          setState(() => _fieldStates[cle] = 'Entrez un prix valide.');
        }
        return;
      }
      if (prix == article.prix) {
        if (mounted) setState(() => _fieldStates.remove(cle));
        return;
      }
      body = {'action': 'modifier_prix', 'prix_vente': prix};
    }
    if (!mounted) return;
    setState(() => _articlesOccupes.add(article.id));
    try {
      final result = await _requete({
        ...body,
        'partage_id': widget.partageId,
        'code': _code,
        'article_id': article.id,
      });
      final modifie = result['modifie'] == true;
      _actualiserExpiration(result['expire_le']);
      if (champ == 'NOM') {
        article.nom = _nomControllers[article.id]!.text.trim();
      }
      if (champ == 'PRIX_VENTE') {
        article.prix = int.parse(_prixControllers[article.id]!.text.trim());
      }
      if (modifie) article.champsModifies.add(champ);
      if (!mounted) return;
      setState(() {
        _fieldStates.remove(cle);
        _articlesOccupes.remove(article.id);
      });
      if (modifie) _messageDoux('${_libelleChamp(champ)} avec succès.');
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _fieldStates[cle] = texteErreur(error);
        _articlesOccupes.remove(article.id);
      });
    }
  }

  Future<void> _telechargerPhotos(
    _ArticleCataloguePublic article,
    Iterable<_PhotoCataloguePublic> photos,
  ) async {
    final liste = photos.toList();
    if (liste.isEmpty) return;
    setState(() => _articlesOccupes.add(article.id));
    var telechargees = 0;
    try {
      for (final photo in liste) {
        final ok = await telechargerPhotoPubliqueAvecCodeBarres(
          context,
          url: photo.url,
          codeBarres: article.codeBarres,
          nomFichier: '${article.codeBarres}_${photo.id}',
        );
        if (!mounted) return;
        if (!ok) break;
        telechargees++;
      }
      if (mounted && telechargees > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$telechargees photo(s) téléchargée(s) avec le code-barres.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _articlesOccupes.remove(article.id));
    }
  }

  Future<void> _ajouterPhoto(_ArticleCataloguePublic article) async {
    try {
      final files = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
      );
      if (files.isEmpty) return;
      final file = files.first;
      final bytes = await file.readAsBytes();
      if (bytes.length > 4 * 1024 * 1024) {
        _messageDoux('Choisissez une photo de 4 Mo maximum.');
        return;
      }
      final ext = (file.extension ?? '').toLowerCase();
      final contentType = switch (ext) {
        'jpg' || 'jpeg' => 'image/jpeg',
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => null,
      };
      if (contentType == null) return;
      await _agirSurPhoto(article, () async {
        await _requete({
          'action': 'ajouter_photo',
          'partage_id': widget.partageId,
          'code': _code,
          'article_id': article.id,
          'type_contenu': contentType,
          'contenu_base64': base64Encode(bytes),
        });
      }, conserverSelection: true);
    } catch (_) {
      _messageDoux('Impossible de charger cette photo. Réessayez.');
    }
  }

  void _basculerSelectionPhoto(
    _ArticleCataloguePublic article,
    _PhotoCataloguePublic photo,
  ) {
    setState(() {
      final selection = _photosSelectionnees.putIfAbsent(
        article.id,
        () => <String>{},
      );
      if (!selection.add(photo.id)) selection.remove(photo.id);
      if (selection.isEmpty) _photosSelectionnees.remove(article.id);
    });
  }

  Future<void> _supprimerPhotosSelectionnees(
    _ArticleCataloguePublic article,
  ) async {
    final selection = Set<String>.of(
      _photosSelectionnees[article.id] ?? const <String>{},
    );
    if (selection.isEmpty) return;
    if (selection.length >= article.photos.length) {
      _messageDoux('Gardez au moins une photo pour cet article.');
      return;
    }
    await _agirSurPhoto(article, () async {
      for (final photoId in selection) {
        await _requete({
          'action': 'retirer_photo',
          'partage_id': widget.partageId,
          'code': _code,
          'article_id': article.id,
          'photo_id': photoId,
        });
      }
    });
  }

  Future<void> _definirPhotoPrincipale(
    _ArticleCataloguePublic article,
    _PhotoCataloguePublic photo,
  ) async {
    if (photo.principale) return;
    await _agirSurPhoto(article, () async {
      await _requete({
        'action': 'definir_photo_principale',
        'partage_id': widget.partageId,
        'code': _code,
        'article_id': article.id,
        'photo_id': photo.id,
      });
    });
  }

  Future<void> _reordonnerPhotos(
    _ArticleCataloguePublic article,
    int ancienIndex,
    int nouvelIndex,
  ) async {
    final photos = List<_PhotoCataloguePublic>.of(article.photos);
    final photo = photos.removeAt(ancienIndex);
    photos.insert(nouvelIndex, photo);
    await _agirSurPhoto(article, () async {
      await _requete({
        'action': 'reordonner_photos',
        'partage_id': widget.partageId,
        'code': _code,
        'article_id': article.id,
        'photo_ids': photos.map((image) => image.id).toList(),
      });
    }, conserverSelection: true);
  }

  Future<void> _agirSurPhoto(
    _ArticleCataloguePublic article,
    Future<void> Function() action, {
    bool conserverSelection = false,
  }) async {
    if (_articlesOccupes.contains(article.id)) return;
    setState(() => _articlesOccupes.add(article.id));
    try {
      await action();
      await _chargerArticles();
      if (!mounted) return;
      setState(() {
        _articlesOccupes.remove(article.id);
        if (!conserverSelection) _photosSelectionnees.remove(article.id);
      });
      _messageDoux('Photos modifiées avec succès.');
    } catch (error) {
      if (!mounted) return;
      setState(() => _articlesOccupes.remove(article.id));
      _messageDoux(texteErreur(error));
    }
  }

  void _messageDoux(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          behavior: SnackBarBehavior.floating,
          backgroundColor: _vertCatalogue,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  void _actualiserExpiration(dynamic valeur) {
    final expiration = DateTime.tryParse(valeur?.toString() ?? '');
    if (expiration == null || !mounted) return;
    setState(() {
      _expirationCatalogue = expiration.toUtc();
      _instantCourant = DateTime.now().toUtc();
    });
  }

  String get _tempsRestant {
    final expiration = _expirationCatalogue;
    if (expiration == null) return '—';
    final restant = expiration.difference(_instantCourant);
    if (restant <= Duration.zero) return '00:00:00';
    final heures = restant.inHours.toString().padLeft(2, '0');
    final minutes = (restant.inMinutes % 60).toString().padLeft(2, '0');
    final secondes = (restant.inSeconds % 60).toString().padLeft(2, '0');
    return '$heures:$minutes:$secondes';
  }

  String _montant(int valeur) => valeur.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ' ',
  );

  Widget _photoGalerie(
    _ArticleCataloguePublic article,
    _PhotoCataloguePublic photo,
    Set<String> selectedPhotos,
    bool busy,
  ) {
    final selected = selectedPhotos.contains(photo.id);
    return Semantics(
      button: true,
      selected: selected,
      label: selected
          ? 'Photo sélectionnée pour suppression'
          : 'Sélectionner cette photo',
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: busy ? null : () => _basculerSelectionPhoto(article, photo),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: 116,
          height: 116,
          padding: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? _rougeCatalogue : Colors.transparent,
              width: 2,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.network(
                  photo.url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => Container(
                    color: const Color(0xFFF2F3F6),
                    child: const Icon(Icons.broken_image_outlined),
                  ),
                ),
                if (selected)
                  Container(color: _rougeCatalogue.withValues(alpha: 0.28)),
                if (photo.principale)
                  Positioned(
                    left: 5,
                    bottom: 5,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.star, size: 13, color: _rougeCatalogue),
                          SizedBox(width: 3),
                          Text(
                            'Principale',
                            style: TextStyle(
                              color: _encreCatalogue,
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 150),
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: selected
                          ? _rougeCatalogue
                          : Colors.white.withValues(alpha: 0.94),
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: const [
                        BoxShadow(color: Color(0x33000000), blurRadius: 5),
                      ],
                    ),
                    child: Icon(
                      selected ? Icons.check : Icons.radio_button_unchecked,
                      size: 17,
                      color: selected ? Colors.white : const Color(0xFF697386),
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

  Widget _badge(String champ) => Container(
    margin: const EdgeInsets.only(right: 5, bottom: 4),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(
      color: const Color(0xFFE9F7EF),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: const Color(0xFFB9E7C9)),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.check_circle, color: _vertCatalogue, size: 14),
        const SizedBox(width: 4),
        Text(
          _libelleChamp(champ),
          style: const TextStyle(
            color: _vertCatalogue,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );

  Widget _filtres(double width) {
    if (width < 650) {
      return DropdownButtonFormField<_FiltreCataloguePublic>(
        initialValue: _filtre,
        decoration: const InputDecoration(
          labelText: 'Filtrer les articles',
          prefixIcon: Icon(Icons.filter_list),
          border: OutlineInputBorder(),
        ),
        items: [
          for (final filtre in _FiltreCataloguePublic.values)
            DropdownMenuItem(value: filtre, child: Text(filtre.libelle)),
        ],
        onChanged: (value) {
          if (value != null) setState(() => _filtre = value);
        },
      );
    }
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final filtre in _FiltreCataloguePublic.values)
          ChoiceChip(
            label: Text(filtre.libelle),
            selected: _filtre == filtre,
            onSelected: (_) => setState(() => _filtre = filtre),
            selectedColor: const Color(0xFFF4E6E9),
            side: BorderSide(
              color: _filtre == filtre ? _rougeCatalogue : _bordCatalogue,
            ),
          ),
      ],
    );
  }

  Widget _pageCode() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 440),
      child: Card(
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(20),
          side: const BorderSide(color: _bordCatalogue),
        ),
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Icon(Icons.lock_outline, color: _rougeCatalogue, size: 34),
              const SizedBox(height: 12),
              const Text(
                'Aidez-nous à mettre à jour le catalogue',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: _encreCatalogue,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Cet espace est dédié aux personnes invitées à contribuer à la mise à jour des informations des articles. Saisissez le code reçu avec le lien pour accéder au catalogue et apporter votre aide.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF697386)),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _codeController,
                autocorrect: false,
                keyboardType: TextInputType.number,
                maxLength: 4,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: const InputDecoration(
                  labelText: 'Code d’accès à 4 chiffres',
                  border: OutlineInputBorder(),
                  prefixIcon: Icon(Icons.key_outlined),
                  counterText: '',
                ),
              ),
              if (_erreur != null) ...[
                const SizedBox(height: 10),
                Text(_erreur!, style: const TextStyle(color: _rougeCatalogue)),
              ],
              const SizedBox(height: 14),
              FilledButton.icon(
                onPressed: _chargement ? null : _ouvrirCatalogue,
                icon: _chargement
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.arrow_forward),
                label: const Text('OUVRIR LE CATALOGUE'),
                style: FilledButton.styleFrom(backgroundColor: _rougeCatalogue),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _articleTile(_ArticleCataloguePublic article) {
    final nomController = _nomControllers[article.id]!;
    final prixController = _prixControllers[article.id]!;
    final busy = _articlesOccupes.contains(article.id);
    final selectedPhotos = _photosSelectionnees[article.id] ?? const <String>{};
    final photoSelectionnee = selectedPhotos.length == 1
        ? article.photos
              .where((photo) => selectedPhotos.contains(photo.id))
              .firstOrNull
        : null;
    final photo = article.photos.isEmpty ? null : article.photos.first.url;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: const BorderSide(color: _bordCatalogue),
      ),
      child: ExpansionTile(
        key: PageStorageKey(article.id),
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(9),
          child: photo == null
              ? Container(
                  width: 54,
                  height: 54,
                  color: const Color(0xFFF2F3F6),
                  child: const Icon(Icons.image_not_supported_outlined),
                )
              : Image.network(
                  photo,
                  width: 54,
                  height: 54,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => const SizedBox(
                    width: 54,
                    height: 54,
                    child: Icon(Icons.broken_image_outlined),
                  ),
                ),
        ),
        title: Text(
          article.nom.trim().isEmpty ? 'Article sans nom' : article.nom,
          style: const TextStyle(
            color: _encreCatalogue,
            fontWeight: FontWeight.w700,
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              article.prix > 0
                  ? '${_montant(article.prix)} FCFA'
                  : 'Prix de vente non renseigné',
              style: const TextStyle(color: Color(0xFF697386)),
            ),
            if (article.champsModifies.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Wrap(
                  children: [
                    for (final champ in ['PHOTOS', 'NOM', 'PRIX_VENTE'])
                      if (article.champsModifies.contains(champ)) _badge(champ),
                  ],
                ),
              ),
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (article.champsModifies.isNotEmpty)
              const Icon(Icons.check_circle, color: _vertCatalogue, size: 19),
            const Icon(Icons.expand_more, color: Color(0xFF697386)),
          ],
        ),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
        children: [
          const SizedBox(height: 8),
          TextField(
            key: PageStorageKey('nom-${article.id}'),
            controller: nomController,
            maxLength: 200,
            decoration: const InputDecoration(
              labelText: 'Nom de l’article',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.label_outline),
              counterText: '',
            ),
            onChanged: (_) => _programmerEnregistrement(article, 'NOM'),
            onEditingComplete: () =>
                unawaited(_enregistrerChamp(article, 'NOM')),
          ),
          const SizedBox(height: 10),
          TextField(
            key: PageStorageKey('prix-${article.id}'),
            controller: prixController,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: const InputDecoration(
              labelText: 'Prix de vente (FCFA)',
              border: OutlineInputBorder(),
              prefixIcon: Icon(Icons.sell_outlined),
            ),
            onChanged: (_) => _programmerEnregistrement(article, 'PRIX_VENTE'),
            onEditingComplete: () =>
                unawaited(_enregistrerChamp(article, 'PRIX_VENTE')),
          ),
          for (final field in ['NOM', 'PRIX_VENTE'])
            if (_fieldStates['${article.id}:$field'] != null)
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Text(
                    _fieldStates['${article.id}:$field']!,
                    style: TextStyle(
                      color:
                          _fieldStates['${article.id}:$field'] ==
                              'Enregistrement…'
                          ? const Color(0xFF697386)
                          : _rougeCatalogue,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
          const SizedBox(height: 14),
          const Text(
            'Photos de la galerie',
            style: TextStyle(
              color: _encreCatalogue,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Touchez une photo pour la sélectionner. Maintenez-la puis glissez-la pour changer l’ordre.',
              style: TextStyle(color: Color(0xFF697386), fontSize: 12),
            ),
          ),
          const SizedBox(height: 5),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: busy ? null : () => _ajouterPhoto(article),
                icon: const Icon(Icons.add_photo_alternate_outlined, size: 18),
                label: const Text('Importer une photo'),
              ),
              if (photoSelectionnee != null)
                OutlinedButton.icon(
                  onPressed: busy || photoSelectionnee.principale
                      ? null
                      : () =>
                            _definirPhotoPrincipale(article, photoSelectionnee),
                  icon: const Icon(Icons.star_outline, size: 18),
                  label: Text(
                    photoSelectionnee.principale
                        ? 'Photo principale'
                        : 'Définir principale',
                  ),
                ),
              if (selectedPhotos.isNotEmpty)
                OutlinedButton.icon(
                  onPressed: busy
                      ? null
                      : () => _telechargerPhotos(
                          article,
                          article.photos.where(
                            (photo) => selectedPhotos.contains(photo.id),
                          ),
                        ),
                  icon: const Icon(Icons.download_outlined, size: 18),
                  label: Text('Télécharger (${selectedPhotos.length})'),
                ),
              if (selectedPhotos.isNotEmpty)
                FilledButton.icon(
                  onPressed:
                      busy || selectedPhotos.length >= article.photos.length
                      ? null
                      : () => _supprimerPhotosSelectionnees(article),
                  style: FilledButton.styleFrom(
                    backgroundColor: _rougeCatalogue,
                  ),
                  icon: const Icon(Icons.delete_outline, size: 18),
                  label: Text('Supprimer (${selectedPhotos.length})'),
                ),
              if (selectedPhotos.isNotEmpty)
                TextButton(
                  onPressed: busy
                      ? null
                      : () => setState(
                          () => _photosSelectionnees.remove(article.id),
                        ),
                  child: const Text('Annuler'),
                ),
            ],
          ),
          if (selectedPhotos.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 5),
              child: Text(
                selectedPhotos.length >= article.photos.length
                    ? 'Ajoutez une photo de remplacement avant de supprimer toute la galerie.'
                    : 'Photos selectionnees. Touchez une photo pour la deselectionner.',
                style: const TextStyle(color: Color(0xFF697386), fontSize: 12),
              ),
            ),
          if (article.photos.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Ajoutez au moins une photo pour présenter cet article.',
                style: TextStyle(color: Color(0xFF697386)),
              ),
            )
          else
            SizedBox(
              height: 126,
              child: ReorderableListView(
                key: PageStorageKey('photos-${article.id}'),
                scrollDirection: Axis.horizontal,
                buildDefaultDragHandles: true,
                padding: const EdgeInsets.only(top: 6),
                onReorderItem: busy
                    ? (_, _) {}
                    : (oldIndex, newIndex) =>
                          _reordonnerPhotos(article, oldIndex, newIndex),
                children: [
                  for (final image in article.photos)
                    Padding(
                      key: ValueKey(image.id),
                      padding: const EdgeInsets.only(right: 9),
                      child: _photoGalerie(
                        article,
                        image,
                        selectedPhotos,
                        busy,
                      ),
                    ),
                ],
              ),
            ),
          if (busy)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(minHeight: 2),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF7F8FA),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: _encreCatalogue,
        title: const Text('DIVINA LLC · Catalogue'),
      ),
      body: SafeArea(
        child: !_catalogueOuvert
            ? LayoutBuilder(
                builder: (context, constraints) => SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (constraints.maxHeight - 40).clamp(
                        0,
                        double.infinity,
                      ),
                    ),
                    child: _pageCode(),
                  ),
                ),
              )
            : LayoutBuilder(
                builder: (context, constraints) {
                  final filtered = _articlesFiltres;
                  return ListView(
                    padding: EdgeInsets.symmetric(
                      horizontal: constraints.maxWidth < 650 ? 14 : 28,
                      vertical: 20,
                    ),
                    children: [
                      Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1050),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              if (_presenceCatalogue case final presence?) ...[
                                ValueListenableBuilder<EtatPresenceCatalogue>(
                                  valueListenable: presence,
                                  builder: (context, etat, _) =>
                                      CartePresenceCatalogue(
                                        etat: etat,
                                        sessionId: presence.sessionId,
                                        onReessayer: presence.reessayer,
                                      ),
                                ),
                                const SizedBox(height: 14),
                              ],
                              Container(
                                padding: const EdgeInsets.all(20),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  border: Border.all(color: _bordCatalogue),
                                  borderRadius: BorderRadius.circular(18),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Rendez vos articles plus attractifs',
                                      style: TextStyle(
                                        color: _encreCatalogue,
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 7),
                                    const Text(
                                      'Modifiez à votre rythme le nom, le prix de vente ou les photos. '
                                      'Chaque changement est enregistré automatiquement; les autres informations restent privées.',
                                      style: TextStyle(
                                        color: Color(0xFF697386),
                                        height: 1.45,
                                      ),
                                    ),
                                    const SizedBox(height: 7),
                                    const Text(
                                      'Code d’accès',
                                      style: TextStyle(
                                        color: Color(0xFF697386),
                                        fontSize: 12,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      _code ?? '••••',
                                      style: const TextStyle(
                                        color: _rougeCatalogue,
                                        fontSize: 18,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 3,
                                      ),
                                    ),
                                    const SizedBox(height: 14),
                                    IndicateursCatalogue(
                                      total: _articles.length,
                                      modifies: _articles
                                          .where(
                                            (article) => article
                                                .champsModifies
                                                .isNotEmpty,
                                          )
                                          .length,
                                      tempsRestant: _tempsRestant,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 16),
                              _filtres(constraints.maxWidth),
                              const SizedBox(height: 10),
                              Text(
                                '${filtered.length} article(s)',
                                style: const TextStyle(
                                  color: Color(0xFF697386),
                                  fontSize: 12,
                                ),
                              ),
                              const SizedBox(height: 8),
                              if (filtered.isEmpty)
                                const Padding(
                                  padding: EdgeInsets.symmetric(vertical: 44),
                                  child: Center(
                                    child: Text(
                                      'Aucun article ne correspond à ce filtre.',
                                    ),
                                  ),
                                )
                              else
                                for (final article in filtered)
                                  _articleTile(article),
                              if (_erreur != null)
                                Padding(
                                  padding: const EdgeInsets.only(top: 10),
                                  child: Text(
                                    _erreur!,
                                    style: const TextStyle(
                                      color: _rougeCatalogue,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}
