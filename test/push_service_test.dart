import 'dart:convert';

import 'package:divina_shopping/push_service.dart';
import 'package:divina_shopping/notification_service.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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
  final appareils = <String>{};
  var echecRetrait = false;
  var echecEnregistrementApresEcriture = false;

  setUpAll(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      authOptions: FlutterAuthClientOptions(
        pkceAsyncStorage: _StockageTest(),
        persistSession: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        final jeton =
            (jsonDecode(request.body) as Map<String, dynamic>)['p_jeton']
                as String;
        if (request.url.path == '/rest/v1/rpc/retirer_appareil_push') {
          if (echecRetrait) {
            return http.Response(
              jsonEncode({'message': 'Retrait impossible'}),
              500,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          appareils.remove(jeton);
        } else if (request.url.path ==
            '/rest/v1/rpc/enregistrer_appareil_push') {
          appareils.add(jeton);
          if (echecEnregistrementApresEcriture) {
            return http.Response(
              jsonEncode({'message': 'Réponse perdue'}),
              500,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
        } else {
          throw StateError('Requête inattendue : ${request.url.path}');
        }
        return http.Response(
          'null',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  test(
    'la rotation conserve une désassociation possible après une erreur',
    () async {
      const ancien = 'ancien-jeton-push-test';
      const nouveau = 'nouveau-jeton-push-test';
      const suivant = 'suivant-jeton-push-test';
      await PushService.enregistrerJeton(ancien);
      echecRetrait = true;
      await expectLater(PushService.enregistrerJeton(nouveau), throwsException);
      expect(appareils, {ancien});

      echecRetrait = false;
      echecEnregistrementApresEcriture = true;
      await expectLater(PushService.enregistrerJeton(nouveau), throwsException);
      expect(appareils, {nouveau});

      echecEnregistrementApresEcriture = false;
      await PushService.enregistrerJeton(suivant);
      expect(appareils, {suivant});
    },
  );

  test(
    'une alerte locale est affichée une seule fois par utilisateur',
    () async {
      var affichages = 0;
      Future<void> afficher() async => affichages++;
      await Future.wait([
        NotificationService.afficherUneFois(
          'utilisateur-1',
          'evenement-1',
          afficher,
        ),
        NotificationService.afficherUneFois(
          'utilisateur-1',
          'evenement-1',
          afficher,
        ),
      ]);
      await NotificationService.afficherUneFois(
        'utilisateur-1',
        'evenement-1',
        afficher,
      );
      expect(affichages, 1);
      await NotificationService.afficherUneFois(
        'utilisateur-2',
        'evenement-1',
        afficher,
      );
      await NotificationService.afficherUneFois(
        'utilisateur-1',
        'evenement-2',
        afficher,
      );
      expect(affichages, 3);
    },
  );

  test('une alerte locale échouée peut être réessayée', () async {
    var essais = 0;
    Future<void> afficher() async {
      essais++;
      if (essais == 1) throw StateError('Affichage impossible');
    }

    await expectLater(
      NotificationService.afficherUneFois(
        'utilisateur-1',
        'evenement-erreur',
        afficher,
      ),
      throwsStateError,
    );
    await NotificationService.afficherUneFois(
      'utilisateur-1',
      'evenement-erreur',
      afficher,
    );
    expect(essais, 2);
  });

  test(
    'retire le jeton précédent après redémarrage et réponse perdue',
    () async {
      const ancien = 'ancien-jeton-push-redemarrage';
      const nouveau = 'nouveau-jeton-push-redemarrage';
      const suivant = 'suivant-jeton-push-redemarrage';
      await PushService.enregistrerJeton(ancien);
      PushService.oublierJetonEnMemoire();
      echecRetrait = true;
      await expectLater(PushService.enregistrerJeton(nouveau), throwsException);
      expect(appareils, {ancien});
      PushService.oublierJetonEnMemoire();
      echecRetrait = false;
      echecEnregistrementApresEcriture = true;
      await expectLater(PushService.enregistrerJeton(nouveau), throwsException);
      expect(appareils, {nouveau});
      PushService.oublierJetonEnMemoire();
      echecEnregistrementApresEcriture = false;
      await PushService.enregistrerJeton(suivant);
      expect(appareils, {suivant});
    },
  );
}
