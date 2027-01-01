import 'dart:convert';

import 'package:divina_shopping/heure_cameroun.dart';
import 'package:divina_shopping/immobilier.dart';
import 'package:divina_shopping/immobilier_periodes_statistiques.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/loyers_annuels_fixture.dart';

class _Storage extends GotrueAsyncStorage {
  @override
  Future<String?> getItem({required String key}) async => null;
  @override
  Future<void> setItem({required String key, required String value}) async {}
  @override
  Future<void> removeItem({required String key}) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final anneeCourante = heureCameroun(DateTime.now()).year;
  var donneesLoyersAnnuels = false;
  var avecImpayes = false;
  final mois = heureCameroun(DateTime.now()).month.toString().padLeft(2, '0');
  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        final Object resultat = switch (request.url.path) {
          '/rest/v1/immobilier_locataires' when avecImpayes => [
            {
              'id': 'locataire',
              'proprietaire_id': 'owner',
              'prenom': 'Alexandra Marie',
              'nom': 'Nom composé pour le test',
              'telephone': '600000000',
            },
          ],
          '/rest/v1/immobilier_v_echeances' when avecImpayes => [
            for (final jour in [12, 18])
              {
                'id': 'due-$jour',
                'proprietaire_id': 'owner',
                'locataire_id': 'locataire',
                'date_limite': '$anneeCourante-$mois-$jour',
                'periode_debut': '$anneeCourante-$mois-$jour',
                'periode_fin': '$anneeCourante-$mois-28',
                'montant_attendu': 140000,
                'montant_paye': jour == 12 ? 20000 : 0,
                'montant_restant': jour == 12 ? 120000 : 140000,
                'jours_retard': jour == 12 ? 8 : 0,
                'statut': jour == 12 ? 'RETARD' : 'A_VENIR',
              },
          ],
          '/rest/v1/rpc/immobilier_proprietaires_accessibles' => [
            {'proprietaire_id': 'owner', 'nom': 'Propriétaire'},
          ],
          '/rest/v1/rpc/generer_echeances_immobilier' ||
          '/rest/v1/rpc/generer_factures_recurrentes_immobilier' ||
          '/rest/v1/rpc/generer_factures_loyer_immobilier' ||
          '/rest/v1/rpc/traiter_retards_immobilier' ||
          '/rest/v1/rpc/actualiser_notifications_immobilier' => 0,
          '/rest/v1/immobilier_v_contrats_resume' =>
            donneesLoyersAnnuels ? contratsLoyersAnnuelsFixture() : <Object>[],
          '/rest/v1/immobilier_v_factures' =>
            donneesLoyersAnnuels ? facturesLoyersAnnuelsFixture() : <Object>[],
          '/rest/v1/immobilier_logements' =>
            donneesLoyersAnnuels ? logementsLoyersAnnuelsFixture() : <Object>[],
          '/rest/v1/immobilier_immeubles' =>
            donneesLoyersAnnuels
                ? [
                    {
                      'id': 'immeuble',
                      'nom': 'Immeuble',
                      'proprietaire_id': 'owner',
                    },
                  ]
                : <Object>[],
          '/rest/v1/immobilier_paiements' => [
            {
              'id': 'paiement-janvier',
              'proprietaire_id': 'owner',
              'date_paiement': '$anneeCourante-01-01',
              'sens': 'ENTREE',
              'nature': 'LOYER',
              'montant': 123000,
            },
            {
              'id': 'paiement-decembre',
              'proprietaire_id': 'owner',
              'date_paiement': '${anneeCourante - 1}-12-31',
              'sens': 'ENTREE',
              'nature': 'LOYER',
              'montant': 456000,
            },
          ],
          _ => <Object>[],
        };
        return http.Response(
          jsonEncode(resultat),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  for (final largeur in [320, 390, 1366]) {
    testWidgets(
      'Impayés à $largeur px : déplier, changer, relancer et replier',
      (tester) async {
        avecImpayes = true;
        addTearDown(() => avecImpayes = false);
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = Size(largeur.toDouble(), 800);
        addTearDown(tester.view.resetDevicePixelRatio);
        addTearDown(tester.view.resetPhysicalSize);
        await tester.pumpWidget(
          MaterialApp(
            home: ImmobilierPage(
              role: largeur > 800 ? 'ADMINISTRATEUR' : 'PROPRIETAIRE',
              section: 'Statistiques immobilières',
            ),
          ),
        );
        await tester.pumpAndSettle();
        final premiere = find.textContaining('Échéance du 12/$mois/');
        final seconde = find.textContaining('Échéance du 18/$mois/');
        final detail = find.text('Période couverte');
        expect(detail, findsNothing);
        await tester.ensureVisible(premiere);
        await tester.pumpAndSettle();
        await tester.tap(premiere);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        expect(detail, findsOneWidget);
        expect(
          find.text('12/$mois/$anneeCourante – 28/$mois/$anneeCourante'),
          findsOneWidget,
        );
        expect(find.text('20 000 FCFA'), findsWidgets);
        await tester.ensureVisible(seconde);
        await tester.pumpAndSettle();
        await tester.tap(seconde);
        await tester.pumpAndSettle();
        expect(detail, findsOneWidget);
        expect(
          find.text('18/$mois/$anneeCourante – 28/$mois/$anneeCourante'),
          findsOneWidget,
        );
        expect(find.text('Reste à payer').hitTestable(), findsOneWidget);
        await tester.tap(
          find.byTooltip('Envoyer un message personnalisé').last,
        );
        await tester.pumpAndSettle();
        expect(find.text('Message au locataire'), findsOneWidget);
        await tester.tap(find.text('ANNULER'));
        await tester.pumpAndSettle();
        expect(detail, findsOneWidget);
        await tester.tap(seconde);
        await tester.pumpAndSettle();
        expect(detail, findsNothing);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final role in ['ADMINISTRATEUR', 'PROPRIETAIRE']) {
    testWidgets('$role : année courante, historique et limite 2026', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      // La navigation est testée seule jusqu'à 1366 px dans le test de rendu.
      // Ici, les cartes financières conservent leur disposition à deux colonnes.
      tester.view.physicalSize = const Size(980, 1600);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      await tester.pumpWidget(
        MaterialApp(
          home: ImmobilierPage(
            role: role,
            section: 'Statistiques immobilières',
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('RÉESSAYER'),
        findsNothing,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((t) => t.data)
            .join('\n'),
      );

      await tester.tap(find.byType(DropdownButtonFormField<String>).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cette année').last);
      await tester.pumpAndSettle();
      expect(
        find.text('Période : 01/01/$anneeCourante – 31/12/$anneeCourante'),
        findsOneWidget,
      );
      expect(find.text('123 000 FCFA'), findsWidgets);

      if (anneeCourante > premiereAnneeStatistiquesImmobilier) {
        await tester.tap(find.byTooltip('Période précédente'));
        await tester.pumpAndSettle();
        expect(
          find.text(
            'Période : 01/01/${anneeCourante - 1} – 31/12/${anneeCourante - 1}',
          ),
          findsOneWidget,
        );
        expect(find.text('456 000 FCFA'), findsWidgets);
        await tester.tap(find.byTooltip('Période suivante'));
        await tester.pumpAndSettle();
        expect(
          find.text('Période : 01/01/$anneeCourante – 31/12/$anneeCourante'),
          findsOneWidget,
        );
      }

      final annee = find.byType(DropdownButtonFormField<int?>);
      await tester.tap(annee);
      await tester.pumpAndSettle();
      expect(find.text('2025'), findsNothing);
      await tester.tap(find.text('2026').last);
      await tester.pumpAndSettle();
      expect(find.text('Période : 01/01/2026 – 31/12/2026'), findsOneWidget);
      expect(
        tester
            .widget<IconButton>(
              find.widgetWithIcon(IconButton, Icons.keyboard_double_arrow_left),
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
  testWidgets('loyers attendus annuels : carte et récapitulatifs concordent', (
    tester,
  ) async {
    donneesLoyersAnnuels = true;
    addTearDown(() => donneesLoyersAnnuels = false);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(980, 1600);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    await tester.pumpWidget(
      const MaterialApp(
        home: ImmobilierPage(
          role: 'PROPRIETAIRE',
          section: 'Statistiques immobilières',
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButtonFormField<int?>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2026').last);
    await tester.pumpAndSettle();
    expect(find.text('5 140 000 FCFA'), findsOneWidget);
    // Une ligne d'immeuble, son total global et le total des logements.
    expect(find.text('5 140 000'), findsNWidgets(3));
    expect(find.text('456 000 FCFA'), findsWidgets);
    await tester.tap(find.byTooltip('Période suivante'));
    await tester.pumpAndSettle();
    expect(find.text('4 160 000 FCFA'), findsOneWidget);
    expect(find.text('4 160 000'), findsNWidgets(3));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
