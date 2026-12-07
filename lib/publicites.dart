import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import 'app.dart';
import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'commandes_vente.dart';
import 'messages_erreur.dart';
import 'photo_commande.dart';
import 'recherche_article.dart';
import 'supabase_service.dart';

Future<List<Produit>> _catalogue() async =>
    Donnees.produits.isEmpty ? Supa.getArticles() : Donnees.produits;

Future<Uint8List?> _photoArticle(Produit produit) async {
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

/// Génère les photos avec leur code-barres puis ouvre le partage.
/// Retourne true quand l'export a été effectué.
Future<bool> exporterPublicite(
  BuildContext context,
  String nom,
  List<Produit> produits,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final fichiers = <XFile>[];
  final noms = <String>[];
  final sansPhoto = <String>[];
  for (final produit in produits) {
    try {
      final photo = await _photoArticle(produit);
      if (photo == null) {
        sansPhoto.add(produit.nom);
        continue;
      }
      final bytes = photoPubliciteAvecCodeBarres(photo, produit.code);
      fichiers.add(XFile.fromData(bytes, mimeType: 'image/jpeg'));
      noms.add('${produit.code}.jpg');
    } catch (_) {
      sansPhoto.add(produit.nom);
    }
  }
  if (fichiers.isEmpty) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Aucune photo exportable pour cette sélection.'),
      ),
    );
    return false;
  }
  final resultat = await SharePlus.instance.share(
    ShareParams(
      title: nom.isEmpty ? 'Publicité' : nom,
      files: fichiers,
      fileNameOverrides: noms,
    ),
  );
  if (resultat.status == ShareResultStatus.dismissed) return false;
  if (sansPhoto.isNotEmpty) {
    messenger.showSnackBar(
      SnackBar(
        content: Text('Sans photo, non exportés : ${sansPhoto.join(', ')}'),
      ),
    );
  }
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
    _userId = Supa.client.auth.currentUser?.id;
    unawaited(_chargerTout());
  }

  Future<void> _chargerTout() async {
    await _getUserRole();
    await _charger();
  }

  Future<String?> _getUserRole() async {
    if (_userRole != null) return _userRole;
    try {
      final userId = Supa.client.auth.currentUser?.id;
      if (userId == null) return null;
      final employes = await Supa.getEmployes();
      Employe? employe;
      try {
        employe = employes.firstWhere((e) => e.id == userId);
      } catch (_) {
        // employe not found
      }
      _userRole = employe?.role;
      if (mounted) {
        setState(() {});
      }
      return _userRole;
    } catch (_) {
      return null;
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
          (a, b) => ((a['position'] as num?) ?? 0).compareTo(
            (b['position'] as num?) ?? 0,
          ),
        );
    return lignes.map((e) => e['article_code'].toString()).toList();
  }

  String _titre(Map<String, dynamic> publicite) {
    final nom = publicite['nom']?.toString() ?? '';
    if (nom.trim().isNotEmpty) return nom;
    final date = DateTime.tryParse(publicite['created_at']?.toString() ?? '');
    return date == null ? 'Publicité' : 'Publicité du ${_date(date.toLocal())}';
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
          codesInitiaux: publicite == null ? const [] : _codes(publicite),
        ),
      ),
    );
    if (modifie == true) await _charger();
  }

  Future<void> _creerBonCommande(Map<String, dynamic> publicite) async {
    try {
      final catalogue = await _catalogue();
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
      final fait = await exporterPublicite(
        context,
        _titre(publicite),
        produits,
      );
      if (fait) {
        await Supa.marquerPubliciteExportee(publicite['id'].toString());
        await _charger();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export impossible : ${texteErreur(error)}')),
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
                  title: Text(e.nom),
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Assignée à ${employe.nom}')));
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
        content: Text(_titre(publicite)),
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
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Publicité'),
      backgroundColor: rougeC,
      foregroundColor: Colors.white,
    ),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _occupe ? null : _ouvrirEditeur,
      icon: const Icon(Icons.add),
      label: const Text('Créer une publicité'),
    ),
    body: _chargement
        ? const Center(child: CircularProgressIndicator())
        : _erreur != null
        ? Center(child: Text('Impossible de charger : $_erreur'))
        : _publicites.isEmpty
        ? const Padding(
            padding: EdgeInsets.all(16),
            child: CadreListeVide('Aucune publicité. Créez-en une.'),
          )
        : ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
            children: [
              const Text(
                'HISTORIQUE',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              for (final publicite in _publicites)
                _PubliciteHistoriqueCard(publicite: publicite, userRole: _userRole, userId: _userId, occupe: _occupe, onAssigner: _assigner, onDesassigner: _desassigner, onCreerBonCommande: _creerBonCommande, onReexporter: _reexporter, onSupprimer: _supprimer, onOuvrirEditeur: _ouvrirEditeur),
            ],
          ),
  );
}

class _PubliciteHistoriqueCard extends StatefulWidget {
  final Map<String, dynamic> publicite;
  final String? userRole;
  final String? userId;
  final bool occupe;
  final Function(Map<String, dynamic>) onAssigner;
  final Function(Map<String, dynamic>) onDesassigner;
  final Function(Map<String, dynamic>) onCreerBonCommande;
  final Function(Map<String, dynamic>) onReexporter;
  final Function(Map<String, dynamic>) onSupprimer;
  final Function(Map<String, dynamic>) onOuvrirEditeur;

  const _PubliciteHistoriqueCard({
    required this.publicite,
    required this.userRole,
    required this.userId,
    required this.occupe,
    required this.onAssigner,
    required this.onDesassigner,
    required this.onCreerBonCommande,
    required this.onReexporter,
    required this.onSupprimer,
    required this.onOuvrirEditeur,
  });

  @override
  State<_PubliciteHistoriqueCard> createState() => _PubliciteHistoriqueCardState();
}

class _PubliciteHistoriqueCardState extends State<_PubliciteHistoriqueCard> {
  bool _expandedCommandes = false;
  List<Map<String, dynamic>>? _commandes;
  int? _totalCommandes;
  bool _chargementCommandes = false;

  Future<void> _chargerCommandes() async {
    if (_commandes != null) return;
    
    setState(() => _chargementCommandes = true);
    try {
      final publiciteId = widget.publicite['id'].toString();
      final commandes = await Supa.getCommandesVenteByPublicite(publiciteId, limit: 5);
      final total = await Supa.countCommandesVenteByPublicite(publiciteId);
      
      if (mounted) {
        setState(() {
          _commandes = commandes;
          _totalCommandes = total;
          _chargementCommandes = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _chargementCommandes = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur: ${texteErreur(e)}')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final publicite = widget.publicite;
    final codesLength = (publicite['publicite_articles'] as List?)?.length ?? 0;
    
    return Card(
      child: Column(
        children: [
          ListTile(
            leading: const Icon(Icons.campaign, color: rougeC),
            title: Text(_titre(publicite)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if ((publicite['nom_createur'] ?? '').toString().isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      'Créée par ${publicite['nom_createur']}',
                      style: const TextStyle(fontSize: 12, fontStyle: FontStyle.italic),
                    ),
                  ),
                Text(
                  '$codesLength article(s) · '
                  '${publicite['derniere_exportation'] == null ? 'jamais exportée' : 'exportée le ${_date(DateTime.parse(publicite['derniere_exportation'].toString()).toLocal())}'}',
                ),
                if (publicite['assigned_to'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      '📌 Assignée à ${publicite['assigned_to'] == widget.userId ? 'vous' : '...'}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
              ],
            ),
            onTap: () => widget.onOuvrirEditeur(publicite),
            trailing: Wrap(
              spacing: 0,
              children: [
                if (widget.userRole == 'PROPRIETAIRE')
                  IconButton(
                    tooltip: publicite['assigned_to'] == null
                        ? 'Assigner à un gestionnaire'
                        : 'Desassigner',
                    icon: Icon(
                      publicite['assigned_to'] == null
                          ? Icons.person_add
                          : Icons.person_remove,
                    ),
                    onPressed: widget.occupe
                        ? null
                        : () => publicite['assigned_to'] == null
                              ? widget.onAssigner(publicite)
                              : widget.onDesassigner(publicite),
                  ),
                IconButton(
                  tooltip: 'Créer bon de commande',
                  icon: const Icon(Icons.shopping_cart),
                  onPressed: widget.occupe
                      ? null
                      : () => widget.onCreerBonCommande(publicite),
                ),
                IconButton(
                  tooltip: 'Exporter à nouveau',
                  icon: const Icon(Icons.ios_share),
                  onPressed: widget.occupe
                      ? null
                      : () => widget.onReexporter(publicite),
                ),
                IconButton(
                  tooltip: 'Supprimer',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: widget.occupe
                      ? null
                      : () => widget.onSupprimer(publicite),
                ),
              ],
            ),
          ),
          // Bouton pour déplier/replier les commandes
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: GestureDetector(
                onTap: () {
                  if (_expandedCommandes && _commandes == null) {
                    _chargerCommandes();
                  }
                  setState(() => _expandedCommandes = !_expandedCommandes);
                },
                child: Row(
                  children: [
                    Icon(
                      _expandedCommandes ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                      color: Colors.grey,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Commandes associées',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: Colors.grey,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // Section des commandes (expandable)
          if (_expandedCommandes)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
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
                                child: Container(
                                  padding: const EdgeInsets.all(10),
                                  decoration: BoxDecoration(
                                    border: Border.all(color: Colors.grey.shade300),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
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
                                                padding: const EdgeInsets.only(top: 2),
                                                child: Text(
                                                  commande['client_nom'],
                                                  style: const TextStyle(fontSize: 11),
                                                  overflow: TextOverflow.ellipsis,
                                                ),
                                              ),
                                            Padding(
                                              padding: const EdgeInsets.only(top: 4),
                                              child: Text(
                                                _date(DateTime.parse(commande['cree_le'].toString())),
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  color: Colors.grey.shade600,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Column(
                                        crossAxisAlignment: CrossAxisAlignment.end,
                                        children: [
                                          Text(
                                            '${commande['total'] ?? 0} F',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w600,
                                              fontSize: 12,
                                              color: rougeC,
                                            ),
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.only(top: 4),
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: _getStatusColor(commande['statut']).withOpacity(0.1),
                                                borderRadius: BorderRadius.circular(3),
                                              ),
                                              child: Text(
                                                commande['statut'] ?? '?',
                                                style: TextStyle(
                                                  fontSize: 9,
                                                  fontWeight: FontWeight.w500,
                                                  color: _getStatusColor(commande['statut']),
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
                            if (_totalCommandes != null && _totalCommandes! > 5)
                              Padding(
                                padding: const EdgeInsets.only(top: 8),
                                child: Text(
                                  '+${_totalCommandes! - 5} autres commandes',
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontStyle: FontStyle.italic,
                                    color: Colors.grey.shade600,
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
    final today = DateTime.now();
    final yesterday = today.subtract(const Duration(days: 1));
    final isToday = dt.year == today.year && dt.month == today.month && dt.day == today.day;
    final isYesterday = dt.year == yesterday.year && dt.month == yesterday.month && dt.day == yesterday.day;
    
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
    this.codesInitiaux = const [],
  });

  final String? id;
  final String nomInitial;
  final List<String> codesInitiaux;

  @override
  State<PubliciteEditeurPage> createState() => _PubliciteEditeurPageState();
}

class _PubliciteEditeurPageState extends State<PubliciteEditeurPage> {
  final _nomCtrl = TextEditingController();
  final _nomClientCtrl = TextEditingController();
  final _rechercheCtrl = TextEditingController();
  final Set<String> _selection = {};
  List<Produit> _catalogueComplet = [];
  String _recherche = '';
  bool _chargement = true;
  bool _occupe = false;
  List<Map<String, dynamic>>? _commandes;
  bool _chargementCommandes = false;

  @override
  void initState() {
    super.initState();
    _nomCtrl.text = widget.nomInitial;
    _selection.addAll(widget.codesInitiaux);
    unawaited(_charger());
    if (widget.id != null) {
      unawaited(_chargerCommandes());
    }
  }

  @override
  void dispose() {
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

  Future<void> _chargerCommandes() async {
    setState(() => _chargementCommandes = true);
    try {
      final publiciteId = widget.id!;
      final commandes = await Supa.getCommandesVenteByPublicite(publiciteId, limit: 5);
      
      if (mounted) {
        setState(() {
          _commandes = commandes;
          _chargementCommandes = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _chargementCommandes = false);
      }
    }
  }

  void _ajouter(Produit? produit) {
    if (produit == null || !mounted) return;
    setState(() => _selection.add(produit.code));
  }

  List<Produit> get _produitsSelectionnes => [
    for (final code in _selection)
      ..._catalogueComplet.where((produit) => produit.code == code),
  ];

  Future<void> _enregistrer({required bool exporter}) async {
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
      if (exporter) {
        exportee = await exporterPublicite(context, nom, produits);
        if (!exportee) return;
      }
      await Supa.enregistrerPublicite(
        id: widget.id,
        nom: nom,
        codes: produits.map((produit) => produit.code).toList(),
        exportee: exportee,
        nomClient: nomClient.isEmpty ? null : nomClient,
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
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
                              IconButton(
                                tooltip: 'Scanner',
                                icon: const Icon(Icons.qr_code_scanner),
                                onPressed: () async => _ajouter(
                                  await scannerArticleCatalogue(
                                    context,
                                    _catalogueComplet,
                                  ),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Rechercher par photo',
                                icon: const Icon(Icons.photo_camera_outlined),
                                onPressed: () async => _ajouter(
                                  await rechercherArticleParPhoto(
                                    context,
                                    _catalogueComplet,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        onChanged: (valeur) =>
                            setState(() => _recherche = valeur),
                      ),
                      // Affichage des commandes associées
                      if (widget.id != null && !_chargementCommandes && _commandes != null && _commandes!.isNotEmpty)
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
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            '${commande['reference']} • ${commande['client_nom'] ?? '?'} • ${commande['articles_count'] ?? 0} art.',
                                            style: const TextStyle(fontSize: 10),
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          '${commande['total'] ?? 0} F',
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
                                            color: _getStatusColor(commande['statut']).withOpacity(0.1),
                                            borderRadius: BorderRadius.circular(2),
                                          ),
                                          child: Text(
                                            commande['statut'] ?? '?',
                                            style: TextStyle(
                                              fontSize: 8,
                                              fontWeight: FontWeight.w500,
                                              color: _getStatusColor(commande['statut']),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          _dateFormatted(DateTime.parse(commande['cree_le'].toString())),
                                          style: TextStyle(
                                            fontSize: 8,
                                            color: Colors.grey.shade600,
                                          ),
                                        ),
                                      ],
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
                  child: produits.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(16),
                          child: CadreListeVide('Aucun article trouvé.'),
                        )
                      : ListView.builder(
                          itemCount: produits.length,
                          itemBuilder: (context, index) {
                            final produit = produits[index];
                            return CheckboxListTile(
                              value: _selection.contains(produit.code),
                              secondary: ArticleImage(
                                chemin: produit.imageUrl,
                                taille: 44,
                              ),
                              title: Text(produit.nom),
                              subtitle: Text(produit.code),
                              onChanged: (valeur) => setState(() {
                                if (valeur == true) {
                                  _selection.add(produit.code);
                                } else {
                                  _selection.remove(produit.code);
                                }
                              }),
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
                              onPressed: _occupe
                                  ? null
                                  : () => _enregistrer(exporter: false),
                              child: const Text('ENREGISTRER'),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: _occupe
                                ? null
                                : () => _enregistrer(exporter: true),
                            icon: const Icon(Icons.ios_share),
                            label: Text('EXPORTER (${_selection.length})'),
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
    final today = DateTime.now();
    final yesterday = today.subtract(const Duration(days: 1));
    final isToday = dt.year == today.year && dt.month == today.month && dt.day == today.day;
    final isYesterday = dt.year == yesterday.year && dt.month == yesterday.month && dt.day == yesterday.day;
    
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
  final VoidCallback onCommande;

  const _PageBonCommande({
    required this.publicite,
    required this.produits,
    required this.onCommande,
  });

  @override
  State<_PageBonCommande> createState() => _PageBonCommandeState();
}

class _PageBonCommandeState extends State<_PageBonCommande> {
  late Map<String, int> _quantites;
  bool _occupe = false;

  @override
  void initState() {
    super.initState();
    _quantites = {for (final p in widget.produits) p.code: 1};
  }

  /// Get articles sorted by their position in the ad's article list
  List<Produit> _getOrderedArticles() {
    // Extract codes from publicite_articles and sort by selection_order
    final articlesData = (widget.publicite['publicite_articles'] as List?) ?? [];
    
    // Sort by selection_order, then extract codes
    final sortedArticles = List<Map<String, dynamic>>.from(articlesData.cast<Map<String, dynamic>>());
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
              ...cartItems.map(
                (item) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      // Product image
                      SizedBox(
                        width: 50,
                        height: 50,
                        child: item.produit.imageUrl != null && item.produit.imageUrl!.isNotEmpty
                            ? Image.network(
                                item.produit.imageUrl!,
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => Container(
                                  color: Colors.grey.shade200,
                                  child: const Center(
                                    child: Icon(Icons.image_not_supported, size: 20),
                                  ),
                                ),
                              )
                            : Container(
                                color: Colors.grey.shade200,
                                child: const Center(
                                  child: Icon(Icons.image_not_supported, size: 20),
                                ),
                              ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          item.produit.nom,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w500),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '${item.quantite}x',
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '${item.produit.prixVente * item.quantite} F',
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
                    '$total F',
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
          role: 'GESTIONNAIRE',
          quantitesInitiales: quantitesInitiales,
          clientInitial: (widget.publicite['nom_client']?.toString().trim().isNotEmpty ?? false)
              ? widget.publicite['nom_client'].toString()
              : null,
          publiciteId: widget.publicite['id'].toString(),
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

  void _showImageDialog(Produit produit) {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(produit.nom),
        content: produit.imageUrl != null && produit.imageUrl!.isNotEmpty
            ? Image.network(
                produit.imageUrl!,
                errorBuilder: (_, __, ___) => const Center(
                  child: Text('Image indisponible'),
                ),
              )
            : const Center(child: Text('Pas de photo')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('FERMER'),
          ),
        ],
      ),
    );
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
                for (final produit in orderedArticles)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Row(
                        children: [
                          // Product image - clickable
                          GestureDetector(
                            onTap: () => _showImageDialog(produit),
                            child: ArticleImage(
                              chemin: produit.imageUrl,
                              code: produit.code,
                              taille: 60,
                              conserverPhotoHistorique: true,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  produit.nom,
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  '${produit.prixVente} F',
                                  style: const TextStyle(fontSize: 12),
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
                                () =>
                                    _quantites[produit.code] = int.tryParse(v) ?? 1,
                              ),
                              controller: TextEditingController(
                                text: '${_quantites[produit.code]}',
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
                        '$total F',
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
