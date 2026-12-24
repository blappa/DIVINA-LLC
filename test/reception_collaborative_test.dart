import 'package:divina_shopping/reception_collaborative.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('affiche les participants et leur statut de scan', (
    tester,
  ) async {
    final presence = PresenceReception('commande');
    addTearDown(presence.dispose);
    presence.participants = const [
      ParticipantReception(
        id: '1',
        nom: 'Jean Dupont',
        role: 'PROPRIETAIRE',
        scan: false,
      ),
      ParticipantReception(
        id: '2',
        nom: 'Marie Kouam',
        role: 'GESTIONNAIRE',
        scan: true,
      ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: AvatarsReception(presence: presence)),
      ),
    );
    expect(find.text('JD'), findsOneWidget);
    expect(find.text('MK'), findsOneWidget);
    expect(find.byIcon(Icons.qr_code_scanner), findsOneWidget);
    await tester.tap(find.byType(AvatarsReception));
    await tester.pumpAndSettle();
    expect(find.text('Jean Dupont'), findsOneWidget);
    expect(find.text('Marie Kouam'), findsOneWidget);
    expect(find.text('Propriétaire · Visualise la commande'), findsOneWidget);
    expect(find.text('Gestionnaire · Scanne en direct'), findsOneWidget);
  });
}
