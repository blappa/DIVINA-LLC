import 'package:divina_shopping/cadre_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final largeur in [1200.0, 400.0]) {
    testWidgets('actualise le menu immobilier à $largeur pixels', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(largeur, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          home: CadreNavigation(
            barre: AppBar(title: const Text('Profil')),
            pageInitiale: (cle) => _MenuDynamique(cle: cle),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Modifier accès'));
      await tester.pumpAndSettle();
      if (largeur < 1000) {
        tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
        await tester.pumpAndSettle();
      }
      expect(find.text('Immobilier'), findsOneWidget);
      if (largeur < 1000) {
        tester.state<ScaffoldState>(find.byType(Scaffold).first).closeDrawer();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Modifier accès'));
      await tester.pumpAndSettle();
      if (largeur < 1000) {
        tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
        await tester.pumpAndSettle();
      }
      expect(find.text('Immobilier'), findsNothing);
    });

    testWidgets('le menu revient à la section immobilière à $largeur pixels', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(largeur, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        const MaterialApp(home: _NavigationImmobiliereTest()),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ouvrir détail'));
      await tester.pumpAndSettle();
      expect(find.text('Détail'), findsOneWidget);
      if (largeur < 1000) {
        tester.state<ScaffoldState>(find.byType(Scaffold).first).openDrawer();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.text('Locataires'));
      await tester.pumpAndSettle();
      expect(find.text('Section : Locataires'), findsOneWidget);
      expect(find.text('Détail'), findsNothing);
    });
  }
}

class _NavigationImmobiliereTest extends StatefulWidget {
  const _NavigationImmobiliereTest();
  @override
  State<_NavigationImmobiliereTest> createState() =>
      _NavigationImmobiliereTestState();
}

class _NavigationImmobiliereTestState
    extends State<_NavigationImmobiliereTest> {
  String section = 'Tableau de bord';
  @override
  Widget build(BuildContext context) => CadreNavigation(
    barre: AppBar(title: const Text('Navigation')),
    pageInitiale: (cle) => StatefulBuilder(
      builder: (context, refresh) => Scaffold(
        key: cle,
        drawer: Drawer(
          child: ListView(
            children: [
              ListTile(
                title: const Text('Locataires'),
                onTap: () {
                  CadreNavigation.fermerMenu(context, dansCadre: true);
                  CadreNavigation.revenirPageInitiale(context);
                  refresh(() => section = 'Locataires');
                  CadreNavigation.actualiserMenu(context);
                },
              ),
            ],
          ),
        ),
        body: Column(
          children: [
            Text('Section : $section'),
            TextButton(
              onPressed: () => CadreNavigation.ouvrirPage(
                context,
                const Scaffold(body: Text('Détail')),
              ),
              child: const Text('Ouvrir détail'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _MenuDynamique extends StatefulWidget {
  const _MenuDynamique({required this.cle});
  final GlobalKey<ScaffoldState> cle;

  @override
  State<_MenuDynamique> createState() => _MenuDynamiqueState();
}

class _MenuDynamiqueState extends State<_MenuDynamique> {
  bool actif = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    key: widget.cle,
    drawer: Drawer(
      child: Column(children: [if (actif) const Text('Immobilier')]),
    ),
    body: TextButton(
      onPressed: () {
        setState(() => actif = !actif);
        CadreNavigation.actualiserMenu(context);
      },
      child: const Text('Modifier accès'),
    ),
  );
}
