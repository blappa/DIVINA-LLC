import 'dart:convert';

import 'package:divina_shopping/configuration_page.dart';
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
  var format = <String, dynamic>{};
  final taux = <Map<String, dynamic>>[];
  final prix = <Map<String, dynamic>>[];
  final coefficients = <Map<String, dynamic>>[];
  var employes = <Map<String, dynamic>>[];
  var lecturesTaux = 0;
  final formatsEnregistres = <Map<String, dynamic>>[];
  final formatsConsultes = <Map<String, dynamic>>[];
  final formatsGroupes = <String, Map<String, dynamic>>{};
  String? groupeEnErreur;
  var coefficientEnErreur = false;

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        Object? response;
        switch (request.url.path) {
          case '/rest/v1/rpc/get_format_etiquettes_groupe':
            final valeurs = jsonDecode(request.body) as Map<String, dynamic>;
            formatsConsultes.add(valeurs);
            final groupeId = valeurs['p_groupe_id'] as String?;
            if (groupeId != null && groupeId == groupeEnErreur) {
              return http.Response(
                jsonEncode({'message': 'Format indisponible'}),
                500,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            response = formatsGroupes[groupeId] ?? format;
          case '/rest/v1/rpc/enregistrer_format_etiquettes_groupe':
            final valeurs = jsonDecode(request.body) as Map<String, dynamic>;
            formatsEnregistres.add(valeurs);
            format = {
              'largeur_mm': valeurs['p_largeur_mm'],
              'hauteur_mm': valeurs['p_hauteur_mm'],
            };
            final groupeId = valeurs['p_groupe_id'] as String?;
            if (groupeId != null && formatsGroupes.containsKey(groupeId)) {
              formatsGroupes[groupeId] = Map.of(format);
            }
            response = null;
          case '/rest/v1/groupes':
            response = [
              {'id': 'groupe-a', 'label': 'Groupe A'},
              {'id': 'groupe-b', 'label': 'Groupe B'},
            ];
          case '/rest/v1/rpc/get_taux_change_usd':
            lecturesTaux++;
            response = 600;
          case '/rest/v1/rpc/get_coefficient_vente':
            if (coefficientEnErreur) {
              return http.Response(
                jsonEncode({'message': 'Coefficient indisponible'}),
                500,
                request: request,
                headers: {'content-type': 'application/json'},
              );
            }
            response = null;
          case '/rest/v1/rpc/definir_taux_change_usd':
            taux.add(jsonDecode(request.body) as Map<String, dynamic>);
            response = null;
          case '/rest/v1/rpc/actualiser_prix_articles_coefficient':
            prix.add(jsonDecode(request.body) as Map<String, dynamic>);
            response = {'modifies': 1, 'sans_usd': 0};
          case '/rest/v1/rpc/definir_coefficient_vente':
            coefficients.add(jsonDecode(request.body) as Map<String, dynamic>);
            response = null;
          case '/rest/v1/rpc/get_articles_localisation':
            response = [];
          case '/rest/v1/parametres_ventes_directes':
            response = [
              {'autorisees': false},
            ];
          case '/rest/v1/ventes_directes_exclusions':
            response = [];
          case '/rest/v1/employes':
            response = employes;
          case '/rest/v1/rpc/obtenir_groupes_entites':
            response = [];
          default:
            return http.Response('Unexpected request', 500, request: request);
        }
        return http.Response(
          jsonEncode(response),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    format = {'largeur_mm': 30, 'hauteur_mm': 50};
    taux.clear();
    prix.clear();
    coefficients.clear();
    employes = [];
    lecturesTaux = 0;
    formatsEnregistres.clear();
    formatsConsultes.clear();
    formatsGroupes.clear();
    groupeEnErreur = null;
    coefficientEnErreur = false;
  });

  testWidgets('affiche les valeurs enregistrées et ouvre la validation', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ConfigurationPage(administrateur: true, groupeId: 'groupe-a'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(1))
          .controller!
          .text,
      '600',
    );
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(2))
          .controller!
          .text,
      '30',
    );
    expect(find.text('Montant minimum validation'), findsNothing);
    expect(find.text('Autoriser les ventes sans versement'), findsOneWidget);
    expect(find.text('ENREGISTRER'), findsOneWidget);
  });

  testWidgets('la configuration du propriétaire ne modifie pas les prix', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: ConfigurationPage(administrateur: false)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Actualiser les prix'), findsNothing);
    expect(find.text('ACTUALISER LES PRIX'), findsNothing);
    expect(find.text('Dimensions des étiquettes'), findsOneWidget);
    expect(lecturesTaux, 0);
    final largeur = find.widgetWithText(TextFormField, 'Largeur (mm)');
    await tester.ensureVisible(largeur);
    await tester.enterText(largeur, '36');
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(
      find.text('Configurations enregistrées avec succès'),
      findsOneWidget,
    );
    expect(taux, isEmpty);
    expect(prix, isEmpty);
    expect(coefficients, isEmpty);
    expect(formatsEnregistres.single['p_largeur_mm'], closeTo(36, 0.001));
    expect(formatsEnregistres.single['p_groupe_id'], isNull);
  });

  testWidgets('la configuration administrateur cible le groupe sélectionné', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ConfigurationPage(administrateur: true, groupeId: 'groupe-b'),
      ),
    );
    await tester.pumpAndSettle();
    expect(formatsConsultes.single['p_groupe_id'], 'groupe-b');
    final largeur = find.widgetWithText(TextFormField, 'Largeur (mm)');
    await tester.ensureVisible(largeur);
    await tester.enterText(largeur, '42');
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(formatsEnregistres.single['p_groupe_id'], 'groupe-b');
    expect(formatsEnregistres.single['p_largeur_mm'], closeTo(42, 0.001));
  });

  testWidgets('un administrateur choisit le groupe du format', (tester) async {
    formatsGroupes.addAll({
      'groupe-a': {'largeur_mm': 30, 'hauteur_mm': 50},
      'groupe-b': {'largeur_mm': 45, 'hauteur_mm': 55},
    });
    await tester.pumpWidget(
      const MaterialApp(home: ConfigurationPage(administrateur: true)),
    );
    await tester.pumpAndSettle();
    expect(formatsConsultes, isEmpty);
    expect(
      find.text('Sélectionnez un groupe pour configurer ses étiquettes.'),
      findsOneWidget,
    );

    final liste = find.byKey(const Key('configuration-groupe'));
    await tester.ensureVisible(liste);
    await tester.tap(liste);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groupe B').last);
    await tester.pumpAndSettle();
    expect(formatsConsultes.single['p_groupe_id'], 'groupe-b');
    final largeur = find.widgetWithText(TextFormField, 'Largeur (mm)');
    expect(tester.widget<TextFormField>(largeur).controller!.text, '45');
    await tester.enterText(largeur, '48');
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(formatsEnregistres.single['p_groupe_id'], 'groupe-b');
    expect(formatsGroupes['groupe-a']!['largeur_mm'], 30);
    expect(formatsGroupes['groupe-b']!['largeur_mm'], closeTo(48, 0.001));
  });

  testWidgets('un changement de groupe échoué ne modifie aucun format', (
    tester,
  ) async {
    groupeEnErreur = 'groupe-b';
    await tester.pumpWidget(
      const MaterialApp(home: ConfigurationPage(administrateur: true)),
    );
    await tester.pumpAndSettle();
    final liste = find.byKey(const Key('configuration-groupe'));
    await tester.ensureVisible(liste);
    await tester.tap(liste);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groupe B').last);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Impossible de charger le format'),
      findsOneWidget,
    );
    expect(
      find.text('Sélectionnez un groupe pour configurer ses étiquettes.'),
      findsOneWidget,
    );
    expect(formatsEnregistres, isEmpty);
    expect(tester.widget<DropdownButton<String>>(liste).value, isNull);
  });

  testWidgets('conserve la saisie si le chargement du nouveau groupe échoue', (
    tester,
  ) async {
    groupeEnErreur = 'groupe-b';
    await tester.pumpWidget(
      const MaterialApp(home: ConfigurationPage(administrateur: true)),
    );
    await tester.pumpAndSettle();
    final liste = find.byKey(const Key('configuration-groupe'));
    await tester.ensureVisible(liste);
    await tester.tap(liste);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groupe A').last);
    await tester.pumpAndSettle();
    final largeur = find.widgetWithText(TextFormField, 'Largeur (mm)');
    await tester.enterText(largeur, '48');
    await tester.tap(liste);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groupe B').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('CHANGER'));
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<String>>(liste).value, 'groupe-a');
    expect(tester.widget<TextFormField>(largeur).controller!.text, '48');
    expect(
      find.textContaining('Impossible de charger le format'),
      findsOneWidget,
    );
    expect(formatsEnregistres, isEmpty);
  });

  testWidgets(
    'confirme avant de perdre le format saisi en changeant de groupe',
    (tester) async {
      formatsGroupes.addAll({
        'groupe-a': {'largeur_mm': 45, 'hauteur_mm': 55},
        'groupe-b': {'largeur_mm': 45, 'hauteur_mm': 55},
      });
      await tester.pumpWidget(
        const MaterialApp(home: ConfigurationPage(administrateur: true)),
      );
      await tester.pumpAndSettle();
      final liste = find.byKey(const Key('configuration-groupe'));
      await tester.ensureVisible(liste);
      await tester.tap(liste);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Groupe B').last);
      await tester.pumpAndSettle();
      final largeur = find.widgetWithText(TextFormField, 'Largeur (mm)');
      await tester.enterText(largeur, '48');
      await tester.tap(liste);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Groupe A').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('ANNULER'));
      await tester.pumpAndSettle();
      expect(tester.widget<DropdownButton<String>>(liste).value, 'groupe-b');
      expect(tester.widget<TextFormField>(largeur).controller!.text, '48');
      await tester.tap(liste);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Groupe A').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('CHANGER'));
      await tester.pumpAndSettle();
      expect(tester.widget<DropdownButton<String>>(liste).value, 'groupe-a');
      expect(tester.widget<TextFormField>(largeur).controller!.text, '45');
      expect(formatsEnregistres, isEmpty);
    },
  );

  testWidgets('la configuration globale reste modifiable sans groupe choisi', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: ConfigurationPage(administrateur: true)),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), '650');
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(taux.single, {'p_taux': '650'});
    expect(formatsConsultes, isEmpty);
    expect(formatsEnregistres, isEmpty);
  });

  testWidgets('sélectionne le groupe sur un écran de téléphone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      const MaterialApp(home: ConfigurationPage(administrateur: true)),
    );
    await tester.pumpAndSettle();
    final liste = find.byKey(const Key('configuration-groupe'));
    await tester.ensureVisible(liste);
    await tester.tap(liste);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Groupe B').last);
    await tester.pumpAndSettle();
    expect(tester.widget<DropdownButton<String>>(liste).value, 'groupe-b');
    expect(formatsConsultes.single['p_groupe_id'], 'groupe-b');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'un format inaccessible bloque la sauvegarde jusqu’au rechargement',
    (tester) async {
      groupeEnErreur = 'groupe-b';
      await tester.pumpWidget(
        const MaterialApp(
          home: ConfigurationPage(administrateur: true, groupeId: 'groupe-b'),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Le format des étiquettes est indisponible.'),
        findsOneWidget,
      );
      final enregistrer = find.widgetWithText(FilledButton, 'ENREGISTRER');
      expect(tester.widget<FilledButton>(enregistrer).onPressed, isNull);
      groupeEnErreur = null;
      await tester.ensureVisible(find.text('RÉESSAYER'));
      await tester.tap(find.text('RÉESSAYER'));
      await tester.pumpAndSettle();
      expect(
        find.widgetWithText(TextFormField, 'Largeur (mm)'),
        findsOneWidget,
      );
      expect(tester.widget<FilledButton>(enregistrer).onPressed, isNotNull);
    },
  );

  testWidgets('affiche les exceptions employés dans la configuration', (
    tester,
  ) async {
    employes = [
      {
        'id': '1',
        'prenom': 'Alice',
        'nom': 'Test',
        'role': 'VENDEUR',
        'actif': true,
      },
    ];

    await tester.pumpWidget(
      const MaterialApp(
        home: ConfigurationPage(administrateur: true, groupeId: 'groupe-a'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Alice Test'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'affiche les exceptions en grille compacte avec défilement après 168 px',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      employes = [
        for (var i = 1; i <= 4; i++)
          {
            'id': '$i',
            'prenom': 'Employé $i',
            'nom': 'Test',
            'role': 'VENDEUR',
            'actif': true,
          },
      ];
      await tester.pumpWidget(
        const MaterialApp(
          home: ConfigurationPage(administrateur: true, groupeId: 'groupe-a'),
        ),
      );
      await tester.pumpAndSettle();
      final liste = find.byKey(const ValueKey('exceptions-employes'));
      final grille = find.descendant(
        of: liste,
        matching: find.byType(GridView),
      );
      expect(tester.getSize(grille).height, lessThanOrEqualTo(168));
      final hauteurQuatre = tester.getSize(grille).height;
      final barreDefilement = find.descendant(
        of: liste,
        matching: find.byType(Scrollbar),
      );
      expect(
        tester.widget<Scrollbar>(barreDefilement).thumbVisibility,
        isFalse,
      );

      employes = [
        ...employes,
        {
          'id': '5',
          'prenom': 'Employé 5',
          'nom': 'Test',
          'role': 'GESTIONNAIRE',
          'actif': true,
        },
      ];
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpWidget(
        const MaterialApp(
          home: ConfigurationPage(administrateur: true, groupeId: 'groupe-a'),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getSize(grille).height, 168);
      expect(tester.getSize(grille).height, greaterThan(hauteurQuatre));
      expect(tester.widget<Scrollbar>(barreDefilement).thumbVisibility, isTrue);
      await tester.drag(grille, const Offset(0, -350));
      await tester.pumpAndSettle();
      final dernier = find.byKey(const ValueKey('exception-employe-5'));
      expect(dernier, findsOneWidget);
      final interrupteur = find.descendant(
        of: dernier,
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(interrupteur).value, isTrue);
      await tester.tap(interrupteur);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(interrupteur).value, isFalse);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('prévisualise et actualise les prix avec les valeurs saisies', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ConfigurationPage(administrateur: true, groupeId: 'groupe-a'),
      ),
    );
    await tester.pumpAndSettle();

    final champs = find.byType(TextFormField);
    await tester.enterText(champs.at(0), '2');
    await tester.enterText(champs.at(1), '600');
    expect(
      find.text('Aperçu : 10 USD × 2 × 600 FCFA = 12 000 FCFA'),
      findsOneWidget,
    );

    final bouton = find.text('ACTUALISER LES PRIX');
    await tester.ensureVisible(bouton);
    await tester.tap(bouton);
    await tester.pumpAndSettle();

    expect(prix.single, {'p_taux': '600', 'p_coefficient': '2'});
    expect(coefficients, isEmpty);
    expect(find.text('Prix des articles actualisés.'), findsOneWidget);
  });

  testWidgets('affiche une erreur si le coefficient ne peut être chargé', (
    tester,
  ) async {
    coefficientEnErreur = true;
    await tester.pumpWidget(
      const MaterialApp(
        home: ConfigurationPage(administrateur: true, groupeId: 'groupe-a'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Coefficient indisponible'), findsOneWidget);
  });

  testWidgets('enregistre les prix et le coefficient en un seul appel', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ConfigurationPage(administrateur: true, groupeId: 'groupe-a'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(0), '2');
    await tester.enterText(find.byType(TextFormField).at(1), '650');
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(prix.single, {'p_taux': '650', 'p_coefficient': '2'});
    expect(coefficients, isEmpty);
    expect(taux, isEmpty);
    expect(find.text('Configurations enregistrées avec succès'), findsOne);
  });

  testWidgets('enregistre le taux sans exiger les autres champs', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: ConfigurationPage(administrateur: true, groupeId: 'groupe-a'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).at(1), '650,5');
    await tester.ensureVisible(find.text('ENREGISTRER'));
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(taux.single, {'p_taux': '650.5'});
    expect(find.text('Configurations enregistrées avec succès'), findsOne);
  });
}
