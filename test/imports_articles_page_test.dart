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
  String? ligneEnErreur;
  Map<String, Object?>? articleRecherche;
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
          resultat = [
            for (final ligne in lignes)
              {
                ...ligne,
                'imports_articles':
                    ligne['imports_articles'] ??
                    {'created_at': '2026-12-24T09:00:00Z'},
              },
          ];
        } else if (request.url.path ==
            '/rest/v1/rpc/traiter_ligne_import_article') {
          final action = Map<String, dynamic>.from(jsonDecode(request.body));
          actions.add(action);
          if (action['p_ligne_id'] == ligneEnErreur) {
            return http.Response(
              jsonEncode({'message': 'Erreur simulée'}),
              400,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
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
          resultat = [
            if (request.url.queryParameters.containsKey('code') &&
                articleRecherche != null)
              articleRecherche,
          ];
        } else if (request.url.path == '/rest/v1/rpc/get_photos_article') {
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
    ligneEnErreur = null;
    articleRecherche = null;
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
    const Size(320, 640),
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
      expect(find.text('IMPORTS EN ATTENTE'), findsOneWidget);
      final titre = find.text('IMPORTS EN ATTENTE');
      final titreWidget = tester.widget<Text>(titre);
      final mesureTitre = TextPainter(
        text: TextSpan(
          text: titreWidget.data,
          style: DefaultTextStyle.of(
            tester.element(titre),
          ).style.merge(titreWidget.style),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout(maxWidth: tester.getSize(titre).width);
      expect(mesureTitre.didExceedMaxLines, isFalse);
      mesureTitre.dispose();
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('DIVINA LLC'),
        ),
        findsNothing,
      );
      expect(find.byTooltip('1 fichier(s) en attente'), findsOneWidget);
      expect(find.byTooltip('Actualiser'), findsOneWidget);
      expect(find.byTooltip('Continuer plus tard'), findsNothing);
      expect(find.byType(FilterChip), findsNothing);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byIcon(Icons.close),
        ),
        findsNothing,
      );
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

  testWidgets('la flèche ferme la page des imports', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute<void>(
                builder: (_) => const ImportsArticlesPage(),
              ),
            ),
            child: const Text('Ouvrir'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Ouvrir'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Retour'));
    await tester.pumpAndSettle();
    expect(find.text('Ouvrir'), findsOneWidget);
    expect(find.text('IMPORTS EN ATTENTE'), findsNothing);
  });

  testWidgets('regroupe les sessions distinctes et filtre par session', (
    tester,
  ) async {
    lignes
      ..clear()
      ..addAll([
        {
          'id': 'ancienne',
          'import_id': 'import-ancien',
          'numero': 2,
          'donnees': {
            'nom': 'Chemise',
            'code': '123',
            'nom_fichier_import': 'stock.xlsx',
          },
          'raison': 'CODE_INCONNU',
          'statut': 'EN_ATTENTE',
          'imports_articles': {'created_at': '2026-12-24T09:15:31Z'},
        },
        {
          'id': 'recente',
          'import_id': 'import-recent',
          'numero': 2,
          'donnees': {
            'nom': 'Jupe',
            'code': '456',
            'nom_fichier_import': 'stock.xlsx',
          },
          'raison': 'PHOTO_DIFFERENTE',
          'statut': 'EN_ATTENTE',
          'imports_articles': {'created_at': '2026-12-24T09:15:32Z'},
        },
      ]);
    await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('10:15:32 · stock.xlsx'), findsOneWidget);
    expect(find.textContaining('10:15:31 · stock.xlsx'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Jupe')).dy,
      lessThan(tester.getTopLeft(find.text('Chemise')).dy),
    );
    expect(find.text('Jupe'), findsOneWidget);
    expect(find.text('Chemise'), findsOneWidget);
    expect(find.byTooltip('2 fichier(s) en attente'), findsOneWidget);
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('10:15:32 · stock.xlsx').last);
    await tester.pumpAndSettle();
    expect(find.text('Jupe'), findsOneWidget);
    expect(find.text('Chemise'), findsNothing);
    expect(find.byTooltip('2 fichier(s) en attente'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('actualise le nombre de fichiers et non de lignes', (
    tester,
  ) async {
    lignes.addAll([
      for (final (id, importId) in [
        ('ligne-2', 'import-1'),
        ('ligne-3', 'import-2'),
        ('ligne-4', 'import-2'),
      ])
        {
          'id': id,
          'import_id': importId,
          'numero': 3,
          'donnees': {'nom': id, 'code': id},
          'raison': 'CODE_INCONNU',
          'statut': 'EN_ATTENTE',
        },
    ]);
    await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
    await tester.pumpAndSettle();
    expect(find.byTooltip('2 fichier(s) en attente'), findsOneWidget);
    lignes.removeWhere((ligne) => ligne['id'] == 'ligne-3');
    await tester.tap(find.byTooltip('Actualiser'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('2 fichier(s) en attente'), findsOneWidget);
    lignes.removeWhere((ligne) => ligne['import_id'] == 'import-2');
    await tester.tap(find.byTooltip('Actualiser'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('1 fichier(s) en attente'), findsOneWidget);
  });

  testWidgets('sépare les imports créés à la même seconde', (tester) async {
    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignes
      ..clear()
      ..addAll([
        for (final (id, nom) in [('lot-1', 'Chemise'), ('lot-2', 'Jupe')])
          {
            'id': id,
            'import_id': id,
            'numero': 2,
            'donnees': {
              'nom': nom,
              'code': id,
              'nom_fichier_import': 'stock.xlsx',
            },
            'raison': 'CODE_INCONNU',
            'statut': 'EN_ATTENTE',
            'imports_articles': {'created_at': '2026-12-24T09:15:32Z'},
          },
      ]);
    await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('10:15:32 · stock.xlsx'), findsNWidgets(2));
    expect(find.text('Chemise'), findsOneWidget);
    expect(find.text('Jupe'), findsOneWidget);
  });

  testWidgets('valide uniquement les lignes de la session confirmée', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignes
      ..clear()
      ..addAll([
        {
          'id': 'inconnu',
          'import_id': 'import-1',
          'numero': 2,
          'donnees': {'nom': 'Chemise', 'code': '123'},
          'raison': 'CODE_INCONNU',
          'statut': 'EN_ATTENTE',
        },
        {
          'id': 'photo',
          'import_id': 'import-1',
          'numero': 3,
          'donnees': {'nom': 'Jupe', 'code': '456'},
          'raison': 'PHOTO_DIFFERENTE',
          'statut': 'EN_ATTENTE',
        },
        {
          'id': 'autre',
          'import_id': 'import-2',
          'numero': 2,
          'donnees': {'nom': 'Autre', 'code': '789'},
          'raison': 'CODE_INCONNU',
          'statut': 'EN_ATTENTE',
        },
      ]);
    await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tout valider').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(actions.map((action) => action['p_action']), [
      'CREER',
      'METTRE_A_JOUR',
    ]);
    expect(lignes.single['id'], 'autre');
    expect(tester.takeException(), isNull);
  });

  testWidgets('interrompt le rejet groupé et signale une erreur', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    lignes.add({
      'id': 'ligne-2',
      'import_id': 'import-1',
      'numero': 3,
      'donnees': {'nom': 'Jupe', 'code': '456'},
      'raison': 'CODE_INCONNU',
      'statut': 'EN_ATTENTE',
    });
    ligneEnErreur = 'ligne-1';
    await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Tout rejeter'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('CONFIRMER'));
    await tester.pumpAndSettle();
    expect(actions.map((action) => action['p_ligne_id']), ['ligne-1']);
    expect(lignes, hasLength(2));
    expect(find.textContaining('Traitement impossible'), findsOneWidget);
    expect(find.textContaining('0 ligne(s) traitée(s) sur 2'), findsOneWidget);
  });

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

  testWidgets('affiche les données actuelles de l’article associé', (
    tester,
  ) async {
    (lignes.single['donnees'] as Map)['code'] = '001';
    articleRecherche = {
      'code': '001',
      'nom': 'Chemise M',
      'quantite': 5,
      'prix_achat': 400,
      'prix_vente': 900,
    };
    await tester.pumpWidget(const MaterialApp(home: ImportsArticlesPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Article existant associé'));
    await tester.pumpAndSettle();
    expect(find.text('Stock : 5'), findsOneWidget);
    expect(find.text('Achat : 400'), findsOneWidget);
    expect(find.text('Vente : 900'), findsOneWidget);
    expect(find.text('Galerie vide'), findsOneWidget);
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
    await tester.ensureVisible(find.byType(Checkbox));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Checkbox));
    await tester.tap(find.text('IMPORTER'));
    await tester.pumpAndSettle();
    expect(choix, true);
  });
}
