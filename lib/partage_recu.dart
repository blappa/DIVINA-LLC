import 'package:flutter/services.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'liens_partage.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';
import 'whatsapp.dart';

Future<void> envoyerRecuClient(
  BuildContext context,
  String commandeId, {
  bool copier = false,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final donnees = await Supa.preparerRecuPublic(commandeId);
    final lien = lienRecuPublic(donnees['jeton'] as String);
    if (copier) {
      await Clipboard.setData(ClipboardData(text: lien.toString()));
      messenger.showSnackBar(
        const SnackBar(content: Text('Lien du reçu copié.')),
      );
      return;
    }
    final whatsapp = lienWhatsApp(
      donnees['telephone'] as String,
      message:
          'Bonjour, merci pour votre achat chez DIVINA LLC. '
          'Retrouvez votre reçu ainsi que notre sélection personnalisée '
          'd’articles et de promotions. Vous pouvez également sélectionner '
          'de nouveaux articles et nous transmettre directement votre '
          'prochaine commande en cliquant sur ce lien : $lien. '
          'Merci pour votre confiance !',
    );
    if (whatsapp == null) {
      throw const FormatException('Le numéro du client est invalide.');
    }
    if (!await launchUrl(whatsapp, mode: LaunchMode.externalApplication)) {
      throw StateError('Impossible d’ouvrir WhatsApp.');
    }
  } catch (error) {
    messenger.showSnackBar(
      SnackBar(
        content: Text('Impossible d’envoyer le reçu : ${texteErreur(error)}'),
      ),
    );
  }
}
