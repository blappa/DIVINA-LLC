import 'package:flutter/material.dart';

import 'app.dart';
import 'article_image.dart';
import 'heure_cameroun.dart';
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
              'articles archivés ou incomplets seront mis en attente. '
              'Les champs absents ou vides sont conservés et les quantités '
              'renseignées remplacent le stock actuel.',
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Vérifier les photos de l’import'),
              subtitle: const Text(
                'Les photos différentes pour les articles existants seront mises en attente.',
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
  bool _traitementGroupe = false;
  String? _session;
  String _filtre = 'TOUS';

  DateTime _dateImport(Map<String, dynamic> ligne) {
    final import = ligne['imports_articles'];
    if (import is! Map || import['created_at'] is! String) {
      throw const FormatException('Date de la session d’import indisponible.');
    }
    return DateTime.parse(import['created_at'] as String);
  }

  String _titreSession(Map<String, dynamic> ligne) {
    final date = heureCameroun(_dateImport(ligne));
    String deux(int nombre) => nombre.toString().padLeft(2, '0');
    final nom = (ligne['donnees'] as Map)['nom_fichier_import']
        ?.toString()
        .trim();
    return '${deux(date.day)}/${deux(date.month)}/${date.year} '
        'à ${deux(date.hour)}:${deux(date.minute)}:${deux(date.second)}'
        ' · ${nom == null || nom.isEmpty ? 'Fichier non renseigné' : nom}';
  }

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final lignes = await Supa.getImportsArticles(importId: widget.importId);
      for (final ligne in lignes) {
        _dateImport(ligne);
      }
      lignes.sort((a, b) {
        final date = _dateImport(b).compareTo(_dateImport(a));
        if (date != 0) return date;
        final session = b['import_id'].toString().compareTo(
          a['import_id'].toString(),
        );
        if (session != 0) return session;
        return (a['numero'] as num).compareTo(b['numero'] as num);
      });
      if (!mounted) return;
      setState(() {
        _lignes = lignes;
        if (_session != null &&
            !lignes.any((ligne) => ligne['import_id'] == _session)) {
          _session = null;
        }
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

  Future<bool> _traiter(
    Map<String, dynamic> ligne,
    String action, {
    String? code,
    Map<String, Object?> modifications = const {},
    String? contexteErreur,
  }) async {
    final id = ligne['id'] as String;
    if (_enCours.contains(id)) return false;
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
      if (!mounted) return false;
      await _charger();
      if (!mounted) return false;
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
          if (!mounted) return false;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Ligne traitée, mais actualisation du catalogue impossible : ${texteErreur(error)}',
              ),
            ),
          );
        }
      }
      return true;
    } catch (error) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Traitement impossible : ${texteErreur(error)}'
            '${envoye && !enregistre ? '. Résultat incertain : vérifiez le rapport avant de réessayer.' : ''}'
            '${contexteErreur == null ? '' : '\n$contexteErreur'}',
          ),
        ),
      );
      return false;
    } finally {
      if (mounted) setState(() => _enCours.remove(id));
    }
  }

  Future<void> _traiterGroupe(
    List<Map<String, dynamic>> lignes, {
    required bool valider,
  }) async {
    final attente = lignes
        .where((ligne) => ligne['statut'] == 'EN_ATTENTE')
        .toList();
    if (attente.isEmpty || _traitementGroupe || _enCours.isNotEmpty) return;
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(valider ? 'Tout valider' : 'Tout rejeter'),
        content: Text(
          valider
              ? 'Valider les ${attente.length} lignes en attente de cette session ?'
              : 'Rejeter les ${attente.length} lignes en attente de cette session ?',
        ),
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
    if (confirme != true || !mounted) return;
    setState(() => _traitementGroupe = true);
    try {
      var traitees = 0;
      for (final ligne in attente) {
        final action = !valider
            ? 'IGNORER'
            : ligne['raison'] == 'PHOTO_DIFFERENTE'
            ? 'METTRE_A_JOUR'
            : 'CREER';
        final succes = await _traiter(
          ligne,
          action,
          contexteErreur:
              'Traitement groupé interrompu : $traitees ligne(s) traitée(s) '
              'sur ${attente.length}.',
        );
        if (!succes || !mounted) return;
        traitees++;
      }
    } finally {
      if (mounted) setState(() => _traitementGroupe = false);
    }
  }

  Future<void> _confirmer(Map<String, dynamic> ligne, String action) async {
    final texte = switch (action) {
      'CREER' => 'Créer un nouvel article avec les données de cette ligne ?',
      'METTRE_A_JOUR' =>
        'Mettre à jour cet article et ajouter la photo importée ?',
      _ => 'Ignorer définitivement cette ligne sans modifier le catalogue ?',
    };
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
  Widget build(BuildContext context) {
    final lignes = _lignes ?? [];
    final sessions = <String, List<Map<String, dynamic>>>{};
    for (final ligne in lignes) {
      sessions.putIfAbsent(ligne['import_id'].toString(), () => []).add(ligne);
    }
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: widget.importId != null,
        title: Text(
          widget.importId == null ? 'DIVINA LLC' : 'Rapport d’import',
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
      body: Column(
        children: [
          if (widget.importId == null)
            Container(
              color: const Color(0xFF0F172A),
              child: LayoutBuilder(
                builder: (context, contraintes) => Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.maybePop(context),
                      tooltip: 'Retour',
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                    ),
                    const Expanded(
                      child: Text(
                        'IMPORTS EN ATTENTE',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF334155),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        '${lignes.length}',
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                    if (contraintes.maxWidth < 600)
                      IconButton(
                        tooltip: 'Continuer plus tard',
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(Icons.close, color: Colors.white),
                      )
                    else
                      TextButton.icon(
                        onPressed: () => Navigator.maybePop(context),
                        icon: const Icon(Icons.close),
                        label: const Text('Continuer plus tard'),
                        style: TextButton.styleFrom(
                          foregroundColor: Colors.white,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          Expanded(
            child: _chargement
                ? const Center(child: CircularProgressIndicator())
                : _erreur != null
                ? Center(child: Text('Chargement impossible : $_erreur'))
                : _lignes!.isEmpty
                ? const Center(child: Text('Aucun import en attente.'))
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1000),
                      child: ListView(
                        padding: const EdgeInsets.all(12),
                        children: [
                          if (widget.importId == null) ...[
                            DropdownButtonFormField<String>(
                              initialValue: _session ?? '',
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Session d’import',
                              ),
                              items: [
                                const DropdownMenuItem(
                                  value: '',
                                  child: Text('Toutes les sessions'),
                                ),
                                for (final entree in sessions.entries)
                                  DropdownMenuItem(
                                    value: entree.key,
                                    child: Text(
                                      _titreSession(entree.value.first),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (valeur) => setState(
                                () =>
                                    _session = valeur == null || valeur.isEmpty
                                    ? null
                                    : valeur,
                              ),
                            ),
                            Wrap(
                              spacing: 8,
                              children: [
                                for (final (valeur, texte, icone) in [
                                  ('TOUS', 'Tous', Icons.list),
                                  (
                                    'PHOTO',
                                    'Photo',
                                    Icons.photo_camera_outlined,
                                  ),
                                  ('CODE_INCONNU', 'Inconnu', Icons.search),
                                ])
                                  FilterChip(
                                    label: Text(texte),
                                    avatar: Icon(icone, size: 18),
                                    selected: _filtre == valeur,
                                    onSelected: (_) =>
                                        setState(() => _filtre = valeur),
                                  ),
                              ],
                            ),
                          ],
                          for (final session in sessions.entries)
                            if (_session == null ||
                                _session == session.key) ...[
                              if (widget.importId == null)
                                Container(
                                  margin: const EdgeInsets.only(
                                    top: 12,
                                    bottom: 4,
                                  ),
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1E293B),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: LayoutBuilder(
                                    builder: (context, contraintes) => Row(
                                      children: [
                                        const Icon(
                                          Icons.calendar_today,
                                          color: Colors.white,
                                          size: 18,
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            '${_titreSession(session.value.first)} · '
                                            '${session.value.length} article(s)',
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                        if (contraintes.maxWidth < 600) ...[
                                          IconButton(
                                            tooltip: 'Tout valider',
                                            onPressed:
                                                _traitementGroupe ||
                                                    _enCours.isNotEmpty
                                                ? null
                                                : () => _traiterGroupe(
                                                    session.value,
                                                    valider: true,
                                                  ),
                                            icon: const Icon(
                                              Icons.done_all,
                                              color: Colors.greenAccent,
                                            ),
                                          ),
                                          IconButton(
                                            tooltip: 'Tout rejeter',
                                            onPressed:
                                                _traitementGroupe ||
                                                    _enCours.isNotEmpty
                                                ? null
                                                : () => _traiterGroupe(
                                                    session.value,
                                                    valider: false,
                                                  ),
                                            icon: const Icon(
                                              Icons.delete_outline,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ] else ...[
                                          FilledButton.icon(
                                            onPressed:
                                                _traitementGroupe ||
                                                    _enCours.isNotEmpty
                                                ? null
                                                : () => _traiterGroupe(
                                                    session.value,
                                                    valider: true,
                                                  ),
                                            icon: const Icon(Icons.done_all),
                                            label: const Text('Tout valider'),
                                            style: FilledButton.styleFrom(
                                              backgroundColor: const Color(
                                                0xFF16A34A,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          OutlinedButton.icon(
                                            onPressed:
                                                _traitementGroupe ||
                                                    _enCours.isNotEmpty
                                                ? null
                                                : () => _traiterGroupe(
                                                    session.value,
                                                    valider: false,
                                                  ),
                                            icon: const Icon(
                                              Icons.delete_outline,
                                            ),
                                            label: const Text('Tout rejeter'),
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: Colors.white,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                ),
                              for (final ligne in session.value)
                                if (_filtre == 'TOUS' ||
                                    (_filtre == 'PHOTO' &&
                                        ligne['raison'] ==
                                            'PHOTO_DIFFERENTE') ||
                                    ligne['raison'] == _filtre)
                                  _carteLigne(context, ligne),
                            ],
                        ],
                      ),
                    ),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _carteLigne(BuildContext context, Map<String, dynamic> ligne) {
    final donnees = Map<String, dynamic>.from(ligne['donnees'] as Map);
    final bloque = _traitementGroupe || _enCours.contains(ligne['id']);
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
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ArticleImage(
                  chemin:
                      (donnees['photo_chemin'] ??
                              donnees['photo_correspondante'])
                          ?.toString(),
                  taille: 64,
                  ouvrirGalerie: false,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        donnees['nom']?.toString() ?? 'Article sans nom',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Row(
                        children: [
                          const Icon(Icons.qr_code, size: 16),
                          const SizedBox(width: 4),
                          Expanded(
                            child: Text(
                              'Code : ${ligne['code_resultat'] ?? donnees['code'] ?? 'absent'}',
                            ),
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 12,
                        children: [
                          if (donnees['quantite'] != null)
                            Text('Qté : ${donnees['quantite']}'),
                          if (donnees['prix_montant'] != null)
                            Text('Achat : ${donnees['prix_montant']}'),
                          if (donnees['prix_vente'] != null)
                            Text('Vente : ${donnees['prix_vente']}'),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
            Text('Ligne ${ligne['numero']} • $statut'),
            if (ligne['detail'] != null)
              Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(vertical: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: ligne['raison'] == 'PHOTO_DIFFERENTE'
                      ? Colors.amber.shade50
                      : Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Icon(
                      ligne['raison'] == 'PHOTO_DIFFERENTE'
                          ? Icons.warning_amber
                          : Icons.search_off,
                      size: 18,
                    ),
                    const SizedBox(width: 6),
                    Expanded(child: Text(ligne['detail'].toString())),
                  ],
                ),
              ),
            if (enAttente)
              LayoutBuilder(
                builder: (context, contraintes) {
                  final mobile = contraintes.maxWidth < 600;
                  final boutons = [
                    IconButton(
                      tooltip: 'Rectifier ou associer',
                      onPressed: bloque ? null : () => _modifier(ligne),
                      icon: const Icon(Icons.edit),
                    ),
                    IconButton(
                      tooltip: ligne['raison'] == 'PHOTO_DIFFERENTE'
                          ? 'Valider cette photo'
                          : 'Créer cet article',
                      onPressed: bloque
                          ? null
                          : () => _confirmer(
                              ligne,
                              ligne['raison'] == 'PHOTO_DIFFERENTE'
                                  ? 'METTRE_A_JOUR'
                                  : 'CREER',
                            ),
                      style: mobile
                          ? IconButton.styleFrom(
                              backgroundColor: const Color(0xFF16A34A),
                              foregroundColor: Colors.white,
                            )
                          : IconButton.styleFrom(foregroundColor: Colors.green),
                      icon: const Icon(Icons.check),
                    ),
                    IconButton(
                      tooltip: 'Ignorer cette ligne',
                      onPressed: bloque
                          ? null
                          : () => _confirmer(ligne, 'IGNORER'),
                      icon: const Icon(Icons.close, color: Colors.red),
                    ),
                  ];
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: mobile
                        ? [
                            for (final bouton in boutons)
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  child: bouton,
                                ),
                              ),
                          ]
                        : boutons,
                  );
                },
              ),
            if (enAttente &&
                (donnees['code']?.toString().trim() ?? '').isNotEmpty)
              _ArticleExistantImport(
                key: ValueKey('existant-${ligne['id']}'),
                code: donnees['code'].toString().trim(),
              ),
          ],
        ),
      ),
    );
  }
}

class _ArticleExistantImport extends StatefulWidget {
  const _ArticleExistantImport({super.key, required this.code});

  final String code;

  @override
  State<_ArticleExistantImport> createState() => _ArticleExistantImportState();
}

class _ArticleExistantImportState extends State<_ArticleExistantImport> {
  late final Future<Produit?> _article = Supa.rechercherArticleParCode(
    widget.code,
  );
  Future<List<({String chemin, bool principale})>>? _photos;

  @override
  Widget build(BuildContext context) => FutureBuilder<Produit?>(
    future: _article,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Text(
          'Article existant indisponible : ${texteErreur(snapshot.error!)}',
        );
      }
      if (snapshot.connectionState != ConnectionState.done) {
        return const LinearProgressIndicator();
      }
      final article = snapshot.data;
      if (article == null) {
        return const Text('Aucun article existant trouvé avec ce code-barres');
      }
      return ExpansionTile(
        title: const Text('Article existant associé'),
        subtitle: Text('Stock : ${article.stock} · Galerie'),
        onExpansionChanged: (ouvert) {
          if (ouvert && _photos == null) {
            setState(() {
              _photos = Supa.getPhotosArticle(article.code);
            });
          }
        },
        children: [
          Container(
            width: double.infinity,
            color: const Color(0xFFF1F5F9),
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 16,
                  children: [
                    Text('Stock : ${article.stock}'),
                    Text('Achat : ${article.prixAchat}'),
                    Text('Vente : ${article.prixVente}'),
                  ],
                ),
                if (_photos != null)
                  FutureBuilder<List<({String chemin, bool principale})>>(
                    future: _photos,
                    builder: (context, photos) {
                      if (photos.hasError) {
                        return Text(
                          'Galerie indisponible : ${texteErreur(photos.error!)}',
                        );
                      }
                      if (!photos.hasData) {
                        return const LinearProgressIndicator();
                      }
                      if (photos.data!.isEmpty) {
                        return const Text('Galerie vide');
                      }
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            for (final photo in photos.data!)
                              Padding(
                                padding: const EdgeInsets.only(
                                  right: 8,
                                  top: 8,
                                ),
                                child: ArticleImage(
                                  chemin: photo.chemin,
                                  taille: 56,
                                  ouvrirGalerie: false,
                                ),
                              ),
                          ],
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
