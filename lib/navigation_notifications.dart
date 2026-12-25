import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'commandes_vente.dart';
import 'commandes_fournisseur.dart';
import 'demandes_publicitaires.dart';
import 'approvisionnement.dart';
import 'livreur.dart';
import 'messages_erreur.dart';
import 'notification_service.dart';
import 'push_service.dart';
import 'notifications_employes.dart';
import 'notifications_demandes_code_barres.dart';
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
  final _demandesSignalees = <String>{};
  final _publicitesSignalees = <String>{};
  Timer? _timerDemandes;
  bool _synchronisationDemandesEnCours = false;
  bool _synchronisationPublicitesEnCours = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _gestionnaire = (payload) => unawaited(_ouvrir(payload));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        NotificationService.definirGestionnaire(_gestionnaire);
        unawaited(_activerEtSynchroniser());
      }
    });
    _timerDemandes = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(_synchroniserDemandesCodeBarres());
      unawaited(_synchroniserDemandesPublicitaires());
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

  Future<void> _activerEtSynchroniser() async {
    await _activerPush();
    if (mounted) {
      await Future.wait([
        _synchroniserDemandesCodeBarres(),
        _synchroniserDemandesPublicitaires(),
      ]);
    }
  }

  Future<void> _synchroniserDemandesPublicitaires() async {
    if (_synchronisationPublicitesEnCours) return;
    final mobile =
        !kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS);
    if (mobile) return;
    _synchronisationPublicitesEnCours = true;
    try {
      final notifications = await Supa.getNotificationsDemandesPublicitaires(
        nonLues: true,
      );
      if (!mounted) return;
      final nouvelles = notifications
          .where((n) => !_publicitesSignalees.contains(n['id']))
          .toList();
      if (nouvelles.isNotEmpty) {
        _publicitesSignalees.addAll(nouvelles.map((n) => n['id'] as String));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('${nouvelles.length} nouvelle(s) demande(s) client.'),
            action: SnackBarAction(
              label: 'VOIR',
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) =>
                      const NotificationsDemandesPublicitairesPage(),
                ),
              ),
            ),
          ),
        );
      }
    } catch (error) {
      debugPrint('Échec de synchronisation des demandes clients : $error');
    } finally {
      _synchronisationPublicitesEnCours = false;
    }
  }

  Future<void> _synchroniserDemandesCodeBarres() async {
    if (_synchronisationDemandesEnCours) return;
    _synchronisationDemandesEnCours = true;
    try {
      final notifications = await Supa.getNotificationsDemandesCodeBarres(
        nonLues: true,
      );
      if (!mounted) return;
      final mobile =
          !kIsWeb &&
          (defaultTargetPlatform == TargetPlatform.android ||
              defaultTargetPlatform == TargetPlatform.iOS);
      if (!mobile) {
        final nouvelles = notifications
            .where(
              (n) =>
                  n['lue_le'] == null && !_demandesSignalees.contains(n['id']),
            )
            .toList();
        if (nouvelles.isNotEmpty) {
          _demandesSignalees.addAll(nouvelles.map((n) => n['id'] as String));
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${nouvelles.length} demande(s) de code-barres non lue(s).',
              ),
              action: SnackBarAction(
                label: 'VOIR',
                onPressed: () => Navigator.of(context).push<void>(
                  MaterialPageRoute(
                    builder: (_) =>
                        NotificationsDemandesCodeBarresPage(role: widget.role),
                  ),
                ),
              ),
            ),
          );
        }
        return;
      }
      for (final notification in notifications) {
        if (!mounted) return;
        if (notification['notifie_le'] != null ||
            notification['lue_le'] != null) {
          continue;
        }
        final id = notification['id'] as String;
        if (await PushService.estCouvert(id, 'demande_code_barres')) continue;
        await NotificationService.afficher(
          id: id.hashCode,
          tag: id,
          titre: 'Demande de code-barres',
          message:
              '${notification['demandeur_nom']} · ${notification['produit']}',
          payload: jsonEncode({'type': 'demande_code_barres', 'id': id}),
        );
        await Supa.marquerNotificationDemandeCodeBarres(id, lue: false);
      }
    } catch (error) {
      debugPrint(
        'Échec de synchronisation des demandes de code-barres : $error',
      );
    } finally {
      _synchronisationDemandesEnCours = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_activerEtSynchroniser());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timerDemandes?.cancel();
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
      } else if (type == 'demande_code_barres') {
        destination = NotificationsDemandesCodeBarresPage(
          role: widget.role,
          notificationInitialeId: id,
        );
      } else if (type == 'demande_publicite') {
        final notification = await Supa.client
            .from('notifications_demandes_publicitaires')
            .select('demande_id')
            .eq('id', id)
            .maybeSingle();
        if (notification == null || notification['demande_id'] is! String) {
          throw StateError('Notification introuvable ou inaccessible.');
        }
        await Supa.lireNotificationDemandePublicitaire(id);
        destination = DemandePublicitairePage(
          demandeId: notification['demande_id'] as String,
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
