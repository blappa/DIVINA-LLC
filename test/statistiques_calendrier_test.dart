import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/heure_cameroun.dart';
import 'package:divina_shopping/statistiques.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _moisFr = [
  'janvier',
  'février',
  'mars',
  'avril',
  'mai',
  'juin',
  'juillet',
  'août',
  'septembre',
  'octobre',
  'novembre',
  'décembre',
];

const _moisAbregesFr = [
  'janv.',
  'févr.',
  'mars',
  'avr.',
  'mai',
  'juin',
  'juil.',
  'août',
  'sept.',
  'oct.',
  'nov.',
  'déc.',
];

String _libelleSemaine(DateTime debut) {
  final fin = DateTime(debut.year, debut.month, debut.day + 6);
  return '${debut.day} ${_moisAbregesFr[debut.month - 1]}'
      '${debut.year != fin.year ? ' ${debut.year}' : ''} – '
      '${fin.day} ${_moisAbregesFr[fin.month - 1]} ${fin.year}';
}

String _libelleMois(DateTime debut) {
  final mois = _moisFr[debut.month - 1];
  return '${mois[0].toUpperCase()}${mois.substring(1)} ${debut.year}';
}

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
  final mouvementsCaTest = <Map<String, dynamic>>[];
  var panneDns = false;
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
        Object response;
        switch (request.url.path) {
          case '/rest/v1/rpc/obtenir_soldes_comptes':
            if (panneDns) {
              throw http.ClientException(
                "SocketException: Failed host lookup: 'example.invalid'",
                request.url,
              );
            }
            response = [
              {'type': 'ESPECE', 'solde': 0},
              {'type': 'MOMO', 'solde': 0},
            ];
          case '/rest/v1/rpc/obtenir_historique_tresorerie':
          case '/rest/v1/rpc/immobilier_proprietaires_accessibles':
            response = [];
          case '/rest/v1/rpc/obtenir_groupes_entites':
            response = [];
          case '/rest/v1/rpc/obtenir_ventes_comptables':
            response = Donnees.ventesJour
                .where((vente) => vente['is_delivery_fee'] != true)
                .toList();
          case '/rest/v1/rpc/obtenir_mouvements_ca':
            response = mouvementsCaTest;
          case '/rest/v1/commandes_vente':
            response = [
              {'id': 'cmd-1', 'reference': 'CV-TEST'},
            ];
          default:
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
  });

  testWidgets(
    'affiche un message compréhensible si le serveur est inaccessible',
    (tester) async {
      panneDns = true;
      addTearDown(() => panneDns = false);
      await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
      await tester.pumpAndSettle();
      final notification = find.byType(SnackBar);
      expect(
        find.descendant(
          of: notification,
          matching: find.textContaining('Vérifiez votre connexion Internet'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Failed host lookup'), findsNothing);
      expect(find.textContaining('example.invalid'), findsNothing);
    },
  );

  test(
    'calcule le bénéfice sur la date comptable et signale un coût absent',
    () {
      final debut = DateTime(2026, 12, 10);
      final fin = DateTime(2026, 12, 11);
      final ventes = <Map<String, dynamic>>[
        {
          'created_at': '2026-12-15T12:00:00Z',
          'date_comptable': '2026-12-10T12:00:00Z',
          'total': 1000,
          'cout': 400,
        },
        {
          'created_at': '2026-12-10T12:00:00Z',
          'date_comptable': '2026-12-11T12:00:00Z',
          'total': 1000,
          'cout': 200,
        },
      ];
      expect(calculerBeneficePeriode(ventes, debut, fin), 600);
      ventes.first['cout'] = null;
      expect(calculerBeneficePeriode(ventes, debut, fin), isNull);
    },
  );

  testWidgets('affiche bénéfice et marge selon la période sélectionnée', (
    tester,
  ) async {
    final anciennesVentes = Donnees.ventesJour;
    final anciensMouvements = Donnees.mouvementsCa;
    final ancienCaMois = Donnees.caMois;
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      Donnees.mouvementsCa = anciensMouvements;
      Donnees.caMois = ancienCaMois;
      mouvementsCaTest.clear();
    });

    final maintenant = DateTime.now().toUtc();
    final date = maintenant.toIso8601String();
    Donnees.ventesJour = [
      {
        'id': 'vente',
        'produit': 'Article',
        'qte': 1,
        'total': 1000,
        'cout': 400,
        'created_at': date,
        'date_comptable': date,
      },
    ];
    mouvementsCaTest.add({'id': 'mv', 'total': 1200, 'created_at': date});
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    expect(find.text('Bénéfice global : 600 FCFA'), findsOneWidget);
    expect(find.text('Marge globale : 50.0 %'), findsOneWidget);
    expect(find.textContaining('(+0.0%)'), findsOneWidget);
    expect(find.text('Nouveau'), findsOneWidget);
    expect(find.textContaining('mois précédent à 0'), findsNothing);
    await tester.ensureVisible(find.text('Année').first);
    await tester.tap(find.text('Année').first);
    await tester.pumpAndSettle();
    expect(find.text('Chiffre d’affaires - Année'), findsOneWidget);
    expect(find.text('Bénéfice global : 600 FCFA'), findsOneWidget);
    expect(find.text('Marge globale : 50.0 %'), findsOneWidget);
    Donnees.ventesJour.first['total'] = 1400;
    mouvementsCaTest.first['total'] = 1600;
    await tester.pump(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(find.text('Bénéfice global : 1 000 FCFA'), findsOneWidget);
    expect(find.text('Marge globale : 62.5 %'), findsOneWidget);
  });

  testWidgets('navigue les semaines du chiffre d’affaires sans futur', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciensMouvements = Donnees.mouvementsCa;
    final ancienCaMois = Donnees.caMois;
    final anciennesVentes = Donnees.ventesJour;
    addTearDown(() {
      Donnees.mouvementsCa = anciensMouvements;
      Donnees.caMois = ancienCaMois;
      Donnees.ventesJour = anciennesVentes;
      mouvementsCaTest.clear();
    });

    final maintenant = heureCameroun(DateTime.now());
    final debutSemaine = DateTime(
      maintenant.year,
      maintenant.month,
      maintenant.day,
    ).subtract(Duration(days: maintenant.weekday - 1));
    String horodatage(DateTime jour) =>
        DateTime.utc(jour.year, jour.month, jour.day, 12).toIso8601String();
    mouvementsCaTest.addAll([
      {
        'id': 'semaine-actuelle',
        'total': 2000,
        'created_at': horodatage(
          DateTime(maintenant.year, maintenant.month, maintenant.day),
        ),
      },
      {
        'id': 'semaine-precedente',
        'total': 1000,
        'created_at': horodatage(
          debutSemaine.subtract(const Duration(days: 2)),
        ),
      },
    ]);
    Donnees.ventesJour = [];

    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    final carte = find.byKey(const ValueKey('carte_chiffre_affaires'));
    await tester.ensureVisible(carte);
    await tester.pumpAndSettle();

    expect(find.text('Chiffre d’affaires - Semaine'), findsOneWidget);
    expect(find.text(_libelleSemaine(debutSemaine)), findsOneWidget);
    expect(
      find.descendant(of: carte, matching: find.text('2000 FCFA')),
      findsOneWidget,
    );
    expect(
      find.text('+1 000 FCFA (+100.0%) vs semaine précédente'),
      findsOneWidget,
    );
    final suivant = find.byKey(const ValueKey('navigation_ca_suivante'));
    expect(tester.widget<IconButton>(suivant).onPressed, isNull);

    await tester.tap(find.byKey(const ValueKey('navigation_ca_precedente')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        _libelleSemaine(debutSemaine.subtract(const Duration(days: 7))),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: carte, matching: find.text('1000 FCFA')),
      findsOneWidget,
    );
    expect(
      find.text('+1 000 FCFA (+0.0%) vs semaine précédente'),
      findsOneWidget,
    );
    expect(tester.widget<IconButton>(suivant).onPressed, isNotNull);

    await tester.tap(suivant);
    await tester.pumpAndSettle();
    expect(find.text(_libelleSemaine(debutSemaine)), findsOneWidget);
    expect(tester.widget<IconButton>(suivant).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('navigation hebdomadaire respecte les jours civils', (
    tester,
  ) async {
    final anciensMouvements = Donnees.mouvementsCa;
    final ancienCaMois = Donnees.caMois;
    final anciennesVentes = Donnees.ventesJour;
    addTearDown(() {
      Donnees.mouvementsCa = anciensMouvements;
      Donnees.caMois = ancienCaMois;
      Donnees.ventesJour = anciennesVentes;
      mouvementsCaTest.clear();
    });
    final maintenant = heureCameroun(DateTime.now());
    final lundiActuel = DateTime.utc(
      maintenant.year,
      maintenant.month,
      maintenant.day - maintenant.weekday + 1,
    );
    DateTime semaineTransition(int annee) {
      final huitMars = DateTime.utc(annee, 3, 8);
      final dimanche = huitMars.add(
        Duration(days: (DateTime.sunday - huitMars.weekday) % 7),
      );
      return dimanche.subtract(const Duration(days: 6));
    }

    var cible = semaineTransition(maintenant.year);
    if (cible.isAfter(lundiActuel))
      cible = semaineTransition(maintenant.year - 1);
    final dimanche = cible.add(const Duration(days: 6));
    mouvementsCaTest.addAll([
      {
        'id': 'lundi',
        'total': 1000,
        'created_at': cible.add(const Duration(hours: 12)).toIso8601String(),
      },
      {
        'id': 'dimanche',
        'total': 2000,
        'created_at': dimanche.add(const Duration(hours: 12)).toIso8601String(),
      },
    ]);
    Donnees.ventesJour = [];
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    final precedent = find.byKey(const ValueKey('navigation_ca_precedente'));
    await tester.ensureVisible(precedent);
    final nombreSemaines = lundiActuel.difference(cible).inDays ~/ 7;
    for (var index = 0; index < nombreSemaines; index++) {
      await tester.tap(precedent);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text(_libelleSemaine(cible)), findsOneWidget);
    final carte = find.byKey(const ValueKey('carte_chiffre_affaires'));
    expect(
      find.descendant(of: carte, matching: find.text('3000 FCFA')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('calcule les mois et années et réinitialise la navigation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciensMouvements = Donnees.mouvementsCa;
    final ancienCaMois = Donnees.caMois;
    final anciennesVentes = Donnees.ventesJour;
    addTearDown(() {
      Donnees.mouvementsCa = anciensMouvements;
      Donnees.caMois = ancienCaMois;
      Donnees.ventesJour = anciennesVentes;
      mouvementsCaTest.clear();
    });

    final maintenant = heureCameroun(DateTime.now());
    final moisPrecedent = DateTime(maintenant.year, maintenant.month - 1, 15);
    String horodatage(DateTime jour) =>
        DateTime.utc(jour.year, jour.month, jour.day, 12).toIso8601String();
    mouvementsCaTest.addAll([
      {
        'id': 'mois-actuel',
        'total': 2000,
        'created_at': horodatage(
          DateTime(maintenant.year, maintenant.month, maintenant.day),
        ),
      },
      {
        'id': 'mois-precedent',
        'total': 1000,
        'created_at': horodatage(moisPrecedent),
      },
      {
        'id': 'annee-precedente',
        'total': 500,
        'created_at': horodatage(DateTime(maintenant.year - 1, 6, 15)),
      },
    ]);
    Donnees.ventesJour = [];

    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Mois').first);
    await tester.tap(find.text('Mois').first);
    await tester.pumpAndSettle();
    final carte = find.byKey(const ValueKey('carte_chiffre_affaires'));
    final libelleMois = _libelleMois(
      DateTime(maintenant.year, maintenant.month),
    );
    expect(find.text('Chiffre d’affaires - Mois'), findsOneWidget);
    expect(
      find.descendant(of: carte, matching: find.text(libelleMois)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: carte, matching: find.text('2000 FCFA')),
      findsOneWidget,
    );
    expect(
      find.text('+1 000 FCFA (+100.0%) vs mois précédent'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('navigation_ca_precedente')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: carte, matching: find.text('1000 FCFA')),
      findsOneWidget,
    );

    await tester.ensureVisible(find.text('Année').first);
    await tester.tap(find.text('Année').first);
    await tester.pumpAndSettle();
    final suivant = find.byKey(const ValueKey('navigation_ca_suivante'));
    expect(find.text('Chiffre d’affaires - Année'), findsOneWidget);
    expect(find.text('${maintenant.year}'), findsOneWidget);
    expect(tester.widget<IconButton>(suivant).onPressed, isNull);
    expect(find.textContaining('vs année précédente'), findsOneWidget);

    final totalAnneeActuelle =
        2000 + (moisPrecedent.year == maintenant.year ? 1000 : 0);
    final totalAnneePrecedente =
        500 + (moisPrecedent.year == maintenant.year - 1 ? 1000 : 0);
    expect(
      find.descendant(
        of: carte,
        matching: find.text('$totalAnneeActuelle FCFA'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('navigation_ca_precedente')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: carte,
        matching: find.text('$totalAnneePrecedente FCFA'),
      ),
      findsOneWidget,
    );
    expect(tester.widget<IconButton>(suivant).onPressed, isNotNull);

    await tester.tap(suivant);
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: carte,
        matching: find.text('$totalAnneeActuelle FCFA'),
      ),
      findsOneWidget,
    );
    expect(tester.widget<IconButton>(suivant).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('la carte chiffre d’affaires garde son contour arrondi', (
    tester,
  ) async {
    final anciennesVentes = Donnees.ventesJour;
    final anciensMouvements = Donnees.mouvementsCa;
    final ancienCaMois = Donnees.caMois;
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      Donnees.mouvementsCa = anciensMouvements;
      Donnees.caMois = ancienCaMois;
      mouvementsCaTest.clear();
    });

    final date = DateTime.now().toUtc().toIso8601String();
    mouvementsCaTest.add({'id': 'actuel', 'total': 1200, 'created_at': date});
    Donnees.ventesJour = [
      {'id': 'vente', 'total': 1000, 'cout': 400, 'created_at': date},
    ];
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    final carte = find.byKey(const ValueKey('carte_chiffre_affaires'));
    await tester.ensureVisible(carte);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('fond_carte_chiffre_affaires')),
      findsNothing,
    );
    final decoration =
        tester.widget<Container>(carte).decoration! as BoxDecoration;
    expect(decoration.borderRadius, BorderRadius.circular(28));
    expect(decoration.border, isNotNull);
    final benefice = find.text('Bénéfice global : 600 FCFA');
    final marge = find.text('Marge globale : 50.0 %');
    final separateur = find.byKey(const ValueKey('separateur_indicateurs_ca'));
    for (final element in [
      benefice,
      marge,
      separateur,
      find.byIcon(Icons.trending_up),
    ]) {
      expect(find.descendant(of: carte, matching: element), findsOneWidget);
    }
    expect(
      tester.getCenter(benefice).dx,
      lessThan(tester.getCenter(separateur).dx),
    );
    expect(
      tester.getCenter(separateur).dx,
      lessThan(tester.getCenter(marge).dx),
    );
    expect(tester.takeException(), isNull);
    tester.view.physicalSize = const Size(1280, 900);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'réduit la police du montant du CA pour un chiffre à 8 chiffres sans le découper',
    (tester) async {
      final anciennesVentes = Donnees.ventesJour;
      final anciensMouvements = Donnees.mouvementsCa;
      final ancienCaMois = Donnees.caMois;
      addTearDown(() {
        Donnees.ventesJour = anciennesVentes;
        Donnees.mouvementsCa = anciensMouvements;
        Donnees.caMois = ancienCaMois;
        mouvementsCaTest.clear();
      });

      final date = DateTime.now().toUtc().toIso8601String();
      mouvementsCaTest.add({
        'id': 'grosse-vente',
        'total': 12345678,
        'created_at': date,
      });
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
      await tester.pumpAndSettle();
      final carte = find.byKey(const ValueKey('carte_chiffre_affaires'));
      final montant = find.descendant(
        of: carte,
        matching: find.text('12345678 FCFA'),
      );
      expect(montant, findsOneWidget);
      expect(tester.widget<Text>(montant).style!.fontSize, 40);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('navigue entre les semaines sans changer le total actuel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciensMouvements = Donnees.mouvementsCa;
    final ancienCaMois = Donnees.caMois;
    final anciennesVentes = Donnees.ventesJour;
    addTearDown(() {
      Donnees.mouvementsCa = anciensMouvements;
      Donnees.caMois = ancienCaMois;
      Donnees.ventesJour = anciennesVentes;
      mouvementsCaTest.clear();
    });
    final maintenant = DateTime.now().toUtc();
    mouvementsCaTest.addAll([
      {
        'id': 'actuel',
        'total': 100000,
        'created_at': maintenant.toIso8601String(),
      },
      {
        'id': 'precedent',
        'total': 25000,
        'created_at': maintenant
            .subtract(const Duration(days: 7))
            .toIso8601String(),
      },
    ]);
    Donnees.ventesJour = [];
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    expect(find.text('100000 FCFA'), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Semaine précédente'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Semaine précédente'));
    await tester.pumpAndSettle();
    expect(find.text('25k'), findsOneWidget);
    expect(find.text('100000 FCFA'), findsOneWidget);
    await tester.tap(find.byTooltip('Semaine suivante'));
    await tester.pumpAndSettle();
    expect(find.text('100k'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('affiche le CA et les articles et ouvre les ventes du jour', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ancien = Donnees.ventesJour;
    final anciensMouvements = Donnees.mouvementsCa;
    addTearDown(() {
      Donnees.ventesJour = ancien;
      Donnees.mouvementsCa = anciensMouvements;
      mouvementsCaTest.clear();
    });
    final date = DateTime.now();
    mouvementsCaTest.add({
      'id': 'mv-1',
      'total': 87000,
      'created_at': date.toIso8601String(),
    });
    Donnees.ventesJour = [
      {
        'id': '1',
        'commande_vente_id': 'cmd-1',
        'produit': 'Article A',
        'qte': 2,
        'total': 30000,
        'client': 'Alice',
        'created_at': date.toIso8601String(),
      },
      {
        'id': '2',
        'commande_vente_id': 'cmd-1',
        'produit': 'Article B',
        'qte': 4,
        'total': 57000,
        'client': 'Alice',
        'created_at': date.toIso8601String(),
      },
      {
        'id': '3',
        'qte': 50,
        'total': 90000,
        'is_delivery_fee': true,
        'created_at': date.toIso8601String(),
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(Scrollable), findsWidgets);
    expect(find.textContaining('indisponibles'), findsNothing);
    await tester.scrollUntilVisible(
      find.text('C.A. 87k FCFA'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('1 cmd'), findsOneWidget);
    expect(find.text('6 articles'), findsOneWidget);
    await tester.ensureVisible(find.text('C.A. 87k FCFA'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('C.A. 87k FCFA'));
    await tester.pumpAndSettle();
    expect(find.text('CV-TEST'), findsOneWidget);
    expect(find.text('Alice · 6 articles'), findsOneWidget);
    expect(find.text('87000 FCFA'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compte chaque commande une seule fois par jour', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final anciennesVentes = Donnees.ventesJour;
    final anciensMouvements = Donnees.mouvementsCa;
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      Donnees.mouvementsCa = anciensMouvements;
      mouvementsCaTest.clear();
    });
    final maintenant = heureCameroun(DateTime.now());
    final date = DateTime.utc(maintenant.year, maintenant.month, 1, 12);
    final autreJour = DateTime.utc(maintenant.year, maintenant.month, 2, 12);
    Donnees.ventesJour = [
      for (final (id, commande) in [
        ('ligne-1', 'commande-1'),
        ('ligne-2', 'commande-1'),
        ('ligne-3', 'commande-2'),
      ])
        {
          'id': id,
          'commande_vente_id': commande,
          'qte': 1,
          'total': 0,
          'created_at': date.toIso8601String(),
        },
      {
        'id': 'autre-jour',
        'commande_vente_id': 'commande-3',
        'qte': 1,
        'total': 0,
        'created_at': autreJour.toIso8601String(),
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('2 cmd'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('2 cmd'), findsOneWidget);
    expect(find.text('1 cmd'), findsOneWidget);
    expect(find.text('3 articles'), findsOneWidget);
    expect(find.text('0 cmd'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('agrandit et ferme la photo du top sur écran étroit', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final ancien = Donnees.ventesJour;
    addTearDown(() => Donnees.ventesJour = ancien);
    Donnees.ventesJour = [
      {
        'produit': 'Article photo',
        'article_code': 'PHOTO',
        'image_produit_url': 'https://example.invalid/photo.jpg',
        'qte': 1,
        'total': 100,
        'created_at': DateTime.now().toIso8601String(),
      },
    ];
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    final photo = find.byTooltip('Agrandir la photo de Article photo');
    await tester.scrollUntilVisible(
      photo,
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(photo);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(InteractiveViewer), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close).last);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(InteractiveViewer), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('le top affiche le prix dans la devise du fournisseur', (
    tester,
  ) async {
    final anciennesVentes = Donnees.ventesJour;
    final anciensProduits = Donnees.produits;
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      Donnees.produits = anciensProduits;
    });
    Donnees.produits = [
      Produit(
        'USD',
        'Article USD',
        1000,
        5,
        'Divers',
        700,
        prixAchatUsd: 1.5,
        localisationFournisseur: 'ETRANGER',
      ),
      Produit(
        'CFA',
        'Article CFA',
        1000,
        5,
        'Divers',
        700,
        localisationFournisseur: 'CAMEROUN',
      ),
    ];
    Donnees.ventesJour = [
      for (final produit in Donnees.produits)
        {
          'produit': produit.nom,
          'article_code': produit.code,
          'qte': 1,
          'total': 1000,
          'created_at': DateTime.now().toIso8601String(),
        },
    ];
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.textContaining('Achat: 1.5'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.textContaining('USD'), findsWidgets);
    expect(find.text('Achat: 700 FCFA'), findsOneWidget);
  });
}
