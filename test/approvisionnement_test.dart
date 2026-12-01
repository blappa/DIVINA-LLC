import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/approvisionnement.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('preselects the alert article for quantity entry', (
    tester,
  ) async {
    final article = Produit('00123', 'Article en rupture', 900, 0, 'Test', 400);

    await tester.pumpWidget(
      MaterialApp(
        home: ApprovisionnementPage(
          role: 'Gestionnaire',
          produitInitial: article,
        ),
      ),
    );

    expect(find.text('Produit : Article en rupture'), findsOneWidget);
    expect(find.text('Code 00123 - Stock : 0'), findsNothing);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.labelText == 'Quantité reçue *' &&
            widget.autofocus,
      ),
      findsOneWidget,
    );
  });
}
