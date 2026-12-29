import 'dart:convert';

import 'package:divina_shopping/commandes_fournisseur.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/publicites.dart';
import 'package:divina_shopping/simulation_objectif.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _utilisateur = '00000000-0000-4000-8000-000000000101';
const _employe = 'proprietaire-test';

const formulairesClavier = <({String nom, String champ, Widget page})>[
  (
    nom: 'Bon fournisseur',
    champ: 'Rechercher un article ou un code-barres',
    page: NouveauBonCommandePage(),
  ),
  (
    nom: 'Vente nouvelle',
    champ: 'Nom du client *',
    page: NouvelleCommandeVentePage(role: 'PROPRIETAIRE'),
  ),
  (
    nom: 'Vente à modifier',
    champ: 'Nom du client *',
    page: NouvelleCommandeVentePage(
      role: 'PROPRIETAIRE',
      commandeExistante: {
        'id': 'vente-test',
        'client': 'Client test',
        'adresse_livraison': 'Adresse test',
        'statut': 'A_VALIDER',
        'updated_at': '2026-12-15T00:00:00Z',
        'frais_livraison': 0,
      },
      lignesExistantes: [
        {
          'id': 'ligne-test',
          'code': 'article-test',
          'produit': 'Article test',
          'quantite': 1,
          'prix_unitaire': 500,
        },
      ],
    ),
  ),
  (
    nom: 'Publicité à modifier',
    champ: 'Nom de la publicité (optionnel)',
    page: PubliciteEditeurPage(role: 'PROPRIETAIRE', id: 'pub-test'),
  ),
  (
    nom: 'Simulation',
    champ: 'Montant visé (FCFA)',
    page: SimulationObjectifPage(),
  ),
];

Future<void> preparerFormulairesClavier() async {
  await Supabase.initialize(
    url: 'https://example.invalid',
    publishableKey: 'test-key',
    authOptions: const FlutterAuthClientOptions(
      localStorage: EmptyLocalStorage(),
      pkceAsyncStorage: _StockageTest(),
      persistSession: false,
      detectSessionInUri: false,
    ),
    httpClient: MockClient((request) async {
      final contenu = switch (request.url.pathSegments.last) {
        'token' => _session(),
        'employes' => [
          {
            'id': _employe,
            'auth_user_id': _utilisateur,
            'nom': 'Test',
            'prenom': 'Profil',
            'role': 'PROPRIETAIRE',
            'actif': true,
            'date_entree': '2026-01-01',
          },
        ],
        'droits_modules_profils' => [
          {'id': _employe, 'commerce': true},
        ],
        'fournisseurs' => [
          {
            'id': 'fournisseur-test',
            'nom': 'Fournisseur test',
            'localisation': 'CAMEROUN',
          },
        ],
        'get_taux_change_usd' => 600,
        'publicites' => [
          {
            'id': 'pub-test',
            'nom': 'Publicité test',
            'cree_par': _employe,
            'publicite_articles': [],
          },
        ],
        'count_brouillons_vente' => 0,
        'count_commandes_vente_by_publicite' => 0,
        'get_lien_publicite_recu' => null,
        _ => <Object>[],
      };
      return http.Response(
        jsonEncode(contenu),
        200,
        request: request,
        headers: {'content-type': 'application/json', 'content-range': '0-0/0'},
      );
    }),
  );
  await Supabase.instance.client.auth.signInWithPassword(
    email: 'test@example.invalid',
    password: 'test',
  );
}

Map<String, Object> _session() {
  final charge = base64Url
      .encode(
        utf8.encode(
          jsonEncode({
            'sub': _utilisateur,
            'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
          }),
        ),
      )
      .replaceAll('=', '');
  return {
    'access_token': 'eyJhbGciOiJub25lIn0.$charge.test',
    'refresh_token': 'refresh-token',
    'token_type': 'bearer',
    'expires_in': 3600,
    'user': {
      'id': _utilisateur,
      'aud': 'authenticated',
      'role': 'authenticated',
      'app_metadata': <String, Object>{},
      'user_metadata': <String, Object>{},
      'created_at': '2026-01-01T00:00:00Z',
    },
  };
}

class _StockageTest extends GotrueAsyncStorage {
  const _StockageTest();

  @override
  Future<String?> getItem({required String key}) async => null;

  @override
  Future<void> removeItem({required String key}) async {}

  @override
  Future<void> setItem({required String key, required String value}) async {}
}
