import 'dart:typed_data';

import 'package:flutter/foundation.dart'
    show TargetPlatform, compute, defaultTargetPlatform;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'app.dart';
import 'article_image.dart';
import 'details_article.dart';
import 'galerie_articles.dart';
import 'messages_erreur.dart';
import 'photo_commande.dart';
import 'reconnaissance_photo.dart';
import 'supabase_service.dart';
import 'vendeuse.dart' show ScannerPage;

final _reconnaissancePartagee = ReconnaissancePhoto();

enum _ChoixRecherchePhoto { creer }

typedef ResultatCodeArticlePhoto = ({String? code, Produit? produit});

bool get scannerCodeBarresDisponible =>
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

Future<String?> ouvrirScannerCodeBarres(BuildContext context) {
  if (!scannerCodeBarresDisponible) return Future.value(null);
  return Navigator.of(
    context,
  ).push<String>(MaterialPageRoute(builder: (_) => const ScannerPage()));
}

Future<ResultatCodeArticlePhoto> analyserCodeArticlePhoto(
  Uint8List photo,
) async {
  final premier = (await compute(detecterCodeSurPhoto, photo))?.trim();
  if (premier == null || premier.isEmpty) return (code: null, produit: null);
  final article = await Supa.rechercherArticleParCode(premier);
  if (article != null) return (code: premier, produit: article);
  final dejaCherches = <String>{premier};
  for (final angle in [0, 90, 15, -15]) {
    final autres = await compute(detecterCodesSurPhoto, (photo, angle));
    for (final valeur in autres) {
      final code = valeur.trim();
      if (code.isEmpty || !dejaCherches.add(code)) continue;
      final produit = await Supa.rechercherArticleParCode(code);
      if (produit != null) return (code: code, produit: produit);
    }
  }
  return (code: premier, produit: null);
}

String _normaliser(String texte) => texte.trim().toLowerCase();

bool correspondRechercheArticle(String texte, String recherche) {
  final termes = _normaliser(recherche).split(RegExp(r'\s+'))
    ..removeWhere((terme) => terme.isEmpty);
  final texteNormalise = _normaliser(texte);
  return termes.every(texteNormalise.contains);
}

List<Produit> filtrerArticles(List<Produit> articles, String recherche) {
  return articles
      .where(
        (produit) => correspondRechercheArticle(
          '${produit.nom} ${produit.code}',
          recherche,
        ),
      )
      .toList();
}

class ListeArticlesFiltrable<T> extends StatefulWidget {
  const ListeArticlesFiltrable({
    super.key,
    required this.articles,
    required this.texteRecherche,
    required this.construire,
    this.actionsRecherche = const [],
    this.resultatsSupplementaires,
    this.enteteResultats,
    this.actionRechercheExterne,
    this.controleurRecherche,
    this.actionsApresScanner = const [],
    this.libelleRecherche = 'Rechercher un article ou un code-barres',
    this.iconeRecherche = Icons.search,
    this.aideRecherche,
    this.scannerRecherche,
    this.scannerActionRecherche,
    this.hauteurMaxResultats,
  });

  final List<Widget> actionsRecherche;
  final Widget? actionRechercheExterne;
  final TextEditingController? controleurRecherche;
  final List<Widget> actionsApresScanner;
  final String libelleRecherche;
  final IconData iconeRecherche;
  final String? aideRecherche;
  final bool? scannerRecherche;
  final Future<void> Function()? scannerActionRecherche;
  final double? hauteurMaxResultats;
  final Iterable<T> articles;
  final String Function(T article) texteRecherche;
  final Widget Function(BuildContext context, T article) construire;
  final List<Widget> Function(BuildContext context, String recherche)?
  resultatsSupplementaires;
  final Widget? enteteResultats;

  @override
  State<ListeArticlesFiltrable<T>> createState() =>
      _ListeArticlesFiltrableState<T>();
}

class _ListeArticlesFiltrableState<T> extends State<ListeArticlesFiltrable<T>> {
  final TextEditingController _controleurInterne = TextEditingController();
  final ScrollController _controleurResultats = ScrollController();

  TextEditingController get _controleurRecherche =>
      widget.controleurRecherche ?? _controleurInterne;

  @override
  void initState() {
    super.initState();
    _controleurRecherche.addListener(_actualiserRecherche);
  }

  @override
  void didUpdateWidget(covariant ListeArticlesFiltrable<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controleurRecherche != widget.controleurRecherche) {
      (oldWidget.controleurRecherche ?? _controleurInterne).removeListener(
        _actualiserRecherche,
      );
      _controleurRecherche.addListener(_actualiserRecherche);
    }
  }

  void _actualiserRecherche() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _controleurRecherche.removeListener(_actualiserRecherche);
    _controleurInterne.dispose();
    _controleurResultats.dispose();
    super.dispose();
  }

  Future<void> _scannerEtFiltrer() async {
    final code = await ouvrirScannerCodeBarres(context);
    if (code != null && mounted) {
      _controleurRecherche.text = code.trim();
    }
  }

  @override
  Widget build(BuildContext context) {
    final rechercheActuelle = _controleurRecherche.text;
    final articles = widget.articles.toList();
    final correspondances = articles
        .where(
          (article) => correspondRechercheArticle(
            widget.texteRecherche(article),
            rechercheActuelle,
          ),
        )
        .toList();
    final supplementaires =
        widget.resultatsSupplementaires?.call(context, rechercheActuelle) ??
        const [];
    final enfantsResultats = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final article in articles)
          Visibility(
            key: ObjectKey(article),
            visible: correspondRechercheArticle(
              widget.texteRecherche(article),
              rechercheActuelle,
            ),
            maintainState: true,
            child: widget.construire(context, article),
          ),
        ...supplementaires,
      ],
    );
    final resultatLimite =
        widget.hauteurMaxResultats != null &&
        correspondances.length + supplementaires.length > 5;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, contraintes) {
            final scannerRecherche = widget.scannerRecherche ?? T == Produit;
            final actions = [
              ...widget.actionsRecherche,
              if (scannerRecherche && scannerCodeBarresDisponible)
                IconButton(
                  tooltip: 'Scanner un code-barres',
                  onPressed: widget.scannerActionRecherche ?? _scannerEtFiltrer,
                  icon: const Icon(Icons.qr_code_scanner),
                ),
              ...widget.actionsApresScanner,
            ];
            final recherche = TextField(
              controller: _controleurRecherche,
              decoration: InputDecoration(
                labelText: widget.libelleRecherche,
                helperText: widget.aideRecherche,
                prefixIcon: Icon(widget.iconeRecherche),
                suffixIcon: actions.isEmpty
                    ? null
                    : Row(mainAxisSize: MainAxisSize.min, children: actions),
              ),
            );
            final action = widget.actionRechercheExterne;
            if (action == null) return recherche;
            if (contraintes.maxWidth < 650) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [recherche, const SizedBox(height: 8), action],
              );
            }
            return Row(
              children: [
                Expanded(child: recherche),
                const SizedBox(width: 12),
                action,
              ],
            );
          },
        ),
        if (widget.enteteResultats != null) widget.enteteResultats!,
        if (correspondances.isEmpty &&
            supplementaires.isEmpty &&
            rechercheActuelle.trim().isNotEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('Aucun article trouvé.'),
          ),
        if (resultatLimite)
          SizedBox(
            height: widget.hauteurMaxResultats,
            child: Scrollbar(
              controller: _controleurResultats,
              thumbVisibility: true,
              child: SingleChildScrollView(
                controller: _controleurResultats,
                primary: false,
                child: enfantsResultats,
              ),
            ),
          )
        else
          enfantsResultats,
      ],
    );
  }
}

/// Ouvre le scanner et retourne l'article dont le code-barres correspond.
Future<Produit?> scannerArticleCatalogue(
  BuildContext context,
  List<Produit> catalogue, {
  Future<String?> Function(BuildContext context)? ouvrirScanner,
}) async {
  final code =
      await (ouvrirScanner?.call(context) ??
          Navigator.push<String>(
            context,
            MaterialPageRoute(builder: (_) => const ScannerPage()),
          ));
  if (code == null || !context.mounted) return null;
  final correspondances = catalogue.where(
    (produit) => produit.code == code.trim(),
  );
  if (correspondances.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Article introuvable pour le code $code.')),
    );
    return null;
  }
  try {
    final article = await Supa.rechercherArticleParCode(code);
    if (!context.mounted) return null;
    if (article == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Article introuvable pour le code $code. Actualisez le catalogue.',
          ),
        ),
      );
      return null;
    }
    return correspondances.first;
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de vérifier le code : ${texteErreur(error)}',
          ),
        ),
      );
    }
    return null;
  }
}

/// Prend ou importe une photo puis propose les articles les plus proches.
Future<Produit?> rechercherArticleParPhoto(
  BuildContext context,
  List<Produit> catalogue, {
  ReconnaissancePhoto? reconnaissance,
  String role = 'VENDEUR',
  Future<void> Function(Uint8List photo)? creerArticle,
  bool catalogueRestreint = false,
}) async {
  final choix = await rechercherSelectionArticleParPhoto(
    context,
    catalogue,
    reconnaissance: reconnaissance,
    role: role,
    creerArticle: creerArticle,
    catalogueRestreint: catalogueRestreint,
  );
  return choix?.produit;
}

Future<({Produit produit, List<String>? photos})?>
rechercherSelectionArticleParPhoto(
  BuildContext context,
  List<Produit> catalogue, {
  ReconnaissancePhoto? reconnaissance,
  String role = 'VENDEUR',
  Future<void> Function(Uint8List photo)? creerArticle,
  bool choixPhotosCommande = false,
  bool selectionMultiple = true,
  bool catalogueRestreint = false,
}) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Prendre une photo'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choisir dans la galerie'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
          ),
        ],
      ),
    ),
  );
  if (source == null || !context.mounted) return null;
  try {
    final photo = await ImagePicker().pickImage(
      source: source,
      maxWidth: 1600,
      maxHeight: 1600,
      requestFullMetadata: false,
    );
    if (photo == null || !context.mounted) return null;
    final contenu = await photo.readAsBytes();
    if (!context.mounted) return null;
    return await choisirSelectionArticleSurPhoto(
      context,
      contenu,
      catalogue,
      reconnaissance: reconnaissance,
      role: role,
      creerArticle: creerArticle,
      choixPhotosCommande: choixPhotosCommande,
      selectionMultiple: selectionMultiple,
      catalogueRestreint: catalogueRestreint,
    );
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de traiter la photo : ${texteErreur(error)}',
          ),
        ),
      );
    }
    return null;
  }
}

Future<Produit?> choisirArticleSurPhoto(
  BuildContext context,
  Uint8List contenu,
  List<Produit> catalogue, {
  ReconnaissancePhoto? reconnaissance,
  String role = 'VENDEUR',
  Future<void> Function(Uint8List photo)? creerArticle,
  bool catalogueRestreint = false,
  ResultatCodeArticlePhoto? analyseCode,
}) async {
  final choix = await choisirSelectionArticleSurPhoto(
    context,
    contenu,
    catalogue,
    reconnaissance: reconnaissance,
    role: role,
    creerArticle: creerArticle,
    catalogueRestreint: catalogueRestreint,
    analyseCode: analyseCode,
  );
  return choix?.produit;
}

Future<({Produit produit, List<String>? photos})?>
choisirSelectionArticleSurPhoto(
  BuildContext context,
  Uint8List contenu,
  List<Produit> catalogue, {
  ReconnaissancePhoto? reconnaissance,
  String role = 'VENDEUR',
  Future<void> Function(Uint8List photo)? creerArticle,
  bool choixPhotosCommande = false,
  bool selectionMultiple = true,
  bool catalogueRestreint = false,
  ResultatCodeArticlePhoto? analyseCode,
}) async {
  final analyse = analyseCode ?? await analyserCodeArticlePhoto(contenu);
  if (!context.mounted) return null;
  final produitBase = analyse.produit;
  if (produitBase != null) {
    final produit = catalogue
        .where((p) => p.code == produitBase.code)
        .firstOrNull;
    if (produit == null && catalogueRestreint) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Article ${produitBase.code} non disponible dans ce catalogue.',
          ),
        ),
      );
      return null;
    }
    if (produit == null && identical(catalogue, Donnees.produits)) {
      Donnees.produits.add(produitBase);
    }
    return (produit: produit ?? produitBase, photos: null);
  }
  final choix = await showModalBottomSheet<Object>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _FeuilleRecherchePhoto(
      photo: contenu,
      catalogue: catalogue,
      reconnaissance: reconnaissance ?? _reconnaissancePartagee,
      role: role,
      peutCreer: creerArticle != null,
      choixPhotosCommande: choixPhotosCommande,
      selectionMultiple: selectionMultiple,
    ),
  );
  if (choix == _ChoixRecherchePhoto.creer && context.mounted) {
    await creerArticle!(contenu);
  }
  return choix is ({Produit produit, List<String>? photos}) ? choix : null;
}

class _FeuilleRecherchePhoto extends StatefulWidget {
  const _FeuilleRecherchePhoto({
    required this.photo,
    required this.catalogue,
    required this.reconnaissance,
    required this.role,
    required this.peutCreer,
    required this.choixPhotosCommande,
    required this.selectionMultiple,
  });

  final Uint8List photo;
  final List<Produit> catalogue;
  final ReconnaissancePhoto reconnaissance;
  final String role;
  final bool peutCreer;
  final bool choixPhotosCommande;
  final bool selectionMultiple;

  @override
  State<_FeuilleRecherchePhoto> createState() => _FeuilleRecherchePhotoState();
}

class BarreProgressionArticles extends StatelessWidget {
  const BarreProgressionArticles({super.key, this.progression});

  final double? progression;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: LinearProgressIndicator(value: progression)),
      if (progression != null) ...[
        const SizedBox(width: 8),
        Text('${(progression! * 100).round()} %'),
      ],
    ],
  );
}

class _FeuilleRecherchePhotoState extends State<_FeuilleRecherchePhoto> {
  bool _analyseEnCours = true;
  double? _progression;
  String? _message;
  List<PropositionPhoto> _propositions = [];
  bool _manuel = false;
  String _recherche = '';

  @override
  void initState() {
    super.initState();
    _analyser();
  }

  Future<void> _analyser() async {
    try {
      final resultat = await widget.reconnaissance.rechercher(
        widget.photo,
        widget.catalogue,
        progression: (termine, total) {
          if (mounted) {
            setState(
              () => _progression = total > 0
                  ? (termine / total).clamp(0.0, 1.0)
                  : null,
            );
          }
        },
      );
      if (!mounted) return;
      final ordreCatalogue = {
        for (var i = 0; i < widget.catalogue.length; i++)
          widget.catalogue[i].code: i,
      };
      final propositions = resultat.propositions.toList()
        ..sort(
          (a, b) => ordreCatalogue[a.produit.code]!.compareTo(
            ordreCatalogue[b.produit.code]!,
          ),
        );
      setState(() {
        _propositions = propositions;
        _manuel = _manuel || resultat.propositions.isEmpty;
        _message = resultat.propositions.isEmpty
            ? 'Aucune proposition disponible. Choisissez l’article manuellement.'
            : _manuel
            ? 'Choisissez l’article manuellement.'
            : 'Vérifiez la photo et choisissez l’article correspondant.';
        _analyseEnCours = false;
      });
    } catch (error) {
      debugPrint('Reconnaissance photo indisponible : $error');
      if (!mounted) return;
      setState(() {
        _manuel = true;
        _message =
            'Reconnaissance indisponible. Choisissez l’article manuellement.';
        _analyseEnCours = false;
      });
    }
  }

  Future<void> _choisirPhotos(Produit produit) async {
    final galerie = GalerieArticlePage(
      code: produit.code,
      photoInitiale: produit.imageUrl,
      selectionCommande: true,
      selectionMultipleCommande: widget.selectionMultiple,
      confirmerSelectionCommande: true,
    );
    final List<String>? photos;
    if (widget.selectionMultiple) {
      photos = await Navigator.of(
        context,
      ).push<List<String>>(MaterialPageRoute(builder: (_) => galerie));
    } else {
      final photo = await Navigator.of(
        context,
      ).push<String>(MaterialPageRoute(builder: (_) => galerie));
      photos = photo == null ? null : [photo];
    }
    if (mounted && photos != null && photos.isNotEmpty) {
      Navigator.pop(context, (produit: produit, photos: photos));
    }
  }

  Widget _tuile(Produit produit) => ListTile(
    leading: ArticleImage(
      chemin: produit.imageUrl,
      code: produit.code,
      onTap: widget.choixPhotosCommande ? () => _choisirPhotos(produit) : null,
    ),
    title: Text(produit.nom),
    subtitle: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Code ${produit.code}'),
        DetailsArticle(produit: produit, role: widget.role),
      ],
    ),
    onTap: () => Navigator.pop(context, (produit: produit, photos: null)),
  );

  @override
  Widget build(BuildContext context) {
    final articles = filtrerArticles(widget.catalogue, _recherche);
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.8,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Image.memory(
                widget.photo,
                height: 100,
                cacheWidth: 400,
                fit: BoxFit.contain,
                errorBuilder: (context, error, stackTrace) =>
                    const Text('Impossible de lire la photo sélectionnée.'),
              ),
            ),
            if (_analyseEnCours)
              Padding(
                padding: const EdgeInsets.all(12),
                child: BarreProgressionArticles(progression: _progression),
              ),
            if (_message != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(_message!, textAlign: TextAlign.center),
              ),
            if (widget.choixPhotosCommande)
              const Text(
                'Touchez un article pour sa photo principale, ou son image pour choisir ses photos.',
                textAlign: TextAlign.center,
              ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                onChanged: (valeur) => setState(() {
                  _recherche = valeur;
                  if (valeur.trim().isNotEmpty) _manuel = true;
                }),
                decoration: const InputDecoration(
                  hintText: 'Rechercher un article…',
                  prefixIcon: Icon(Icons.search),
                  border: OutlineInputBorder(),
                ),
              ),
            ),
            if (widget.peutCreer)
              TextButton.icon(
                onPressed: () =>
                    Navigator.pop(context, _ChoixRecherchePhoto.creer),
                icon: const Icon(Icons.add),
                label: const Text('CRÉER UN NOUVEL ARTICLE'),
              ),
            Expanded(
              child: ListView(
                children: [
                  if (!_manuel) ...[
                    for (final proposition in _propositions)
                      _tuile(proposition.produit),
                    TextButton(
                      onPressed: () => setState(() => _manuel = true),
                      child: const Text(
                        'AUCUNE CORRESPONDANCE — CHOISIR MANUELLEMENT',
                      ),
                    ),
                  ] else ...[
                    if (articles.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Aucun article trouvé.'),
                      ),
                    for (final produit in articles) _tuile(produit),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
