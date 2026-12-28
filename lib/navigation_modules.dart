import 'dart:async';
import 'package:flutter/material.dart';
import 'app.dart';
import 'cadre_navigation.dart';
import 'immobilier.dart';
import 'supabase_service.dart';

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
  bool enCours = false;
  String section = sectionsNavigationImmobilier.first.$1;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 20), (_) => actualiser());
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
        await fermerSession(context);
        return;
      }
      final autorise = p['commerce'] == true;
      if (autorise == commerce) return;
      if (autorise) await chargerDonneesDivina(widget.employe.role);
      if (mounted) setState(() => commerce = autorise);
    } catch (e) {
      debugPrint('Actualisation des droits : $e');
    } finally {
      enCours = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (commerce) return widget.commerce;
    return CadreNavigation(
      barre: AppBar(
        title: BandeauRole(widget.employe.role),
        actions: [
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
              child: ListView(
                children: [
                  const ListTile(title: Text('IMMOBILIER')),
                  for (final (titre, icone)
                      in sectionsNavigationImmobilierPourRole(
                        widget.employe.role,
                      ))
                    if (widget.employe.role != 'GESTIONNAIRE' ||
                        titre != 'Statistiques immobilières')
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
              ),
            ),
          ),
          body: ImmobilierPage(
            key: ValueKey(section),
            role: widget.employe.role,
            section: section,
          ),
        ),
      ),
    );
  }
}
