import 'dart:async';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';

import 'app.dart';
import 'heure_cameroun.dart';
import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'commandes_vente.dart';
import 'details_article.dart';
import 'demandes_publicitaires.dart';
import 'elements_import_manquants.dart';
import 'galerie_articles.dart';
import 'indicateurs_article.dart';
import 'liens_partage.dart';
import 'messages_erreur.dart';
import 'photo_commande.dart';
import 'recherche_article.dart';
import 'supabase_service.dart';

Future<List<Produit>> _catalogue() async =>
    Donnees.produits.isEmpty ? Supa.getArticles() : Donnees.produits;

Future<List<Map<String, dynamic>>> _commandesPublicite(String id) async {
  const taille = 100;
  final commandes = <Map<String, dynamic>>[];
  while (true) {
    final page = await Supa.getCommandesVenteByPublicite(
      id,
      limit: taille,
      offset: commandes.length,
    );
    commandes.addAll(page);
    if (page.length < taille) return commandes;
  }
}

Future<void> _ouvrirCommandePublicite(BuildContext context, String id) async {
  try {
    final employe = await Supa.getEmployeConnecte();
    if (employe == null || !employe.actif) {
      throw StateError('Aucun employé actif associé à la session.');
    }
    final commande = await Supa.getCommandeVente(id);
    if (!context.mounted) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => DetailCommandeVentePage(
          commande: commande,
          role: employe.role.trim().toUpperCase(),
        ),
      ),
    );
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Impossible d’ouvrir la commande : ${texteErreur(error)}',
        ),
      ),
    );
  }
}

Map<String, String> _photosPublicite(Map<String, dynamic>? publicite) {
  final articles = publicite?['publicite_articles'];
  if (articles is! List) return const {};
  return {
    for (final element in articles)
      if (element is Map &&
          element['article_code'] != null &&
          element['photo_publicite'] is String)
        element['article_code'].toString(): element['photo_publicite']
            .toString(),
  };
}

Future<Uint8List?> _photoArticle(
  Produit produit, {
  String? photoSelectionnee,
}) async {
  if (photoSelectionnee != null && photoSelectionnee.isNotEmpty) {
    return Supa.telechargerImage(photoSelectionnee);
  }
  final photos = await Supa.getPhotosArticle(produit.code);
  final chemins = [
    ...photos.where((photo) => photo.principale).map((photo) => photo.chemin),
    ...photos.where((photo) => !photo.principale).map((photo) => photo.chemin),
    if (produit.imageUrl != null && produit.imageUrl!.isNotEmpty)
      produit.imageUrl!,
  ];
  for (final chemin in chemins) {
    try {
      return await Supa.telechargerImage(chemin);
    } catch (_) {
      continue;
    }
  }
  return null;
}

class _PhotoPubliciteGeneree {
  const _PhotoPubliciteGeneree(this.produit, this.bytes);

  final Produit produit;
  final Uint8List bytes;
}

class _PhotosPubliciteGenerees {
  const _PhotosPubliciteGenerees(this.photos, this.sansPhoto);

  final List<_PhotoPubliciteGeneree> photos;
  final List<Produit> sansPhoto;
}

enum _ActionPublication { enregistrerPhotos, partagerPhotos, partagerLien }

Future<_ActionPublication?> _choisirPublication(BuildContext context) async {
  final type = await showDialog<bool>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Que souhaitez-vous publier ?'),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Les photos de la publicité'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Le lien public'),
        ),
      ],
    ),
  );
  if (type == null || !context.mounted) return null;
  if (!type) return _ActionPublication.partagerLien;
  return showDialog<_ActionPublication>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Que faire des photos ?'),
      children: [
        SimpleDialogOption(
          onPressed: () =>
              Navigator.pop(context, _ActionPublication.enregistrerPhotos),
          child: const Text('Enregistrer les photos'),
        ),
        SimpleDialogOption(
          onPressed: () =>
              Navigator.pop(context, _ActionPublication.partagerPhotos),
          child: const Text('Partager les photos'),
        ),
      ],
    ),
  );
}

Future<void> _partagerLienPublicite(String publiciteId) async {
  var lien = await Supa.getLienPubliciteRecu(publiciteId);
  if (lien == null || lien['commande_id'] == null) {
    lien = await Supa.preparerPubliciteManuelle(publiciteId);
  } else if (lien['actif'] != true) {
    lien = await Supa.preparerRecuPublic(lien['commande_id'].toString());
  }
  final jeton = lien['jeton'];
  if (jeton is! String) {
    throw const FormatException('Lien de publicité invalide.');
  }
  await SharePlus.instance.share(
    ShareParams(text: lienRecuPublic(jeton).toString()),
  );
}

Future<_PhotosPubliciteGenerees> _genererPhotosPublicite(
  List<Produit> produits, {
  Map<String, String> photosSelectionnees = const {},
}) async {
  final photos = <_PhotoPubliciteGeneree>[];
  final sansPhoto = <Produit>[];
  for (final produit in produits) {
    try {
      final photo = await _photoArticle(
        produit,
        photoSelectionnee: photosSelectionnees[produit.code],
      );
      if (photo == null) {
        sansPhoto.add(produit);
        continue;
      }
      photos.add(
        _PhotoPubliciteGeneree(
          produit,
          photoPubliciteAvecCodeBarres(photo, produit.code),
        ),
      );
    } catch (_) {
      sansPhoto.add(produit);
    }
  }
  return _PhotosPubliciteGenerees(photos, sansPhoto);
}

/// Génère les photos avec leur code-barres puis ouvre le partage.
/// Retourne true quand l'export a été effectué.
Future<bool> exporterPublicite(
  BuildContext context,
  String nom,
  List<Produit> produits, {
  void Function(List<Produit>)? surEchecs,
  Map<String, String> photosSelectionnees = const {},
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final photosGenerees = await _genererPhotosPublicite(
    produits,
    photosSelectionnees: photosSelectionnees,
  );
  surEchecs?.call(photosGenerees.sansPhoto);
  if (photosGenerees.photos.isEmpty) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Aucune photo exportable pour cette sélection.'),
      ),
    );
    return false;
  }
  final fichiers = [
    for (final photo in photosGenerees.photos)
      XFile.fromData(photo.bytes, mimeType: 'image/jpeg'),
  ];
  final noms = [
    for (final photo in photosGenerees.photos) '${photo.produit.code}.jpg',
  ];
  final resultat = await SharePlus.instance.share(
    ShareParams(
      title: nom.isEmpty ? 'Publicité' : nom,
      files: fichiers,
      fileNameOverrides: noms,
    ),
  );
  if (resultat.status == ShareResultStatus.dismissed) return false;
  if (photosGenerees.sansPhoto.isNotEmpty) {
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Sans photo, non exportés : '
          '${photosGenerees.sansPhoto.map((p) => p.nom).join(', ')}',
        ),
      ),
    );
  }
  return true;
}

Future<bool> _enregistrerPhotosPublicite(
  BuildContext context,
  List<Produit> produits, {
  Map<String, String> photosSelectionnees = const {},
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final photos = await _genererPhotosPublicite(
    produits,
    photosSelectionnees: photosSelectionnees,
  );
  if (!context.mounted) return false;
  if (photos.photos.isEmpty) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Aucune photo téléchargeable.')),
    );
    return false;
  }
  final archive = Archive();
  for (var index = 0; index < photos.photos.length; index++) {
    final photo = photos.photos[index];
    final code = photo.produit.code.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final nom =
        '${(index + 1).toString().padLeft(3, '0')}-'
        '${code.isEmpty ? 'article' : code}.jpg';
    archive.addFile(ArchiveFile(nom, photo.bytes.length, photo.bytes));
  }
  final uri = await FilePicker.saveFile(
    fileName: 'photos-publicite.zip',
    bytes: Uint8List.fromList(ZipEncoder().encode(archive)),
    mimeType: 'application/zip',
    dialogTitle: 'Enregistrer les photos de la publicité',
  );
  if ((!kIsWeb && uri == null) || !context.mounted) return false;
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        '${kIsWeb ? 'Téléchargement lancé' : 'Photos enregistrées'} : ${photos.photos.length}.'
        '${photos.sansPhoto.isEmpty ? '' : ' Photos indisponibles : ${photos.sansPhoto.map((p) => p.nom).join(', ')}'}',
      ),
    ),
  );
  return true;
}

class PublicitesPage extends StatefulWidget {
  const PublicitesPage({super.key});

  @override
  State<PublicitesPage> createState() => _PublicitesPageState();
}

class _PublicitesPageState extends State<PublicitesPage> {
  bool _chargement = true;
  bool _occupe = false;
  String? _erreur;
  List<Map<String, dynamic>> _publicites = [];
  String? _userId;
  String? _userRole;

  @override
  void initState() {
    super.initState();
    unawaited(_chargerTout());
  }

  Future<void> _chargerTout() async {
    try {
      final employe = await Supa.getEmployeConnecte();
      if (employe == null || !employe.actif) {
        throw StateError('Aucun employé actif associé à la session.');
      }
      _userId = employe.id;
      _userRole = employe.role;
      await _charger();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  Future<void> _charger() async {
    try {
      final publicites = await Supa.getPublicites();
      if (!mounted) return;
      setState(() {
        _publicites = publicites;
        _erreur = null;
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

  List<String> _codes(Map<String, dynamic> publicite) {
    final lignes =
        [
          ...(publicite['publicite_articles'] as List? ?? const []),
        ].map((e) => Map<String, dynamic>.from(e as Map)).toList()..sort(
          (a, b) => ((a['selection_order'] as num?) ?? 0).compareTo(
            (b['selection_order'] as num?) ?? 0,
          ),
        );
    return lignes.map((e) => e['article_code'].toString()).toList();
  }

  String _titre(Map<String, dynamic> publicite) {
    final nom = publicite['nom']?.toString() ?? '';
    if (nom.trim().isNotEmpty) return nom;
    final date = DateTime.tryParse(publicite['created_at']?.toString() ?? '');
    return date == null
        ? 'Publicité'
        : 'Publicité du ${_date(heureCameroun(date))}';
  }

  String _date(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  Future<void> _ouvrirEditeur([Map<String, dynamic>? publicite]) async {
    final modifie = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PubliciteEditeurPage(
          id: publicite?['id']?.toString(),
          nomInitial: publicite == null
              ? ''
              : publicite['nom']?.toString() ?? '',
          nomClientInitial: publicite?['nom_client']?.toString() ?? '',
          codesInitiaux: publicite == null ? const [] : _codes(publicite),
          photosPubliciteInitiales: _photosPublicite(publicite),
          role: _userRole ?? 'VENDEUR',
          elementsInitiaux: publicite == null
              ? const []
              : lireElementsImportManquants(
                  publicite['elements_import_manquants'],
                ),
          photosClientInitiales: lirePhotosClientAssociees(
            publicite?['photos_client_associees'],
          ),
        ),
      ),
    );
    if (modifie == true) await _charger();
  }

  Future<void> _creerBonCommande(Map<String, dynamic> publicite) async {
    try {
      final catalogue = await _catalogue();
      if (!mounted) return;
      final codes = _codes(publicite);
      final produits = [
        for (final code in codes) ...catalogue.where((p) => p.code == code),
      ];
      if (produits.isEmpty) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Aucun article valide.')));
        return;
      }
      if (!mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => _PageBonCommande(
            publicite: publicite,
            produits: produits,
            role: _userRole!,
            onCommande: _charger,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erreur: ${texteErreur(error)}')));
    }
  }

  Future<void> _reexporter(Map<String, dynamic> publicite) async {
    setState(() => _occupe = true);
    try {
      final catalogue = await _catalogue();
      final produits = [
        for (final code in _codes(publicite))
          ...catalogue.where((produit) => produit.code == code),
      ];
      if (!mounted) return;
      final elements =
          lireElementsImportManquants(publicite['elements_import_manquants'])
            ..removeWhere(
              (element) => element.type == TypeElementManquant.photoNonExportee,
            );
      final fait = await exporterPublicite(
        context,
        _titre(publicite),
        produits,
        photosSelectionnees: _photosPublicite(publicite),
        surEchecs: (echecs) => elements.addAll(
          echecs.map(
            (produit) => ElementImportManquant(
              id: 'export-${produit.code}',
              type: TypeElementManquant.photoNonExportee,
              libelle: produit.nom,
              code: produit.code,
            ),
          ),
        ),
      );
      if (fait) {
        await Supa.marquerPubliciteExportee(
          publicite['id'].toString(),
          elements.map((element) => element.toJson()).toList(),
        );
        await _charger();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Publication impossible : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _publier(Map<String, dynamic> publicite) async {
    final action = await _choisirPublication(context);
    if (!mounted || action == null) return;
    if (action == _ActionPublication.partagerLien) {
      setState(() => _occupe = true);
      try {
        await _partagerLienPublicite(publicite['id'].toString());
        await _charger();
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Publication impossible : ${texteErreur(error)}'),
            ),
          );
        }
      } finally {
        if (mounted) setState(() => _occupe = false);
      }
      return;
    }
    if (action == _ActionPublication.partagerPhotos) {
      await _reexporter(publicite);
      return;
    }
    setState(() => _occupe = true);
    try {
      final catalogue = await _catalogue();
      final produitsParCode = {
        for (final produit in catalogue) produit.code: produit,
      };
      final produits = [
        for (final code in _codes(publicite))
          produitsParCode[code] ?? Produit(code, code, 0, 0, '', 0),
      ];
      if (!mounted) return;
      await _enregistrerPhotosPublicite(
        context,
        produits,
        photosSelectionnees: _photosPublicite(publicite),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Téléchargement impossible : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _assigner(Map<String, dynamic> publicite) async {
    final employes =
        (GestionEmployes.liste.isNotEmpty
                ? GestionEmployes.liste
                : await Supa.getEmployes())
            .where((e) => e.role == 'GESTIONNAIRE' && e.actif)
            .toList();

    if (!mounted) return;
    if (employes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Aucun gestionnaire actif pour assigner.'),
        ),
      );
      return;
    }

    final employe = await showDialog<Employe>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Assigner à un gestionnaire'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final e in employes)
                ListTile(
                  title: Text('${e.nom} ${e.prenom}'.trim()),
                  onTap: () => Navigator.pop(context, e),
                ),
            ],
          ),
        ),
      ),
    );

    if (employe == null) return;

    try {
      await Supa.assignerPublicite(publicite['id'].toString(), employe.id);
      await _charger();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Assignée à ${employe.nom} ${employe.prenom}'.trim()),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erreur: ${texteErreur(error)}')));
    }
  }

  Future<void> _desassigner(Map<String, dynamic> publicite) async {
    try {
      await Supa.desassignerPublicite(publicite['id'].toString());
      await _charger();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Publicité désassignée')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Erreur: ${texteErreur(error)}')));
    }
  }

  Future<void> _supprimer(Map<String, dynamic> publicite) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer la publicité ?'),
        content: Text(
          '${_titre(publicite)}\n\nLes commandes et catalogues liés seront '
          'conservés, mais ne seront plus associés à cette publicité.',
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
    if (confirme != true) return;
    if (!mounted) return;
    setState(() => _occupe = true);
    try {
      await Supa.supprimerPublicite(publicite['id'].toString());
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Suppression impossible : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final desktop = MediaQuery.sizeOf(context).width >= 720;
    final creer = FloatingActionButton.extended(
      onPressed: _occupe ? null : _ouvrirEditeur,
      icon: const Icon(Icons.add),
      label: const Text('Créer une publicité'),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Publicité'),
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Notifications des demandes clients',
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute(
                builder: (_) => const NotificationsDemandesPublicitairesPage(),
              ),
            ),
            icon: const Icon(Icons.notifications_outlined),
          ),
          if (desktop && (_chargement || _erreur != null))
            TextButton.icon(
              onPressed: _occupe ? null : _ouvrirEditeur,
              icon: const Icon(Icons.add),
              label: const Text('Créer une publicité'),
              style: TextButton.styleFrom(foregroundColor: Colors.white),
            ),
        ],
      ),
      floatingActionButton: desktop ? null : creer,
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(child: Text('Impossible de charger : $_erreur'))
          : Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: double.infinity,
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                  itemCount: 1 + (_publicites.isEmpty ? 1 : _publicites.length),
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'HISTORIQUE',
                                style: TextStyle(fontWeight: FontWeight.bold),
                              ),
                            ),
                            if (desktop)
                              FilledButton.icon(
                                onPressed: _occupe ? null : _ouvrirEditeur,
                                icon: const Icon(Icons.add),
                                label: const Text('Créer une publicité'),
                              ),
                          ],
                        ),
                      );
                    }
                    if (_publicites.isEmpty) {
                      return const CadreListeVide(
                        'Aucune publicité. Créez-en une.',
                      );
                    }
                    final publicite = _publicites[index - 1];
                    return _PubliciteHistoriqueCard(
                      key: ValueKey(publicite['id']),
                      publicite: publicite,
                      userRole: _userRole,
                      userId: _userId,
                      occupe: _occupe,
                      onAssigner: _assigner,
                      onDesassigner: _desassigner,
                      onCreerBonCommande: _creerBonCommande,
                      onPublier: _publier,
                      onSupprimer: _supprimer,
                      onOuvrirEditeur: _ouvrirEditeur,
                    );
                  },
                ),
              ),
            ),
    );
  }
}

class _PubliciteHistoriqueCard extends StatefulWidget {
  final Map<String, dynamic> publicite;
  final String? userRole;
  final String? userId;
  final bool occupe;
  final Function(Map<String, dynamic>) onAssigner;
  final Function(Map<String, dynamic>) onDesassigner;
  final Function(Map<String, dynamic>) onCreerBonCommande;
  final Function(Map<String, dynamic>) onPublier;
  final Function(Map<String, dynamic>) onSupprimer;
  final Function(Map<String, dynamic>) onOuvrirEditeur;

  const _PubliciteHistoriqueCard({
    super.key,
    required this.publicite,
    required this.userRole,
    required this.userId,
    required this.occupe,
    required this.onAssigner,
    required this.onDesassigner,
    required this.onCreerBonCommande,
    required this.onPublier,
    required this.onSupprimer,
    required this.onOuvrirEditeur,
  });

  @override
  State<_PubliciteHistoriqueCard> createState() =>
      _PubliciteHistoriqueCardState();
}

class _PubliciteHistoriqueCardState extends State<_PubliciteHistoriqueCard> {
  bool _expandedCommandes = false;
  List<Map<String, dynamic>>? _commandes;
  bool _chargementCommandes = false;
  int? _nombreCommandes;
  bool _erreurNombreCommandes = false;
  bool _expandedDemandes = false;
  bool _chargementDemandes = false;
  String? _erreurDemandes;
  List<Map<String, dynamic>>? _demandes;
  Map<String, dynamic>? _lienRecu;
  String? _erreurLienRecu;
  int _versionChargement = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_chargerNombreCommandes());
    unawaited(_chargerDemandes());
    unawaited(_chargerLienRecu());
  }

  @override
  void didUpdateWidget(covariant _PubliciteHistoriqueCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.publicite != widget.publicite) {
      _versionChargement++;
      _commandes = null;
      _nombreCommandes = null;
      _erreurNombreCommandes = false;
      _chargementCommandes = false;
      _demandes = null;
      _erreurDemandes = null;
      _chargementDemandes = false;
      _lienRecu = null;
      _erreurLienRecu = null;
      unawaited(_chargerNombreCommandes());
      unawaited(_chargerDemandes());
      unawaited(_chargerLienRecu());
      if (_expandedCommandes) unawaited(_chargerCommandes());
    }
  }

  Future<void> _chargerLienRecu() async {
    final version = _versionChargement;
    try {
      final lien = await Supa.getLienPubliciteRecu(
        widget.publicite['id'].toString(),
      );
      if (mounted && version == _versionChargement) {
        setState(() {
          _lienRecu = lien;
          _erreurLienRecu = null;
        });
      }
    } catch (error) {
      if (mounted && version == _versionChargement) {
        setState(() => _erreurLienRecu = texteErreur(error));
      }
    }
  }

  Future<void> _revoquerLien() async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Désactiver le lien public ?'),
        content: const Text('Le lien envoyé au client ne fonctionnera plus.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('RETOUR'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('DÉSACTIVER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    try {
      await Supa.revoquerRecuPublic(widget.publicite['id'].toString());
      await _chargerLienRecu();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Désactivation impossible : ${texteErreur(error)}'),
          ),
        );
      }
    }
  }

  Future<void> _chargerDemandes() async {
    if (_chargementDemandes) return;
    final version = _versionChargement;
    if (mounted) setState(() => _chargementDemandes = true);
    try {
      final demandes = await Supa.listerDemandesPublicite(
        widget.publicite['id'].toString(),
      );
      if (mounted && version == _versionChargement) {
        setState(() {
          _demandes = demandes;
          _erreurDemandes = null;
          _chargementDemandes = false;
        });
      }
    } catch (error) {
      if (mounted && version == _versionChargement) {
        setState(() {
          _erreurDemandes = texteErreur(error);
          _chargementDemandes = false;
        });
      }
    }
  }

  Future<void> _chargerNombreCommandes() async {
    final version = _versionChargement;
    try {
      final nombre = await Supa.countCommandesVenteByPublicite(
        widget.publicite['id'].toString(),
      );
      if (mounted && version == _versionChargement && _commandes == null) {
        setState(() {
          _nombreCommandes = nombre;
          _erreurNombreCommandes = false;
        });
      }
    } catch (error) {
      if (mounted && version == _versionChargement && _commandes == null) {
        setState(() => _erreurNombreCommandes = true);
      }
    }
  }

  Future<void> _chargerCommandes() async {
    if (_commandes != null || _chargementCommandes) return;

    final version = _versionChargement;
    setState(() => _chargementCommandes = true);
    try {
      final publiciteId = widget.publicite['id'].toString();
      final commandes = await _commandesPublicite(publiciteId);

      if (mounted && version == _versionChargement) {
        setState(() {
          _commandes = commandes;
          _nombreCommandes = commandes.length;
          _erreurNombreCommandes = false;
          _chargementCommandes = false;
        });
      }
    } catch (e) {
      if (mounted && version == _versionChargement) {
        setState(() => _chargementCommandes = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erreur: ${texteErreur(e)}')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final publicite = widget.publicite;
    final codesLength = (publicite['publicite_articles'] as List?)?.length ?? 0;
    final badge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xffeee8ff),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        publicite['assigned_to'] == null
            ? 'Assignée à : Non assignée'
            : 'Assignée à : ${(publicite['nom_gestionnaire'] as String?)?.isNotEmpty == true ? publicite['nom_gestionnaire'] : 'Gestionnaire indisponible'}',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
    );
    final titre = InkWell(
      onTap: () => widget.onOuvrirEditeur(publicite),
      child: Text(
        _titre(publicite),
        style: Theme.of(
          context,
        ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
      ),
    );

    return Card(
      color: Colors.white,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: Colors.grey.shade300),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                LayoutBuilder(
                  builder: (context, constraints) => constraints.maxWidth < 560
                      ? Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [titre, const SizedBox(height: 8), badge],
                        )
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(child: titre),
                            const SizedBox(width: 16),
                            Flexible(child: badge),
                          ],
                        ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 16,
                  runSpacing: 4,
                  children: [
                    if ((publicite['nom_createur'] ?? '').toString().isNotEmpty)
                      Text('Créée par ${publicite['nom_createur']}'),
                    Text('$codesLength article(s)'),
                    Text(
                      publicite['derniere_exportation'] == null
                          ? 'Jamais exportée'
                          : 'Exportée le ${_date(DateTime.parse(publicite['derniere_exportation'].toString()))}',
                    ),
                    if (_lienRecu != null)
                      Text(
                        _lienRecu!['actif'] == true
                            ? 'Lien public actif'
                            : 'Lien public désactivé',
                      ),
                    if (_erreurLienRecu != null)
                      Text('Lien public indisponible : $_erreurLienRecu'),
                  ],
                ),
                const SizedBox(height: 16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Tooltip(
                            message: 'Publier à nouveau',
                            child: FilledButton.icon(
                              label: const Text('Publier'),
                              icon: const Icon(Icons.ios_share),
                              onPressed: widget.occupe
                                  ? null
                                  : () => widget.onPublier(publicite),
                            ),
                          ),
                          Tooltip(
                            message: 'Voir / Modifier',
                            child: OutlinedButton.icon(
                              onPressed: widget.occupe
                                  ? null
                                  : () => widget.onOuvrirEditeur(publicite),
                              icon: const Icon(Icons.edit_outlined),
                              label: const Text('Modifier'),
                            ),
                          ),
                        ],
                      ),
                    ),
                    MenuAnchor(
                      menuChildren: [
                        if (_lienRecu?['actif'] == true)
                          MenuItemButton(
                            leadingIcon: const Icon(Icons.link_off),
                            onPressed: widget.occupe ? null : _revoquerLien,
                            child: const Text('Désactiver le lien public'),
                          ),
                        if (widget.userRole == 'PROPRIETAIRE')
                          MenuItemButton(
                            leadingIcon: Icon(
                              publicite['assigned_to'] == null
                                  ? Icons.person_add
                                  : Icons.person_remove,
                            ),
                            onPressed: widget.occupe
                                ? null
                                : () => publicite['assigned_to'] == null
                                      ? widget.onAssigner(publicite)
                                      : widget.onDesassigner(publicite),
                            child: Text(
                              publicite['assigned_to'] == null
                                  ? 'Assigner'
                                  : 'Désassigner',
                            ),
                          ),
                        MenuItemButton(
                          leadingIcon: const Icon(Icons.shopping_cart),
                          onPressed: widget.occupe
                              ? null
                              : () => widget.onCreerBonCommande(publicite),
                          child: const Text('Commande'),
                        ),
                        if (widget.userRole == 'PROPRIETAIRE' ||
                            (widget.userRole == 'GESTIONNAIRE' &&
                                publicite['cree_par'] == widget.userId))
                          MenuItemButton(
                            leadingIcon: const Icon(
                              Icons.delete_outline,
                              color: Colors.red,
                            ),
                            onPressed: widget.occupe
                                ? null
                                : () => widget.onSupprimer(publicite),
                            child: const Text(
                              'Supprimer',
                              style: TextStyle(color: Colors.red),
                            ),
                          ),
                      ],
                      builder: (context, controller, child) => IconButton(
                        tooltip: 'Plus d’actions',
                        onPressed: widget.occupe
                            ? null
                            : () => controller.isOpen
                                  ? controller.close()
                                  : controller.open(),
                        icon: const Icon(Icons.more_vert),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Divider(height: 1, color: Colors.grey.shade300),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: InkWell(
                onTap: () {
                  if (!_expandedCommandes &&
                      _commandes == null &&
                      !_chargementCommandes) {
                    _chargerCommandes();
                  }
                  setState(() => _expandedCommandes = !_expandedCommandes);
                },
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Commandes associées (${_erreurNombreCommandes ? 'indisponible' : _nombreCommandes?.toString() ?? '…'})',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: bleuNuit,
                        ),
                      ),
                    ),
                    Icon(
                      _expandedCommandes
                          ? Icons.expand_less
                          : Icons.expand_more,
                      color: bleuNuit,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_expandedCommandes)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: _chargementCommandes
                  ? const Padding(
                      padding: EdgeInsets.symmetric(vertical: 16),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : _commandes == null || _commandes!.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                      child: Text(
                        'Aucune commande associée',
                        style: TextStyle(
                          fontSize: 12,
                          fontStyle: FontStyle.italic,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final commande in _commandes!)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: InkWell(
                              onTap: () => _ouvrirCommandePublicite(
                                context,
                                commande['id'].toString(),
                              ),
                              child: Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                    color: Colors.grey.shade300,
                                  ),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            commande['reference'] ?? '?',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12,
                                            ),
                                          ),
                                          if (commande['client_nom'] != null)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: 2,
                                              ),
                                              child: Text(
                                                commande['client_nom'],
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                ),
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: 4,
                                            ),
                                            child: Text(
                                              _date(
                                                DateTime.parse(
                                                  commande['cree_le']
                                                      .toString(),
                                                ),
                                              ),
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: Colors.grey.shade600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Divider(height: 1),
                                    ListTile(
                                      leading: Icon(
                                        _demandes?.any(
                                                  (d) =>
                                                      d['statut'] == 'NOUVELLE',
                                                ) ==
                                                true
                                            ? Icons.mark_email_unread
                                            : Icons.mark_email_read_outlined,
                                      ),
                                      title: const Text(
                                        'Nouvelles commandes du client',
                                      ),
                                      subtitle: Text(
                                        _erreurDemandes != null
                                            ? 'Demandes indisponibles : $_erreurDemandes'
                                            : _demandes == null
                                            ? 'Chargement…'
                                            : '${_demandes!.where((d) => d['statut'] == 'NOUVELLE').length} nouvelle(s) · '
                                                  '${_demandes!.where((d) => d['statut'] == 'CONVERTIE').length} convertie(s)',
                                      ),
                                      trailing: Icon(
                                        _expandedDemandes
                                            ? Icons.expand_less
                                            : Icons.expand_more,
                                      ),
                                      onTap: () {
                                        if (_erreurDemandes != null)
                                          unawaited(_chargerDemandes());
                                        setState(
                                          () => _expandedDemandes =
                                              !_expandedDemandes,
                                        );
                                      },
                                    ),
                                    if (_expandedDemandes)
                                      if (_chargementDemandes)
                                        const Center(
                                          child: CircularProgressIndicator(),
                                        )
                                      else if (_demandes?.isEmpty == true)
                                        const ListTile(
                                          title: Text('Aucune demande client.'),
                                        )
                                      else if (_demandes != null)
                                        for (final demande in _demandes!)
                                          ListTile(
                                            title: Text(
                                              '${demande['reference']} · ${demande['statut']}',
                                            ),
                                            subtitle: Text(
                                              '${_date(DateTime.parse(demande['cree_le'].toString()))} · '
                                              '${demande['nombre_articles']} article(s) · ${demande['total']} FCFA',
                                            ),
                                            trailing: const Icon(
                                              Icons.chevron_right,
                                            ),
                                            onTap: () async {
                                              await Navigator.of(
                                                context,
                                              ).push<void>(
                                                MaterialPageRoute(
                                                  builder: (_) =>
                                                      DemandePublicitairePage(
                                                        demandeId: demande['id']
                                                            .toString(),
                                                      ),
                                                ),
                                              );
                                              if (mounted)
                                                await _chargerDemandes();
                                            },
                                          ),
                                    const SizedBox(width: 8),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '${commande['total'] ?? 0} FCFA',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12,
                                            color: rougeC,
                                          ),
                                        ),
                                        Padding(
                                          padding: const EdgeInsets.only(
                                            top: 4,
                                          ),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: _getStatusColor(
                                                commande['statut'],
                                              ).withValues(alpha: 0.1),
                                              borderRadius:
                                                  BorderRadius.circular(3),
                                            ),
                                            child: Text(
                                              commande['statut'] ?? '?',
                                              style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.w500,
                                                color: _getStatusColor(
                                                  commande['statut'],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
        ],
      ),
    );
  }

  String _titre(Map<String, dynamic> publicite) {
    final nom = publicite['nom']?.toString().trim();
    return nom?.isEmpty ?? true ? '(Publicité sans titre)' : nom!;
  }

  String _date(DateTime dt) {
    dt = heureCameroun(dt);
    final today = heureCameroun(DateTime.now());
    final yesterday = today.subtract(const Duration(days: 1));
    final isToday =
        dt.year == today.year && dt.month == today.month && dt.day == today.day;
    final isYesterday =
        dt.year == yesterday.year &&
        dt.month == yesterday.month &&
        dt.day == yesterday.day;

    if (isToday) return 'Aujourd\'hui';
    if (isYesterday) return 'Hier';
    return '${dt.day}/${dt.month}/${dt.year}';
  }

  Color _getStatusColor(String? statut) {
    return switch (statut) {
      'EN_ATTENTE' => Colors.orange,
      'LIVREE' => Colors.green,
      'ANNULEE' => Colors.red,
      'NON_LIVREE' => Colors.amber,
      _ => Colors.grey,
    };
  }
}

class PubliciteEditeurPage extends StatefulWidget {
  const PubliciteEditeurPage({
    super.key,
    this.id,
    this.nomInitial = '',
    this.nomClientInitial = '',
    this.codesInitiaux = const [],
    this.elementsInitiaux = const [],
    this.photosPubliciteInitiales = const {},
    this.photosClientInitiales = const [],
    this.role = 'VENDEUR',
  });

  final String? id;
  final String nomInitial;
  final String nomClientInitial;
  final List<String> codesInitiaux;
  final List<ElementImportManquant> elementsInitiaux;
  final Map<String, String> photosPubliciteInitiales;
  final List<PhotoClientAssociee> photosClientInitiales;
  final String role;

  @override
  State<PubliciteEditeurPage> createState() => _PubliciteEditeurPageState();
}

class _PubliciteEditeurPageState extends State<PubliciteEditeurPage> {
  final _alertesArticles = ControleurAlertesArticles();
  final _nomCtrl = TextEditingController();
  final _nomClientCtrl = TextEditingController();
  final _rechercheCtrl = TextEditingController();
  final Set<String> _selection = {};
  final Map<String, String> _photosPublicite = {};
  final List<ElementImportManquant> _elementsManquants = [];
  final Map<String, Uint8List> _photosImportManquantes = {};
  final List<PhotoClientAssociee> _photosClientAssociees = [];
  final Map<String, ({String code, Uint8List contenu})> _photosClientEnAttente =
      {};
  List<Produit> _catalogueComplet = [];
  Map<String, int> _nombresPhotos = {};
  String? _idPublicite;
  String _recherche = '';
  bool _chargement = true;
  bool _occupe = false;
  List<Map<String, dynamic>>? _commandes;
  bool _chargementCommandes = false;

  @override
  void initState() {
    super.initState();
    _alertesArticles.demarrer();
    _nomCtrl.text = widget.nomInitial;
    _nomClientCtrl.text = widget.nomClientInitial;
    _idPublicite = widget.id;
    _selection.addAll(widget.codesInitiaux);
    _photosPublicite.addAll(widget.photosPubliciteInitiales);
    _elementsManquants.addAll(widget.elementsInitiaux);
    _photosClientAssociees.addAll(widget.photosClientInitiales);
    unawaited(_charger());
    unawaited(_chargerNombresPhotos());
    if (widget.id != null) {
      unawaited(_chargerCommandes());
    }
  }

  @override
  void dispose() {
    _alertesArticles.dispose();
    _nomCtrl.dispose();
    _nomClientCtrl.dispose();
    _rechercheCtrl.dispose();
    super.dispose();
  }

  Future<void> _charger() async {
    try {
      final catalogue = await _catalogue();
      if (!mounted) return;
      setState(() {
        _catalogueComplet = catalogue;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _chargement = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Catalogue indisponible : ${texteErreur(error)}'),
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

  Future<void> _choisirPhotoPublicite(Produit produit) async {
    final chemin = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: produit.code,
          photoInitiale: _photosPublicite[produit.code] ?? produit.imageUrl,
          selectionCommande: true,
          utiliserPhotoAffichee: true,
          titreSelection: 'Choisir la photo publicitaire',
        ),
      ),
    );
    if (chemin == null || !mounted) return;
    setState(() {
      _photosPublicite[produit.code] = chemin;
      _selection.add(produit.code);
    });
  }

  Map<String, String> get _photosPubliciteSelectionnees => {
    for (final entry in _photosPublicite.entries)
      if (_selection.contains(entry.key)) entry.key: entry.value,
  };

  Future<void> _chargerCommandes() async {
    setState(() => _chargementCommandes = true);
    try {
      final publiciteId = widget.id!;
      final commandes = await _commandesPublicite(publiciteId);

      if (mounted) {
        setState(() {
          _commandes = commandes;
          _chargementCommandes = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _chargementCommandes = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de charger les commandes : ${texteErreur(e)}',
            ),
          ),
        );
      }
    }
  }

  void _ajouter(Produit? produit) {
    if (produit == null || !mounted) return;
    setState(() {
      _selection.add(produit.code);
    });
  }

  Future<void> _associerElement(
    ElementImportManquant element, {
    required bool scanner,
  }) async {
    if (element.type == TypeElementManquant.articleAbsentSelection) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Associez une photo non associée à cet article pour le confirmer.',
          ),
        ),
      );
      return;
    }
    final produit = scanner
        ? await scannerArticleCatalogue(context, _catalogueComplet)
        : await choisirArticleManquant(
            context,
            _catalogueComplet,
            role: widget.role,
          );
    if (!mounted || produit == null) return;
    final codeAttendu = element.codeBarres ?? element.code;
    if (codeAttendu != null && codeAttendu != produit.code) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sélectionnez l’article $codeAttendu.')),
      );
      return;
    }
    final contenu = _photosImportManquantes[element.id];
    if (element.photo == null && contenu == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Photo indisponible : importez-la à nouveau.'),
        ),
      );
      return;
    }
    setState(() {
      _selection.add(produit.code);
      _elementsManquants.remove(element);
      _photosImportManquantes.remove(element.id);
      if (contenu != null) {
        _photosClientEnAttente[element.id] = (
          code: produit.code,
          contenu: contenu,
        );
      } else {
        _photosClientAssociees.add(
          PhotoClientAssociee(code: produit.code, photo: element.photo!),
        );
      }
      _elementsManquants.removeWhere(
        (autre) =>
            autre.type == TypeElementManquant.articleAbsentSelection &&
            autre.code == produit.code,
      );
    });
  }

  Future<void> _televerserPhotosImportees(String publiciteId) async {
    for (final entree in _photosImportManquantes.entries.toList()) {
      final index = _elementsManquants.indexWhere(
        (element) => element.id == entree.key,
      );
      if (index < 0) {
        _photosImportManquantes.remove(entree.key);
        continue;
      }
      final element = _elementsManquants[index];
      final chemin = '$publiciteId/${element.id}.jpg';
      await Supa.televerserPhotoImportPublicite(
        chemin: chemin,
        contenu: entree.value,
      );
      _elementsManquants[index] = element.avecPhoto(
        chemin,
        bucket: 'photos-publicites-import',
      );
      _photosImportManquantes.remove(entree.key);
    }
    for (final entree in _photosClientEnAttente.entries.toList()) {
      final chemin = '$publiciteId/${entree.key}.jpg';
      await Supa.televerserPhotoImportPublicite(
        chemin: chemin,
        contenu: entree.value.contenu,
      );
      _photosClientAssociees.add(
        PhotoClientAssociee(code: entree.value.code, photo: chemin),
      );
      _photosClientEnAttente.remove(entree.key);
    }
  }

  Future<void> _importerPhotos() async {
    setState(() => _occupe = true);
    try {
      final fichiers = await ImagePicker().pickMultiImage(
        maxWidth: 1600,
        maxHeight: 1600,
        requestFullMetadata: false,
      );
      if (!mounted || fichiers.isEmpty) return;
      final selectionAvant = Set<String>.from(_selection);
      final codesImportes = <String>{};
      final echecs = <ElementImportManquant>[];
      final photosEchecs = <String, Uint8List>{};
      for (var index = 0; index < fichiers.length; index++) {
        final fichier = fichiers[index];
        try {
          final contenu = await fichier.readAsBytes();
          if (!mounted) return;
          final analyse = await analyserCodeArticlePhoto(contenu);
          if (!mounted) return;
          final codeBarres = analyse.produit?.code;
          final produit = await choisirArticleSurPhoto(
            context,
            contenu,
            _catalogueComplet,
            role: widget.role,
            analyseCode: analyse,
          );
          if (produit != null &&
              !_catalogueComplet.any(
                (article) => article.code == produit.code,
              )) {
            _catalogueComplet.add(produit);
          }
          if (!mounted) return;
          final photo = preparerPhotoCatalogue(contenu);
          if (produit == null) {
            final element = ElementImportManquant(
              id: 'photo-${DateTime.now().microsecondsSinceEpoch}-$index',
              type: TypeElementManquant.photoNonAssociee,
              libelle: fichier.name,
              codeBarres: codeBarres,
            );
            echecs.add(element);
            photosEchecs[element.id] = photo;
          } else if (_photosClientAssociees.any(
                (p) => p.code == produit.code,
              ) ||
              _photosClientEnAttente.values.any(
                (p) => p.code == produit.code,
              ) ||
              codesImportes.contains(produit.code)) {
            codesImportes.add(produit.code);
            final element = ElementImportManquant(
              id: 'photo-${DateTime.now().microsecondsSinceEpoch}-$index',
              type: TypeElementManquant.photoNonAssociee,
              libelle: '${fichier.name} : article déjà associé',
              codeBarres: codeBarres,
            );
            echecs.add(element);
            photosEchecs[element.id] = photo;
          } else {
            codesImportes.add(produit.code);
            final id = 'photo-${DateTime.now().microsecondsSinceEpoch}-$index';
            _photosClientEnAttente[id] = (code: produit.code, contenu: photo);
          }
        } on Exception catch (error) {
          final element = ElementImportManquant(
            id: 'photo-${DateTime.now().microsecondsSinceEpoch}-$index',
            type: TypeElementManquant.photoNonAssociee,
            libelle: '${fichier.name} : ${texteErreur(error)}',
          );
          echecs.add(element);
        }
      }
      if (!mounted) return;
      setState(() {
        _photosImportManquantes.addAll(photosEchecs);
        _selection.addAll(codesImportes);
        _elementsManquants.removeWhere(
          (element) =>
              element.type == TypeElementManquant.articleAbsentSelection &&
              codesImportes.contains(element.code),
        );
        _elementsManquants.addAll(echecs);
        for (final code in selectionAvant.difference(codesImportes)) {
          if (_photosClientAssociees.any((photo) => photo.code == code) ||
              _photosClientEnAttente.values.any(
                (photo) => photo.code == code,
              )) {
            continue;
          }
          if (_elementsManquants.any(
            (element) =>
                element.type == TypeElementManquant.articleAbsentSelection &&
                element.code == code,
          )) {
            continue;
          }
          final produit = _catalogueComplet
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
      });
      if (_idPublicite != null) {
        await _televerserPhotosImportees(_idPublicite!);
        if (mounted) setState(() {});
        await Supa.enregistrerPublicite(
          id: _idPublicite,
          nom: _nomCtrl.text.trim(),
          nomClient: _nomClientCtrl.text.trim().isEmpty
              ? null
              : _nomClientCtrl.text.trim(),
          codes: _produitsSelectionnes.map((produit) => produit.code).toList(),
          elementsImportManquants: _elementsManquants
              .map((element) => element.toJson())
              .toList(),
          photosClientAssociees: _photosClientAssociees
              .where((photo) => _selection.contains(photo.code))
              .map((photo) => photo.toJson())
              .toList(),
          photosPublicite: _photosPubliciteSelectionnees,
        );
      }
    } on Exception catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Importation non enregistrée : ${texteErreur(error)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  List<Produit> get _produitsSelectionnes => [
    for (final code in _selection)
      ..._catalogueComplet.where((produit) => produit.code == code),
  ];

  Future<void> _publier() async {
    final action = await _choisirPublication(context);
    if (!mounted || action == null) return;
    await _enregistrer(publication: action);
  }

  Future<void> _enregistrer({_ActionPublication? publication}) async {
    if (_selection.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sélectionnez au moins un article.')),
      );
      return;
    }
    setState(() => _occupe = true);
    try {
      final nom = _nomCtrl.text.trim();
      final nomClient = _nomClientCtrl.text.trim();
      final produits = _produitsSelectionnes;
      var exportee = false;
      if (publication == _ActionPublication.partagerPhotos) {
        _elementsManquants.removeWhere(
          (element) => element.type == TypeElementManquant.photoNonExportee,
        );
        exportee = await exporterPublicite(
          context,
          nom,
          produits,
          photosSelectionnees: _photosPubliciteSelectionnees,
          surEchecs: (echecs) => _elementsManquants.addAll(
            echecs.map(
              (produit) => ElementImportManquant(
                id: 'export-${produit.code}',
                type: TypeElementManquant.photoNonExportee,
                libelle: produit.nom,
                code: produit.code,
              ),
            ),
          ),
        );
        if (mounted) setState(() {});
        if (!exportee) return;
      } else if (publication == _ActionPublication.enregistrerPhotos) {
        final enregistrees = await _enregistrerPhotosPublicite(
          context,
          produits,
          photosSelectionnees: _photosPubliciteSelectionnees,
        );
        if (!enregistrees) return;
      }
      Future<String> enregistrer({bool signalerPhotosEnAttente = false}) =>
          Supa.enregistrerPublicite(
            id: _idPublicite,
            nom: nom,
            codes: produits.map((produit) => produit.code).toList(),
            exportee: exportee,
            nomClient: nomClient.isEmpty ? null : nomClient,
            elementsImportManquants: [
              ..._elementsManquants.map((element) => element.toJson()),
              if (signalerPhotosEnAttente)
                for (final code
                    in _photosClientEnAttente.values
                        .map((photo) => photo.code)
                        .toSet())
                  if (!_photosClientAssociees.any(
                        (photo) => photo.code == code,
                      ) &&
                      !_elementsManquants.any(
                        (element) =>
                            element.type ==
                                TypeElementManquant.articleAbsentSelection &&
                            element.code == code,
                      ))
                    ElementImportManquant(
                      id: 'attente-$code',
                      type: TypeElementManquant.articleAbsentSelection,
                      libelle:
                          _catalogueComplet
                              .where((produit) => produit.code == code)
                              .firstOrNull
                              ?.nom ??
                          code,
                      code: code,
                    ).toJson(),
            ],
            photosClientAssociees: _photosClientAssociees
                .where((photo) => _selection.contains(photo.code))
                .map((photo) => photo.toJson())
                .toList(),
            photosPublicite: _photosPubliciteSelectionnees,
          );
      _idPublicite = await enregistrer(signalerPhotosEnAttente: true);
      if (_photosImportManquantes.isNotEmpty ||
          _photosClientEnAttente.isNotEmpty) {
        await _televerserPhotosImportees(_idPublicite!);
        await enregistrer();
      }
      if (publication == _ActionPublication.partagerLien) {
        await _partagerLienPublicite(_idPublicite!);
      }
      if (mounted) setState(() {});
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Action impossible : ${texteErreur(error)}')),
      );
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final produits = filtrerArticles(_catalogueComplet, _recherche);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.id == null ? 'Créer une publicité' : 'Modifier'),
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Column(
                    children: [
                      TextField(
                        controller: _nomCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nom de la publicité (optionnel)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _nomClientCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nom du client cible (optionnel)',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _rechercheCtrl,
                        decoration: InputDecoration(
                          labelText: 'Rechercher un article',
                          prefixIcon: const Icon(Icons.search),
                          border: const OutlineInputBorder(),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (scannerCodeBarresDisponible)
                                IconButton(
                                  tooltip: 'Scanner un code-barres',
                                  icon: const Icon(Icons.qr_code_scanner),
                                  onPressed: () async => _ajouter(
                                    await scannerArticleCatalogue(
                                      context,
                                      _catalogueComplet,
                                    ),
                                  ),
                                ),
                              IconButton(
                                tooltip: 'Importer plusieurs photos',
                                icon: const Icon(Icons.photo_camera_outlined),
                                onPressed: _occupe ? null : _importerPhotos,
                              ),
                            ],
                          ),
                        ),
                        onChanged: (valeur) =>
                            setState(() => _recherche = valeur),
                      ),
                      // Affichage des commandes associées
                      if (widget.id != null &&
                          !_chargementCommandes &&
                          _commandes != null &&
                          _commandes!.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: Colors.blue.shade50,
                              border: Border.all(color: Colors.blue.shade200),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'Commandes créées depuis cette publicité:',
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                for (final commande in _commandes!)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 6),
                                    child: InkWell(
                                      onTap: () => _ouvrirCommandePublicite(
                                        context,
                                        commande['id'].toString(),
                                      ),
                                      child: Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.spaceBetween,
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '${commande['reference']} • ${commande['client_nom'] ?? '?'} • ${commande['articles_count'] ?? 0} art.',
                                              style: const TextStyle(
                                                fontSize: 10,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            '${commande['total'] ?? 0} FCFA',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: rougeC,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 4,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: _getStatusColor(
                                                commande['statut'],
                                              ).withOpacity(0.1),
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                            child: Text(
                                              commande['statut'] ?? '?',
                                              style: TextStyle(
                                                fontSize: 8,
                                                fontWeight: FontWeight.w500,
                                                color: _getStatusColor(
                                                  commande['statut'],
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            _dateFormatted(
                                              DateTime.parse(
                                                commande['cree_le'].toString(),
                                              ),
                                            ),
                                            style: TextStyle(
                                              fontSize: 8,
                                              color: Colors.grey.shade600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: produits.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return Column(
                          children: [
                            ListeElementsImportManquants(
                              elements: _elementsManquants,
                              catalogue: _catalogueComplet,
                              photosLocales: _photosImportManquantes,
                              occupe: _occupe,
                              onAssocier: (element) =>
                                  _associerElement(element, scanner: false),
                              onScanner: (element) =>
                                  _associerElement(element, scanner: true),
                              onSupprimer: (element) => setState(() {
                                _photosImportManquantes.remove(element.id);
                                if (element.type ==
                                        TypeElementManquant
                                            .articleAbsentSelection &&
                                    element.code != null) {
                                  _selection.remove(element.code);
                                  _elementsManquants.removeWhere(
                                    (e) => e.code == element.code,
                                  );
                                } else {
                                  _elementsManquants.remove(element);
                                }
                              }),
                            ),
                            if (produits.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(16),
                                child: CadreListeVide('Aucun article trouvé.'),
                              ),
                          ],
                        );
                      }
                      final produit = produits[index - 1];
                      return Stack(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 48),
                            child: Row(
                              children: [
                                const SizedBox(width: 16),
                                ArticleImage(
                                  chemin:
                                      _photosPublicite[produit.code] ??
                                      produit.imageUrl,
                                  code: produit.code,
                                  taille: 44,
                                  nombrePhotos: _nombresPhotos[produit.code],
                                  onTap: _occupe
                                      ? null
                                      : () => _choisirPhotoPublicite(produit),
                                ),
                                Expanded(
                                  child: CheckboxListTile(
                                    value: _selection.contains(produit.code),
                                    title: Text(produit.nom),
                                    subtitle: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(produit.code),
                                        DetailsArticle(
                                          produit: produit,
                                          role: widget.role,
                                        ),
                                      ],
                                    ),
                                    onChanged: (valeur) => setState(() {
                                      if (valeur == true) {
                                        _selection.add(produit.code);
                                      } else {
                                        _selection.remove(produit.code);
                                        _elementsManquants.removeWhere(
                                          (element) =>
                                              element.code == produit.code,
                                        );
                                      }
                                    }),
                                  ),
                                ),
                                if (_photosPublicite.containsKey(produit.code))
                                  IconButton(
                                    tooltip: 'Utiliser la photo principale',
                                    onPressed: _occupe
                                        ? null
                                        : () => setState(
                                            () => _photosPublicite.remove(
                                              produit.code,
                                            ),
                                          ),
                                    icon: const Icon(Icons.undo),
                                  ),
                              ],
                            ),
                          ),
                          Positioned(
                            top: 0,
                            right: 0,
                            child: AlertesArticle(
                              stock: produit.stock,
                              controleur: _alertesArticles,
                              code: produit.code,
                              role: widget.role,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      children: [
                        if (widget.id != null) ...[
                          Expanded(
                            child: OutlinedButton(
                              onPressed: _occupe ? null : _enregistrer,
                              child: const Text('ENREGISTRER'),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: widget.id == null
                              ? FilledButton.icon(
                                  onPressed: _occupe ? null : _enregistrer,
                                  icon: const Icon(Icons.save_outlined),
                                  label: const Text('ENREGISTRER'),
                                )
                              : FilledButton.icon(
                                  onPressed: _occupe ? null : _publier,
                                  icon: const Icon(Icons.ios_share),
                                  label: Text('PUBLIER (${_selection.length})'),
                                ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  String _dateFormatted(DateTime dt) {
    dt = heureCameroun(dt);
    final today = heureCameroun(DateTime.now());
    final yesterday = today.subtract(const Duration(days: 1));
    final isToday =
        dt.year == today.year && dt.month == today.month && dt.day == today.day;
    final isYesterday =
        dt.year == yesterday.year &&
        dt.month == yesterday.month &&
        dt.day == yesterday.day;

    if (isToday) return 'Auj.';
    if (isYesterday) return 'Hier';
    return '${dt.day}/${dt.month}';
  }

  Color _getStatusColor(String? statut) {
    return switch (statut) {
      'EN_ATTENTE' => Colors.orange,
      'LIVREE' => Colors.green,
      'ANNULEE' => Colors.red,
      'NON_LIVREE' => Colors.amber,
      _ => Colors.grey,
    };
  }
}

class _PageBonCommande extends StatefulWidget {
  final Map<String, dynamic> publicite;
  final List<Produit> produits;
  final String role;
  final VoidCallback onCommande;

  const _PageBonCommande({
    required this.publicite,
    required this.produits,
    required this.role,
    required this.onCommande,
  });

  @override
  State<_PageBonCommande> createState() => _PageBonCommandeState();
}

class _PageBonCommandeState extends State<_PageBonCommande> {
  final _alertesArticles = ControleurAlertesArticles();
  late Map<String, int> _quantites;
  bool _occupe = false;

  @override
  void initState() {
    super.initState();
    _alertesArticles.demarrer();
    _quantites = {for (final p in widget.produits) p.code: 1};
  }

  @override
  void dispose() {
    _alertesArticles.dispose();
    super.dispose();
  }

  /// Get articles sorted by their position in the ad's article list
  List<Produit> _getOrderedArticles() {
    // Extract codes from publicite_articles and sort by selection_order
    final articlesData =
        (widget.publicite['publicite_articles'] as List?) ?? [];

    // Sort by selection_order, then extract codes
    final sortedArticles = List<Map<String, dynamic>>.from(
      articlesData.cast<Map<String, dynamic>>(),
    );
    sortedArticles.sort((a, b) {
      final orderA = (a['selection_order'] as num?)?.toInt() ?? 999;
      final orderB = (b['selection_order'] as num?)?.toInt() ?? 999;
      return orderA.compareTo(orderB);
    });

    final codesEnOrdre = sortedArticles
        .map((item) => item['article_code'].toString())
        .toList();

    // Split articles into those in ad order and remaining
    final enOrdre = <Produit>[];
    final autres = <Produit>[];

    for (final produit in widget.produits) {
      if (codesEnOrdre.contains(produit.code)) {
        enOrdre.add(produit);
      } else {
        autres.add(produit);
      }
    }

    // Sort articles by their position in the ad
    enOrdre.sort(
      (a, b) =>
          codesEnOrdre.indexOf(a.code).compareTo(codesEnOrdre.indexOf(b.code)),
    );

    return [...enOrdre, ...autres];
  }

  /// Calculate cart items (articles with quantity > 0)
  List<({Produit produit, int quantite})> _getCartItems() {
    final items = <({Produit produit, int quantite})>[];
    for (final produit in widget.produits) {
      final quantite = _quantites[produit.code] ?? 1;
      if (quantite > 0) {
        items.add((produit: produit, quantite: quantite));
      }
    }
    return items;
  }

  Future<void> _showCartDialog() async {
    final cartItems = _getCartItems();
    final total = widget.produits.fold<int>(
      0,
      (sum, p) =>
          sum +
          (p.prixVente *
              ((_quantites[p.code] ?? 1).clamp(0, double.infinity).toInt())),
    );

    if (!mounted) return;
    return showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          'PANIER (${cartItems.length} article${cartItems.length != 1 ? 's' : ''})',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ListeArticlesFiltrable<({Produit produit, int quantite})>(
                articles: cartItems,
                scannerRecherche: true,
                texteRecherche: (item) =>
                    '${item.produit.nom} ${item.produit.code}',
                construire: (context, item) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      ArticleImage(
                        chemin: item.produit.imageUrl,
                        code: item.produit.code,
                        taille: 50,
                        conserverPhotoHistorique: true,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.produit.nom,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            DetailsArticle(
                              produit: item.produit,
                              role: widget.role,
                              quantite: item.quantite,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${item.quantite}x',
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${item.produit.prixVente * item.quantite} FCFA',
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                    ],
                  ),
                ),
              ),
              const Divider(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Total:',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                  Text(
                    '$total FCFA',
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: rougeC,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('CONTINUER SHOPPING'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: bleuNuit),
            onPressed: () {
              Navigator.pop(context);
              _ouvrirFormulairePrincipale();
            },
            child: const Text('CRÉER COMMANDE'),
          ),
        ],
      ),
    );
  }

  Future<void> _ouvrirFormulairePrincipale() async {
    final cartItems = _getCartItems();
    if (cartItems.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sélectionnez au moins un article.')),
      );
      return;
    }

    // Build quantities map for pre-filling
    final quantitesInitiales = <String, int>{
      for (final item in cartItems) item.produit.code: item.quantite,
    };

    if (!mounted) return;
    final resultat = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NouvelleCommandeVentePage(
          role: widget.role,
          quantitesInitiales: quantitesInitiales,
          clientInitial:
              (widget.publicite['nom_client']?.toString().trim().isNotEmpty ??
                  false)
              ? widget.publicite['nom_client'].toString()
              : null,
          publiciteId: widget.publicite['id'].toString(),
          elementsManquantsInitiaux: lireElementsImportManquants(
            widget.publicite['elements_import_manquants'],
          ),
          photosClientInitiales: lirePhotosClientAssociees(
            widget.publicite['photos_client_associees'],
          ),
        ),
      ),
    );

    if (resultat == true && mounted) {
      widget.onCommande();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Commande créée avec succès')),
      );
      Navigator.pop(context);
    }
  }

  Future<void> _creerCommande() async {
    // This method now opens the form instead of creating directly
    await _ouvrirFormulairePrincipale();
  }

  @override
  Widget build(BuildContext context) {
    final orderedArticles = _getOrderedArticles();
    final cartItems = _getCartItems();
    final total = widget.produits.fold<int>(
      0,
      (sum, p) => sum + (p.prixVente * (_quantites[p.code] ?? 1)),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Bon de commande'),
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  widget.publicite['nom'] ?? 'Publicité',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 16),
                ListeArticlesFiltrable<Produit>(
                  articles: orderedArticles,
                  texteRecherche: (produit) => '${produit.nom} ${produit.code}',
                  construire: (context, produit) => Card(
                    child: Stack(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(10, 10, 58, 10),
                          child: Row(
                            children: [
                              ArticleImage(
                                chemin: produit.imageUrl,
                                code: produit.code,
                                taille: 60,
                                conserverPhotoHistorique: true,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      produit.nom,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    Text(
                                      '${produit.prixVente} FCFA',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                    DetailsArticle(
                                      produit: produit,
                                      role: widget.role,
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(
                                width: 70,
                                child: TextField(
                                  textAlign: TextAlign.center,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  onChanged: (v) => setState(
                                    () => _quantites[produit.code] =
                                        int.tryParse(v) ?? 1,
                                  ),
                                  controller: TextEditingController(
                                    text: '${_quantites[produit.code]}',
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Positioned(
                          top: 0,
                          right: 0,
                          child: AlertesArticle(
                            stock: produit.stock,
                            controleur: _alertesArticles,
                            code: produit.code,
                            role: widget.role,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              border: Border(top: BorderSide(color: Colors.grey.shade300)),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Text(
                        'Total:',
                        style: TextStyle(fontWeight: FontWeight.bold),
                      ),
                      Text(
                        '$total FCFA',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 18,
                          color: rougeC,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _occupe ? null : _showCartDialog,
                          child: Text(
                            'PANIER (${cartItems.length})',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton(
                          onPressed: _occupe ? null : _creerCommande,
                          style: FilledButton.styleFrom(
                            backgroundColor: bleuNuit,
                          ),
                          child: _occupe
                              ? const SizedBox(
                                  height: 20,
                                  width: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Text('CRÉER COMMANDE'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
