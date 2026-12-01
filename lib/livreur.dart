import 'dart:async';

import 'package:flutter/material.dart';

import 'app.dart';
import 'notification_service.dart';
import 'supabase_service.dart';

class LivreurPage extends StatefulWidget {
  const LivreurPage({super.key, this.role = 'LIVREUR'});

  final String role;

  @override
  State<LivreurPage> createState() => _LivreurPageState();
}

class _LivreurPageState extends State<LivreurPage> {
  Timer? _timer;
  List<Map<String, dynamic>> _livraisons = [];
  List<Map<String, dynamic>> _historique = [];
  bool _chargement = true;
  bool _actualisationEnCours = false;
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
    super.dispose();
  }

  Future<void> _charger({bool silencieux = false}) async {
    if (_actualisationEnCours) return;
    _actualisationEnCours = true;
    try {
      List<Map<String, dynamic>> livraisons = [];
      if (widget.role != 'PROPRIETAIRE') {
        final notifications = await Supa.getNotificationsLivraisons();
        for (final notification in notifications) {
          await NotificationService.afficher(
            id: notification['id'].toString().hashCode,
            titre: 'Livraison',
            message: notification['message'].toString(),
          );
          await Supa.marquerNotificationLivraison(notification['id'].toString());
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
        _erreur = error.toString();
        _chargement = false;
      });
      if (!silencieux) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Impossible de charger les livraisons : $error'),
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
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Action impossible : $error')));
    }
  }

  Future<void> _marquerNonLivree(Map<String, dynamic> livraison) async {
    final controller = TextEditingController();
    final motif = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Signaler une non-livraison'),
        content: TextField(
          controller: controller,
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
              if (controller.text.trim().isEmpty) return;
              Navigator.pop(dialogContext, controller.text.trim());
            },
            child: const Text('ENVOYER'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (motif == null || !mounted) return;
    await _action(
      () => Supa.terminerLivraisonCommandeVente(
        commandeId: livraison['commande_id'].toString(),
        livree: false,
        motif: motif,
      ),
      'Le propriétaire et le gestionnaire ont été avisés.',
    );
  }

  String _date(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return '—';
    final local = date.toLocal();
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

  Future<void> _supprimerHistorique(
    Map<String, dynamic> livraison,
  ) async {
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
    'LIVREE' => 'Livrée — à confirmer en magasin',
    'NON_LIVREE' => 'Non livrée',
    'EXPIREE' => 'Expirée',
    _ => statut,
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('LIVRAISONS'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            onPressed: _actualisationEnCours ? null : _charger,
            tooltip: 'Actualiser',
            icon: const Icon(Icons.refresh),
          ),
          IconButton(
            onPressed: () => fermerSession(context),
            tooltip: 'Déconnexion',
            icon: const Icon(Icons.logout),
          ),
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
                  const Card(
                    child: ListTile(
                      leading: Icon(Icons.local_shipping, color: bleuC),
                      title: Text(
                        'Livraison uniquement',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                      subtitle: Text(
                        'Acceptez une commande dans les 10 minutes, sinon l’offre expire. Après acceptation, vous avez 2 heures pour livrer.',
                      ),
                    ),
                  ),
                  if (_livraisons.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 72),
                      child: Text(
                        'Aucune livraison à accepter ou à livrer pour le moment.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  for (final livraison in _livraisons)
                    _carteLivraison(livraison),
                  if (_historique.isNotEmpty) ...[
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
                    for (final livraison in _historique)
                      Card(
                        margin: const EdgeInsets.only(bottom: 10),
                        child: ListTile(
                          leading: const CircleAvatar(
                            backgroundColor: vertC,
                            foregroundColor: Colors.white,
                            child: Icon(Icons.check),
                          ),
                          title: Text(
                            '${livraison['reference']}',
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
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
    final produits = (livraison['total'] as num?)?.toInt() ?? 0;
    final frais = (livraison['frais_livraison'] as num?)?.toInt() ?? 0;
    final total = produits + frais;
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
                  child: Text(
                    '${livraison['reference']} · ${livraison['client']}',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
                Chip(label: Text(_statut(statut))),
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
            Text(
              'Total de la commande : ${_montant(total)} FCFA',
              style: const TextStyle(
                color: bleuNuit,
                fontWeight: FontWeight.w900,
              ),
            ),
            if (statut == 'A_ACCEPTER')
              Text('À accepter avant : ${_date(livraison['accepter_avant'])}'),
            if (statut == 'EN_COURS')
              Text('À livrer avant : ${_date(livraison['livrer_avant'])}'),
            const Divider(),
            for (final ligne in lignes)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Text(
                  '${ligne['produit']} · ${ligne['quantite']} × ${ligne['code']}',
                ),
              ),
            if (statut == 'A_ACCEPTER')
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _action(
                    () => Supa.accepterLivraisonCommandeVente(commandeId),
                    'Livraison acceptée. Vous avez deux heures pour la terminer.',
                  ),
                  icon: const Icon(Icons.check),
                  label: const Text('ACCEPTER LA LIVRAISON'),
                ),
              ),
            if (statut == 'EN_COURS') ...[
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: () => _action(
                    () => Supa.terminerLivraisonCommandeVente(
                      commandeId: commandeId,
                      livree: true,
                    ),
                    'Livraison enregistrée. Le vendeur ou gestionnaire peut finaliser la vente.',
                  ),
                  icon: const Icon(Icons.task_alt),
                  label: const Text('MARQUER COMME LIVRÉE'),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _marquerNonLivree(livraison),
                icon: const Icon(Icons.report_outlined),
                label: const Text('NON LIVRÉE'),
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
