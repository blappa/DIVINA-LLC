import 'dart:convert';

import 'package:divina_shopping/choix_payeur_facture.dart';
import 'package:divina_shopping/supabase_service.dart';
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
  final appels = <(String, Map<String, dynamic>)>[];
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _Storage(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        appels.add((
          request.url.path,
          Map<String, dynamic>.from(jsonDecode(request.body)),
        ));
        return http.Response(
          jsonEncode(
            request.url.path.endsWith(
                  '/generer_factures_recurrentes_immobilier',
                )
                ? 0
                : 'invoice-id',
          ),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });
  for (final largeur in [320.0, 800.0]) {
    testWidgets('choix exclusif et lisible du payeur sur $largeur px', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(largeur, 800);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      var valeur = 'LOCATAIRE';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, refresh) => ChoixPayeurFacture(
                valeur: valeur,
                onChanged: (v) => refresh(() => valeur = v),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.byKey(const ValueKey('payeur:DIVINA_LLC')));
      await tester.pumpAndSettle();
      expect(valeur, 'DIVINA_LLC');
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('payeur:DIVINA_LLC')),
            )
            .value,
        true,
      );
      expect(
        tester
            .widget<CheckboxListTile>(
              find.byKey(const ValueKey('payeur:LOCATAIRE')),
            )
            .value,
        false,
      );
      await tester.tap(find.byKey(const ValueKey('payeur:DIVINA_LLC')));
      await tester.pumpAndSettle();
      expect(valeur, 'DIVINA_LLC');
      await tester.tap(find.byKey(const ValueKey('payeur:LOCATAIRE')));
      await tester.pumpAndSettle();
      expect(valeur, 'LOCATAIRE');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  for (final type in ['standard', 'contrat', 'echeance']) {
    for (final payeur in ['LOCATAIRE', 'DIVINA_LLC']) {
      test(
        'la facture $type transmet le payeur $payeur sans nouveau mouvement',
        () async {
          appels.clear();
          await Supa.creerFactureImmobiliere({
            'proprietaire_id': 'owner',
            'locataire_id': 'tenant',
            'logement_id': 'unit',
            'nature': 'AUTRE_CHARGE',
            'libelle': 'Test',
            'montant': 16000,
            'payeur': payeur,
            'type_contrat': type == 'contrat',
            if (type == 'echeance') 'echeance_id': 'due',
          });
          expect(appels.length, 1);
          expect(appels.single.$2['p_payeur'], payeur);
          expect(appels.single.$2['p_montant_recu'], 0);
          expect(
            appels.single.$1,
            '/rest/v1/rpc/${switch (type) {
              'contrat' => 'creer_facture_type_contrat_immobiliere',
              'echeance' => 'creer_facture_echeance_immobiliere',
              _ => 'creer_facture_immobiliere_avec_encaissement',
            }}',
          );
        },
      );
    }
  }
  test('la facture récurrente transmet le même choix du payeur', () async {
    appels.clear();
    await Supa.creerFactureRecurrenteImmobiliere(
      proprietaireId: 'owner',
      locataireId: 'tenant',
      logementId: 'unit',
      contratId: 'contract',
      nature: 'EAU',
      libelle: 'Eau',
      premiereOccurrence: DateTime(2027, 1, 1),
      montant: 100,
      frequence: 'MENSUELLE',
      payeur: 'DIVINA_LLC',
    );
    expect(appels.first.$2['p_payeur'], 'DIVINA_LLC');
    expect(
      appels.first.$1,
      '/rest/v1/rpc/creer_facture_recurrente_immobiliere',
    );
  });
}
