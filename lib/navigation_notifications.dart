import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'commandes_vente.dart';
import 'approvisionnement.dart';
import 'livreur.dart';
import 'messages_erreur.dart';
import 'notification_service.dart';
import 'push_service.dart';
import 'notifications_employes.dart';
import 'reimpression_etiquettes.dart';
import 'simulation_objectif.dart';
import 'supabase_service.dart';
import 'ventes_jour.dart';

class NavigationNotifications extends StatefulWidget {
  const NavigationNotifications({
    super.key,
    required this.role,
    required this.child,
  });

  final String role;
  final Widget child;

  @override
  State<NavigationNotifications> createState() =>
      _NavigationNotificationsState();
}

class _NavigationNotificationsState extends State<NavigationNotifications>
    with WidgetsBindingObserver {
  late final void Function(String) _gestionnaire;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _gestionnaire = (payload) => unawaited(_ouvrir(payload));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        NotificationService.definirGestionnaire(_gestionnaire);
        unawaited(_activerPush());
      }
    });
  }

  void _signalerErreurPush(Object error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Notifications push indisponibles : ${texteErreur(error)}',
        ),
      ),
    );
  }

  Future<void> _activerPush() async {
    try {
      await PushService.activer(_signalerErreurPush);
    } catch (error) {
      _signalerErreurPush(error);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_activerPush());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NotificationService.retirerGestionnaire(_gestionnaire);
    super.dispose();
  }

  Future<void> _ouvrir(String payload) async {
    String? type;
    try {
      var donnees = jsonDecode(payload);
      if (donnees is Map &&
          donnees['type'] == 'push' &&
          donnees['id'] is String &&
          (donnees['id'] as String).isNotEmpty) {
        donnees = await Supa.client.rpc(
          'resoudre_notification_push',
          params: {'p_id': donnees['id']},
        );
      }
      if (donnees is! Map ||
          donnees['type'] is! String ||
          donnees['id'] is! String ||
          (donnees['id'] as String).isEmpty) {
        throw const FormatException('Notification sans élément associé.');
      }
      type = donnees['type'] as String;
      final id = donnees['id'] as String;
      Widget destination;
      if (type == 'commande_partagee') {
        if (!const {
          'PROPRIETAIRE',
          'GESTIONNAIRE',
          'VENDEUR',
        }.contains(widget.role)) {
          throw StateError('Accès non autorisé à cette commande.');
        }
        final commande = await Supa.getCommandeVente(id);
        destination = DetailCommandeVentePage(
          commande: commande,
          role: widget.role,
        );
      } else if (type == 'commande' ||
          (type == 'livraison' && widget.role != 'LIVREUR')) {
        final commande = await Supa.getCommandeVente(id);
        destination = DetailCommandeVentePage(
          commande: commande,
          role: widget.role,
        );
      } else if (type == 'livraison') {
        destination = LivreurPage(commandeInitialeId: id);
      } else if (type == 'reimpression') {
        destination = ReimpressionEtiquettesPage(
          role: widget.role,
          demandeInitialeId: id,
        );
      } else if (type == 'code_barres') {
        destination = NotificationsEmployePage(
          role: widget.role,
          notificationInitialeId: id,
        );
      } else if (type == 'depense' || type == 'depense_partagee') {
        if (type == 'depense_partagee' &&
            !const {
              'PROPRIETAIRE',
              'GESTIONNAIRE',
              'VENDEUR',
            }.contains(widget.role)) {
          throw StateError('Accès non autorisé à cette dépense.');
        }
        destination = DepensesJourPage(
          role: widget.role,
          depenseInitialeId: id,
        );
      } else if (type == 'approvisionnement') {
        if (widget.role != 'PROPRIETAIRE' && widget.role != 'GESTIONNAIRE') {
          throw StateError('Profil non autorisé pour cette demande.');
        }
        destination = ApprovisionnementPage(
          role: widget.role == 'PROPRIETAIRE' ? 'Propriétaire' : 'Gestionnaire',
          demandeInitialeId: id,
        );
      } else if (type == 'objectif') {
        final simulations = await Supa.getSimulationsObjectif();
        final correspondances = simulations
            .where((s) => s['objectif_id']?.toString() == id)
            .toList();
        if (correspondances.length != 1) {
          throw StateError('Simulation associée introuvable ou ambiguë.');
        }
        destination = SimulationObjectifPage(
          simulationInitialeId: correspondances.single['id'].toString(),
        );
      } else {
        throw const FormatException('Type de notification non pris en charge.');
      }
      if (!mounted) return;
      await Navigator.of(
        context,
      ).push<Object?>(MaterialPageRoute(builder: (_) => destination));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            type == 'commande_partagee' && error is StateError
                ? 'Commande introuvable ou accès non autorisé.'
                : type == 'depense_partagee' && error is StateError
                ? 'Dépense introuvable ou accès non autorisé.'
                : 'Impossible d’ouvrir ${type == 'commande_partagee' || type == 'depense_partagee' ? 'le lien' : 'la notification'} : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
