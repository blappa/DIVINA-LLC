import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/cadre_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('le retour respecte la protection de la page ouverte', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: CadreNavigation(
          barre: AppBar(title: const Text('Profil')),
          pageInitiale: (cle) => Scaffold(
            key: cle,
            drawer: const Drawer(),
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const PopScope(
                      canPop: false,
                      child: Scaffold(body: Text('Saisie protégée')),
                    ),
                  ),
                ),
                child: const Text('Ouvrir'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Saisie protégée'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('les pages occupent la largeur disponible', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1800, 900);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        builder: cadreApplication,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute<void>(
                  builder: (context) => Scaffold(
                    body: Text('Largeur ${MediaQuery.sizeOf(context).width}'),
                  ),
                ),
              ),
              child: const Text('Ouvrir'),
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(Scaffold)).width, 1800);
    expect(tester.getTopLeft(find.byType(Scaffold)).dx, 0);
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    expect(find.text('Largeur 1800.0'), findsOneWidget);

    tester.view.physicalSize = const Size(375, 812);
    await tester.pumpAndSettle();
    expect(find.text('Largeur 375.0'), findsOneWidget);
    expect(tester.getSize(find.byType(Scaffold).last).width, 375);
    expect(tester.takeException(), isNull);
  });
}
