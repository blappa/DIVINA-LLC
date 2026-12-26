import 'dart:convert';

import 'package:divina_shopping/demandes_publicitaires.dart';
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
  final lectures = <String>[];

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
        Object resultat;
        if (request.url.path ==
            '/rest/v1/rpc/lister_notifications_demandes_publicitaires') {
          resultat = [
            {
              'id': 'n1',
              'publicite_id': 'p1',
              'message': 'Nouvelle demande',
              'reference': 'B1',
              'lue_le': null,
            },
            {
              'id': 'n2',
              'publicite_id': 'p1',
              'message': 'Demande consultée',
              'reference': 'B2',
              'lue_le': '2026-01-01T00:00:00Z',
            },
            {
              'id': 'n3',
              'publicite_id': 'p2',
              'message': 'Autre publicité',
              'reference': 'B3',
              'lue_le': null,
            },
          ];
        } else if (request.url.path ==
            '/rest/v1/rpc/lire_notification_demande_publicitaire') {
          lectures.add(
            (jsonDecode(request.body)
                    as Map<String, dynamic>)['p_notification_id']
                as String,
          );
          resultat = '';
        } else {
          throw StateError('Requête inattendue : ${request.url.path}');
        }
        return http.Response(
          jsonEncode(resultat),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  testWidgets(
    'filtre les alertes et marque la notification ouverte comme lue',
    (tester) async {
      lectures.clear();
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<Map<String, dynamic>>(
                    builder: (_) =>
                        const NotificationsDemandesPublicitairesPage(
                          publiciteId: 'p1',
                        ),
                  ),
                ),
                child: const Text('Ouvrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Ouvrir'));
      await tester.pumpAndSettle();
      expect(find.text('● Non lu'), findsOneWidget);
      expect(find.text('Lu'), findsOneWidget);
      expect(find.text('Autre publicité'), findsNothing);
      expect(
        tester
            .widget<ListTile>(
              find.ancestor(
                of: find.text('Nouvelle demande'),
                matching: find.byType(ListTile),
              ),
            )
            .tileColor,
        const Color(0xFFFFFBEB),
      );
      await tester.tap(find.text('Nouvelle demande'));
      await tester.pumpAndSettle();
      expect(lectures, ['n1']);
      expect(find.text('Ouvrir'), findsOneWidget);
    },
  );
}
