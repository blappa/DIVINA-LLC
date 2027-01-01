import 'dart:convert';

import 'package:divina_shopping/immobilier.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Storage extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> setItem({required String key, required String value}) async {}
  @override
  Future<void> removeItem({required String key}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        final Object resultat = switch (request.url.path) {
          '/rest/v1/rpc/immobilier_proprietaires_accessibles' => [
            {'proprietaire_id': 'owner', 'nom': 'Propriétaire'},
          ],
          '/rest/v1/rpc/generer_echeances_immobilier' ||
          '/rest/v1/rpc/generer_factures_recurrentes_immobilier' ||
          '/rest/v1/rpc/generer_factures_loyer_immobilier' ||
          '/rest/v1/rpc/traiter_retards_immobilier' ||
          '/rest/v1/rpc/actualiser_notifications_immobilier' => 0,
          '/rest/v1/immobilier_depenses' => [
            for (var n = 1; n <= 3; n++)
              {
                'id': 'depense-$n',
                'proprietaire_id': 'owner',
                'description': 'Réparation numéro $n',
                'categorie': 'Plomberie',
                'date_depense': '2027-01-0${4 - n}',
                'montant': n * 10000,
                'statut_validation': n == 2
                    ? 'EN_ATTENTE_PROPRIETAIRE'
                    : 'VALIDEE',
              },
          ],
          _ => <Object>[],
        };
        return http.Response(
          jsonEncode(resultat),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  Future<void> ouvrir(
    WidgetTester tester,
    double largeur, {
    String role = 'PROPRIETAIRE',
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(largeur, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: ImmobilierPage(role: role, section: 'Dépenses immobilières'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('RÉESSAYER'), findsNothing);
  }

  for (final largeur in [320.0, 390.0]) {
    testWidgets(
      'téléphone $largeur px : aperçu en haut, navigation et fermeture',
      (tester) async {
        await ouvrir(tester, largeur);
        expect(find.text('DÉPENSE IMMOBILIÈRE'), findsNothing);
        final derniere = find.byKey(const ValueKey('depense-liste-depense-3'));
        await tester.ensureVisible(derniere);
        await tester.tap(derniere);
        await tester.pumpAndSettle();
        final apercu = find.byKey(const ValueKey('depense-detail-depense-3'));
        expect(apercu, findsOneWidget);
        expect(
          tester.getTopLeft(apercu).dy,
          lessThan(tester.getTopLeft(find.text('Dépenses enregistrées')).dy),
        );
        expect(find.text('3 / 3'), findsOneWidget);
        expect(
          tester
              .widget<IconButton>(
                find.widgetWithIcon(IconButton, Icons.chevron_right),
              )
              .onPressed,
          isNull,
        );
        final fermer = find.byTooltip('Fermer l’aperçu de la dépense');
        expect(tester.getRect(fermer).top, greaterThanOrEqualTo(0));
        await tester.tap(find.byTooltip('Dépense précédente'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('depense-detail-depense-2')),
          findsOneWidget,
        );
        expect(find.text('2 / 3'), findsOneWidget);
        expect(find.text('Valider'), findsOneWidget);
        expect(find.text('Refuser'), findsOneWidget);
        await tester.tap(find.byTooltip('Dépense suivante'));
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('depense-detail-depense-3')),
          findsOneWidget,
        );
        await tester.tap(fermer);
        await tester.pumpAndSettle();
        expect(find.text('DÉPENSE IMMOBILIÈRE'), findsNothing);
        expect(find.text('Dépenses enregistrées'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  testWidgets('ordinateur : liste et aperçu restent côte à côte', (
    tester,
  ) async {
    await ouvrir(tester, 1366);
    final apercu = find.byKey(const ValueKey('depense-detail-depense-1'));
    expect(apercu, findsOneWidget);
    expect(
      tester.getTopLeft(apercu).dx,
      greaterThan(tester.getTopLeft(find.text('Dépenses enregistrées')).dx),
    );
    expect(find.byTooltip('Fermer l’aperçu de la dépense'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'gestionnaire : la navigation conserve les droits de validation',
    (tester) async {
      await ouvrir(tester, 390, role: 'GESTIONNAIRE');
      final depense = find.byKey(const ValueKey('depense-liste-depense-2'));
      await tester.ensureVisible(depense);
      await tester.tap(depense);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('depense-detail-depense-2')),
        findsOneWidget,
      );
      expect(find.text('Valider'), findsNothing);
      expect(find.text('Refuser'), findsNothing);
      expect(find.text('Imprimer'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
