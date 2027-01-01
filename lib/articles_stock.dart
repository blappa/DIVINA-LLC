import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:share_plus/share_plus.dart';
import 'messages_erreur.dart';

import 'app.dart';
import 'article_image.dart';
import 'details_article.dart';
import 'indicateurs_article.dart';
import 'cadre_liste_vide.dart';
import 'galerie_articles.dart';
import 'montants.dart';
import 'prix_achat.dart';
import 'heure_cameroun.dart';
import 'filtres_dates.dart';
import 'export_articles_stock.dart';
import 'liens_partage.dart';
import 'recherche_article.dart';
import 'supabase_service.dart';

enum _DestinationExportArticles { enregistrer, partager }

class ArticlesStockPage extends StatefulWidget {
  const ArticlesStockPage({
    super.key,
    required this.role,
    this.onCreateArticle,
    this.onImportProducts,
    this.onEditArticle,
    this.codeInitial,
    this.stockBasInitial = false,
  });

  final String role;
  final Future<void> Function()? onCreateArticle;
  final Future<void> Function()? onImportProducts;
  final Future<void> Function(Produit)? onEditArticle;

  /// Article à afficher à l'ouverture, depuis une notification.
  final String? codeInitial;
  final bool stockBasInitial;

  @override
  State<ArticlesStockPage> createState() => _ArticlesStockPageState();
}

Future<void> actualiserPrixArticles(
  BuildContext context, {
  VoidCallback? onMiseAJour,
}) async {
  String? tauxActuel;
  String? coefficientActuel;
  try {
    tauxActuel = await Supa.getTauxChangeUsd();
    coefficientActuel = await Supa.getCoefficientVente();
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Impossible de charger les valeurs : ${texteErreur(error)}',
        ),
      ),
    );
    return;
  }
  if (!context.mounted) return;
  final controller = TextEditingController(text: tauxActuel ?? '');
  final coefficient = TextEditingController(text: coefficientActuel ?? '3');
  final formulaire = GlobalKey<FormState>();
  final route = DialogRoute<({String taux, String coefficient})>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Actualiser les prix'),
      content: Form(
        key: formulaire,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Pour les fournisseurs étrangers, l’achat en FCFA est recalculé '
              'depuis le prix USD. Pour les autres, le prix FCFA est conservé. '
              'La vente est recalculée avec le coefficient. Les articles étrangers '
              'sans prix USD sont ignorés.',
            ),
            TextFormField(
              controller: coefficient,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Coefficient de vente',
              ),
              validator: (value) {
                final nombre = normaliserDecimal(value ?? '', positif: true);
                return nombre == null || double.parse(nombre) > 1000000
                    ? 'Entrez un coefficient positif (6 décimales maximum).'
                    : null;
              },
            ),
            TextFormField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Taux : 1 USD en FCFA',
              ),
              validator: (value) {
                final montant = normaliserDecimal(value ?? '', positif: true);
                return montant == null || double.parse(montant) > 1000000000
                    ? 'Entrez un taux positif (6 décimales maximum).'
                    : null;
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ANNULER'),
        ),
        FilledButton(
          onPressed: () {
            if (!formulaire.currentState!.validate()) return;
            Navigator.pop(context, (
              taux: normaliserDecimal(controller.text, positif: true)!,
              coefficient: normaliserDecimal(coefficient.text, positif: true)!,
            ));
          },
          child: const Text('CONFIRMER'),
        ),
      ],
    ),
  );
  final valeurs = await Navigator.of(context, rootNavigator: true).push(route);
  await route.completed;
  controller.dispose();
  coefficient.dispose();
  if (valeurs == null || !context.mounted) return;
  try {
    final resultat = await Supa.actualiserPrixArticles(
      valeurs.taux,
      valeurs.coefficient,
    );
    if (!context.mounted) return;
    try {
      final produits = await Supa.getArticles();
      if (!context.mounted) return;
      Donnees.produits = produits;
      onMiseAJour?.call();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${resultat['modifies']} article(s) actualisé(s), '
            '${resultat['sans_usd']} sans prix USD ignoré(s).',
          ),
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Prix actualisés, mais la liste n’a pas pu être rechargée : ${texteErreur(error)}',
          ),
        ),
      );
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’actualiser les prix : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }
}

class _ArticlesStockPageState extends State<ArticlesStockPage> {
  final _alertesArticles = ControleurAlertesArticles();
  bool _importEnCours = false;
  bool _exportEnCours = false;
  String? _codeCataloguePublicAffiche;
  final Set<String> _archivagesEnCours = {};
  Map<String, int> _nombresPhotos = {};
  List<ArticleStockInfo>? _infos;
  bool _chargementInfos = false;
  final _formulaireFiltres = GlobalKey<FormState>();
  final _prixMin = TextEditingController();
  final _prixMax = TextEditingController();
  final _recherche = TextEditingController();
  String? _codeRechercheExacte;
  String? _fournisseurId;
  bool _stockVide = false;
  late bool _stockBas = widget.stockBasInitial;
  bool _sansPhoto = false;
  bool _sansPrixVente = false;
  DateTimeRange? _dates;
  double? _minApplique;
  double? _maxApplique;

  @override
  void dispose() {
    _alertesArticles.dispose();
    _prixMin.dispose();
    _prixMax.dispose();
    _recherche.dispose();
    super.dispose();
  }

  Future<void> _chargerInfos() async {
    if (_chargementInfos) return;
    setState(() => _chargementInfos = true);
    try {
      final infos = await Supa.getArticlesStock(archives: false);
      if (mounted) setState(() => _infos = infos);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de charger les filtres : ${texteErreur(error)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _chargementInfos = false);
    }
  }

  Future<void> _ouvrirArchives() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ArticlesArchivesPage(role: widget.role),
      ),
    );
    if (!mounted) return;
    setState(() {});
    await _chargerNombresPhotos();
    if (_infos != null) await _chargerInfos();
  }

  List<Produit> _filtrer(List<Produit> produits) {
    final infos = _infos;
    if (infos == null) {
      return produits.where((produit) {
        if (_stockVide && produit.stock != 0) return false;
        if (_stockBas && produit.stock >= 5) return false;
        if (_sansPrixVente && (produit.prixVente ?? 0) > 0) return false;
        return true;
      }).toList();
    }

    final parCode = {for (final info in infos) info.produit.code: info};
    return produits.where((produit) {
      final info = parCode[produit.code];
      if (info == null) return false;
      if (_fournisseurId != null && info.fournisseurId != _fournisseurId)
        return false;
      if (_stockVide && produit.stock != 0) return false;
      if (_stockBas && produit.stock >= 5) return false;
      if (_sansPrixVente && (produit.prixVente ?? 0) > 0) return false;
      if (_sansPhoto && info.nombrePhotos != 0) return false;
      if (_dates != null) {
        final date = info.dateCreation;
        if (date == null) return false;
        final debut = debutDateCameroun(_dates!.start);
        final fin = debutDateCameroun(_dates!.end).add(const Duration(days: 1));
        if (date.isBefore(debut) || !date.isBefore(fin)) return false;
      }
      if (_minApplique != null || _maxApplique != null) {
        final prix = info.produit.localisationFournisseur == 'ETRANGER'
            ? info.produit.prixAchatUsd
            : info.produit.prixAchat.toDouble();
        if (prix == null ||
            (_minApplique != null && prix < _minApplique!) ||
            (_maxApplique != null && prix > _maxApplique!))
          return false;
      }
      return true;
    }).toList();
  }

  Future<void> _exporterArticles(List<Produit> produits) async {
    final selection = <ChampExportArticle>{
      ChampExportArticle.photo,
      ChampExportArticle.code,
      ChampExportArticle.nom,
      ChampExportArticle.quantite,
    };
    final champs = ChampExportArticle.values
        .where(
          (champ) =>
              champ != ChampExportArticle.prixAchat ||
              widget.role == 'PROPRIETAIRE' ||
              widget.role == 'ADMINISTRATEUR',
        )
        .toList();
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, actualiser) => AlertDialog(
          title: const Text('Exporter les articles en Excel'),
          content: SizedBox(
            width: 400,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${produits.length} article(s) affiché(s).'),
                  for (final champ in champs)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(champ.libelle),
                      value: selection.contains(champ),
                      onChanged: champ == ChampExportArticle.code
                          ? null
                          : (valeur) => actualiser(() {
                              if (valeur == true) {
                                selection.add(champ);
                              } else {
                                selection.remove(champ);
                              }
                            }),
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
              onPressed: selection.isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: const Text('EXPORTER'),
            ),
          ],
        ),
      ),
    );
    if (confirmer != true || !mounted) return;
    final destination = await showModalBottomSheet<_DestinationExportArticles>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: [
            ListTile(
              leading: const Icon(Icons.save_alt),
              title: const Text('Enregistrer'),
              onTap: () => Navigator.pop(
                context,
                _DestinationExportArticles.enregistrer,
              ),
            ),
            ListTile(
              leading: const Icon(Icons.share),
              title: const Text('Partager'),
              onTap: () =>
                  Navigator.pop(context, _DestinationExportArticles.partager),
            ),
          ],
        ),
      ),
    );
    if (destination == null || !mounted) return;
    setState(() => _exportEnCours = true);
    try {
      final groupesParCode = selection.contains(ChampExportArticle.groupe)
          ? {
              for (final article in await Supa.getArticlesGroupes())
                article['code'].toString():
                    (article['groupe_label']?.toString() ?? ''),
            }
          : const <String, String>{};
      final bytes = await creerExcelArticlesStock(
        produits,
        selection,
        groupesParCode: groupesParCode,
      );
      const nom = 'articles-stock.xlsx';
      const mime =
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
      if (destination == _DestinationExportArticles.enregistrer) {
        final uri = await FilePicker.saveFile(
          fileName: nom,
          bytes: bytes,
          mimeType: mime,
          dialogTitle: 'Enregistrer $nom',
        );
        if (!mounted) return;
        if (kIsWeb || uri != null) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                kIsWeb ? 'Téléchargement lancé' : 'Fichier enregistré',
              ),
            ),
          );
        }
      } else {
        await SharePlus.instance.share(
          ShareParams(
            title: 'Articles & stock',
            files: [XFile.fromData(bytes, mimeType: mime, name: nom)],
            fileNameOverrides: const [nom],
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’exporter les articles : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _exportEnCours = false);
    }
  }

  Future<void> _copierLienCataloguePublic() async {
    if (widget.role != 'PROPRIETAIRE') return;
    try {
      final partage = await Supa.creerLienCataloguePublic();
      final lien = lienCatalogueEditeurPublic(partage.partageId);
      if (mounted) {
        setState(() => _codeCataloguePublicAffiche = partage.code);
      }
      await Clipboard.setData(
        ClipboardData(
          text:
              'Catalogue DIVINA LLC\n'
              'Lien : $lien\n'
              'Code d’accès : ${partage.code}\n'
              'Le code expire après 48 h d’inactivité, heure du Cameroun.',
        ),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Le lien public et son code ont été copiés.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de créer le lien du catalogue : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Widget _filtresRapides() => Wrap(
    spacing: 8,
    children: [
      ChoiceChip(
        label: const Text('Tous'),
        selected: !_stockVide && !_stockBas && !_sansPhoto,
        onSelected: (_) => setState(() {
          _stockVide = false;
          _stockBas = false;
          _sansPhoto = false;
        }),
        visualDensity: VisualDensity.compact,
      ),
      ChoiceChip(
        label: const Text('En rupture'),
        selected: _stockVide && !_sansPhoto,
        onSelected: (_) => setState(() {
          _stockVide = !_stockVide || _sansPhoto;
          _stockBas = false;
          _sansPhoto = false;
        }),
        visualDensity: VisualDensity.compact,
      ),
      ChoiceChip(
        label: const Text('Rupture ou stock faible'),
        selected: _stockBas,
        onSelected: (value) => setState(() {
          _stockBas = value;
          _stockVide = false;
          _sansPhoto = false;
        }),
        visualDensity: VisualDensity.compact,
      ),
      ChoiceChip(
        label: const Text('Sans image'),
        selected: _sansPhoto && !_stockVide,
        onSelected: (_) {
          setState(() {
            _sansPhoto = !_sansPhoto || _stockVide;
            _stockVide = false;
            _stockBas = false;
          });
          if (_sansPhoto && _infos == null) unawaited(_chargerInfos());
        },
        visualDensity: VisualDensity.compact,
      ),
      ChoiceChip(
        key: const ValueKey('filter-sans-prix-vente'),
        label: Text(
          'Sans prix de vente (${Donnees.produits.where((p) => (p.prixVente ?? 0) <= 0).length})',
        ),
        selected: _sansPrixVente,
        onSelected: (value) => setState(() => _sansPrixVente = value),
        visualDensity: VisualDensity.compact,
      ),
    ],
  );

  Widget _filtres() {
    final mobile = MediaQuery.sizeOf(context).width <= 650;
    final infos = _infos;
    final fournisseurs = <String, ArticleStockInfo>{};
    for (final info in infos ?? <ArticleStockInfo>[]) {
      if (info.fournisseurId != null) fournisseurs[info.fournisseurId!] = info;
    }
    final selection = fournisseurs[_fournisseurId];
    final localisation = selection?.produit.localisationFournisseur;
    final devise = localisation == 'ETRANGER' ? 'USD' : 'FCFA';
    final prixAutorise =
        const {'PROPRIETAIRE', 'ADMINISTRATEUR'}.contains(widget.role) &&
        (localisation == 'CAMEROUN' || localisation == 'ETRANGER');
    return ExpansionTile(
      leading: const Icon(Icons.filter_list),
      title: const Text('Filtres'),
      onExpansionChanged: (ouvert) {
        if (ouvert && _infos == null) _chargerInfos();
      },
      children: [
        if (mobile)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: _filtresRapides(),
          ),
        if (_chargementInfos)
          const Padding(
            padding: EdgeInsets.all(12),
            child: CircularProgressIndicator(),
          )
        else if (infos == null)
          TextButton(onPressed: _chargerInfos, child: const Text('RÉESSAYER'))
        else
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Form(
              key: _formulaireFiltres,
              child: Column(
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: fournisseurs.containsKey(_fournisseurId)
                        ? _fournisseurId
                        : null,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Fournisseur'),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Tous les fournisseurs'),
                      ),
                      for (final entry in fournisseurs.entries)
                        DropdownMenuItem(
                          value: entry.key,
                          child: Text(
                            entry.value.produit.fournisseur ??
                                'Fournisseur inconnu',
                          ),
                        ),
                    ],
                    onChanged: (value) => setState(() {
                      _fournisseurId = value == null || value.isEmpty
                          ? null
                          : value;
                      _prixMin.clear();
                      _prixMax.clear();
                      _minApplique = null;
                      _maxApplique = null;
                    }),
                  ),
                  if (!mobile) ...[
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Stock vide'),
                      value: _stockVide,
                      onChanged: (value) => setState(() {
                        _stockVide = value;
                        if (value) _stockBas = false;
                      }),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Rupture ou stock faible'),
                      subtitle: const Text('Stock inférieur à 5'),
                      value: _stockBas,
                      onChanged: (value) => setState(() {
                        _stockBas = value;
                        if (value) _stockVide = false;
                      }),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Sans photo dans la galerie'),
                      value: _sansPhoto,
                      onChanged: (value) => setState(() => _sansPhoto = value),
                    ),
                  ],
                  if (const {
                    'PROPRIETAIRE',
                    'ADMINISTRATEUR',
                  }.contains(widget.role)) ...[
                    if (!prixAutorise)
                      const Text(
                        'Sélectionnez un fournisseur avec une devise connue pour filtrer les prix.',
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            controller: _prixMin,
                            enabled: prixAutorise,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Achat min ($devise)',
                            ),
                            validator: (value) =>
                                value == null || value.trim().isEmpty
                                ? null
                                : validerPrixFournisseur(value, localisation),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: TextFormField(
                            controller: _prixMax,
                            enabled: prixAutorise,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: InputDecoration(
                              labelText: 'Achat max ($devise)',
                            ),
                            validator: (value) {
                              if (value == null || value.trim().isEmpty)
                                return null;
                              final erreur = validerPrixFournisseur(
                                value,
                                localisation,
                              );
                              if (erreur != null) return erreur;
                              final min = normaliserDecimal(
                                _prixMin.text,
                                positif: false,
                              );
                              final max = normaliserDecimal(
                                value,
                                positif: false,
                              )!;
                              if (min != null &&
                                  double.parse(min) > double.parse(max)) {
                                return 'Maximum inférieur au minimum';
                              }
                              return null;
                            },
                          ),
                        ),
                      ],
                    ),
                    TextButton(
                      onPressed: prixAutorise
                          ? () {
                              if (!_formulaireFiltres.currentState!.validate())
                                return;
                              setState(() {
                                final min = normaliserDecimal(
                                  _prixMin.text,
                                  positif: false,
                                );
                                final max = normaliserDecimal(
                                  _prixMax.text,
                                  positif: false,
                                );
                                _minApplique = min == null
                                    ? null
                                    : double.parse(min);
                                _maxApplique = max == null
                                    ? null
                                    : double.parse(max);
                              });
                            }
                          : null,
                      child: const Text('APPLIQUER LES PRIX'),
                    ),
                  ],
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Dates de création'),
                    subtitle: Text(
                      _dates == null
                          ? 'Toutes les dates'
                          : '${_dates!.start.day}/${_dates!.start.month}/${_dates!.start.year} – '
                                '${_dates!.end.day}/${_dates!.end.month}/${_dates!.end.year}',
                    ),
                    trailing: _dates == null
                        ? const Icon(Icons.date_range)
                        : IconButton(
                            tooltip: 'Effacer les dates',
                            icon: const Icon(Icons.clear),
                            onPressed: () => setState(() => _dates = null),
                          ),
                    onTap: () async {
                      final maintenant = heureCameroun(DateTime.now());
                      final dates = await showDateRangePicker(
                        context: context,
                        firstDate: premiereDateFiltres,
                        lastDate: DateTime(maintenant.year + 1),
                        initialDateRange: bornerPeriodeFiltre(_dates),
                      );
                      if (dates != null && mounted)
                        setState(() => _dates = dates);
                    },
                  ),
                  TextButton(
                    onPressed: () => setState(() {
                      _fournisseurId = null;
                      _stockVide = false;
                      _stockBas = false;
                      _sansPhoto = false;
                      _dates = null;
                      _prixMin.clear();
                      _prixMax.clear();
                      _minApplique = null;
                      _maxApplique = null;
                    }),
                    child: const Text('RÉINITIALISER LES FILTRES'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _carteProduit(Produit produit, bool proprietaire) {
    final achatVisible = proprietaire || widget.role == 'ADMINISTRATEUR';
    final mobile = MediaQuery.sizeOf(context).width < 600;
    return Card(
      key: ValueKey('article-row-${produit.code}'),
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onEditArticle == null ? null : () => _modifier(produit),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: mobile ? 100 : 116,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: ColoredBox(
                      color: const Color(0xFFF7F5F6),
                      child: Center(
                        child: ArticleImage(
                          chemin: produit.imageUrl,
                          code: produit.code,
                          taille: mobile ? 92 : 108,
                          nombrePhotos: _nombresPhotos[produit.code],
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 8,
                    top: 8,
                    child: BadgeStockArticle(stock: produit.stock),
                  ),
                  Positioned(
                    right: 0,
                    top: 0,
                    child: AlertesArticle(
                      stock: produit.stock,
                      controleur: _alertesArticles,
                      code: produit.code,
                      role: widget.role,
                      onCodeModifie: (nouveauCode) {
                        _appliquerNouveauCode(produit, nouveauCode);
                        if (_infos != null) unawaited(_chargerInfos());
                      },
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      produit.nom,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        const Icon(
                          Icons.barcode_reader,
                          size: 16,
                          color: Color(0xFF64748B),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Code-barres : ${produit.code}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ),
                        IconButton(
                          tooltip: 'Copier le code-barres',
                          visualDensity: VisualDensity.compact,
                          constraints: const BoxConstraints.tightFor(
                            width: 30,
                            height: 30,
                          ),
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.copy, size: 16),
                          onPressed: () async {
                            await Clipboard.setData(
                              ClipboardData(text: produit.code),
                            );
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Code-barres copié.'),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                    if (produit.fournisseur != null)
                      Row(
                        children: [
                          const Icon(
                            Icons.inventory_2_outlined,
                            size: 16,
                            color: Color(0xFF64748B),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              'Fournisseur : ${produit.fournisseur}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                    const Spacer(),
                    Row(
                      children: [
                        if (achatVisible)
                          Expanded(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF4D6),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'Achat : ${prixAchatAffiche(produit)}',
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(
                                      color: const Color(0xFF854D0E),
                                      fontWeight: FontWeight.w700,
                                    ),
                              ),
                            ),
                          ),
                        if (achatVisible) const SizedBox(width: 8),
                        BadgePrixVenteArticle(prix: produit.prixVente),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            if (proprietaire || widget.role == 'ADMINISTRATEUR')
              const Divider(height: 1),
            if (proprietaire || widget.role == 'ADMINISTRATEUR')
              SizedBox(
                height: 38,
                child: Row(
                  children: [
                    if (widget.onEditArticle != null)
                      Expanded(
                        child: IconButton(
                          tooltip: 'Modifier l’article',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.edit_outlined),
                          onPressed: () => _modifier(produit),
                        ),
                      ),
                    if (widget.role == 'ADMINISTRATEUR')
                      Expanded(
                        child: IconButton(
                          tooltip: 'Générer un nouveau code-barres',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.qr_code),
                          onPressed: () => _modifierCodeBarres(produit),
                        ),
                      ),
                    if (widget.role == 'ADMINISTRATEUR')
                      Expanded(
                        child: IconButton(
                          tooltip: 'Supprimer l’article',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.delete_outline),
                          onPressed: _archivagesEnCours.contains(produit.code)
                              ? null
                              : () => _archiver(produit),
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
  void initState() {
    super.initState();
    _alertesArticles.demarrer();
    if (widget.codeInitial case final code?) {
      _codeRechercheExacte = code;
      _recherche.text = code;
    }
    if (Donnees.produits.isNotEmpty) _chargerNombresPhotos();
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

  Future<void> _gererPhotos(Produit produit) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => GalerieArticlePage(
          code: produit.code,
          photoInitiale: produit.imageUrl,
          gestion: true,
        ),
      ),
    );
    if (mounted) {
      setState(() {});
      await _chargerNombresPhotos();
      if (_infos != null) await _chargerInfos();
    }
  }

  Future<void> _creer() async {
    final creer = widget.onCreateArticle;
    if (creer == null) return;
    await creer();
    if (mounted) {
      setState(() {});
      await _chargerNombresPhotos();
      if (_infos != null) await _chargerInfos();
    }
  }

  Future<void> _importer() async {
    final importer = widget.onImportProducts;
    if (importer == null || _importEnCours) return;
    setState(() => _importEnCours = true);
    try {
      await importer();
      if (mounted) await _chargerNombresPhotos();
      if (mounted && _infos != null) await _chargerInfos();
    } finally {
      if (mounted) setState(() => _importEnCours = false);
    }
  }

  Future<void> _modifier(Produit produit) async {
    final modifier = widget.onEditArticle;
    if (widget.role != 'ADMINISTRATEUR' && widget.role != 'PROPRIETAIRE') {
      return;
    }
    if (modifier == null) return;
    await modifier(produit);
    if (mounted) {
      setState(() {});
      if (_infos != null) await _chargerInfos();
    }
  }

  Future<void> _scannerArticle() async {
    final article = await scannerArticleCatalogue(context, Donnees.produits);
    _appliquerArticleRecherche(article);
  }

  Future<void> _rechercherParPhoto() async {
    final article = await rechercherArticleParPhoto(
      context,
      Donnees.produits,
      role: widget.role,
    );
    if (article != null &&
        _infos != null &&
        !_infos!.any((info) => info.produit.code == article.code)) {
      await _chargerInfos();
    }
    _appliquerArticleRecherche(article);
  }

  void _appliquerArticleRecherche(Produit? article) {
    if (!mounted || article == null) return;
    setState(() {
      _codeRechercheExacte = article.code;
      _recherche.text = article.code;
    });
  }

  Future<void> _modifierCodeBarres(Produit produit) async {
    if (widget.role != 'ADMINISTRATEUR') return;
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Générer un nouveau code-barres ?'),
        content: Text(
          'Le code actuel de ${produit.nom} sera remplacé et les vendeurs et gestionnaires seront notifiés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('GÉNÉRER'),
          ),
        ],
      ),
    );
    if (confirmer != true || !mounted) return;
    try {
      final ancienCode = produit.code;
      final nouveauCode = await Supa.regenererCodeBarresArticle(ancienCode);
      if (!mounted) return;
      _appliquerNouveauCode(produit, nouveauCode);
      if (_infos != null) await _chargerInfos();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Nouveau code-barres : $nouveauCode. Les employés ont été notifiés.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier le code-barres : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  void _appliquerNouveauCode(Produit produit, String nouveauCode) {
    final ancienCode = produit.code;
    setState(() {
      for (final article in Donnees.produits) {
        if (article.code == ancienCode) article.code = nouveauCode;
      }
      for (final info in _infos ?? <ArticleStockInfo>[]) {
        if (info.produit.code == ancienCode) info.produit.code = nouveauCode;
      }
      produit.code = nouveauCode;
      if (_codeRechercheExacte == ancienCode) {
        _codeRechercheExacte = nouveauCode;
        _recherche.text = nouveauCode;
      }
      final nombrePhotos = _nombresPhotos.remove(ancienCode);
      if (nombrePhotos != null) _nombresPhotos[nouveauCode] = nombrePhotos;
    });
  }

  Future<void> _archiver(Produit produit) async {
    if (widget.role != 'ADMINISTRATEUR' ||
        _archivagesEnCours.contains(produit.code))
      return;
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer cet article ?'),
        content: Text(
          '« ${produit.nom} » sera archivé et son historique conservé. '
          'La suppression est impossible s’il reste du stock ou si une commande est en cours. '
          'Un retour ultérieur réactivera l’article.',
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
    if (confirme != true ||
        !mounted ||
        _archivagesEnCours.contains(produit.code)) {
      return;
    }
    setState(() => _archivagesEnCours.add(produit.code));
    try {
      await Supa.archiverArticle(produit.code);
      Donnees.produits.removeWhere((element) => element.code == produit.code);
      if (!mounted) return;
      setState(() {});
      if (_infos != null) await _chargerInfos();
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Article archivé.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer l’article : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _archivagesEnCours.remove(produit.code));
    }
  }

  @override
  Widget build(BuildContext context) {
    final proprietaire = widget.role == 'PROPRIETAIRE';
    final peutImporterExporter =
        proprietaire || widget.role == 'ADMINISTRATEUR';
    final mobile = MediaQuery.sizeOf(context).width < 600;
    final echelleTexte = MediaQuery.textScalerOf(context).scale(1);
    final filtres = _filtrer(Donnees.produits);
    final produits = _codeRechercheExacte == null
        ? filtrerArticles(filtres, _recherche.text)
        : filtres
              .where((produit) => produit.code == _codeRechercheExacte)
              .toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Articles & stock'),
        actions: [
          if (widget.role == 'ADMINISTRATEUR' && widget.onCreateArticle != null)
            if (MediaQuery.sizeOf(context).width > 650)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: OutlinedButton.icon(
                  onPressed: _creer,
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('NOUVEL ARTICLE'),
                  style: OutlinedButton.styleFrom(foregroundColor: bleuNuit),
                ),
              )
            else
              IconButton(
                tooltip: 'NOUVEL ARTICLE',
                onPressed: _creer,
                icon: const Icon(Icons.add),
              ),
          if (peutImporterExporter && widget.onImportProducts != null)
            if (MediaQuery.sizeOf(context).width > 650)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: OutlinedButton.icon(
                  onPressed: _importEnCours ? null : _importer,
                  icon: _importEnCours
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.upload_file, size: 18),
                  label: Text(
                    _importEnCours ? 'IMPORTATION...' : 'IMPORTER EXCEL',
                  ),
                  style: OutlinedButton.styleFrom(foregroundColor: bleuNuit),
                ),
              )
            else
              IconButton(
                tooltip: 'IMPORTER EXCEL',
                onPressed: _importEnCours ? null : _importer,
                icon: const Icon(Icons.upload_file),
              ),
          if (widget.role == 'ADMINISTRATEUR')
            IconButton(
              tooltip: 'Archivage',
              onPressed: _ouvrirArchives,
              icon: const Icon(Icons.inventory_2_outlined),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: TextField(
              controller: _recherche,
              onChanged: (_) => setState(() => _codeRechercheExacte = null),
              decoration: InputDecoration(
                labelText: 'Rechercher un article ou un code-barres',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_recherche.text.isNotEmpty)
                      IconButton(
                        tooltip: 'Effacer la recherche',
                        onPressed: () => setState(() {
                          _recherche.clear();
                          _codeRechercheExacte = null;
                        }),
                        icon: const Icon(Icons.clear),
                      ),
                    if (scannerCodeBarresDisponible)
                      IconButton(
                        tooltip: 'Scanner un article',
                        onPressed: _scannerArticle,
                        icon: const Icon(Icons.qr_code_scanner),
                      ),
                    IconButton(
                      tooltip: 'Rechercher par photo',
                      onPressed: _rechercherParPhoto,
                      icon: const Icon(Icons.add_a_photo_outlined),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (MediaQuery.sizeOf(context).width > 650)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Align(
                alignment: Alignment.centerLeft,
                child: _filtresRapides(),
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 300),
            child: SingleChildScrollView(child: _filtres()),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Articles enregistrés : ${produits.length}',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (peutImporterExporter)
                  IconButton(
                    tooltip: 'Exporter les articles en Excel',
                    onPressed: _exportEnCours || produits.isEmpty
                        ? null
                        : () => _exporterArticles(List.of(produits)),
                    icon: _exportEnCours
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.file_download_outlined),
                  ),
                if (widget.role == 'PROPRIETAIRE') ...[
                  IconButton(
                    tooltip: 'Copier le lien public du catalogue',
                    onPressed: _copierLienCataloguePublic,
                    icon: const Icon(Icons.link_outlined),
                  ),
                  if (_codeCataloguePublicAffiche != null)
                    Container(
                      margin: const EdgeInsets.only(left: 2, right: 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF6EE),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFC8E7D0)),
                      ),
                      child: Text(
                        'Code $_codeCataloguePublicAffiche',
                        style: const TextStyle(
                          color: Color(0xFF247442),
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                ],
              ],
            ),
          ),
          Expanded(
            child: produits.isEmpty
                ? Padding(
                    padding: const EdgeInsets.all(12),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: CadreListeVide(
                        _recherche.text.trim().isEmpty
                            ? 'Aucun article en stock.'
                            : 'Aucun article ne correspond à la recherche ou aux filtres.',
                      ),
                    ),
                  )
                : GridView.builder(
                    padding: const EdgeInsets.all(12),
                    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 430,
                      mainAxisExtent: mobile
                          ? 300 + (echelleTexte - 1).clamp(0, 1) * 100
                          : 320 + (echelleTexte - 1).clamp(0, 1) * 100,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                    ),
                    itemCount: produits.length,
                    itemBuilder: (context, index) {
                      final produit = produits[index];
                      return _carteProduit(produit, proprietaire);
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

class ArticlesArchivesPage extends StatefulWidget {
  const ArticlesArchivesPage({super.key, required this.role});

  final String role;

  @override
  State<ArticlesArchivesPage> createState() => _ArticlesArchivesPageState();
}

class _ArticlesArchivesPageState extends State<ArticlesArchivesPage> {
  List<ArticleStockInfo>? _articles;
  String? _erreur;
  String _recherche = '';
  final _rechercheController = TextEditingController();
  final Set<String> _enCours = {};

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final articles = await Supa.getArticlesStock(archives: true);
      if (mounted)
        setState(() {
          _articles = articles;
          _erreur = null;
        });
    } catch (error) {
      if (mounted) setState(() => _erreur = texteErreur(error));
    }
  }

  @override
  void dispose() {
    _rechercheController.dispose();
    super.dispose();
  }

  Future<void> _scannerRecherche() async {
    final code = await ouvrirScannerCodeBarres(context);
    if (code == null || !mounted) return;
    setState(() {
      _recherche = code.trim();
      _rechercheController.text = _recherche;
    });
  }

  Future<void> _agir(ArticleStockInfo info, {required bool supprimer}) async {
    final produit = info.produit;
    if (_enCours.contains(produit.code)) return;
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          supprimer ? 'Supprimer définitivement ?' : 'Réactiver cet article ?',
        ),
        content: Text(
          supprimer
              ? '« ${produit.nom} » disparaîtra de l’archivage. Sa fiche technique restera liée aux documents. '
                    'Une réception ou un retour avec du stock le réactivera automatiquement.'
              : '« ${produit.nom} » reviendra dans le catalogue actif avec ses informations.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(supprimer ? 'SUPPRIMER DÉFINITIVEMENT' : 'RÉACTIVER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted || _enCours.contains(produit.code)) return;
    setState(() => _enCours.add(produit.code));
    try {
      if (supprimer) {
        await Supa.supprimerArticleDefinitivement(produit.code);
      } else {
        await Supa.restaurerArticle(produit.code);
      }
      if (!mounted) return;
      setState(
        () => _articles?.removeWhere(
          (article) => article.produit.code == produit.code,
        ),
      );
      if (!supprimer) {
        try {
          Donnees.produits = await Supa.getArticles();
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Article réactivé, mais la liste n’a pas pu être rechargée : ${texteErreur(error)}',
                ),
              ),
            );
          }
          return;
        }
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            supprimer
                ? 'Article supprimé de l’archivage.'
                : 'Article réactivé.',
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de traiter l’article : ${texteErreur(error)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _enCours.remove(produit.code));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Archivage'),
      actions: [
        IconButton(
          tooltip: 'Actualiser',
          onPressed: _charger,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: _erreur != null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Impossible de charger les archives : $_erreur'),
                TextButton(onPressed: _charger, child: const Text('RÉESSAYER')),
              ],
            ),
          )
        : _articles == null
        ? const Center(child: CircularProgressIndicator())
        : Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  controller: _rechercheController,
                  onChanged: (valeur) => setState(() => _recherche = valeur),
                  decoration: InputDecoration(
                    labelText: 'Rechercher un article ou un code-barres',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: scannerCodeBarresDisponible
                        ? IconButton(
                            tooltip: 'Scanner un code-barres',
                            onPressed: _scannerRecherche,
                            icon: const Icon(Icons.qr_code_scanner),
                          )
                        : null,
                  ),
                ),
              ),
              Expanded(
                child: Builder(
                  builder: (context) {
                    final articles = _articles!
                        .where(
                          (info) => correspondRechercheArticle(
                            '${info.produit.nom} ${info.produit.code}',
                            _recherche,
                          ),
                        )
                        .toList();
                    if (articles.isEmpty) {
                      return Center(
                        child: CadreListeVide(
                          _articles!.isEmpty
                              ? 'Aucun article archivé.'
                              : 'Aucun article trouvé.',
                        ),
                      );
                    }
                    return ListView.builder(
                      padding: const EdgeInsets.all(12),
                      itemCount: articles.length,
                      itemBuilder: (context, index) {
                        final info = articles[index];
                        final produit = info.produit;
                        return CarteArticle(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ArticleImage(
                                    chemin: produit.imageUrl,
                                    taille: 64,
                                    nombrePhotos: info.nombrePhotos,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          produit.nom,
                                          style: Theme.of(context)
                                              .textTheme
                                              .titleMedium
                                              ?.copyWith(
                                                fontWeight: FontWeight.w700,
                                              ),
                                        ),
                                        const SizedBox(height: 6),
                                        Text(produit.code),
                                        const SizedBox(height: 4),
                                        DetailsArticle(
                                          produit: produit,
                                          role: widget.role,
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  IconButton(
                                    tooltip: 'Réactiver l’article',
                                    onPressed: _enCours.contains(produit.code)
                                        ? null
                                        : () => _agir(info, supprimer: false),
                                    icon: const Icon(Icons.restore),
                                  ),
                                  IconButton(
                                    tooltip: 'Supprimer définitivement',
                                    onPressed: _enCours.contains(produit.code)
                                        ? null
                                        : () => _agir(info, supprimer: true),
                                    icon: const Icon(
                                      Icons.delete_forever_outlined,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ],
          ),
  );
}
