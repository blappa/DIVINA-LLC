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
  var role = 'GESTIONNAIRE';
  final appels = <String>[];

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        final path = request.url.path;
        appels.add(path);
        if (role == 'GESTIONNAIRE' &&
            path == '/rest/v1/rpc/generer_echeances_immobilier') {
          return http.Response(
            jsonEncode({
              'code': '42501',
              'message':
                  'Cette action du gestionnaire doit être validée par le propriétaire.',
            }),
            403,
            headers: {'content-type': 'application/json'},
          );
        }
        final Object result = switch (path) {
          '/rest/v1/rpc/immobilier_proprietaires_accessibles' => [
            {'proprietaire_id': 'owner', 'nom': 'Propriétaire'},
          ],
          '/rest/v1/rpc/generer_echeances_immobilier' ||
          '/rest/v1/rpc/generer_factures_recurrentes_immobilier' ||
          '/rest/v1/rpc/generer_factures_loyer_immobilier' ||
          '/rest/v1/rpc/traiter_retards_immobilier' ||
          '/rest/v1/rpc/actualiser_notifications_immobilier' => 0,
          '/rest/v1/immobilier_locataires' => [
            {
              'id': 'tenant',
              'proprietaire_id': 'owner',
              'logement_id': 'unit',
              'prenom': 'Anne',
              'nom': 'Test',
              'date_entree': '2026-10-21',
              'archive': false,
            },
          ],
          '/rest/v1/immobilier_logements' => [
            {
              'id': 'unit',
              'proprietaire_id': 'owner',
              'nom': 'Studio',
              'archive': false,
              'statut': 'OCCUPE',
            },
          ],
          '/rest/v1/immobilier_v_echeances' => [
            {
              'id': 'due',
              'proprietaire_id': 'owner',
              'locataire_id': 'tenant',
              'logement_id': 'unit',
              'date_limite': '2027-01-21',
              'periode_debut': '2027-01-21',
              'periode_fin': '2027-02-20',
              'montant_attendu': 901231,
              'montant_paye': 902342,
              'montant_restant': 903453,
              'statut': 'A_VENIR',
              'jours_retard': 0,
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

  Future<void> ouvrir(WidgetTester tester, String profil) async {
    role = profil;
    appels.clear();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1280, 1600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: ImmobilierPage(
          role: profil,
          section: 'Locataires',
          locataireInitialId: 'tenant',
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('le gestionnaire ouvre son profil sans lancer de maintenance', (
    tester,
  ) async {
    await ouvrir(tester, 'GESTIONNAIRE');
    expect(find.text('Anne Test'), findsWidgets);
    expect(find.text('RÉESSAYER'), findsNothing);
    for (final operation in [
      'generer_echeances_immobilier',
      'generer_factures_recurrentes_immobilier',
      'generer_factures_loyer_immobilier',
      'traiter_retards_immobilier',
    ]) {
      expect(appels, isNot(contains('/rest/v1/rpc/$operation')));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final profil in ['GESTIONNAIRE', 'PROPRIETAIRE', 'ADMINISTRATEUR']) {
    testWidgets(
      'échéances du profil $profil : dates, statuts et droits financiers',
      (tester) async {
        await ouvrir(tester, profil);
        await tester.ensureVisible(find.text('Échéances'));
        await tester.tap(find.text('Échéances'));
        await tester.pumpAndSettle();
        expect(find.text('Échéance du 21/01/2027'), findsOneWidget);
        expect(find.text('À venir'), findsOneWidget);
        await tester.tap(find.text('Échéance du 21/01/2027'));
        await tester.pumpAndSettle();
        expect(find.text('Date limite'), findsOneWidget);
        expect(find.text('21/01/2027'), findsOneWidget);
        if (profil == 'GESTIONNAIRE') {
          expect(find.textContaining('901 231'), findsNothing);
          expect(find.textContaining('902 342'), findsNothing);
          expect(find.textContaining('903 453'), findsNothing);
          expect(find.text('Montant attendu'), findsNothing);
          expect(find.text('Montant payé'), findsNothing);
          expect(find.text('Reste'), findsNothing);
        } else {
          expect(find.text('901 231 FCFA'), findsOneWidget);
          expect(find.text('902 342 FCFA'), findsOneWidget);
          expect(find.text('903 453 FCFA'), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
