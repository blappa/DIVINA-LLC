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
  late Map<String, dynamic> action;
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        final result = switch (request.url.path) {
          '/rest/v1/rpc/immobilier_proprietaires_accessibles' => [
            {'proprietaire_id': 'owner', 'nom': 'Propriétaire'},
          ],
          '/rest/v1/rpc/generer_echeances_immobilier' ||
          '/rest/v1/rpc/generer_factures_recurrentes_immobilier' ||
          '/rest/v1/rpc/actualiser_notifications_immobilier' => 0,
          '/rest/v1/rpc/actions_immobilier_historique' => [action],
          '/rest/v1/immobilier_locataires' => [
            {
              'id': 'tenant',
              'proprietaire_id': 'owner',
              'prenom': 'Anne',
              'nom': 'Test',
              'fonction': 'Étudiante',
              'telephone': '123',
              'whatsapp': '456',
              'date_entree': '2026-06-10',
              'numero_carte_identite': 'CNI-123',
              'lieu_delivrance_carte': 'Bertoua',
              'date_delivrance_carte': '2026-01-04',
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

  for (final type in [
    'LOCATAIRE_CREER',
    'LOCATAIRE_MODIFIER',
    'LOCATAIRE_ARCHIVER',
  ]) {
    testWidgets('la demande $type utilise les cartes du profil', (
      tester,
    ) async {
      final donnees = <String, dynamic>{
        'locataire_id': 'tenant',
        'prenom': 'Anne',
        'nom': 'Test',
        'fonction': 'Étudiante',
        'telephone': '123',
        'whatsapp': '456',
        'date_entree': '2026-06-10',
        'numero_carte_identite': 'CNI-123',
        'lieu_delivrance_carte': 'Bertoua',
        'date_delivrance_carte': '2026-01-04',
        'information_supplementaire': 'À conserver',
      };
      action = {
        'id': 'action',
        'proprietaire_id': 'owner',
        'gestionnaire_id': 'manager',
        'type_action': type,
        'titre': 'Modifier le profil locataire',
        'details': 'Anne Test',
        'statut': 'EN_ATTENTE_PROPRIETAIRE',
        'soumise_le': '2026-12-28T10:00:00Z',
        'donnees': type == 'LOCATAIRE_ARCHIVER'
            ? {'locataire_id': 'tenant'}
            : donnees,
      };
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 1100);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        const MaterialApp(
          home: ImmobilierPage(
            role: 'PROPRIETAIRE',
            section: 'Locataires',
            actionInitialeId: 'action',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Identité & Occupation'), findsOneWidget);
      expect(find.text('Pièce d’identité'), findsOneWidget);
      expect(find.text('CNI-123'), findsWidgets);
      expect(find.text('10/06/2026'), findsWidgets);
      expect(find.text('En attente'), findsWidgets);
      expect(find.text('Valider'), findsOneWidget);
      expect(find.text('Rejeter'), findsOneWidget);
      if (type != 'LOCATAIRE_ARCHIVER')
        expect(find.text('À conserver'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
