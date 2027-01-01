import 'dart:async';
import 'package:flutter/material.dart';
import 'app.dart';
import 'cadre_navigation.dart';
import 'immobilier.dart';
import 'communication.dart';
import 'supabase_service.dart';
import 'avatar_profil.dart';
import 'cloche_alertes.dart';
import 'navigation_notifications.dart';

class NavigationModules extends StatefulWidget {
  const NavigationModules({
    super.key,
    required this.employe,
    required this.commerce,
  });
  final Employe employe;
  final Widget commerce;
  @override
  State<NavigationModules> createState() => _NavigationModulesState();
}

class _NavigationModulesState extends State<NavigationModules>
    with WidgetsBindingObserver {
  Timer? timer;
  late bool commerce = widget.employe.commerce;
  bool immobilierDisponible = false;
  bool _verificationImmobilierConfirmee = false;
  bool enCours = false;
  int _reponsesProfilInactif = 0;
  String section = sectionsNavigationImmobilier.first.$1;
  StateSetter? _rafraichirPageNavigation;
  BuildContext? _contextePageNavigation;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 20), (_) => actualiser());
    unawaited(actualiser());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(actualiser());
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> actualiser() async {
    if (enCours) return;
    enCours = true;
    try {
      final profils = await Supa.droitsModules();
      final p = profils
          .where((profil) => profil['id']?.toString() == widget.employe.id)
          .firstOrNull;
      if (!mounted) return;
      if (p == null || p['actif'] != true) {
        _reponsesProfilInactif++;
        if (_reponsesProfilInactif < 2) return;
        await fermerSession(
          context,
          messageInitial:
              'Profil bloqué. Aucun module n’est activé pour ce profil. Contactez un administrateur.',
        );
        return;
      }
      _reponsesProfilInactif = 0;
      final autorise = p['commerce'] == true;
      final immobilierAutorise = p['immobilier'] == true;
      if (!autorise && !immobilierAutorise) {
        await fermerSession(
          context,
          messageInitial:
              'Profil bloqu\u00e9. Aucun module n\u2019est activ\u00e9 pour ce profil. Contactez un administrateur.',
        );
        return;
      }
      final changementCommerce = autorise != commerce;
      final changementImmobilier =
          immobilierAutorise != immobilierDisponible ||
          !_verificationImmobilierConfirmee;
      if (!changementCommerce && !changementImmobilier) {
        _rafraichirNavigationVisible();
        return;
      }
      if (autorise) await chargerDonneesDivina(widget.employe.role);
      if (mounted) {
        setState(() {
          commerce = autorise;
          immobilierDisponible = immobilierAutorise;
          _verificationImmobilierConfirmee = true;
        });
        _rafraichirNavigationVisible();
        if (!immobilierAutorise) {
          final navigation = Navigator.of(context);
          if (navigation.canPop()) {
            navigation.popUntil((route) => route.isFirst);
          }
        }
      }
    } catch (e) {
      debugPrint('Actualisation des droits : $e');
    } finally {
      enCours = false;
    }
  }

  void _rafraichirNavigationVisible() {
    final contexte = _contextePageNavigation;
    if (contexte == null || !contexte.mounted) return;
    _rafraichirPageNavigation?.call(() {});
    CadreNavigation.actualiserMenu(contexte);
  }

  @override
  Widget build(BuildContext context) {
    if (commerce ||
        (widget.employe.role == 'PROPRIETAIRE' && immobilierDisponible)) {
      return widget.commerce;
    }
    final role = widget.employe.role;
    final couleur = role == 'PROPRIETAIRE' ? rougeC : vertC;
    return CadreNavigation(
      barre: AppBar(
        backgroundColor: couleur,
        foregroundColor: Colors.white,
        centerTitle: true,
        leading: CadreNavigation.menuFixe(context)
            ? null
            : Builder(
                builder: (context) => IconButton(
                  icon: const Icon(Icons.menu),
                  tooltip: 'Menu ${role.toLowerCase()}',
                  onPressed: () => Scaffold.of(context).openDrawer(),
                ),
              ),
        title: BandeauRole(role),
        actions: [
          ClocheAlertes(role: role),
          const AvatarProfil(),
          IconButton(
            onPressed: () => fermerSession(context),
            tooltip: 'Déconnexion',
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      pageInitiale: (cle) => StatefulBuilder(
        builder: (context, refresh) {
          _rafraichirPageNavigation = refresh;
          _contextePageNavigation = context;
          return Scaffold(
            key: cle,
            drawer: Drawer(
              child: SafeArea(
                top: false,
                child: ListView(
                  padding: EdgeInsets.zero,
                  children: [
                    DrawerHeader(
                      decoration: BoxDecoration(color: couleur),
                      child: const Center(
                        child: Text(
                          'DIVINA LLC',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      ),
                    ),
                    if (immobilierDisponible ||
                        !_verificationImmobilierConfirmee) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Divider(color: Colors.grey.shade400),
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 9,
                              ),
                              child: Text(
                                'IMMOBILIER',
                                style: TextStyle(
                                  color: Colors.blueGrey.shade700,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: .7,
                                ),
                              ),
                            ),
                            Expanded(
                              child: Divider(color: Colors.grey.shade400),
                            ),
                          ],
                        ),
                      ),
                      for (final (titre, icone)
                          in sectionsNavigationImmobilierPourRole(role))
                        ListTile(
                          title: Text(titre),
                          leading: Icon(icone),
                          selected: section == titre,
                          onTap: () {
                            CadreNavigation.fermerMenu(
                              context,
                              dansCadre: true,
                            );
                            CadreNavigation.revenirPageInitiale(context);
                            refresh(() => section = titre);
                            CadreNavigation.actualiserMenu(context);
                          },
                        ),
                    ],
                    MenuCommunication(
                      selection: section,
                      onSelected: (titre) {
                        CadreNavigation.fermerMenu(context, dansCadre: true);
                        CadreNavigation.revenirPageInitiale(context);
                        refresh(() => section = titre);
                        CadreNavigation.actualiserMenu(context);
                      },
                    ),
                  ],
                ),
              ),
            ),
            body: !_verificationImmobilierConfirmee
                ? const Center(child: CircularProgressIndicator())
                : immobilierDisponible
                ? NavigationNotifications(
                    role: role,
                    child: categorieMenuCommunication(section) != null
                        ? CommunicationPage(
                            key: ValueKey(section),
                            role: role,
                            categorie: categorieMenuCommunication(section)!,
                          )
                        : ImmobilierPage(
                            key: ValueKey(section),
                            role: role,
                            section: section,
                          ),
                  )
                : const Center(
                    child: Text(
                      'Le module Immobilier n’est pas activé pour ce profil.',
                    ),
                  ),
          );
        },
      ),
    );
  }
}
