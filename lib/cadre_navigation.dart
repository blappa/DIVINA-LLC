import 'package:flutter/material.dart';

class CadreNavigation extends StatefulWidget {
  const CadreNavigation({
    super.key,
    required this.barre,
    required this.pageInitiale,
  });

  final PreferredSizeWidget barre;
  final Widget Function(GlobalKey<ScaffoldState>) pageInitiale;

  static bool actionsCompteDejaAffichees(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_CadreNavigationScope>() !=
      null;

  /// Sur ordinateur, le menu latéral reste affiché en permanence.
  static bool menuFixe(BuildContext context) =>
      MediaQuery.sizeOf(context).width >= 1000;

  /// Referme le menu latéral après un choix. Un menu fixe reste ouvert.
  static void fermerMenu(BuildContext context, {required bool dansCadre}) {
    final cadre = context
        .getInheritedWidgetOfExactType<_CadreNavigationScope>();
    if (cadre?.menuFixe == true) return;
    Navigator.of(context, rootNavigator: dansCadre).pop();
  }

  @override
  State<CadreNavigation> createState() => _CadreNavigationState();
}

class _CadreNavigationState extends State<CadreNavigation> {
  final _cleCadre = GlobalKey<ScaffoldState>();
  final _cleTableau = GlobalKey<ScaffoldState>();
  final _navigation = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  Widget build(BuildContext context) {
    final fixe = CadreNavigation.menuFixe(context);
    final menu = _cleTableau.currentState?.widget.drawer;
    final media = MediaQuery.of(context);
    const largeurMenu = 260.0;
    final afficherMenu = fixe && menu != null;
    return Scaffold(
      key: _cleCadre,
      appBar: widget.barre,
      drawer: fixe ? null : menu,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (afficherMenu) SizedBox(width: largeurMenu, child: menu),
          Expanded(
            // Les pages adaptent leur mise en page à la largeur restante.
            child: MediaQuery(
              data: afficherMenu
                  ? media.copyWith(
                      size: Size(
                        media.size.width - largeurMenu,
                        media.size.height,
                      ),
                    )
                  : media,
              child: _CadreNavigationScope(
                menuFixe: fixe,
                child: NavigatorPopHandler<Object?>(
                  onPopWithResult: (result) {
                    if (_cleCadre.currentState?.isDrawerOpen == true) {
                      _cleCadre.currentState!.closeDrawer();
                    } else {
                      _navigation.currentState?.maybePop(result);
                    }
                  },
                  child: Navigator(
                    key: _navigation,
                    onGenerateRoute: (_) => MaterialPageRoute<void>(
                      builder: (_) => widget.pageInitiale(_cleTableau),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CadreNavigationScope extends InheritedWidget {
  const _CadreNavigationScope({required this.menuFixe, required super.child});

  final bool menuFixe;

  @override
  bool updateShouldNotify(_CadreNavigationScope oldWidget) => false;
}
