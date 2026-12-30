import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'liens_partage.dart';
import 'supabase_service.dart';
import 'messages_erreur.dart';

Uri lienWhatsAppPartage(TypeLienPartage type, String id) {
  final lien = lienPartage(type, id);
  final libelle = type == TypeLienPartage.commande ? 'commande' : 'dépense';
  return Uri.https('wa.me', '/', {
    'text': 'Consulter la $libelle dans BizTrack CM :\n$lien',
  });
}

Future<void> partagerParWhatsApp(
  BuildContext context,
  TypeLienPartage type,
  String id,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final typeLien = switch (type) {
      TypeLienPartage.commande => 'commande',
      TypeLienPartage.depense => 'depense',
      TypeLienPartage.simulation => 'simulation',
      TypeLienPartage.bonFournisseur => 'bon-fournisseur',
    };
    final code = await Supa.lienPartageCourt(typeLien, id);
    final ouvert = await launchUrl(
      lienWhatsAppPartage(type, code),
      mode: LaunchMode.externalApplication,
    );
    if (!ouvert) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Impossible d’ouvrir WhatsApp.')),
      );
    }
  } on Exception catch (error) {
    messenger.showSnackBar(
      SnackBar(content: Text('Impossible de partager : ${texteErreur(error)}')),
    );
  }
}

/// Construit le lien WhatsApp d'un numéro, sans signe ni espace.
/// Un numéro camerounais sans indicatif reçoit le 237.
Uri? lienWhatsApp(String? numero, {String? message}) {
  var chiffres = (numero ?? '').replaceAll(RegExp(r'[^0-9+]'), '');
  if (chiffres.startsWith('+')) {
    chiffres = chiffres.substring(1);
  } else if (chiffres.startsWith('00')) {
    chiffres = chiffres.substring(2);
  } else if (chiffres.length == 9) {
    chiffres = '237$chiffres';
  }
  chiffres = chiffres.replaceAll('+', '');
  if (chiffres.length < 8 || chiffres.length > 15) return null;
  return Uri.https(
    'wa.me',
    '/$chiffres',
    message != null && message.isNotEmpty ? {'text': message} : null,
  );
}

Future<void> ecrireSurWhatsApp(
  BuildContext context,
  String? numero, {
  String? message,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final lien = lienWhatsApp(numero, message: message);
  var ouvert = false;
  if (lien != null) {
    try {
      ouvert = await launchUrl(lien, mode: LaunchMode.externalApplication);
    } catch (_) {
      ouvert = false;
    }
  }
  if (!ouvert) {
    messenger.showSnackBar(
      const SnackBar(content: Text('Impossible d’ouvrir WhatsApp.')),
    );
  }
}

class BoutonWhatsApp extends StatelessWidget {
  const BoutonWhatsApp({super.key, required this.numero, this.message});

  final String? numero;
  final String? message;

  @override
  Widget build(BuildContext context) {
    if (lienWhatsApp(numero) == null) return const SizedBox.shrink();
    return OutlinedButton.icon(
      onPressed: () => ecrireSurWhatsApp(context, numero, message: message),
      icon: const Icon(Icons.chat),
      label: const Text('ÉCRIRE SUR WHATSAPP'),
    );
  }
}
