import 'dart:convert';

import 'package:divina_shopping/indicateurs_article.dart';
import 'package:divina_shopping/notifications_demandes_code_barres.dart';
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
  var statut = 'VALIDEE';
  var confirmee = false;
  var erreurConfirmation = false;
  var confirmations = 0;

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
        Object? resultat;
        switch (request.url.path) {
          case '/rest/v1/rpc/get_etat_demandes_code_barres':
            resultat = [
              {
                'demande_id': 'demande',
                'article_code': '001',
                'demandeur_nom': 'Auteur',
                'statut': statut,
                'a_moi': true,
                'confirme_le': confirmee ? '2026-12-25T00:00:00Z' : null,
              },
            ];
          case '/rest/v1/rpc/get_notifications_demandes_code_barres':
            resultat = [
              {
                'id': 'notification',
                'demande_id': 'demande',
                'article_code': '001',
                'produit': 'Article',
                'demandeur_nom': 'Auteur',
                'statut': statut,
                'ancien_code': '001',
                'nouveau_code': statut == 'VALIDEE' ? '002' : null,
                'lue_le': confirmee ? '2026-12-25T00:00:00Z' : null,
                'doit_confirmer': !confirmee,
              },
            ];
          case '/rest/v1/rpc/marquer_notification_demande_code_barres':
            resultat = null;
          case '/rest/v1/rpc/confirmer_decision_code_barres':
            if (erreurConfirmation) {
              return http.Response(
                jsonEncode({'message': 'Confirmation indisponible'}),
                500,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            expect(jsonDecode(request.body), {'p_demande_id': 'demande'});
            confirmations++;
            confirmee = true;
            resultat = null;
          default:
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

  setUp(() {
    statut = 'VALIDEE';
    confirmee = false;
    erreurConfirmation = false;
    confirmations = 0;
  });

  for (final etat in ['VALIDEE', 'REFUSEE']) {
    testWidgets('la décision $etat reste signalée jusqu’à confirmation', (
      tester,
    ) async {
      statut = etat;
      final controleur = ControleurAlertesArticles();
      addTearDown(controleur.dispose);
      await controleur.actualiser();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AlertesArticle(
              stock: 10,
              controleur: controleur,
              code: '001',
              role: 'VENDEUR',
            ),
          ),
        ),
      );
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isTrue);
      await tester.tap(find.byTooltip('Alertes de l’article'));
      await tester.pumpAndSettle();
      expect(
        find.text(
          etat == 'VALIDEE'
              ? 'Demande de code-barres validée'
              : 'Demande de code-barres rejetée',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('CONFIRMER LA DÉCISION'));
      await tester.pumpAndSettle();
      expect(confirmations, 1);
      expect(find.text('Décision confirmée'), findsOneWidget);
      expect(find.text('CONFIRMER LA DÉCISION'), findsNothing);
      expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isFalse);
    });
  }

  testWidgets('une erreur de confirmation reste visible et signalée', (
    tester,
  ) async {
    erreurConfirmation = true;
    final controleur = ControleurAlertesArticles();
    addTearDown(controleur.dispose);
    await controleur.actualiser();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: AlertesArticle(
            stock: 10,
            controleur: controleur,
            code: '001',
            role: 'GESTIONNAIRE',
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Alertes de l’article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER LA DÉCISION'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Impossible de confirmer'), findsOneWidget);
    expect(tester.widget<Badge>(find.byType(Badge)).isLabelVisible, isTrue);
    expect(confirmations, 0);
  });

  testWidgets('le vendeur confirme aussi depuis la notification', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: NotificationsDemandesCodeBarresPage(role: 'VENDEUR'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER LA DÉCISION'));
    await tester.pumpAndSettle();
    expect(confirmations, 1);
    expect(find.byIcon(Icons.notifications_none), findsOneWidget);
  });
}
