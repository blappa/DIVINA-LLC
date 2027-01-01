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
  var retard = 10;
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        final Object result = switch (request.url.path) {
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
              'date_entree': '2026-12-21',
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
          '/rest/v1/immobilier_v_contrats_resume' => [
            {
              'id': 'new-contract',
              'contrat_precedent_id': 'old-contract',
              'locataire_id': 'tenant',
              'proprietaire_id': 'owner',
              'logement_id': 'unit',
              'date_debut': '2026-12-21',
              'date_fin': '2027-03-21',
              'statut': 'ACTIF',
              'archive': false,
              'montant_total_attendu': 300,
              'montant_verse': 100,
              'montant_restant': 200,
              'renouvellement_fin_precedente': '2026-12-20',
              'renouvellement_effectue_le': retard > 0
                  ? '2026-12-30'
                  : '2026-12-20',
              'jours_retard_renouvellement': retard,
            },
          ],
          '/rest/v1/immobilier_v_echeances' => [
            {
              'id': 'due',
              'contrat_id': 'new-contract',
              'proprietaire_id': 'owner',
              'locataire_id': 'tenant',
              'logement_id': 'unit',
              'date_limite': '2026-12-21',
              'montant_attendu': 100,
              'montant_paye': 100,
              'montant_restant': 0,
              'statut': 'PAYEE',
              'jours_retard': 0,
            },
          ],
          '/rest/v1/immobilier_paiements' => [
            {
              'id': 'payment',
              'proprietaire_id': 'owner',
              'locataire_id': 'tenant',
              'echeance_id': 'due',
              'date_paiement': '2026-12-21',
              'montant': 100,
              'sens': 'ENTREE',
              'nature': 'LOYER',
              'mode_paiement': 'ESPECE',
              'renouvellement_contrat_id': 'new-contract',
              'jours_retard_renouvellement': retard,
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

  for (final jours in [10, 0]) {
    testWidgets(
      'historique et paiement du renouvellement : $jours jours de retard',
      (tester) async {
        retard = jours;
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 1600);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          const MaterialApp(
            home: ImmobilierPage(
              role: 'PROPRIETAIRE',
              section: 'Locataires',
              locataireInitialId: 'tenant',
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text('Renouvelé en retard · 10 j'),
          jours > 0 ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('Retard · 10 j'),
          jours > 0 ? findsOneWidget : findsNothing,
        );
        expect(find.text('LOYER · +100 FCFA'), findsOneWidget);
        expect(find.text('Total paiement : 100 FCFA'), findsOneWidget);
        await tester.ensureVisible(find.text('Paiements'));
        await tester.tap(find.text('Paiements'));
        await tester.pumpAndSettle();
        expect(
          find.text('Retard · 10 j'),
          jours > 0 ? findsOneWidget : findsNothing,
        );
        expect(find.text('Total paiement : 100 FCFA'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
}
