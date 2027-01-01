import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'heure_cameroun.dart';
import 'police_pdf.dart';

typedef SectionDocumentNotification = ({String titre, String texte});

class DocumentNotificationAutomatique {
  DocumentNotificationAutomatique._({
    required this.titre,
    required this.date,
    required this.source,
    required this.sections,
  });

  final String titre;
  final DateTime date;
  final String source;
  final List<SectionDocumentNotification> sections;

  static String _extrait(String texte, int maximum) {
    final mots = texte.trim().split(RegExp(r'\s+'));
    if (mots.length <= maximum) return texte.trim();
    return '${mots.take(maximum).join(' ')}…';
  }

  factory DocumentNotificationAutomatique.depuisInstantane(
    Map<String, dynamic> instantane,
  ) {
    final source = instantane['source']?.toString() ?? '';
    final titre = instantane['titre']?.toString().trim() ?? '';
    final date = DateTime.tryParse(
      instantane['date_notification']?.toString() ?? '',
    );
    if (source.isEmpty || titre.isEmpty || date == null) {
      throw const FormatException('Informations de notification incomplètes.');
    }
    if (instantane['capture_origine'] is! bool) {
      throw const FormatException('Origine des informations non précisée.');
    }
    final message = instantane['description']?.toString().trim() ?? '';
    final domaine = switch (source) {
      'IMMOBILIER_RETARD' || 'IMMOBILIER_NOTIFICATION' =>
        'Cette information concerne le suivi immobilier. Pour une échéance, '
            'rapprochez la date et le montant indiqués des échéances du '
            'locataire concerné. Pour un contrat, consultez ses dates, son '
            'état et les éventuelles opérations associées. La notification '
            'ne prouve pas à elle seule qu’un règlement reste dû aujourd’hui : '
            'un paiement ou une modification peut avoir été enregistré depuis.',
      'IMMOBILIER_RECU' =>
        'Cette information concerne un reçu immobilier. Consultez le reçu '
            'et ses pièces associées avant toute décision, puis vérifiez '
            'son montant, sa nature et son état dans le dossier concerné. '
            'Une demande de validation ne constitue pas, à elle seule, '
            'la confirmation définitive d’un paiement ni une autorisation '
            'de modifier les écritures existantes.',
      'COMMERCE_ARTICLE' || 'COMMERCE_CODE_BARRES' =>
        'Cette information concerne le catalogue ou l’identification d’un '
            'article. Consultez sa fiche et vérifiez les références utiles '
            'avant toute impression, modification ou transmission. Comparez '
            'les données présentées avec les informations disponibles dans '
            'le catalogue ; une notification ne remplace ni la fiche de '
            'l’article ni la validation normalement requise.',
      'COMMERCE_APPROVISIONNEMENT' =>
        'Cette information concerne une demande d’approvisionnement. Ouvrez '
            'le dossier associé pour vérifier les articles, les quantités '
            'et les décisions déjà enregistrées. Avant de poursuivre, '
            'assurez-vous de disposer des droits nécessaires et de consulter '
            'l’état actuel de la demande, car celui-ci peut évoluer après '
            'l’émission de la notification.',
      'COMMERCE_COMMANDE' || 'COMMERCE_LIVRAISON' =>
        'Cette information concerne une commande de vente ou sa livraison. '
            'Consultez le dossier correspondant pour vérifier son état, '
            'les articles concernés et les actions déjà réalisées. Une '
            'validation, une expédition ou un retour doit être confirmé '
            'dans le module approprié ; le présent document ne remplace '
            'pas cette opération et ne la déclenche pas automatiquement.',
      'COMMERCE_DEPENSE' =>
        'Cette information concerne une dépense. Consultez sa fiche et '
            'les justificatifs disponibles pour vérifier son montant, '
            'son objet et son état de validation. Toute approbation ou '
            'décision doit être effectuée par une personne autorisée dans '
            'le module concerné ; cette notification ne constitue pas '
            'une approbation ni une preuve de paiement.',
      'COMMERCE_PUBLICITE' =>
        'Cette information concerne une publicité ou une demande associée. '
            'Consultez la publicité et la sélection concernée avant '
            'de donner suite. Une sélection transmise par un client ne '
            'constitue pas directement une vente : sa conversion éventuelle '
            'doit être réalisée manuellement par une personne autorisée '
            'depuis le module approprié.',
      'COMMERCE_OBJECTIF' =>
        'Cette information concerne le suivi d’un objectif. Consultez la '
            'simulation associée pour examiner la période, la cible et '
            'les résultats disponibles. Le rythme ou le bilan indiqué '
            'reflète les informations utilisées lors de la notification ; '
            'il ne garantit pas les résultats futurs et peut différer '
            'de la situation affichée après de nouvelles opérations.',
      _ => throw FormatException('Source de notification inconnue : $source'),
    };
    return DocumentNotificationAutomatique._(
      titre: _extrait(titre, 30),
      source: source,
      date: heureCameroun(date),
      sections: [
        (
          titre: 'Information enregistrée',
          texte: message.isEmpty
              ? 'La notification ne comporte pas de description supplémentaire.'
              : _extrait(message, 50),
        ),
        (titre: 'Contexte de la notification', texte: domaine),
        (
          titre: 'Lecture et vérifications',
          texte:
              '${instantane['capture_origine'] == true ? 'Ce document reprend les éléments enregistrés lors de la création de la notification.' : 'Pour cette notification ancienne, ce document reprend les informations encore disponibles lors de leur récupération.'} '
              'Les indications '
              'présentées doivent être lues avec leur date et rapprochées '
              'du dossier concerné. Si la description est abrégée, consultez '
              'le contenu complet dans la notification. Ne déduisez pas '
              'd’informations absentes du message et ne considérez pas '
              'une simple alerte comme une décision, une facture réglée '
              'ou la confirmation d’une action. En cas de doute, vérifiez '
              'les pièces et les écritures disponibles dans le module.',
        ),
        (
          titre: 'Suivi recommandé',
          texte:
              'Ouvrez d’abord la fiche liée à cette information et '
              'identifiez l’opération ou la personne mentionnée. Comparez '
              'ensuite les dates, les montants et les statuts qui y figurent '
              'avec les éléments du message, lorsque ces données sont '
              'disponibles. Si une intervention reste nécessaire, utilisez '
              'les actions prévues par l’application et respectez les droits '
              'de votre profil. Avant toute confirmation, prenez en compte '
              'les opérations déjà effectuées afin d’éviter les doublons. '
              'Si le dossier est inaccessible ou incomplet, demandez une '
              'vérification à la personne responsable.',
        ),
        (
          titre: 'Conservation et confidentialité',
          texte:
              'Les informations reproduites ici correspondent à la '
              'notification et non à un état actualisé en permanence. '
              'Une action ultérieure peut modifier la situation sans '
              'modifier le présent document. Conservez ce document avec '
              'les pièces utiles au suivi, uniquement si vos procédures '
              'le prévoient. Il peut contenir des données relatives à '
              'une personne, un logement ou une opération commerciale : '
              'partagez-le seulement avec les personnes habilitées. '
              'Pour connaître la situation actuelle, consultez toujours '
              'la fiche source dans l’application.',
        ),
      ],
    );
  }

  String get dateFormatee =>
      '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year} '
      'à ${date.hour.toString().padLeft(2, '0')}:'
      '${date.minute.toString().padLeft(2, '0')}';

  Future<Uint8List> creerPdf() async {
    final font = await chargerPolicePdf();
    final pdf = pw.Document(
      theme: pw.ThemeData.withFont(base: font, bold: font),
    );
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(42),
        build: (_) => [
          pw.Text(
            'DIVINA LLC',
            style: pw.TextStyle(fontSize: 13, color: PdfColors.deepPurple700),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            titre,
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 7),
          pw.Text('Notification automatique · $dateFormatee'),
          pw.SizedBox(height: 14),
          pw.Divider(color: PdfColors.deepPurple200),
          for (final section in sections) ...[
            pw.SizedBox(height: 12),
            pw.Text(
              section.titre,
              style: pw.TextStyle(
                fontSize: 12,
                fontWeight: pw.FontWeight.bold,
                color: PdfColors.deepPurple700,
              ),
            ),
            pw.SizedBox(height: 5),
            pw.Text(
              section.texte,
              style: const pw.TextStyle(fontSize: 10, lineSpacing: 3),
            ),
          ],
        ],
      ),
    );
    return pdf.save();
  }
}
