import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'app.dart';
import 'articles_stock.dart';
import 'cadre_navigation.dart';
import 'commandes_vente.dart';
import 'demandes_publicitaires.dart';
import 'messages_erreur.dart';
import 'notifications_demandes_code_barres.dart';
import 'notifications_employes.dart';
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
  Map<String, dynamic>? _selection;
  Timer? _timer;
  bool _erreur = false;
  bool _ouvert = false;
  bool _alignerADroite = true;
  bool _detailAGauche = true;
  double _decalageHorizontal = 0;
  String? _lectureEnCours;
  String? _confirmationEnCours;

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
      _demandesPublicitaires = await Supa.getNotificationsDemandesPublicitaires(
        nonLues: true,
      );
    } catch (error) {
      debugPrint('Demandes clients indisponibles dans les alertes : $error');
    }
    try {
      _notificationsVente =
          await Supa.getNotificationsCommandesVenteNonNotifiees();
    } catch (error) {
      debugPrint('Alertes de commandes indisponibles : $error');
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
  }

  List<Map<String, dynamic>> get _nonLues =>
      _notifications.where((n) => n['lue_le'] == null).toList()
        ..addAll(_demandesPublicitaires)
        ..addAll(_notificationsVente);

  int get _articlesStockBas =>
      Donnees.produits.where((p) => p.stock < 5).length;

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
    unawaited(_charger());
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
        Expanded(
          child: _lignesFenetre.isEmpty
              ? (_demandesPublicitaires.isEmpty &&
                        _notificationsVente.isEmpty &&
                        _articlesStockBas == 0
                    ? const Center(child: Text('Aucune nouvelle alerte'))
                    : ListView(
                        padding: const EdgeInsets.all(8),
                        children: [
                          if (_demandesPublicitaires.isNotEmpty)
                            ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.shopping_bag_outlined,
                                color: bleuNuit,
                              ),
                              title: const Text('Commandes de clients'),
                              subtitle: Text(
                                '${_demandesPublicitaires.length} nouvelle(s) demande(s)',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => unawaited(
                                _ouvrirPageAlerte(
                                  const NotificationsDemandesPublicitairesPage(),
                                ),
                              ),
                            ),
                          if (_notificationsVente.isNotEmpty)
                            ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.receipt_long_outlined,
                                color: bleuNuit,
                              ),
                              title: const Text('Commandes de vente'),
                              subtitle: Text(
                                '${_notificationsVente.length} notification(s)',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => unawaited(
                                _ouvrirPageAlerte(
                                  CommandesVentePage(role: widget.role),
                                ),
                              ),
                            ),
                          if (_articlesStockBas > 0)
                            ListTile(
                              dense: true,
                              leading: const Icon(
                                Icons.inventory_2_outlined,
                                color: Colors.deepOrange,
                              ),
                              title: const Text('Rupture ou stock faible'),
                              subtitle: Text(
                                '${_articlesStockBas} article(s) à surveiller',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => unawaited(
                                _ouvrirPageAlerte(
                                  ArticlesStockPage(role: widget.role),
                                ),
                              ),
                            ),
                          ListTile(
                            dense: true,
                            leading: const Icon(
                              Icons.notifications_none,
                              color: bleuNuit,
                            ),
                            title: const Text('Autres notifications'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => unawaited(
                              _ouvrirPageAlerte(
                                NotificationsEmployePage(role: widget.role),
                              ),
                            ),
                          ),
                        ],
                      ))
              : ListView(
                  padding: const EdgeInsets.all(8),
                  children: [
                    if (_demandesPublicitaires.isNotEmpty)
                      ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.shopping_bag_outlined,
                          color: bleuNuit,
                        ),
                        title: const Text('Commandes de clients'),
                        subtitle: Text(
                          '${_demandesPublicitaires.length} nouvelle(s) demande(s)',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => unawaited(
                          _ouvrirPageAlerte(
                            const NotificationsDemandesPublicitairesPage(),
                          ),
                        ),
                      ),
                    if (_notificationsVente.isNotEmpty)
                      ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.receipt_long_outlined,
                          color: bleuNuit,
                        ),
                        title: const Text('Commandes de vente'),
                        subtitle: Text(
                          '${_notificationsVente.length} notification(s)',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => unawaited(
                          _ouvrirPageAlerte(
                            CommandesVentePage(role: widget.role),
                          ),
                        ),
                      ),
                    if (_articlesStockBas > 0)
                      ListTile(
                        dense: true,
                        leading: const Icon(
                          Icons.inventory_2_outlined,
                          color: Colors.deepOrange,
                        ),
                        title: const Text('Rupture ou stock faible'),
                        subtitle: Text(
                          '${_articlesStockBas} article(s) à surveiller',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => unawaited(
                          _ouvrirPageAlerte(
                            ArticlesStockPage(role: widget.role),
                          ),
                        ),
                      ),
                    for (final notification in _lignesFenetre)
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
                        onTap: _lectureEnCours == null
                            ? () => unawaited(_selectionner(notification))
                            : null,
                      ),
                  ],
                ),
        ),
        const Divider(height: 1, color: Color(0xFFE5E7EB)),
        SizedBox(
          width: largeur,
          child: TextButton(
            onPressed: () => unawaited(_ouvrir(null)),
            child: const Text('Voir toutes les demandes'),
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
