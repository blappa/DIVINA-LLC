import 'dart:convert';

import 'package:divina_shopping/commandes_vente.dart';
import 'package:divina_shopping/commandes_fournisseur.dart';
import 'package:divina_shopping/app.dart';
import 'package:divina_shopping/approvisionnement.dart';
import 'package:divina_shopping/livreur.dart';
import 'package:divina_shopping/navigation_notifications.dart';
import 'package:divina_shopping/notification_service.dart';
import 'package:divina_shopping/notifications_employes.dart';
import 'package:divina_shopping/reimpression_etiquettes.dart';
import 'package:divina_shopping/simulation_objectif.dart';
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
  var pushAutorise = true;
  var commandeAutorisee = true;
  var bonAutorise = true;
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
        if (request.url.path == '/rest/v1/commandes_vente' &&
            !commandeAutorisee) {
          return http.Response(
            'null',
            200,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        if (request.url.path == '/rest/v1/rpc/resoudre_notification_push' &&
            !pushAutorise) {
          return http.Response(
            jsonEncode({
              'message': 'Notification inaccessible',
              'code': 'P0002',
            }),
            404,
            request: request,
            headers: {'content-type': 'application/json'},
          );
        }
        final Object? data = switch (request.url.path) {
          '/rest/v1/rpc/droits_modules_profils' => [
            {'actif': true, 'commerce': true, 'immobilier': false},
          ],
          '/rest/v1/rpc/resoudre_notification_push' => {
            'type': 'commande',
            'id': 'commande-1',
          },
          '/rest/v1/commandes_vente' => {
            'id': 'commande-1',
            'reference': 'CV-1',
            'statut': 'LIVREE',
            'client': 'Client',
          },
          '/rest/v1/commandes_vente_lignes' => [],
          '/rest/v1/rpc/get_demandes_reimpression_etiquette' => [
            {
              'id': 'demande-1',
              'statut': 'A_IMPRIMER',
              'produit': 'Article A',
              'code': 'A',
            },
            {
              'id': 'demande-2',
              'statut': 'A_IMPRIMER',
              'produit': 'Article B',
              'code': 'B',
            },
          ],
          '/rest/v1/rpc/get_simulations_objectif_statuts' => [
            {'id': 'simulation-1', 'objectif_id': 'objectif-1'},
          ],
          '/rest/v1/rpc/get_bons_fournisseurs_devise' => [
            {
              'id': 'bon-1',
              'reference': 'CF-1',
              'statut': 'EN_ATTENTE',
              'payee': true,
              'paye_localement': true,
              'reception_gestionnaire_autorisee': bonAutorise,
            },
          ],
          '/rest/v1/rpc/get_demandes_approvisionnement' => [
            {
              'id': 'appro-1',
              'reference': 'APP-1',
              'produit': 'Article A',
              'quantite': 2,
              'statut': 'APPROUVEE',
              'demandeur': 'Alice',
            },
          ],
          '/rest/v1/rpc/get_notifications_employe' => [
            {
              'id': 'code-1',
              'message': 'Code A',
              'produit': 'Article A',
              'ancien_code': 'A',
              'nouveau_code': 'B',
            },
          ],
          '/rest/v1/rpc/get_historique_livraisons' => [
            {
              'commande_id': 'commande-1',
              'reference': 'CV-1',
              'client': 'Alice',
              'total': 100,
              'livree_le': '2026-01-01T10:00:00Z',
            },
          ],
          _ => [],
        };
        return http.Response(
          jsonEncode(data),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  setUp(() {
    pushAutorise = true;
    commandeAutorisee = true;
    bonAutorise = true;
  });

  Widget app(String role) => MaterialApp(
    home: NavigationNotifications(
      role: role,
      child: const Scaffold(body: Text('Accueil')),
    ),
  );

  testWidgets('un bon partagé respecte l’autorisation du gestionnaire', (
    tester,
  ) async {
    bonAutorise = false;
    await tester.pumpWidget(app('GESTIONNAIRE'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'bonFournisseur_partagee', 'id': 'bon-1'}),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ReceptionCommandePage), findsNothing);
    expect(find.textContaining('accès non autorisé'), findsOneWidget);

    bonAutorise = true;
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'bonFournisseur_partagee', 'id': 'bon-1'}),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ReceptionCommandePage), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('une simulation partagée reste réservée au propriétaire', (
    tester,
  ) async {
    await tester.pumpWidget(app('GESTIONNAIRE'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'simulation_partagee', 'id': 'simulation-1'}),
    );
    await tester.pumpAndSettle();
    expect(find.byType(SimulationObjectifPage), findsNothing);
    expect(find.textContaining('Accès non autorisé'), findsOneWidget);
  });

  for (final role in ['PROPRIETAIRE', 'GESTIONNAIRE']) {
    testWidgets('le lien partagé conserve le menu du profil $role', (
      tester,
    ) async {
      await tester.pumpWidget(MaterialApp(home: pagePourRole(role)));
      await tester.pumpAndSettle();
      NotificationService.ouvrirDepuisNotification(
        jsonEncode({'type': 'commande_partagee', 'id': 'commande-1'}),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DetailCommandeVentePage), findsOneWidget);
      expect(
        find.byTooltip(
          role == 'PROPRIETAIRE' ? 'Menu propriétaire' : 'Menu gestionnaire',
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('la déconnexion quitte le cadre et ses pages', (tester) async {
    await tester.pumpWidget(MaterialApp(home: pagePourRole('PROPRIETAIRE')));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'commande_partagee', 'id': 'commande-1'}),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DetailCommandeVentePage), findsOneWidget);
    await tester.tap(find.byTooltip('Déconnexion').first);
    await tester.pumpAndSettle();
    expect(find.byType(MobileStyleWelcomePage), findsOneWidget);
    expect(find.byType(DetailCommandeVentePage), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'le lien à froid attend la connexion avant d’ouvrir la commande',
    (tester) async {
      const id = 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800';
      tester.platformDispatcher.defaultRouteNameTestValue = '/commande/$id';
      addTearDown(tester.platformDispatcher.clearDefaultRouteNameTestValue);
      await tester.pumpWidget(const DivinaApp());
      await tester.pumpAndSettle();
      expect(find.byType(DetailCommandeVentePage), findsNothing);

      tester.platformDispatcher.clearDefaultRouteNameTestValue();
      await tester.pumpWidget(app('GESTIONNAIRE'));
      await tester.pumpAndSettle();
      expect(find.byType(DetailCommandeVentePage), findsOneWidget);
    },
  );

  testWidgets('un lien de commande inaccessible ne donne aucun accès', (
    tester,
  ) async {
    commandeAutorisee = false;
    await tester.pumpWidget(app('VENDEUR'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({
        'type': 'commande_partagee',
        'id': 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800',
      }),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DetailCommandeVentePage), findsNothing);
    expect(find.textContaining('accès non autorisé'), findsOneWidget);
  });

  testWidgets('un lien reçu déconnecté attend le profil après connexion', (
    tester,
  ) async {
    const id = 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800';
    await tester.pumpWidget(const DivinaApp());
    await tester.pumpAndSettle();
    final accepte = await tester.binding.handlePushRoute('/commande/$id');
    expect(accepte, isTrue);
    expect(find.byType(DetailCommandeVentePage), findsNothing);
    await tester.pumpWidget(app('VENDEUR'));
    await tester.pumpAndSettle();
    expect(find.byType(DetailCommandeVentePage), findsOneWidget);
  });

  testWidgets('un livreur ne peut pas ouvrir une commande partagée', (
    tester,
  ) async {
    await tester.pumpWidget(app('LIVREUR'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({
        'type': 'commande_partagee',
        'id': 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800',
      }),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DetailCommandeVentePage), findsNothing);
    expect(find.textContaining('accès non autorisé'), findsOneWidget);
  });

  testWidgets('un lien de dépense attend la connexion', (tester) async {
    const id = 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800';
    await tester.pumpWidget(const DivinaApp());
    await tester.pumpAndSettle();
    expect(await tester.binding.handlePushRoute('/depense/$id'), isTrue);
    expect(find.byType(DepensesJourPage), findsNothing);
    await tester.pumpWidget(app('VENDEUR'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DepensesJourPage>(find.byType(DepensesJourPage))
          .depenseInitialeId,
      id,
    );
  });

  testWidgets('un livreur ne peut pas ouvrir une dépense partagée', (
    tester,
  ) async {
    await tester.pumpWidget(app('LIVREUR'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({
        'type': 'depense_partagee',
        'id': 'a4d142e8-0cca-4265-bc14-d8a3c6bfc800',
      }),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DepensesJourPage), findsNothing);
    expect(find.textContaining('accès non autorisé'), findsOneWidget);
  });

  testWidgets('ouvre la demande ciblée après un lancement', (tester) async {
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'reimpression', 'id': 'demande-1'}),
    );
    await tester.pumpWidget(app('GESTIONNAIRE'));
    await tester.pumpAndSettle();
    expect(find.byType(ReimpressionEtiquettesPage), findsOneWidget);
    expect(find.text('Article A'), findsOneWidget);
    expect(find.text('Article B'), findsNothing);
  });

  testWidgets('ouvre la commande ciblée lorsque l’application est ouverte', (
    tester,
  ) async {
    await tester.pumpWidget(app('GESTIONNAIRE'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'commande', 'id': 'commande-1'}),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DetailCommandeVentePage>(find.byType(DetailCommandeVentePage))
          .commande['id'],
      'commande-1',
    );
    Navigator.of(
      tester.element(find.byType(DetailCommandeVentePage)),
    ).pop(true);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('ouvre la simulation liée à l’objectif', (tester) async {
    await tester.pumpWidget(app('PROPRIETAIRE'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'objectif', 'id': 'objectif-1'}),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SimulationObjectifPage>(find.byType(SimulationObjectifPage))
          .simulationInitialeId,
      'simulation-1',
    );
  });

  testWidgets('résout le push avant d’ouvrir la commande autorisée', (
    tester,
  ) async {
    await tester.pumpWidget(app('GESTIONNAIRE'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'push', 'id': 'envoi-1'}),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<DetailCommandeVentePage>(find.byType(DetailCommandeVentePage))
          .commande['id'],
      'commande-1',
    );
  });

  testWidgets('signale un push inaccessible sans ouvrir de commande', (
    tester,
  ) async {
    pushAutorise = false;
    await tester.pumpWidget(app('GESTIONNAIRE'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'push', 'id': 'envoi-inaccessible'}),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DetailCommandeVentePage), findsNothing);
    expect(
      find.textContaining('Impossible d’ouvrir la notification'),
      findsOneWidget,
    );
  });

  testWidgets('ouvre la demande de réapprovisionnement ciblée', (tester) async {
    await tester.pumpWidget(app('GESTIONNAIRE'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'approvisionnement', 'id': 'appro-1'}),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ApprovisionnementPage>(find.byType(ApprovisionnementPage))
          .demandeInitialeId,
      'appro-1',
    );
    expect(find.textContaining('APP-1'), findsOneWidget);
  });

  testWidgets('ouvre la notification de code-barres ciblée', (tester) async {
    await tester.pumpWidget(app('GESTIONNAIRE'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'code_barres', 'id': 'code-1'}),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<NotificationsEmployePage>(
            find.byType(NotificationsEmployePage),
          )
          .notificationInitialeId,
      'code-1',
    );
    expect(find.text('Code A'), findsOneWidget);
  });

  testWidgets('ouvre la livraison ciblée pour le livreur', (tester) async {
    await tester.pumpWidget(app('LIVREUR'));
    await tester.pumpAndSettle();
    NotificationService.ouvrirDepuisNotification(
      jsonEncode({'type': 'livraison', 'id': 'commande-1'}),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<LivreurPage>(find.byType(LivreurPage)).commandeInitialeId,
      'commande-1',
    );
    expect(find.text('CV-1 · Alice'), findsOneWidget);
  });
}
