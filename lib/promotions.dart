import 'dart:async';
import 'messages_erreur.dart';

import 'package:flutter/material.dart';

import 'app.dart';
import 'details_article.dart';
import 'heure_cameroun.dart';
import 'article_image.dart';
import 'prix_achat.dart';
import 'recherche_article.dart';
import 'supabase_service.dart';

DateTime? _datePromotion(Object? value) {
  if (value == null) return null;
  return lireHeureCameroun(value);
}

DateTime _dateSansHeure(DateTime value) =>
    DateTime(value.year, value.month, value.day);

String _texteDatePromotion(DateTime? value) {
  if (value == null) return 'Aucune limite';
  return '${value.day.toString().padLeft(2, '0')}/'
      '${value.month.toString().padLeft(2, '0')}/${value.year}';
}

class PromotionsPage extends StatefulWidget {
  const PromotionsPage({super.key, required this.role});

  final String role;

  @override
  State<PromotionsPage> createState() => _PromotionsPageState();
}

class _PromotionsPageState extends State<PromotionsPage> {
  List<Map<String, dynamic>> _promotions = [];
  List<Map<String, dynamic>> _articles = [];
  List<Produit> _catalogue = [];
  Object? _erreur;
  bool _chargement = true;

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
  }

  Future<void> _charger({bool afficherChargement = false}) async {
    if (afficherChargement && mounted) {
      setState(() {
        _chargement = true;
        _erreur = null;
      });
    }
    try {
      final promotions = await Supa.getPromotions();
      final articles = await Supa.getArticlesPourPromotion();
      final catalogue = await Supa.getArticles();
      if (!mounted) return;
      setState(() {
        _promotions = promotions;
        _articles = articles;
        _catalogue = catalogue;
        _erreur = null;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = error;
        _chargement = false;
      });
    }
  }

  String _articlePromotion(Map<String, dynamic> promotion) {
    if (promotion['article_id'] == null) return 'Tous les articles';
    final articles = promotion['promotion_articles'] as List?;
    if (articles != null && articles.length > 1) {
      return '${articles.length} articles';
    }
    final article = promotion['article'];
    if (article is Map) {
      final nom = article['nom']?.toString();
      if (nom != null && nom.isNotEmpty) return nom;
    }
    return 'Article inactif ou indisponible';
  }

  String _etatPromotion(Map<String, dynamic> promotion) {
    if (promotion['actif'] != true) return 'Désactivée';
    final maintenant = DateTime.now();
    final debut = DateTime.tryParse(promotion['debut']?.toString() ?? '');
    final fin = DateTime.tryParse(promotion['fin']?.toString() ?? '');
    if (debut != null && maintenant.isBefore(debut)) return 'À venir';
    if (fin != null && !maintenant.isBefore(fin)) return 'Terminée';
    return 'En cours';
  }

  void _ouvrirArticlesPromotion(Map<String, dynamic> promotion) {
    final associations = promotion['promotion_articles'] as List? ?? const [];
    final ids = {
      for (final association in associations)
        if (association is Map && association['article_id'] != null)
          association['article_id'].toString(),
    };
    if (ids.isEmpty && promotion['article_id'] != null) {
      ids.add(promotion['article_id'].toString());
    }
    final globale = promotion['article_id'] == null && ids.isEmpty;
    final articles = _articles
        .where(
          (article) => globale
              ? article['actif'] != false
              : ids.contains(article['id'].toString()),
        )
        .toList();
    final idsTrouves = articles
        .map((article) => article['id'].toString())
        .toSet();
    for (final association in associations) {
      if (association is! Map || association['article_id'] == null) continue;
      final id = association['article_id'].toString();
      if (!idsTrouves.add(id)) continue;
      final article = association['article'];
      articles.add({'id': id, 'nom': article is Map ? article['nom'] : null});
    }
    if (!globale && articles.isEmpty) {
      final article = promotion['article'];
      articles.add({'nom': article is Map ? article['nom'] : null});
    }
    final codes = articles
        .map((article) => article['code']?.toString())
        .toSet();
    final catalogue = _catalogue
        .where((produit) => codes.contains(produit.code))
        .toList();
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) => _ArticlesPromotionDialog(
          titre: promotion['titre']?.toString() ?? 'Promotion',
          articles: articles,
          catalogue: catalogue,
          role: widget.role,
        ),
      ),
    );
  }

  Future<void> _ouvrirFormulaire([Map<String, dynamic>? promotion]) async {
    final brouillon = await showDialog<_BrouillonPromotion>(
      context: context,
      builder: (_) => _FormulairePromotionDialog(
        articles: _articles,
        catalogue: _catalogue,
        promotion: promotion,
        role: widget.role,
      ),
    );
    if (brouillon == null) return;
    try {
      await Supa.enregistrerPromotion(
        id: promotion?['id']?.toString(),
        articleIds: brouillon.articleIds,
        titre: brouillon.titre,
        description: brouillon.description,
        remisePourcentage: brouillon.remisePourcentage,
        debut: brouillon.debut,
        fin: brouillon.fin,
        actif: brouillon.actif,
      );
      await _charger(afficherChargement: true);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Promotion enregistrée.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer la promotion : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _changerEtat(Map<String, dynamic> promotion, bool actif) async {
    try {
      await Supa.definirPromotionActive(promotion['id'].toString(), actif);
      await _charger(afficherChargement: true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier la promotion : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _supprimer(Map<String, dynamic> promotion) async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer cette promotion ?'),
        content: Text('« ${promotion['titre']} » sera supprimée.'),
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
    if (confirmer != true) return;
    try {
      await Supa.supprimerPromotion(promotion['id'].toString());
      await _charger(afficherChargement: true);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Promotion supprimée.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer la promotion : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Widget _cartePromotion(Map<String, dynamic> promotion) {
    final debut = _datePromotion(promotion['debut']);
    final fin = _datePromotion(promotion['fin']);
    final etat = _etatPromotion(promotion);
    final remise = promotion['remise_pourcentage'];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    promotion['titre']?.toString() ?? 'Promotion',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (_proprietaire)
                  PopupMenuButton<String>(
                    tooltip: 'Actions sur la promotion',
                    onSelected: (action) {
                      if (action == 'modifier') {
                        unawaited(_ouvrirFormulaire(promotion));
                      } else if (action == 'supprimer') {
                        unawaited(_supprimer(promotion));
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'modifier', child: Text('Modifier')),
                      PopupMenuItem(
                        value: 'supprimer',
                        child: Text('Supprimer'),
                      ),
                    ],
                  ),
              ],
            ),
            Text(
              '${remise is num ? remise : remise ?? 0} % de remise',
              style: const TextStyle(
                color: Colors.deepOrange,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                ActionChip(
                  avatar: const Icon(Icons.inventory_2_outlined, size: 18),
                  label: Text(_articlePromotion(promotion)),
                  onPressed: () => _ouvrirArticlesPromotion(promotion),
                ),
                Chip(
                  avatar: const Icon(Icons.local_offer_outlined, size: 18),
                  label: Text(etat),
                ),
              ],
            ),
            if ((promotion['description']?.toString() ?? '').trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(promotion['description'].toString()),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Du ${_texteDatePromotion(debut)} au ${_texteDatePromotion(fin)}',
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ),
            if (_proprietaire)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Promotion active'),
                value: promotion['actif'] == true,
                onChanged: _chargement
                    ? null
                    : (value) => _changerEtat(promotion, value),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('PROMOTIONS'),
        backgroundColor: const Color(0xFF102A43),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _chargement
                ? null
                : () => unawaited(_charger(afficherChargement: true)),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _chargement && _promotions.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_erreur != null)
                  Card(
                    color: Colors.red.shade50,
                    child: ListTile(
                      leading: const Icon(
                        Icons.error_outline,
                        color: Colors.red,
                      ),
                      title: const Text(
                        'Impossible de charger les promotions.',
                      ),
                      subtitle: Text(_erreur.toString()),
                      trailing: IconButton(
                        tooltip: 'Réessayer',
                        onPressed: () =>
                            unawaited(_charger(afficherChargement: true)),
                        icon: const Icon(Icons.refresh),
                      ),
                    ),
                  ),
                if (!_chargement && _erreur == null && _promotions.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: Text('Aucune promotion enregistrée.'),
                      ),
                    ),
                  ),
                ..._promotions.map(_cartePromotion),
                if (!_proprietaire)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'Consultation seulement : la gestion des promotions est réservée au propriétaire.',
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
      floatingActionButton: _proprietaire
          ? FloatingActionButton.extended(
              onPressed: _chargement ? null : () => _ouvrirFormulaire(),
              icon: const Icon(Icons.add),
              label: const Text('NOUVELLE PROMOTION'),
            )
          : null,
    );
  }
}

class _ArticlesPromotionDialog extends StatefulWidget {
  const _ArticlesPromotionDialog({
    required this.titre,
    required this.articles,
    required this.catalogue,
    required this.role,
  });

  final String titre;
  final List<Map<String, dynamic>> articles;
  final List<Produit> catalogue;
  final String role;

  @override
  State<_ArticlesPromotionDialog> createState() =>
      _ArticlesPromotionDialogState();
}

class _ArticlesPromotionDialogState extends State<_ArticlesPromotionDialog> {
  final _recherche = TextEditingController();
  String? _codeExact;

  @override
  void dispose() {
    _recherche.dispose();
    super.dispose();
  }

  void _appliquerProduit(Produit? produit) {
    if (!mounted || produit == null) return;
    setState(() {
      _recherche.text = produit.code;
      _codeExact = produit.code;
    });
  }

  @override
  Widget build(BuildContext context) {
    final produits = {
      for (final produit in widget.catalogue) produit.code: produit,
    };
    final articles = widget.articles.where((article) {
      final code = article['code']?.toString() ?? '';
      if (_codeExact != null) return code == _codeExact;
      return correspondRechercheArticle(
        '${article['nom'] ?? ''} $code',
        _recherche.text,
      );
    }).toList();
    return Dialog(
      child: SizedBox(
        width: 520,
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Articles en promotion · ${widget.titre}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              TextField(
                controller: _recherche,
                onChanged: (_) => setState(() => _codeExact = null),
                decoration: InputDecoration(
                  labelText: 'Rechercher par nom ou code',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: Wrap(
                    children: [
                      IconButton(
                        tooltip: 'Scanner un code-barres',
                        icon: const Icon(Icons.qr_code_scanner),
                        onPressed: () async => _appliquerProduit(
                          await scannerArticleCatalogue(
                            context,
                            widget.catalogue,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Rechercher par photo',
                        icon: const Icon(Icons.add_a_photo_outlined),
                        onPressed: () async => _appliquerProduit(
                          await rechercherArticleParPhoto(
                            context,
                            widget.catalogue,
                            role: widget.role,
                            catalogueRestreint: true,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: articles.isEmpty
                    ? const Center(child: Text('Aucun article trouvé.'))
                    : ListView.builder(
                        itemCount: articles.length,
                        itemBuilder: (context, index) {
                          final article = articles[index];
                          final code = article['code']?.toString() ?? '';
                          final produit = produits[code];
                          return ListTile(
                            leading: produit == null
                                ? const Icon(Icons.inventory_2_outlined)
                                : ArticleImage(
                                    chemin: produit.imageUrl,
                                    code: produit.code,
                                  ),
                            title: Text(
                              article['nom']?.toString() ??
                                  'Article indisponible',
                            ),
                            subtitle: produit == null
                                ? Text(
                                    '${code.isEmpty ? '' : 'Code : $code\n'}'
                                    'Article inactif ou indisponible',
                                  )
                                : Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('Code : $code'),
                                      DetailsArticle(
                                        produit: produit,
                                        role: widget.role,
                                      ),
                                    ],
                                  ),
                          );
                        },
                      ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('FERMER'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrouillonPromotion {
  const _BrouillonPromotion({
    required this.articleIds,
    required this.titre,
    required this.description,
    required this.remisePourcentage,
    required this.debut,
    required this.fin,
    required this.actif,
  });

  final List<String> articleIds;
  final String titre;
  final String? description;
  final double remisePourcentage;
  final DateTime? debut;
  final DateTime? fin;
  final bool actif;
}

class _FormulairePromotionDialog extends StatefulWidget {
  const _FormulairePromotionDialog({
    required this.articles,
    required this.catalogue,
    required this.promotion,
    required this.role,
  });

  final List<Map<String, dynamic>> articles;
  final List<Produit> catalogue;
  final Map<String, dynamic>? promotion;
  final String role;

  @override
  State<_FormulairePromotionDialog> createState() =>
      _FormulairePromotionDialogState();
}

class _FormulairePromotionDialogState
    extends State<_FormulairePromotionDialog> {
  final _formKey = GlobalKey<FormState>();
  final _rechercheKey = GlobalKey();
  late final TextEditingController _titreCtrl;
  late final TextEditingController _descriptionCtrl;
  late final TextEditingController _remiseCtrl;
  final Set<String> _articleIds = {};
  bool _tousArticles = true;
  String _recherche = '';
  DateTime? _debut;
  DateTime? _fin;
  bool _actif = false;
  String? _erreurDates;

  @override
  void initState() {
    super.initState();
    final promotion = widget.promotion;
    final maintenant = _dateSansHeure(heureCameroun(DateTime.now()));
    _titreCtrl = TextEditingController(
      text: promotion?['titre']?.toString() ?? '',
    );
    _descriptionCtrl = TextEditingController(
      text: promotion?['description']?.toString() ?? '',
    );
    _remiseCtrl = TextEditingController(
      text: promotion?['remise_pourcentage']?.toString() ?? '10',
    );
    _tousArticles = promotion?['article_id'] == null;
    final associations = promotion?['promotion_articles'] as List?;
    if (associations != null) {
      _articleIds.addAll(
        associations.map((article) => article['article_id'].toString()),
      );
    }
    if (_articleIds.isEmpty && promotion?['article_id'] != null) {
      _articleIds.add(promotion!['article_id'].toString());
    }
    _debut = _datePromotion(promotion?['debut']) ?? maintenant;
    _fin =
        _datePromotion(promotion?['fin']) ??
        maintenant.add(const Duration(days: 7));
    _actif = promotion?['actif'] == true;
  }

  @override
  void dispose() {
    _titreCtrl.dispose();
    _descriptionCtrl.dispose();
    _remiseCtrl.dispose();
    super.dispose();
  }

  Future<void> _choisirDate({required bool debut}) async {
    final valeur = debut ? _debut : _fin;
    final maintenant = _dateSansHeure(heureCameroun(DateTime.now()));
    final date = await showDatePicker(
      context: context,
      initialDate: valeur ?? maintenant,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (date == null || !mounted) return;
    setState(() {
      if (debut) {
        _debut = _dateSansHeure(date);
      } else {
        _fin = _dateSansHeure(date);
      }
      _erreurDates = null;
    });
  }

  void _enregistrer() {
    if (!_formKey.currentState!.validate()) return;
    if (!_tousArticles && _articleIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sélectionnez au moins un article.')),
      );
      return;
    }
    if (_debut != null &&
        _fin != null &&
        _dateSansHeure(_fin!).isBefore(_dateSansHeure(_debut!))) {
      setState(() => _erreurDates = 'La fin doit être après le début.');
      return;
    }
    final remise = double.parse(_remiseCtrl.text.trim().replaceAll(',', '.'));
    final finIncluse = _fin == null
        ? null
        : debutDateCameroun(
            _fin!,
          ).add(const Duration(days: 1) - const Duration(seconds: 1));
    Navigator.pop(
      context,
      _BrouillonPromotion(
        articleIds: _tousArticles ? const [] : _articleIds.toList(),
        titre: _titreCtrl.text.trim(),
        description: _descriptionCtrl.text.trim().isEmpty
            ? null
            : _descriptionCtrl.text.trim(),
        remisePourcentage: remise,
        debut: _debut == null ? null : debutDateCameroun(_debut!),
        fin: finIncluse,
        actif: _actif,
      ),
    );
  }

  Widget _champDate(String titre, bool debut) {
    final valeur = debut ? _debut : _fin;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(titre),
      subtitle: Text(_texteDatePromotion(valeur)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: () => _choisirDate(debut: debut),
            child: const Text('CHOISIR'),
          ),
          if (valeur != null)
            IconButton(
              tooltip: 'Effacer la date',
              onPressed: () => setState(() {
                if (debut) {
                  _debut = null;
                } else {
                  _fin = null;
                }
                _erreurDates = null;
              }),
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }

  void _ajouterProduit(Produit? produit) {
    if (produit == null || !mounted) return;
    final article = widget.articles
        .where((a) => a['code'] == produit.code)
        .firstOrNull;
    if (article == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Article indisponible pour cette promotion.'),
        ),
      );
      return;
    }
    setState(() {
      _tousArticles = false;
      _articleIds.add(article['id'].toString());
    });
  }

  Future<void> _rechercherProduitParPhoto() async {
    final produit = await rechercherArticleParPhoto(
      context,
      widget.catalogue,
      role: widget.role,
    );
    if (produit == null || !mounted) return;
    if (!widget.articles.any((article) => article['code'] == produit.code)) {
      try {
        final articles = await Supa.getArticlesPourPromotion();
        if (!mounted) return;
        final article = articles
            .where((article) => article['code'] == produit.code)
            .firstOrNull;
        if (article != null) {
          widget.articles.add(article);
        }
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Impossible de charger l’article : ${texteErreur(error)}',
              ),
            ),
          );
        }
        return;
      }
    }
    if (!widget.catalogue.any((existant) => existant.code == produit.code)) {
      widget.catalogue.add(produit);
    }
    _ajouterProduit(produit);
  }

  Widget _articlesConcernes() {
    final produits = filtrerArticles(widget.catalogue, _recherche);
    final idsParCode = {
      for (final article in widget.articles)
        article['code'].toString(): article['id'].toString(),
    };
    final codesCatalogue = widget.catalogue.map((p) => p.code).toSet();
    final indisponibles = widget.articles
        .where(
          (article) =>
              _articleIds.contains(article['id'].toString()) &&
              !codesCatalogue.contains(article['code']),
        )
        .toList();
    final disponibles = produits
        .where((produit) => idsParCode.containsKey(produit.code))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Articles concernés',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Tous les articles'),
          value: _tousArticles,
          onChanged: (value) {
            setState(() => _tousArticles = value);
            if (!value) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final rechercheContext = _rechercheKey.currentContext;
                if (mounted && rechercheContext != null) {
                  Scrollable.ensureVisible(
                    rechercheContext,
                    alignment: 0,
                    duration: const Duration(milliseconds: 200),
                  );
                }
              });
            }
          },
        ),
        if (!_tousArticles) ...[
          Text('${_articleIds.length} article(s) sélectionné(s)'),
          TextField(
            key: _rechercheKey,
            onChanged: (value) => setState(() => _recherche = value),
            decoration: InputDecoration(
              labelText: 'Rechercher par nom ou code',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: Wrap(
                children: [
                  IconButton(
                    tooltip: 'Scanner un code-barres',
                    icon: const Icon(Icons.qr_code_scanner),
                    onPressed: () async => _ajouterProduit(
                      await scannerArticleCatalogue(context, widget.catalogue),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Rechercher par photo',
                    icon: const Icon(Icons.add_a_photo_outlined),
                    onPressed: _rechercherProduitParPhoto,
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            height: 240,
            child: indisponibles.isEmpty && disponibles.isEmpty
                ? const Center(child: Text('Aucun article trouvé.'))
                : ListView.builder(
                    itemCount: indisponibles.length + disponibles.length,
                    itemBuilder: (context, index) {
                      if (index < indisponibles.length) {
                        final article = indisponibles[index];
                        return CheckboxListTile(
                          value: true,
                          title: Text(article['nom'].toString()),
                          subtitle: const Text(
                            'Article inactif ou indisponible',
                          ),
                          onChanged: (_) => setState(
                            () => _articleIds.remove(article['id'].toString()),
                          ),
                        );
                      }
                      final produit = disponibles[index - indisponibles.length];
                      final id = idsParCode[produit.code]!;
                      return Row(
                        children: [
                          ArticleImage(
                            chemin: produit.imageUrl,
                            code: produit.code,
                            taille: 52,
                          ),
                          Expanded(
                            child: CheckboxListTile(
                              value: _articleIds.contains(id),
                              onChanged: (value) => setState(() {
                                if (value == true) {
                                  _articleIds.add(id);
                                } else {
                                  _articleIds.remove(id);
                                }
                              }),
                              title: Text(produit.nom),
                              subtitle: Text(
                                'Code : ${produit.code}\n'
                                'Achat : ${prixAchatAffiche(produit)} · Vente : ${produit.prixVente} FCFA\n'
                                'Disponible : ${produit.stock}',
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(
        widget.promotion == null
            ? 'Nouvelle promotion'
            : 'Modifier la promotion',
      ),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _titreCtrl,
                decoration: const InputDecoration(
                  labelText: 'Titre de la promotion',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Le titre est obligatoire.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _descriptionCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Description (facultative)',
                ),
              ),
              const SizedBox(height: 10),
              _articlesConcernes(),
              const SizedBox(height: 10),
              TextFormField(
                controller: _remiseCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Remise proposée (%)',
                ),
                validator: (value) {
                  final remise = double.tryParse(
                    (value ?? '').trim().replaceAll(',', '.'),
                  );
                  if (remise == null || remise <= 0 || remise > 100) {
                    return 'Entrez une remise entre 0 et 100 %.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 8),
              _champDate('Début', true),
              _champDate('Fin', false),
              if (_erreurDates != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _erreurDates!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Activer la promotion'),
                value: _actif,
                onChanged: (value) => setState(() => _actif = value),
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
        FilledButton(onPressed: _enregistrer, child: const Text('ENREGISTRER')),
      ],
    );
  }
}
