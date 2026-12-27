import 'dart:convert';

import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/avatar_profil.dart';
import 'package:divina_shopping/employes_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as image;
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

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _StockageTest()),
      httpClient: MockClient((request) async {
        expect(request.method, 'GET');
        if (request.url.path ==
            '/storage/v1/object/avatars-profils/manager/avatar.jpg') {
          return http.Response.bytes(
            image.encodeJpg(image.Image(width: 4, height: 4)),
            200,
            request: request,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        if (request.url.path.startsWith(
          '/storage/v1/object/avatars-profils/',
        )) {
          return http.Response(
            '{"message":"Object not found"}',
            404,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        expect(request.url.path, '/rest/v1/groupes');
        return http.Response(
          jsonEncode([]),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  testWidgets('un profil sans groupe ouvre la consultation sans actions', (
    tester,
  ) async {
    final employe = Employe(
      id: 'lecture-seule',
      prenom: 'Alice',
      nom: 'Martin',
      email: 'alice@example.invalid',
      role: 'PROPRIETAIRE',
      actif: true,
      dateEntree: '',
      lectureSeule: true,
    );
    await tester.pumpWidget(
      MaterialApp(home: pagePourRole('PROPRIETAIRE', employe: employe)),
    );
    expect(find.text('Consultation · DIVINA LLC'), findsOneWidget);
    expect(
      find.text(
        'Profil sans groupe · Consultation seulement. Aucune opération ne peut être enregistrée.',
      ),
      findsOneWidget,
    );
    expect(find.byType(FloatingActionButton), findsNothing);
    expect(find.byTooltip('Déconnexion'), findsOneWidget);
  });

  final employes = [
    Employe(
      id: 'owner',
      prenom: 'Alice',
      nom: 'Martin',
      email: 'alice@example.invalid',
      role: 'PROPRIETAIRE',
      actif: true,
      dateEntree: '2026-01-01',
    ),
    Employe(
      id: 'manager',
      prenom: 'Bruno',
      nom: 'Durand',
      email: 'bruno@example.invalid',
      role: 'GESTIONNAIRE',
      actif: false,
      dateEntree: '2026-01-01',
    ),
  ];

  Widget page() => MaterialApp(
    home: PageEmployes(
      administrateur: true,
      employes: () => employes,
      libellesGroupes: () => const {},
      onNouveau: () async {},
      onModifier: (_) async {},
      onAction: (_, _) async {},
    ),
  );

  for (final largeur in [390.0, 1280.0]) {
    testWidgets('Mes employés limite le groupe et les actions à $largeur px', (
      tester,
    ) async {
      tester.view.physicalSize = Size(largeur, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var modifications = 0;
      final personnes = [
        Employe(
          id: 'manager-a',
          prenom: 'Membre',
          nom: 'Groupe A',
          email: 'a@example.invalid',
          role: 'GESTIONNAIRE',
          actif: true,
          dateEntree: '',
          groupeId: 'a',
        ),
        Employe(
          id: 'manager-b',
          prenom: 'Membre',
          nom: 'Groupe B',
          email: 'b@example.invalid',
          role: 'GESTIONNAIRE',
          actif: true,
          dateEntree: '',
          groupeId: 'b',
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: PageEmployes(
            administrateur: false,
            groupeProprietaire: 'a',
            employes: () => personnes,
            libellesGroupes: () => {'a': 'A', 'b': 'B'},
            onNouveau: () async {},
            onModifier: (_) async {
              modifications++;
            },
            onAction: (_, _) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mes employés'), findsOneWidget);
      expect(find.text('Membre Groupe A'), findsOneWidget);
      expect(find.text('Membre Groupe B'), findsNothing);
      expect(find.text('NOUVEL EMPLOYÉ'), findsNothing);
      expect(find.byTooltip('Modifier l’employé'), findsNothing);
      await tester.tap(find.text('Membre Groupe A'));
      await tester.pumpAndSettle();
      expect(modifications, 0);
      await tester.tap(find.byTooltip('Autres actions'));
      await tester.pumpAndSettle();
      expect(find.text('Bloquer'), findsOneWidget);
      expect(find.text('Accès aux livraisons'), findsOneWidget);
      expect(find.text('Modifier'), findsNothing);
      expect(find.text('Réinitialiser le mot de passe'), findsNothing);
    });
  }

  testWidgets('seul administrateur peut gérer le compte propriétaire', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final proprietaire = Employe(
      id: 'owner-a',
      prenom: 'Propriétaire',
      nom: 'A',
      email: 'owner@example.invalid',
      role: 'PROPRIETAIRE',
      actif: false,
      dateEntree: '',
      groupeId: 'a',
    );
    Widget vue(bool administrateur) => MaterialApp(
      home: PageEmployes(
        administrateur: administrateur,
        groupeProprietaire: administrateur ? null : 'a',
        employes: () => [proprietaire],
        libellesGroupes: () => {'a': 'A'},
        onNouveau: () async {},
        onModifier: (_) async {},
        onAction: (_, _) async {},
      ),
    );
    await tester.pumpWidget(vue(false));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Autres actions'), findsNothing);
    expect(find.byTooltip('Modifier l’employé'), findsNothing);
    await tester.pumpWidget(vue(true));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Autres actions'));
    await tester.pumpAndSettle();
    expect(find.text('Activer'), findsOneWidget);
    expect(find.text('Réinitialiser le mot de passe'), findsOneWidget);
  });

  testWidgets('le filtre Mes employés masque Administrateur', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final profils = [
      for (final role in [
        'ADMINISTRATEUR',
        'PROPRIETAIRE',
        'GESTIONNAIRE',
        'VENDEUR',
        'LIVREUR',
      ])
        Employe(
          id: role,
          prenom: 'Profil',
          nom: role,
          email: '$role@example.invalid',
          role: role,
          actif: true,
          dateEntree: '',
          groupeId: 'a',
        ),
    ];
    await tester.pumpWidget(
      MaterialApp(
        home: PageEmployes(
          administrateur: false,
          groupeProprietaire: 'a',
          employes: () => profils,
          libellesGroupes: () => {'a': 'Groupe A'},
          onNouveau: () async {},
          onModifier: (_) async {},
          onAction: (_, _) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('role-filter-ADMINISTRATEUR')),
      findsNothing,
    );
    for (final role in ['PROPRIETAIRE', 'GESTIONNAIRE', 'VENDEUR', 'LIVREUR']) {
      expect(find.byKey(ValueKey('role-filter-$role')), findsOneWidget);
    }
  });

  testWidgets('affiche le tableau desktop et filtre les propriétaires', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(page());
    await tester.pumpAndSettle();

    final avatarEmploye = find.byWidgetPredicate(
      (widget) => widget is AvatarEmploye && widget.employeId == 'manager',
    );
    final avatar = find.descendant(
      of: avatarEmploye,
      matching: find.byType(CircleAvatar),
    );
    expect(
      tester.widget<CircleAvatar>(avatar).foregroundImage,
      isA<MemoryImage>(),
    );
    expect(find.byType(DataTable), findsOneWidget);
    expect(find.text('NOUVEL EMPLOYÉ'), findsOneWidget);
    expect(find.text('GROUPE'), findsOneWidget);
    expect(find.text('Tous'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('role-filter-ADMINISTRATEUR')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('role-filter-PROPRIETAIRE')),
        matching: find.text('Propriétaire'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('role-filter-PROPRIETAIRE')));
    await tester.pumpAndSettle();

    expect(find.text('Alice Martin'), findsOneWidget);
    expect(find.text('Bruno Durand'), findsNothing);
  });

  testWidgets('utilise les fiches compactes sur mobile', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(page());
    await tester.pumpAndSettle();

    final avatar = find.descendant(
      of: find.byKey(const ValueKey('employee-row-manager')),
      matching: find.byType(AvatarEmploye),
    );
    expect(tester.widget<AvatarEmploye>(avatar).employeId, 'manager');
    expect(
      tester
          .widget<CircleAvatar>(
            find.descendant(of: avatar, matching: find.byType(CircleAvatar)),
          )
          .foregroundImage,
      isA<MemoryImage>(),
    );
    expect(find.byType(DataTable), findsNothing);
    expect(find.byKey(const ValueKey('employee-row-owner')), findsOneWidget);
    expect(find.byTooltip('Copier l’adresse e-mail'), findsNWidgets(2));
    expect(find.byTooltip('Modifier l’employé'), findsNWidgets(2));
    expect(find.byTooltip('Autres actions'), findsNWidgets(2));
    expect(find.text('Bloqué'), findsOneWidget);
    expect(
      tester
          .widgetList<SingleChildScrollView>(find.byType(SingleChildScrollView))
          .any((scrollView) => scrollView.scrollDirection == Axis.horizontal),
      isTrue,
    );
  });

  testWidgets('bascule en cartes sous 768 pixels et en tableau à 768', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(767, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(page());
    await tester.pumpAndSettle();
    expect(find.byType(DataTable), findsNothing);

    tester.view.physicalSize = const Size(768, 844);
    await tester.pumpAndSettle();
    expect(find.byType(DataTable), findsOneWidget);
  });
}
