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
        final path = request.url.path;
        final Object result = switch (path) {
          '/rest/v1/rpc/immobilier_proprietaires_accessibles' => [
            {'proprietaire_id': 'owner', 'nom': 'Propriétaire'},
          ],
          '/rest/v1/rpc/generer_echeances_immobilier' ||
          '/rest/v1/rpc/generer_factures_recurrentes_immobilier' ||
          '/rest/v1/rpc/actualiser_notifications_immobilier' => 0,
          '/rest/v1/immobilier_immeubles' => [
            {'id': 'immeuble', 'nom': 'Immeuble Test', 'archive': false},
          ],
          '/rest/v1/immobilier_logements' => [
            {
              'id': 'a',
              'immeuble_id': 'immeuble',
              'nom': 'Logement Alpha',
              'reference': 'A-01',
              'type_logement': 'STUDIO',
              'etage': '1',
              'loyer_mensuel': 90000,
              'statut': 'OCCUPE',
              'archive': false,
            },
            {
              'id': 'b',
              'immeuble_id': 'immeuble',
              'nom': 'Logement Beta',
              'reference': 'B-02',
              'type_logement': 'APPARTEMENT',
              'etage': '2',
              'loyer_mensuel': 120000,
              'statut': 'DISPONIBLE',
              'archive': false,
            },
          ],
          '/rest/v1/immobilier_locataires' => [
            {
              'id': 'tenant',
              'logement_id': 'a',
              'prenom': 'Anne',
              'nom': 'Test',
              'archive': false,
            },
          ],
          _ => <Object>[],
        };
        return http.Response(
          jsonEncode(result),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  testWidgets('un logement se déroule et se referme au clic extérieur', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      const MaterialApp(
        home: ImmobilierPage(
          role: 'ADMINISTRATEUR',
          section: 'Immeubles et logements',
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Logement Alpha · Studio'));
    await tester.pumpAndSettle();
    expect(find.text('A-01'), findsOneWidget);
    expect(find.text('Anne Test'), findsOneWidget);

    await tester.ensureVisible(find.text('Logement Beta · Appartement'));
    await tester.tap(find.text('Logement Beta · Appartement'));
    await tester.pumpAndSettle();
    expect(find.text('A-01'), findsNothing);
    expect(find.text('B-02'), findsOneWidget);

    await tester.ensureVisible(find.text('Logement Alpha · Studio'));
    await tester.tap(find.text('Logement Alpha · Studio'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Logement Alpha · Studio'));
    await tester.pumpAndSettle();
    expect(find.text('A-01'), findsNothing);

    await tester.tap(find.text('Logement Beta · Appartement'));
    await tester.pumpAndSettle();
    expect(find.text('B-02'), findsOneWidget);
    await tester.tap(find.text('Immobilier').first);
    await tester.pumpAndSettle();
    expect(find.text('B-02'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('le tableau du logement reste accessible sur mobile', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 1200);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      const MaterialApp(
        home: ImmobilierPage(
          role: 'ADMINISTRATEUR',
          section: 'Immeubles et logements',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Logement Alpha · Studio'));
    await tester.tap(find.text('Logement Alpha · Studio'));
    await tester.pumpAndSettle();
    expect(find.text('A-01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
