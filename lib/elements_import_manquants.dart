import 'dart:typed_data';

import 'package:flutter/material.dart';

import 'app.dart';
import 'article_image.dart';
import 'details_article.dart';
import 'recherche_article.dart';
import 'supabase_service.dart';

enum TypeElementManquant {
  photoNonAssociee,
  photoNonExportee,
  articleAbsentSelection,
}

class PhotoClientAssociee {
  const PhotoClientAssociee({required this.code, required this.photo});

  final String code;
  final String photo;

  Map<String, String> toJson() => {'code': code, 'photo': photo};
}

List<PhotoClientAssociee> lirePhotosClientAssociees(Object? valeur) {
  if (valeur == null) return [];
  if (valeur is! List) {
    throw const FormatException('Liste des photos client invalide.');
  }
  final photos = <PhotoClientAssociee>[];
  final chemins = <String>{};
  for (final element in valeur) {
    if (element is! Map ||
        element['code'] is! String ||
        (element['code'] as String).trim().isEmpty ||
        element['photo'] is! String ||
        (element['photo'] as String).isEmpty ||
        !chemins.add(element['photo'] as String)) {
      throw const FormatException('Photo client associée invalide.');
    }
    photos.add(
      PhotoClientAssociee(
        code: element['code'] as String,
        photo: element['photo'] as String,
      ),
    );
  }
  return photos;
}

class ElementImportManquant {
  const ElementImportManquant({
    required this.id,
    required this.type,
    required this.libelle,
    this.code,
    this.codeBarres,
    this.photo,
    this.photoBucket,
    this.quantite,
  });

  final String id;
  final TypeElementManquant type;
  final String libelle;
  final String? code;
  final String? codeBarres;
  final String? photo;
  final String? photoBucket;
  final int? quantite;

  factory ElementImportManquant.fromJson(Object? valeur) {
    if (valeur is! Map ||
        valeur['id'] is! String ||
        (valeur['id'] as String).isEmpty ||
        valeur['type'] is! String ||
        valeur['libelle'] is! String ||
        (valeur['libelle'] as String).isEmpty ||
        (valeur['code'] != null && valeur['code'] is! String) ||
        (valeur['code_barres'] != null && valeur['code_barres'] is! String) ||
        (valeur['photo'] != null && valeur['photo'] is! String) ||
        (valeur['photo_source_publicite'] != null &&
            (valeur['photo_source_publicite'] is! String ||
                valeur['photo'] != null)) ||
        (valeur['quantite'] != null &&
            (valeur['quantite'] is! int || (valeur['quantite'] as int) <= 0)) ||
        (valeur['photo_bucket'] != null &&
            !const [
              'brouillons-vente',
              'photos-publicites-import',
            ].contains(valeur['photo_bucket']))) {
      throw const FormatException('Élément non importé invalide.');
    }
    final types = TypeElementManquant.values.where(
      (type) => type.name == valeur['type'],
    );
    if (types.isEmpty) {
      throw const FormatException('Type d’élément non importé invalide.');
    }
    return ElementImportManquant(
      id: valeur['id'] as String,
      type: types.first,
      libelle: valeur['libelle'] as String,
      code: valeur['code'] as String?,
      codeBarres: valeur['code_barres'] as String?,
      photo: (valeur['photo'] ?? valeur['photo_source_publicite']) as String?,
      photoBucket: valeur['photo_source_publicite'] != null
          ? 'photos-publicites-import'
          : valeur['photo_bucket'] as String?,
      quantite: valeur['quantite'] as int?,
    );
  }

  Map<String, Object> toJson() {
    final code = this.code;
    final codeBarres = this.codeBarres;
    final photo = this.photo;
    final photoBucket = this.photoBucket;
    final quantite = this.quantite;
    return {
      'id': id,
      'type': type.name,
      'libelle': libelle,
      if (code != null) 'code': code,
      if (codeBarres != null) 'code_barres': codeBarres,
      if (photo != null) 'photo': photo,
      if (photoBucket != null) 'photo_bucket': photoBucket,
      if (quantite != null) 'quantite': quantite,
    };
  }

  ElementImportManquant avecPhoto(String chemin, {String? bucket}) =>
      ElementImportManquant(
        id: id,
        type: type,
        libelle: libelle,
        code: code,
        codeBarres: codeBarres,
        photo: chemin,
        photoBucket: bucket ?? photoBucket,
        quantite: quantite,
      );

  ElementImportManquant avecQuantite(int quantite) => ElementImportManquant(
    id: id,
    type: type,
    libelle: libelle,
    code: code,
    codeBarres: codeBarres,
    photo: photo,
    photoBucket: photoBucket,
    quantite: quantite,
  );
}

List<ElementImportManquant> lireElementsImportManquants(Object? valeur) {
  if (valeur == null) return [];
  if (valeur is! List) {
    throw const FormatException('Liste des éléments non importés invalide.');
  }
  final elements = valeur.map(ElementImportManquant.fromJson).toList();
  if (elements.map((e) => e.id).toSet().length != elements.length) {
    throw const FormatException('Éléments non importés en double.');
  }
  return elements;
}

Future<Produit?> choisirArticleManquant(
  BuildContext context,
  List<Produit> catalogue, {
  String role = 'VENDEUR',
}) {
  var recherche = '';
  return showModalBottomSheet<Produit>(
    context: context,
    isScrollControlled: true,
    builder: (context) => StatefulBuilder(
      builder: (context, actualiser) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: Column(
            children: [
              TextField(
                decoration: InputDecoration(
                  labelText: 'Rechercher un article',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: scannerCodeBarresDisponible
                      ? IconButton(
                          tooltip: 'Scanner un code-barres',
                          onPressed: () async {
                            final code = await ouvrirScannerCodeBarres(context);
                            if (code != null) {
                              actualiser(() => recherche = code.trim());
                            }
                          },
                          icon: const Icon(Icons.qr_code_scanner),
                        )
                      : null,
                ),
                onChanged: (valeur) => actualiser(() => recherche = valeur),
              ),
              Expanded(
                child: ListView(
                  children: [
                    for (final produit in filtrerArticles(catalogue, recherche))
                      ListTile(
                        title: Text(produit.nom),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Code ${produit.code}'),
                            DetailsArticle(produit: produit, role: role),
                          ],
                        ),
                        onTap: () => Navigator.pop(context, produit),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class ListeElementsImportManquants extends StatelessWidget {
  const ListeElementsImportManquants({
    super.key,
    required this.elements,
    required this.catalogue,
    required this.onSupprimer,
    required this.onAssocier,
    required this.onScanner,
    this.autorise,
    this.onAutorise,
    this.occupe = false,
    this.photosLocales = const {},
  });

  final List<ElementImportManquant> elements;
  final Iterable<Produit> catalogue;
  final void Function(ElementImportManquant) onSupprimer;
  final void Function(ElementImportManquant) onAssocier;
  final void Function(ElementImportManquant) onScanner;
  final bool? autorise;
  final ValueChanged<bool>? onAutorise;
  final bool occupe;
  final Map<String, Uint8List> photosLocales;

  @override
  Widget build(BuildContext context) {
    if (elements.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Éléments non importés',
          style: TextStyle(
            color: Colors.red.shade800,
            fontWeight: FontWeight.bold,
          ),
        ),
        ListeArticlesFiltrable<ElementImportManquant>(
          articles: elements,
          scannerRecherche: true,
          texteRecherche: (element) =>
              '${element.libelle} ${element.code ?? ''} ${element.codeBarres ?? ''}',
          construire: (context, element) => Card(
            color: Colors.red.shade50,
            child: ListTile(
              leading:
                  element.photo != null || photosLocales[element.id] != null
                  ? _ApercuPhotoImportManquant(
                      photoLocale: photosLocales[element.id],
                      chemin: element.photo,
                      bucket: element.photoBucket ?? 'brouillons-vente',
                    )
                  : element.type == TypeElementManquant.articleAbsentSelection
                  ? ArticleImage(
                      chemin: catalogue
                          .where((produit) => produit.code == element.code)
                          .firstOrNull
                          ?.imageUrl,
                      code: element.code,
                      conserverPhotoHistorique: true,
                    )
                  : null,
              title: Text(
                element.libelle,
                style: TextStyle(color: Colors.red.shade800),
              ),
              subtitle: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.cancel, color: Colors.red.shade800, size: 18),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(switch (element.type) {
                          TypeElementManquant.photoNonAssociee =>
                            'Photo non associée à un article',
                          TypeElementManquant.photoNonExportee =>
                            'Photo non exportée',
                          TypeElementManquant.articleAbsentSelection =>
                            'Article absent des photos importées',
                        }, style: TextStyle(color: Colors.red.shade800)),
                      ),
                    ],
                  ),
                  if (element.codeBarres ??
                          (element.type ==
                                  TypeElementManquant.articleAbsentSelection
                              ? element.code
                              : null)
                      case final codeBarres?)
                    Text(
                      'Code-barres : $codeBarres',
                      style: TextStyle(
                        color: Colors.red.shade800,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                ],
              ),
              trailing: Wrap(
                children: [
                  IconButton(
                    tooltip: 'Associer manuellement',
                    onPressed: occupe ? null : () => onAssocier(element),
                    icon: const Icon(Icons.search),
                  ),
                  if (scannerCodeBarresDisponible)
                    IconButton(
                      tooltip: 'Associer par scan',
                      onPressed: occupe ? null : () => onScanner(element),
                      icon: const Icon(Icons.qr_code_scanner),
                    ),
                  IconButton(
                    tooltip: 'Supprimer l’élément non importé',
                    onPressed: occupe ? null : () => onSupprimer(element),
                    icon: const Icon(Icons.delete_outline),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (autorise != null && onAutorise != null)
          CheckboxListTile(
            value: autorise,
            onChanged: occupe ? null : (value) => onAutorise!(value == true),
            title: const Text(
              'Autoriser la commande malgré les éléments non importés',
            ),
            subtitle: const Text(
              'Les articles absents des photos sont exclus tant qu’ils ne sont pas associés ; les photos non associées ne sont pas ajoutées.',
            ),
          ),
      ],
    );
  }
}

class _ApercuPhotoImportManquant extends StatefulWidget {
  const _ApercuPhotoImportManquant({
    required this.photoLocale,
    required this.chemin,
    required this.bucket,
  });

  final Uint8List? photoLocale;
  final String? chemin;
  final String bucket;

  @override
  State<_ApercuPhotoImportManquant> createState() =>
      _ApercuPhotoImportManquantState();
}

class _ApercuPhotoImportManquantState
    extends State<_ApercuPhotoImportManquant> {
  late Future<Uint8List>? _photo;

  @override
  void initState() {
    super.initState();
    _photo = _charger();
  }

  @override
  void didUpdateWidget(covariant _ApercuPhotoImportManquant oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photoLocale != widget.photoLocale ||
        oldWidget.chemin != widget.chemin ||
        oldWidget.bucket != widget.bucket) {
      _photo = _charger();
    }
  }

  Future<Uint8List>? _charger() {
    if (widget.photoLocale case final photo?) return Future.value(photo);
    final chemin = widget.chemin;
    if (chemin == null) return null;
    return switch (widget.bucket) {
      'brouillons-vente' => Supa.telechargerPhotoBrouillon(chemin),
      'photos-publicites-import' => Supa.telechargerPhotoImportPublicite(
        chemin,
      ),
      _ => Future.error(StateError('Stockage de photo non autorisé.')),
    };
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 56,
    height: 56,
    child: FutureBuilder<Uint8List>(
      future: _photo,
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.memory(snapshot.data!, fit: BoxFit.cover),
          );
        }
        if (snapshot.hasError) {
          return Tooltip(
            message: 'Photo indisponible : ${snapshot.error}',
            child: Icon(
              Icons.broken_image_outlined,
              color: Colors.red.shade800,
            ),
          );
        }
        return Icon(Icons.image_outlined, color: Colors.red.shade400);
      },
    ),
  );
}
