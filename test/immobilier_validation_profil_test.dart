import 'package:divina_shopping/immobilier.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('le statut du profil ignore les contrats et factures rejetés', () {
    final actions = <Map<String, dynamic>>[
      {
        'type_action': 'CONTRAT_INITIAL',
        'statut': 'REFUSEE',
        'donnees': {'locataire_id': 'a'},
      },
      {
        'type_action': 'FACTURE_CREER',
        'statut': 'REFUSEE',
        'donnees': {'locataire_id': 'a'},
      },
      {
        'type_action': 'LOCATAIRE_MODIFIER',
        'statut': 'VALIDEE',
        'donnees': {'locataire_id': 'a'},
      },
    ];
    expect(derniereActionProfilLocataire('a', actions)?['statut'], 'VALIDEE');
    expect(derniereActionProfilLocataire('b', actions), isNull);
  });

  test('un renouvellement en attente bloque les actions du bon locataire', () {
    final contrats = <Map<String, dynamic>>[
      {'id': 'contrat', 'locataire_id': 'a'},
    ];
    final demande = <String, dynamic>{
      'type_action': 'CONTRAT_PROLONGER',
      'statut': 'EN_ATTENTE_PROPRIETAIRE',
      'donnees': {'contrat_precedent_id': 'contrat'},
    };
    expect(contratEnAttentePourLocataire('a', [demande], contrats), isTrue);
    expect(contratEnAttentePourLocataire('b', [demande], contrats), isFalse);
    demande['statut'] = 'REFUSEE';
    expect(contratEnAttentePourLocataire('a', [demande], contrats), isFalse);
    demande['statut'] = 'BROUILLON';
    expect(contratEnAttentePourLocataire('a', [demande], contrats), isFalse);
  });
}
