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
      authOptions: FlutterAuthClientOptions(
        localStorage: const EmptyLocalStorage(),
        pkceAsyncStorage: _Storage(),
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        Object resultat = switch (request.url.path) {
          '/rest/v1/rpc/immobilier_proprietaires_accessibles' => [
            {'proprietaire_id': 'owner', 'nom': 'Propriétaire'},
          ],
          '/rest/v1/immobilier_immeubles' => [
            {'id': 'immeuble', 'nom': 'Immeuble', 'proprietaire_id': 'owner'},
          ],
          '/rest/v1/immobilier_logements' => [
            {
              'id': 'logement',
              'immeuble_id': 'immeuble',
              'proprietaire_id': 'owner',
              'reference': 'APT 1',
              'loyer_mensuel': 140000,
              'statut': 'DISPONIBLE',
              'archive': false,
            },
          ],
          '/rest/v1/rpc/generer_echeances_immobilier' ||
          '/rest/v1/rpc/generer_factures_recurrentes_immobilier' ||
          '/rest/v1/rpc/generer_factures_loyer_immobilier' ||
          '/rest/v1/rpc/traiter_retards_immobilier' ||
          '/rest/v1/rpc/actualiser_notifications_immobilier' => 0,
          _ => <Object>[],
        };
        if (request.headers['Accept']?.contains('pgrst.object') ?? false) {
          resultat = (resultat as List).first;
        }
        return http.Response(
          jsonEncode(resultat),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  testWidgets('le formulaire de logement propose la désactivation', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1366, 900);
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

    await tester.tap(find.text('NOUVEAU LOGEMENT'));
    await tester.pumpAndSettle();
    expect(find.text('Logement désactivé'), findsOneWidget);
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Immeuble').first);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Actions du logement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Modifier le logement'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Logement désactivé'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();

    // La désactivation existante prend le relais et demande le motif.
    expect(find.text('Désactiver le logement'), findsOneWidget);
    expect(find.text('DÉSACTIVER'), findsOneWidget);
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
