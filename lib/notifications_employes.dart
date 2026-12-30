import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'messages_erreur.dart';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'app.dart';
import 'cadre_liste_vide.dart';
import 'etiquettes_pdf.dart';
import 'notification_service.dart';
import 'notifications_demandes_code_barres.dart';
import 'push_service.dart';
import 'police_pdf.dart';
import 'supabase_service.dart';

Future<void> notifierNouveauxCodesBarres() async {
  final employe = await Supa.getEmployeConnecte();
  if (employe == null ||
      !(await Supa.accesModulesAlertes(employe.role)).commerce) {
    return;
  }
  {
    final demandes = await Supa.getDemandesReimpressionEtiquette();
    final lots = <String, List<Map<String, dynamic>>>{};
    for (final demande in demandes.where(
      (demande) =>
          demande['destinataire_id']?.toString() == employe.id &&
          demande['statut'] == 'A_IMPRIMER',
    )) {
      final id = demande['lot_id']?.toString() ?? demande['id'].toString();
      lots.putIfAbsent(id, () => []).add(demande);
    }
    for (final lot in lots.entries) {
      final nonNotifiees = lot.value
          .where((demande) => demande['notifie_le'] == null)
          .toList();
      if (nonNotifiees.isEmpty ||
          await PushService.estCouvert(lot.key, 'reimpression')) {
        continue;
      }
      final message = nonNotifiees.length == 1
          ? '${nonNotifiees.single['produit']} · code-barres ${nonNotifiees.single['code']} à imprimer.'
          : '${nonNotifiees.length} articles à imprimer dans le lot.';
      await NotificationService.afficher(
        id: lot.key.hashCode,
        tag: lot.key,
        titre: 'Étiquette à réimprimer',
        message: message,
        payload: jsonEncode({'type': 'reimpression', 'id': lot.key}),
      );
      for (final demande in nonNotifiees) {
        await Supa.marquerNotificationReimpression(demande['id'].toString());
      }
    }
  }

  final approvisionnements = await Supa.getNotificationsApprovisionnement();
  for (final notification in approvisionnements) {
    if (await PushService.estCouvert(
      notification['id'].toString(),
      'approvisionnement',
    )) {
      continue;
    }
    await NotificationService.afficher(
      id: notification['id'].toString().hashCode,
      tag: notification['id'].toString(),
      titre: 'Demande de réapprovisionnement',
      message: notification['message'].toString(),
      payload: jsonEncode({
        'type': 'approvisionnement',
        'id': notification['demande_id'],
      }),
    );
    await Supa.marquerNotificationApprovisionnement(
      notification['id'].toString(),
    );
  }

  final notifications = await Supa.getNotificationsEmploye();
  for (final notification in notifications) {
    if (notification['notifie_le'] != null) continue;
    if (await PushService.estCouvert(
      notification['id'].toString(),
      'code_barres',
    )) {
      continue;
    }
    await NotificationService.afficher(
      id: notification['id'].toString().hashCode,
      tag: notification['id'].toString(),
      titre: 'Nouveau code-barres',
      message: notification['message'].toString(),
      payload: jsonEncode({'type': 'code_barres', 'id': notification['id']}),
    );
    await Supa.marquerNotificationEmploye(
      notification['id'].toString(),
      lue: false,
    );
  }

  final depenses = await Supa.getNotificationsDepenses();
  for (final notification in depenses) {
    if (await PushService.estCouvert(
      notification['id'].toString(),
      'depense',
    )) {
      continue;
    }
    final type = notification['type']?.toString();
    final titre = switch (type) {
      'DEPENSE_A_VALIDER_GESTIONNAIRE' ||
      'DEPENSE_A_VALIDER_PROPRIETAIRE' => 'Dépense à valider',
      'DEPENSE_VALIDEE' => 'Dépense validée',
      'DEPENSE_REFUSEE' => 'Dépense refusée',
      _ => 'Mise à jour d’une dépense',
    };
    await NotificationService.afficher(
      id: notification['id'].toString().hashCode,
      tag: notification['id'].toString(),
      titre: titre,
      message: notification['message'].toString(),
      payload: jsonEncode({
        'type': 'depense',
        'id': notification['depense_id'],
      }),
    );
    await Supa.marquerNotificationDepense(notification['id'].toString());
  }

  final commandes = await Supa.getNotificationsCommandesVenteNonNotifiees();
  for (final notification in commandes) {
    if (await PushService.estCouvert(
      notification['id'].toString(),
      'commande',
    )) {
      continue;
    }
    final type = notification['type'].toString();
    final titre = switch (type) {
      'COMMANDE_A_VALIDER' ||
      'RETOUR_A_VALIDER' ||
      'CONTACT_CLIENT_A_VALIDER' => 'Action propriétaire requise',
      'RETOUR_TERMINE' => 'Vente annulée',
      _ => 'Mise à jour de commande',
    };
    await NotificationService.afficher(
      id: notification['id'].toString().hashCode,
      tag: notification['id'].toString(),
      titre: titre,
      message: notification['message'].toString(),
      payload: jsonEncode({
        'type': 'commande',
        'id': notification['commande_vente_id'],
      }),
    );
    await Supa.marquerNotificationCommandeVente(notification['id'].toString());
  }

  final livraisons = await Supa.getNotificationsLivraisons();
  for (final notification in livraisons) {
    if (await PushService.estCouvert(
      notification['id'].toString(),
      'livraison',
    )) {
      continue;
    }
    await NotificationService.afficher(
      id: notification['id'].toString().hashCode,
      tag: notification['id'].toString(),
      titre: 'Mise à jour de livraison',
      message: notification['message'].toString(),
      payload: jsonEncode({
        'type': 'livraison',
        'id': notification['commande_id'],
      }),
    );
    await Supa.marquerNotificationLivraison(notification['id'].toString());
  }
}

Future<void> verifierNotificationsTelephone() async {
  try {
    await notifierNouveauxCodesBarres();
  } catch (error) {
    debugPrint('Échec de synchronisation des notifications : $error');
  }
  try {
    final employe = await Supa.getEmployeConnecte();
    if (employe == null ||
        !(await Supa.accesModulesAlertes(employe.role)).immobilier) {
      return;
    }
    for (final action in await Supa.getNotificationsActionsImmobilier()) {
      final id = action['id'].toString();
      final retard = action['type_notification'] == 'RETARD_PAIEMENT';
      final type = retard
          ? 'immobilier_locataire'
          : action['type_notification'] == 'RECU' ||
                action['titre'] == 'Reçu à valider'
          ? 'immobilier_recu'
          : 'immobilier_action';
      final idDestination = retard
          ? action['locataire_id']?.toString() ?? ''
          : action['action_id'].toString();
      if (!await PushService.estCouvert(id, type)) {
        await NotificationService.afficher(
          id: id.hashCode,
          tag: 'immobilier-action-$id',
          titre: action['titre']?.toString() ?? 'Action immobilière',
          message: action['message']?.toString() ?? '',
          payload: jsonEncode({'type': type, 'id': idDestination}),
        );
        await Supa.marquerActionImmobilierNotifiee(id);
      }
    }
  } catch (error) {
    debugPrint('Échec des notifications immobilières : $error');
  }
}

class NotificationsEmployePage extends StatefulWidget {
  const NotificationsEmployePage({
    super.key,
    required this.role,
    this.notificationInitialeId,
  });

  final String role;
  final String? notificationInitialeId;

  @override
  State<NotificationsEmployePage> createState() =>
      _NotificationsEmployePageState();
}

class _NotificationsEmployePageState extends State<NotificationsEmployePage> {
  List<Map<String, dynamic>> _notifications = [];
  bool _chargement = true;
  String? _erreur;
  String? _impressionEnCours;
  static final Set<String> _impressionsAConfirmer = {};
  bool get _proprietaire => widget.role == 'PROPRIETAIRE';

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      for (final id in _impressionsAConfirmer.toList()) {
        try {
          await Supa.marquerNotificationEmploye(id, lue: true);
          _impressionsAConfirmer.remove(id);
        } catch (error) {
          debugPrint('Confirmation d’impression différée : $error');
        }
      }
      var notifications = await Supa.getNotificationsEmploye();
      if (widget.notificationInitialeId != null) {
        notifications = notifications
            .where((n) => n['id'].toString() == widget.notificationInitialeId)
            .toList();
        if (notifications.isEmpty) {
          throw StateError('Notification introuvable ou inaccessible.');
        }
      }
      if (!mounted) return;
      setState(() {
        _notifications = notifications;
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

  Future<Uint8List> _genererEtiquette(
    String produit,
    String code,
    PdfPageFormat? format,
  ) async {
    final police = format == null ? null : await chargerPolicePdf();
    final document = pw.Document(
      theme: police == null
          ? null
          : pw.ThemeData.withFont(base: police, bold: police),
    );
    document.addPage(pageCodeBarres(produit, code, format));
    return document.save();
  }

  Future<void> _imprimer(Map<String, dynamic> notification) async {
    final id = notification['id'].toString();
    setState(() => _impressionEnCours = id);
    try {
      final format = await chargerFormatEtiquettes();
      final pdf = await _genererEtiquette(
        notification['produit'].toString(),
        notification['nouveau_code'].toString(),
        format,
      );
      final imprime = await Printing.layoutPdf(
        name: 'etiquette-${notification['nouveau_code']}.pdf',
        format: format ?? PdfPageFormat.a4,
        forceCustomPrintPaper: format != null,
        onLayout: (_) async => pdf,
      );
      if (!imprime) return;
      _impressionsAConfirmer.add(id);
      final confirme = await _confirmerImpression(id);
      if (!mounted) return;
      if (!confirme) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Étiquette imprimée, mais la confirmation n’a pas pu être '
              'enregistrée (connexion indisponible). Tirez pour actualiser '
              'quand la connexion est rétablie.',
            ),
          ),
        );
        return;
      }
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’imprimer l’étiquette : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _impressionEnCours = null);
    }
  }

  Future<bool> _confirmerImpression(String id) async {
    for (var tentative = 0; tentative < 3; tentative++) {
      try {
        await Supa.marquerNotificationEmploye(id, lue: true);
        _impressionsAConfirmer.remove(id);
        return true;
      } catch (error) {
        debugPrint('Échec de confirmation de l’impression : $error');
        await Future<void>.delayed(Duration(seconds: tentative + 1));
      }
    }
    return false;
  }

  Future<void> _supprimer(Map<String, dynamic> notification) async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer l’étiquette'),
        content: const Text(
          'Cette demande sera supprimée définitivement du système.',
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
    try {
      await Supa.supprimerNotificationEmploye(notification['id'].toString());
      if (!mounted) return;
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer l’étiquette : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: fond,
    appBar: AppBar(title: Text('ÉTIQUETTES À IMPRIMER · ${widget.role}')),
    body: _chargement
        ? const Center(child: CircularProgressIndicator())
        : _erreur != null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Impossible de charger les notifications : $_erreur'),
                const SizedBox(height: 12),
                FilledButton(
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
                ListTile(
                  leading: const Icon(Icons.notifications_outlined),
                  title: const Text('Demandes de code-barres'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push<void>(
                    MaterialPageRoute(
                      builder: (_) => NotificationsDemandesCodeBarresPage(
                        role: widget.role,
                      ),
                    ),
                  ),
                ),
                if (_notifications.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 16),
                    child: CadreListeVide(
                      'Aucune nouvelle étiquette à imprimer.',
                    ),
                  ),
                for (final notification in _notifications)
                  Card(
                    child: ListTile(
                      title: Text(
                        notification['message'].toString(),
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text(
                        'Ancien code : ${notification['ancien_code']}\n'
                        'Nouveau code : ${notification['nouveau_code']}'
                        '${notification['imprime_le'] == null && !_impressionsAConfirmer.contains(notification['id'].toString()) ? '' : '\nStatut : imprimé'}',
                      ),
                      isThreeLine: true,
                      trailing:
                          notification['imprime_le'] != null ||
                              _impressionsAConfirmer.contains(
                                notification['id'].toString(),
                              )
                          ? (_proprietaire
                                ? IconButton(
                                    tooltip: 'Supprimer du système',
                                    onPressed: () => _supprimer(notification),
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      color: Colors.red,
                                    ),
                                  )
                                : const Icon(
                                    Icons.check_circle,
                                    color: Colors.green,
                                  ))
                          : IconButton(
                              tooltip: 'Imprimer l’étiquette',
                              onPressed: _impressionEnCours == null
                                  ? () => _imprimer(notification)
                                  : null,
                              icon:
                                  _impressionEnCours ==
                                      notification['id'].toString()
                                  ? const CircularProgressIndicator()
                                  : const Icon(Icons.print),
                            ),
                    ),
                  ),
              ],
            ),
          ),
  );
}
