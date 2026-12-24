import 'package:flutter/material.dart';

import 'app.dart';
import 'messages_erreur.dart';
import 'recherche_article.dart';
import 'supabase_service.dart';

class ImportOptionsArticlesDialog extends StatefulWidget {
  const ImportOptionsArticlesDialog({super.key, required this.nombreLignes});

  final int nombreLignes;

  @override
  State<ImportOptionsArticlesDialog> createState() =>
      _ImportOptionsArticlesDialogState();
}

class _ImportOptionsArticlesDialogState
    extends State<ImportOptionsArticlesDialog> {
  bool _verifierPhotos = false;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Importer les articles'),
    content: SizedBox(
      width: 440,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${widget.nombreLignes} ligne(s) seront traitées. Les codes inconnus, '
              'articles similaires, archivés ou incomplets seront mis en attente. '
              'Les champs absents ou vides sont conservés et les quantités '
              'renseignées remplacent le stock actuel.',
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Vérifier les photos de l’import et ajouter si absentes de la galerie',
              ),
              subtitle: const Text(
                'Les photos sans identifiant fiable seront signalées.',
              ),
              value: _verifierPhotos,
              onChanged: (value) =>
                  setState(() => _verifierPhotos = value ?? false),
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
        onPressed: () => Navigator.pop(context, _verifierPhotos),
        child: const Text('IMPORTER'),
      ),
    ],
  );
}

class ImportsArticlesPage extends StatefulWidget {
  const ImportsArticlesPage({super.key, this.importId});

  final String? importId;

  @override
  State<ImportsArticlesPage> createState() => _ImportsArticlesPageState();
}

class _ImportsArticlesPageState extends State<ImportsArticlesPage> {
  List<Map<String, dynamic>>? _lignes;
  String? _erreur;
  bool _chargement = true;
  final _enCours = <String>{};

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final lignes = await Supa.getImportsArticles(importId: widget.importId);
      if (!mounted) return;
      setState(() {
        _lignes = lignes;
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

  Future<void> _traiter(
    Map<String, dynamic> ligne,
    String action, {
    String? code,
    Map<String, Object?> modifications = const {},
  }) async {
    final id = ligne['id'] as String;
    if (_enCours.contains(id)) return;
    setState(() => _enCours.add(id));
    var envoye = false;
    var enregistre = false;
    try {
      final donnees = Map<String, dynamic>.from(ligne['donnees'] as Map);
      final prix = modifications['prix_montant'] ?? donnees['prix_montant'];
      final taux = prix == null || action == 'IGNORER'
          ? null
          : await Supa.getTauxChangeUsd();
      if (prix != null && action != 'IGNORER' && taux == null) {
        throw StateError('Taux de change indisponible.');
      }
      envoye = true;
      final photoASupprimer = await Supa.traiterLigneImportArticle(
        id: id,
        action: action,
        code: code,
        modifications: modifications,
        taux: taux,
      );
      enregistre = true;
      String? erreurNettoyage;
      if (photoASupprimer != null) {
        if (photoASupprimer != donnees['photo_chemin']) {
          erreurNettoyage = 'Chemin de photo inattendu : $photoASupprimer';
        } else {
          try {
            await Supa.supprimerImage(photoASupprimer);
          } catch (error) {
            erreurNettoyage = '$photoASupprimer : ${texteErreur(error)}';
          }
        }
      }
      if (!mounted) return;
      await _charger();
      if (!mounted) return;
      if (erreurNettoyage != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Ligne traitée, mais nettoyage de photo impossible : $erreurNettoyage',
            ),
          ),
        );
      }
      if (action != 'IGNORER') {
        try {
          Donnees.produits = await Supa.getArticles();
        } catch (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Ligne traitée, mais actualisation du catalogue impossible : ${texteErreur(error)}',
              ),
            ),
          );
        }
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Traitement impossible : ${texteErreur(error)}'
            '${envoye && !enregistre ? '. Résultat incertain : vérifiez le rapport avant de réessayer.' : ''}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _enCours.remove(id));
    }
  }

  Future<void> _confirmer(Map<String, dynamic> ligne, String action) async {
    final texte = action == 'CREER'
        ? 'Créer un nouvel article avec les données de cette ligne ?'
        : 'Ignorer définitivement cette ligne sans modifier le catalogue ?';
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmer'),
        content: Text(texte),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('CONFIRMER'),
          ),
        ],
      ),
    );
    if (confirme == true && mounted) await _traiter(ligne, action);
  }

  Future<void> _modifier(Map<String, dynamic> ligne) async {
    final donnees = Map<String, dynamic>.from(ligne['donnees'] as Map);
    final code = TextEditingController(text: donnees['code']?.toString() ?? '');
    final nom = TextEditingController(text: donnees['nom']?.toString() ?? '');
    final quantite = TextEditingController(
      text: donnees['quantite']?.toString() ?? '',
    );
    final fournisseur = TextEditingController(
      text: donnees['fournisseur']?.toString() ?? '',
    );
    final achat = TextEditingController(
      text: donnees['prix_montant']?.toString() ?? '',
    );
    final vente = TextEditingController(
      text: donnees['prix_vente']?.toString() ?? '',
    );
    final recherche = TextEditingController();
    try {
      final navigateur = Navigator.of(context);
      final route =
          DialogRoute<
            ({String action, String code, Map<String, Object?> modifications})
          >(
            context: context,
            builder: (context) => StatefulBuilder(
              builder: (context, actualiser) {
                final articles = recherche.text.trim().isEmpty
                    ? <Produit>[]
                    : filtrerArticles(
                        Donnees.produits,
                        recherche.text,
                      ).take(8).toList();
                return AlertDialog(
                  title: const Text('Rectifier la ligne'),
                  content: SizedBox(
                    width: 520,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextField(
                            controller: recherche,
                            decoration: const InputDecoration(
                              labelText: 'Rechercher un article existant',
                              prefixIcon: Icon(Icons.search),
                            ),
                            onChanged: (_) => actualiser(() {}),
                          ),
                          for (final article in articles)
                            ListTile(
                              dense: true,
                              title: Text(article.nom),
                              subtitle: Text(article.code),
                              onTap: () => actualiser(() {
                                code.text = article.code;
                                recherche.clear();
                              }),
                            ),
                          TextField(
                            controller: code,
                            decoration: const InputDecoration(
                              labelText: 'Code-barres',
                            ),
                          ),
                          TextField(
                            controller: nom,
                            decoration: const InputDecoration(labelText: 'Nom'),
                          ),
                          TextField(
                            controller: quantite,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Quantité',
                            ),
                          ),
                          TextField(
                            controller: fournisseur,
                            decoration: const InputDecoration(
                              labelText: 'Fournisseur',
                            ),
                          ),
                          TextField(
                            controller: achat,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: 'Prix d’achat',
                            ),
                          ),
                          TextField(
                            controller: vente,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                              labelText: 'Prix de vente',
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
                    FilledButton.tonal(
                      onPressed: () {
                        Navigator.pop(context, (
                          action: 'CREER',
                          code: code.text.trim(),
                          modifications: <String, Object?>{
                            if (nom.text.trim().isNotEmpty)
                              'nom': nom.text.trim(),
                            if (quantite.text.trim().isNotEmpty)
                              'quantite': quantite.text.trim(),
                            if (fournisseur.text.trim().isNotEmpty)
                              'fournisseur': fournisseur.text.trim(),
                            if (achat.text.trim().isNotEmpty)
                              'prix_montant': achat.text.trim(),
                            if (vente.text.trim().isNotEmpty)
                              'prix_vente': vente.text.trim(),
                          },
                        ));
                      },
                      child: const Text('CRÉER'),
                    ),
                    FilledButton(
                      onPressed: () {
                        Navigator.pop(context, (
                          action: 'METTRE_A_JOUR',
                          code: code.text.trim(),
                          modifications: <String, Object?>{
                            if (nom.text.trim().isNotEmpty)
                              'nom': nom.text.trim(),
                            if (quantite.text.trim().isNotEmpty)
                              'quantite': quantite.text.trim(),
                            if (fournisseur.text.trim().isNotEmpty)
                              'fournisseur': fournisseur.text.trim(),
                            if (achat.text.trim().isNotEmpty)
                              'prix_montant': achat.text.trim(),
                            if (vente.text.trim().isNotEmpty)
                              'prix_vente': vente.text.trim(),
                          },
                        ));
                      },
                      child: const Text('VALIDER LA MISE À JOUR'),
                    ),
                  ],
                );
              },
            ),
          );
      final resultat = await navigateur.push(route);
      await route.completed;
      if (resultat == null || !mounted) return;
      await _traiter(
        ligne,
        resultat.action,
        code: resultat.code,
        modifications: resultat.modifications,
      );
    } finally {
      for (final controleur in [
        code,
        nom,
        quantite,
        fournisseur,
        achat,
        vente,
        recherche,
      ]) {
        controleur.dispose();
      }
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.importId == null ? 'Imports en attente' : 'Rapport d’import',
      ),
      backgroundColor: rougeC,
      foregroundColor: Colors.white,
      actions: [
        IconButton(
          onPressed: _chargement ? null : _charger,
          tooltip: 'Actualiser',
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: _chargement
        ? const Center(child: CircularProgressIndicator())
        : _erreur != null
        ? Center(child: Text('Chargement impossible : $_erreur'))
        : _lignes!.isEmpty
        ? const Center(child: Text('Aucun import en attente.'))
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1000),
              child: ListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: _lignes!.length,
                itemBuilder: (context, index) {
                  final ligne = _lignes![index];
                  final donnees = Map<String, dynamic>.from(
                    ligne['donnees'] as Map,
                  );
                  final bloque = _enCours.contains(ligne['id']);
                  final enAttente = ligne['statut'] == 'EN_ATTENTE';
                  final statut = switch (ligne['statut']) {
                    'CREE' =>
                      (donnees['code']?.toString().trim() ?? '').isEmpty
                          ? 'Créé sans code-barres'
                          : 'Créé',
                    'MIS_A_JOUR' => 'Mis à jour',
                    'IGNORE' => 'Ignoré',
                    _ => 'En attente',
                  };
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            donnees['nom']?.toString() ?? 'Article sans nom',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            'Code : ${ligne['code_resultat'] ?? donnees['code'] ?? 'absent'}',
                          ),
                          Text('Ligne ${ligne['numero']} • $statut'),
                          if (ligne['detail'] != null)
                            Text(ligne['detail'].toString()),
                          if (donnees['photo_non_identifiee'] == true)
                            const Text(
                              'Photo non ajoutée : identifiant d’origine indisponible.',
                            ),
                          if (enAttente)
                            Wrap(
                              children: [
                                IconButton(
                                  tooltip: 'Rectifier ou associer',
                                  onPressed: bloque
                                      ? null
                                      : () => _modifier(ligne),
                                  icon: const Icon(Icons.edit),
                                ),
                                IconButton(
                                  tooltip: 'Créer cet article',
                                  onPressed: bloque
                                      ? null
                                      : () => _confirmer(ligne, 'CREER'),
                                  icon: const Icon(
                                    Icons.check_circle,
                                    color: Colors.green,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Ignorer cette ligne',
                                  onPressed: bloque
                                      ? null
                                      : () => _confirmer(ligne, 'IGNORER'),
                                  icon: const Icon(
                                    Icons.cancel,
                                    color: Colors.red,
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
  );
}
