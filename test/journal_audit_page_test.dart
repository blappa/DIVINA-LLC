import 'dart:convert';

import 'package:divina_shopping/journal_audit_page.dart';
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
  final requetes = <Map<String, dynamic>>[];
  var erreur = false;
  var invalide = false;
  var actionsGroupes = false;

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        expect(request.url.path, '/rest/v1/rpc/get_journal_audit_global');
        final params = jsonDecode(request.body) as Map<String, dynamic>;
        requetes.add(params);
        if (erreur) {
          return http.Response(
            '{"message":"Journal interdit"}',
            403,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        final lignes = invalide
            ? [
                {'id': 'incorrect'},
              ]
            : actionsGroupes
            ? [
                for (final (index, action) in [
                  'GROUPE_CREE',
                  'GROUPE_MODIFIE',
                  'GROUPE_DESACTIVE',
                  'GROUPE_REACTIVE',
                ].indexed)
                  {
                    'id': index + 1,
                    'date_action': '2026-12-25T10:00:00Z',
                    'action': action,
                    'acteur_nom': 'Alice Test',
                    'objet_id': 'groupe-1',
                    'avant': null,
                    'apres': {'label': 'A'},
                  },
              ]
            : params['p_avant_id'] == null
            ? [
                for (var i = 0; i < 50; i++)
                  {
                    'id': 100 - i,
                    'date_action': '2026-12-25T10:00:00Z',
                    'action': 'PRIX_ARTICLE_MODIFIE',
                    'acteur_nom': 'Alice Test',
                    'objet_id': 'article-1',
                    'avant': {'prix_vente': 100},
                    'apres': {'prix_vente': 120},
                  },
              ]
            : [
                {
                  'id': 50,
                  'date_action': '2026-12-25T10:00:00Z',
                  'action': 'STOCK_AJUSTE',
                  'acteur_nom': 'Alice Test',
                  'objet_id': 'article-2',
                  'avant': null,
                  'apres': {'variation': -2, 'motif': 'Casse'},
                },
              ];
        return http.Response(
          jsonEncode(lignes),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    requetes.clear();
    erreur = false;
    invalide = false;
    actionsGroupes = false;
  });

  testWidgets('affiche les actions de gestion des groupes', (tester) async {
    actionsGroupes = true;
    await tester.pumpWidget(const MaterialApp(home: JournalAuditPage()));
    await tester.pumpAndSettle();
    expect(find.text('Groupe créé'), findsOneWidget);
    expect(find.text('Groupe modifié'), findsOneWidget);
    expect(find.text('Groupe désactivé'), findsOneWidget);
    expect(find.text('Groupe réactivé'), findsOneWidget);
  });

  testWidgets('affiche les modifications et pagine sans répéter le curseur', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: JournalAuditPage()));
    await tester.pumpAndSettle();
    expect(find.text('Prix d’article modifié'), findsWidgets);
    await tester.tap(find.text('Prix d’article modifié').first);
    await tester.pumpAndSettle();
    expect(find.text('prix_vente : 100'), findsOneWidget);
    expect(find.text('prix_vente : 120'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('CHARGER PLUS'),
      500,
      scrollable: find
          .descendant(
            of: find.byType(JournalAuditPage),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tester.tap(find.text('CHARGER PLUS'));
    await tester.pumpAndSettle();
    expect(requetes, hasLength(2));
    expect(requetes.last['p_avant_id'], 51);
    expect(
      DateTime.parse(requetes.last['p_avant_date'] as String),
      DateTime.utc(2026, 12, 25, 10),
    );
    expect(find.text('Stock ajusté'), findsOneWidget);
    expect(find.text('CHARGER PLUS'), findsNothing);
  });

  testWidgets('affiche les erreurs et permet de réessayer', (tester) async {
    erreur = true;
    await tester.pumpWidget(const MaterialApp(home: JournalAuditPage()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Impossible de charger le journal'),
      findsOneWidget,
    );
    erreur = false;
    await tester.tap(find.text('RÉESSAYER'));
    await tester.pumpAndSettle();
    expect(find.text('Prix d’article modifié'), findsWidgets);
  });

  testWidgets('signale un événement mal formé', (tester) async {
    invalide = true;
    await tester.pumpWidget(const MaterialApp(home: JournalAuditPage()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Événement du journal invalide'),
      findsOneWidget,
    );
    expect(find.text('RÉESSAYER'), findsOneWidget);
  });
}
