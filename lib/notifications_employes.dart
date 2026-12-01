import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'app.dart';
import 'notification_service.dart';
import 'supabase_service.dart';

Future<void> notifierNouveauxCodesBarres() async {
  final employe = await Supa.getEmployeConnecte();
  if (employe != null) {
    final demandes = await Supa.getDemandesReimpressionEtiquette();
    for (final demande in demandes) {
      if (demande['destinataire_id']?.toString() != employe.id ||
          demande['statut'] != 'A_IMPRIMER' ||
          demande['notifie_le'] != null) {
        continue;
      }
      await NotificationService.afficher(
        id: demande['id'].toString().hashCode,
        titre: 'Étiquette à réimprimer',
        message:
            '${demande['produit']} · code-barres ${demande['code']} à imprimer.',
      );
      await Supa.marquerNotificationReimpression(demande['id'].toString());
    }
  }

  final approvisionnements = await Supa.getNotificationsApprovisionnement();
  for (final notification in approvisionnements) {
    await NotificationService.afficher(
      id: notification['id'].toString().hashCode,
      titre: 'Demande de réapprovisionnement',
      message: notification['message'].toString(),
    );
    await Supa.marquerNotificationApprovisionnement(
      notification['id'].toString(),
    );
  }

  final notifications = await Supa.getNotificationsEmploye();
  for (final notification in notifications) {
    if (notification['notifie_le'] != null) continue;
    await NotificationService.afficher(
      id: notification['id'].toString().hashCode,
      titre: 'Nouveau code-barres',
      message: notification['message'].toString(),
    );
    await Supa.marquerNotificationEmploye(
      notification['id'].toString(),
      lue: false,
    );
  }

  final depenses = await Supa.getNotificationsDepenses();
  for (final notification in depenses) {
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
      titre: titre,
      message: notification['message'].toString(),
    );
    await Supa.marquerNotificationDepense(notification['id'].toString());
  }

  final commandes = await Supa.getNotificationsCommandesVenteNonNotifiees();
  for (final notification in commandes) {
    final type = notification['type'].toString();
    final titre = switch (type) {
      'COMMANDE_A_VALIDER' ||
      'RETOUR_A_VALIDER' => 'Action propriétaire requise',
      'RETOUR_TERMINE' => 'Vente annulée',
      _ => 'Mise à jour de commande',
    };
    await NotificationService.afficher(
      id: notification['id'].toString().hashCode,
      titre: titre,
      message: notification['message'].toString(),
    );
    await Supa.marquerNotificationCommandeVente(notification['id'].toString());
  }

  final livraisons = await Supa.getNotificationsLivraisons();
  for (final notification in livraisons) {
    await NotificationService.afficher(
      id: notification['id'].toString().hashCode,
      titre: 'Mise à jour de livraison',
      message: notification['message'].toString(),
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
}

class NotificationsEmployePage extends StatefulWidget {
  const NotificationsEmployePage({super.key, required this.role});

  final String role;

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
      final notifications = await Supa.getNotificationsEmploye();
      if (!mounted) return;
      setState(() {
        _notifications = notifications;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = error.toString();
        _chargement = false;
      });
    }
  }

  Future<Uint8List> _genererEtiquette(String produit, String code) async {
    final document = pw.Document();
    document.addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          60 * PdfPageFormat.mm,
          40 * PdfPageFormat.mm,
        ),
        build: (_) => pw.Center(
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: [
              pw.Text(
                produit,
                textAlign: pw.TextAlign.center,
                style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
              ),
              pw.SizedBox(height: 4),
              pw.BarcodeWidget(
                barcode: pw.Barcode.code128(),
                data: code,
                width: 48 * PdfPageFormat.mm,
                height: 18 * PdfPageFormat.mm,
              ),
              pw.Text(code),
            ],
          ),
        ),
      ),
    );
    return document.save();
  }

  Future<void> _imprimer(Map<String, dynamic> notification) async {
    final id = notification['id'].toString();
    setState(() => _impressionEnCours = id);
    try {
      final pdf = await _genererEtiquette(
        notification['produit'].toString(),
        notification['nouveau_code'].toString(),
      );
      final imprime = await Printing.layoutPdf(
        name: 'etiquette-${notification['nouveau_code']}.pdf',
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
        SnackBar(content: Text('Impossible d’imprimer l’étiquette : $error')),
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
      await Supa.supprimerNotificationEmploye(
        notification['id'].toString(),
      );
      if (!mounted) return;
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de supprimer l’étiquette : $error'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: fond,
    appBar: AppBar(
      title: Text('ÉTIQUETTES À IMPRIMER · ${widget.role}'),
      backgroundColor: bleuNuit,
      foregroundColor: Colors.white,
    ),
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
                if (_notifications.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 80),
                    child: Text(
                      'Aucune nouvelle étiquette à imprimer.',
                      textAlign: TextAlign.center,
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
