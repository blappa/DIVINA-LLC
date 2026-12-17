import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

enum TypeDocumentCommande {
  paiement('paiement', 'Preuve de paiement'),
  facture('facture', 'Facture'),
  livraison('livraison', 'Bon de livraison'),
  devis('devis', 'Devis'),
  autre('autre', 'Autre document');

  const TypeDocumentCommande(this.code, this.libelle);

  final String code;
  final String libelle;
}

typedef DocumentCommande = ({String chemin, TypeDocumentCommande type});

Future<({Uint8List contenu, String extension, String typeContenu})?>
choisirJustificatifPaiement() async {
  final fichier = await FilePicker.pickFile(
    type: FileType.custom,
    allowedExtensions: const ['pdf', 'jpg', 'jpeg', 'png'],
  );
  if (fichier == null) return null;
  final taille = await fichier.length();
  if (taille != null && taille > 6 * 1024 * 1024) {
    throw const FormatException('Le justificatif ne doit pas dépasser 6 Mo.');
  }
  final contenu = await fichier.readAsBytes();
  if (contenu.isEmpty || contenu.length > 6 * 1024 * 1024) {
    throw const FormatException('Le justificatif est vide ou dépasse 6 Mo.');
  }
  final pdf =
      contenu.length >= 5 &&
      contenu[0] == 0x25 &&
      contenu[1] == 0x50 &&
      contenu[2] == 0x44 &&
      contenu[3] == 0x46 &&
      contenu[4] == 0x2d;
  final jpeg =
      contenu.length >= 3 &&
      contenu[0] == 0xff &&
      contenu[1] == 0xd8 &&
      contenu[2] == 0xff;
  final png =
      contenu.length >= 8 &&
      contenu[0] == 0x89 &&
      contenu[1] == 0x50 &&
      contenu[2] == 0x4e &&
      contenu[3] == 0x47 &&
      contenu[4] == 0x0d &&
      contenu[5] == 0x0a &&
      contenu[6] == 0x1a &&
      contenu[7] == 0x0a;
  if (!pdf && !jpeg && !png) {
    throw const FormatException('Sélectionnez un PDF, JPEG ou PNG valide.');
  }
  return (
    contenu: contenu,
    extension: pdf ? 'pdf' : (jpeg ? 'jpg' : 'png'),
    typeContenu: pdf ? 'application/pdf' : (jpeg ? 'image/jpeg' : 'image/png'),
  );
}
