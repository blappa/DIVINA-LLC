import 'dart:async';
import 'messages_erreur.dart';

import 'package:flutter/material.dart';

import 'app.dart';
import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'choix_ligne_scan.dart';
import 'details_article.dart';
import 'ligne_copiable.dart';
import 'recherche_article.dart';
import 'supabase_service.dart';
import 'vendeuse.dart' show ScannerPage;

Future<bool> confirmerRejetLivraison(
  BuildContext context, {
  required bool retraitConfirme,
}) async {
  final confirme = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Rejeter cette livraison ?'),
      content: Text(
        retraitConfirme
            ? 'Rapportez tous les articles à la boutique. Le propriétaire devra confirmer leur retour avant une nouvelle proposition. Au 11e rejet, le personnel est suspendu des livraisons.'
            : 'La commande sera proposée à une autre personne. Au 11e rejet, le personnel est suspendu des livraisons.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('ANNULER'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, true),
          child: const Text('REJETER'),
        ),
      ],
    ),
  );
  return confirme == true;
}

String messageRejetLivraison(Map<String, dynamic> resultat) {
  final retour = resultat['retour_a_confirmer'] == true;
  final suspendu = resultat['suspendu'] == true;
  return '${retour ? 'Rapportez les articles : le propriétaire doit confirmer leur retour.' : 'Livraison rejetée et de nouveau proposée.'}'
      '${suspendu ? ' Votre accès aux livraisons est suspendu ; contactez le propriétaire.' : ''}';
}

class RetraitsLivraisonPage extends StatefulWidget {
  const RetraitsLivraisonPage({super.key});

  @override
  State<RetraitsLivraisonPage> createState() => _RetraitsLivraisonPageState();
}

class _RetraitsLivraisonPageState extends State<RetraitsLivraisonPage> {
  late Future<List<Map<String, dynamic>>> _retraits;
  String? _retourEnCours;

  @override
  void initState() {
    super.initState();
    _retraits = Supa.getRetraitsLivraison();
  }

  Future<void> _actualiser() async {
    final retraits = Supa.getRetraitsLivraison();
    setState(() => _retraits = retraits);
    try {
      await retraits;
    } catch (error) {
      debugPrint('Impossible de charger les retraits : $error');
    }
  }

  Future<void> _ouvrir(Map<String, dynamic> retrait) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            RetraitLivraisonPage(commandeId: retrait['commande_id'].toString()),
      ),
    );
    if (mounted) {
      setState(() => _retraits = Supa.getRetraitsLivraison());
    }
  }

  Future<void> _confirmerRetour(Map<String, dynamic> retour) async {
    final commandeId = retour['commande_id'].toString();
    setState(() => _retourEnCours = commandeId);
    try {
      await Supa.confirmerRetourLivraison(commandeId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Retour confirmé. La commande est de nouveau proposée.',
          ),
        ),
      );
      await _actualiser();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de confirmer le retour : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _retourEnCours = null);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('RETRAITS À LA BOUTIQUE'),
      backgroundColor: bleuNuit,
      foregroundColor: Colors.white,
      actions: [
        IconButton(
          tooltip: 'Actualiser',
          onPressed: () =>
              setState(() => _retraits = Supa.getRetraitsLivraison()),
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: _retraits,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Text(
              'Impossible de charger les retraits : ${snapshot.error}',
            ),
          );
        }
        final retraits = snapshot.requireData;
        return RefreshIndicator(
          onRefresh: _actualiser,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            children: [
              if (retraits.isEmpty)
                const CadreListeVide('Aucun retrait en attente.'),
              for (final retrait in retraits)
                if (retrait['type'] == 'RETOUR')
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LigneCopiable(
                            valeur: retrait['reference']?.toString(),
                            libelle: 'la référence',
                            enfant: Text(
                              'Retour à vérifier · Commande ${retrait['reference']}',
                            ),
                          ),
                          Text('Remis par : ${retrait['livreur'] ?? '—'}'),
                          ListeArticlesFiltrable<Map<String, dynamic>>(
                            articles: List<Map<String, dynamic>>.from(
                              retrait['lignes'] as List? ?? const [],
                            ),
                            scannerRecherche: true,
                            texteRecherche: (ligne) =>
                                '${ligne['produit']} ${ligne['code']}',
                            construire: (context, ligne) => LigneCopiable(
                              valeur: ligne['code']?.toString(),
                              libelle: 'le code-barres',
                              enfant: Text(
                                '${ligne['produit']} · ${ligne['quantite']} × ${ligne['code']}',
                              ),
                            ),
                          ),
                          FilledButton(
                            onPressed: _retourEnCours != null
                                ? null
                                : () => _confirmerRetour(retrait),
                            child: const Text('RETOUR CONFIRMÉ'),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  Card(
                    child: ListTile(
                      title: LigneCopiable(
                        valeur: retrait['reference']?.toString(),
                        libelle: 'la référence',
                        enfant: Text('Commande ${retrait['reference']}'),
                      ),
                      subtitle: Text(
                        '${retrait['livreur'] ?? 'Livreur'} · '
                        '${retrait['scannes']}/${retrait['attendus']} articles scannés',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _ouvrir(retrait),
                    ),
                  ),
            ],
          ),
        );
      },
    ),
  );
}

class RetraitLivraisonPage extends StatefulWidget {
  const RetraitLivraisonPage({
    super.key,
    required this.commandeId,
    this.ouvrirScanner,
  });

  final String commandeId;
  final Future<String?> Function(BuildContext context)? ouvrirScanner;

  @override
  State<RetraitLivraisonPage> createState() => _RetraitLivraisonPageState();
}

class _RetraitLivraisonPageState extends State<RetraitLivraisonPage> {
  Map<String, dynamic>? _retrait;
  String? _erreur;
  bool _actionEnCours = false;
  int _requete = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
    _timer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_charger()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _charger() async {
    final requete = ++_requete;
    try {
      final retrait = await Supa.getRetraitLivraison(widget.commandeId);
      if (!mounted || requete != _requete) return;
      setState(() {
        _retrait = retrait;
        _erreur = null;
      });
    } catch (error) {
      if (!mounted || requete != _requete) return;
      setState(() => _erreur = texteErreur(error));
    }
  }

  Future<void> _scanner() async {
    final code =
        await (widget.ouvrirScanner?.call(context) ??
            Navigator.push<String>(
              context,
              MaterialPageRoute(builder: (_) => const ScannerPage()),
            ));
    if (code == null || !mounted) return;
    setState(() => _actionEnCours = true);
    try {
      final lignes = List<Map<String, dynamic>>.from(
        _retrait?['lignes'] as List? ?? const [],
      );
      final candidates = lignes.where((ligne) {
        return ligne['code']?.toString() == code.trim() &&
            (ligne['scannes'] as num) < (ligne['quantite'] as num);
      }).toList();
      String? ligneId;
      if (candidates.length > 1) {
        ligneId = await choisirLigneScannee(
          context,
          lignes: candidates,
          champPhoto: 'image_url',
          champTraite: 'scannes',
          champQuantite: 'quantite',
        );
        if (ligneId == null || !mounted) return;
      }
      await Supa.scannerRetraitLivraison(
        widget.commandeId,
        code,
        ligneId: ligneId,
      );
      await _charger();
    } catch (error) {
      await _charger();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Scan non confirmé : ${texteErreur(error)}. Vérifiez le compteur avant de réessayer.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _confirmer() async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmer le retrait ?'),
        content: const Text(
          'Confirmez la remise de tous les articles au livreur. '
          'Le délai de quatre heures commencera immédiatement.',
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
    setState(() => _actionEnCours = true);
    try {
      await Supa.confirmerRetraitLivraison(widget.commandeId);
      await _charger();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Retrait confirmé. Le délai de quatre heures commence.',
          ),
        ),
      );
    } catch (error) {
      await _charger();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Confirmation non vérifiée : ${texteErreur(error)}. Actualisez avant de réessayer.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final retrait = _retrait;
    final lignes = retrait == null
        ? <Map<String, dynamic>>[]
        : List<Map<String, dynamic>>.from(retrait['lignes'] as List);
    final complet =
        lignes.isNotEmpty &&
        lignes.every((ligne) => ligne['scannes'] == ligne['quantite']);
    return Scaffold(
      appBar: AppBar(
        title: const Text('VÉRIFICATION DU RETRAIT'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            onPressed: _charger,
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: retrait == null && _erreur == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_erreur != null)
                  Text(
                    'Impossible d’actualiser le retrait : $_erreur',
                    style: const TextStyle(color: Colors.red),
                  ),
                if (retrait != null) ...[
                  LigneCopiable(
                    valeur: retrait['reference']?.toString(),
                    libelle: 'la référence',
                    enfant: Text(
                      'Commande ${retrait['reference']}',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  Text('Livreur : ${retrait['livreur'] ?? '—'}'),
                  const SizedBox(height: 12),
                  ListeArticlesFiltrable<Map<String, dynamic>>(
                    articles: lignes,
                    scannerRecherche: true,
                    texteRecherche: (ligne) =>
                        '${ligne['produit']} ${ligne['code']}',
                    construire: (context, ligne) => Card(
                      child: ListTile(
                        leading: ArticleImage(
                          chemin: ligne['image_url']?.toString(),
                          code: ligne['code']?.toString(),
                          conserverPhotoHistorique: true,
                        ),
                        title: Text('${ligne['produit']}'),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            LigneCopiable(
                              valeur: ligne['code']?.toString(),
                              libelle: 'le code-barres',
                              enfant: Text(
                                'Code ${ligne['code']} · ${ligne['scannes']}/${ligne['quantite']} scannés',
                              ),
                            ),
                            if (produitCatalogueParCode(
                                  ligne['code']?.toString(),
                                )
                                case final produit?)
                              DetailsArticle(
                                produit: produit,
                                role: 'LIVREUR',
                                quantite: (ligne['quantite'] as num?)?.toInt(),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  if (retrait['confirme_le'] != null)
                    const Text('Retrait confirmé : vous pouvez partir livrer.')
                  else ...[
                    const SizedBox(height: 12),
                    if (retrait['peut_scanner'] == true &&
                        scannerCodeBarresDisponible)
                      FilledButton.icon(
                        onPressed: _actionEnCours ? null : _scanner,
                        icon: const Icon(Icons.qr_code_scanner),
                        label: const Text('SCANNER UN ARTICLE'),
                      )
                    else
                      const Text(
                        'Le livreur doit scanner chaque exemplaire de la commande.',
                      ),
                    if (retrait['peut_confirmer'] == true)
                      FilledButton.icon(
                        onPressed: _actionEnCours || !complet || _erreur != null
                            ? null
                            : _confirmer,
                        icon: const Icon(Icons.inventory_2_outlined),
                        label: const Text('CONFIRMER LA REMISE AU LIVREUR'),
                      )
                    else
                      const Text(
                        'Un employé de la boutique confirme ensuite la remise.',
                      ),
                  ],
                ],
              ],
            ),
    );
  }
}
