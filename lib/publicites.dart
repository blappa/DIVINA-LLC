import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'liens_partage.dart';
import 'messages_erreur.dart';
import 'photo_commande.dart';
import 'recherche_article.dart';
import 'supabase_service.dart';
import 'whatsapp.dart';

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

enum _ActionPartage { enregistrer, partagerPhotos, partagerLien }

/// Active le lien public de la publicité et renvoie ses informations.
Future<Map<String, dynamic>> _publierLienPublicite(String publiciteId) async {
  var lien = await Supa.getLienPubliciteRecu(publiciteId);
  if (lien == null || lien['commande_id'] == null) {
    lien = await Supa.preparerPubliciteManuelle(publiciteId);
  } else if (lien['actif'] != true) {
    lien = await Supa.preparerRecuPublic(lien['commande_id'].toString());
  }
  if (lien['jeton'] is! String) {
    throw const FormatException('Lien de publicité invalide.');
  }
  return lien;
}

String? _adresseLien(Map<String, dynamic>? lien) =>
    lien?['actif'] == true && lien?['jeton'] is String
    ? lienRecuPublic(lien!['jeton'] as String).toString()
    : null;

Future<void> _copierLien(BuildContext context, String adresse) async {
  await Clipboard.setData(ClipboardData(text: adresse));
  if (!context.mounted) return;
  ScaffoldMessenger.of(
    context,
  ).showSnackBar(const SnackBar(content: Text('Lien copié.')));
}

Future<void> _posterLien(
  BuildContext context,
  String adresse,
  String nom,
) async {
  var message = nom.isEmpty
      ? 'Découvrez notre sélection DIVINA LLC !'
      : 'Découvrez $nom chez DIVINA LLC !';
  final texte = await showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Poster la publicité'),
      content: TextFormField(
        initialValue: message,
        minLines: 2,
        maxLines: 5,
        decoration: const InputDecoration(labelText: 'Message de publication'),
        onChanged: (valeur) => message = valeur,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, message.trim()),
          child: const Text('Choisir une application'),
        ),
      ],
    ),
  );
  if (texte == null || !context.mounted) return;
  try {
    await SharePlus.instance.share(
      ShareParams(text: texte.isEmpty ? adresse : '$texte\n\n$adresse'),
    );
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Partage impossible : ${texteErreur(error)}')),
    );
  }
}

Future<bool> _partagerPublicite(
  BuildContext context, {
  required String nom,
  required List<Produit> produits,
  required Map<String, String> photos,
  String? lien,
  void Function(List<Produit>)? surEchecs,
}) async {
  final action = await showModalBottomSheet<_ActionPartage>(
    context: context,
    useSafeArea: true,
    builder: (context) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.download_outlined),
          title: const Text('Enregistrer les photos'),
          subtitle: const Text('Photos sélectionnées avec leur code-barres'),
          onTap: () => Navigator.pop(context, _ActionPartage.enregistrer),
        ),
        ListTile(
          leading: const Icon(Icons.share_outlined),
          title: const Text('Partager les photos'),
          subtitle: const Text('WhatsApp, Messenger et autres applications'),
          onTap: () => Navigator.pop(context, _ActionPartage.partagerPhotos),
        ),
        ListTile(
          leading: const Icon(Icons.link),
          title: const Text('Partager le lien public'),
          subtitle: lien == null
              ? const Text('Publiez la publicité pour activer le lien')
              : null,
          enabled: lien != null,
          onTap: lien == null
              ? null
              : () => Navigator.pop(context, _ActionPartage.partagerLien),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Fermer'),
        ),
      ],
    ),
  );
  if (action == null || !context.mounted) return false;
  if (action == _ActionPartage.enregistrer) {
    return _enregistrerPhotosIndividuelles(
      context,
      produits,
      photosSelectionnees: photos,
    );
  }
  if (action == _ActionPartage.partagerLien && lien != null) {
    await SharePlus.instance.share(ShareParams(text: lien));
    return false;
  }
  return exporterPublicite(
    context,
    nom,
    produits,
    photosSelectionnees: photos,
    surEchecs: surEchecs,
  );
}

Future<bool> _enregistrerPhotosIndividuelles(
  BuildContext context,
  List<Produit> produits, {
  required Map<String, String> photosSelectionnees,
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
  var enregistrees = 0;
  for (final photo in photos.photos) {
    final code = photo.produit.code.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final uri = await FilePicker.saveFile(
      fileName: '${code.isEmpty ? 'article' : code}.jpg',
      bytes: photo.bytes,
      mimeType: 'image/jpeg',
      dialogTitle: 'Enregistrer la photo de ${photo.produit.nom}',
    );
    if (!context.mounted) return false;
    if (!kIsWeb && uri == null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Enregistrement annulé : $enregistrees photo(s).'),
        ),
      );
      return false;
    }
    enregistrees++;
  }
  messenger.showSnackBar(
    SnackBar(
      content: Text(
        '${kIsWeb ? 'Téléchargement lancé' : 'Photos enregistrées'} : $enregistrees.'
        '${photos.sansPhoto.isEmpty ? '' : ' Photos indisponibles : ${photos.sansPhoto.map((p) => p.nom).join(', ')}'}',
      ),
    ),
  );
  return true;
}

PubliciteEditeurPage _editeurPublicite(
  Map<String, dynamic>? publicite,
  String role, {
  List<String> codes = const [],
  String? demandeId,
}) => PubliciteEditeurPage(
  id: publicite?['id']?.toString(),
  nomInitial: publicite?['nom']?.toString() ?? '',
  nomClientInitial: publicite?['nom_client']?.toString() ?? '',
  articlesCiblesInitial: publicite?['articles_cibles'] == true,
  codesInitiaux: codes,
  photosPubliciteInitiales: _photosPublicite(publicite),
  role: role,
  elementsInitiaux: publicite == null
      ? const []
      : lireElementsImportManquants(publicite['elements_import_manquants']),
  photosClientInitiales: lirePhotosClientAssociees(
    publicite?['photos_client_associees'],
  ),
  origineRecu: publicite?['origine_recu'] == true,
  demandeId: demandeId,
);

List<String> _codesPublicite(Map<String, dynamic> publicite) {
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

/// Écran visé par une notification de commande client.
Future<Widget> destinationNotificationDemande(
  Map<String, dynamic> notification,
  String role,
) async {
  if (role == 'VENDEUR') {
    return DemandePublicitairePage(
      demandeId: notification['demande_id'].toString(),
    );
  }
  final publiciteId = notification['publicite_id'].toString();
  if (notification['type'] != 'ASSIGNATION') {
    return PublicitesPage(publiciteSurbrillance: publiciteId);
  }
  final publicite = (await Supa.getPublicites())
      .where((p) => p['id'].toString() == publiciteId)
      .firstOrNull;
  if (publicite == null) {
    throw StateError('Publicité introuvable ou inaccessible.');
  }
  return _editeurPublicite(
    publicite,
    role,
    codes: _codesPublicite(publicite),
    demandeId: notification['demande_id'].toString(),
  );
}

/// Liste des notifications de commandes clients, puis ouverture de la cible.
Future<void> ouvrirNotificationsDemandes(
  BuildContext context,
  String role,
) async {
  final notification = await Navigator.of(context).push<Map<String, dynamic>>(
    MaterialPageRoute(
      builder: (_) => const NotificationsDemandesPublicitairesPage(),
    ),
  );
  if (notification == null || !context.mounted) return;
  try {
    final destination = await destinationNotificationDemande(
      notification,
      role,
    );
    if (!context.mounted) return;
    await Navigator.of(
      context,
    ).push<Object?>(MaterialPageRoute(builder: (_) => destination));
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Ouverture impossible : ${texteErreur(error)}')),
    );
  }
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

class PublicitesPage extends StatefulWidget {
  const PublicitesPage({super.key, this.publiciteSurbrillance});

  /// Publicité mise en évidence après une notification.
  final String? publiciteSurbrillance;

  @override
  State<PublicitesPage> createState() => _PublicitesPageState();
}

class _PublicitesPageState extends State<PublicitesPage> {
  bool _chargement = true;
  bool _occupe = false;
  bool _afficherArchives = false;
  String? _erreur;
  List<Map<String, dynamic>> _publicites = [];
  Map<String, Map<String, dynamic>> _resume = {};
  String? _surbrillance;
  int _revisionResume = 0;
  Timer? _timerResume;
  String? _userId;
  String? _userRole;
  bool _affiliationActive = false;

  @override
  void initState() {
    super.initState();
    _surbrillance = widget.publiciteSurbrillance;
    unawaited(_chargerTout());
    _timerResume = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_chargerResume()),
    );
  }

  @override
  void dispose() {
    _timerResume?.cancel();
    super.dispose();
  }

  int get _nonLues => _resume.values.fold(
    0,
    (total, ligne) => total + ((ligne['non_lues'] as num?)?.toInt() ?? 0),
  );

  Future<void> _chargerResume() async {
    try {
      final avant = _resume.isEmpty ? null : _nonLues;
      final resume = await Supa.resumeDemandesPublicites();
      if (!mounted) return;
      setState(() {
        _resume = resume;
        _revisionResume++;
      });
      if (avant != null && _nonLues > avant) {
        unawaited(HapticFeedback.vibrate());
        unawaited(SystemSound.play(SystemSoundType.alert));
      }
    } catch (error) {
      debugPrint('Résumé des commandes clients indisponible : $error');
    }
  }

  Future<void> _ouvrirNotifications(String publiciteId) async {
    final notification = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) =>
            NotificationsDemandesPublicitairesPage(publiciteId: publiciteId),
      ),
    );
    if (!mounted) return;
    await _chargerResume();
    if (notification == null || !mounted) return;
    if (notification['type'] != 'ASSIGNATION' && _userRole != 'VENDEUR') {
      setState(() => _surbrillance = notification['publicite_id'].toString());
      return;
    }
    try {
      final destination = await destinationNotificationDemande(
        notification,
        _userRole ?? 'VENDEUR',
      );
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push<Object?>(MaterialPageRoute(builder: (_) => destination));
      if (mounted) await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ouverture impossible : ${texteErreur(error)}')),
      );
    }
  }

  Future<void> _chargerTout() async {
    try {
      final employe = await Supa.getEmployeConnecte();
      if (employe == null || !employe.actif) {
        throw StateError('Aucun employé actif associé à la session.');
      }
      _userId = employe.id;
      _userRole = employe.role;
      if (employe.role == 'PROPRIETAIRE') {
        try {
          final configuration = await Supa.getConfigurationAffiliation();
          _affiliationActive = configuration['actif'] == true;
        } catch (error) {
          debugPrint('Configuration des affiliés indisponible : $error');
        }
      }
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
    unawaited(_chargerResume());
    try {
      final publicites = await Supa.getPublicites(archives: _afficherArchives);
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

  List<String> _codes(Map<String, dynamic> publicite) =>
      _codesPublicite(publicite);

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

  Future<void> _ouvrirEditeur([
    Map<String, dynamic>? publicite,
    String? demandeId,
  ]) async {
    final modifie = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _editeurPublicite(
          publicite,
          _userRole ?? 'VENDEUR',
          codes: publicite == null ? const [] : _codes(publicite),
          demandeId: demandeId,
        ),
      ),
    );
    if (modifie == true) {
      await _charger();
    } else {
      unawaited(_chargerResume());
    }
  }

  Future<void> _partager(Map<String, dynamic> publicite, String? lien) async {
    setState(() => _occupe = true);
    try {
      final catalogue = await _catalogue();
      final parCode = {for (final p in catalogue) p.code: p};
      final produits = [
        for (final code in _codes(publicite))
          parCode[code] ?? Produit(code, code, 0, 0, '', 0),
      ];
      final elements =
          lireElementsImportManquants(publicite['elements_import_manquants'])
            ..removeWhere(
              (element) => element.type == TypeElementManquant.photoNonExportee,
            );
      if (!mounted) return;
      final exportee = await _partagerPublicite(
        context,
        nom: _titre(publicite),
        produits: produits,
        photos: _photosPublicite(publicite),
        lien: lien,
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
      if (exportee) {
        await Supa.marquerPubliciteExportee(
          publicite['id'].toString(),
          elements.map((element) => element.toJson()).toList(),
        );
        await _charger();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Partage impossible : ${texteErreur(error)}')),
      );
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _publier(Map<String, dynamic> publicite) async {
    setState(() => _occupe = true);
    try {
      await _publierLienPublicite(publicite['id'].toString());
      await _charger();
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
          'conservés, mais ne seront plus associés à cette publicité. Les demandes clients et les liens publics associés seront supprimés.',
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

  Future<void> _definirArchive(
    Map<String, dynamic> publicite, {
    required bool archive,
  }) async {
    final action = archive ? 'archiver' : 'restaurer';
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          archive ? 'Archiver la publicité ?' : 'Restaurer la publicité ?',
        ),
        content: Text(
          archive
              ? '« ${_titre(publicite)} » sera déplacée dans les archives.'
              : '« ${_titre(publicite)} » réapparaîtra dans les publicités actives.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(archive ? 'ARCHIVER' : 'RESTAURER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    setState(() => _occupe = true);
    try {
      await Supa.definirArchivePublicite(
        publicite['id'].toString(),
        archive: archive,
      );
      await _charger();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              archive ? 'Publicité archivée.' : 'Publicité restaurée.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '${action[0].toUpperCase()}${action.substring(1)} impossible : ${texteErreur(error)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  /// La publicité visée par une notification apparaît en premier.
  List<Map<String, dynamic>> get _publicitesTriees => [
    ..._publicites.where((p) => p['id'].toString() == _surbrillance),
    ..._publicites.where((p) => p['id'].toString() != _surbrillance),
  ];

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
        actions: [
          if (desktop && !_afficherArchives && (_chargement || _erreur != null))
            TextButton.icon(
              onPressed: _occupe ? null : _ouvrirEditeur,
              icon: const Icon(Icons.add),
              label: const Text('Créer une publicité'),
            ),
        ],
      ),
      floatingActionButton: desktop || _afficherArchives ? null : creer,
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
                        child: Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          alignment: WrapAlignment.spaceBetween,
                          children: [
                            const Text(
                              'PUBLICITÉS',
                              style: TextStyle(fontWeight: FontWeight.bold),
                            ),
                            SegmentedButton<bool>(
                              segments: const [
                                ButtonSegment<bool>(
                                  value: false,
                                  label: Text('Actives'),
                                  icon: Icon(Icons.campaign_outlined),
                                ),
                                ButtonSegment<bool>(
                                  value: true,
                                  label: Text('Archives'),
                                  icon: Icon(Icons.archive_outlined),
                                ),
                              ],
                              selected: {_afficherArchives},
                              onSelectionChanged: _occupe
                                  ? null
                                  : (selection) {
                                      setState(() {
                                        _afficherArchives = selection.single;
                                        _chargement = true;
                                      });
                                      unawaited(_charger());
                                    },
                            ),
                            if (desktop && !_afficherArchives)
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
                      return CadreListeVide(
                        _afficherArchives
                            ? 'Aucune publicité archivée.'
                            : 'Aucune publicité. Créez-en une.',
                      );
                    }
                    final publicite = _publicitesTriees[index - 1];
                    final id = publicite['id'].toString();
                    return _CartePublicite(
                      key: ValueKey(publicite['id']),
                      publicite: publicite,
                      archivee: _afficherArchives,
                      affiliationActive: _affiliationActive,
                      userRole: _userRole,
                      userId: _userId,
                      occupe: _occupe,
                      resume: _resume[id],
                      revisionResume: _revisionResume,
                      surbrillance: id == _surbrillance,
                      onAlerte: () => _ouvrirNotifications(id),
                      onAssigner: _assigner,
                      onDesassigner: _desassigner,
                      onPublier: _publier,
                      onPartager: _partager,
                      onSupprimer: _supprimer,
                      onDefinirArchive: _definirArchive,
                      onOuvrirEditeur: _ouvrirEditeur,
                    );
                  },
                ),
              ),
            ),
    );
  }
}

class _CartePublicite extends StatefulWidget {
  const _CartePublicite({
    super.key,
    required this.publicite,
    required this.archivee,
    required this.affiliationActive,
    required this.userRole,
    required this.userId,
    required this.occupe,
    required this.resume,
    required this.revisionResume,
    required this.surbrillance,
    required this.onAlerte,
    required this.onAssigner,
    required this.onDesassigner,
    required this.onPublier,
    required this.onPartager,
    required this.onSupprimer,
    required this.onDefinirArchive,
    required this.onOuvrirEditeur,
  });

  final Map<String, dynamic> publicite;
  final bool archivee;
  final bool affiliationActive;
  final String? userRole;
  final String? userId;
  final bool occupe;
  final Map<String, dynamic>? resume;
  final int revisionResume;
  final bool surbrillance;
  final VoidCallback onAlerte;
  final Future<void> Function(Map<String, dynamic>) onAssigner;
  final Future<void> Function(Map<String, dynamic>) onDesassigner;
  final Future<void> Function(Map<String, dynamic>) onPublier;
  final Future<void> Function(Map<String, dynamic>, String?) onPartager;
  final Future<void> Function(Map<String, dynamic>) onSupprimer;
  final Future<void> Function(Map<String, dynamic>, {required bool archive})
  onDefinirArchive;
  final Future<void> Function([Map<String, dynamic>?, String?]) onOuvrirEditeur;

  @override
  State<_CartePublicite> createState() => _CartePubliciteState();
}

class _CartePubliciteState extends State<_CartePublicite> {
  late bool _ouvert = widget.surbrillance;
  List<Map<String, dynamic>>? _commandes;
  List<Map<String, dynamic>>? _demandes;
  int? _nombreVentes;
  Map<String, dynamic>? _lien;
  String? _erreur;
  int _version = 0;
  bool _action = false;
  bool? _peutSupprimer;
  bool _affiliationsOuvertes = false;
  List<Map<String, dynamic>>? _affiliations;

  String get _id => widget.publicite['id'].toString();

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void didUpdateWidget(covariant _CartePublicite oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.surbrillance && !oldWidget.surbrillance) {
      _ouvert = true;
      _charger();
    } else if (oldWidget.publicite != widget.publicite ||
        oldWidget.archivee != widget.archivee) {
      _charger();
    } else if (oldWidget.revisionResume != widget.revisionResume) {
      unawaited(_chargerDemandes(_version));
    }
  }

  void _charger() {
    final version = ++_version;
    unawaited(_chargerDemandes(version));
    unawaited(_chargerVentes(version));
    unawaited(_chargerLien(version));
    if (widget.archivee) unawaited(_verifierSuppression(version));
  }

  Future<void> _verifierSuppression(int version) async {
    try {
      final autorisee = await Supa.publiciteSuppressionAutorisee(_id);
      if (mounted && version == _version) {
        setState(() => _peutSupprimer = autorisee);
      }
    } catch (error) {
      if (mounted && version == _version) {
        setState(() {
          _peutSupprimer = false;
          _erreur = texteErreur(error);
        });
      }
    }
  }

  Future<void> _chargerDemandes(int version) async {
    try {
      final demandes = await Supa.listerDemandesPublicite(_id);
      if (mounted && version == _version) {
        setState(() => _demandes = demandes);
      }
    } catch (error) {
      if (mounted && version == _version) {
        setState(() => _erreur = texteErreur(error));
      }
    }
  }

  Future<void> _chargerVentes(int version) async {
    try {
      if (_ouvert) {
        final commandes = await _commandesPublicite(_id);
        if (widget.userRole == 'PROPRIETAIRE') {
          final affiliations = await Supa.getCommissionsCommandesPublicite(_id);
          for (final commande in commandes) {
            final details = affiliations[commande['id']?.toString()];
            if (details != null) commande['affiliation'] = details;
          }
        }
        if (mounted && version == _version) {
          setState(() {
            _commandes = commandes;
            _nombreVentes = commandes.length;
          });
        }
      } else {
        final nombre = await Supa.countCommandesVenteByPublicite(_id);
        if (mounted && version == _version) {
          setState(() {
            _commandes = null;
            _nombreVentes = nombre;
          });
        }
      }
    } catch (error) {
      if (mounted && version == _version) {
        setState(() => _erreur = texteErreur(error));
      }
    }
  }

  Future<void> _chargerAffiliations() async {
    try {
      final result = await Supa.getAffiliationsPublicite(_id);
      if (mounted) setState(() => _affiliations = result);
    } catch (error) {
      if (mounted) setState(() => _erreur = texteErreur(error));
    }
  }

  Future<void> _copierInvitationAffiliation() async {
    if (_action || widget.archivee || !widget.affiliationActive) return;
    setState(() => _action = true);
    try {
      if (_lien == null || _lien?['jeton'] is! String) {
        throw StateError('Publiez d’abord le lien de cette publicité.');
      }
      final jeton = await Supa.creerInvitationAffiliationPublicite(_id);
      final invitation = lienInvitationAffiliation(jeton).toString();
      await Clipboard.setData(ClipboardData(text: invitation));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Lien d’inscription affilié copié. À usage unique.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de créer le lien : ${texteErreur(error)}'),
        ),
      );
    } finally {
      if (mounted) setState(() => _action = false);
    }
  }

  Future<void> _payerAffiliation(Map<String, dynamic> affiliation) async {
    final id = affiliation['id']?.toString();
    if (id == null || _action) return;
    final restant = (affiliation['commission_restante'] as num?)?.toInt() ?? 0;
    if (restant <= 0) return;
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
                Text(
                  'Reste à payer : $restant FCFA à ${affiliation['telephone'] ?? 'l’affilié'}.',
                ),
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
    setState(() => _action = true);
    try {
      await Supa.payerCommissionAffiliation(
        affiliationId: id,
        modeRetrait: resultat.mode,
        montant: resultat.montant,
      );
      await _chargerAffiliations();
      await _chargerVentes(_version);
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
      if (mounted) setState(() => _action = false);
    }
  }

  Widget _blocAffiliation(Map<String, dynamic> affiliation) {
    final telephone = affiliation['telephone']?.toString() ?? '';
    final jetonAcces = affiliation['jeton_acces']?.toString();
    final code = affiliation['code']?.toString() ?? '';
    final lienEspace = jetonAcces == null
        ? null
        : lienCommissionAffiliation(jetonAcces).toString();
    final reste = (affiliation['commission_restante'] as num?)?.toInt() ?? 0;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8F7FC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFE3DDF2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Code $code',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              Text(
                '${affiliation['commandes_placees'] ?? 0} placées · '
                '${affiliation['commandes_vendues'] ?? 0} vendues',
              ),
            ],
          ),
          TextButton.icon(
            onPressed: lienWhatsApp(telephone) == null
                ? null
                : () => ecrireSurWhatsApp(
                    context,
                    telephone,
                    message:
                        'Bonjour, votre affiliation DIVINA LLC ($code) compte ${affiliation['commandes_vendues'] ?? 0} commande(s) livrée(s).',
                  ),
            icon: const Icon(Icons.chat, color: Color(0xFF25D366)),
            label: Text(
              telephone.isEmpty ? 'Téléphone indisponible' : telephone,
            ),
          ),
          Text(
            'Commission gagnée : ${affiliation['commission_initiale'] ?? 0} FCFA · '
            'payée : ${affiliation['commission_payee'] ?? 0} FCFA · reste : $reste FCFA',
            style: const TextStyle(fontSize: 12),
          ),
          if (lienEspace != null)
            TextButton.icon(
              onPressed: () => _copierLien(context, lienEspace),
              icon: const Icon(Icons.dashboard_outlined, size: 16),
              label: Text('Accès affilié · $code · $telephone'),
            ),
          if (reste > 0)
            Align(
              alignment: Alignment.centerRight,
              child: OutlinedButton.icon(
                onPressed: _action
                    ? null
                    : () => _payerAffiliation(affiliation),
                icon: const Icon(Icons.payments_outlined, size: 17),
                label: const Text('Payer la commission'),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _chargerLien(int version) async {
    try {
      final lien = await Supa.getLienPubliciteRecu(_id);
      if (mounted && version == _version) setState(() => _lien = lien);
    } catch (error) {
      if (mounted && version == _version) {
        setState(() => _erreur = texteErreur(error));
      }
    }
  }

  void _signaler(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Action impossible : ${texteErreur(error)}')),
    );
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
      await Supa.revoquerRecuPublic(_id);
      await _chargerLien(_version);
    } catch (error) {
      _signaler(error);
    }
  }

  Future<void> _assignerBrouillon(Map<String, dynamic> demande) async {
    setState(() => _action = true);
    try {
      final employes = await Supa.listerEmployesAssignablesPublicite(_id);
      if (!mounted) return;
      final choix = await showDialog<String>(
        context: context,
        builder: (context) => SimpleDialog(
          title: Text('Assigner ${demande['reference']}'),
          children: [
            for (final employe in employes)
              SimpleDialogOption(
                onPressed: () =>
                    Navigator.pop(context, employe['id'].toString()),
                child: Text(
                  '${employe['prenom']} ${employe['nom']} · ${employe['role']}',
                ),
              ),
            if (demande['assigne_a'] != null)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, ''),
                child: const Text('Retirer l’affectation'),
              ),
          ],
        ),
      );
      if (choix == null) return;
      await Supa.assignerDemandePublicitaire(
        demande['id'].toString(),
        choix.isEmpty ? null : choix,
      );
      await _chargerDemandes(_version);
    } catch (error) {
      _signaler(error);
    } finally {
      if (mounted) setState(() => _action = false);
    }
  }

  Future<void> _commander(Map<String, dynamic> demande) async {
    await ouvrirConversionDemande(context, demande['id'].toString());
    if (mounted) _charger();
  }

  String _date(Object? valeur) {
    final instant = DateTime.tryParse(valeur?.toString() ?? '');
    if (instant == null) return '';
    final date = heureCameroun(instant);
    final aujourdhui = heureCameroun(DateTime.now());
    final hier = aujourdhui.subtract(const Duration(days: 1));
    if (DateUtils.isSameDay(date, aujourdhui)) return 'Aujourd\'hui';
    if (DateUtils.isSameDay(date, hier)) return 'Hier';
    return '${date.day}/${date.month}/${date.year}';
  }

  Widget _etiquette(String texte, Color couleur) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: couleur.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      texte,
      style: TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: couleur,
      ),
    ),
  );

  /// Référence, client, téléphone et date sur une ligne, repliée par bloc.
  Widget _enteteCommande({
    required String reference,
    Object? client,
    Object? telephone,
    Object? date,
    required Widget etiquette,
    Widget? details,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 10,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(reference, style: const TextStyle(fontWeight: FontWeight.w700)),
          if ((client?.toString() ?? '').isNotEmpty) Text(client.toString()),
          if ((telephone?.toString() ?? '').isNotEmpty)
            Text(telephone.toString()),
          Text(
            _date(date),
            style: TextStyle(color: Colors.grey.shade600, fontSize: 12),
          ),
          etiquette,
        ],
      ),
      if (details != null) ...[const SizedBox(height: 6), details],
    ],
  );

  Widget _cadreCommande({required VoidCallback onTap, required Widget child}) =>
      Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border.all(color: Colors.grey.shade300),
          borderRadius: BorderRadius.circular(8),
        ),
        child: InkWell(
          onTap: onTap,
          child: Padding(padding: const EdgeInsets.all(10), child: child),
        ),
      );

  /// Ouvre WhatsApp avec le lien de la commande du client.
  Future<void> _ecrireClient(Map<String, dynamic> demande) {
    final client = demande['client']?.toString().trim() ?? '';
    final adresse = _adresseLien(_lien);
    return ecrireSurWhatsApp(
      context,
      demande['telephone']?.toString(),
      message:
          'Bonjour${client.isEmpty || client == 'Client' ? '' : ' $client'}, '
          'nous avons bien reçu votre commande ${demande['reference']} chez '
          'DIVINA LLC et souhaitons la préciser avec vous.'
          '${adresse == null ? '' : ' Vous pouvez la consulter ou la modifier ici : $adresse'}',
    );
  }

  Widget _brouillon(Map<String, dynamic> demande) {
    final peutAssigner = widget.userRole != 'VENDEUR';
    final occupe = widget.occupe || _action;
    void modifier() => unawaited(
      widget.onOuvrirEditeur(widget.publicite, demande['id'].toString()),
    );
    return _cadreCommande(
      onTap: modifier,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _enteteCommande(
            reference: demande['reference'].toString(),
            client: demande['client'],
            telephone: demande['telephone'],
            date: demande['cree_le'],
            etiquette: _etiquette('Brouillon', Colors.blueGrey),
          ),
          Row(
            children: [
              Expanded(
                child: Text(
                  '${demande['nombre_articles']} art. · ${demande['total']} FCFA'
                  '${demande['assigne_nom'] == null ? '' : ' · ${demande['assigne_nom']}'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12),
                ),
              ),
              if (lienWhatsApp(demande['telephone']?.toString()) != null)
                IconButton(
                  tooltip: 'Écrire sur WhatsApp',
                  visualDensity: VisualDensity.compact,
                  onPressed: () => _ecrireClient(demande),
                  icon: const Icon(Icons.chat, color: Color(0xFF25D366)),
                ),
              if (peutAssigner)
                IconButton(
                  tooltip: 'Assigner',
                  visualDensity: VisualDensity.compact,
                  onPressed: occupe ? null : () => _assignerBrouillon(demande),
                  icon: Icon(
                    demande['assigne_a'] == null
                        ? Icons.person_add_alt
                        : Icons.how_to_reg,
                  ),
                ),
              IconButton(
                tooltip: 'Modifier',
                visualDensity: VisualDensity.compact,
                onPressed: occupe ? null : modifier,
                icon: const Icon(Icons.edit_outlined),
              ),
              IconButton(
                tooltip: 'Commander',
                visualDensity: VisualDensity.compact,
                onPressed: occupe ? null : () => _commander(demande),
                icon: const Icon(Icons.add_shopping_cart),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _detailsCommissionCommande(Map<String, dynamic> affiliation) {
    final telephone = affiliation['telephone']?.toString() ?? '';
    final code = affiliation['code']?.toString() ?? '';
    final jeton = affiliation['jeton_public']?.toString();
    final jetonAcces = affiliation['jeton_acces']?.toString();
    final lienEspace = jetonAcces == null
        ? null
        : lienCommissionAffiliation(jetonAcces).toString();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: lienWhatsApp(telephone) == null
              ? null
              : () => ecrireSurWhatsApp(
                  context,
                  telephone,
                  message:
                      'Bonjour, au sujet de votre affiliation DIVINA LLC ($code).',
                ),
          icon: const Icon(Icons.chat, color: Color(0xFF25D366)),
          label: Text(telephone.isEmpty ? 'Affilié' : telephone),
        ),
        Wrap(
          spacing: 10,
          runSpacing: 4,
          children: [
            Text('Code affiliation : $code'),
            Text(
              'Commission : ${affiliation['commission'] ?? 0} FCFA'
              '${affiliation['commission_active'] == true ? '' : ' · en attente de livraison'}',
            ),
            Text('Déjà payée : ${affiliation['commission_payee'] ?? 0} FCFA'),
          ],
        ),
        Wrap(
          spacing: 4,
          children: [
            if (lienEspace != null)
              TextButton.icon(
                onPressed: () => _copierLien(context, lienEspace),
                icon: const Icon(Icons.dashboard_outlined, size: 16),
                label: const Text('Espace affilié'),
              ),
            if (jeton != null)
              TextButton.icon(
                onPressed: () =>
                    _copierLien(context, lienRecuPublic(jeton).toString()),
                icon: const Icon(Icons.campaign_outlined, size: 16),
                label: const Text('Publicité'),
              ),
          ],
        ),
      ],
    );
  }

  Widget _vente(Map<String, dynamic> commande) => _cadreCommande(
    onTap: () => _ouvrirCommandePublicite(context, commande['id'].toString()),
    child: _enteteCommande(
      reference: commande['reference']?.toString() ?? '?',
      client: commande['client_nom'],
      telephone: commande['client_telephone'],
      date: commande['cree_le'],
      details: commande['affiliation'] is Map
          ? _detailsCommissionCommande(
              Map<String, dynamic>.from(commande['affiliation'] as Map),
            )
          : null,
      etiquette: _etiquette(
        '${commande['statut'] ?? '?'} · ${commande['total'] ?? 0} FCFA',
        switch (commande['statut']) {
          'EN_ATTENTE' => Colors.orange.shade800,
          'LIVREE' => Colors.green.shade800,
          'ANNULEE' => Colors.red,
          _ => Colors.grey.shade700,
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final publicite = widget.publicite;
    final origineRecu = publicite['origine_recu'] == true;
    final adresse = origineRecu ? null : _adresseLien(_lien);
    final nombreArticles =
        (publicite['publicite_articles'] as List?)?.length ?? 0;
    final brouillons = [
      for (final demande in _demandes ?? const <Map<String, dynamic>>[])
        if (demande['statut'] == 'NOUVELLE' || demande['statut'] == 'EN_COURS')
          demande,
    ];
    final nonLues = (widget.resume?['non_lues'] as num?)?.toInt() ?? 0;
    final nom = publicite['nom']?.toString().trim() ?? '';
    final nomAssigne = publicite['nom_gestionnaire'] as String?;
    final total = _nombreVentes == null || _demandes == null
        ? '…'
        : '${_nombreVentes! + brouillons.length}';

    return Card(
      color: widget.surbrillance ? const Color(0xFFFFF8DC) : Colors.white,
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: widget.surbrillance ? Colors.amber : Colors.grey.shade300,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: widget.archivee
                        ? null
                        : () => widget.onOuvrirEditeur(publicite),
                    child: Text(
                      nom.isEmpty ? '(Publicité sans titre)' : nom,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Nouvelles commandes clients',
                  onPressed: widget.onAlerte,
                  icon: Badge(
                    isLabelVisible: nonLues > 0,
                    label: Text('$nonLues'),
                    child: Icon(
                      nonLues > 0
                          ? Icons.notifications_active
                          : Icons.notifications_none,
                      color: nonLues > 0 ? rougeC : null,
                    ),
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 16,
              runSpacing: 4,
              children: [
                Text(
                  publicite['assigned_to'] == null
                      ? 'Non assignée'
                      : 'Assignée à : ${nomAssigne?.isNotEmpty == true ? nomAssigne : 'Gestionnaire indisponible'}',
                ),
                if ((publicite['nom_createur'] ?? '').toString().isNotEmpty)
                  Text('Créée par ${publicite['nom_createur']}'),
                Text('$nombreArticles article(s)'),
                if (widget.resume?['telephone_client'] case final String numero)
                  Text('Client : $numero'),
                Text(
                  publicite['derniere_exportation'] == null
                      ? 'Jamais exportée'
                      : 'Exportée le ${_date(publicite['derniere_exportation'])}',
                ),
              ],
            ),
            if (_erreur != null)
              Text(_erreur!, style: const TextStyle(color: rougeC)),
            if (adresse != null && !widget.archivee)
              Row(
                children: [
                  const Icon(Icons.link, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      adresse,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: bleuNuit),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copier le lien',
                    onPressed: () => _copierLien(context, adresse),
                    icon: const Icon(Icons.copy),
                  ),
                  if (widget.userRole == 'PROPRIETAIRE' &&
                      widget.affiliationActive)
                    IconButton(
                      tooltip: 'Créer une invitation affiliée',
                      onPressed: widget.occupe
                          ? null
                          : _copierInvitationAffiliation,
                      icon: const Icon(Icons.person_add_alt_1),
                    ),
                  IconButton(
                    tooltip: 'Partager',
                    onPressed: widget.occupe
                        ? null
                        : () => widget.onPartager(publicite, adresse),
                    icon: const Icon(Icons.share),
                  ),
                ],
              ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (!widget.archivee && !origineRecu && adresse == null)
                        FilledButton.icon(
                          onPressed: widget.occupe
                              ? null
                              : () => widget.onPublier(publicite),
                          icon: const Icon(Icons.public),
                          label: const Text('Publier'),
                        ),
                      if (!widget.archivee)
                        OutlinedButton.icon(
                          onPressed: widget.occupe
                              ? null
                              : () => widget.onOuvrirEditeur(publicite),
                          icon: const Icon(Icons.edit_outlined),
                          label: const Text('Modifier'),
                        ),
                    ],
                  ),
                ),
                if (adresse == null && !widget.archivee)
                  IconButton(
                    tooltip: 'Partager',
                    onPressed: widget.occupe
                        ? null
                        : () => widget.onPartager(publicite, null),
                    icon: const Icon(Icons.share),
                  ),
                MenuAnchor(
                  menuChildren: [
                    if (widget.archivee)
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.unarchive_outlined),
                        onPressed: widget.occupe
                            ? null
                            : () => widget.onDefinirArchive(
                                publicite,
                                archive: false,
                              ),
                        child: const Text('Restaurer'),
                      )
                    else ...[
                      MenuItemButton(
                        leadingIcon: const Icon(Icons.archive_outlined),
                        onPressed: widget.occupe
                            ? null
                            : () => widget.onDefinirArchive(
                                publicite,
                                archive: true,
                              ),
                        child: const Text('Archiver'),
                      ),
                      if (adresse != null && !widget.archivee)
                        MenuItemButton(
                          leadingIcon: const Icon(Icons.link_off),
                          onPressed: widget.occupe ? null : _revoquerLien,
                          child: const Text('Désactiver le lien public'),
                        ),
                      if (widget.userRole == 'PROPRIETAIRE' ||
                          widget.userRole == 'ADMINISTRATEUR')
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
                    ],
                    if (widget.archivee && _peutSupprimer == false)
                      const MenuItemButton(
                        leadingIcon: Icon(Icons.lock_outline),
                        onPressed: null,
                        child: Text('Commande payée et confirmée'),
                      ),
                    if (widget.archivee &&
                        _peutSupprimer == true &&
                        (widget.userRole == 'PROPRIETAIRE' ||
                            widget.userRole == 'ADMINISTRATEUR' ||
                            (widget.userRole == 'GESTIONNAIRE' &&
                                publicite['cree_par'] == widget.userId)))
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
            if (widget.userRole == 'PROPRIETAIRE' && !widget.archivee) ...[
              const Divider(),
              InkWell(
                onTap: () {
                  setState(
                    () => _affiliationsOuvertes = !_affiliationsOuvertes,
                  );
                  if (_affiliationsOuvertes && _affiliations == null) {
                    unawaited(_chargerAffiliations());
                  }
                },
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Affiliés associés (${_affiliations?.length ?? 0})',
                          style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: bleuNuit,
                          ),
                        ),
                      ),
                      Icon(
                        _affiliationsOuvertes
                            ? Icons.expand_less
                            : Icons.expand_more,
                        color: bleuNuit,
                      ),
                    ],
                  ),
                ),
              ),
              if (_affiliationsOuvertes) ...[
                const SizedBox(height: 4),
                if (_affiliations == null)
                  const Center(
                    child: Padding(
                      padding: EdgeInsets.all(10),
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                else if (_affiliations!.isEmpty)
                  const Text(
                    'Aucun affilié associé. Copiez l’icône de lien affilié pour en inviter un.',
                    style: TextStyle(color: Colors.black54),
                  )
                else
                  for (final affiliation in _affiliations!)
                    _blocAffiliation(affiliation),
              ],
            ],
            const Divider(),
            InkWell(
              onTap: () {
                setState(() => _ouvert = !_ouvert);
                if (_ouvert && _commandes == null) {
                  unawaited(_chargerVentes(_version));
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Commandes associées ($total)',
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          color: bleuNuit,
                        ),
                      ),
                    ),
                    Icon(
                      _ouvert ? Icons.expand_less : Icons.expand_more,
                      color: bleuNuit,
                    ),
                  ],
                ),
              ),
            ),
            if (_ouvert) ...[
              const SizedBox(height: 8),
              for (final demande in brouillons) _brouillon(demande),
              if (_commandes == null)
                const Center(child: CircularProgressIndicator(strokeWidth: 2))
              else
                for (final commande in _commandes!) _vente(commande),
              if (brouillons.isEmpty && _commandes?.isEmpty == true)
                const Text('Aucune commande associée'),
            ],
          ],
        ),
      ),
    );
  }
}

class PubliciteEditeurPage extends StatefulWidget {
  const PubliciteEditeurPage({
    super.key,
    this.id,
    this.nomInitial = '',
    this.nomClientInitial = '',
    this.articlesCiblesInitial = false,
    this.codesInitiaux = const [],
    this.elementsInitiaux = const [],
    this.photosPubliciteInitiales = const {},
    this.photosClientInitiales = const [],
    this.role = 'VENDEUR',
    this.origineRecu = false,
    this.demandeId,
  });

  final String? id;
  final String nomInitial;
  final String nomClientInitial;
  final bool articlesCiblesInitial;
  final List<String> codesInitiaux;
  final List<ElementImportManquant> elementsInitiaux;
  final Map<String, String> photosPubliciteInitiales;
  final List<PhotoClientAssociee> photosClientInitiales;
  final String role;

  /// Publicité créée depuis un reçu : ses visuels sont partagés, sans « Publier ».
  final bool origineRecu;

  /// Commande brouillon chargée dans l'éditeur.
  final String? demandeId;

  @override
  State<PubliciteEditeurPage> createState() => _PubliciteEditeurPageState();
}

class _PubliciteEditeurPageState extends State<PubliciteEditeurPage> {
  static const _tailles = ['S', 'M', 'L', 'XL', '2XL', '3XL', '4XL', '5XL'];

  final _telephoneCtrl = TextEditingController();
  final _nomDemandeCtrl = TextEditingController();
  Map<String, dynamic>? _demande;
  String? _erreurDemande;
  List<Map<String, dynamic>> _lignesDemande = [];
  Map<String, dynamic>? _lien;
  bool _publicationFaite = false;
  final _nomCtrl = TextEditingController();
  final _nomClientCtrl = TextEditingController();
  final _rechercheCtrl = TextEditingController();
  final Set<String> _selection = {};
  bool _articlesCibles = false;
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
    _nomCtrl.text = widget.nomInitial;
    _nomClientCtrl.text = widget.nomClientInitial;
    _articlesCibles = widget.articlesCiblesInitial;
    _idPublicite = widget.id;
    _selection.addAll(widget.codesInitiaux);
    _photosPublicite.addAll(widget.photosPubliciteInitiales);
    _elementsManquants.addAll(widget.elementsInitiaux);
    _photosClientAssociees.addAll(widget.photosClientInitiales);
    unawaited(_charger());
    unawaited(_chargerNombresPhotos());
    if (widget.id != null) {
      unawaited(_chargerCommandes());
      unawaited(_chargerLien());
    }
    if (widget.demandeId != null) unawaited(_chargerDemande());
  }

  @override
  void dispose() {
    _nomCtrl.dispose();
    _nomClientCtrl.dispose();
    _nomDemandeCtrl.dispose();
    _telephoneCtrl.dispose();
    _rechercheCtrl.dispose();
    super.dispose();
  }

  Future<void> _chargerLien() async {
    try {
      final lien = await Supa.getLienPubliciteRecu(widget.id!);
      if (mounted) setState(() => _lien = lien);
    } catch (error) {
      debugPrint('Lien public indisponible : $error');
    }
  }

  Future<void> _chargerDemande() async {
    try {
      final demande = await Supa.getDemandePublicitaire(widget.demandeId!);
      if (!mounted) return;
      final lignes = [
        for (final ligne in demande['lignes'] as List)
          Map<String, dynamic>.from(ligne as Map),
      ];
      setState(() {
        _demande = demande;
        _erreurDemande = null;
        _lignesDemande = lignes;
        _nomDemandeCtrl.text = demande['client']?.toString() ?? '';
        _telephoneCtrl.text = demande['telephone']?.toString() ?? '';
        _selection.addAll(lignes.map((ligne) => ligne['code'].toString()));
        for (final ligne in lignes) {
          final chemin = ligne['photo_chemin']?.toString();
          if (chemin != null && chemin.isNotEmpty) {
            _photosPublicite.putIfAbsent(
              ligne['code'].toString(),
              () => chemin,
            );
          }
        }
      });
    } catch (error) {
      if (mounted) setState(() => _erreurDemande = texteErreur(error));
    }
  }

  bool get _demandeModifiable =>
      _demande?['statut'] == 'NOUVELLE' || _demande?['statut'] == 'EN_COURS';

  /// Commande brouillon du client, en tête de l'éditeur.
  Widget _sectionDemande() {
    if (_erreurDemande != null) {
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Text('Commande client indisponible : $_erreurDemande'),
      );
    }
    final demande = _demande;
    if (demande == null) return const SizedBox.shrink();
    var total = 0;
    for (final ligne in _lignesDemande) {
      total +=
          (ligne['prix_unitaire'] as num).toInt() *
          (ligne['quantite'] as num).toInt();
    }
    return Card(
      color: const Color(0xFFFFF8DC),
      margin: const EdgeInsets.all(12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Commande client ${demande['reference']}'
              '${demande['assigne_nom'] == null ? '' : ' · ${demande['assigne_nom']}'}',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
            for (final ligne in _lignesDemande) _ligneDemande(ligne),
            const SizedBox(height: 8),
            Text(
              'Total : $total FCFA',
              style: const TextStyle(fontWeight: FontWeight.w800),
            ),
          ],
        ),
      ),
    );
  }

  Widget _ligneDemande(Map<String, dynamic> ligne) {
    final quantite = (ligne['quantite'] as num).toInt();
    final modifiable = _demandeModifiable && !_occupe;
    void changer(int valeur) => setState(() {
      ligne['quantite'] = valeur;
      if (valeur == 0) ligne['supprimee'] = true;
      if (valeur > 0) ligne.remove('supprimee');
    });
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          ArticleImage(
            chemin: ligne['photo_chemin'] as String?,
            code: ligne['code'] as String?,
            taille: 48,
            conserverPhotoHistorique: true,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  ligne['nom'].toString(),
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    decoration: quantite == 0
                        ? TextDecoration.lineThrough
                        : null,
                  ),
                ),
                Text('${ligne['prix_unitaire']} FCFA'),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 4,
                  children: [
                    DropdownButton<String>(
                      value: _tailles.contains(ligne['taille'])
                          ? ligne['taille'] as String
                          : null,
                      hint: const Text('Taille'),
                      isDense: true,
                      items: [
                        for (final taille in _tailles)
                          DropdownMenuItem(value: taille, child: Text(taille)),
                      ],
                      onChanged: modifiable
                          ? (taille) => setState(() => ligne['taille'] = taille)
                          : null,
                    ),
                    IconButton(
                      tooltip: 'Diminuer',
                      visualDensity: VisualDensity.compact,
                      onPressed: modifiable && quantite > 0
                          ? () => changer(quantite - 1)
                          : null,
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                    Text('$quantite'),
                    IconButton(
                      tooltip: 'Augmenter',
                      visualDensity: VisualDensity.compact,
                      onPressed: modifiable && quantite < 100
                          ? () => changer(quantite + 1)
                          : null,
                      icon: const Icon(Icons.add_circle_outline),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _charger() async {
    try {
      final catalogue = await _catalogue();
      final articlesGroupes = await Supa.getArticlesGroupes();
      final codesPublics = articlesGroupes
          .where((article) => article['groupe_id'] == null)
          .map((article) => article['code'].toString())
          .toSet();
      final cataloguePublic = catalogue
          .where((article) => codesPublics.contains(article.code))
          .toList();
      if (!mounted) return;
      setState(() {
        _catalogueComplet = cataloguePublic;
        _selection.removeWhere((code) => !codesPublics.contains(code));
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
          articlesCibles: _articlesCibles,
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
    await _enregistrer(publier: true);
  }

  Future<void> _partager() async {
    setState(() => _occupe = true);
    try {
      await _partagerPublicite(
        context,
        nom: _nomCtrl.text.trim(),
        produits: _produitsSelectionnes,
        photos: _photosPubliciteSelectionnees,
        lien: widget.origineRecu ? null : _adresseLien(_lien),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Partage impossible : ${texteErreur(error)}')),
      );
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _enregistrer({bool publier = false}) async {
    if (_selection.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sélectionnez au moins un article.')),
      );
      return;
    }
    setState(() => _occupe = true);
    try {
      final nom = _nomCtrl.text.trim();
      final demandeModifiee = _demande != null && _demandeModifiable;
      final nomClient = (demandeModifiee ? _nomDemandeCtrl : _nomClientCtrl)
          .text
          .trim();
      final produits = _produitsSelectionnes;
      Future<String> enregistrer({bool signalerPhotosEnAttente = false}) =>
          Supa.enregistrerPublicite(
            id: _idPublicite,
            nom: nom,
            codes: produits.map((produit) => produit.code).toList(),
            exportee: false,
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
            articlesCibles: _articlesCibles,
          );
      _idPublicite = await enregistrer(signalerPhotosEnAttente: true);
      if (_photosImportManquantes.isNotEmpty ||
          _photosClientEnAttente.isNotEmpty) {
        await _televerserPhotosImportees(_idPublicite!);
        await enregistrer();
      }
      if (demandeModifiee) {
        final telephone = _telephoneCtrl.text.trim();
        await Supa.modifierDemandePublicitaire(
          demandeId: widget.demandeId!,
          nomClient: nomClient.isEmpty ? null : nomClient,
          telephone: _demande!['telephone'] == null || telephone.isEmpty
              ? null
              : telephone,
          lignes: [
            for (final ligne in _lignesDemande)
              {
                'id': ligne['id'],
                'quantite': ligne['quantite'],
                'taille': ligne['taille'],
              },
          ],
        );
      }
      if (publier) {
        final lien = await _publierLienPublicite(_idPublicite!);
        if (!mounted) return;
        setState(() {
          _lien = lien;
          _publicationFaite = true;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Lien public activé.')));
        return;
      }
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
    final adresse = widget.origineRecu ? null : _adresseLien(_lien);
    final clavierOuvert = MediaQuery.viewInsetsOf(context).bottom > 0;
    final page = Scaffold(
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        title: Text(widget.id == null ? 'Créer une publicité' : 'Modifier'),
        actions: [
          if (adresse != null)
            IconButton(
              tooltip: 'Poster',
              onPressed: _occupe
                  ? null
                  : () => _posterLien(context, adresse, _nomCtrl.text.trim()),
              icon: const Icon(Icons.campaign_outlined),
            ),
          if (adresse != null || widget.id != null)
            IconButton(
              tooltip: 'Partager',
              onPressed: _occupe ? null : _partager,
              icon: const Icon(Icons.share),
            ),
        ],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Flexible(
                  flex: clavierOuvert ? 3 : 2,
                  fit: clavierOuvert ? FlexFit.tight : FlexFit.loose,
                  child: SingleChildScrollView(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                      child: Column(
                        children: [
                          TextField(
                            controller: _nomCtrl,
                            scrollPadding: const EdgeInsets.only(
                              top: 24,
                              bottom: 180,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Nom de la publicité (optionnel)',
                              border: OutlineInputBorder(),
                            ),
                          ),
                          const SizedBox(height: 8),
                          CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: _articlesCibles,
                            title: const Text('Articles ciblés'),
                            subtitle: const Text(
                              'Le lien public affichera uniquement les articles cochés ci-dessous.',
                            ),
                            onChanged: _occupe
                                ? null
                                : (value) => setState(
                                    () => _articlesCibles = value ?? false,
                                  ),
                          ),
                          if (_demande != null) ...[
                            TextField(
                              controller: _nomDemandeCtrl,
                              enabled: _demandeModifiable,
                              decoration: const InputDecoration(
                                labelText: 'Nom du client cible',
                                border: OutlineInputBorder(),
                              ),
                            ),
                            const SizedBox(height: 8),
                            if (_demande!['telephone'] != null) ...[
                              TextField(
                                controller: _telephoneCtrl,
                                enabled: _demandeModifiable,
                                keyboardType: TextInputType.phone,
                                decoration: const InputDecoration(
                                  labelText: 'Numéro de téléphone client',
                                  border: OutlineInputBorder(),
                                ),
                              ),
                              const SizedBox(height: 8),
                            ],
                          ],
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
                                    icon: const Icon(
                                      Icons.photo_camera_outlined,
                                    ),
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
                                  border: Border.all(
                                    color: Colors.blue.shade200,
                                  ),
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
                                        padding: const EdgeInsets.only(
                                          bottom: 6,
                                        ),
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
                                                  overflow:
                                                      TextOverflow.ellipsis,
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
                                                padding:
                                                    const EdgeInsets.symmetric(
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
                                                    commande['cree_le']
                                                        .toString(),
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
                  ),
                ),
                Expanded(
                  flex: clavierOuvert ? 2 : 3,
                  child: ListView.builder(
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: produits.length + 1,
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return Column(
                          children: [
                            _sectionDemande(),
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
                      return Row(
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
                                crossAxisAlignment: CrossAxisAlignment.start,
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
                                    (element) => element.code == produit.code,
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
                                      () =>
                                          _photosPublicite.remove(produit.code),
                                    ),
                              icon: const Icon(Icons.undo),
                            ),
                        ],
                      );
                    },
                  ),
                ),
                if (!clavierOuvert)
                  SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: _occupe ? null : _enregistrer,
                              icon: const Icon(Icons.save_outlined),
                              label: const Text('ENREGISTRER'),
                            ),
                          ),
                          if (!widget.origineRecu && adresse == null) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: _occupe ? null : _publier,
                                icon: const Icon(Icons.public),
                                label: Text('PUBLIER (${_selection.length})'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            ),
    );
    return PopScope(
      canPop: !_publicationFaite,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.pop(context, true);
      },
      child: page,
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
