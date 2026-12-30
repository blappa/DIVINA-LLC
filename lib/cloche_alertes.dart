import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app.dart';
import 'articles_stock.dart';
import 'cadre_navigation.dart';
import 'messages_erreur.dart';
import 'notifications_demandes_code_barres.dart';
import 'notification_service.dart';
import 'supabase_service.dart';

/// Cloche de la barre de profil : demandes de code-barres non lues.
class ClocheAlertes extends StatefulWidget {
  const ClocheAlertes({super.key, required this.role});

  final String role;

  @override
  State<ClocheAlertes> createState() => _ClocheAlertesState();
}

class _ClocheAlertesState extends State<ClocheAlertes> {
  final _portail = OverlayPortalController();
  final _ancre = LayerLink();
  final _cleAncre = GlobalKey();
  final _groupeTap = Object();

  List<Map<String, dynamic>> _notifications = [];
  List<Map<String, dynamic>> _demandesPublicitaires = [];
  List<Map<String, dynamic>> _notificationsVente = [];
  List<Map<String, dynamic>> _notificationsDepenses = [];
  List<Map<String, dynamic>> _notificationsApprovisionnement = [];
  List<Map<String, dynamic>> _notificationsLivraison = [];
  List<Map<String, dynamic>> _notificationsImmobilier = [];
  List<Map<String, dynamic>> _annoncesImmobilier = [];
  List<Map<String, dynamic>> _actionsImmobilier = [];
  Map<String, dynamic>? _selection;
  Timer? _timer;
  bool _erreur = false;
  bool _chargement = false;
  bool _commerceAutorise = false;
  bool _immobilierAutorise = false;
  bool _ouvert = false;
  bool _alignerADroite = true;
  bool _detailAGauche = true;
  double _decalageHorizontal = 0;
  String? _lectureEnCours;
  String? _confirmationEnCours;

  @override
  void initState() {
    super.initState();
    unawaited(_charger(inclureImmobilier: true));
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

  Future<void> _charger({bool inclureImmobilier = false}) async {
    if (_chargement) return;
    _chargement = true;
    try {
      try {
        final droits = await Supa.accesModulesAlertes(widget.role);
        if (!mounted) return;
        setState(() {
          _commerceAutorise = droits.commerce;
          _immobilierAutorise = droits.immobilier;
          if (!_commerceAutorise) {
            _selection = null;
            _notifications = [];
            _demandesPublicitaires = [];
            _notificationsVente = [];
            _notificationsDepenses = [];
            _notificationsApprovisionnement = [];
            _notificationsLivraison = [];
            _erreur = false;
          }
          if (!_immobilierAutorise) {
            _notificationsImmobilier = [];
            _annoncesImmobilier = [];
            _actionsImmobilier = [];
          }
        });
      } catch (error) {
        debugPrint('Droits des alertes indisponibles : $error');
        return;
      }
      if (_commerceAutorise) {
        try {
          _demandesPublicitaires =
              await Supa.getNotificationsDemandesPublicitaires(nonLues: true);
        } catch (error) {
          debugPrint(
            'Demandes clients indisponibles dans les alertes : $error',
          );
        }
        try {
          _notificationsVente =
              await Supa.getNotificationsCommandesVenteNonNotifiees();
        } catch (error) {
          debugPrint('Alertes de commandes indisponibles : $error');
        }
        try {
          _notificationsDepenses = await Supa.getNotificationsDepenses();
        } catch (error) {
          debugPrint('Alertes de dépenses indisponibles : $error');
        }
        try {
          _notificationsApprovisionnement =
              await Supa.getNotificationsApprovisionnement();
        } catch (error) {
          debugPrint('Alertes de réapprovisionnement indisponibles : $error');
        }
        try {
          _notificationsLivraison = await Supa.getNotificationsLivraisons();
        } catch (error) {
          debugPrint('Alertes de livraison indisponibles : $error');
        }
      } else {
        _demandesPublicitaires = [];
        _notificationsVente = [];
        _notificationsDepenses = [];
        _notificationsApprovisionnement = [];
        _notificationsLivraison = [];
        _notifications = [];
        _erreur = false;
      }
      if (!_immobilierAutorise) {
        _notificationsImmobilier = [];
        _annoncesImmobilier = [];
      }
      try {
        _actionsImmobilier = await Supa.getNotificationsActionsImmobilier();
      } catch (error) {
        debugPrint('Alertes immobilières indisponibles : $error');
      }
      var proprietairesImmobilier = <Map<String, dynamic>>[];
      if (_immobilierAutorise) {
        try {
          proprietairesImmobilier =
              await Supa.getImmobilierProprietairesAccessibles();
          final annoncesParProprietaire = await Future.wait(
            proprietairesImmobilier.map(
              (proprietaire) => Supa.getAnnoncesImmobilier(
                proprietaire['proprietaire_id'].toString(),
              ),
            ),
          );
          _annoncesImmobilier = annoncesParProprietaire
              .expand((lignes) => lignes)
              .where(
                (annonce) =>
                    const {
                      'ANNONCE',
                      'NOTIFICATION',
                    }.contains(annonce['categorie']) &&
                    annonce['lue'] != true,
              )
              .toList();
        } catch (error) {
          debugPrint(
            'Annonces immobilières indisponibles dans les alertes : $error',
          );
        }
      }
      if (_immobilierAutorise && inclureImmobilier) {
        try {
          final listesLocataires = await Future.wait(
            proprietairesImmobilier.map(
              (proprietaire) => Supa.getImmobilierLocataires(
                proprietaire['proprietaire_id'].toString(),
              ),
            ),
          );
          final locataires = listesLocataires
              .expand((lignes) => lignes)
              .where((locataire) => locataire['archive'] != true)
              .toList();
          final notificationsParLocataire = await Future.wait(
            locataires.map((locataire) async {
              final notifications =
                  await Supa.getNotificationsImmobilierLocataire(
                    locataire['id'].toString(),
                  );
              return notifications
                  .where((notification) => notification['lue_le'] == null)
                  .map(
                    (notification) => {
                      ...notification,
                      'locataire_nom':
                          '${locataire['prenom'] ?? ''} ${locataire['nom'] ?? ''}'
                              .trim(),
                    },
                  );
            }),
          );
          final notificationsUniques = <String, Map<String, dynamic>>{};
          for (final notification in notificationsParLocataire.expand(
            (lignes) => lignes,
          )) {
            notificationsUniques[notification['id'].toString()] = notification;
          }
          _notificationsImmobilier = notificationsUniques.values.toList();
        } catch (error) {
          debugPrint('Alertes immobilières indisponibles : $error');
        }
      }
      if (!_commerceAutorise) {
        if (mounted) setState(() {});
        return;
      }
      try {
        final notifications = await Supa.getNotificationsDemandesCodeBarres();
        if (!mounted) return;
        setState(() {
          _notifications = notifications;
          final idSelection = _selection?['id'];
          if (idSelection != null) {
            _selection =
                notifications
                    .where((notification) => notification['id'] == idSelection)
                    .firstOrNull ??
                _selection;
          }
          _erreur = false;
        });
      } catch (error) {
        debugPrint('Alertes indisponibles : $error');
        if (mounted) setState(() => _erreur = true);
      }
    } finally {
      _chargement = false;
    }
  }

  List<Map<String, dynamic>> get _nonLues =>
      _notifications.where((n) => n['lue_le'] == null).toList()
        ..addAll(_demandesPublicitaires)
        ..addAll(_notificationsVente)
        ..addAll(_notificationsDepenses)
        ..addAll(_notificationsApprovisionnement)
        ..addAll(_notificationsLivraison)
        ..addAll(_notificationsImmobilier)
        ..addAll(_annoncesImmobilier)
        ..addAll(_actionsImmobilier);

  int get _articlesStockBas =>
      _commerceAutorise ? Donnees.produits.where((p) => p.stock < 5).length : 0;

  List<Map<String, dynamic>> get _lignesFenetre {
    final idSelection = _selection?['id'];
    final lignes = _notifications
        .where(
          (notification) =>
              notification['lue_le'] == null ||
              notification['id'] == idSelection,
        )
        .take(10)
        .toList();
    final selection = _selection;
    if (selection != null &&
        !lignes.any((notification) => notification['id'] == selection['id'])) {
      lignes.insert(0, selection);
      if (lignes.length > 10) lignes.removeLast();
    }
    return lignes;
  }

  String _statut(Object? statut) => switch (statut) {
    'A_VALIDER' => 'en attente',
    'VALIDEE' => 'validée ✅',
    'REFUSEE' => 'rejetée ❌',
    _ => '$statut',
  };

  double _largeurPanneau(double largeurEcran, {required bool avecDetail}) {
    final largeurDisponible = math.max(0.0, largeurEcran - 16).toDouble();
    return avecDetail
        ? math.min(360.0, largeurDisponible / 2).toDouble()
        : math.min(360.0, largeurDisponible).toDouble();
  }

  void _positionner({required bool avecDetail}) {
    final render = _cleAncre.currentContext?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return;

    final tailleEcran = MediaQuery.sizeOf(context);
    final gauche = render.localToGlobal(Offset.zero).dx;
    final droite = gauche + render.size.width;
    final espaceGauche = gauche;
    final espaceDroit = tailleEcran.width - droite;
    _alignerADroite = avecDetail
        ? espaceGauche >= espaceDroit
        : gauche + render.size.width / 2 >= tailleEcran.width / 2;
    _detailAGauche = _alignerADroite;

    final largeurPanneau = _largeurPanneau(
      tailleEcran.width,
      avecDetail: avecDetail,
    );
    final largeurFenetre = largeurPanneau * (avecDetail ? 2 : 1);
    final positionInitiale = _alignerADroite ? droite - largeurFenetre : gauche;
    final maximumGauche = math.max(8.0, tailleEcran.width - largeurFenetre - 8);
    final gaucheVisible = positionInitiale.clamp(8.0, maximumGauche).toDouble();
    _decalageHorizontal = gaucheVisible - positionInitiale;
  }

  void _basculer() {
    if (_ouvert) {
      _fermer();
      return;
    }
    _positionner(avecDetail: false);
    setState(() {
      _ouvert = true;
      _selection = null;
    });
    _portail.show();
    unawaited(_charger(inclureImmobilier: true));
  }

  void _fermer() {
    if (!_ouvert && _selection == null) return;
    _portail.hide();
    if (!mounted) return;
    setState(() {
      _ouvert = false;
      _selection = null;
      _lectureEnCours = null;
    });
  }

  void _fermerDetail() {
    if (_selection == null) return;
    _positionner(avecDetail: false);
    setState(() => _selection = null);
  }

  Future<void> _ouvrirPageAlerte(Widget page) async {
    _fermer();
    await CadreNavigation.ouvrirPage<void>(context, page);
    if (mounted) await _charger();
  }

  Future<void> _ouvrirElementAlerte({
    required String type,
    required String id,
    required Future<void> Function() marquerLue,
    Map<String, Object?> supplement = const {},
  }) async {
    try {
      await marquerLue();
      if (!mounted) return;
      if (supplement['notification_id'] != null) {
        _notificationsImmobilier.removeWhere(
          (notification) =>
              notification['id'].toString() ==
              supplement['notification_id'].toString(),
        );
      }
      _fermer();
      NotificationService.ouvrirDepuisNotification(
        jsonEncode({'type': type, 'id': id, ...supplement}),
      );
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ouverture impossible : ${texteErreur(error)}')),
      );
    }
  }

  Future<void> _selectionner(Map<String, dynamic> notification) async {
    if (_lectureEnCours != null) return;
    _positionner(avecDetail: true);
    setState(() {
      _lectureEnCours = notification['id'] as String;
      _selection = notification;
    });
    try {
      await Supa.marquerNotificationDemandeCodeBarres(
        notification['id'] as String,
        lue: true,
      );
      if (!mounted || !_ouvert) return;
      if (notification['doit_confirmer'] != true) {
        notification['lue_le'] = DateTime.now().toIso8601String();
      }
      setState(() => _selection = notification);
    } catch (error) {
      if (!mounted || !_ouvert) return;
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

  Future<void> _ouvrir(
    Map<String, dynamic>? notification, {
    bool dejaMarquee = false,
  }) async {
    try {
      if (notification != null && !dejaMarquee) {
        await Supa.marquerNotificationDemandeCodeBarres(
          notification['id'] as String,
          lue: true,
        );
      }
      if (!mounted) return;
      _fermer();
      final avecArticles = const {
        'ADMINISTRATEUR',
        'PROPRIETAIRE',
        'GESTIONNAIRE',
      }.contains(widget.role);
      await CadreNavigation.ouvrirPage<void>(
        context,
        notification != null && avecArticles
            ? ArticlesStockPage(
                role: widget.role,
                codeInitial: notification['article_code'] as String,
              )
            : NotificationsDemandesCodeBarresPage(role: widget.role),
      );
      if (mounted) await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ouverture impossible : ${texteErreur(error)}')),
      );
    }
  }

  Future<void> _confirmerDecision(Map<String, dynamic> notification) async {
    final id = notification['demande_id'] as String;
    if (_confirmationEnCours != null) return;
    setState(() => _confirmationEnCours = id);
    try {
      await Supa.confirmerDecisionCodeBarres(id);
      if (!mounted) return;
      final lueLe = DateTime.now().toIso8601String();
      setState(() {
        notification['doit_confirmer'] = false;
        notification['lue_le'] = lueLe;
        if (_ouvert && _selection?['id'] == notification['id']) {
          _selection = notification;
        }
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de confirmer la décision : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _confirmationEnCours = null);
    }
  }

  Future<void> _deciderDemande(
    Map<String, dynamic> notification, {
    required bool accepter,
  }) async {
    final id = notification['demande_id'] as String;
    if (_confirmationEnCours != null) return;
    setState(() => _confirmationEnCours = id);
    try {
      String? nouveauCode;
      if (accepter) {
        nouveauCode = await Supa.validerDemandeCodeBarres(id);
      } else {
        await Supa.refuserDemandeCodeBarres(id);
      }
      if (!mounted) return;
      final ancienCode = notification['article_code']?.toString();
      if (nouveauCode != null && ancienCode != null) {
        for (final produit in Donnees.produits) {
          if (produit.code == ancienCode) produit.code = nouveauCode;
        }
      }
      setState(() {
        notification['statut'] = accepter ? 'VALIDEE' : 'REFUSEE';
        if (nouveauCode != null) {
          notification['nouveau_code'] = nouveauCode;
          notification['article_code'] = nouveauCode;
        }
        if (_ouvert && _selection?['id'] == notification['id']) {
          _selection = notification;
        }
      });
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de traiter la demande : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _confirmationEnCours = null);
    }
  }

  bool get _avecArticles => const {
    'ADMINISTRATEUR',
    'PROPRIETAIRE',
    'GESTIONNAIRE',
  }.contains(widget.role);

  Widget _enteteFenetre(
    String titre, {
    required double largeur,
    Widget? action,
  }) => SizedBox(
    height: 54,
    width: largeur,
    child: Padding(
      padding: const EdgeInsets.only(left: 14, right: 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              titre,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: bleuNuit,
                fontWeight: FontWeight.w800,
                fontSize: 15,
              ),
            ),
          ),
          if (action != null) action,
        ],
      ),
    ),
  );

  Widget _ligneAlerte({
    required IconData icone,
    required String titre,
    String? detail,
    required Future<void> Function() ouvrir,
    Color couleur = bleuNuit,
    bool detailComplet = false,
  }) => ListTile(
    dense: true,
    visualDensity: VisualDensity.compact,
    leading: Icon(icone, color: couleur),
    title: Text(titre, maxLines: 2, overflow: TextOverflow.ellipsis),
    subtitle: detail == null || detail.isEmpty
        ? null
        : Text(
            detail,
            maxLines: detailComplet ? null : 2,
            softWrap: true,
            overflow: detailComplet
                ? TextOverflow.visible
                : TextOverflow.ellipsis,
          ),
    trailing: const Icon(Icons.chevron_right),
    onTap: () => unawaited(ouvrir()),
  );

  Widget _contenuAlertes() {
    final codeBarres = _lignesFenetre;
    final aucuneAlerte =
        _demandesPublicitaires.isEmpty &&
        _notificationsVente.isEmpty &&
        _notificationsDepenses.isEmpty &&
        _notificationsApprovisionnement.isEmpty &&
        _notificationsLivraison.isEmpty &&
        _notificationsImmobilier.isEmpty &&
        _annoncesImmobilier.isEmpty &&
        _actionsImmobilier.isEmpty &&
        _articlesStockBas == 0 &&
        codeBarres.isEmpty;
    if (aucuneAlerte)
      return const Center(child: Text('Aucune nouvelle alerte'));

    return ListView(
      padding: const EdgeInsets.all(8),
      children: [
        if (_articlesStockBas > 0)
          _ligneAlerte(
            icone: Icons.inventory_2_outlined,
            couleur: Colors.deepOrange,
            titre: 'Rupture ou stock faible',
            detail: '$_articlesStockBas article(s) à surveiller',
            ouvrir: () => _ouvrirPageAlerte(
              ArticlesStockPage(role: widget.role, stockBasInitial: true),
            ),
          ),
        for (final notification in _demandesPublicitaires)
          _ligneAlerte(
            icone: Icons.shopping_bag_outlined,
            titre: notification['message']?.toString() ?? 'Commande client',
            detail: 'Demande client',
            ouvrir: () => _ouvrirElementAlerte(
              type: 'demande_publicite',
              id: notification['id'].toString(),
              marquerLue: () => Supa.lireNotificationDemandePublicitaire(
                notification['id'].toString(),
              ),
            ),
          ),
        for (final notification in _notificationsVente)
          _ligneAlerte(
            icone: Icons.receipt_long_outlined,
            titre: notification['message']?.toString() ?? 'Commande de vente',
            detail: 'Commande de vente',
            ouvrir: () => _ouvrirElementAlerte(
              type: 'commande',
              id: notification['commande_vente_id'].toString(),
              marquerLue: () => Supa.marquerNotificationCommandeVente(
                notification['id'].toString(),
              ),
            ),
          ),
        for (final notification in _notificationsDepenses)
          _ligneAlerte(
            icone: Icons.payments_outlined,
            titre: notification['message']?.toString() ?? 'Dépense à traiter',
            detail: 'Dépense',
            ouvrir: () => _ouvrirElementAlerte(
              type: 'depense',
              id: notification['depense_id'].toString(),
              marquerLue: () => Supa.marquerNotificationDepense(
                notification['id'].toString(),
              ),
            ),
          ),
        for (final notification in _notificationsApprovisionnement)
          _ligneAlerte(
            icone: Icons.inventory_outlined,
            titre: notification['message']?.toString() ?? 'Réapprovisionnement',
            detail: 'Demande de réapprovisionnement',
            ouvrir: () => _ouvrirElementAlerte(
              type: 'approvisionnement',
              id: notification['demande_id'].toString(),
              marquerLue: () => Supa.marquerNotificationApprovisionnement(
                notification['id'].toString(),
              ),
            ),
          ),
        for (final notification in _notificationsLivraison)
          _ligneAlerte(
            icone: Icons.local_shipping_outlined,
            titre: notification['message']?.toString() ?? 'Livraison',
            detail: 'Commande à livrer',
            ouvrir: () => _ouvrirElementAlerte(
              type: 'livraison',
              id: notification['commande_id'].toString(),
              marquerLue: () => Supa.marquerNotificationLivraison(
                notification['id'].toString(),
              ),
            ),
          ),
        for (final annonce in _annoncesImmobilier)
          _ligneAlerte(
            icone: annonce['categorie'] == 'NOTIFICATION'
                ? Icons.notifications_outlined
                : Icons.campaign_outlined,
            titre: annonce['libelle']?.toString() ?? 'Annonce immobilière',
            detail: annonce['categorie'] == 'NOTIFICATION'
                ? 'Notification immobilière'
                : 'Annonce immobilière',
            ouvrir: () => _ouvrirElementAlerte(
              type: 'immobilier_annonce',
              id: annonce['id'].toString(),
              supplement: {
                'proprietaire_id': annonce['proprietaire_id'].toString(),
                'categorie': annonce['categorie'].toString(),
              },
              marquerLue: () async {
                if (annonce['peut_marquer'] == true) {
                  await Supa.lireAnnonceImmobilier(annonce['id'].toString());
                }
              },
            ),
          ),
        for (final notification in _notificationsImmobilier)
          _ligneAlerte(
            icone: Icons.apartment_outlined,
            detailComplet: true,
            titre: notification['titre']?.toString() ?? 'Rappel immobilier',
            detail:
                '${notification['locataire_nom']} · '
                '${notification['message']} · ${notification['date_cible']}',
            ouvrir: () => _ouvrirElementAlerte(
              type: 'immobilier_locataire',
              id: notification['locataire_id'].toString(),
              supplement: {'notification_id': notification['id'].toString()},
              marquerLue: () => Supa.marquerNotificationImmobilierLue(
                notification['id'].toString(),
              ),
            ),
          ),
        for (final action in _actionsImmobilier)
          _ligneAlerte(
            icone: Icons.fact_check_outlined,
            titre:
                action['titre']?.toString() ?? 'Action immobilière à valider',
            detail: action['message']?.toString() ?? 'Demande immobilière',
            ouvrir: () => _ouvrirElementAlerte(
              type: action['type_notification'] == 'RETARD_PAIEMENT'
                  ? 'immobilier_locataire'
                  : action['type_notification'] == 'RECU' ||
                        action['titre'] == 'Reçu à valider'
                  ? 'immobilier_recu'
                  : 'immobilier_action',
              id: action['type_notification'] == 'RETARD_PAIEMENT'
                  ? action['locataire_id'].toString()
                  : (action['action_id'] ?? action['id']).toString(),
              marquerLue: () =>
                  Supa.marquerActionImmobilierNotifiee(action['id'].toString()),
            ),
          ),
        for (final notification in codeBarres)
          ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            selected: notification['id'] == _selection?['id'],
            selectedTileColor: const Color(0xFFEAF0F8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            leading: const Icon(Icons.qr_code_2, color: bleuNuit),
            title: Text(
              notification['produit']?.toString() ?? 'Article',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'Code-barres · ${notification['demandeur_nom']} · '
              '${_statut(notification['statut'])}',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: _lectureEnCours == null
                ? () => unawaited(_selectionner(notification))
                : null,
          ),
      ],
    );
  }

  Widget _fenetrePrincipale(double largeur, double hauteur) => SizedBox(
    width: largeur,
    height: hauteur,
    child: Column(
      children: [
        _enteteFenetre('Alertes', largeur: largeur),
        const Divider(height: 1, color: Color(0xFFE5E7EB)),
        if (_erreur)
          TextButton.icon(
            onPressed: () => unawaited(_charger()),
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Alertes indisponibles — réessayer'),
          ),
        Expanded(child: _contenuAlertes()),
        const Divider(height: 1, color: Color(0xFFE5E7EB)),
        SizedBox(
          width: largeur,
          child: TextButton(
            onPressed: () => unawaited(_ouvrir(null)),
            child: const Text('Voir toutes les demandes de code-barres'),
          ),
        ),
      ],
    ),
  );
  Widget _detail(String titre, Object? valeur) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          titre,
          style: TextStyle(
            color: Colors.grey.shade700,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 2),
        SelectableText(
          valeur?.toString().trim().isNotEmpty == true
              ? valeur.toString()
              : '—',
          style: const TextStyle(color: bleuNuit, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );

  Widget _fenetreDetail(
    Map<String, dynamic> notification,
    double largeur,
    double hauteur,
  ) => SizedBox(
    width: largeur,
    height: hauteur,
    child: Column(
      children: [
        _enteteFenetre(
          'Détail de l’alerte',
          largeur: largeur,
          action: IconButton(
            tooltip: 'Fermer le détail',
            visualDensity: VisualDensity.compact,
            onPressed: _fermerDetail,
            icon: const Icon(Icons.close, size: 20),
          ),
        ),
        const Divider(height: 1, color: Color(0xFFE5E7EB)),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _detail('Article', notification['produit']),
                _detail('Demandeur', notification['demandeur_nom']),
                _detail('Statut', _statut(notification['statut'])),
                _detail('Code article', notification['article_code']),
                _detail('Ancien code-barres', notification['ancien_code']),
                _detail('Nouveau code-barres', notification['nouveau_code']),
                if (widget.role == 'ADMINISTRATEUR' &&
                    notification['statut'] == 'A_VALIDER')
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed:
                              _confirmationEnCours == null &&
                                  _lectureEnCours != notification['id']
                              ? () => _deciderDemande(
                                  notification,
                                  accepter: false,
                                )
                              : null,
                          icon: const Icon(Icons.close),
                          label: const Text('Rejeter'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed:
                              _confirmationEnCours == null &&
                                  _lectureEnCours != notification['id']
                              ? () => _deciderDemande(
                                  notification,
                                  accepter: true,
                                )
                              : null,
                          icon: const Icon(Icons.check),
                          label: const Text('Valider'),
                        ),
                      ),
                    ],
                  ),
                if (notification['doit_confirmer'] == true)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: false,
                    controlAffinity: ListTileControlAffinity.leading,
                    title: const Text('Confirmer la décision de l’admin'),
                    onChanged:
                        _confirmationEnCours == null &&
                            _lectureEnCours != notification['id']
                        ? (_) => _confirmerDecision(notification)
                        : null,
                  )
                else if (!_avecArticles)
                  const Text(
                    'Cette décision ne demande aucune action supplémentaire.',
                    style: TextStyle(color: Colors.black54),
                  ),
                if (_avecArticles)
                  FilledButton.icon(
                    onPressed: _lectureEnCours == notification['id']
                        ? null
                        : () => unawaited(
                            _ouvrir(notification, dejaMarquee: true),
                          ),
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Traiter dans la fiche article'),
                  ),
                if (_confirmationEnCours == notification['demande_id'])
                  const Padding(
                    padding: EdgeInsets.only(top: 12),
                    child: LinearProgressIndicator(),
                  ),
              ],
            ),
          ),
        ),
      ],
    ),
  );

  Widget _panneau(BuildContext context) {
    final tailleEcran = MediaQuery.sizeOf(context);
    final selection = _selection;
    final avecDetail = selection != null;
    final largeur = _largeurPanneau(tailleEcran.width, avecDetail: avecDetail);
    final largeurFenetre = largeur * (avecDetail ? 2 : 1);
    final hauteur = math
        .max(180.0, math.min(620.0, tailleEcran.height - 96))
        .toDouble();
    final fenetrePrincipale = _fenetrePrincipale(largeur, hauteur);
    final contenu = selection == null
        ? fenetrePrincipale
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_detailAGauche) ...[
                _fenetreDetail(selection, largeur, hauteur),
                Container(
                  width: 1,
                  height: hauteur,
                  color: const Color(0xFFE5E7EB),
                ),
                fenetrePrincipale,
              ] else ...[
                fenetrePrincipale,
                Container(
                  width: 1,
                  height: hauteur,
                  color: const Color(0xFFE5E7EB),
                ),
                _fenetreDetail(selection, largeur, hauteur),
              ],
            ],
          );

    return CompositedTransformFollower(
      link: _ancre,
      showWhenUnlinked: false,
      targetAnchor: _alignerADroite
          ? Alignment.bottomRight
          : Alignment.bottomLeft,
      followerAnchor: _alignerADroite ? Alignment.topRight : Alignment.topLeft,
      offset: Offset(_decalageHorizontal, 8),
      child: Align(
        alignment: _alignerADroite ? Alignment.topRight : Alignment.topLeft,
        child: TapRegion(
          groupId: _groupeTap,
          onTapOutside: (_) => _fermer(),
          child: Material(
            color: Colors.white,
            elevation: 12,
            shadowColor: Colors.black26,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFFE5E7EB)),
            ),
            child: SizedBox(
              width: largeurFenetre,
              height: hauteur,
              child: contenu,
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nombre = _nonLues.length + _articlesStockBas;
    return OverlayPortal(
      controller: _portail,
      overlayChildBuilder: _panneau,
      child: TapRegion(
        groupId: _groupeTap,
        onTapOutside: (_) => _fermer(),
        child: CompositedTransformTarget(
          link: _ancre,
          child: SizedBox(
            key: _cleAncre,
            child: IconButton(
              tooltip: 'Alertes',
              onPressed: _basculer,
              icon: Badge(
                isLabelVisible: _erreur || nombre > 0,
                backgroundColor: Colors.amber,
                textColor: Colors.black,
                label: Text(_erreur ? '!' : '$nombre'),
                child: const Icon(Icons.notifications_outlined),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
