import 'dart:convert';

import 'package:divina_shopping/communication.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _Storage extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> setItem({required String key, required String value}) async {}
  @override
  Future<void> removeItem({required String key}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var modules = ['COMMERCE'];
  var role = 'PROPRIETAIRE';
  var categorie = 'ANNONCE';
  var notificationAutomatique = false;
  final sauvegardes = <Map<String, dynamic>>[];
  final appels = <String>[];
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        final path = request.url.path;
        appels.add(path);
        final Object? result = switch (path) {
          '/rest/v1/rpc/contexte_communication' => {
            'peut_creer': role != 'GESTIONNAIRE',
            'modules': {
              'COMMERCE': modules.contains('COMMERCE'),
              'IMMOBILIER': modules.contains('IMMOBILIER'),
            },
            'groupes': [
              {'id': 'groupe', 'label': 'DIVINA'},
            ],
            'proprietaires': [],
            'immeubles': [],
            'locataires': [],
          },
          '/rest/v1/rpc/lister_communications' => [
            {
              'id': 'communication',
              'source': notificationAutomatique
                  ? 'IMMOBILIER_NOTIFICATION'
                  : 'COMMUNICATION',
              'groupe_id': 'groupe',
              'groupe': 'DIVINA',
              'categorie': categorie,
              'module': modules.first,
              'libelle': 'Information du groupe',
              'description': 'Contenu de la communication',
              'created_at': '2026-12-31T12:00:00Z',
              'lue': false,
              'peut_modifier': role != 'GESTIONNAIRE',
            },
          ],
          '/rest/v1/rpc/document_notification_automatique' => {
            'source': 'IMMOBILIER_NOTIFICATION',
            'titre': 'Titre au moment de la notification',
            'description': 'Description au moment de la notification',
            'date_notification': '2026-12-31T12:00:00Z',
            'capture_origine': true,
          },
          _ => null,
        };
        if (path.endsWith('/enregistrer_communication')) {
          sauvegardes.add(
            Map<String, dynamic>.from(jsonDecode(request.body)['p_donnees']),
          );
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

  Future<void> ouvrir(
    WidgetTester tester, {
    String profil = 'PROPRIETAIRE',
    String type = 'ANNONCE',
    List<String> acces = const ['COMMERCE'],
    bool mobile = false,
    bool automatique = false,
  }) async {
    role = profil;
    categorie = type;
    modules = acces;
    notificationAutomatique = automatique;
    sauvegardes.clear();
    appels.clear();
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(mobile ? 390 : 1280, 1000);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      MaterialApp(
        home: CommunicationPage(role: role, categorie: type),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('RÉESSAYER'),
      findsNothing,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((w) => w.data)
          .join(' | '),
    );
  }

  for (final type in ['ANNONCE', 'NOTIFICATION', 'AUTRE']) {
    for (final module in ['COMMERCE', 'IMMOBILIER']) {
      testWidgets('$type : affectation automatique au seul module $module', (
        tester,
      ) async {
        await ouvrir(tester, type: type, acces: [module]);
        await tester.tap(find.byIcon(Icons.add));
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(DropdownButtonFormField<String>, 'Module'),
          findsNothing,
        );
        await tester.enterText(
          find.byType(TextField).first,
          'Nouvelle information',
        );
        await tester.tap(find.text('ENREGISTRER'));
        await tester.pumpAndSettle();
        expect(sauvegardes.single['module'], module);
        expect(sauvegardes.single['categorie'], type);
        expect(sauvegardes.single['groupe_id'], 'groupe');
        expect(appels.where((path) => path.contains('immobilier')), isEmpty);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }
  testWidgets('les deux modules autorisés peuvent être sélectionnés', (
    tester,
  ) async {
    await ouvrir(tester, acces: ['COMMERCE', 'IMMOBILIER']);
    await tester.tap(find.byIcon(Icons.add));
    await tester.pumpAndSettle();
    final champModule = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.widgetWithText(DropdownButtonFormField<String>, 'Module'),
    );
    expect(champModule, findsOneWidget);
    await tester.tap(champModule);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Immobilier').last);
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField).first,
      'Information immobilière',
    );
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(sauvegardes.single['module'], 'IMMOBILIER');
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('le gestionnaire consulte sans créer ni modifier', (
    tester,
  ) async {
    await ouvrir(tester, profil: 'GESTIONNAIRE');
    expect(find.byIcon(Icons.add), findsNothing);
    await tester.tap(find.text('Information du groupe'));
    await tester.pumpAndSettle();
    expect(find.text('Contenu de la communication'), findsOneWidget);
    expect(find.byType(PopupMenuButton<String>), findsNothing);
    expect(appels, contains('/rest/v1/rpc/lire_communication'));
    expect(find.text('Aucun document joint'), findsOneWidget);
    expect(
      appels,
      isNot(contains('/rest/v1/rpc/document_notification_automatique')),
    );
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('une notification automatique affiche son document original', (
    tester,
  ) async {
    await ouvrir(
      tester,
      type: 'NOTIFICATION',
      acces: ['IMMOBILIER'],
      automatique: true,
    );
    await tester.tap(find.text('Information du groupe'));
    await tester.pumpAndSettle();
    expect(find.text('Document automatique'), findsOneWidget);
    expect(find.text('Titre au moment de la notification'), findsOneWidget);
    expect(
      find.text('Description au moment de la notification'),
      findsOneWidget,
    );
    expect(find.byTooltip('Télécharger le document'), findsOneWidget);
    expect(appels, contains('/rest/v1/rpc/document_notification_automatique'));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('sur téléphone, aperçu au-dessus de la liste et fermeture', (
    tester,
  ) async {
    await ouvrir(tester, mobile: true);
    await tester.tap(find.text('Information du groupe'));
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.text('Contenu de la communication')).dy,
      lessThan(tester.getTopLeft(find.text('Information du groupe').last).dy),
    );
    await tester.tap(find.byTooltip('Fermer l’aperçu'));
    await tester.pumpAndSettle();
    expect(find.text('Contenu de la communication'), findsNothing);
    expect(find.text('Information du groupe'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
