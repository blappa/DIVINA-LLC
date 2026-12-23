import 'package:divina_shopping/groupes.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('correspondGroupe', () {
    test('conserve tous les groupes sans filtre', () {
      expect(correspondGroupe(null, 'groupe-1'), isTrue);
    });

    test('filtre un groupe précis et les profils sans groupe', () {
      expect(correspondGroupe('groupe-1', 'groupe-1'), isTrue);
      expect(correspondGroupe('groupe-1', 'groupe-2'), isFalse);
      expect(correspondGroupe(groupeFiltreAucun, null), isTrue);
      expect(correspondGroupe(groupeFiltreAucun, 'groupe-1'), isFalse);
    });
  });

  testWidgets('le filtre reste masqué quand il est désactivé', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FiltreGroupe(
            valeur: null,
            visible: false,
            onChanged: (_) {},
          ),
        ),
      ),
    );

    expect(find.byType(DropdownButtonFormField<String?>), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
