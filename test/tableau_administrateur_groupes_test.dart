import 'dart:convert';

import 'package:divina_shopping/tableau_administrateur_groupes.dart';
import 'package:flutter/material.dart';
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
  final appels = <String>[];
  final appelsCa = <(String, String, String, String)>[];
  final mouvements = <Map<String, dynamic>>[];
  var variation = 0;

  setUp(() {
    variation = 0;
    FlutterSecureStorage.setMockInitialValues({});
  });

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
        if (request.url.path == '/rest/v1/groupes') {
          resultat = [
            {'id': 'g1', 'label': 'Groupe A'},
            {'id': 'g2', 'label': 'Groupe B'},
          ];
        } else if (request.url.path ==
            '/rest/v1/rpc/dashboard_administrateur_groupe') {
          final groupe =
              (jsonDecode(request.body) as Map)['p_groupe_id'] as String;
          appels.add(groupe);
          resultat = {
            'ventes_jour': (groupe == 'g1' ? 1000 : 2000) + variation,
            'cout_jour': 400,
            'depenses_jour': 100,
            'recompenses_jour': 20,
            'ventes_mois': 5000,
            'cout_mois': 2000,
            'depenses_mois': 500,
            'operations_sans_groupe': 0,
          };
        } else if (request.url.path ==
            '/rest/v1/rpc/dashboard_ca_detail_administrateur_groupe') {
          final params = jsonDecode(request.body) as Map<String, dynamic>;
          final groupe = params['p_groupe_id'] as String;
          final mois = params['p_mois'] as String;
          final periode = params['p_periode'] as String;
          final debut = params['p_date'] as String;
          appelsCa.add((groupe, mois, periode, debut));
          final total = switch (periode) {
            'week' => groupe == 'g1' ? 111 : 222,
            'month' => groupe == 'g1' ? 333 : 444,
            _ => groupe == 'g1' ? 555 : 666,
          };
          resultat = {
            'ca_periode': total,
            'ca_precedent': 100,
            'benefice_net': 50,
            'jours': [
              {
                'date': '${mois.substring(0, 8)}15',
                'total': groupe == 'g1' ? 77 : 88,
              },
            ],
          };
        } else if (request.url.path ==
            '/rest/v1/rpc/tresorerie_administrateur_groupe') {
          final groupe =
              (jsonDecode(request.body) as Map)['p_groupe_id'] as String;
          resultat = {
            'soldes': {'ESPECE': groupe == 'g1' ? 9100 : 9200, 'MOMO': 0},
            'mouvements': [
              {
                'id': 'm-$groupe',
                'type': 'VERSEMENT',
                'montant': 50,
                'compte_source_type': null,
                'compte_dest_type': 'ESPECE',
                'description': 'Dépôt $groupe',
                'created_at': '2026-12-20T10:00:00',
                'numero_commande': null,
                'numero_depense': null,
                'date_comptable': '2026-12-20T10:00:00+00:00',
                'groupe_id': groupe,
              },
            ],
            'retraits': [],
            'depenses': [],
            'recompenses': [],
          };
        } else if (request.url.path ==
            '/rest/v1/rpc/enregistrer_mouvement_administrateur_groupe') {
          mouvements.add(jsonDecode(request.body) as Map<String, dynamic>);
          resultat = '00000000-0000-4000-8000-000000000001';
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

  testWidgets('affiche et synchronise les performances du groupe choisi', (
    tester,
  ) async {
    appels.clear();
    appelsCa.clear();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TableauAdministrateurGroupes()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 000 FCFA'), findsOneWidget);
    expect(find.text('600 FCFA'), findsOneWidget);
    expect(find.text('60.0 %'), findsOneWidget);
    expect(find.text('520 FCFA'), findsOneWidget);
    expect(find.text('333 FCFA'), findsOneWidget);
    expect(find.text('Chiffre d’affaires - Mois'), findsOneWidget);
    expect(find.text('Bénéfice net : 50 FCFA'), findsOneWidget);
    expect(find.text('C.A. 77 FCFA'), findsOneWidget);
    await tester.ensureVisible(
      find.byType(DropdownButtonFormField<String>).first,
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groupe B').last);
    await tester.pumpAndSettle();
    expect(find.text('2 000 FCFA'), findsOneWidget);
    expect(find.text('444 FCFA'), findsOneWidget);
    expect(find.text('C.A. 88 FCFA'), findsOneWidget);
    expect(find.text('C.A. 77 FCFA'), findsNothing);
    variation = 100;
    await tester.tap(find.text('SYNCHRONISER'));
    await tester.pumpAndSettle();
    expect(find.text('2 100 FCFA'), findsOneWidget);
    expect(appels, ['g1', 'g2', 'g2']);
    expect(appelsCa.map((appel) => appel.$1), ['g1', 'g2', 'g2']);
  });

  testWidgets('le calendrier charge le mois précédent du groupe choisi', (
    tester,
  ) async {
    appelsCa.clear();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TableauAdministrateurGroupes()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final moisInitial = appelsCa.last.$2;
    await tester.ensureVisible(find.byTooltip('Mois précédent'));
    await tester.tap(find.byTooltip('Mois précédent'));
    await tester.pumpAndSettle();
    expect(appelsCa.last.$1, 'g1');
    expect(appelsCa.last.$2, isNot(moisInitial));
    expect(find.text('C.A. 77 FCFA'), findsOneWidget);
  });

  testWidgets('la carte admin navigue sans déplacer le calendrier', (
    tester,
  ) async {
    appelsCa.clear();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TableauAdministrateurGroupes()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final moisCalendrier = appelsCa.last.$2;
    final suivante = find.byKey(const ValueKey('navigation_ca_suivante'));
    final precedente = find.byKey(const ValueKey('navigation_ca_precedente'));
    expect(tester.widget<IconButton>(suivante).onPressed, isNull);
    final moisCarte = appelsCa.last.$4;
    await tester.ensureVisible(precedente);
    await tester.tap(precedente);
    await tester.pumpAndSettle();
    expect(appelsCa.last.$4, isNot(moisCarte));
    expect(appelsCa.last.$2, moisCalendrier);
    await tester.tap(suivante);
    await tester.pumpAndSettle();
    expect(appelsCa.last.$4, moisCarte);
    final semaine = find.text('Semaine');
    await tester.ensureVisible(semaine);
    await tester.tap(semaine);
    await tester.pumpAndSettle();
    expect(appelsCa.last.$3, 'week');
    expect(find.text('Chiffre d’affaires - Semaine'), findsOneWidget);
    expect(find.text('111 FCFA'), findsOneWidget);
    expect(
      find.text('+11 FCFA (+11.0%) vs semaine précédente'),
      findsOneWidget,
    );
  });

  testWidgets('trésorerie et historique suivent le groupe et enregistrent', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(800, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    String segment(Map<String, dynamic> valeur) =>
        base64Url.encode(utf8.encode(jsonEncode(valeur))).replaceAll('=', '');
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'access_token':
            '${segment({'alg': 'HS256'})}.'
            '${segment({'sub': 'admin', 'exp': 4102444800})}.signature',
        'token_type': 'bearer',
        'refresh_token': 'refresh',
        'user': {
          'id': 'admin',
          'aud': 'authenticated',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-12-01T00:00:00Z',
        },
      }),
    );
    mouvements.clear();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TableauAdministrateurGroupes()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Groupe'), findsOneWidget);
    expect(find.text('9 100 FCFA'), findsOneWidget);
    expect(find.text('Dépôt g1'), findsOneWidget);
    expect(find.text('Total des entrées'), findsNothing);
    final historique = tester.getBottomLeft(find.text('Dépôt g1')).dy;
    final chiffreAffaires = tester
        .getTopLeft(find.text('Chiffre d’affaires - Mois'))
        .dy;
    final calendrier = tester.getTopLeft(find.text('📅 Calendrier CA')).dy;
    expect(historique, lessThan(chiffreAffaires));
    expect(chiffreAffaires, lessThan(calendrier));

    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groupe B').last);
    await tester.pumpAndSettle();
    expect(find.text('9 200 FCFA'), findsOneWidget);
    expect(find.text('Dépôt g2'), findsOneWidget);
    expect(find.text('Dépôt g1'), findsNothing);

    await tester.tap(find.text('Dépôt'));
    await tester.enterText(
      find.widgetWithText(TextField, 'Montant (FCFA)'),
      '1500',
    );
    await tester.pump();
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(mouvements.single['p_groupe_id'], 'g2');
    expect(mouvements.single['p_type'], 'VERSEMENT');
    expect(mouvements.single['p_montant'], 1500);
    expect(mouvements.single['p_compte_dest_type'], 'MOMO');
    expect(mouvements.single['p_compte_source_type'], isNull);
  });

  testWidgets('restaure le groupe choisi après remontage du dashboard', (
    tester,
  ) async {
    String segment(Map<String, dynamic> valeur) =>
        base64Url.encode(utf8.encode(jsonEncode(valeur))).replaceAll('=', '');
    await Supabase.instance.client.auth.recoverSession(
      jsonEncode({
        'access_token':
            '${segment({'alg': 'HS256'})}.'
            '${segment({'sub': 'admin', 'exp': 4102444800})}.signature',
        'token_type': 'bearer',
        'refresh_token': 'refresh',
        'user': {
          'id': 'admin',
          'aud': 'authenticated',
          'app_metadata': <String, dynamic>{},
          'user_metadata': <String, dynamic>{},
          'created_at': '2026-12-01T00:00:00Z',
        },
      }),
    );
    const stockage = FlutterSecureStorage();
    const cle = 'divina.admin.dashboard.groupe.admin';
    await stockage.delete(key: cle);
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TableauAdministrateurGroupes()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('1 000 FCFA'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<String>).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groupe B').last);
    await tester.pumpAndSettle();
    expect(find.text('2 000 FCFA'), findsOneWidget);
    expect(find.text('Dépôt g2'), findsOneWidget);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    expect(await stockage.read(key: cle), 'g2');

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(child: TableauAdministrateurGroupes()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('2 000 FCFA'), findsOneWidget);
    expect(find.text('Dépôt g2'), findsOneWidget);
  });
}
