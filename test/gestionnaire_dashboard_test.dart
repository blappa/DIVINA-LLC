import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/gestionnaire.dart';
import 'package:divina_shopping/cadre_liste_vide.dart';
import 'package:divina_shopping/proprietaire.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
  var invitations = 0;

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        if (request.url.path == '/functions/v1/create-employee') {
          invitations++;
          return http.Response(
            jsonEncode({
              'error':
                  'A user with this email address has already been registered',
            }),
            400,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response(
          '[]',
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  testWidgets('affiche un cadre pour chaque section vide', (tester) async {
    final anciensProduits = Donnees.produits;
    final anciennesVentes = Donnees.ventesJour;
    final anciennesDepenses = Donnees.depenses;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      Donnees.ventesJour = anciennesVentes;
      Donnees.depenses = anciennesDepenses;
    });
    Donnees.produits = [];
    Donnees.ventesJour = [];
    Donnees.depenses = [];

    await tester.pumpWidget(const MaterialApp(home: GestionnairePage()));
    await tester.pumpAndSettle();
    for (final message in [
      'Aucune vente',
      'Aucune alerte',
      'Aucune dépense aujourd’hui.',
      'Aucune vente aujourd’hui.',
    ]) {
      final texte = find.text(message);
      expect(texte, findsOneWidget);
      expect(
        find.ancestor(
          of: texte,
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Container &&
                widget.decoration is BoxDecoration &&
                (widget.decoration! as BoxDecoration).color == Colors.white,
          ),
        ),
        findsWidgets,
      );
    }
  });

  testWidgets('conserve les listes quand elles contiennent des données', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final anciennesVentes = Donnees.ventesJour;
    final anciennesDepenses = Donnees.depenses;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      Donnees.ventesJour = anciennesVentes;
      Donnees.depenses = anciennesDepenses;
    });
    final date = DateTime.now().toIso8601String();
    Donnees.produits = [Produit('001', 'Article', 900, 2, 'Divers', 400)];
    Donnees.ventesJour = [
      {
        'vendeuse': 'Alice',
        'produit': 'Article',
        'total': 900,
        'created_at': date,
      },
    ];
    Donnees.depenses = [
      {'libelle': 'Transport', 'montant': 100, 'created_at': date},
    ];

    await tester.pumpWidget(const MaterialApp(home: GestionnairePage()));
    await tester.pumpAndSettle();
    expect(find.text('Alice'), findsOneWidget);
    expect(find.textContaining('Article - Stock : 2'), findsOneWidget);
    expect(find.text('Transport'), findsOneWidget);
    expect(find.text('Article'), findsOneWidget);
    expect(find.text('Aucune vente'), findsNothing);
    expect(find.text('Aucune alerte'), findsNothing);
    expect(find.text('Aucune dépense aujourd’hui.'), findsNothing);
    expect(find.text('Aucune vente aujourd’hui.'), findsNothing);
  });

  testWidgets('le propriétaire voit aussi les cadres des listes vides', (
    tester,
  ) async {
    final anciensProduits = Donnees.produits;
    final anciennesVentes = Donnees.ventesJour;
    final anciennesDepenses = Donnees.depenses;
    final anciensEmployes = GestionEmployes.liste;
    addTearDown(() {
      Donnees.produits = anciensProduits;
      Donnees.ventesJour = anciennesVentes;
      Donnees.depenses = anciennesDepenses;
      GestionEmployes.liste = anciensEmployes;
    });
    Donnees.produits = [];
    Donnees.ventesJour = [];
    Donnees.depenses = [];
    GestionEmployes.liste = [];
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    for (final message in [
      'Aucune dépense aujourd’hui.',
      'Aucune vente aujourd’hui.',
      'Aucun vendeur.',
      'Aucune alerte',
      'Aucun article en stock.',
      'Aucun employé trouvé.',
    ]) {
      expect(
        find.ancestor(
          of: find.text(message),
          matching: find.byType(CadreListeVide),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('affiche l’erreur d’invitation dans le formulaire employé', (
    tester,
  ) async {
    const connectivity = MethodChannel(
      'dev.fluttercommunity.plus/connectivity_status',
    );
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      connectivity,
      (_) async => null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        connectivity,
        null,
      ),
    );
    await tester.pumpWidget(const MaterialApp(home: ProprietairePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Configuration'),
      200,
      scrollable: find.descendant(
        of: find.byType(Drawer),
        matching: find.byType(Scrollable),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Créer un profil / Utilisateurs'), findsNothing);
    expect(find.text('Synchronisation des données'), findsNothing);
    await tester.tap(find.text('Configuration'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Créer un profil / Utilisateurs'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('ENREGISTRER'));
    await tester.pumpAndSettle();
    expect(find.text('Prénom, nom et e-mail sont requis.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Prénom'), 'Alice');
    await tester.enterText(find.widgetWithText(TextField, 'Nom'), 'Martin');
    await tester.enterText(
      find.widgetWithText(TextField, 'E-mail'),
      'alice@example.invalid',
    );
    await tester.runAsync(() async {
      await tester.tap(find.text('ENREGISTRER'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(invitations, 1);
    expect(
      find.textContaining('Cette adresse e-mail est déjà associée à un compte'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Text),
            ),
          )
          .map((text) => text.data)
          .join(' | '),
    );
    expect(find.text('Nouvel Employé'), findsOneWidget);
  });
}
