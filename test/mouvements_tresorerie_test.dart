import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/statistiques.dart';
import 'package:divina_shopping/commandes_vente.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import 'package:printing/src/interface.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _StockageTest extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> removeItem({required String key}) async {}
  @override
  Future<void> setItem({required String key, required String value}) async {}
}

class _ImpressionTest extends PrintingPlatform {
  Uint8List? bytes;

  @override
  Future<bool> layoutPdf(
    Printer? printer,
    LayoutCallback onLayout,
    String name,
    PdfPageFormat format,
    bool dynamicLayout,
    bool usePrinterSettings,
    OutputType outputType,
    bool forceCustomPrintPaper,
    bool windowsModernDialog,
  ) async {
    bytes = await onLayout(format);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

List<String> _contenusPdf(Uint8List pdf) {
  final document = latin1.decode(pdf);
  final contenus = <String>[];
  var position = 0;
  while (true) {
    final debutFlux = document.indexOf('stream\n', position);
    if (debutFlux < 0) break;
    final debutObjet = document.lastIndexOf(' obj', debutFlux);
    final entete = document.substring(debutObjet, debutFlux);
    final taille = int.parse(
      RegExp(r'/Length\s+(\d+)').firstMatch(entete)![1]!,
    );
    final debut = debutFlux + 'stream\n'.length;
    final octets = pdf.sublist(debut, debut + taille);
    contenus.add(
      latin1.decode(
        entete.contains('/FlateDecode')
            ? ZLibDecoder().decodeBytes(octets)
            : octets,
      ),
    );
    position = debut + taille + '\nendstream'.length;
  }
  return contenus;
}

List<String> _motsPdf(List<String> flux) {
  final tableUnicode = flux.singleWhere((s) => s.contains('beginbfchar'));
  final codes = <int, int>{};
  for (final correspondance in RegExp(
    r'<([0-9A-Fa-f]{4})>\s*<([0-9A-Fa-f]{4})>',
  ).allMatches(tableUnicode)) {
    codes[int.parse(correspondance[1]!, radix: 16)] = int.parse(
      correspondance[2]!,
      radix: 16,
    );
  }
  final mots = <String>[];
  for (final contenu in flux) {
    for (final correspondance in RegExp(
      r'<([0-9A-Fa-f]+)>\]\s*TJ',
    ).allMatches(contenu)) {
      final valeur = correspondance[1]!;
      mots.add(
        String.fromCharCodes([
          for (var i = 0; i < valeur.length; i += 4)
            codes[int.parse(valeur.substring(i, i + 4), radix: 16)]!,
        ]),
      );
    }
  }
  return mots;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<void> ouvrirFiltres(WidgetTester tester) async {
    final filtres = find.descendant(
      of: find.byKey(const ValueKey('filtres-mouvements')),
      matching: find.text('Filtres'),
    );
    await tester.scrollUntilVisible(
      filtres,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(filtres);
    await tester.pumpAndSettle();
  }

  const stockage = MethodChannel(
    'plugins.it_nomads.com/flutter_secure_storage',
  );
  final valeurs = <String, String>{};
  final mouvements = <Map<String, dynamic>>[];
  final historique = <Map<String, dynamic>>[];
  final retraitsCommandes = <Map<String, dynamic>>[];
  final depensesEmployes = <Map<String, dynamic>>[];
  final depensesRecompensees = <Map<String, dynamic>>[];
  final mouvementsCa = <Map<String, dynamic>>[];
  String? referenceDemandee;
  String statutCommande = 'LIVREE';
  bool commandeAccessible = true;
  bool comptesManquants = false;
  var panne = true;
  final impression = _ImpressionTest();

  setUpAll(() async {
    PrintingPlatform.instance = impression;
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
        switch (request.url.path) {
          case '/auth/v1/token':
            final payload = base64Url
                .encode(
                  utf8.encode(
                    jsonEncode({
                      'sub': '00000000-0000-4000-8000-000000000101',
                      'exp':
                          DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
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
          case '/rest/v1/rpc/obtenir_soldes_comptes':
            response = comptesManquants
                ? []
                : [
                    {'type': 'ESPECE', 'solde': 10},
                    {'type': 'MOMO', 'solde': 20},
                  ];
          case '/rest/v1/rpc/obtenir_historique_mouvements_comptable':
            response = historique;
          case '/rest/v1/rpc/obtenir_historique_tresorerie':
            response = historique;
          case '/rest/v1/rpc/obtenir_ventes_comptables':
            response = Donnees.ventesJour
                .where((vente) => vente['is_delivery_fee'] != true)
                .toList();
          case '/rest/v1/rpc/obtenir_mouvements_ca':
            response = mouvementsCa;
          case '/rest/v1/rpc/obtenir_depenses_employes':
            response = depensesEmployes;
          case '/rest/v1/groupes':
          case '/rest/v1/rpc/obtenir_groupes_entites':
            response = [];
          case '/rest/v1/rpc/obtenir_depenses_recompensees':
            final offset = int.parse(
              request.url.queryParameters['offset'] ?? '0',
            );
            final limite = int.parse(
              request.url.queryParameters['limit'] ?? '500',
            );
            response = depensesRecompensees.skip(offset).take(limite).toList();
          case '/rest/v1/rpc/obtenir_retraits_commandes_employes':
            final offset = int.parse(
              request.url.queryParameters['offset'] ?? '0',
            );
            final limite = int.parse(
              request.url.queryParameters['limit'] ?? '500',
            );
            response = retraitsCommandes.skip(offset).take(limite).toList();
          case '/rest/v1/commandes_vente':
            referenceDemandee = request.url.queryParameters['reference'];
            response = commandeAccessible
                ? {
                    'id': 'commande-1',
                    'reference': 'CV-123',
                    'statut': statutCommande,
                    'client': 'Client test',
                    'adresse_livraison': 'Adresse test',
                    'montant_marchandise': 100,
                    'frais_livraison': 10,
                    'total': 110,
                  }
                : null;
          case '/rest/v1/commandes_vente_lignes':
          case '/rest/v1/commandes_vente_modifications':
          case '/rest/v1/rpc/get_suivi_commandes_vente':
            response = [];
          case '/rest/v1/rpc/get_livraison_commande_vente':
          case '/rest/v1/employes':
            response = null;
          case '/rest/v1/rpc/enregistrer_mouvement_tresorerie_idempotent':
            mouvements.add(jsonDecode(request.body) as Map<String, dynamic>);
            if (panne) throw http.ClientException('Connexion interrompue');
            response = '00000000-0000-4000-8000-000000000201';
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
    await Supabase.instance.client.auth.signInWithPassword(
      email: 'test@example.invalid',
      password: 'test-password',
    );
  });

  setUp(() {
    valeurs.clear();
    mouvements.clear();
    historique.clear();
    mouvementsCa.clear();
    retraitsCommandes.clear();
    depensesEmployes.clear();
    depensesRecompensees.clear();
    impression.bytes = null;
    referenceDemandee = null;
    statutCommande = 'LIVREE';
    commandeAccessible = true;
    comptesManquants = false;
    panne = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(stockage, (call) async {
          final args = Map<String, dynamic>.from(call.arguments as Map);
          final cle = args['key'] as String;
          switch (call.method) {
            case 'read':
              return valeurs[cle];
            case 'write':
              valeurs[cle] = args['value'] as String;
              return null;
            case 'delete':
              valeurs.remove(cle);
              return null;
            default:
              throw StateError('Méthode inattendue : ${call.method}');
          }
        });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(stockage, null);
  });

  testWidgets('les comptes manquants restent signalés au propriétaire global', (
    tester,
  ) async {
    comptesManquants = true;
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Un compte de trésorerie est introuvable'),
      findsWidgets,
    );
  });

  testWidgets('le calendrier affiche le chiffre d’affaires en FCFA', (
    tester,
  ) async {
    final anciennesVentes = Donnees.ventesJour;
    final anciensMouvements = Donnees.mouvementsCa;
    addTearDown(() {
      Donnees.ventesJour = anciennesVentes;
      Donnees.mouvementsCa = anciensMouvements;
    });
    final date = DateTime.now().toUtc().toIso8601String();
    Donnees.ventesJour = [
      {'created_at': date, 'qte': 1, 'total': 1500},
    ];
    mouvementsCa.add({'created_at': date, 'total': 1500});

    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    expect(find.textContaining('indisponibles'), findsNothing);
    expect(Donnees.mouvementsCa, isNotEmpty);
    await tester.scrollUntilVisible(
      find.text('C.A. 2k FCFA'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('C.A. 2k FCFA'), findsOneWidget);
  });

  testWidgets('une nouvelle tentative après redémarrage garde la même clé', (
    tester,
  ) async {
    Future<void> ouvrir() async {
      await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Mouvement de trésorerie'),
        250,
        scrollable: find.byType(Scrollable).first,
      );
    }

    await ouvrir();
    await tester.tap(find.text('Dépôt'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Montant (FCFA)'),
      '4',
    );
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(mouvements, hasLength(1));
    expect(valeurs, hasLength(1));
    expect(mouvements.single['p_type'], 'VERSEMENT');
    expect(mouvements.single['p_compte_dest_type'], 'MOMO');

    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    panne = false;
    await ouvrir();
    expect(
      find.textContaining('Mouvement en attente de confirmation'),
      findsOneWidget,
    );
    await tester.scrollUntilVisible(
      find.text('ENREGISTRER'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(mouvements, hasLength(2));
    expect(mouvements.last, mouvements.first);
    expect(valeurs, isEmpty);
    expect(find.text('Mouvement enregistré'), findsOneWidget);
  });

  testWidgets('identifie et raccourcit les mouvements immobiliers', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: HistoriqueMouvementsTresorerie(
              filtreGroupe: false,
              afficherResume: false,
              roleCommande: 'ADMINISTRATEUR',
              enChargement: false,
              mouvements: const [
                {
                  'type': 'VERSEMENT',
                  'montant': 100,
                  'description':
                      'Immobilier · LOYER · cecbb13e-93eb-4a5d-908f-ee4cf83bb0cb',
                  'created_at': '2026-12-07T10:00:00',
                  'source_transaction': 'IMMOBILIER',
                },
                {
                  'type': 'VERSEMENT',
                  'montant': 50,
                  'description':
                      'Immobilier · CAUTION · 12345678-93eb-4a5d-908f-ee4cf83bb0cb',
                  'created_at': '2026-12-07T10:00:00',
                },
                {
                  'type': 'VERSEMENT',
                  'montant': 200,
                  'description': 'Vente',
                  'created_at': '2026-12-07T10:00:00',
                  'source_transaction': 'COMMERCE',
                },
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Immobilier'), findsNWidgets(2));
    expect(find.text('Commerce'), findsOneWidget);
    expect(find.text('Immobilier · LOYER · CECBB1'), findsOneWidget);
    expect(find.text('Immobilier · CAUTION · 123456'), findsOneWidget);
    await tester.tap(find.text('Immobilier · LOYER · CECBB1'));
    await tester.pumpAndSettle();
    expect(find.text('Immobilier · LOYER · CECBB1'), findsNWidgets(2));
  });

  testWidgets('la référence du mouvement ouvre la commande correspondante', (
    tester,
  ) async {
    historique.add({
      'type': 'VERSEMENT',
      'montant': 100,
      'description': 'Retour commande CV-123\nDétail du retour',
      'created_at': '2026-12-07T10:00:00',
      'numero_commande': 'CV-123',
    });
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('CV-123'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Retour commande'), findsOneWidget);
    expect(find.text('Retour commande CV-123'), findsNothing);
    expect(find.text('Commande CV-123'), findsNothing);
    expect(find.text('Détail du retour'), findsOneWidget);
    await tester.tap(find.text('CV-123'));
    await tester.pumpAndSettle();

    expect(referenceDemandee, 'eq.CV-123');
    final details = tester.widget<DetailCommandeVentePage>(
      find.byType(DetailCommandeVentePage),
    );
    expect(details.commande['id'], 'commande-1');
    expect(details.commande['statut'], 'LIVREE');
    expect(details.role, 'PROPRIETAIRE');

    await tester.pageBack();
    await tester.pumpAndSettle();
    statutCommande = 'ANNULEE';
    await tester.tap(find.text('CV-123'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DetailCommandeVentePage>(find.byType(DetailCommandeVentePage))
          .commande['statut'],
      'ANNULEE',
    );
  });

  testWidgets('une commande inaccessible affiche une erreur', (tester) async {
    commandeAccessible = false;
    historique.add({
      'type': 'VERSEMENT',
      'montant': 100,
      'description': 'Vente',
      'created_at': '2026-12-07T10:00:00',
      'numero_commande': 'CV-123',
    });
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('CV-123'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('CV-123'));
    await tester.pumpAndSettle();
    expect(find.byType(DetailCommandeVentePage), findsNothing);
    expect(
      find.textContaining('Impossible d’ouvrir la commande'),
      findsOneWidget,
    );
  });

  testWidgets('le rapport compte chaque commande une seule fois', (
    tester,
  ) async {
    for (final (id, montant) in [('a', 600), ('b', 500)]) {
      retraitsCommandes.add({
        'mouvement_id': id,
        'commande_id': 'commande-1',
        'reference': 'CV-123',
        'quantite': 2,
        'total_vente': 1000,
        'date_commande': '2026-01-01T10:00:00Z',
        'date_retrait': '2026-01-02T10:00:00Z',
        'montant_retrait': montant,
        'compte': 'ESPECE',
        'description': 'Retrait commande',
        'statut': 'LIVREE',
      });
    }
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await ouvrirFiltres(tester);
    await tester.scrollUntilVisible(
      find.text('Retraits liés aux commandes de vente'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Retraits liés aux commandes de vente'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Déficit détecté : 100 FCFA'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Total commandes : 1000 FCFA'), findsOneWidget);
    expect(find.text('Total retraits : 1100 FCFA'), findsOneWidget);
    expect(find.text('Total articles vendus : 2'), findsOneWidget);
    expect(find.text('EXPORTER PDF'), findsOneWidget);
    expect(find.text('Retrait associé'), findsNothing);
    expect(find.text('Tous les retraits'), findsNothing);
    await tester.ensureVisible(find.text('EXPORTER PDF'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('EXPORTER PDF'));
    await tester.pumpAndSettle();
    expect(impression.bytes, isNotNull);
    final rapportComplet = _motsPdf(_contenusPdf(impression.bytes!)).join(' ');
    expect(rapportComplet, contains('Total commandes : 1000 FCFA'));
    expect(rapportComplet, contains('Total retraits : 1100 FCFA'));
    expect(rapportComplet, contains('Total articles vendus : 2'));
    expect(rapportComplet, contains('Déficit détecté : 100 FCFA'));
  });

  testWidgets('le filtre Les dépenses liste les dépenses par groupe', (
    tester,
  ) async {
    for (final (id, employe, groupe, montant) in [
      ('a', 'Alice', 'A', 1000),
      ('b', 'Bob', 'B', 2500),
    ]) {
      depensesEmployes.add({
        'depense_id': id,
        'numero_depense': 'DEP-$id',
        'libelle': 'Achat $id',
        'montant': montant,
        'date_depense': DateTime.now().toUtc().toIso8601String(),
        'statut': 'VALIDEE',
        'mode_retrait': 'ESPECE',
        'employe_id': id,
        'employe_nom': employe,
        'groupe_id': 'g-$groupe',
        'groupe_label': groupe,
      });
    }
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await ouvrirFiltres(tester);
    await tester.scrollUntilVisible(
      find.text('Les dépenses'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Les dépenses'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Total des dépenses : 3500 FCFA (2)'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(find.text('Groupes : tous'));
    await tester.tap(find.text('Groupes : tous'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(CheckboxListTile, 'B'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(CheckboxListTile, 'B'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Total des dépenses : 2500 FCFA (1)'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Total des dépenses : 3500 FCFA (2)'), findsNothing);
    await tester.ensureVisible(find.text('EXPORTER PDF'));
    await tester.tap(find.text('EXPORTER PDF'));
    await tester.pumpAndSettle();
    final rapport = _motsPdf(_contenusPdf(impression.bytes!)).join(' ');
    expect(rapport, contains('DEP-b'));
    expect(rapport, isNot(contains('DEP-a')));
    expect(rapport, contains('Total des dépenses : 2500 FCFA'));
  });

  testWidgets(
    'regroupe retraits et récompenses sans doublon et imprime le contrôle',
    (tester) async {
      tester.view.physicalSize = const Size(1600, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      retraitsCommandes.add({
        'mouvement_id': 'r',
        'commande_id': 'commande-1',
        'reference': 'CV-123',
        'quantite': 1,
        'total_vente': 1000,
        'date_commande': '2026-01-01T10:00:00Z',
        'date_retrait': '2026-01-02T10:00:00Z',
        'montant_retrait': 1000,
        'compte': 'ESPECE',
        'description': 'Retrait commande',
      });
      final recompense = {
        'depense_id': 'd',
        'numero_depense': 'DEP-d',
        'libelle': 'Achat récompensé',
        'montant': 1500,
        'montant_recompense': 1200,
        'date_depense': '2026-01-03',
        'compte': 'MOMO',
        'employe_id': 'e',
        'employe_nom': 'Alice',
      };
      depensesRecompensees.add(recompense);
      depensesEmployes.add({...recompense, 'id': 'd', 'statut': 'VALIDEE'});
      await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
      await tester.pumpAndSettle();
      await ouvrirFiltres(tester);
      for (final filtre in [
        'Retraits liés aux commandes de vente',
        'Les dépenses',
        'Dépenses avec Récompense',
      ]) {
        await tester.scrollUntilVisible(
          find.text(filtre),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.tap(find.text(filtre));
        await tester.pumpAndSettle();
      }
      final titreFiltres = find.descendant(
        of: find.byKey(const ValueKey('filtres-mouvements')),
        matching: find.text('Filtres'),
      );
      await tester.ensureVisible(titreFiltres);
      await tester.tap(titreFiltres);
      await tester.pumpAndSettle();
      expect(find.text('Dépenses avec Récompense'), findsNothing);
      expect(find.text('Ref Transaction'), findsOneWidget);
      await ouvrirFiltres(tester);
      expect(
        tester
            .widget<FilterChip>(
              find.widgetWithText(FilterChip, 'Dépenses avec Récompense'),
            )
            .selected,
        isTrue,
      );
      expect(find.text('Ref Transaction'), findsOneWidget);
      expect(find.text('DEP-d'), findsOneWidget);
      expect(find.textContaining('CV-123'), findsOneWidget);
      expect(find.text('Commandes & Retraits'), findsOneWidget);
      expect(find.text('Dépenses & Récompenses'), findsOneWidget);
      expect(find.text('1500 FCFA'), findsWidgets);
      expect(find.text('1200 FCFA'), findsWidgets);
      expect(
        find.text('Compensation insuffisante : +300 FCFA'),
        findsOneWidget,
      );
      expect(
        find.text('Déficit global — écart total : +300 FCFA'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('EXPORTER PDF'));
      await tester.tap(find.text('EXPORTER PDF'));
      await tester.pumpAndSettle();
      final rapport = _motsPdf(_contenusPdf(impression.bytes!)).join(' ');
      expect(rapport, contains('CV-123'));
      expect(rapport, contains('DEP-d'));
      expect(rapport, contains('Total dépenses récompensées : 1500 FCFA'));
      expect(rapport, contains('Total récompenses : 1200 FCFA'));
      expect(rapport, contains('Compensation insuffisante : +300 FCFA'));
      expect(rapport, contains('Déficit global — écart total : +300 FCFA'));
      recompense['montant_recompense'] = 1700;
      await tester.ensureVisible(find.text('Dépenses avec Récompense'));
      await tester.tap(find.text('Dépenses avec Récompense'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dépenses avec Récompense'));
      await tester.pumpAndSettle();
      expect(find.text('Compensation supérieure : -200 FCFA'), findsOneWidget);
      expect(
        find.text('Excédent global — écart total : -200 FCFA'),
        findsOneWidget,
      );

      retraitsCommandes.first['montant_retrait'] = 1200;
      await tester.ensureVisible(
        find.text('Retraits liés aux commandes de vente'),
      );
      await tester.tap(find.text('Retraits liés aux commandes de vente'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Retraits liés aux commandes de vente'));
      await tester.pumpAndSettle();
      expect(
        find.text('Écart global nul — écarts par catégorie à contrôler'),
        findsOneWidget,
      );

      retraitsCommandes.first['montant_retrait'] = 1000;
      recompense['montant_recompense'] = 1500;
      for (final filtre in [
        'Retraits liés aux commandes de vente',
        'Dépenses avec Récompense',
      ]) {
        await tester.ensureVisible(find.text(filtre));
        await tester.tap(find.text(filtre));
        await tester.pumpAndSettle();
        await tester.tap(find.text(filtre));
        await tester.pumpAndSettle();
      }
      expect(
        find.text('Aucun déficit global — écart total : 0 FCFA'),
        findsOneWidget,
      );
    },
  );
  testWidgets('les filtres retraits et dépenses se cumulent', (tester) async {
    retraitsCommandes.add({
      'mouvement_id': 'r',
      'commande_id': 'commande-1',
      'reference': 'CV-123',
      'quantite': 1,
      'total_vente': 1000,
      'date_commande': '2026-01-01T10:00:00Z',
      'date_retrait': '2026-01-02T10:00:00Z',
      'montant_retrait': 1000,
      'compte': 'ESPECE',
      'description': 'Retrait commande',
      'statut': 'LIVREE',
    });
    depensesEmployes.add({
      'depense_id': 'd',
      'numero_depense': 'DEP-d',
      'libelle': 'Achat d',
      'montant': 1500,
      'date_depense': DateTime.now().toUtc().toIso8601String(),
      'statut': 'VALIDEE',
      'mode_retrait': 'ESPECE',
      'employe_id': 'd',
      'employe_nom': 'Alice',
      'groupe_id': 'g-A',
      'groupe_label': 'A',
    });
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await ouvrirFiltres(tester);
    for (final filtre in [
      'Retraits liés aux commandes de vente',
      'Les dépenses',
    ]) {
      await tester.scrollUntilVisible(
        find.text(filtre),
        250,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text(filtre));
      await tester.pumpAndSettle();
    }
    await tester.scrollUntilVisible(
      find.text('Total des dépenses : 1500 FCFA (1)'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Total retraits : 1000 FCFA'), findsOneWidget);
  });
  testWidgets('une annulation de vente ne crée pas un faux déficit', (
    tester,
  ) async {
    for (final (id, description) in [
      ('a', 'Retrait commande CV-008'),
      ('b', 'Retour commande CV-008'),
    ]) {
      retraitsCommandes.add({
        'mouvement_id': id,
        'commande_id': 'commande-8',
        'reference': 'CV-008',
        'quantite': 1,
        'total_vente': 7500,
        'date_commande': '2026-01-01T10:00:00Z',
        'date_retrait': '2026-01-02T10:00:00Z',
        'montant_retrait': 7500,
        'compte': 'ESPECE',
        'description': description,
        'statut': 'RETOURNEE',
      });
    }

    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await ouvrirFiltres(tester);
    await tester.scrollUntilVisible(
      find.text('Retraits liés aux commandes de vente'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Retraits liés aux commandes de vente'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Aucun déficit — écart : 0 FCFA'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Total commandes : 7500 FCFA'), findsOneWidget);
    expect(find.text('Total retraits : 7500 FCFA'), findsOneWidget);
    expect(find.text('Total articles vendus : 1'), findsOneWidget);
    expect(find.textContaining('annulation vente, hors total'), findsOneWidget);
    await tester.ensureVisible(find.text('EXPORTER PDF'));
    await tester.tap(find.text('EXPORTER PDF'));
    await tester.pumpAndSettle();
    final rapport = _motsPdf(_contenusPdf(impression.bytes!)).join(' ');
    expect(rapport, contains('Total commandes : 7500 FCFA'));
    expect(rapport, contains('Total retraits : 7500 FCFA'));
    expect(rapport, contains('Aucun déficit — écart : 0 FCFA'));
    expect(rapport, contains('annulation vente, hors total'));
  });

  testWidgets('filtre les retraits par créateurs et date de commande', (
    tester,
  ) async {
    final maintenant = DateTime.now();
    final aujourd = DateTime(maintenant.year, maintenant.month, maintenant.day);
    final hier = aujourd.subtract(const Duration(days: 1));
    for (final (id, employe, nom, date, montant) in [
      ('a', '1', 'Alice', aujourd, 100),
      ('b', '2', 'Bob', aujourd, 200),
      ('c', '3', 'Charlie', aujourd, 400),
      ('d', '1', 'Alice', hier, 800),
    ]) {
      retraitsCommandes.add({
        'mouvement_id': id,
        'commande_id': 'commande-$id',
        'reference': 'CV-$id',
        'quantite': 1,
        'total_vente': montant,
        'date_commande': date.toUtc().toIso8601String(),
        'date_retrait': hier.toUtc().toIso8601String(),
        'montant_retrait': montant,
        'compte': 'ESPECE',
        'description': 'Retrait commande',
        'statut': 'LIVREE',
        'employe_id': employe,
        'employe_nom': nom,
      });
    }
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await ouvrirFiltres(tester);
    final defilement = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(
      find.text('Retraits liés aux commandes de vente'),
      250,
      scrollable: defilement,
    );
    await tester.tap(find.text('Retraits liés aux commandes de vente'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Employés : tous'));
    await tester.tap(find.text('Employés : tous'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Alice'));
    await tester.tap(find.text('Alice'));
    await tester.pumpAndSettle();
    expect(find.text('Total retraits : 900 FCFA'), findsOneWidget);
    await tester.ensureVisible(find.text('Bob'));
    await tester.tap(find.text('Bob'));
    await tester.pumpAndSettle();
    expect(find.text('Employés : 2 sélectionné(s)'), findsOneWidget);
    expect(find.text('Total retraits : 1100 FCFA'), findsOneWidget);

    await tester.ensureVisible(find.text('Dates des commandes : toutes'));
    await tester.tap(find.text('Dates des commandes : toutes'));
    await tester.pumpAndSettle();
    final calendrier = find.descendant(
      of: find.byType(DateRangePickerDialog),
      matching: find.text('${aujourd.day}'),
    );
    await tester.tap(calendrier.first);
    await tester.pumpAndSettle();
    await tester.tap(calendrier.first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('VALIDER'));
    await tester.pumpAndSettle();
    expect(find.text('Total retraits : 300 FCFA'), findsOneWidget);
    expect(find.text('CV-c'), findsNothing);
    expect(find.text('CV-d'), findsNothing);
    await tester.ensureVisible(find.text('EXPORTER PDF'));
    await tester.tap(find.text('EXPORTER PDF'));
    await tester.pumpAndSettle();
    final rapport = _motsPdf(_contenusPdf(impression.bytes!)).join(' ');
    expect(rapport, contains('Employés : Alice, Bob'));
    expect(rapport, contains('Total retraits : 300 FCFA'));
    expect(rapport, isNot(contains('CV-d')));
    await tester.ensureVisible(find.text('Effacer les dates des commandes'));
    await tester.tap(find.text('Effacer les dates des commandes'));
    await tester.pumpAndSettle();
    expect(find.text('Total retraits : 1100 FCFA'), findsOneWidget);
    await tester.ensureVisible(find.text('Tous les employés'));
    await tester.tap(find.text('Tous les employés'));
    await tester.pumpAndSettle();
    expect(find.text('Total retraits : 1500 FCFA'), findsOneWidget);
  });

  testWidgets('imprime un rapport de plus de 500 retraits', (tester) async {
    for (var i = 0; i < 501; i++) {
      retraitsCommandes.add({
        'mouvement_id': 'mouvement-$i',
        'commande_id': 'commande-$i',
        'reference': 'CV-$i',
        'quantite': 2,
        'total_vente': 1000,
        'date_commande': '2026-01-01T10:00:00Z',
        'date_retrait': '2026-01-02T10:00:00Z',
        'montant_retrait': 500,
        'compte': 'ESPECE',
        'description': 'Retrait commande',
        'statut': 'LIVREE',
      });
    }
    await tester.pumpWidget(const MaterialApp(home: StatistiquesPage()));
    await tester.pumpAndSettle();
    await ouvrirFiltres(tester);
    await tester.scrollUntilVisible(
      find.text('Retraits liés aux commandes de vente'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Retraits liés aux commandes de vente'));
    for (
      var i = 0;
      i < 50 && find.text('Total commandes : 501000 FCFA').evaluate().isEmpty;
      i++
    ) {
      await tester.pump(const Duration(milliseconds: 100));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
    }
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('EXPORTER PDF'));
    await tester.pumpAndSettle();
    expect(find.text('Total commandes : 501000 FCFA'), findsOneWidget);
    expect(find.text('Total retraits : 250500 FCFA'), findsOneWidget);
    expect(find.text('Total articles vendus : 1002'), findsOneWidget);
    await tester.tap(find.text('EXPORTER PDF'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Impossible d’imprimer'), findsNothing);
    expect(impression.bytes, isNotNull);
    final contenu = latin1.decode(impression.bytes!);
    expect(
      RegExp(r'/Type\s*/Page\b').allMatches(contenu).length,
      greaterThan(20),
    );
    final flux = _contenusPdf(impression.bytes!);
    final mots = _motsPdf(flux);
    for (var i = 0; i < 501; i++) {
      expect(mots, contains('CV-$i'));
    }
    for (final ligne in [
      'Total commandes : 501000 FCFA',
      'Total retraits : 250500 FCFA',
      'Total articles vendus : 1002',
      'Aucun déficit — écart : 250500 FCFA',
    ]) {
      expect(mots.join(' '), contains(ligne));
    }
  });
}
