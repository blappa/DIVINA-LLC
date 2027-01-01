import 'package:divina_shopping/document_notification_automatique.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sources = [
    'IMMOBILIER_RETARD',
    'IMMOBILIER_NOTIFICATION',
    'IMMOBILIER_RECU',
    'COMMERCE_ARTICLE',
    'COMMERCE_APPROVISIONNEMENT',
    'COMMERCE_COMMANDE',
    'COMMERCE_DEPENSE',
    'COMMERCE_LIVRAISON',
    'COMMERCE_PUBLICITE',
    'COMMERCE_CODE_BARRES',
    'COMMERCE_OBJECTIF',
  ];

  Map<String, dynamic> instantane(String source, String description) => {
    'source': source,
    'titre': 'Information de référence',
    'description': description,
    'date_notification': '2027-01-01T10:00:00Z',
    'capture_origine': true,
  };

  test('chaque source produit 300 à 400 mots, même sans description', () {
    for (final source in sources) {
      for (final description in [
        '',
        'Un locataire a payé son échéance.',
        List.filled(100, 'information').join(' '),
      ]) {
        for (final titre in ['Alerte', List.filled(50, 'titre').join(' ')]) {
          for (final captureOrigine in [true, false]) {
            final document = DocumentNotificationAutomatique.depuisInstantane({
              ...instantane(source, description),
              'titre': titre,
              'capture_origine': captureOrigine,
            });
            final texte =
                '${document.titre} Notification automatique ${document.dateFormatee} '
                '${document.sections.map((s) => '${s.titre} ${s.texte}').join(' ')}';
            final nombre = texte.trim().split(RegExp(r'\s+')).length;
            expect(
              nombre,
              inInclusiveRange(300, 400),
              reason: '$source : $nombre mots',
            );
          }
        }
      }
    }
  });

  test('les données de l’instantané restent propres au document', () {
    final donnees = instantane(
      'IMMOBILIER_RETARD',
      'Ancien montant : 140 000 FCFA',
    );
    final document = DocumentNotificationAutomatique.depuisInstantane(donnees);
    donnees['description'] = 'Nouveau montant';
    expect(document.sections.first.texte, 'Ancien montant : 140 000 FCFA');
    expect(document.dateFormatee, '01/01/2027 à 11:00');
    expect(document.sections[1].texte, contains('immobilier'));
    expect(
      DocumentNotificationAutomatique.depuisInstantane(
        instantane('COMMERCE_DEPENSE', 'Une dépense'),
      ).sections[1].texte,
      contains('dépense'),
    );
  });

  test('une ancienne notification indique les limites de ses données', () {
    final document = DocumentNotificationAutomatique.depuisInstantane({
      ...instantane('COMMERCE_OBJECTIF', ''),
      'capture_origine': false,
    });
    expect(document.sections[2].texte, contains('notification ancienne'));
  });

  test('les instantanés invalides sont signalés', () {
    expect(
      () => DocumentNotificationAutomatique.depuisInstantane(
        instantane('SOURCE_INCONNUE', ''),
      ),
      throwsFormatException,
    );
    expect(
      () => DocumentNotificationAutomatique.depuisInstantane({
        ...instantane('COMMERCE_DEPENSE', ''),
        'date_notification': null,
      }),
      throwsFormatException,
    );
  });

  test('le document PDF est généré localement', () async {
    final document = DocumentNotificationAutomatique.depuisInstantane(
      instantane('COMMERCE_OBJECTIF', 'Objectif mis à jour'),
    );
    final bytes = await document.creerPdf();
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    expect(bytes.length, greaterThan(1000));
  });
}
