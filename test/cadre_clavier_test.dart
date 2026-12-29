import 'package:divina_shopping/cadre_navigation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final largeur in [412.0, 1200.0]) {
    testWidgets(
      'le cadre ne redimensionne le formulaire qu’une fois ($largeur)',
      (tester) async {
        const hauteur = 800.0;
        const clavier = 360.0;
        const contenu = ValueKey('contenu-formulaire');
        var insetPage = -1.0;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(largeur, hauteur);
        tester.view.padding = const FakeViewPadding(top: 24);
        tester.view.viewPadding = const FakeViewPadding(top: 24);
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            home: CadreNavigation(
              barre: AppBar(title: const Text('Profil')),
              pageInitiale: (cle) => Scaffold(
                key: cle,
                drawer: const Drawer(child: Text('Menu latéral')),
                body: Builder(
                  builder: (context) {
                    return TextButton(
                      onPressed: () => CadreNavigation.ouvrirPage<void>(
                        context,
                        Builder(
                          builder: (context) {
                            insetPage = MediaQuery.viewInsetsOf(context).bottom;
                            return Scaffold(
                              appBar: AppBar(title: const Text('Formulaire')),
                              body: const SingleChildScrollView(
                                key: contenu,
                                child: Column(
                                  children: [
                                    TextField(
                                      decoration: InputDecoration(
                                        labelText: 'Nom',
                                      ),
                                    ),
                                    SizedBox(height: 700),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                      child: const Text('Ouvrir'),
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ouvrir'));
        await tester.pumpAndSettle();
        final champ = find.byType(TextField);
        final viewport = find.byKey(contenu);
        final navigateur = find.byType(Navigator).last;
        final avant = tester.getRect(viewport);
        await tester.showKeyboard(champ);
        tester.view.viewInsets = const FakeViewPadding(bottom: clavier);
        await tester.pumpAndSettle();

        final apres = tester.getRect(viewport);
        debugPrint(
          'largeur=$largeur, clavier=$clavier, insetPage=$insetPage, '
          'navigateur=${tester.getRect(navigateur)}, viewportAvant=$avant, '
          'viewportAprès=$apres, champ=${tester.getRect(champ)}',
        );
        expect(champ, findsOneWidget);
        expect(insetPage, 0);
        expect(apres.height, closeTo(avant.height - clavier, 1));
        expect(apres.bottom, closeTo(hauteur - clavier, 1));
        expect(champ.hitTestable(), findsOneWidget);
        if (largeur >= 1000) {
          expect(find.text('Menu latéral'), findsOneWidget);
          expect(apres.left, 260);
        }
        await tester.enterText(champ, 'Saisie conservée');
        tester.view.viewInsets = const FakeViewPadding();
        await tester.pumpAndSettle();
        expect(tester.getRect(viewport), avant);
        expect(find.text('Saisie conservée'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  }
}
