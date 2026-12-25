import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:uuid/uuid.dart';

import 'facture_vente_pdf.dart';
import 'galerie_articles.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';
import 'whatsapp.dart';

class RecuPublicPage extends StatefulWidget {
  const RecuPublicPage({super.key, required this.jeton});

  final String jeton;

  @override
  State<RecuPublicPage> createState() => _RecuPublicPageState();
}

class _Photo {
  const _Photo(this.id, this.url);
  final String id;
  final String url;
}

class _Article {
  const _Article({
    required this.id,
    required this.nom,
    required this.prix,
    required this.prixInitial,
    required this.remise,
    required this.photos,
  });

  final String id;
  final String nom;
  final int prix;
  final int prixInitial;
  final double remise;
  final List<_Photo> photos;

  factory _Article.fromJson(Map<dynamic, dynamic> json) {
    final id = json['id'];
    final nom = json['nom'];
    final prix = json['prix_vente'];
    final initial = json['prix_initial'];
    final remise = json['remise_pourcentage'];
    final donneesPhotos = json['photos'];
    if (id is! String ||
        id.isEmpty ||
        nom is! String ||
        nom.trim().isEmpty ||
        prix is! int ||
        prix < 0 ||
        initial is! int ||
        initial < prix ||
        remise is! num ||
        remise < 0 ||
        remise > 100 ||
        donneesPhotos is! List ||
        donneesPhotos.isEmpty) {
      throw const FormatException('Article public invalide.');
    }
    final photos = <_Photo>[];
    for (final valeur in donneesPhotos) {
      if (valeur is! Map ||
          valeur['id'] is! String ||
          valeur['url'] is! String) {
        throw const FormatException('Photo publique invalide.');
      }
      final url = Uri.tryParse(valeur['url'] as String);
      if (url == null || !url.hasAuthority || url.scheme != 'https') {
        throw const FormatException('Adresse de photo invalide.');
      }
      photos.add(_Photo(valeur['id'] as String, valeur['url'] as String));
    }
    return _Article(
      id: id,
      nom: nom,
      prix: prix,
      prixInitial: initial,
      remise: remise.toDouble(),
      photos: photos,
    );
  }
}

class _Selection {
  _Selection(this.article, this.photo);
  _Article article;
  _Photo photo;
  int quantite = 1;
}

class _RecuPublicPageState extends State<RecuPublicPage> {
  static const _stockage = FlutterSecureStorage();
  static const _accent = Color(0xFF8A2452);
  final _articles = <_Article>[];
  final _selection = <String, _Selection>{};
  Map<String, dynamic>? _recu;
  Map<String, dynamic>? _envoiEnAttente;
  String? _erreur;
  bool _chargement = true;
  bool _operation = false;
  bool _plus = false;
  bool _resumeOuvert = false;
  bool _promotionActive = false;
  bool _rafraichissement = false;
  String? _erreurPhotos;
  Timer? _timerPhotos;
  DateTime? _dernierRafraichissement;
  int _page = 0;

  String get _cleStockage =>
      'recu-public-envoi-${sha256.convert(utf8.encode(widget.jeton))}';

  @override
  void initState() {
    super.initState();
    _initialiser();
    _timerPhotos = Timer.periodic(const Duration(minutes: 1), (_) {
      final dernier = _dernierRafraichissement;
      if (dernier != null &&
          DateTime.now().difference(dernier) >= const Duration(minutes: 4)) {
        unawaited(_rafraichirPhotos());
      }
    });
  }

  @override
  void dispose() {
    _timerPhotos?.cancel();
    super.dispose();
  }

  Future<void> _initialiser() async {
    try {
      final attente = await _stockage.read(key: _cleStockage);
      if (attente != null) {
        final donnees = jsonDecode(attente);
        if (donnees is! Map ||
            donnees['cle_soumission'] is! String ||
            donnees['lignes'] is! List) {
          throw const FormatException('Envoi en attente invalide.');
        }
        _envoiEnAttente = Map<String, dynamic>.from(donnees);
      }
      await _chargerPage(0);
    } catch (error) {
      if (mounted) {
        setState(() {
          _erreur = texteErreur(error);
          _chargement = false;
        });
      }
    }
  }

  Future<void> _chargerPage(int page) async {
    if (_rafraichissement) return;
    if (mounted) setState(() => _chargement = true);
    try {
      final donnees = await Supa.requeteRecuPublic({
        'action': 'consulter',
        'jeton': widget.jeton,
        'page': page,
      });
      final recu = donnees['recu'];
      final articles = donnees['articles'];
      final plus = donnees['plus'];
      final promotionActive = donnees['promotion_active'];
      if (recu is! Map ||
          recu['lignes'] is! List ||
          articles is! List ||
          plus is! bool ||
          promotionActive is! bool) {
        throw const FormatException('Données du reçu invalides.');
      }
      final nouveaux = <_Article>[];
      for (final article in articles) {
        if (article is! Map) {
          throw const FormatException('Article public invalide.');
        }
        nouveaux.add(_Article.fromJson(article));
      }
      if (!mounted) return;
      setState(() {
        _recu = Map<String, dynamic>.from(recu);
        if (page == 0) _articles.clear();
        _articles.addAll(nouveaux);
        _page = page;
        _plus = plus;
        _promotionActive = promotionActive;
        _erreur = null;
        _chargement = false;
        if (page == 0) _dernierRafraichissement = DateTime.now();
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  Future<void> _rafraichirPhotos() async {
    if (_rafraichissement || _chargement || _operation || _recu == null) return;
    _rafraichissement = true;
    try {
      final articles = <String, _Article>{};
      Map<String, dynamic>? recu;
      var plus = false;
      var promotionActive = false;
      for (var page = 0; page <= _page; page++) {
        final donnees = await Supa.requeteRecuPublic({
          'action': 'consulter',
          'jeton': widget.jeton,
          'page': page,
        });
        if (donnees['recu'] is! Map ||
            donnees['articles'] is! List ||
            donnees['plus'] is! bool ||
            donnees['promotion_active'] is! bool) {
          throw const FormatException('Données du reçu invalides.');
        }
        recu ??= Map<String, dynamic>.from(donnees['recu'] as Map);
        for (final valeur in donnees['articles'] as List) {
          if (valeur is! Map) {
            throw const FormatException('Article public invalide.');
          }
          final article = _Article.fromJson(valeur);
          articles[article.id] = article;
        }
        plus = donnees['plus'] as bool;
        promotionActive = donnees['promotion_active'] as bool;
      }
      if (!mounted) return;
      setState(() {
        _recu = recu;
        _articles
          ..clear()
          ..addAll(articles.values);
        for (final ligne in _selection.values) {
          final article = articles[ligne.article.id];
          if (article == null) continue;
          final photos = article.photos.where((p) => p.id == ligne.photo.id);
          if (photos.isNotEmpty) {
            ligne.article = article;
            ligne.photo = photos.first;
          }
        }
        _plus = plus;
        _promotionActive = promotionActive;
        _erreurPhotos = null;
        _dernierRafraichissement = DateTime.now();
      });
    } catch (error) {
      if (mounted) setState(() => _erreurPhotos = texteErreur(error));
    } finally {
      _rafraichissement = false;
    }
  }

  void _selectionnerArticle(_Article article, bool selectionner) {
    setState(() {
      if (selectionner) {
        final photo = article.photos.first;
        _selection.putIfAbsent(photo.id, () => _Selection(article, photo));
      } else {
        _selection.removeWhere((_, ligne) => ligne.article.id == article.id);
      }
    });
  }

  Future<void> _ouvrirGalerie(_Article article) async {
    if (_operation || _envoiEnAttente != null) return;
    final initiales = _selection.values
        .where((ligne) => ligne.article.id == article.id)
        .map((ligne) => ligne.photo.id)
        .toList();
    final resultat = await Navigator.of(context).push<List<String>>(
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: null,
          photoInitiale: null,
          photosPubliques: article.photos
              .map(
                (photo) => PhotoPubliqueGalerie(id: photo.id, url: photo.url),
              )
              .toList(),
          selectionCommande: true,
          selectionMultipleCommande: true,
          confirmerSelectionCommande: true,
          selectionPubliqueInitiale: initiales,
        ),
      ),
    );
    if (!mounted || resultat == null) return;
    final articleCourant =
        _articles.where((element) => element.id == article.id).firstOrNull ??
        article;
    setState(() {
      _selection.removeWhere(
        (id, ligne) => ligne.article.id == article.id && !resultat.contains(id),
      );
      for (final photo in articleCourant.photos) {
        if (resultat.contains(photo.id)) {
          _selection.putIfAbsent(
            photo.id,
            () => _Selection(articleCourant, photo),
          );
        }
      }
    });
  }

  Future<void> _envoyer() async {
    if (_operation || (_selection.isEmpty && _envoiEnAttente == null)) return;
    setState(() => _operation = true);
    try {
      var envoi = _envoiEnAttente;
      if (envoi == null) {
        Map<String, String>? coordonnees;
        if (_recu?['type'] == 'publicite') {
          coordonnees = await _demanderCoordonnees();
          if (coordonnees == null || !mounted) return;
        }
        envoi = {
          'cle_soumission': const Uuid().v4(),
          if (coordonnees != null) ...coordonnees,
          'lignes': _selection.values
              .map(
                (ligne) => {
                  'article_id': ligne.article.id,
                  'photo_id': ligne.photo.id,
                  'quantite': ligne.quantite,
                },
              )
              .toList(),
        };
        await _stockage.write(key: _cleStockage, value: jsonEncode(envoi));
        _envoiEnAttente = envoi;
      }
      final confirmation = await Supa.requeteRecuPublic({
        'action': 'envoyer',
        'jeton': widget.jeton,
        ...envoi,
      });
      if (confirmation['reference'] is! String ||
          confirmation['total'] is! num) {
        throw const FormatException('Confirmation de commande invalide.');
      }
      await _stockage.delete(key: _cleStockage);
      if (!mounted) return;
      setState(() {
        _envoiEnAttente = null;
        _selection.clear();
        _resumeOuvert = false;
      });
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Merci !'),
          content: Text(
            'Votre sélection a bien été transmise à notre équipe DIVINA LLC. '
            'Nous vous contacterons pour confirmer votre commande.\n\n'
            'Référence : ${confirmation['reference']}\n'
            'Total estimé : ${confirmation['total']} FCFA',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('FERMER'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Envoi non confirmé : ${texteErreur(error)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _operation = false);
    }
  }

  Future<Map<String, String>?> _demanderCoordonnees() async {
    final formulaire = GlobalKey<FormState>();
    final client = TextEditingController();
    final telephone = TextEditingController();
    final note = TextEditingController();
    try {
      return await showDialog<Map<String, String>>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Vos coordonnées'),
          content: Form(
            key: formulaire,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextFormField(
                    controller: client,
                    maxLength: 120,
                    decoration: const InputDecoration(
                      labelText: 'Nom (facultatif)',
                    ),
                  ),
                  TextFormField(
                    controller: telephone,
                    maxLength: 30,
                    keyboardType: TextInputType.phone,
                    decoration: const InputDecoration(labelText: 'Téléphone *'),
                    validator: (value) =>
                        !RegExp(
                              r'^\+?[0-9 ()-]+$',
                            ).hasMatch(value?.trim() ?? '') ||
                            lienWhatsApp(value) == null
                        ? 'Saisissez un numéro de téléphone valide.'
                        : null,
                  ),
                  TextFormField(
                    controller: note,
                    maxLength: 1000,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Note (facultative)',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () {
                if (formulaire.currentState?.validate() != true) return;
                Navigator.pop(context, {
                  'client': client.text.trim(),
                  'telephone': telephone.text.trim(),
                  'note': note.text.trim(),
                });
              },
              child: const Text('ENVOYER'),
            ),
          ],
        ),
      );
    } finally {
      client.dispose();
      telephone.dispose();
      note.dispose();
    }
  }

  Future<void> _pdf({required bool imprimer}) async {
    final recu = _recu;
    if (_operation || recu == null) return;
    setState(() => _operation = true);
    try {
      final lignes = <Map<String, dynamic>>[];
      final photos = <String, pw.MemoryImage>{};
      for (final valeur in recu['lignes'] as List) {
        if (valeur is! Map)
          throw const FormatException('Ligne de reçu invalide.');
        final ligne = Map<String, dynamic>.from(valeur);
        lignes.add(ligne);
        final url = ligne['image_produit_url'];
        if (url is String && url.isNotEmpty && !photos.containsKey(url)) {
          final resultat = await http.get(Uri.parse(url));
          if (resultat.statusCode != 200) {
            throw StateError('Une photo du reçu est indisponible.');
          }
          photos[url] = pw.MemoryImage(resultat.bodyBytes);
        }
      }
      final Uint8List document = await genererRecuPublicPdf(
        commande: recu,
        lignes: lignes,
        statutAffiche: _statut(recu['statut']),
        emission: DateTime.now(),
        photos: photos,
      );
      if (imprimer) {
        await Printing.layoutPdf(
          name: 'recu-${recu['reference']}.pdf',
          format: PdfPageFormat.a4,
          onLayout: (_) async => document,
        );
      } else {
        await Printing.sharePdf(
          bytes: document,
          filename: 'recu-${recu['reference']}.pdf',
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Reçu indisponible : ${texteErreur(error)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _operation = false);
    }
  }

  String _statut(Object? statut) => switch (statut) {
    'A_VALIDER' => 'À valider',
    'EN_ATTENTE' => 'En attente',
    'EN_LIVRAISON' => 'En livraison',
    'LIVREE' => 'Livrée',
    'ANNULEE' => 'Annulée',
    'REJETEE' => 'Rejetée',
    'RETOUR_DEMANDE' => 'Retour demandé',
    'IMPRESSION_CODE_BARRE' => 'Retour en traitement',
    'RETOURNEE' => 'Retournée',
    _ => statut?.toString() ?? 'Indisponible',
  };

  Widget _image(String? url, {double? height}) => url == null || url.isEmpty
      ? SizedBox(height: height, child: const Icon(Icons.image_outlined))
      : Image.network(
          url,
          height: height,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => SizedBox(
            height: height,
            child: const Center(child: Text('Photo indisponible')),
          ),
        );

  Widget _recuWidget() {
    final recu = _recu!;
    final lignes = recu['lignes'] as List;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Votre reçu', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text('Commande ${recu['reference']} · ${_statut(recu['statut'])}'),
            Text('Date : ${recu['cree_le']}'),
            if ((recu['photos_historiques_indisponibles'] as int? ?? 0) > 0)
              const Text('Certaines photos historiques sont indisponibles.'),
            const Divider(),
            for (final valeur in lignes)
              if (valeur is Map)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: SizedBox(
                    width: 52,
                    child: _image(
                      valeur['image_produit_url'] as String?,
                      height: 52,
                    ),
                  ),
                  title: Text('${valeur['produit']}'),
                  subtitle: Text(
                    '${valeur['quantite']} × ${valeur['prix_recu_client']} FCFA',
                  ),
                  trailing: Text('${valeur['total_recu_client']} FCFA'),
                ),
            const Divider(),
            Text('Livraison : ${recu['frais_livraison']} FCFA'),
            Text(
              'Total : ${recu['total_reel_encaisse']} FCFA',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17),
            ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _operation ? null : () => _pdf(imprimer: false),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Télécharger'),
                ),
                TextButton.icon(
                  onPressed: _operation ? null : () => _pdf(imprimer: true),
                  icon: const Icon(Icons.print_outlined),
                  label: const Text('Imprimer'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _carte(_Article article) {
    final ligneSelectionnee = _selection.values
        .where((ligne) => ligne.article.id == article.id)
        .firstOrNull;
    final coche = ligneSelectionnee != null;
    final bloque = _operation || _envoiEnAttente != null;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: coche ? _accent : Colors.transparent, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                InkWell(
                  onTap: bloque ? null : () => _ouvrirGalerie(article),
                  child: ClipRRect(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(12),
                    ),
                    child: _image(article.photos.first.url),
                  ),
                ),
                Positioned(
                  left: 4,
                  top: 4,
                  child: Material(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    child: Checkbox(
                      value: coche,
                      onChanged: bloque
                          ? null
                          : (valeur) =>
                                _selectionnerArticle(article, valeur == true),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(article.nom, maxLines: 2, overflow: TextOverflow.ellipsis),
                if (article.remise > 0)
                  Text(
                    '${article.prixInitial} FCFA · -${article.remise.toStringAsFixed(0)} %',
                    style: const TextStyle(
                      decoration: TextDecoration.lineThrough,
                    ),
                  ),
                Text(
                  '${article.prix} FCFA',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '${article.photos.length} photo(s)',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
                if (ligneSelectionnee != null)
                  Row(
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Diminuer la quantité',
                        onPressed: bloque || ligneSelectionnee.quantite <= 1
                            ? null
                            : () =>
                                  setState(() => ligneSelectionnee.quantite--),
                        icon: const Icon(Icons.remove),
                      ),
                      Text('${ligneSelectionnee.quantite}'),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Augmenter la quantité',
                        onPressed: bloque || ligneSelectionnee.quantite >= 100
                            ? null
                            : () =>
                                  setState(() => ligneSelectionnee.quantite++),
                        icon: const Icon(Icons.add),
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

  Widget _vitrine() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          'Découvrez aussi nos autres articles',
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
      if (_articles.isEmpty && !_chargement)
        const Padding(
          padding: EdgeInsets.all(12),
          child: Text('Aucun article disponible pour le moment.'),
        ),
      if (_promotionActive)
        Card(
          color: const Color(0xFFFFE8EF),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Découvrez nos promotions en cours !',
              textAlign: TextAlign.center,
              style: Theme.of(
                context,
              ).textTheme.titleMedium?.copyWith(color: _accent),
            ),
          ),
        ),
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: _articles.length,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 240,
          mainAxisExtent: 285,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
        ),
        itemBuilder: (_, index) => _carte(_articles[index]),
      ),
      if (_plus)
        Center(
          child: TextButton(
            onPressed: _chargement || _rafraichissement
                ? null
                : () => _chargerPage(_page + 1),
            child: const Text('Voir plus d’articles'),
          ),
        ),
      if (_chargement) const Center(child: CircularProgressIndicator()),
    ],
  );

  Widget _resume() {
    final total = _selection.values.fold<int>(
      0,
      (somme, ligne) => somme + ligne.article.prix * ligne.quantite,
    );
    return Material(
      elevation: 8,
      color: Colors.white,
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_resumeOuvert)
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .35,
                ),
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final ligne in _selection.values)
                      ListTile(
                        leading: SizedBox(
                          width: 44,
                          child: _image(ligne.photo.url, height: 44),
                        ),
                        title: Text(ligne.article.nom),
                        subtitle: Text(
                          '${ligne.article.prix} FCFA × ${ligne.quantite}',
                        ),
                        trailing: Wrap(
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            IconButton(
                              onPressed:
                                  _operation ||
                                      _envoiEnAttente != null ||
                                      ligne.quantite <= 1
                                  ? null
                                  : () => setState(() => ligne.quantite--),
                              icon: const Icon(Icons.remove),
                            ),
                            Text('${ligne.quantite}'),
                            IconButton(
                              onPressed:
                                  _operation ||
                                      _envoiEnAttente != null ||
                                      ligne.quantite >= 100
                                  ? null
                                  : () => setState(() => ligne.quantite++),
                              icon: const Icon(Icons.add),
                            ),
                            IconButton(
                              tooltip: 'Retirer',
                              onPressed: _operation || _envoiEnAttente != null
                                  ? null
                                  : () => setState(
                                      () => _selection.remove(ligne.photo.id),
                                    ),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextButton(
                      onPressed: () =>
                          setState(() => _resumeOuvert = !_resumeOuvert),
                      child: Text(
                        _envoiEnAttente != null
                            ? 'Envoi en attente de confirmation'
                            : 'Articles sélectionnés (${_selection.length}) · $total FCFA',
                        maxLines: 2,
                      ),
                    ),
                  ),
                  FilledButton(
                    onPressed:
                        _operation ||
                            (_selection.isEmpty && _envoiEnAttente == null)
                        ? null
                        : _envoyer,
                    child: Text(
                      _envoiEnAttente == null
                          ? 'Envoyer ma commande'
                          : 'Réessayer',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final erreurInitiale = _erreur != null && _recu == null;
    final publiciteManuelle = _recu?['type'] == 'publicite';
    return Scaffold(
      backgroundColor: const Color(0xFFFFF8F8),
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: _accent,
        foregroundColor: Colors.white,
        title: const Text('DIVINA LLC · Beauty & Lingerie'),
      ),
      bottomNavigationBar: _recu == null ? null : _resume(),
      body: erreurInitiale
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Impossible de charger le reçu : $_erreur'),
                  TextButton(
                    onPressed: _initialiser,
                    child: const Text('RÉESSAYER'),
                  ),
                ],
              ),
            )
          : _recu == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  publiciteManuelle
                      ? 'Bienvenue chez DIVINA LLC'
                      : 'Merci pour votre achat !',
                  textAlign: TextAlign.center,
                  style: Theme.of(
                    context,
                  ).textTheme.headlineSmall?.copyWith(color: _accent),
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    publiciteManuelle
                        ? 'Découvrez notre sélection et transmettez-nous vos envies.'
                        : 'Merci pour votre confiance.',
                    textAlign: TextAlign.center,
                  ),
                ),
                if (_erreur != null)
                  Text('Articles supplémentaires indisponibles : $_erreur'),
                if (_erreurPhotos != null)
                  ListTile(
                    title: Text(
                      'Actualisation des photos impossible : $_erreurPhotos',
                    ),
                    trailing: TextButton(
                      onPressed: _rafraichirPhotos,
                      child: const Text('RÉESSAYER'),
                    ),
                  ),
                if (publiciteManuelle)
                  _vitrine()
                else
                  LayoutBuilder(
                    builder: (context, contraintes) =>
                        contraintes.maxWidth < 750
                        ? Column(children: [_recuWidget(), _vitrine()])
                        : Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 4, child: _recuWidget()),
                              const SizedBox(width: 12),
                              Expanded(flex: 6, child: _vitrine()),
                            ],
                          ),
                  ),
                const SizedBox(height: 16),
                const Text(
                  'DIVINA LLC · Beauty & Lingerie',
                  textAlign: TextAlign.center,
                ),
              ],
            ),
    );
  }
}
