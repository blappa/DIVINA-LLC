import 'dart:async';
import 'dart:convert';
import 'messages_erreur.dart';

import 'package:flutter/material.dart';

import 'app.dart';
import 'avatar_profil.dart';
import 'cadre_navigation.dart';
import 'cadre_liste_vide.dart';
import 'article_image.dart';
import 'heure_cameroun.dart';
import 'ligne_copiable.dart';
import 'notification_service.dart';
import 'notifications_demandes_code_barres.dart';
import 'push_service.dart';
import 'recherche_article.dart';
import 'retraits_livraison.dart';
import 'supabase_service.dart';
import 'vendeuse.dart' show ScannerPage;
import 'ventes_jour.dart';

class LivreurPage extends StatefulWidget {
  const LivreurPage({
    super.key,
    this.role = 'LIVREUR',
    this.afficherActionsCompte = true,
    this.commandeInitialeId,
  });

  final String role;
  final bool afficherActionsCompte;
  final String? commandeInitialeId;

  @override
  State<LivreurPage> createState() => _LivreurPageState();
}

class _LivreurPageState extends State<LivreurPage> {
  Timer? _timer;
  List<Map<String, dynamic>> _livraisons = [];
  List<Map<String, dynamic>> _historique = [];
  bool _chargement = true;
  bool _actualisationEnCours = false;
  final _recherche = TextEditingController();
  String? _erreur;

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
    _timer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_charger(silencieux: true)),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _recherche.dispose();
    super.dispose();
  }

  Future<void> _scannerCommande() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    setState(() => _recherche.text = code.trim());
  }

  Future<void> _charger({bool silencieux = false}) async {
    if (_actualisationEnCours) return;
    _actualisationEnCours = true;
    try {
      List<Map<String, dynamic>> livraisons = [];
      if (widget.role != 'PROPRIETAIRE') {
        final notifications = await Supa.getNotificationsLivraisons();
        for (final notification in notifications) {
          if (await PushService.estCouvert(
            notification['id'].toString(),
            'livraison',
          )) {
            continue;
          }
          await NotificationService.afficher(
            id: notification['id'].toString().hashCode,
            tag: notification['id'].toString(),
            titre: 'Livraison',
            message: notification['message'].toString(),
            payload: jsonEncode({
              'type': 'livraison',
              'id': notification['commande_id'],
            }),
          );
          await Supa.marquerNotificationLivraison(
            notification['id'].toString(),
          );
        }
        livraisons = await Supa.getMesLivraisons();
      }
      final historique = await Supa.getHistoriqueLivraisons();
      if (!mounted) return;
      setState(() {
        _livraisons = livraisons
            .where((livraison) => livraison['statut'] != 'LIVREE')
            .toList();
        _historique = historique;
        _erreur = null;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
      if (!silencieux) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de charger les livraisons : ${texteErreur(error)}',
            ),
          ),
        );
      }
    } finally {
      _actualisationEnCours = false;
    }
  }

  Future<void> _action(
    Future<void> Function() action,
    String confirmation,
  ) async {
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(confirmation), backgroundColor: vertC),
      );
      await _charger(silencieux: true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Action impossible : ${texteErreur(error)}')),
      );
    }
  }

  Future<void> _marquerNonLivree(Map<String, dynamic> livraison) async {
    var motifSaisi = '';
    final motif = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Signaler une non-livraison'),
        content: TextField(
          onChanged: (value) => motifSaisi = value,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Motif obligatoire',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () {
              if (motifSaisi.trim().isEmpty) return;
              Navigator.pop(dialogContext, motifSaisi.trim());
            },
            child: const Text('ENVOYER'),
          ),
        ],
      ),
    );
    if (motif == null || !mounted) return;
    await _action(
      () => Supa.terminerLivraisonCommandeVente(
        commandeId: livraison['commande_id'].toString(),
        livree: false,
        motif: motif,
      ),
      'Non-livraison enregistrée.',
    );
  }

  Future<void> _rejeter(Map<String, dynamic> livraison) async {
    final confirme = await confirmerRejetLivraison(
      context,
      retraitConfirme: livraison['livrer_avant'] != null,
    );
    if (!confirme || !mounted) return;
    try {
      final resultat = await Supa.rejeterLivraisonCommandeVente(
        livraison['commande_id'].toString(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(messageRejetLivraison(resultat))));
      await _charger(silencieux: true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de rejeter la livraison : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  String _date(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return '—';
    final local = heureCameroun(date);
    return '${local.day.toString().padLeft(2, '0')}/'
        '${local.month.toString().padLeft(2, '0')} '
        '${local.hour.toString().padLeft(2, '0')}:'
        '${local.minute.toString().padLeft(2, '0')}';
  }

  String _montant(Object? value) {
    final montant = (value as num?)?.toInt() ?? int.tryParse('$value') ?? 0;
    return montant.toString().replaceAllMapped(
      RegExp(r'\B(?=(\d{3})+(?!\d))'),
      (_) => ' ',
    );
  }

  Future<void> _supprimerHistorique(Map<String, dynamic> livraison) async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer l’historique'),
        content: Text(
          'Supprimer définitivement la livraison ${livraison['reference']} ?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirmer != true) return;
    await _action(
      () => Supa.supprimerHistoriqueLivraison(
        livraison['commande_id'].toString(),
      ),
      'Historique de livraison supprimé.',
    );
  }

  String _statut(String statut) => switch (statut) {
    'A_ACCEPTER' => 'À accepter',
    'EN_COURS' => 'À livrer',
    'RETOUR_A_CONFIRMER' => 'Retour à confirmer',
    'LIVREE' => 'En paiement',
    'NON_LIVREE' => 'Non livrée',
    'EXPIREE' => 'Expirée',
    _ => statut,
  };

  @override
  Widget build(BuildContext context) {
    final recherche = _recherche.text.trim().toLowerCase();
    bool correspond(Map<String, dynamic> livraison) =>
        recherche.isEmpty ||
        (livraison['reference']?.toString().toLowerCase().contains(recherche) ??
            false) ||
        (livraison['client']?.toString().toLowerCase().contains(recherche) ??
            false);
    final livraisonsFiltrees = _livraisons.where(correspond).toList();
    final historiqueFiltre = _historique.where(correspond).toList();
    final afficherActionsCompte =
        widget.afficherActionsCompte &&
        !CadreNavigation.actionsCompteDejaAffichees(context);
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: widget.role == 'LIVREUR'
            ? const BandeauRole('LIVREUR')
            : const Text('LIVRAISONS'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: [
          if (widget.role == 'LIVREUR')
            IconButton(
              tooltip: 'Demandes de code-barres',
              icon: const Icon(Icons.notifications_outlined),
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => const NotificationsDemandesCodeBarresPage(
                    role: 'LIVREUR',
                  ),
                ),
              ),
            ),
          if (widget.role == 'LIVREUR')
            IconButton(
              tooltip: 'Livraisons du jour',
              icon: const Icon(Icons.receipt_long),
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => const VentesJourPage(role: 'LIVREUR'),
                ),
              ),
            ),
          IconButton(
            onPressed: _actualisationEnCours ? null : _charger,
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh),
          ),
          if (afficherActionsCompte) ...[
            const AvatarProfil(),
            IconButton(
              onPressed: () => fermerSession(context),
              tooltip: 'Déconnexion',
              icon: const Icon(Icons.logout),
            ),
          ],
        ],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null && _livraisons.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Impossible de charger les livraisons : $_erreur'),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _charger,
                      child: const Text('RÉESSAYER'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: _charger,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (widget.commandeInitialeId != null) ...[
                    if (!_livraisons.any(
                          (l) =>
                              l['commande_id'].toString() ==
                              widget.commandeInitialeId,
                        ) &&
                        !_historique.any(
                          (l) =>
                              l['commande_id'].toString() ==
                              widget.commandeInitialeId,
                        ))
                      const CadreListeVide(
                        'Cette livraison n’est plus disponible ou accessible.',
                      ),
                    for (final livraison in _livraisons.where(
                      (l) =>
                          l['commande_id'].toString() ==
                          widget.commandeInitialeId,
                    ))
                      _carteLivraison(livraison),
                    for (final livraison in _historique.where(
                      (l) =>
                          l['commande_id'].toString() ==
                          widget.commandeInitialeId,
                    ))
                      Card(
                        child: ListTile(
                          title: LigneCopiable(
                            valeur: livraison['reference']?.toString(),
                            libelle: 'la référence',
                            enfant: Text(
                              '${livraison['reference']} · ${livraison['client']}',
                            ),
                          ),
                          subtitle: Text(
                            'Livrée le : ${_date(livraison['livree_le'])}',
                          ),
                          trailing: widget.role == 'LIVREUR'
                              ? null
                              : Text('${_montant(livraison['total'])} FCFA'),
                        ),
                      ),
                  ] else ...[
                    TextField(
                      controller: _recherche,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'Rechercher une référence ou un client',
                        border: const OutlineInputBorder(),
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: scannerCodeBarresDisponible
                            ? IconButton(
                                tooltip: 'Scanner un reçu',
                                onPressed: _scannerCommande,
                                icon: const Icon(Icons.qr_code_scanner),
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Card(
                      child: ListTile(
                        leading: Icon(Icons.local_shipping, color: bleuC),
                        title: Text(
                          'Livraison uniquement',
                          style: TextStyle(fontWeight: FontWeight.w900),
                        ),
                        subtitle: Text(
                          'Une offre reste disponible pendant 1 heure. Les livreurs peuvent accepter de 6 h à 15 h, heure du Cameroun. Après acceptation, faites confirmer le retrait dans les 2 heures, sinon la commande sera proposée à un autre livreur. Les 4 heures de livraison commencent après confirmation du retrait.',
                        ),
                      ),
                    ),
                    if (livraisonsFiltrees.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 16),
                        child: CadreListeVide(
                          'Aucune livraison à accepter ou à livrer pour le moment.',
                        ),
                      ),
                    for (final livraison in livraisonsFiltrees)
                      _carteLivraison(livraison),
                    if (historiqueFiltre.isNotEmpty) ...[
                      const Padding(
                        padding: EdgeInsets.fromLTRB(4, 24, 4, 8),
                        child: Text(
                          'HISTORIQUE DES LIVRAISONS',
                          style: TextStyle(
                            color: bleuNuit,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                      for (final livraison in historiqueFiltre)
                        Card(
                          margin: const EdgeInsets.only(bottom: 10),
                          child: ListTile(
                            leading: const CircleAvatar(
                              backgroundColor: vertC,
                              foregroundColor: Colors.white,
                              child: Icon(Icons.check),
                            ),
                            title: LigneCopiable(
                              valeur: livraison['reference']?.toString(),
                              libelle: 'la référence',
                              enfant: Text(
                                '${livraison['reference']}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                            subtitle: Text(
                              'Frais : ${_montant(livraison['frais_livraison'])} FCFA\n'
                              'Livrée le : ${_date(livraison['livree_le'])}',
                            ),
                            trailing: widget.role == 'PROPRIETAIRE'
                                ? IconButton(
                                    tooltip: 'Supprimer l’historique',
                                    onPressed: () =>
                                        _supprimerHistorique(livraison),
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      color: Colors.red,
                                    ),
                                  )
                                : null,
                          ),
                        ),
                    ],
                  ],
                ],
              ),
            ),
    );
  }

  Widget _carteLivraison(Map<String, dynamic> livraison) {
    final statut = livraison['statut']?.toString() ?? '';
    final lignes = List<Map<String, dynamic>>.from(
      livraison['lignes'] as List? ?? const [],
    );
    final commandeId = livraison['commande_id'].toString();
    final accepteeLe = DateTime.tryParse(
      livraison['acceptee_le']?.toString() ??
          livraison['affectee_le']?.toString() ??
          '',
    );
    final frais = (livraison['frais_livraison'] as num?)?.toInt() ?? 0;
    return Card(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: LigneCopiable(
                    valeur: livraison['reference']?.toString(),
                    libelle: 'la référence',
                    enfant: Text(
                      '${livraison['reference']} · ${livraison['client']}',
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
                Builder(
                  builder: (context) {
                    final retraitAVerifier =
                        statut == 'EN_COURS' &&
                        livraison['livrer_avant'] == null;
                    final couleur = retraitAVerifier
                        ? Colors.amber.shade800
                        : switch (statut) {
                            'EN_COURS' => Colors.red.shade700,
                            'A_ACCEPTER' => Colors.amber.shade800,
                            'RETOUR_A_CONFIRMER' => Colors.orange.shade800,
                            'LIVREE' => Colors.green.shade700,
                            'NON_LIVREE' => Colors.red.shade900,
                            _ => Colors.grey.shade700,
                          };
                    return Chip(
                      backgroundColor: couleur.withValues(alpha: 0.12),
                      side: BorderSide(color: couleur),
                      label: Text(
                        retraitAVerifier
                            ? 'Retrait à vérifier'
                            : _statut(statut),
                        style: TextStyle(
                          color: couleur,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
            Text('Adresse : ${livraison['adresse_livraison'] ?? '—'}'),
            if ((livraison['client_telephone'] ?? '').toString().isNotEmpty)
              Text('Téléphone : ${livraison['client_telephone']}'),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Frais de livraison : ${_montant(frais)} FCFA',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
            if (statut == 'A_ACCEPTER')
              Text('À accepter avant : ${_date(livraison['accepter_avant'])}'),
            if (statut == 'EN_COURS' && livraison['livrer_avant'] != null)
              Text('À livrer avant : ${_date(livraison['livrer_avant'])}'),
            if (statut == 'EN_COURS' && livraison['livrer_avant'] == null)
              Text(
                accepteeLe == null
                    ? 'Retrait à vérifier à la boutique avant de partir.'
                    : 'Retrait à confirmer avant : ${_date(accepteeLe.add(const Duration(hours: 2)))}',
              ),
            if (statut == 'RETOUR_A_CONFIRMER')
              const Text(
                'Rapportez les articles à la boutique pour confirmation du retour par le propriétaire.',
              ),
            const Divider(),
            OutlinedButton.icon(
              onPressed: () => showDialog<void>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('Articles de la commande'),
                  content: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final ligne in lignes)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                ArticleImage(
                                  chemin: ligne['image_url']?.toString(),
                                  code: ligne['code']?.toString(),
                                  taille: 72,
                                  ouvrirGalerie: false,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    '${ligne['produit']} · ${ligne['quantite']} ×',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('FERMER'),
                    ),
                  ],
                ),
              ),
              icon: const Icon(Icons.list_alt),
              label: const Text('Voir les articles'),
            ),
            if (statut == 'A_ACCEPTER')
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _action(
                    () => Supa.accepterLivraisonCommandeVente(commandeId),
                    'Livraison acceptée. Scannez les articles à la boutique.',
                  ),
                  icon: const Icon(Icons.check),
                  label: const Text('ACCEPTER LA LIVRAISON'),
                ),
              ),
            if (statut == 'EN_COURS') ...[
              if (livraison['livrer_avant'] == null &&
                  scannerCodeBarresDisponible)
                FilledButton.icon(
                  onPressed: () async {
                    await Navigator.push<void>(
                      context,
                      MaterialPageRoute(
                        builder: (_) =>
                            RetraitLivraisonPage(commandeId: commandeId),
                      ),
                    );
                    if (mounted) await _charger(silencieux: true);
                  },
                  icon: const Icon(Icons.qr_code_scanner),
                  label: const Text('SCANNER LE RETRAIT'),
                ),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: livraison['livrer_avant'] == null
                      ? null
                      : () => _action(
                          () => Supa.terminerLivraisonCommandeVente(
                            commandeId: commandeId,
                            livree: true,
                          ),
                          'Livraison enregistrée. La vente peut maintenant être finalisée.',
                        ),
                  icon: const Icon(Icons.task_alt),
                  label: const Text('MARQUER COMME LIVRÉE'),
                ),
              ),
              if (livraison['livrer_avant'] != null)
                OutlinedButton.icon(
                  onPressed: () => _marquerNonLivree(livraison),
                  icon: const Icon(Icons.report_outlined),
                  label: const Text('NON LIVRÉE'),
                ),
              OutlinedButton.icon(
                onPressed: () => _rejeter(livraison),
                icon: const Icon(Icons.undo),
                label: const Text('REJETER LA LIVRAISON'),
              ),
            ],
            if (statut == 'NON_LIVREE' &&
                (livraison['motif_non_livree'] ?? '').toString().isNotEmpty)
              Text('Motif : ${livraison['motif_non_livree']}'),
          ],
        ),
      ),
    );
  }
}
