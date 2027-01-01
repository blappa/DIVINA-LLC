import 'package:divina_shopping/immobilier_loyers_statistiques.dart';
import 'package:flutter_test/flutter_test.dart';
import 'support/loyers_annuels_fixture.dart';

Map<String, dynamic> bail(
  String locataire,
  String debut,
  String fin,
  int loyer, {
  String? id,
  String? logement,
}) => {
  'id': id ?? '$locataire-$debut',
  'locataire_id': locataire,
  'logement_id': logement ?? locataire,
  'proprietaire_id': 'proprietaire',
  'date_debut': debut,
  'date_fin': fin,
  'loyer_mensuel': loyer,
  'statut': 'ACTIF',
};

int termines(
  List<Map<String, dynamic>> mensualites,
  int annee, {
  String? locataire,
}) => mensualites
    .where(
      (m) =>
          (locataire == null || m['locataire_id'] == locataire) &&
          (m['periode_fin'] as DateTime).year == annee,
    )
    .fold(0, (somme, m) => somme + (m['montant_attendu'] as int));

void main() {
  test('une facture seule conserve son montant exact entre deux années', () {
    final mensualites = mensualitesLoyersStatistiques(
      contrats: [],
      logements: [],
      factures: [
        {
          'id': 'forfait',
          'locataire_id': 'autre',
          'logement_id': 'autre',
          'nature': 'LOYER',
          'type_contrat': true,
          'periode_debut': '2026-11-01',
          'periode_fin': '2027-02-01',
          'montant': 100000,
        },
      ],
    );
    expect(termines(mensualites, 2026), 33333);
    expect(termines(mensualites, 2027), 66667);
    expect(termines(mensualites, 2026) + termines(mensualites, 2027), 100000);
  });
  test(
    'répartition annuelle des sept profils, indépendante des avances et soldes',
    () {
      final mensualites = mensualitesLoyersStatistiques(
        contrats: contratsLoyersAnnuelsFixture(),
        factures: facturesLoyersAnnuelsFixture(),
        logements: logementsLoyersAnnuelsFixture(),
      );
      const parLocataire = {
        'a': 540000,
        'b': 780000,
        'c': 840000,
        'd': 540000,
        'e': 840000,
        'f': 800000,
        'g': 800000,
      };
      for (final entree in parLocataire.entries) {
        expect(
          termines(mensualites, 2026, locataire: 'locataire-${entree.key}'),
          entree.value,
        );
      }
      expect(termines(mensualites, 2026), 5140000);
      expect(termines(mensualites, 2027), 4160000);
      expect(termines(mensualites, 2028), 0);
    },
  );
  test(
    'un paiement de huit mois ne change pas le tarif mensuel ni les années couvertes',
    () {
      final mensualites = mensualitesLoyersStatistiques(
        contrats: [bail('profil-avance', '2026-06-01', '2027-02-01', 90000)],
        factures: [],
        logements: [],
      );
      expect(mensualites, hasLength(8));
      expect(termines(mensualites, 2026), 540000);
      expect(termines(mensualites, 2027), 180000);
    },
  );

  test('renouvellement jointif et facture liée ne doublent aucun mois', () {
    final contrats = [
      bail('profil-renouvele', '2026-06-19', '2026-10-19', 140000),
      bail('profil-renouvele', '2026-10-19', '2027-09-19', 140000),
    ];
    final mensualites = mensualitesLoyersStatistiques(
      contrats: [...contrats, contrats.first],
      factures: [
        {
          ...contrats.last,
          'nature': 'LOYER',
          'periode_debut': '2026-12-19',
          'periode_fin': '2027-01-18',
          'montant': 999999,
        },
      ],
      logements: [],
    );
    expect(mensualites, hasLength(15));
    expect(termines(mensualites, 2026), 840000);
    expect(termines(mensualites, 2027), 1260000);
  });

  test(
    'facture de transition et facture de solde couvrent une seule période',
    () {
      final ancien = bail(
        'profil-transition',
        '2026-03-26',
        '2026-09-26',
        100000,
        logement: 'ancien',
      );
      final actuel = bail(
        'profil-transition',
        '2026-12-26',
        '2027-09-26',
        100000,
        logement: 'nouveau',
      );
      final facture = {
        ...ancien,
        'nature': 'LOYER',
        'periode_debut': '2026-09-26',
        'periode_fin': '2026-11-26',
        'montant': 200000,
      };
      final mensualites = mensualitesLoyersStatistiques(
        contrats: [ancien, actuel],
        factures: [
          facture,
          {...facture, 'id': 'solde', 'montant': 100000},
        ],
        logements: [],
      );
      expect(termines(mensualites, 2026), 800000);
      expect(termines(mensualites, 2027), 900000);
      final novembre = mensualitesLoyersStatistiques(
        contrats: [
          ancien,
          {...actuel, 'date_debut': '2026-11-26'},
        ],
        factures: [facture],
        logements: [],
      );
      expect(termines(novembre, 2026), 900000);
    },
  );

  test('une modification du loyer prend effet avec son contrat', () {
    final mensualites = mensualitesLoyersStatistiques(
      contrats: [
        bail('nouveau', '2028-01-31', '2028-03-31', 100000),
        bail('nouveau', '2028-03-31', '2028-06-30', 120000),
      ],
      factures: [],
      logements: [],
    );
    expect(mensualites.map((m) => m['montant_attendu']), [
      100000,
      100000,
      120000,
      120000,
      120000,
    ]);
    expect(mensualites.first['periode_fin'], DateTime.utc(2028, 2, 29));
    expect(mensualites[1]['periode_fin'], DateTime.utc(2028, 3, 31));
    expect(mensualites.last['periode_fin'], DateTime.utc(2028, 6, 30));
  });

  test(
    'clôture, archives, brouillons et autres frais ne créent pas de loyers futurs',
    () {
      final termine = bail('test', '2027-01-10', '2027-07-10', 90000);
      final mensualites = mensualitesLoyersStatistiques(
        contrats: [
          {...termine, 'date_cloture': '2027-04-10'},
          {...termine, 'locataire_id': 'archive', 'archive': true},
          {...termine, 'locataire_id': 'brouillon', 'statut': 'BROUILLON'},
        ],
        factures: [
          {
            ...termine,
            'nature': 'CAUTION',
            'periode_debut': '2027-01-10',
            'periode_fin': '2027-07-10',
          },
          {
            ...termine,
            'nature': 'AUTRE_CHARGE',
            'type_contrat': true,
            'periode_debut': '2027-01-10',
            'periode_fin': '2027-07-10',
          },
        ],
        logements: [],
      );
      expect(mensualites, hasLength(3));
      expect(termines(mensualites, 2027), 270000);
    },
  );

  test(
    'des baux futurs sans lien avec les sept profils suivent la même règle',
    () {
      final mensualites = mensualitesLoyersStatistiques(
        contrats: [bail('autre', '2030-10-15', '2031-04-15', 125000)],
        factures: [],
        logements: [],
      );
      expect(termines(mensualites, 2030), 250000);
      expect(termines(mensualites, 2031), 500000);
    },
  );
}
