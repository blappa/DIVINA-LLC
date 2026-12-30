import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/gestures.dart';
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
  const RecuPublicPage({
    super.key,
    required this.jeton,
    this.codeAffiliation,
    this.jetonAccesAffiliation,
    this.telephoneAffiliateur,
    this.commissionDisponible = 0,
    this.achatPourSoi = false,
  });

  final String jeton;
  final String? codeAffiliation;
  final String? jetonAccesAffiliation;
  final String? telephoneAffiliateur;
  final int commissionDisponible;
  final bool achatPourSoi;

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
    required this.codeBarres,
    this.selection = false,
  });

  final String id;
  final String nom;
  final int prix;
  final int prixInitial;
  final double remise;
  final List<_Photo> photos;
  final String? codeBarres;

  /// Article choisi lors de la création de la publicité.
  final bool selection;

  factory _Article.fromJson(Map<dynamic, dynamic> json) {
    final id = json['id'];
    final nom = json['nom'];
    final prix = json['prix_vente'];
    final initial = json['prix_initial'];
    final remise = json['remise_pourcentage'];
    final donneesPhotos = json['photos'];
    final codeBarres = json['code_barres'];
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
        (donneesPhotos != null && donneesPhotos is! List)) {
      throw const FormatException('Article public invalide.');
    }
    final photos = <_Photo>[];
    if (donneesPhotos is List) {
      for (final valeur in donneesPhotos) {
        if (valeur is! Map ||
            valeur['id'] is! String ||
            (valeur['id'] as String).trim().isEmpty ||
            valeur['url'] is! String) {
          continue;
        }
        final urlTexte = (valeur['url'] as String).trim();
        final url = Uri.tryParse(urlTexte);
        if (url == null || !url.hasAuthority || url.scheme != 'https') {
          continue;
        }
        photos.add(_Photo((valeur['id'] as String).trim(), urlTexte));
      }
    }
    return _Article(
      id: id,
      nom: nom,
      prix: prix,
      prixInitial: initial,
      remise: remise.toDouble(),
      photos: photos,
      codeBarres: codeBarres is String && codeBarres.trim().isNotEmpty
          ? codeBarres.trim()
          : null,
      selection: json['selection'] == true,
    );
  }
}

class _Selection {
  _Selection(this.article, this.photo);
  _Article article;
  _Photo photo;
  int quantite = 1;
  String? taille;
}

const _tailles = ['S', 'M', 'L', 'XL', '2XL', '3XL', '4XL', '5XL'];
const _accent = Color(0xFF8A2452);

Widget _image(String? url, {double? height, BoxFit fit = BoxFit.cover}) =>
    url == null || url.isEmpty
    ? SizedBox(height: height, child: const Icon(Icons.image_outlined))
    : Image.network(
        url,
        height: height,
        fit: fit,
        errorBuilder: (_, _, _) => SizedBox(
          height: height,
          child: const Center(child: Text('Photo indisponible')),
        ),
      );

class _RecuPublicPageState extends State<RecuPublicPage> {
  static const _stockage = FlutterSecureStorage();
  final _articles = <_Article>[];
  final _selection = <String, _Selection>{};
  Map<String, dynamic>? _recu;
  Map<String, dynamic>? _client;
  Map<String, dynamic>? _envoiEnAttente;
  String? _erreur;
  bool _chargement = true;
  bool _operation = false;
  bool _plus = false;
  bool _promotionActive = false;
  bool _rafraichissement = false;
  String? _erreurPhotos;
  Timer? _timerPhotos;
  Timer? _timerMessagesAffiliation;
  int _messageAffiliation = 0;
  DateTime? _dernierRafraichissement;
  int _page = 0;

  String get _cleStockage =>
      'recu-public-envoi-${sha256.convert(utf8.encode(widget.jeton))}';

  @override
  void initState() {
    super.initState();
    _initialiser();
    // Les changements de la publicité et les adresses signées des photos sont
    // repris sans perdre la sélection.
    _timerPhotos = Timer.periodic(const Duration(minutes: 1), (_) {
      final dernier = _dernierRafraichissement;
      if (dernier != null &&
          DateTime.now().difference(dernier) >= const Duration(minutes: 1)) {
        unawaited(_rafraichirPhotos());
      }
    });
    if (widget.codeAffiliation != null) {
      _timerMessagesAffiliation = Timer.periodic(const Duration(seconds: 5), (
        _,
      ) {
        if (mounted) setState(() => _messageAffiliation++);
      });
    }
  }

  @override
  void dispose() {
    _timerPhotos?.cancel();
    _timerMessagesAffiliation?.cancel();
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
        final client = donnees['client'];
        _client = client is Map ? Map<String, dynamic>.from(client) : null;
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
          codeBarresPublic: article.codeBarres,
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
        final coordonnees = await _ouvrirPanier();
        if (coordonnees == null || !mounted || _selection.isEmpty) return;
        envoi = {
          'cle_soumission': const Uuid().v4(),
          ...coordonnees,
          'lignes': _selection.values
              .map(
                (ligne) => {
                  'article_id': ligne.article.id,
                  'photo_id': ligne.photo.id,
                  'quantite': ligne.quantite,
                  'taille': ligne.taille,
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
        if (widget.codeAffiliation != null)
          'code_affiliation': widget.codeAffiliation,
        if (widget.jetonAccesAffiliation != null)
          'jeton_acces_affiliation': widget.jetonAccesAffiliation,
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
      });
      await ecrireSurWhatsApp(
        context,
        '+237692153110',
        message:
            'Bonjour DIVINA LLC, ma commande ${confirmation['reference']} '
            'est déjà enregistrée. Merci de la prendre en compte le plus '
            'rapidement possible. Je vous écris aussi sur WhatsApp pour '
            'accélérer votre réponse. Merci.',
      );
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Merci !'),
          content: Text(
            'Votre commande a bien été enregistrée en brouillon et transmise '
            'à notre équipe DIVINA LLC. '
            'Un message WhatsApp prérempli s’ouvre pour demander à la boutique '
            'de prendre votre commande en compte au plus vite. Appuyez sur '
            'Envoyer dans WhatsApp pour transmettre ce message.\n\n'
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
      if (error.toString().toLowerCase().contains(
        'commission disponible insuffisante',
      )) {
        await _stockage.delete(key: _cleStockage);
        _envoiEnAttente = null;
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Envoi non confirmé : ${texteErreur(error)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _operation = false);
    }
  }

  /// Récapitulatif avant confirmation. Un lien de publicité demande le contact ;
  /// le client d'un reçu est déjà identifié. Retourne null si annulé.
  Future<Map<String, dynamic>?> _ouvrirPanier() async {
    final formulaire = GlobalKey<FormState>();
    final publicite = _recu?['type'] == 'publicite';
    final client = TextEditingController();
    final telephone = TextEditingController();
    final note = TextEditingController();
    final commission = TextEditingController(text: '0');
    if (widget.achatPourSoi) {
      telephone.text = widget.telephoneAffiliateur ?? '';
      client.text = 'Affilié';
    }
    try {
      return await showModalBottomSheet<Map<String, dynamic>>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        showDragHandle: true,
        builder: (context) => StatefulBuilder(
          builder: (context, rafraichir) {
            void changer(VoidCallback action) {
              setState(action);
              rafraichir(() {});
            }

            final total = _selection.values.fold<int>(
              0,
              (somme, ligne) => somme + ligne.article.prix * ligne.quantite,
            );
            return Padding(
              padding: EdgeInsets.fromLTRB(
                16,
                0,
                16,
                16 + MediaQuery.viewInsetsOf(context).bottom,
              ),
              child: Form(
                key: formulaire,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        'Votre panier',
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      for (final ligne in _selection.values.toList())
                        _lignePanier(ligne, changer),
                      const Divider(),
                      Text(
                        'Total estimatif : $total FCFA',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 17,
                        ),
                      ),
                      if (widget.jetonAccesAffiliation != null) ...[
                        const SizedBox(height: 8),
                        Card(
                          color: const Color(0xFFF2F8F3),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Commission disponible : '
                                  '${widget.commissionDisponible} FCFA',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                const Text(
                                  'Saisissez le montant à appliquer. Il sera '
                                  'réservé dès la confirmation ; le solde suivra '
                                  'le paiement habituel.',
                                ),
                              ],
                            ),
                          ),
                        ),
                        TextFormField(
                          controller: commission,
                          maxLength: 10,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Commission à utiliser (FCFA)',
                            helperText: 'Saisissez 0 pour ne pas en utiliser.',
                          ),
                          validator: (value) {
                            final montant = int.tryParse(value?.trim() ?? '');
                            if (montant == null || montant < 0) {
                              return 'Saisissez un montant valide.';
                            }
                            if (montant > widget.commissionDisponible) {
                              return 'Le montant dépasse la commission disponible.';
                            }
                            if (montant > total) {
                              return 'Le montant dépasse le total des articles.';
                            }
                            return null;
                          },
                        ),
                      ],
                      if (publicite) ...[
                        TextFormField(
                          controller: telephone,
                          maxLength: 30,
                          keyboardType: TextInputType.phone,
                          decoration: const InputDecoration(
                            labelText: 'Contact téléphone ou WhatsApp *',
                          ),
                          validator: (value) =>
                              !RegExp(
                                    r'^\+?[0-9 ()-]+$',
                                  ).hasMatch(value?.trim() ?? '') ||
                                  lienWhatsApp(value) == null
                              ? 'Saisissez un numéro de téléphone valide.'
                              : null,
                        ),
                        TextFormField(
                          controller: client,
                          maxLength: 120,
                          decoration: const InputDecoration(
                            labelText: 'Nom (facultatif)',
                          ),
                        ),
                        TextFormField(
                          controller: note,
                          maxLength: 1000,
                          maxLines: 2,
                          decoration: const InputDecoration(
                            labelText: 'Commentaire (facultatif)',
                          ),
                        ),
                      ],
                      const SizedBox(height: 12),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: _accent),
                        onPressed: _selection.isEmpty
                            ? null
                            : () {
                                if (formulaire.currentState?.validate() !=
                                    true) {
                                  return;
                                }
                                Navigator.pop(context, <String, dynamic>{
                                  if (publicite) ...{
                                    'client': client.text.trim(),
                                    'telephone': telephone.text.trim(),
                                    'note': note.text.trim(),
                                  },
                                  if (widget.jetonAccesAffiliation != null)
                                    'commission_montant': int.parse(
                                      commission.text.trim(),
                                    ),
                                });
                              },
                        child: const Text('Confirmer'),
                      ),
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Fermer'),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      );
    } finally {
      client.dispose();
      telephone.dispose();
      note.dispose();
      commission.dispose();
    }
  }

  Widget _lignePanier(_Selection ligne, void Function(VoidCallback) changer) =>
      Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            SizedBox(width: 52, child: _image(ligne.photo.url, height: 52)),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(ligne.article.nom, maxLines: 2),
                  Text('${ligne.article.prix} FCFA'),
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _ChoixTaille(
                        taille: ligne.taille,
                        onChanged: (taille) =>
                            changer(() => ligne.taille = taille),
                      ),
                      IconButton(
                        tooltip: 'Diminuer la quantité',
                        visualDensity: VisualDensity.compact,
                        onPressed: ligne.quantite <= 1
                            ? null
                            : () => changer(() => ligne.quantite--),
                        icon: const Icon(Icons.remove),
                      ),
                      Text('${ligne.quantite}'),
                      IconButton(
                        tooltip: 'Augmenter la quantité',
                        visualDensity: VisualDensity.compact,
                        onPressed: ligne.quantite >= 100
                            ? null
                            : () => changer(() => ligne.quantite++),
                        icon: const Icon(Icons.add),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'Retirer',
              onPressed: () => changer(() => _selection.remove(ligne.photo.id)),
              icon: const Icon(Icons.close),
            ),
          ],
        ),
      );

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

  Widget _recuWidget() {
    final recu = _recu!;
    final lignes = recu['lignes'] as List;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Votre commande précédente',
              style: Theme.of(
                context,
              ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 8),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              runSpacing: 6,
              children: [
                Text('Commande ${recu['reference']}'),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFF0D9),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: const Text(
                    'En cours de préparation',
                    style: TextStyle(
                      color: Color(0xFF8A4B08),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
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
              'Total estimatif : ${recu['total_reel_encaisse']} FCFA',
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

  Widget _carte(_Article article) => _CarteVitrine(
    key: ValueKey(article.id),
    article: article,
    selection: _selection,
    bloque: _operation || _envoiEnAttente != null,
    onGalerie: () => _ouvrirGalerie(article),
    onChoisir: (photo, choisi) => setState(() {
      if (choisi) {
        _selection.putIfAbsent(photo.id, () => _Selection(article, photo));
      } else {
        _selection.remove(photo.id);
      }
    }),
    onTaille: (ligne, taille) => setState(() => ligne.taille = taille),
    onQuantite: (ligne, quantite) => setState(() => ligne.quantite = quantite),
  );

  Widget _section(String titre, List<_Article> articles) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 20, 4, 12),
        child: Text(
          titre,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(
            color: _accent,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: articles.length,
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 300,
          mainAxisExtent: 420,
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
        ),
        itemBuilder: (_, index) => _carte(articles[index]),
      ),
    ],
  );

  Widget _vitrine() {
    final publicite = _recu?['type'] == 'publicite';
    final choisis = publicite
        ? [..._articles.where((article) => article.selection)]
        : <_Article>[];
    final autres = publicite
        ? [..._articles.where((article) => !article.selection)]
        : _articles;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_articles.isNotEmpty)
          _Banniere(articles: _articles, promotion: _promotionActive),
        if (choisis.isNotEmpty) _section('Sélection / Premier choix', choisis),
        if (autres.isNotEmpty)
          _section(
            publicite ? 'Catalogue' : 'Découvrez aussi nos autres articles',
            autres,
          ),
        if (_articles.isEmpty && !_chargement)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Aucun article disponible pour le moment.'),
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
  }

  int get _totalSelection => _selection.values.fold<int>(
    0,
    (somme, ligne) => somme + ligne.article.prix * ligne.quantite,
  );

  Future<void> _ouvrirPanierDetails() async {
    if (_selection.isEmpty && _envoiEnAttente == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Mon panier',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                for (final ligne in _selection.values)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(ligne.article.nom),
                    subtitle: Text(
                      '${ligne.quantite} article(s) · ${ligne.article.prix} FCFA',
                    ),
                    trailing: Text(
                      '${ligne.article.prix * ligne.quantite} FCFA',
                    ),
                  ),
                const Divider(),
                Text(
                  'Total estimatif : $_totalSelection FCFA',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: _accent),
                  onPressed: _operation || _selection.isEmpty
                      ? null
                      : () {
                          Navigator.pop(context);
                          unawaited(_envoyer());
                        },
                  icon: const Icon(Icons.send_outlined),
                  label: const Text('Soumettre ma commande'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _panierSelectionne() => Card(
    color: const Color(0xFFFFF1F4),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.shopping_bag_outlined, color: _accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Votre panier',
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(
                    color: _accent,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text('${_selection.length} article(s)'),
            ],
          ),
          for (final ligne in _selection.values)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(ligne.article.nom),
              subtitle: Text('${ligne.quantite} × ${ligne.article.prix} FCFA'),
              trailing: IconButton(
                tooltip: 'Retirer du panier',
                onPressed: _operation
                    ? null
                    : () => setState(() {
                        _selection.remove(ligne.photo.id);
                      }),
                icon: const Icon(Icons.close),
              ),
            ),
          const Divider(),
          Text(
            'Total estimatif : $_totalSelection FCFA',
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17),
          ),
          const SizedBox(height: 10),
          FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: _accent),
            onPressed: _operation ? null : _envoyer,
            icon: const Icon(Icons.send_outlined),
            label: const Text('Soumettre ma commande'),
          ),
        ],
      ),
    ),
  );

  Widget? _resume() {
    if (_selection.isEmpty && _envoiEnAttente == null) return null;
    return Material(
      elevation: 8,
      color: Colors.white,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            children: [
              IconButton(
                tooltip: 'Ouvrir le panier',
                onPressed: _ouvrirPanierDetails,
                icon: Badge(
                  label: Text('${_selection.length}'),
                  child: const Icon(Icons.shopping_cart_outlined),
                ),
              ),
              Expanded(
                child: Text(
                  _envoiEnAttente != null
                      ? 'Envoi en attente de confirmation'
                      : 'Total estimatif : $_totalSelection FCFA',
                  maxLines: 2,
                ),
              ),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: _accent),
                onPressed:
                    _operation ||
                        (_selection.isEmpty && _envoiEnAttente == null)
                    ? null
                    : _envoyer,
                child: Text(
                  _envoiEnAttente == null ? 'Commander' : 'Réessayer',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _enTete() {
    final publicite = _recu?['type'] == 'publicite';
    final nom = _client?['nom']?.toString() ?? '';
    final telephone = _client?['telephone']?.toString() ?? '';
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          colors: [_accent, Color(0xFFD94F7E)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        children: [
          Text(
            publicite
                ? 'Bienvenue chez DIVINA LLC'
                : nom.isEmpty || nom == 'Client'
                ? 'Merci pour votre achat !'
                : 'Merci $nom !',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w800,
            ),
          ),
          if (!publicite && telephone.isNotEmpty)
            Text(telephone, style: const TextStyle(color: Colors.white)),
          const SizedBox(height: 6),
          Text(
            publicite
                ? 'Choisissez vos styles et transmettez-nous vos envies.'
                : 'Voici le récapitulatif de votre facture. Découvrez également notre catalogue d\'articles juste en bas !',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _banniereAffiliation() {
    const messages = [
      'On gère ça vite hein ! Choisis ton article et passe ta commande.',
      'Un coup de cœur ? Réserve-le maintenant, ça peut vite partir.',
      'Petit prix, grand style : découvre les articles et envoie ta commande.',
      'Tu es à deux clics de ton prochain look. On attend ta commande !',
    ];
    final message = messages[_messageAffiliation % messages.length];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        gradient: const LinearGradient(
          colors: [Color(0xFFFFF0D9), Color(0xFFFFE3E8)],
        ),
        border: Border.all(color: const Color(0xFFF3C3CB)),
      ),
      child: Row(
        children: [
          const Icon(Icons.bolt_rounded, color: Color(0xFFB42335), size: 25),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'LE BON PLAN DU MOMENT',
                  style: TextStyle(
                    color: Color(0xFF9F2336),
                    fontWeight: FontWeight.w900,
                    fontSize: 11,
                    letterSpacing: .7,
                  ),
                ),
                const SizedBox(height: 3),
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 400),
                  transitionBuilder: (child, animation) => FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, .12),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  ),
                  child: Text(
                    message,
                    key: ValueKey(_messageAffiliation),
                    style: const TextStyle(
                      color: Color(0xFF4B2630),
                      fontWeight: FontWeight.w600,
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
        actions: [
          IconButton(
            tooltip: 'Ouvrir le panier',
            onPressed: _ouvrirPanierDetails,
            icon: Badge(
              isLabelVisible: _selection.isNotEmpty,
              label: Text('${_selection.length}'),
              child: const Icon(Icons.shopping_cart_outlined),
            ),
          ),
        ],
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
                Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 1100),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        _enTete(),
                        if (widget.codeAffiliation != null) ...[
                          const SizedBox(height: 10),
                          _banniereAffiliation(),
                        ],
                        const SizedBox(height: 12),
                        if (_erreur != null)
                          Text(
                            'Articles supplémentaires indisponibles : $_erreur',
                          ),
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
                        // Le reçu reste au-dessus du catalogue sur tout écran.
                        LayoutBuilder(
                          builder: (context, contraintes) {
                            if (publiciteManuelle) return _vitrine();
                            if (contraintes.maxWidth >= 900) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SizedBox(
                                    width: contraintes.maxWidth * .40,
                                    child: _recuWidget(),
                                  ),
                                  const SizedBox(width: 16),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        _vitrine(),
                                        if (_selection.isNotEmpty) ...[
                                          const SizedBox(height: 14),
                                          _panierSelectionne(),
                                        ],
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _recuWidget(),
                                _vitrine(),
                                if (_selection.isNotEmpty) ...[
                                  const SizedBox(height: 14),
                                  _panierSelectionne(),
                                ],
                              ],
                            );
                          },
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'DIVINA LLC · Beauty & Lingerie',
                          textAlign: TextAlign.center,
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

class _ChoixTaille extends StatelessWidget {
  const _ChoixTaille({required this.taille, required this.onChanged});

  final String? taille;
  final ValueChanged<String?>? onChanged;

  @override
  Widget build(BuildContext context) => DropdownButton<String>(
    value: taille,
    hint: const Text('Taille'),
    isDense: true,
    items: [
      for (final valeur in _tailles)
        DropdownMenuItem(value: valeur, child: Text(valeur)),
    ],
    onChanged: onChanged,
  );
}

/// Fiche article : photos à faire défiler en perspective, chacune cochable.
class _CarteVitrine extends StatefulWidget {
  const _CarteVitrine({
    super.key,
    required this.article,
    required this.selection,
    required this.bloque,
    required this.onGalerie,
    required this.onChoisir,
    required this.onTaille,
    required this.onQuantite,
  });

  final _Article article;
  final Map<String, _Selection> selection;
  final bool bloque;
  final VoidCallback onGalerie;
  final void Function(_Photo, bool) onChoisir;
  final void Function(_Selection, String?) onTaille;
  final void Function(_Selection, int) onQuantite;

  @override
  State<_CarteVitrine> createState() => _CarteVitrineState();
}

class _CarteVitrineState extends State<_CarteVitrine> {
  final _pages = PageController(viewportFraction: 0.86);
  int _courante = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _aller(int page) => _pages.animateToPage(
    page,
    duration: const Duration(milliseconds: 350),
    curve: Curves.easeOutCubic,
  );

  Widget _photo(BuildContext context, int index) {
    final photo = widget.article.photos[index];
    final choisie = widget.selection.containsKey(photo.id);
    return AnimatedBuilder(
      animation: _pages,
      builder: (context, enfant) {
        final position = _pages.hasClients && _pages.position.haveDimensions
            ? _pages.page ?? _courante.toDouble()
            : _courante.toDouble();
        final ecart = (index - position).clamp(-1.0, 1.0);
        return Transform(
          alignment: ecart > 0 ? Alignment.centerLeft : Alignment.centerRight,
          transform: Matrix4.identity()
            ..setEntry(3, 2, 0.0015)
            ..rotateY(ecart * 0.7),
          child: Opacity(opacity: 1 - ecart.abs() * 0.35, child: enfant),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Stack(
            fit: StackFit.expand,
            children: [
              InkWell(
                onTap: widget.bloque ? null : widget.onGalerie,
                child: _image(photo.url),
              ),
              Positioned(
                left: 4,
                top: 4,
                child: Material(
                  color: Colors.transparent,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: 18,
                        height: 18,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(2),
                          boxShadow: const [
                            BoxShadow(
                              color: Colors.black54,
                              blurRadius: 3,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                      Checkbox(
                        value: choisie,
                        activeColor: _accent,
                        side: const BorderSide(color: Colors.white, width: 2),
                        onChanged: widget.bloque
                            ? null
                            : (valeur) =>
                                  widget.onChoisir(photo, valeur == true),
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

  @override
  Widget build(BuildContext context) {
    final article = widget.article;
    final sansPhoto = article.photos.isEmpty;
    final courante = sansPhoto
        ? 0
        : _courante.clamp(0, article.photos.length - 1);
    final ligne = sansPhoto
        ? null
        : widget.selection[article.photos[courante].id];
    final choisies = article.photos
        .where((photo) => widget.selection.containsKey(photo.id))
        .length;
    return Card(
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: choisies > 0 ? _accent : Colors.transparent,
          width: 2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: sansPhoto
                ? Container(
                    color: const Color(0xFFF5F1F4),
                    alignment: Alignment.center,
                    child: const Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.image_not_supported_outlined, size: 42),
                        SizedBox(height: 8),
                        Text('Aucune photo disponible'),
                      ],
                    ),
                  )
                : Stack(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: ScrollConfiguration(
                          behavior: const MaterialScrollBehavior().copyWith(
                            dragDevices: PointerDeviceKind.values.toSet(),
                          ),
                          child: PageView.builder(
                            controller: _pages,
                            itemCount: article.photos.length,
                            onPageChanged: (page) =>
                                setState(() => _courante = page),
                            itemBuilder: _photo,
                          ),
                        ),
                      ),
                      if (article.remise > 0)
                        Positioned(
                          right: 8,
                          top: 12,
                          child: _BadgePromotion(
                            texte: '-${article.remise.toStringAsFixed(0)}%',
                          ),
                        ),
                      if (courante > 0)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: IconButton(
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(32, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            tooltip: 'Photo précédente',
                            onPressed: () => _aller(courante - 1),
                            icon: const Icon(
                              Icons.chevron_left,
                              color: Colors.white,
                              shadows: [
                                Shadow(color: Colors.black, blurRadius: 5),
                              ],
                            ),
                          ),
                        ),
                      if (courante < article.photos.length - 1)
                        Align(
                          alignment: Alignment.centerRight,
                          child: IconButton(
                            style: IconButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              padding: EdgeInsets.zero,
                              minimumSize: const Size(32, 32),
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            tooltip: 'Photo suivante',
                            onPressed: () => _aller(courante + 1),
                            icon: const Icon(
                              Icons.chevron_right,
                              color: Colors.white,
                              shadows: [
                                Shadow(color: Colors.black, blurRadius: 5),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  article.nom,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                Wrap(
                  spacing: 8,
                  children: [
                    Text(
                      '${article.prix} FCFA',
                      style: const TextStyle(
                        color: _accent,
                        fontWeight: FontWeight.w800,
                        fontSize: 16,
                      ),
                    ),
                    if (article.remise > 0)
                      Text(
                        '${article.prixInitial} FCFA',
                        style: const TextStyle(
                          decoration: TextDecoration.lineThrough,
                        ),
                      ),
                  ],
                ),
                if (!sansPhoto)
                  Text(
                    'Style ${courante + 1}/${article.photos.length}'
                    '${choisies > 0 ? ' · $choisies choisi(s)' : ''}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                if (ligne != null)
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      _ChoixTaille(
                        taille: ligne.taille,
                        onChanged: widget.bloque
                            ? null
                            : (taille) => widget.onTaille(ligne, taille),
                      ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Diminuer la quantité',
                        onPressed: widget.bloque || ligne.quantite <= 1
                            ? null
                            : () =>
                                  widget.onQuantite(ligne, ligne.quantite - 1),
                        icon: const Icon(Icons.remove),
                      ),
                      Text('${ligne.quantite}'),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        tooltip: 'Augmenter la quantité',
                        onPressed: widget.bloque || ligne.quantite >= 100
                            ? null
                            : () =>
                                  widget.onQuantite(ligne, ligne.quantite + 1),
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
}

class _BadgePromotion extends StatelessWidget {
  const _BadgePromotion({required this.texte});

  final String texte;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF9B1B30), Color(0xFFD81B60)],
      ),
      borderRadius: BorderRadius.circular(999),
      boxShadow: const [
        BoxShadow(
          color: Color(0x40000000),
          blurRadius: 6,
          offset: Offset(0, 2),
        ),
      ],
    ),
    child: Text(
      texte,
      softWrap: false,
      maxLines: 1,
      style: const TextStyle(
        color: Colors.white,
        fontWeight: FontWeight.w700,
        fontSize: 11,
      ),
    ),
  );
}

/// Bannière défilante tirée des articles (promotions d'abord) et messages flash.
class _Banniere extends StatefulWidget {
  const _Banniere({required this.articles, required this.promotion});

  final List<_Article> articles;
  final bool promotion;

  @override
  State<_Banniere> createState() => _BanniereState();
}

class _BanniereState extends State<_Banniere> {
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (mounted) setState(() => _index++);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.articles.isEmpty) return const SizedBox.shrink();
    final promos = widget.articles.where((a) => a.remise > 0).toList();
    final vedettes = (promos.isEmpty ? widget.articles : promos)
        .take(6)
        .toList();
    final article = vedettes[_index % vedettes.length];
    final messages = [
      if (widget.promotion) '🔥 Promotions en cours : les prix doux sont là !',
      '✨ Mon frère, ma sœur, viens choisir ton coup de cœur.',
      '💬 Commande en quelques clics, la boutique te répond rapidement.',
      '🎀 Choisis ton style et ta taille avant que ça ne file.',
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 400),
          child: Container(
            key: ValueKey('message-${_index % messages.length}'),
            padding: const EdgeInsets.all(10),
            color: const Color(0xFFFFE8EF),
            child: Text(
              messages[_index % messages.length],
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: _accent,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        AnimatedSwitcher(
          duration: const Duration(milliseconds: 600),
          child: ClipRRect(
            key: ValueKey(article.id),
            borderRadius: BorderRadius.circular(18),
            child: SizedBox(
              height: 180,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _image(
                    article.photos.isEmpty ? null : article.photos.first.url,
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Color(0x99000000), Color(0x00000000)],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (article.remise > 0)
                          _BadgePromotion(
                            texte:
                                'OFFRE SPÉCIALE -${article.remise.toStringAsFixed(0)}%',
                          )
                        else
                          const Text(
                            'Coup de cœur',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 30,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        Text(
                          article.nom,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        ),
                        Text(
                          '${article.prix} FCFA',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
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
      ],
    );
  }
}
