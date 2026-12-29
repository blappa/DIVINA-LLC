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
  Map<String, dynamic>? validation;
  Map<String, dynamic>? rejet;
  bool echec = false;
  final action = <String, dynamic>{
    'id': 'action',
    'proprietaire_id': 'owner',
    'gestionnaire_id': 'manager',
    'type_action': 'CONTRAT_INITIAL',
    'titre': 'Créer un contrat de location',
    'details': 'Contrat initial',
    'statut': 'EN_ATTENTE_PROPRIETAIRE',
    'soumise_le': '2026-12-28T10:00:00Z',
    'donnees': {
      'locataire_id': 'tenant',
      'date_debut': '2026-01-01',
      'date_fin': '2026-12-31',
      'premiere_echeance': '2026-01-01',
      'loyer_mensuel': 90000,
      'montant_caution': 90000,
      'frequence': 'MENSUELLE',
      'montant_verse': 180000,
      'versement_confirme': true,
      'date_versement': '2026-01-01',
      'mode_paiement': 'ESPECE',
      'reference_versement': 'REF',
      'index_eau': 0,
      'index_electricite': 0,
    },
  };
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        final path = request.url.path;
        if (path == '/rest/v1/rpc/valider_contrat_immobilier_modifie') {
          validation = jsonDecode(request.body) as Map<String, dynamic>;
          if (echec) {
            return http.Response(
              jsonEncode({
                'message': 'La date de fin est invalide.',
                'code': '22023',
              }),
              400,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            'null',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (path == '/rest/v1/rpc/traiter_action_immobilier_gestionnaire') {
          rejet = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response(
            'null',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        final Object result = switch (path) {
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

  group('verrouillage des contrats immobiliers', () {
    final aujourdHui = DateTime(2026, 12, 29);

    test('un premier contrat passé non confirmé reste modifiable', () {
      expect(
        contratImmobilierVerrouilleParFinOuCloture(
          statut: 'TERMINE',
          confirmeParProprietaire: false,
          dateFin: DateTime(2026, 9, 10),
          aujourdHui: aujourdHui,
        ),
        isFalse,
      );
    });

    test('un contrat passé déjà confirmé reste verrouillé', () {
      expect(
        contratImmobilierVerrouilleParFinOuCloture(
          statut: 'TERMINE',
          confirmeParProprietaire: true,
          dateFin: DateTime(2026, 9, 10),
          aujourdHui: aujourdHui,
        ),
        isTrue,
      );
    });

    test('un contrat rompu confirmé reste verrouillé', () {
      expect(
        contratImmobilierVerrouilleParFinOuCloture(
          statut: 'RUPTURE',
          confirmeParProprietaire: true,
          dateFin: DateTime(2027, 9, 10),
          aujourdHui: aujourdHui,
        ),
        isTrue,
      );
    });
  });

  for (final role in ['PROPRIETAIRE', 'ADMINISTRATEUR']) {
    testWidgets('$role corrige et valide le contrat en attente', (
      tester,
    ) async {
      validation = null;
      echec = false;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 1000);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          home: ImmobilierPage(
            role: role,
            section: 'Locataires',
            actionInitialeId: 'action',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final loyer = find.widgetWithText(TextFormField, 'Loyer mensuel (FCFA)');
      expect(loyer, findsOneWidget);
      await tester.enterText(loyer, '100000');
      await tester.ensureVisible(find.text('Valider').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Valider').first);
      await tester.pumpAndSettle();
      expect(validation?['p_action_id'], 'action');
      expect((validation?['p_modifications'] as Map)['loyer_mensuel'], 100000);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('le bouton du contrat remonte au formulaire de validation', (
    tester,
  ) async {
    echec = false;
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 1000);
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
    final ligne = find.textContaining('Contrat du ');
    await tester.ensureVisible(ligne);
    await tester.pumpAndSettle();
    await tester.tap(ligne);
    await tester.pumpAndSettle();
    final bouton = find.text('Procéder à la validation');
    await tester.ensureVisible(bouton);
    await tester.pumpAndSettle();
    await tester.tap(bouton);
    await tester.pumpAndSettle();
    expect(
      tester
          .getTopLeft(find.text('Modifier les informations avant validation'))
          .dy,
      lessThan(350),
    );
    expect(find.text('Valider'), findsOneWidget);
    expect(find.text('Rejeter'), findsOneWidget);
  });

  testWidgets(
    'une erreur de validation propose un motif modifiable avant rejet',
    (tester) async {
      validation = null;
      rejet = null;
      echec = true;
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1200, 1000);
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
      await tester.ensureVisible(find.text('Valider').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Valider').first);
      await tester.pumpAndSettle();
      final motif = find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            widget.decoration?.hintText == 'Motif si rejet (facultatif)...',
      );
      expect(
        tester.widget<TextField>(motif).controller?.text,
        contains('date de fin'),
      );
      await tester.enterText(motif, 'Veuillez vérifier les dates.');
      await tester.tap(find.text('Rejeter').first);
      await tester.pumpAndSettle();
      expect(rejet?['p_motif'], 'Veuillez vérifier les dates.');
      expect(rejet?['p_accepter'], false);
    },
  );
}
