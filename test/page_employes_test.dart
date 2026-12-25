import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/employes_page.dart';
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

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        if (request.url.path == '/rest/v1/groupes') {
          return http.Response(
            jsonEncode([]),
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          '{"message":"Object not found"}',
          404,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  testWidgets('la page employés affiche les données fournies', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final employe = Employe(
      id: 'employe-1',
      prenom: 'Yves',
      nom: 'Fofou',
      email: 'yves@example.com',
      role: 'GESTIONNAIRE',
      actif: true,
      dateEntree: '22/12/2026',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PageEmployes(
          administrateur: true,
          employes: () => [employe],
          libellesGroupes: () => const {},
          onNouveau: () async {},
          onModifier: (_) async {},
          onAction: (_, _) async {},
        ),
      ),
    );

    expect(find.byType(PageEmployes), findsOneWidget);
    expect(find.text('yves@example.com'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
