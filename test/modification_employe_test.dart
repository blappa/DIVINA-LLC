import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/supabase_service.dart';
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
  final profils = <Map<String, dynamic>>[];
  final demandesReinitialisation = <Map<String, dynamic>>[];
  var confirmationReinitialisation = true;

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        if (request.url.path == '/functions/v1/generate-employee-reset-link') {
          demandesReinitialisation.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          return http.Response(
            jsonEncode({'sent': confirmationReinitialisation}),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/functions/v1/create-employee') {
          return http.Response(
            jsonEncode({
              'error':
                  'A user with this email address has already been registered',
            }),
            400,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.method, 'PATCH');
        expect(request.url.path, '/rest/v1/employes');
        final filtreId = request.url.queryParameters['id'];
        final filtreNom = request.url.queryParameters['nom'];
        final modifications = jsonDecode(request.body) as Map<String, dynamic>;
        final selection = profils.where(
          (profil) =>
              (filtreId == null || filtreId == 'eq.${profil['id']}') &&
              (filtreNom == null || filtreNom == 'eq.${profil['nom']}'),
        );
        final resultats = <Map<String, dynamic>>[];
        for (final profil in selection) {
          profil.addAll(modifications);
          resultats.add({'id': profil['id']});
        }
        return http.Response(
          jsonEncode(resultats),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    demandesReinitialisation.clear();
    confirmationReinitialisation = true;
    profils
      ..clear()
      ..addAll([
        {'id': '1', 'prenom': 'Alice', 'nom': 'Martin', 'actif': true},
        {'id': '2', 'prenom': 'Bruno', 'nom': 'Martin', 'actif': true},
      ]);
  });

  Employe employe(String id, String prenom, {bool actif = true}) => Employe(
    id: id,
    prenom: prenom,
    nom: 'Martin',
    email: '$id@example.invalid',
    role: 'GESTIONNAIRE',
    actif: actif,
    dateEntree: '2026-01-01',
  );

  test(
    'modifie seulement le profil sélectionné malgré un nom partagé',
    () async {
      await Supa.modifierEmploye(employe('1', 'Alicia'));
      expect(profils[0]['prenom'], 'Alicia');
      expect(profils[1]['prenom'], 'Bruno');

      await Supa.modifierEmploye(employe('2', 'Bruno', actif: false));
      expect(profils[0]['actif'], true);
      expect(profils[1]['actif'], false);
    },
  );

  test('signale un profil absent ou sans identifiant', () async {
    await expectLater(
      Supa.modifierEmploye(employe('3', 'Absent')),
      throwsStateError,
    );
    await expectLater(
      Supa.modifierEmploye(employe('', 'Absent')),
      throwsStateError,
    );
  });

  test('explique qu’une adresse existe déjà dans Auth', () async {
    await expectLater(
      Supa.inviterEmploye(employe('', 'Alice')),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'message',
          contains('Cette adresse e-mail est déjà associée à un compte'),
        ),
      ),
    );
  });

  test('demande au serveur autorisé l’envoi du lien employé', () async {
    await Supa.envoyerLienReinitialisationEmploye('owner');
    expect(demandesReinitialisation.single, {
      'employe_id': 'owner',
      'mode': 'email',
    });
  });

  test('signale une confirmation d’envoi invalide', () async {
    confirmationReinitialisation = false;
    await expectLater(
      Supa.envoyerLienReinitialisationEmploye('owner'),
      throwsStateError,
    );
  });
}
