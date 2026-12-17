import 'package:divina_shopping/liste_cinq_elements.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('affiche cinq éléments puis permet de voir les suivants', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topCenter,
            child: ListeCinqElements(
              elements: [
                for (var i = 1; i <= 7; i++)
                  SizedBox(height: i == 1 ? 80 : 50, child: Text('Élément $i')),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(ListeCinqElements)).height, 280);
    expect(find.byType(Scrollbar), findsOneWidget);
    await tester.drag(find.byType(ListView), const Offset(0, -200));
    await tester.pumpAndSettle();
    expect(find.text('Élément 7'), findsOneWidget);
  });

  testWidgets('ne limite pas une liste de cinq éléments', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeCinqElements(
            elements: [for (var i = 1; i <= 5; i++) Text('Élément $i')],
          ),
        ),
      ),
    );
    expect(find.byType(Scrollbar), findsNothing);
    expect(find.text('Élément 5'), findsOneWidget);
  });
}
