import 'dart:convert';

import 'package:divina_shopping/commandes_vente.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final modifications = <Map<String, dynamic>>[];
  final validations = <Map<String, dynamic>>[];
  var avecEmployeEtLigne = false;

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _StockageTest(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        Object? result;
        switch (request.url.path) {
          case '/rest/v1/commandes_vente_lignes':
            result = avecEmployeEtLigne
                ? [
                    {
                      'id': 'ligne',
                      'produit': 'Article',
                      'code': '123',
                      'quantite': 1,
                      'prix_unitaire': 500,
                    },
                  ]
                : [];
          case '/rest/v1/employes':
            result = avecEmployeEtLigne
                ? [
                    {
                      'id': 'employe',
                      'prenom': 'Test',
                      'nom': 'Vendeur',
                      'role': 'VENDEUR',
                      'actif': true,
                    },
                  ]
                : [];
          case '/rest/v1/rpc/get_suivi_commandes_vente':
            result = [];
          case '/rest/v1/rpc/get_livraison_commande_vente':
            result = null;
          case '/rest/v1/rpc/modifier_frais_livraison_commande_vente':
            final params = jsonDecode(request.body) as Map<String, dynamic>;
            modifications.add(params);
            result = {
              'frais_livraison': params['p_frais'],
              'total': 500 + (params['p_frais'] as int),
            };
          case '/rest/v1/rpc/valider_commande_vente':
            validations.add(jsonDecode(request.body) as Map<String, dynamic>);
            result = {};
          default:
            throw StateError('Requête inattendue : ${request.url.path}');
        }
        return http.Response(
          jsonEncode(result),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    modifications.clear();
    validations.clear();
    avecEmployeEtLigne = false;
  });

  Widget page(String role, String statut) => MaterialApp(
    home: DetailCommandeVentePage(
      role: role,
      commande: {
        'id': 'commande',
        'reference': 'CV-TEST',
        'client': 'Client',
        'adresse_livraison': 'Adresse',
        'statut': statut,
        'montant_marchandise': 500,
        'frais_livraison': 100,
        'total': 600,
      },
    ),
  );

  testWidgets('le propriétaire modifie les frais et voit le total recalculé', (
    tester,
  ) async {
    await tester.pumpWidget(page('PROPRIETAIRE', 'EN_ATTENTE'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('MODIFIER LE COÛT DE LIVRAISON'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), '-1');
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(modifications, isEmpty);
    expect(find.textContaining('montant entier positif'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), '250');
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(modifications, [
      {'p_commande_id': 'commande', 'p_frais': 250},
    ]);
    expect(find.text('250 FCFA'), findsOneWidget);
    expect(find.text('750 FCFA'), findsOneWidget);
  });

  testWidgets('la validation utilise le coût modifié sans champ en double', (
    tester,
  ) async {
    avecEmployeEtLigne = true;
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    expect(find.text('Coût de livraison validé (FCFA)'), findsNothing);
    await tester.tap(find.text('MODIFIER LE COÛT DE LIVRAISON'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Coût de livraison (FCFA)'),
      '250',
    );
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byType(CheckboxListTile),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('VALIDER ET ENVOYER POUR LIVRAISON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    expect(validations.single['p_frais_livraison'], 250);
  });

  testWidgets('la validation conserve le coût initial non modifié', (
    tester,
  ) async {
    avecEmployeEtLigne = true;
    await tester.pumpWidget(page('PROPRIETAIRE', 'A_VALIDER'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byType(CheckboxListTile),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.byType(CheckboxListTile));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.text('VALIDER ET ENVOYER POUR LIVRAISON'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('VALIDER ET ENVOYER POUR LIVRAISON'));
    await tester.pumpAndSettle();
    expect(validations.single['p_frais_livraison'], 100);
  });

  testWidgets('la modification est masquée aux vendeurs et après clôture', (
    tester,
  ) async {
    await tester.pumpWidget(page('VENDEUR', 'EN_ATTENTE'));
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE COÛT DE LIVRAISON'), findsNothing);
    await tester.pumpWidget(page('PROPRIETAIRE', 'LIVREE'));
    await tester.pumpAndSettle();
    expect(find.text('MODIFIER LE COÛT DE LIVRAISON'), findsNothing);
  });
}
