import 'package:flutter/material.dart';
import 'messages_erreur.dart';

import 'app.dart';
import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'galerie_articles.dart';
import 'montants.dart';
import 'prix_achat.dart';
import 'supabase_service.dart';

class ArticlesStockPage extends StatefulWidget {
  const ArticlesStockPage({
    super.key,
    required this.role,
    this.onCreateArticle,
    this.onImportProducts,
    this.onEditArticle,
  });

  final String role;
  final Future<void> Function()? onCreateArticle;
  final Future<void> Function()? onImportProducts;
  final Future<void> Function(Produit)? onEditArticle;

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
        content: Text('Impossible de charger les valeurs : ${texteErreur(error)}'),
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
  bool _importEnCours = false;
  bool _actualisationEnCours = false;

  Future<void> _actualiserPrix() async {
    if (_actualisationEnCours || widget.role != 'PROPRIETAIRE') return;
    setState(() => _actualisationEnCours = true);
    try {
      await actualiserPrixArticles(
        context,
        onMiseAJour: () {
          if (mounted) setState(() {});
        },
      );
    } finally {
      if (mounted) setState(() => _actualisationEnCours = false);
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
    if (mounted) setState(() {});
  }

  Future<void> _creer() async {
    final creer = widget.onCreateArticle;
    if (creer == null) return;
    await creer();
    if (mounted) setState(() {});
  }

  Future<void> _importer() async {
    final importer = widget.onImportProducts;
    if (importer == null || _importEnCours) return;
    setState(() => _importEnCours = true);
    try {
      await importer();
    } finally {
      if (mounted) setState(() => _importEnCours = false);
    }
  }

  Future<void> _modifier(Produit produit) async {
    final modifier = widget.onEditArticle;
    if (widget.role != 'PROPRIETAIRE' || modifier == null) return;
    await modifier(produit);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final proprietaire = widget.role == 'PROPRIETAIRE';
    final produits = Donnees.produits;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Articles & stock'),
        backgroundColor: proprietaire ? rougeC : vertC,
        foregroundColor: Colors.white,
        actions: [
          if (proprietaire)
            IconButton(
              tooltip: 'Actualiser les prix avec le taux USD',
              onPressed: _actualisationEnCours ? null : _actualiserPrix,
              icon: const Icon(Icons.currency_exchange),
            ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              'Articles enregistrés : ${produits.length}',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
          Expanded(
            child: produits.isEmpty
                ? const Padding(
                    padding: EdgeInsets.all(12),
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: CadreListeVide('Aucun article en stock.'),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: produits.length,
                    itemBuilder: (context, index) {
                      final produit = produits[index];
                      return Card(
                        child: ListTile(
                          leading: ArticleImage(
                            chemin: produit.imageUrl,
                            code: produit.code,
                          ),
                          title: Text(
                            produit.nom,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'Stock : ${produit.stock}  •  Code-barres : ${produit.code}'
                            '${produit.fournisseur != null ? '\nFournisseur : ${produit.fournisseur}' : ''}'
                            '${proprietaire ? '\nAchat : ${prixAchatAffiche(produit)}\nVente : ${produit.prixVente} FCFA' : ''}',
                          ),
                          onTap: proprietaire && widget.onEditArticle != null
                              ? () => _modifier(produit)
                              : null,
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (!proprietaire)
                                Text(
                                  '${produit.prixVente} FCFA',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              if (proprietaire || widget.role == 'GESTIONNAIRE')
                                IconButton(
                                  tooltip: 'Gérer les photos',
                                  icon: const Icon(
                                    Icons.photo_library_outlined,
                                  ),
                                  onPressed: () => _gererPhotos(produit),
                                ),
                              if (proprietaire && widget.onEditArticle != null)
                                IconButton(
                                  tooltip: 'Modifier l’article',
                                  icon: const Icon(Icons.edit_outlined),
                                  onPressed: () => _modifier(produit),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: proprietaire
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (widget.onImportProducts != null)
                  Tooltip(
                    showDuration: const Duration(seconds: 12),
                    constraints: const BoxConstraints(maxWidth: 320),
                    message:
                        'Fichier .xlsx, première feuille, avec une ligne d’en-tête puis un article par ligne.\n'
                        'Colonnes obligatoires (type — exemple) :\n'
                        '• Nom : texte — Soutien-gorge dentelle\n'
                        '• Quantité : nombre entier ≥ 0 — 12\n'
                        '• Prix unitaire (USD) : nombre ≥ 0, 6 décimales maximum — 8.50\n'
                        'Le taux USD/FCFA est demandé avant l’import ; achat = USD × taux, vente = achat × 3.\n'
                        'Pas de colonne code-barres : le système génère automatiquement un code-barres unique pour chaque article à l’importation.\n'
                        'La quantité doit être entière. L’en-tête « Nom » peut aussi s’appeler Article, Produit ou Description.\n'
                        'Une image PNG ou JPEG insérée sur la ligne d’un article sera importée comme photo (colonne facultative).',
                    child: FloatingActionButton.extended(
                      heroTag: 'importer-articles',
                      onPressed: _importEnCours ? null : _importer,
                      backgroundColor: bleuNuit,
                      foregroundColor: Colors.white,
                      icon: _importEnCours
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.upload_file),
                      label: Text(
                        _importEnCours ? 'IMPORTATION...' : 'IMPORTER EXCEL',
                      ),
                    ),
                  ),
                if (widget.onCreateArticle != null) ...[
                  const SizedBox(height: 12),
                  FloatingActionButton.extended(
                    heroTag: 'nouvel-article',
                    onPressed: _creer,
                    backgroundColor: rougeC,
                    foregroundColor: Colors.white,
                    icon: const Icon(Icons.add),
                    label: const Text('NOUVEL ARTICLE'),
                  ),
                ],
              ],
            )
          : null,
    );
  }
}
