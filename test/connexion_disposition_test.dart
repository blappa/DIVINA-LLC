import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/biometric_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';

void main() {
  testWidgets('retire Désactiver sans déplacer le contenu', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      const MaterialApp(
        builder: _avecTexteReduit,
        home: MobileStyleWelcomePage(),
      ),
    );
    await tester.pumpAndSettle();
    final dynamic etat = tester.state(find.byType(MobileStyleWelcomePage));
    etat.setState(() {
      etat.typesBiometriques = [BiometricType.fingerprint];
      etat.identifiantsBiometriques = const BiometricCredentials(
        email: 'test',
        password: 'test',
        role: 'VENDEUR',
      );
    });
    await tester.pumpAndSettle();
    expect(find.text('Désactiver'), findsNothing);
    expect(find.text('EMPREINTE'), findsOneWidget);
    expect(tester.getRect(find.textContaining('Connecte-toi avec')).top, 821);
  });
  for (final taille in [const Size(390, 844), const Size(1280, 800)]) {
    testWidgets('disposition connexion $taille', (tester) async {
      await tester.binding.setSurfaceSize(taille);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        const MaterialApp(home: MobileStyleWelcomePage()),
      );
      await tester.pumpAndSettle();
      final titre = tester.getRect(find.text('DIVINA LLC'));
      final connexion = tester.getRect(find.text('CONNEXION'));
      final email = tester.getRect(
        find.widgetWithText(TextField, 'Adresse e-mail'),
      );
      final mdp = tester.getRect(
        find.widgetWithText(TextField, 'Mot de passe'),
      );
      expect(find.text('D'), findsNothing);
      expect(email.top, taille.width < 600 ? 230 : 339);
      expect(mdp.top, taille.width < 600 ? 304 : 413);
      expect(titre.top, taille.width < 600 ? 64 : 173);
      expect(titre.center.dx, closeTo(taille.width / 2, 0.1));
      expect(connexion.center.dx, closeTo(taille.width / 2, 0.1));
      expect((titre.top + connexion.bottom) / 2, closeTo(email.top - 127, 0.1));
    });
  }
}

Widget _avecTexteReduit(BuildContext context, Widget? child) => MediaQuery(
  data: MediaQuery.of(
    context,
  ).copyWith(textScaler: const TextScaler.linear(.8)),
  child: child!,
);
