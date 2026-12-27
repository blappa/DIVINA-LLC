import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'photo_commande.dart';

Future<bool> telechargerPhotoPubliqueAvecCodeBarres(
  BuildContext context, {
  required String url,
  required String codeBarres,
  required String nomFichier,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || !uri.hasAuthority) {
      throw const FormatException('Adresse de photo invalide.');
    }
    final response = await http.get(uri).timeout(const Duration(seconds: 45));
    if (response.statusCode != 200 || response.bodyBytes.isEmpty) {
      throw StateError('Photo indisponible (HTTP ${response.statusCode}).');
    }
    final bytes = photoPubliciteAvecCodeBarres(
      Uint8List.fromList(response.bodyBytes),
      codeBarres,
    );
    final nom = nomFichier
        .replaceAll(RegExp(r'[^A-Za-z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    final resultat = await FilePicker.saveFile(
      fileName: '${nom.isEmpty ? 'article' : nom}.jpg',
      bytes: bytes,
      mimeType: 'image/jpeg',
      dialogTitle: 'Enregistrer la photo avec son code-barres',
    );
    if (!kIsWeb && resultat == null) return false;
    return true;
  } catch (error) {
    if (context.mounted) {
      messenger.showSnackBar(
        SnackBar(content: Text('Téléchargement impossible : $error')),
      );
    }
    return false;
  }
}
