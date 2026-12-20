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
  Widget build(BuildContext context) => Scaffold(
    key: _cleCadre,
    appBar: widget.barre,
    drawer: _cleTableau.currentState?.widget.drawer,
    body: _CadreNavigationScope(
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
  );
}

class _CadreNavigationScope extends InheritedWidget {
  const _CadreNavigationScope({required super.child});

  @override
  bool updateShouldNotify(_CadreNavigationScope oldWidget) => false;
}
