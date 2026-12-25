import 'dart:math';
import 'messages_erreur.dart';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'app.dart';
import 'cadre_liste_vide.dart';
import 'cache_photos_produits.dart';
import 'photo_commande.dart';
import 'supabase_service.dart';

String nouveauCheminPhotoGalerie(String extension) {
  final random = Random.secure();
  final identifiant = List.generate(
    16,
    (_) => random.nextInt(256),
  ).map((octet) => octet.toRadixString(16).padLeft(2, '0')).join();
  return 'articles/galerie/$identifiant.$extension';
}

class PhotoPubliqueGalerie {
  const PhotoPubliqueGalerie({required this.id, required this.url});

  final String id;
  final String url;
}

class GalerieArticlePage extends StatefulWidget {
  const GalerieArticlePage({
    super.key,
    required this.code,
    required this.photoInitiale,
    this.gestion = false,
    this.conserverPhotoHistorique = false,
    this.selectionCommande = false,
    this.selectionMultipleCommande = false,
    this.confirmerSelectionCommande = false,
    this.utiliserPhotoAffichee = false,
    this.titreSelection,
    this.photosPubliques,
    this.selectionPubliqueInitiale,
  }) : assert(!selectionMultipleCommande || selectionCommande),
       assert(!confirmerSelectionCommande || selectionCommande),
       assert(
         photosPubliques == null ||
             (code == null &&
                 !gestion &&
                 selectionMultipleCommande &&
                 confirmerSelectionCommande),
       ),
       assert(photosPubliques != null || selectionPubliqueInitiale == null),
       assert(
         !utiliserPhotoAffichee ||
             (selectionCommande &&
                 !selectionMultipleCommande &&
                 !confirmerSelectionCommande),
       );

  final String? code;
  final String? photoInitiale;
  final bool gestion;
  final bool conserverPhotoHistorique;
  final bool selectionCommande;
  final bool selectionMultipleCommande;
  final bool confirmerSelectionCommande;
  final bool utiliserPhotoAffichee;
  final String? titreSelection;
  final List<PhotoPubliqueGalerie>? photosPubliques;
  final List<String>? selectionPubliqueInitiale;

  @override
  State<GalerieArticlePage> createState() => _GalerieArticlePageState();
}

class _GalerieArticlePageState extends State<GalerieArticlePage> {
  List<String> _photos = [];
  Map<String, String> _urlsPhotosPubliques = {};
  String? _principale;
  String? _erreur;
  bool _chargement = true;
  bool _operation = false;
  String? _progressionAjout;
  int _index = 0;
  final Set<String> _photosSelectionnees = {};
  final _pages = PageController();

  @override
  void initState() {
    super.initState();
    _principale = widget.photoInitiale;
    _charger();
  }

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final code = widget.code;
      final resultats = code == null || widget.photosPubliques != null
          ? <({String chemin, bool principale})>[]
          : await Supa.getPhotosArticle(code);
      final urlsPhotosPubliques = <String, String>{};
      for (final photo in widget.photosPubliques ?? <PhotoPubliqueGalerie>[]) {
        final url = Uri.tryParse(photo.url);
        if (photo.id.trim().isEmpty ||
            url == null ||
            !url.hasAuthority ||
            !const {'http', 'https'}.contains(url.scheme) ||
            (urlsPhotosPubliques.containsKey(photo.id) &&
                urlsPhotosPubliques[photo.id] != photo.url)) {
          throw const FormatException('Photo publique de galerie invalide.');
        }
        urlsPhotosPubliques[photo.id] = photo.url;
      }
      final photos = widget.photosPubliques == null
          ? resultats.map((photo) => photo.chemin).toList()
          : urlsPhotosPubliques.keys.toList();
      if (photos.any((photo) => photo.trim().isEmpty)) {
        throw const FormatException('Photo de galerie invalide.');
      }
      if (widget.photosPubliques != null &&
          (widget.selectionPubliqueInitiale ?? const <String>[]).any(
            (id) => !urlsPhotosPubliques.containsKey(id),
          )) {
        throw const FormatException(
          'Une photo sélectionnée n’est plus disponible.',
        );
      }
      final initiale = widget.photoInitiale;
      if (!widget.gestion &&
          widget.photosPubliques == null &&
          (code == null || widget.conserverPhotoHistorique) &&
          initiale != null &&
          initiale.isNotEmpty &&
          !photos.contains(initiale)) {
        photos.insert(0, initiale);
      }
      if (!mounted) return;
      setState(() {
        _photos = photos;
        _urlsPhotosPubliques = urlsPhotosPubliques;
        if (widget.photosPubliques != null) {
          _photosSelectionnees
            ..clear()
            ..addAll(widget.selectionPubliqueInitiale ?? const <String>[]);
        }
        if (code != null) {
          final principale = resultats
              .where((photo) => photo.principale)
              .map((photo) => photo.chemin)
              .firstOrNull;
          if (widget.gestion) {
            _mettreAJourPrincipale(principale);
          } else {
            _principale = principale;
          }
        }
        final indexInitial = photos.indexOf(initiale ?? '');
        if (widget.confirmerSelectionCommande &&
            !widget.selectionMultipleCommande &&
            indexInitial >= 0) {
          _photosSelectionnees.add(photos[indexInitial]);
        }
        _index =
            (widget.selectionCommande || widget.conserverPhotoHistorique) &&
                indexInitial >= 0
            ? indexInitial
            : 0;
        _chargement = false;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pages.hasClients) _pages.jumpToPage(_index);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  void _mettreAJourPrincipale(String? chemin) {
    _principale = chemin;
    for (final produit in Donnees.produits) {
      if (produit.code == widget.code) produit.imageUrl = chemin;
    }
  }

  Future<void> _ajouter() async {
    if (_operation || widget.code == null) return;
    setState(() => _operation = true);
    String? cheminEnCours;
    var nombreAjoute = 0;
    try {
      final fichiers = await ImagePicker().pickMultiImage(
        imageQuality: 85,
        maxWidth: 1400,
        requestFullMetadata: false,
      );
      if (fichiers.isEmpty || !mounted) return;
      final images = [
        for (final fichier in fichiers)
          (
            fichier: fichier,
            extension: fichier.name.split('.').last.toLowerCase(),
          ),
      ];
      for (final image in images) {
        if (!const {'jpg', 'jpeg', 'png', 'webp'}.contains(image.extension)) {
          throw FormatException(
            '« ${image.fichier.name} » : choisissez des images JPEG, PNG ou WebP.',
          );
        }
      }
      for (final image in images) {
        if (!mounted) return;
        setState(() {
          _progressionAjout = 'AJOUT ${nombreAjoute + 1}/${images.length}';
        });
        cheminEnCours = nouveauCheminPhotoGalerie('jpg');
        final contenu = await compute(
          preparerPhotoCatalogue,
          await image.fichier.readAsBytes(),
        );
        await Supa.televerserImageCatalogue(
          chemin: cheminEnCours,
          contenu: contenu,
        );
        final principale = await Supa.gererPhotoArticle(
          code: widget.code!,
          chemin: cheminEnCours,
          action: 'ajouter',
        );
        _mettreAJourPrincipale(principale);
        nombreAjoute++;
        cheminEnCours = null;
      }
      if (!mounted) return;
      await _charger();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$nombreAjoute photo(s) ajoutée(s).')),
      );
    } catch (error) {
      if (!mounted) return;
      if (nombreAjoute > 0 || cheminEnCours != null) await _charger();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$nombreAjoute photo(s) ajoutée(s). '
            'Impossible de terminer l’ajout : ${texteErreur(error)}'
            '${cheminEnCours == null ? '' : ' Vérifiez la galerie avant de réessayer (fichier : $cheminEnCours).'}',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _operation = false;
          _progressionAjout = null;
        });
      }
    }
  }

  Future<void> _modifier(String action) async {
    if (_operation || widget.code == null || _photos.isEmpty) return;
    final chemin = _photos[_index];
    if (action == 'retirer') {
      final confirmer = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Retirer cette photo ?'),
          content: const Text(
            'Elle sera retirée de la galerie mais conservée pour les anciens documents.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('RETIRER'),
            ),
          ],
        ),
      );
      if (confirmer != true || !mounted) return;
    }
    setState(() => _operation = true);
    try {
      final principale = await Supa.gererPhotoArticle(
        code: widget.code!,
        chemin: chemin,
        action: action,
      );
      _mettreAJourPrincipale(principale);
      if (mounted) await _charger();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de modifier la galerie : ${texteErreur(error)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _operation = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_operation,
      child: Scaffold(
        appBar: AppBar(
          leading: widget.photosPubliques == null
              ? null
              : IconButton(
                  tooltip: 'Fermer la galerie',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close),
                ),
          title: Text(
            widget.titreSelection ??
                (widget.selectionCommande
                    ? 'Choisir la photo de la commande'
                    : 'Photos de l’article'),
          ),
        ),
        body: _chargement
            ? const Center(child: CircularProgressIndicator())
            : _erreur != null
            ? Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Galerie indisponible : $_erreur',
                      textAlign: TextAlign.center,
                    ),
                    TextButton(
                      onPressed: _charger,
                      child: const Text('RÉESSAYER'),
                    ),
                  ],
                ),
              )
            : Column(
                children: [
                  Expanded(
                    child: _photos.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(16),
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: CadreListeVide(
                                'Aucune photo pour cet article.',
                              ),
                            ),
                          )
                        : PageView.builder(
                            controller: _pages,
                            itemCount: _photos.length,
                            onPageChanged: (index) =>
                                setState(() => _index = index),
                            itemBuilder: (_, index) {
                              final photo = _photos[index];
                              final selectionnee = _photosSelectionnees
                                  .contains(photo);
                              return GestureDetector(
                                onTap: !widget.selectionCommande
                                    ? null
                                    : !widget.confirmerSelectionCommande
                                    ? () => Navigator.pop(context, photo)
                                    : () => setState(() {
                                        if (widget.selectionMultipleCommande) {
                                          if (selectionnee) {
                                            _photosSelectionnees.remove(photo);
                                          } else {
                                            _photosSelectionnees.add(photo);
                                          }
                                        } else {
                                          _photosSelectionnees
                                            ..clear()
                                            ..add(photo);
                                        }
                                      }),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    _PhotoZoom(
                                      chemin: widget.photosPubliques == null
                                          ? photo
                                          : _urlsPhotosPubliques[photo]!,
                                    ),
                                    if (widget.photosPubliques != null)
                                      Positioned(
                                        top: 16,
                                        right: 16,
                                        child: Material(
                                          color: Colors.white,
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),
                                          child: Checkbox(
                                            value: selectionnee,
                                            semanticLabel:
                                                'Sélectionner cette photo',
                                            onChanged: (valeur) => setState(() {
                                              if (valeur == true) {
                                                _photosSelectionnees.add(photo);
                                              } else {
                                                _photosSelectionnees.remove(
                                                  photo,
                                                );
                                              }
                                            }),
                                          ),
                                        ),
                                      )
                                    else if (selectionnee)
                                      const Positioned(
                                        top: 16,
                                        right: 16,
                                        child: Icon(
                                          Icons.check_circle,
                                          color: Colors.green,
                                          size: 40,
                                          semanticLabel: 'Photo sélectionnée',
                                        ),
                                      ),
                                  ],
                                ),
                              );
                            },
                          ),
                  ),
                  if (_photos.isNotEmpty)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        IconButton(
                          tooltip: 'Photo précédente',
                          onPressed: _index == 0
                              ? null
                              : () => _pages.previousPage(
                                  duration: const Duration(milliseconds: 200),
                                  curve: Curves.easeInOut,
                                ),
                          icon: const Icon(Icons.chevron_left),
                        ),
                        Flexible(
                          child: Text(
                            widget.selectionCommande
                                ? '${_index + 1} / ${_photos.length} · Touchez la photo pour la choisir'
                                : '${_index + 1} / ${_photos.length} · Pincez pour zoomer',
                            textAlign: TextAlign.center,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Photo suivante',
                          onPressed: _index + 1 >= _photos.length
                              ? null
                              : () => _pages.nextPage(
                                  duration: const Duration(milliseconds: 200),
                                  curve: Curves.easeInOut,
                                ),
                          icon: const Icon(Icons.chevron_right),
                        ),
                      ],
                    ),
                  if (widget.utiliserPhotoAffichee && _photos.isNotEmpty)
                    FilledButton(
                      onPressed: () => Navigator.pop(context, _photos[_index]),
                      child: const Text('UTILISER CETTE PHOTO'),
                    ),
                  if (widget.confirmerSelectionCommande && _photos.isNotEmpty)
                    FilledButton(
                      onPressed:
                          _photosSelectionnees.isEmpty &&
                              widget.photosPubliques == null
                          ? null
                          : () {
                              if (widget.selectionMultipleCommande) {
                                Navigator.pop(
                                  context,
                                  _photos
                                      .where(_photosSelectionnees.contains)
                                      .toList(),
                                );
                              } else {
                                Navigator.pop(
                                  context,
                                  _photosSelectionnees.single,
                                );
                              }
                            },
                      child: const Text('VALIDER LA SÉLECTION'),
                    ),
                  if (widget.selectionMultipleCommande && _photos.isEmpty)
                    FilledButton(
                      onPressed: () => Navigator.pop(context, <String>[]),
                      child: const Text('AJOUTER SANS PHOTO'),
                    ),
                  if (widget.gestion)
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: _operation ? null : _ajouter,
                          icon: const Icon(Icons.add_photo_alternate_outlined),
                          label: Text(
                            _progressionAjout ?? 'AJOUTER DES PHOTOS',
                          ),
                        ),
                        if (_photos.isNotEmpty) ...[
                          OutlinedButton.icon(
                            onPressed:
                                _operation || _photos[_index] == _principale
                                ? null
                                : () => _modifier('principale'),
                            icon: const Icon(Icons.star_outline),
                            label: Text(
                              _photos[_index] == _principale
                                  ? 'PHOTO PRINCIPALE'
                                  : 'DÉFINIR PRINCIPALE',
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: _operation
                                ? null
                                : () => _modifier('retirer'),
                            icon: const Icon(Icons.delete_outline),
                            label: const Text('RETIRER'),
                          ),
                        ],
                      ],
                    ),
                  const SizedBox(height: 12),
                ],
              ),
      ),
    );
  }
}

class _PhotoZoom extends StatelessWidget {
  const _PhotoZoom({required this.chemin});
  final String chemin;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<String>(
      future: Supa.urlImage(chemin),
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Center(child: Text('Photo indisponible : ${snapshot.error}'));
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return InteractiveViewer(
          minScale: 1,
          maxScale: 5,
          child: Center(
            child: CachedNetworkImage(
              imageUrl: snapshot.data!,
              cacheKey: cleCachePhotoProduit(snapshot.data!),
              cacheManager: cachePhotosProduits,
              fit: BoxFit.contain,
              memCacheWidth: 1200,
              placeholder: (_, _) => const Center(
                child: Icon(
                  Icons.image_outlined,
                  size: 48,
                  color: Colors.white70,
                ),
              ),
              errorWidget: (_, _, error) => Center(
                child: Text('Photo indisponible : ${texteErreur(error)}'),
              ),
            ),
          ),
        );
      },
    );
  }
}
