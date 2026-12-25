import 'package:divina_shopping/groupes.dart';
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
        expect(request.url.path, '/rest/v1/groupes');
        return http.Response(
          '[{"id":"groupe-1","label":"A","description":"Groupe A"}]',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  group('correspondGroupe', () {
    test('conserve tous les groupes sans filtre', () {
      expect(correspondGroupe(null, 'groupe-1'), isTrue);
    });

    test('filtre un groupe précis', () {
      expect(correspondGroupe('groupe-1', 'groupe-1'), isTrue);
      expect(correspondGroupe('groupe-1', 'groupe-2'), isFalse);
      expect(correspondGroupe('groupe-1', null), isFalse);
    });
  });

  testWidgets('le filtre ne propose pas Sans groupe', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: FiltreGroupe(valeur: null, onChanged: (_) {})),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filtre-groupe')));
    await tester.pumpAndSettle();

    expect(find.text('A'), findsOneWidget);
    expect(find.text('Sans groupe'), findsNothing);
  });

  testWidgets('le filtre reste masqué quand il est désactivé', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FiltreGroupe(valeur: null, visible: false, onChanged: (_) {}),
        ),
      ),
    );

    expect(find.byType(DropdownButtonFormField<String?>), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('un groupe ne propose pas de suppression définitive', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: GroupesPage()));
    await tester.pumpAndSettle();

    expect(find.text('A'), findsOneWidget);
    expect(find.byTooltip('Modifier'), findsOneWidget);
    expect(find.byTooltip('Supprimer'), findsNothing);
  });
}
