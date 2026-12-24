import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/imports_articles_page.dart';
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
  final lignes = <Map<String, dynamic>>[];
  final actions = <Map<String, dynamic>>[];
  final photosSupprimees = <String>[];
  String? photoASupprimer;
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
        if (request.url.path == '/rest/v1/import_articles_lignes') {
          resultat = lignes;
        } else if (request.url.path ==
            '/rest/v1/rpc/traiter_ligne_import_article') {
          final action = Map<String, dynamic>.from(jsonDecode(request.body));
          actions.add(action);
          lignes.removeWhere((ligne) => ligne['id'] == action['p_ligne_id']);
          resultat = {
            'statut': action['p_action'],
            'photo_a_supprimer': photoASupprimer,
          };
        } else if (request.method == 'DELETE' &&
            request.url.path == '/storage/v1/object/divina-images') {
          final body = Map<String, dynamic>.from(jsonDecode(request.body));
          photosSupprimees.addAll(List<String>.from(body['prefixes'] as List));
          resultat = [];
        } else if (request.url.path ==
            '/rest/v1/rpc/get_articles_localisation') {
          resultat = [];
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
  tearDownAll(() async => Supabase.instance.dispose());
  setUp(() {
    actions.clear();
    photosSupprimees.clear();
    photoASupprimer = null;
    lignes
      ..clear()
      ..add({
        'id': 'ligne-1',
        'import_id': 'import-1',
        'numero': 2,
        'donnees': {'nom': 'Chemise M', 'code': ''},
        'raison': 'SIMILAIRE',
        'detail': 'Article similaire déjà existant',
        'statut': 'EN_ATTENTE',
      });
    Donnees.produits = [Produit('001', 'Chemise M', 900, 2, 'Divers', 400)];
  });

  for (final taille in [
    const Size(390, 844),
    const Size(768, 1024),
    const Size(1280, 800),
  ]) {
    testWidgets('affiche et reprend la quarantaine à ${taille.width}', (
      tester,
    ) async {
      tester.view.physicalSize = taille;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
      await tester.pumpAndSettle();
      expect(find.text('Chemise M'), findsOneWidget);
      expect(
        find.textContaining('Article similaire déjà existant'),
        findsOneWidget,
      );
      await tester.tap(find.byTooltip('Ignorer cette ligne'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('CONFIRMER'));
      await tester.pumpAndSettle();
      expect(actions.single['p_action'], 'IGNORER');
      expect(find.text('Aucun import en attente.'), findsOneWidget);
      await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
      await tester.pumpAndSettle();
      expect(find.text('Aucun import en attente.'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('associe une ligne à un article existant', (tester) async {
    tester.view.physicalSize = const Size(390, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Rectifier ou associer'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Rechercher un article existant'),
      'Chemise',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('001'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER LA MISE À JOUR'));
    await tester.pumpAndSettle();
    expect(actions.single['p_action'], 'METTRE_A_JOUR');
    expect(actions.single['p_code'], '001');
    expect(find.text('Aucun import en attente.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('présente les résultats du lot traité', (tester) async {
    lignes.addAll([
      {
        'id': 'ligne-2',
        'import_id': 'import-1',
        'numero': 3,
        'donnees': {'nom': 'Chemise L', 'code': ''},
        'raison': 'AUCUNE',
        'statut': 'CREE',
        'code_resultat': 'IMP-test',
      },
      {
        'id': 'ligne-3',
        'import_id': 'import-1',
        'numero': 4,
        'donnees': {'nom': 'Pantalon', 'code': '123'},
        'raison': 'AUCUNE',
        'statut': 'MIS_A_JOUR',
        'code_resultat': '123',
      },
    ]);
    await tester.pumpWidget(
      const MaterialApp(home: ImportsArticlesPage(importId: 'import-1')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Rapport d’import'), findsOneWidget);
    expect(find.textContaining('Créé sans code-barres'), findsOneWidget);
    expect(find.textContaining('Mis à jour'), findsOneWidget);
    expect(find.byTooltip('Rectifier ou associer'), findsOneWidget);
  });

  testWidgets('nettoie la photo temporaire d’une ligne ignorée', (
    tester,
  ) async {
    const chemin = 'articles/galerie/temporaire.jpg';
    (lignes.single['donnees'] as Map)['photo_chemin'] = chemin;
    photoASupprimer = chemin;
    await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Ignorer cette ligne'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(photosSupprimees, [chemin]);
    expect(find.text('Aucun import en attente.'), findsOneWidget);
  });

  testWidgets('propose la vérification des photos décochée par défaut', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    bool? choix;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              choix = await showDialog<bool>(
                context: context,
                builder: (_) =>
                    const ImportOptionsArticlesDialog(nombreLignes: 1),
              );
            },
            child: const Text('Ouvrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      false,
    );
    await tester.drag(
      find.descendant(
        of: find.byType(ImportOptionsArticlesDialog),
        matching: find.byType(SingleChildScrollView),
      ),
      const Offset(0, -600),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.tap(find.text('IMPORTER'));
    await tester.pumpAndSettle();
    expect(choix, true);
  });
}
