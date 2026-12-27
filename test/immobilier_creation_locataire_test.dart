import 'dart:convert';

import 'package:divina_shopping/supabase_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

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
  Map<String, dynamic>? params;

  setUpAll(() async {
    await Supabase.initialize(
      url: 'https://example.invalid',
      publishableKey: 'test-key',
      accessToken: () async => 'test-token',
      authOptions: FlutterAuthClientOptions(pkceAsyncStorage: _Storage()),
      httpClient: MockClient((request) async {
        expect(
          request.url.path,
          isIn({
            '/rest/v1/rpc/creer_locataire_avec_contrat_immobilier',
            '/rest/v1/rpc/soumettre_depense_immobiliere',
            '/rest/v1/rpc/enregistrer_depense_immobiliere',
          }),
        );
        params = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode('tenant-id'),
          200,
          request: request,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
  });

  test(
    'transmet exactement les paramètres acceptés par la fonction de création',
    () async {
      final date = DateTime(2026, 12, 27);
      final id = await Supa.creerLocataireAvecContratImmobilier(
        proprietaireId: 'owner',
        logementId: 'unit',
        prenom: 'Anne',
        nom: 'Test',
        telephone: '',
        whatsapp: '',
        email: '',
        numeroCarteIdentite: 'ID123',
        dateDelivranceCarte: DateTime(2020, 5, 6),
        lieuDelivranceCarte: 'Douala',
        lieuTravail: '',
        fonction: '',
        montantCaution: 0,
        dateEntree: date,
        dateFin: DateTime(2027, 12, 27),
        premiereEcheance: date,
        loyerMensuel: 1000,
        frequence: 'MENSUELLE',
        montantVerse: 0,
        versementConfirme: false,
        dateVersement: date,
        modePaiement: 'ESPECE',
        referenceVersement: 'unit-27122026',
        indexEau: 0,
        indexElectricite: 0,
      );
      expect(id, 'tenant-id');
      expect(params!.keys.toSet(), {
        'p_proprietaire_id',
        'p_logement_id',
        'p_prenom',
        'p_nom',
        'p_telephone',
        'p_whatsapp',
        'p_email',
        'p_numero_carte_identite',
        'p_date_delivrance_carte',
        'p_lieu_delivrance_carte',
        'p_lieu_travail',
        'p_fonction',
        'p_montant_caution',
        'p_date_entree',
        'p_date_fin',
        'p_premiere_echeance',
        'p_loyer_mensuel',
        'p_frequence',
        'p_montant_verse',
        'p_versement_confirme',
        'p_date_versement',
        'p_mode_paiement',
        'p_reference_versement',
        'p_index_eau',
        'p_index_electricite',
      });
      expect(params!['p_date_entree'], '2026-12-27');
      expect(params!['p_date_delivrance_carte'], '2020-05-06');
    },
  );

  test(
    'transmet une seule dépense de partie commune avec son emplacement',
    () async {
      for (final soumettre in [false, true]) {
        final depense = soumettre
            ? Supa.soumettreDepenseImmobiliere
            : Supa.enregistrerDepenseImmobiliere;
        await depense(
          cleOperation: 'operation',
          proprietaireId: 'owner',
          immeubleId: 'building',
          logementId: null,
          categorie: 'PEINTURE',
          description: 'Peinture',
          montant: 1000,
          dateDepense: DateTime(2026, 12, 27),
          modePaiement: 'ESPECE',
          observations: 'Emplacement : Cage d’escalier',
        );
        expect(params!['p_logement_id'], isNull);
        expect(params!['p_immeuble_id'], 'building');
        expect(params!['p_montant'], 1000);
        expect(params!['p_observations'], 'Emplacement : Cage d’escalier');
      }
    },
  );
}
