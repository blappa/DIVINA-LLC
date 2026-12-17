import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';
import 'package:http/http.dart' as http;

import 'app.dart';
import 'photo_commande.dart';
import 'reconnaissance_runtime_stub.dart'
    if (dart.library.js_interop) 'reconnaissance_runtime_web.dart';
import 'supabase_service.dart';

class PropositionPhoto {
  const PropositionPhoto(this.produit, this.similarite);

  final Produit produit;
  final double similarite;
}

class ResultatReconnaissancePhoto {
  const ResultatReconnaissancePhoto(
    this.propositions,
    this.imagesIndisponibles,
  );

  final List<PropositionPhoto> propositions;
  final int imagesIndisponibles;
}

double similaritePhoto(List<double> a, List<double> b) {
  if (a.length != 1280 || b.length != 1280) {
    throw const FormatException('Vecteur de reconnaissance invalide.');
  }
  var produit = 0.0;
  var normeA = 0.0;
  var normeB = 0.0;
  for (var i = 0; i < a.length; i++) {
    if (!a[i].isFinite || !b[i].isFinite) {
      throw const FormatException('Vecteur de reconnaissance invalide.');
    }
    produit += a[i] * b[i];
    normeA += a[i] * a[i];
    normeB += b[i] * b[i];
  }
  if (normeA == 0 || normeB == 0) {
    throw const FormatException('Vecteur de reconnaissance vide.');
  }
  return produit / math.sqrt(normeA * normeB);
}

class ReconnaissancePhoto {
  final Map<String, List<double>> _cache = {};

  Future<Uint8List> _telecharger(String chemin) async {
    final uri = Uri.tryParse(chemin);
    if (uri != null && uri.hasScheme) {
      if (uri.scheme != 'https' && uri.scheme != 'http') {
        throw const FormatException('Adresse de photo non prise en charge.');
      }
      final response = await http.get(uri).timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw http.ClientException(
          'Téléchargement de photo : HTTP ${response.statusCode}.',
          uri,
        );
      }
      return response.bodyBytes;
    }
    return Supa.telechargerImage(chemin).timeout(const Duration(seconds: 30));
  }

  Future<List<double>> _vecteur(OrtSession session, Uint8List photo) async {
    final entree = await compute(preparerImageReconnaissance, photo);
    final tenseur = await OrtValue.fromList(entree, [1, 3, 224, 224]);
    Map<String, OrtValue>? sorties;
    try {
      sorties = await session.run({'input': tenseur});
      final sortie = sorties['472'];
      if (sortie == null ||
          sortie.shape.length != 2 ||
          sortie.shape[0] != 1 ||
          sortie.shape[1] != 1280) {
        throw const FormatException('Réponse du modèle invalide.');
      }
      final valeurs = await sortie.asFlattenedList();
      if (valeurs.length != 1280 || valeurs.any((valeur) => valeur is! num)) {
        throw const FormatException('Réponse du modèle invalide.');
      }
      return valeurs.cast<num>().map((valeur) => valeur.toDouble()).toList();
    } finally {
      await tenseur.dispose();
      if (sorties != null) {
        for (final sortie in sorties.values) {
          await sortie.dispose();
        }
      }
    }
  }

  Future<ResultatReconnaissancePhoto> rechercher(
    Uint8List photo,
    List<Produit> catalogue, {
    void Function(int, int)? progression,
    int? limite = 5,
  }) async {
    const cheminModele = 'assets/models/mobilenetv2-features.onnx';
    await preparerRuntimeReconnaissance();
    final runtime = OnnxRuntime();
    final session = kIsWeb
        ? await runtime.createSession('assets/$cheminModele')
        : await runtime.createSessionFromAsset(cheminModele);
    try {
      final requete = await _vecteur(session, photo);
      final propositions = <PropositionPhoto>[];
      final articles = catalogue
          .where((p) => p.imageUrl?.isNotEmpty == true)
          .toList();
      var indisponibles = catalogue.length - articles.length;
      for (var index = 0; index < articles.length; index++) {
        final produit = articles[index];
        final chemin = produit.imageUrl!;
        try {
          final vecteur =
              _cache[chemin] ??
              await _vecteur(session, await _telecharger(chemin));
          _cache[chemin] = vecteur;
          propositions.add(
            PropositionPhoto(produit, similaritePhoto(requete, vecteur)),
          );
        } on Exception catch (error) {
          indisponibles++;
          debugPrint('Photo catalogue indisponible (${produit.code}) : $error');
        }
        progression?.call(index + 1, articles.length);
      }
      propositions.sort((a, b) {
        final ordre = b.similarite.compareTo(a.similarite);
        return ordre != 0 ? ordre : a.produit.code.compareTo(b.produit.code);
      });
      return ResultatReconnaissancePhoto(
        limite == null ? propositions : propositions.take(limite).toList(),
        indisponibles,
      );
    } finally {
      await session.close();
    }
  }
}
