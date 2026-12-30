import 'package:divina_shopping/catalogue_public_editor.dart';
import 'package:divina_shopping/presence_catalogue.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const _moi = '00000000-0000-4000-8000-000000000001';
const _invite = '00000000-0000-4000-8000-000000000002';

Widget _page(EtatPresenceCatalogue etat) => MaterialApp(
  home: Scaffold(
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: CartePresenceCatalogue(etat: etat, sessionId: _moi),
    ),
  ),
);

void main() {
  testWidgets('ne prétend pas être seul avant la synchronisation', (
    tester,
  ) async {
    await tester.pumpWidget(_page(const EtatPresenceCatalogue()));
    expect(find.text('Connexion à la présence en direct…'), findsOneWidget);
    expect(find.text('1 en ligne'), findsNothing);
    expect(find.textContaining('Vous êtes seul(e)'), findsNothing);
  });

  testWidgets('avatar personnel, arrivée d’un invité et retour seul', (
    tester,
  ) async {
    await tester.pumpWidget(
      _page(
        const EtatPresenceCatalogue(
          statut: StatutPresenceCatalogue.enLigne,
          participants: [_moi],
        ),
      ),
    );
    expect(find.text('1 en ligne'), findsOneWidget);
    expect(find.text('Vous'), findsOneWidget);
    expect(find.text('Vous êtes seul(e) sur ce catalogue'), findsOneWidget);
    expect(find.byTooltip('Vous · seul(e) sur ce catalogue'), findsOneWidget);

    await tester.pumpWidget(
      _page(
        const EtatPresenceCatalogue(
          statut: StatutPresenceCatalogue.enLigne,
          participants: [_moi, _invite],
          message: 'Une personne vient de rejoindre le catalogue.',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 en ligne'), findsOneWidget);
    expect(
      find.text('Une personne vient de rejoindre le catalogue.'),
      findsOneWidget,
    );
    expect(find.byTooltip('Participant anonyme · en ligne'), findsOneWidget);

    await tester.pumpWidget(
      _page(
        const EtatPresenceCatalogue(
          statut: StatutPresenceCatalogue.enLigne,
          participants: [_moi],
          message: 'Vous êtes de nouveau seul(e) sur ce catalogue.',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 en ligne'), findsOneWidget);
    expect(find.textContaining('de nouveau seul(e)'), findsOneWidget);
  });

  testWidgets('retire le compteur périmé pendant une coupure', (tester) async {
    var relance = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CartePresenceCatalogue(
            etat: const EtatPresenceCatalogue(
              statut: StatutPresenceCatalogue.indisponible,
              participants: [_moi, _invite],
            ),
            sessionId: _moi,
            onReessayer: () => relance = true,
          ),
        ),
      ),
    );
    expect(find.text('2 en ligne'), findsNothing);
    expect(find.text('Présence momentanément indisponible'), findsOneWidget);
    await tester.tap(find.byTooltip('Actualiser la présence'));
    expect(relance, isTrue);
  });

  for (final largeur in [320.0, 390.0, 1280.0, 1366.0, 1920.0]) {
    testWidgets('les avatars et le compteur restent lisibles à $largeur px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(largeur, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        _page(
          EtatPresenceCatalogue(
            statut: StatutPresenceCatalogue.enLigne,
            participants: [_moi, ...List.generate(19, (i) => 'invite-$i')],
            message: 'Une personne vient de rejoindre le catalogue.',
          ),
        ),
      );
      expect(find.text('20 en ligne'), findsOneWidget);
      expect(find.text(largeur < 600 ? '+18' : '+16'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('affiche le texte approuvé sans débordement avec le clavier', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    tester.view.viewInsets = const FakeViewPadding(bottom: 320);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpWidget(
      const MaterialApp(home: CataloguePublicEditorPage(partageId: 'test')),
    );
    expect(
      find.text(
        'Cet espace est dédié aux personnes invitées à contribuer à la mise à jour des informations des articles. Saisissez le code reçu avec le lien pour accéder au catalogue et apporter votre aide.',
      ),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('OUVRIR LE CATALOGUE'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
