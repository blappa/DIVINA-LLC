import 'dart:async';
import 'package:flutter/material.dart';
import 'app.dart';
import 'cadre_navigation.dart';
import 'immobilier.dart';
import 'supabase_service.dart';
import 'avatar_profil.dart';
import 'cloche_alertes.dart';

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
  bool enCours = false;
  String section = sectionsNavigationImmobilier.first.$1;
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
      final p = (await Supa.droitsModules()).firstOrNull;
      if (!mounted) return;
      if (p == null || p['actif'] != true) {
        await fermerSession(
          context,
          messageInitial:
              'Profil bloqué. Aucun module n’est activé pour ce profil. Contactez un administrateur.',
        );
        return;
      }
      final autorise = p['commerce'] == true;
      final immobilierAutorise =
          (await Supa.getImmobilierProprietairesAccessibles()).isNotEmpty;
      final changementCommerce = autorise != commerce;
      final changementImmobilier = immobilierAutorise != immobilierDisponible;
      if (!changementCommerce && !changementImmobilier) return;
      if (autorise) await chargerDonneesDivina(widget.employe.role);
      if (mounted) {
        setState(() {
          commerce = autorise;
          immobilierDisponible = immobilierAutorise;
        });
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

  @override
  Widget build(BuildContext context) {
    if (commerce) return widget.commerce;
    final role = widget.employe.role;
    final couleur = role == 'PROPRIETAIRE' ? rougeC : vertC;
    final commerceMenu = role == 'PROPRIETAIRE'
        ? const <(String, IconData)>[
            ('Tableau de bord commerce', Icons.dashboard),
            ('Vente', Icons.shopping_cart),
            ('Achat', Icons.shopping_bag),
            ('Stock', Icons.inventory),
            ('Réimprimer étiquette', Icons.local_printshop),
            ('Historique des livraisons', Icons.history),
            ('Dépenses', Icons.payments),
            ('Statistiques', Icons.bar_chart),
            ('Promotions', Icons.local_offer),
            ('Publicité', Icons.campaign),
          ]
        : const <(String, IconData)>[
            ('Tableau de bord commerce', Icons.dashboard),
            ('Vente', Icons.shopping_cart),
            ('Achat', Icons.shopping_bag),
            ('Stock', Icons.inventory),
            ('Réimprimer étiquette', Icons.local_printshop),
            ('Dépenses', Icons.payments),
            ('Promotions', Icons.local_offer),
            ('Publicité', Icons.campaign),
          ];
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
        builder: (context, refresh) => Scaffold(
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                    child: Row(
                      children: [
                        Expanded(child: Divider(color: Colors.grey.shade400)),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 9),
                          child: Text(
                            'COMMERCE',
                            style: TextStyle(
                              color: Colors.blueGrey.shade700,
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: .7,
                            ),
                          ),
                        ),
                        Expanded(child: Divider(color: Colors.grey.shade400)),
                      ],
                    ),
                  ),
                  for (final (titre, icone) in commerceMenu)
                    ListTile(
                      enabled: false,
                      title: Text(titre),
                      leading: Icon(icone),
                      trailing: const Icon(Icons.lock_outline, size: 18),
                    ),
                  if (immobilierDisponible) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                      child: Row(
                        children: [
                          Expanded(child: Divider(color: Colors.grey.shade400)),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 9),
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
                          Expanded(child: Divider(color: Colors.grey.shade400)),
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
                          CadreNavigation.fermerMenu(context, dansCadre: true);
                          refresh(() => section = titre);
                          CadreNavigation.actualiserMenu(context);
                        },
                      ),
                  ],
                ],
              ),
            ),
          ),
          bottomNavigationBar: role == 'PROPRIETAIRE'
              ? BottomNavigationBar(
                  currentIndex: 0,
                  selectedItemColor: rougeC,
                  onTap: (_) {},
                  items: const [
                    BottomNavigationBarItem(
                      icon: Icon(Icons.dashboard),
                      label: 'Dashboard',
                    ),
                    BottomNavigationBarItem(
                      icon: Icon(Icons.bar_chart),
                      label: 'Statistiques',
                    ),
                    BottomNavigationBarItem(
                      icon: Icon(Icons.people),
                      label: 'Employés',
                    ),
                  ],
                )
              : null,
          body: immobilierDisponible
              ? ImmobilierPage(
                  key: ValueKey(section),
                  role: widget.employe.role,
                  section: section,
                )
              : const Center(
                  child: Text(
                    'Le module Immobilier n’est pas activé pour ce profil.',
                  ),
                ),
        ),
      ),
    );
  }
}
