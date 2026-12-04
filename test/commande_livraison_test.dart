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
  var retraitConfirme = false;
  var offreDisponible = false;
  var livraisonDirectePermise = false;
  final confirmationsDirectes = <Map<String, dynamic>>[];
  const utilisateur = '00000000-0000-4000-8000-000000000101';
  const employe = '00000000-0000-4000-8000-000000000201';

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
        Object? response;
        switch (request.url.path) {
          case '/auth/v1/token':
            final payload = base64Url
                .encode(
                  utf8.encode(
                    jsonEncode({
                      'sub': utilisateur,
                      'exp':
                          DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                    }),
                  ),
                )
                .replaceAll('=', '');
            response = {
              'access_token': 'eyJhbGciOiJub25lIn0.$payload.test',
              'refresh_token': 'refresh-token',
              'token_type': 'bearer',
              'expires_in': 3600,
              'user': {
                'id': utilisateur,
                'aud': 'authenticated',
                'role': 'authenticated',
                'app_metadata': <String, dynamic>{},
                'user_metadata': <String, dynamic>{},
                'created_at': '2026-01-01T00:00:00Z',
              },
            };
          case '/rest/v1/commandes_vente_lignes':
          case '/rest/v1/rpc/get_suivi_commandes_vente':
            response = [];
          case '/rest/v1/employes':
            response = {
              'id': employe,
              'prenom': 'Test',
              'nom': 'Vendeur',
              'email': 'test@example.invalid',
              'role': 'VENDEUR',
              'actif': true,
              'date_entree': '',
            };
          case '/rest/v1/rpc/get_livraison_commande_vente':
            response = offreDisponible
                ? {
                    'livreur_id': null,
                    'statut': 'A_ACCEPTER',
                    'accepter_avant': DateTime.now()
                        .add(const Duration(hours: 1))
                        .toIso8601String(),
                  }
                : {
                    'livreur_id': employe,
                    'statut': 'EN_COURS',
                    'livrer_avant': retraitConfirme
                        ? '2026-12-03T18:00:00Z'
                        : null,
                  };
          case '/rest/v1/rpc/peut_livrer_directement':
            response = livraisonDirectePermise;
          case '/rest/v1/rpc/confirmer_livraison_directe':
            confirmationsDirectes.add(
              jsonDecode(request.body) as Map<String, dynamic>,
            );
            response = {};
          default:
            throw StateError('Requête inattendue : ${request.url.path}');
        }
        return http.Response(
          jsonEncode(response),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'test@example.invalid',
      password: 'test-password',
    );
  });

  testWidgets('le vendeur voit Non livrée seulement après le retrait', (
    tester,
  ) async {
    Widget page() => MaterialApp(
      home: DetailCommandeVentePage(
        key: UniqueKey(),
        role: 'VENDEUR',
        commande: const {
          'id': 'commande',
          'reference': 'CV-TEST',
          'client': 'Client',
          'adresse_livraison': 'Adresse',
          'statut': 'EN_ATTENTE',
          'montant_marchandise': 500,
          'frais_livraison': 100,
          'total': 600,
        },
      ),
    );

    retraitConfirme = false;
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('NON LIVRÉE'), findsNothing);
    expect(find.text('REJETER LA LIVRAISON'), findsOneWidget);

    retraitConfirme = true;
    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.text('NON LIVRÉE'), findsOneWidget);
    expect(find.text('REJETER LA LIVRAISON'), findsOneWidget);
  });

  testWidgets('la livraison directe exige un paiement et une confirmation', (
    tester,
  ) async {
    offreDisponible = true;
    livraisonDirectePermise = true;
    confirmationsDirectes.clear();
    addTearDown(() {
      offreDisponible = false;
      livraisonDirectePermise = false;
    });
    await tester.pumpWidget(
      const MaterialApp(
        home: DetailCommandeVentePage(
          role: 'VENDEUR',
          commande: {
            'id': 'commande',
            'reference': 'CV-TEST',
            'client': 'Client',
            'adresse_livraison': 'Adresse',
            'statut': 'EN_ATTENTE',
            'montant_marchandise': 500,
            'frais_livraison': 100,
            'total': 600,
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    final bouton = find.text('ENREGISTRER LE PAIEMENT ET LA LIVRAISON DIRECTE');
    await tester.ensureVisible(bouton);
    expect(
      tester
          .widget<FilledButton>(
            find.ancestor(of: bouton, matching: find.byType(FilledButton)),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Espèces').last);
    await tester.pumpAndSettle();
    await tester.tap(bouton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('RETOUR'));
    await tester.pumpAndSettle();
    expect(confirmationsDirectes, isEmpty);
    await tester.tap(bouton);
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(confirmationsDirectes.single, {
      'p_commande_id': 'commande',
      'p_paiement': 'ESPECES',
    });
  });
}
