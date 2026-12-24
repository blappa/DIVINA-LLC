import 'package:divina_shopping/ligne_copiable.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('copie la valeur sans ouvrir la ligne sur petit écran', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    String? texteCopie;
    var ouvertures = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (appel) async {
        if (appel.method == 'Clipboard.setData') {
          texteCopie = (appel.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: InkWell(
            onTap: () => ouvertures++,
            child: const Column(
              children: [
                LigneCopiable(
                  valeur: 'CV-123',
                  libelle: 'la référence',
                  enfant: Text('Commande CV-123'),
                ),
                LigneCopiable(
                  valeur: '0123456789',
                  libelle: 'le code-barres',
                  enfant: Text('Code-barres : 0123456789'),
                ),
                LigneCopiable(
                  valeur: null,
                  libelle: 'la référence',
                  enfant: Text('Sans référence'),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.byTooltip('Copier la référence'));
    await tester.pump();
    expect(texteCopie, 'CV-123');
    expect(ouvertures, 0);
    expect(find.text('Copie effectuée'), findsOneWidget);

    await tester.tap(find.byTooltip('Copier le code-barres'));
    await tester.pump();
    expect(texteCopie, '0123456789');
    expect(ouvertures, 0);
    expect(find.byTooltip('Copier la référence'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
