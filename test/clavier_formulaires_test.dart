import 'package:divina_shopping/cadre_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/formulaires_clavier.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(preparerFormulairesClavier);

  for (final formulaire in formulairesClavier) {
    testWidgets('${formulaire.nom} reste accessible pendant la saisie', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(412, 800);
      tester.view.padding = const FakeViewPadding(top: 24);
      tester.view.viewPadding = const FakeViewPadding(top: 24);
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: CadreNavigation(
            barre: AppBar(title: const Text('Profil de test')),
            pageInitiale: (_) => Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    CadreNavigation.ouvrirPage<void>(context, formulaire.page),
                child: const Text('Ouvrir le formulaire'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Ouvrir le formulaire'));
      await tester.pumpAndSettle();

      final champ = find
          .byWidgetPredicate(
            (widget) =>
                widget is TextField &&
                widget.decoration?.labelText == formulaire.champ,
          )
          .first;
      expect(champ, findsOneWidget);
      await tester.ensureVisible(champ);
      await tester.showKeyboard(champ);
      tester.view.viewInsets = const FakeViewPadding(bottom: 360);
      await tester.pumpAndSettle();

      expect(champ.hitTestable(), findsOneWidget);
      expect(tester.getRect(champ).center.dy, lessThan(440));
      await tester.enterText(champ, '1234');
      final saisie = tester.widget<EditableText>(
        find.descendant(of: champ, matching: find.byType(EditableText)),
      );
      expect(saisie.controller.text, '1234');
      expect(find.text('Profil de test'), findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding();
      await tester.pumpAndSettle();
      expect(champ.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
