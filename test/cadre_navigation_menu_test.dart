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
  }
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
