import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/supabase_service.dart';
import 'package:divina_shopping/ventes_jour.dart';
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
  var role = 'PROPRIETAIRE';
  final requetes = <Uri>[];
  final validations = <Map<String, dynamic>>[];
  final approbations = <Map<String, dynamic>>[];
  final approbationsRecompensees = <Map<String, dynamic>>[];
  final creations = <Map<String, dynamic>>[];
  final recompenses = <Map<String, dynamic>>[];
  final depenses = [
    {
      'id': '1',
      'cree_par': 'proprietaire',
      'libelle': 'Dépense propriétaire',
      'description': 'Achat de matériel',
      'auteur': {'prenom': 'Alice', 'nom': 'Proprietaire'},
      'montant': 100,
      'created_at': '2026-12-05T12:00:00',
      'statut_validation': 'VALIDEE',
    },
    {
      'id': '2',
      'cree_par': 'gestionnaire',
      'libelle': 'Dépense gestionnaire',
      'auteur': {'prenom': 'Bob', 'nom': 'Gestionnaire'},
      'montant': 200,
      'created_at': '2026-12-06T12:00:00',
      'statut_validation': 'EN_ATTENTE_PROPRIETAIRE',
    },
    {
      'id': '3',
      'cree_par': 'vendeur',
      'libelle': 'Demande vendeur',
      'auteur': {'prenom': 'Claire', 'nom': 'Vendeur'},
      'montant': 300,
      'created_at': '2026-12-06T12:00:00',
      'statut_validation': 'EN_ATTENTE_GESTIONNAIRE',
    },
    {
      'id': '4',
      'cree_par': 'vendeur',
      'libelle': 'Ancienne dépense vendeur',
      'auteur': {'prenom': 'Claire', 'nom': 'Vendeur'},
      'montant': 400,
      'created_at': '2026-12-05T12:00:00',
      'statut_validation': 'VALIDEE',
    },
  ];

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
        Object? response;
        if (request.url.path == '/auth/v1/token') {
          final payload = base64Url
              .encode(
                utf8.encode(
                  jsonEncode({
                    'sub': '00000000-0000-4000-8000-000000000101',
                    'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
                  }),
                ),
              )
              .replaceAll('=', '');
          response = {
            'access_token': 'eyJhbGciOiJub25lIn0.$payload.test',
            'refresh_token': 'test',
            'token_type': 'bearer',
            'expires_in': 3600,
            'user': {
              'id': '00000000-0000-4000-8000-000000000101',
              'aud': 'authenticated',
              'role': 'authenticated',
              'app_metadata': <String, dynamic>{},
              'user_metadata': <String, dynamic>{},
              'created_at': '2026-01-01T00:00:00Z',
            },
          };
        } else if (request.url.path == '/rest/v1/employes') {
          response = {
            'id': role.toLowerCase(),
            'prenom': 'Test',
            'nom': 'Test',
            'role': role,
            'actif': true,
          };
        } else if (request.url.path == '/rest/v1/depenses') {
          if (request.method == 'POST') {
            creations.add(jsonDecode(request.body) as Map<String, dynamic>);
            return http.Response(
              jsonEncode({'id': 'nouvelle-depense'}),
              201,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.method == 'PATCH') {
            approbations.add(jsonDecode(request.body) as Map<String, dynamic>);
            response = [
              {'id': '2'},
            ];
          } else {
            requetes.add(request.url);
            final auteur = request.url.queryParameters['cree_par'];
            final statut = request.url.queryParameters['statut_validation'];
            response = depenses
                .where((d) {
                  if (auteur != null &&
                      auteur.startsWith('eq.') &&
                      d['cree_par'] != auteur.substring(3))
                    return false;
                  if (auteur != null &&
                      auteur.startsWith('neq.') &&
                      d['cree_par'] == auteur.substring(4))
                    return false;
                  if (statut != null &&
                      statut != 'eq.${d['statut_validation']}')
                    return false;
                  return true;
                })
                .map((d) {
                  if (role == 'GESTIONNAIRE' &&
                      d['cree_par'] != 'gestionnaire') {
                    return {...d, 'auteur': null};
                  }
                  return d;
                })
                .toList();
          }
        } else if (request.url.path ==
            '/rest/v1/rpc/obtenir_auteurs_demandes_depenses') {
          expect(role, 'GESTIONNAIRE');
          response = [
            {'employe_id': 'vendeur', 'prenom': 'Claire', 'nom': 'Vendeur'},
          ];
        } else if (request.url.path ==
            '/rest/v1/rpc/obtenir_depenses_recompensees') {
          response = recompenses;
        } else if (request.url.path ==
            '/rest/v1/rpc/obtenir_recompenses_depenses_personnelles') {
          response = recompenses;
        } else if (request.url.path == '/rest/v1/groupes') {
          response = [];
        } else if (request.url.path ==
            '/rest/v1/rpc/valider_depense_avec_recompense') {
          approbationsRecompensees.add(
            jsonDecode(request.body) as Map<String, dynamic>,
          );
          response = null;
        } else if (request.url.path ==
            '/rest/v1/rpc/traiter_depense_gestionnaire') {
          validations.add(jsonDecode(request.body) as Map<String, dynamic>);
          response = null;
        } else {
          throw StateError('Requête inattendue : ${request.url.path}');
        }
        return http.Response(
          jsonEncode(response),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'test@example.invalid',
      password: 'test-password',
    );
  });

  setUp(() {
    requetes.clear();
    validations.clear();
    approbations.clear();
    approbationsRecompensees.clear();
    creations.clear();
    recompenses.clear();
    Donnees.depenses = [];
  });

  testWidgets('ouvre uniquement la dépense ciblée', (tester) async {
    role = 'PROPRIETAIRE';
    await tester.pumpWidget(
      const MaterialApp(
        home: DepensesJourPage(role: 'PROPRIETAIRE', depenseInitialeId: '2'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Dépense gestionnaire'), findsOneWidget);
    expect(find.text('Dépense propriétaire'), findsNothing);
    expect(find.text('PARTAGER PAR WHATSAPP'), findsOneWidget);
  });

  testWidgets('un lien de dépense inaccessible ne donne aucun accès', (
    tester,
  ) async {
    role = 'VENDEUR';
    await tester.pumpWidget(
      const MaterialApp(
        home: DepensesJourPage(role: 'VENDEUR', depenseInitialeId: '1'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Dépense propriétaire'), findsNothing);
    expect(find.textContaining('accès non autorisé'), findsOneWidget);
  });

  testWidgets('le propriétaire choisit la récompense à la validation', (
    tester,
  ) async {
    role = 'PROPRIETAIRE';
    await tester.pumpWidget(
      const MaterialApp(
        home: DepensesJourPage(role: 'PROPRIETAIRE', depenseInitialeId: '2'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Valider'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    await tester.tap(find.text('ANNULER'));
    await tester.pumpAndSettle();
    expect(approbations, isEmpty);
    expect(approbationsRecompensees, isEmpty);

    await tester.tap(find.byTooltip('Valider'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Récompensé'));
    await tester.tap(find.text('VALIDER'));
    await tester.pumpAndSettle();
    expect(approbationsRecompensees, [
      {'p_depense_id': '2'},
    ]);
    expect(approbations, isEmpty);
  });

  testWidgets('le propriétaire peut valider sans récompense', (tester) async {
    role = 'PROPRIETAIRE';
    await tester.pumpWidget(
      const MaterialApp(
        home: DepensesJourPage(role: 'PROPRIETAIRE', depenseInitialeId: '2'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Valider'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER'));
    await tester.pumpAndSettle();
    expect(approbations.single['statut_validation'], 'VALIDEE');
    expect(approbationsRecompensees, isEmpty);
  });

  test('le gestionnaire ne peut pas valider avec récompense', () async {
    role = 'GESTIONNAIRE';
    await expectLater(
      Supa.validerDepense('3', recompensee: true),
      throwsStateError,
    );
    expect(validations, isEmpty);
    expect(approbationsRecompensees, isEmpty);
  });

  testWidgets('le gestionnaire valide sans choix de récompense', (
    tester,
  ) async {
    role = 'GESTIONNAIRE';
    await tester.pumpWidget(
      const MaterialApp(
        home: DepensesJourPage(role: 'GESTIONNAIRE', depenseInitialeId: '3'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Valider'));
    await tester.pumpAndSettle();
    expect(find.text('Récompensé'), findsNothing);
    expect(validations, [
      {'p_depense_id': '3', 'p_approuver': true, 'p_motif': null},
    ]);
  });

  testWidgets('la récompense est facultative et réservée au propriétaire', (
    tester,
  ) async {
    DepenseSaisie? resultat;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                resultat = await saisirNouvelleDepense(
                  context,
                  autoriserRecompense: true,
                );
              },
              child: const Text('CRÉER'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('CRÉER'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
      isFalse,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Libellé'),
      'Test',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Description (facultative)'),
      '  Détails de la dépense  ',
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Montant FCFA'),
      '100',
    );
    await tester.tap(find.text('Récompensé'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(resultat?.recompensee, isTrue);
    expect(resultat?.description, 'Détails de la dépense');

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => saisirNouvelleDepense(context),
              child: const Text('CRÉER'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('CRÉER'));
    await tester.pumpAndSettle();
    expect(find.text('Récompensé'), findsNothing);
  });

  test(
    'la dépense récompensée est transmise uniquement par le propriétaire',
    () async {
      role = 'PROPRIETAIRE';
      await Supa.ajouterDepense(
        'Test',
        100,
        'MOMO',
        description: '  Détails  ',
        recompensee: true,
      );
      expect(creations.single['recompensee'], isTrue);
      expect(creations.single['mode_retrait'], 'MOMO');
      expect(creations.single['description'], 'Détails');
      role = 'GESTIONNAIRE';
      await expectLater(
        Supa.ajouterDepense('Test', 100, 'MOMO', recompensee: true),
        throwsStateError,
      );
      expect(creations, hasLength(1));
    },
  );

  test(
    'charge le montant réellement compensé pour une dépense récompensée',
    () async {
      role = 'PROPRIETAIRE';
      depenses[0]['recompensee'] = true;
      addTearDown(() => depenses[0].remove('recompensee'));
      recompenses.add({'depense_id': '1', 'montant_recompense': 75});
      final resultat = await Supa.getDepenses();
      expect(resultat.first['montant_recompense'], 75);
      recompenses.clear();
      await expectLater(Supa.getDepenses(), throwsStateError);
    },
  );

  test('un employé charge la compensation réelle de sa dépense', () async {
    role = 'GESTIONNAIRE';
    depenses[1]['recompensee'] = true;
    addTearDown(() => depenses[1].remove('recompensee'));
    recompenses.add({'depense_id': '2', 'montant_recompense': 175});
    final resultat = await Supa.getDepenses();
    expect(resultat.single['montant_recompense'], 175);
  });

  testWidgets('affiche auteur et description et combine employé et dates', (
    tester,
  ) async {
    role = 'PROPRIETAIRE';
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() {
      depenses[2].remove('date_depense');
      depenses[3].remove('date_depense');
    });
    final maintenant = DateTime.now();
    final aujourd = DateTime(maintenant.year, maintenant.month, maintenant.day);
    final hier = aujourd.subtract(const Duration(days: 1));
    depenses[2]['date_depense'] = aujourd.toIso8601String().substring(0, 10);
    depenses[3]['date_depense'] = hier.toIso8601String().substring(0, 10);
    await tester.pumpWidget(
      const MaterialApp(home: DepensesJourPage(role: 'PROPRIETAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Créée par : Alice Proprietaire'), findsOneWidget);
    expect(find.text('Description : Achat de matériel'), findsOneWidget);
    expect(
      requetes.first.queryParameters['select'],
      contains('auteur:employes!cree_par(prenom,nom)'),
    );
    expect(find.byKey(const ValueKey('filtre-employe-depenses')), findsNothing);
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filtre-employe-depenses')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Claire Vendeur').last);
    await tester.pumpAndSettle();
    expect(find.text('Demande vendeur'), findsOneWidget);
    expect(find.text('Ancienne dépense vendeur'), findsOneWidget);
    expect(find.text('Dépense propriétaire'), findsNothing);

    await tester.tap(find.text('Date'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    final champs = find.descendant(
      of: find.byType(DateRangePickerDialog),
      matching: find.byType(TextField),
    );
    final date = '${aujourd.month}/${aujourd.day}/${aujourd.year}';
    await tester.enterText(champs.at(0), date);
    await tester.enterText(champs.at(1), date);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Demande vendeur'), findsOneWidget);
    expect(find.text('Ancienne dépense vendeur'), findsNothing);
    await tester.tap(find.text('EFFACER'));
    await tester.pumpAndSettle();
    expect(find.text('Ancienne dépense vendeur'), findsOneWidget);
  });

  testWidgets('les filtres s’appliquent aux demandes du gestionnaire', (
    tester,
  ) async {
    role = 'GESTIONNAIRE';
    addTearDown(() => depenses[2].remove('date_depense'));
    final maintenant = DateTime.now();
    final aujourd = DateTime(maintenant.year, maintenant.month, maintenant.day);
    final hier = aujourd.subtract(const Duration(days: 1));
    depenses[2]['date_depense'] = aujourd.toIso8601String().substring(0, 10);
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: DepensesJourPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Créée par : Claire Vendeur'), findsOneWidget);
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Date'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    final champs = find.descendant(
      of: find.byType(DateRangePickerDialog),
      matching: find.byType(TextField),
    );
    final date = '${hier.month}/${hier.day}/${hier.year}';
    await tester.enterText(champs.at(0), date);
    await tester.enterText(champs.at(1), date);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Demande vendeur'), findsNothing);
    await tester.tap(find.text('EFFACER'));
    await tester.pumpAndSettle();
    expect(find.text('Demande vendeur'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('filtre-employe-depenses')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bob Gestionnaire').last);
    await tester.pumpAndSettle();
    expect(find.text('Dépense gestionnaire'), findsOneWidget);
    expect(find.text('Demande vendeur'), findsNothing);
    expect(find.text('Demandes des vendeurs à valider'), findsNothing);
  });

  testWidgets('les archives combinent employé et période', (tester) async {
    role = 'PROPRIETAIRE';
    addTearDown(() {
      depenses[2].remove('date_depense');
      depenses[3].remove('date_depense');
    });
    final maintenant = DateTime.now();
    final ancien = DateTime(maintenant.year, maintenant.month - 3, 10);
    depenses[2]['date_depense'] = ancien.toIso8601String().substring(0, 10);
    depenses[3]['date_depense'] = ancien
        .add(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
    tester.view.physicalSize = const Size(1400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(
        home: DepensesJourPage(role: 'PROPRIETAIRE', archives: true),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Filtres'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('filtre-employe-depenses')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Claire Vendeur').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Date'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    final champs = find.descendant(
      of: find.byType(DateRangePickerDialog),
      matching: find.byType(TextField),
    );
    final date = '${ancien.month}/${ancien.day}/${ancien.year}';
    await tester.enterText(champs.at(0), date);
    await tester.enterText(champs.at(1), date);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(find.text('Demande vendeur'), findsOneWidget);
    expect(find.text('Ancienne dépense vendeur'), findsNothing);
  });

  testWidgets(
    'regroupe les dépenses visibles et isole les demandes à valider',
    (tester) async {
      tester.view.physicalSize = const Size(1400, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      for (final profil in ['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR']) {
        role = profil;
        requetes.clear();
        await tester.pumpWidget(
          MaterialApp(
            key: UniqueKey(),
            home: DepensesJourPage(role: profil),
          ),
        );
        await tester.pumpAndSettle();
        if (profil == 'PROPRIETAIRE') {
          expect(find.text('Dépense propriétaire'), findsOneWidget);
          expect(find.text('Dépense gestionnaire'), findsOneWidget);
          expect(find.text('Ancienne dépense vendeur'), findsOneWidget);
          expect(find.text('Total : 500 FCFA'), findsNWidgets(2));
        } else if (profil == 'GESTIONNAIRE') {
          expect(find.text('Dépense gestionnaire'), findsOneWidget);
          expect(find.text('Demandes des vendeurs à valider'), findsOneWidget);
          expect(find.text('Demande vendeur'), findsOneWidget);
          expect(find.text('Ancienne dépense vendeur'), findsNothing);
          expect(find.text('Dépense propriétaire'), findsNothing);
          expect(requetes.first.queryParameters['cree_par'], 'eq.gestionnaire');
        } else {
          expect(find.text('Ancienne dépense vendeur'), findsOneWidget);
          expect(find.text('Demande vendeur'), findsOneWidget);
          expect(find.text('Dépense gestionnaire'), findsNothing);
          expect(requetes.single.queryParameters['cree_par'], 'eq.vendeur');
          expect(find.text('2026-12-05'), findsOneWidget);
          expect(find.text('2026-12-06'), findsOneWidget);
        }
      }
    },
  );

  testWidgets('le gestionnaire refuse une demande avec un motif', (
    tester,
  ) async {
    role = 'GESTIONNAIRE';
    await tester.pumpWidget(
      const MaterialApp(home: DepensesJourPage(role: 'GESTIONNAIRE')),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Refuser'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -100));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Refuser'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('REFUSER'));
    await tester.pumpAndSettle();
    expect(find.text('Indiquez le motif du refus.'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField), 'Justificatif absent');
    await tester.tap(find.text('REFUSER'));
    await tester.pumpAndSettle();
    expect(validations, [
      {
        'p_depense_id': '3',
        'p_approuver': false,
        'p_motif': 'Justificatif absent',
      },
    ]);
  });

  testWidgets(
    'les dépenses et leurs actions restent accessibles sur téléphone',
    (tester) async {
      role = 'GESTIONNAIRE';
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        const MaterialApp(home: DepensesJourPage(role: 'GESTIONNAIRE')),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byTooltip('Refuser'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Demande vendeur'), findsOneWidget);
      expect(find.byTooltip('Valider'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
