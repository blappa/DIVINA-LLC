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

  /// Signale le clavier aux pages qui adaptent leurs commandes à sa présence.
  static bool clavierVisible(BuildContext context) {
    final cadre = context
        .dependOnInheritedWidgetOfExactType<_CadreNavigationScope>();
    return cadre?.clavierVisible ??
        (MediaQuery.viewInsetsOf(context).bottom > 0);
  }

  /// Actualise la copie du menu lorsque la page initiale change ses entrées.
  static void actualiserMenu(BuildContext context) {
    context
        .getInheritedWidgetOfExactType<_CadreNavigationScope>()
        ?.actualiserMenu();
  }

  /// Referme le menu latéral après un choix. Un menu fixe reste ouvert.
  static void fermerMenu(BuildContext context, {required bool dansCadre}) {
    final cadre = context
        .getInheritedWidgetOfExactType<_CadreNavigationScope>();
    if (cadre?.menuFixe == true) return;
    Navigator.of(context, rootNavigator: dansCadre).pop();
  }

  /// Ouvre une page dans le contenu du cadre, sous son menu et son en-tête.
  static Future<T?> ouvrirPage<T>(BuildContext context, Widget page) {
    final cadre = context
        .getInheritedWidgetOfExactType<_CadreNavigationScope>();
    final navigateur = cadre?.navigationKey.currentState;
    final route = MaterialPageRoute<T>(builder: (_) => page);
    if (navigateur != null) return navigateur.push<T>(route);
    return Navigator.of(context).push<T>(route);
  }

  /// Revient au contenu principal avant de sélectionner une section du menu.
  static void revenirPageInitiale(BuildContext context) {
    context
        .getInheritedWidgetOfExactType<_CadreNavigationScope>()
        ?.navigationKey
        .currentState
        ?.popUntil((route) => route.isFirst);
  }

  @override
  State<CadreNavigation> createState() => _CadreNavigationState();
}

class _CadreNavigationState extends State<CadreNavigation> {
  final _cleCadre = GlobalKey<ScaffoldState>();
  final _cleTableau = GlobalKey<ScaffoldState>();
  final _navigation = GlobalKey<NavigatorState>();

  void _actualiserMenu() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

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
    const largeurMenu = 260.0;
    final afficherMenu = fixe && menu != null;
    return _CadreNavigationScope(
      menuFixe: fixe,
      clavierVisible: MediaQuery.viewInsetsOf(context).bottom > 0,
      navigationKey: _navigation,
      actualiserMenu: _actualiserMenu,
      child: Scaffold(
        key: _cleCadre,
        appBar: widget.barre,
        drawer: fixe ? null : menu,
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (afficherMenu) SizedBox(width: largeurMenu, child: menu),
            Expanded(
              child: Builder(
                builder: (context) {
                  // Le Scaffold a déjà déduit le clavier de ce corps.
                  final media = MediaQuery.of(context);
                  return MediaQuery(
                    data: afficherMenu
                        ? media.copyWith(
                            size: Size(
                              media.size.width - largeurMenu,
                              media.size.height,
                            ),
                          )
                        : media,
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
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CadreNavigationScope extends InheritedWidget {
  const _CadreNavigationScope({
    required this.menuFixe,
    required this.clavierVisible,
    required this.navigationKey,
    required this.actualiserMenu,
    required super.child,
  });

  final bool menuFixe;
  final bool clavierVisible;
  final GlobalKey<NavigatorState> navigationKey;
  final VoidCallback actualiserMenu;

  @override
  bool updateShouldNotify(_CadreNavigationScope oldWidget) =>
      clavierVisible != oldWidget.clavierVisible;
}
