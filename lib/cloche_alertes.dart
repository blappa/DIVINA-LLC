import 'dart:async';

import 'package:flutter/material.dart';

import 'articles_stock.dart';
import 'messages_erreur.dart';
import 'notifications_demandes_code_barres.dart';
import 'supabase_service.dart';

/// Cloche de la barre de profil : demandes de code-barres non lues.
class ClocheAlertes extends StatefulWidget {
  const ClocheAlertes({super.key, required this.role});

  final String role;

  @override
  State<ClocheAlertes> createState() => _ClocheAlertesState();
}

class _ClocheAlertesState extends State<ClocheAlertes> {
  List<Map<String, dynamic>> _notifications = [];
  Timer? _timer;
  bool _erreur = false;

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
    _timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_charger()),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _charger() async {
    try {
      final notifications = await Supa.getNotificationsDemandesCodeBarres();
      if (!mounted) return;
      setState(() {
        _notifications = notifications;
        _erreur = false;
      });
    } catch (error) {
      debugPrint('Alertes indisponibles : $error');
      if (mounted) setState(() => _erreur = true);
    }
  }

  List<Map<String, dynamic>> get _nonLues =>
      _notifications.where((n) => n['lue_le'] == null).toList();

  String _statut(Object? statut) => switch (statut) {
    'A_VALIDER' => 'en attente',
    'VALIDEE' => 'validée ✅',
    'REFUSEE' => 'rejetée ❌',
    _ => '$statut',
  };

  Future<void> _ouvrir(Map<String, dynamic>? notification) async {
    final navigator = Navigator.of(context);
    try {
      if (notification != null) {
        await Supa.marquerNotificationDemandeCodeBarres(
          notification['id'] as String,
          lue: true,
        );
      }
      if (!mounted) return;
      final avecArticles = const {
        'ADMINISTRATEUR',
        'PROPRIETAIRE',
        'GESTIONNAIRE',
      }.contains(widget.role);
      await navigator.push<void>(
        MaterialPageRoute<void>(
          builder: (_) => notification != null && avecArticles
              ? ArticlesStockPage(
                  role: widget.role,
                  codeInitial: notification['article_code'] as String,
                )
              : NotificationsDemandesCodeBarresPage(role: widget.role),
        ),
      );
      if (mounted) await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ouverture impossible : ${texteErreur(error)}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final nombre = _nonLues.length;
    return PopupMenuButton<String>(
      tooltip: 'Alertes',
      position: PopupMenuPosition.under,
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 360),
      onOpened: () => unawaited(_charger()),
      onSelected: (id) => unawaited(
        _ouvrir(_notifications.where((n) => n['id'] == id).firstOrNull),
      ),
      icon: Badge(
        isLabelVisible: _erreur || nombre > 0,
        backgroundColor: Colors.amber,
        textColor: Colors.black,
        label: Text(_erreur ? '!' : '$nombre'),
        child: const Icon(Icons.notifications_outlined),
      ),
      itemBuilder: (context) => [
        if (_nonLues.isEmpty)
          const PopupMenuItem<String>(
            enabled: false,
            child: Text('Aucune nouvelle alerte'),
          ),
        for (final notification in _nonLues.take(10))
          PopupMenuItem<String>(
            value: notification['id'] as String,
            child: ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.qr_code_2),
              title: Text(
                notification['produit']?.toString() ?? 'Article',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                'Code-barres · ${notification['demandeur_nom']} · '
                '${_statut(notification['statut'])}',
              ),
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: '',
          child: Text('Voir toutes les demandes'),
        ),
      ],
    );
  }
}
