import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'commandes_vente.dart';
import 'commandes_fournisseur.dart';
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

  bool _accesBonPartage(Map<String, dynamic> bon) =>
      widget.role == 'PROPRIETAIRE' ||
      (widget.role == 'GESTIONNAIRE' &&
          (bon.containsKey('paye_localement')
              ? bon['paye_localement'] == true
              : bon['payee'] == true) &&
          bon['reception_gestionnaire_autorisee'] == true);

  Widget _pageBonPartage(
    Map<String, dynamic> bon,
    List<Map<String, dynamic>> bons,
  ) {
    final id = bon['id'].toString();
    return ReceptionCommandePage(
      commande: bon,
      role: widget.role,
      lectureSeule: true,
      consultation: true,
      sousBons: bons
          .where((b) => b['bon_principal_id']?.toString() == id)
          .toList(),
      ouvrirSousBon: (sousBon) async {
        if (!_accesBonPartage(sousBon)) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text('Accès non autorisé à ce sous-bon.'),
              ),
            );
          }
          return;
        }
        await Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => _pageBonPartage(sousBon, bons)),
        );
      },
    );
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
      if (type == 'simulation_partagee') {
        if (widget.role != 'PROPRIETAIRE') {
          throw StateError('Accès non autorisé à cette simulation.');
        }
        final simulations = await Supa.getSimulationsObjectif();
        if (!simulations.any((s) => s['id']?.toString() == id)) {
          throw StateError('Simulation introuvable ou inaccessible.');
        }
        destination = SimulationObjectifPage(simulationInitialeId: id);
      } else if (type == 'bonFournisseur_partagee') {
        if (!const {'PROPRIETAIRE', 'GESTIONNAIRE'}.contains(widget.role)) {
          throw StateError('Accès non autorisé à ce bon.');
        }
        final bons = await Supa.getCommandesFournisseurs();
        final bon = bons.where((b) => b['id']?.toString() == id).firstOrNull;
        if (bon == null || !_accesBonPartage(bon)) {
          throw StateError('Bon introuvable ou accès non autorisé.');
        }
        destination = _pageBonPartage(bon, bons);
      } else if (type == 'commande_partagee') {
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
                : 'Impossible d’ouvrir ${type?.endsWith('_partagee') == true ? 'le lien' : 'la notification'} : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
