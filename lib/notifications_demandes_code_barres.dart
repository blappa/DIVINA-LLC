import 'dart:async';

import 'package:flutter/material.dart';

import 'articles_stock.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

class NotificationsDemandesCodeBarresPage extends StatefulWidget {
  const NotificationsDemandesCodeBarresPage({
    super.key,
    required this.role,
    this.notificationInitialeId,
  });

  final String role;
  final String? notificationInitialeId;

  @override
  State<NotificationsDemandesCodeBarresPage> createState() =>
      _NotificationsDemandesCodeBarresPageState();
}

class _NotificationsDemandesCodeBarresPageState
    extends State<NotificationsDemandesCodeBarresPage> {
  List<Map<String, dynamic>> _notifications = [];
  bool _chargement = true;
  String? _erreur;
  String? _lectureEnCours;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      var notifications = await Supa.getNotificationsDemandesCodeBarres();
      final id = widget.notificationInitialeId;
      if (id != null) {
        notifications = notifications.where((n) => n['id'] == id).toList();
        if (notifications.isEmpty) {
          throw StateError('Notification introuvable ou inaccessible.');
        }
        await Supa.marquerNotificationDemandeCodeBarres(id, lue: true);
        if (notifications.single['doit_confirmer'] != true) {
          notifications.single['lue_le'] = DateTime.now().toIso8601String();
        }
        if (mounted && widget.role == 'ADMINISTRATEUR') {
          unawaited(_ouvrirArticle(notifications.single));
        }
      }
      if (!mounted) return;
      setState(() => _notifications = notifications);
    } catch (error) {
      if (!mounted) return;
      setState(() => _erreur = texteErreur(error));
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  Future<void> _ouvrir(Map<String, dynamic> notification) async {
    final id = notification['id'] as String;
    setState(() => _lectureEnCours = id);
    try {
      await Supa.marquerNotificationDemandeCodeBarres(id, lue: true);
      if (!mounted) return;
      if (notification['doit_confirmer'] != true) {
        setState(
          () => notification['lue_le'] = DateTime.now().toIso8601String(),
        );
      }
      if (widget.role == 'ADMINISTRATEUR') {
        await _ouvrirArticle(notification);
        if (mounted) await _charger();
        return;
      }
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Demande de code-barres'),
          content: Text(
            '${notification['demandeur_nom']} a demandé un nouveau '
            'code-barres pour ${notification['produit']}.\n'
            'Ancien code : ${notification['ancien_code']}\n'
            'Statut : ${_libelleStatut(notification['statut'] as String)}'
            '${notification['nouveau_code'] == null ? '' : '\nNouveau code : ${notification['nouveau_code']}'}',
          ),
          actions: [
            if (notification['doit_confirmer'] == true)
              TextButton(
                onPressed: () async {
                  try {
                    await Supa.confirmerDecisionCodeBarres(
                      notification['demande_id'] as String,
                    );
                    if (!mounted || !context.mounted) return;
                    setState(() {
                      notification['doit_confirmer'] = false;
                      notification['lue_le'] = DateTime.now().toIso8601String();
                    });
                    Navigator.of(context).pop();
                  } catch (error) {
                    if (!mounted) return;
                    ScaffoldMessenger.of(this.context).showSnackBar(
                      SnackBar(
                        content: Text(
                          'Impossible de confirmer la décision : '
                          '${texteErreur(error)}',
                        ),
                      ),
                    );
                  }
                },
                child: const Text('CONFIRMER LA DÉCISION'),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('FERMER'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’ouvrir la notification : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _lectureEnCours = null);
    }
  }

  Future<void> _ouvrirArticle(Map<String, dynamic> notification) =>
      Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => ArticlesStockPage(
            role: 'ADMINISTRATEUR',
            codeInitial: notification['article_code'] as String,
          ),
        ),
      );

  String _libelleStatut(String statut) => switch (statut) {
    'A_VALIDER' => 'En attente',
    'VALIDEE' => 'Validée',
    'REFUSEE' => 'Refusée',
    _ => 'Statut inconnu : $statut',
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Demandes de code-barres')),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Notifications indisponibles : $_erreur'),
                  TextButton(
                    onPressed: _charger,
                    child: const Text('RÉESSAYER'),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _charger,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_notifications.isEmpty)
                    const ListTile(
                      title: Text('Aucune demande de code-barres.'),
                    ),
                  for (final notification in _notifications)
                    Card(
                      child: ListTile(
                        leading: Icon(
                          notification['lue_le'] == null
                              ? Icons.notifications_active_outlined
                              : Icons.notifications_none,
                        ),
                        title: Text(notification['produit'] as String),
                        subtitle: Text(
                          '${notification['demandeur_nom']} · '
                          '${_libelleStatut(notification['statut'] as String)}',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: _lectureEnCours == null
                            ? () => _ouvrir(notification)
                            : null,
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}
