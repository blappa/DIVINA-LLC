List<Map<String, dynamic>> contratsLoyersAnnuelsFixture() {
  const periodes = <(String, String, String, int)>[
    ('a', '2026-06-10', '2026-10-10', 90000),
    ('a', '2026-10-10', '2027-04-10', 90000),
    ('b', '2026-06-15', '2026-10-15', 130000),
    ('b', '2026-10-15', '2027-04-15', 130000),
    ('c', '2026-06-19', '2026-10-19', 140000),
    ('c', '2026-10-19', '2027-09-19', 140000),
    ('d', '2026-06-01', '2027-02-01', 90000),
    ('e', '2026-06-21', '2026-10-21', 140000),
    ('e', '2026-10-21', '2027-06-21', 140000),
    ('f', '2026-03-26', '2026-09-26', 100000),
    ('f', '2026-12-26', '2027-09-26', 100000),
    ('g', '2026-03-27', '2026-06-27', 100000),
    ('g', '2026-06-27', '2026-09-27', 100000),
    ('g', '2026-10-02', '2027-01-02', 100000),
  ];
  return [
    for (var i = 0; i < periodes.length; i++)
      {
        'id': 'contrat-$i',
        'proprietaire_id': 'owner',
        'locataire_id': 'locataire-${periodes[i].$1}',
        'logement_id': periodes[i].$1 == 'f' && i == 9
            ? 'logement-f-ancien'
            : 'logement-${periodes[i].$1}',
        'date_debut': periodes[i].$2,
        'date_fin': periodes[i].$3,
        'loyer_mensuel': periodes[i].$4,
        'statut': 'ACTIF',
      },
  ];
}

List<Map<String, dynamic>> facturesLoyersAnnuelsFixture() => [
  for (final montant in [200000, 100000])
    {
      'id': 'transition-$montant',
      'proprietaire_id': 'owner',
      'locataire_id': 'locataire-f',
      'logement_id': 'logement-f-ancien',
      'nature': 'LOYER',
      'periode_debut': '2026-09-26',
      'periode_fin': '2026-11-26',
      'montant': montant,
      'archive': false,
    },
  {
    'id': 'facture-reglee',
    'proprietaire_id': 'owner',
    'locataire_id': 'locataire-f',
    'logement_id': 'logement-f',
    'nature': 'LOYER',
    'periode_debut': '2026-12-26',
    'periode_fin': '2027-02-25',
    'echeance_id': 'echeance-reglee',
    'montant': 500000,
    'montant_paye': 500000,
    'montant_restant': 0,
    'archive': false,
  },
];

List<Map<String, dynamic>> logementsLoyersAnnuelsFixture() => [
  for (final id in ['a', 'b', 'c', 'd', 'e', 'f', 'f-ancien', 'g'])
    {
      'id': 'logement-$id',
      'immeuble_id': 'immeuble',
      'proprietaire_id': 'owner',
      'reference': 'Logement $id',
      'archive': false,
    },
];
