import 'package:http/http.dart' as http;
import 'package:supabase_flutter/supabase_flutter.dart';

final _postgrest = RegExp(
  r'PostgrestException\(message: (.*?), code: ',
  dotAll: true,
);
final _prefixe = RegExp(
  r'^(Exception|Bad state|Invalid argument\(s\)|FormatException|StateError): ',
);

/// Message lisible d'une erreur, sans nom technique de classe.
String texteErreur(Object? erreur) {
  if (erreur == null) return '';
  final description = erreur.toString();
  final erreurReseau =
      erreur is http.ClientException ||
      description.contains('SocketException') ||
      (erreur is StateError && description.contains('ClientException'));
  if (erreurReseau &&
      description.toLowerCase().contains('failed host lookup')) {
    return 'Impossible de joindre le serveur. Vérifiez votre connexion Internet, puis réessayez.';
  }
  if (erreurReseau &&
      RegExp(
        r'connection abort|connection reset|connection closed|connection refused|network is unreachable|failed to fetch',
        caseSensitive: false,
      ).hasMatch(description)) {
    return 'La connexion au serveur a été interrompue. Vérifiez votre connexion Internet, puis réessayez.';
  }
  if (erreur is PostgrestException) return erreur.message;
  if (erreur is AuthException) return erreur.message;
  var texte = description;
  final postgrest = _postgrest.firstMatch(texte);
  if (postgrest != null) return postgrest.group(1)!;
  while (_prefixe.hasMatch(texte)) {
    texte = texte.replaceFirst(_prefixe, '');
  }
  return texte;
}
