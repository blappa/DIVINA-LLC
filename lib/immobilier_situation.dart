/// Retard maximal d'un locataire parmi les échéances impayées fournies.
int joursRetardLocataire(
  String? locataireId,
  List<Map<String, dynamic>> echeancesEnRetard,
) {
  if (locataireId == null || locataireId.isEmpty) return 0;
  var jours = 0;
  for (final echeance in echeancesEnRetard) {
    if (echeance['locataire_id']?.toString() != locataireId) continue;
    final valeur = echeance['jours_retard'];
    final retard = valeur is num
        ? valeur.toInt()
        : int.tryParse(valeur?.toString() ?? '') ?? 0;
    if (retard > jours) jours = retard;
  }
  return jours;
}

/// Construit une ligne par locataire, en ne tenant compte que de ses échéances.
List<Map<String, dynamic>> construireSituationLocataires(
  List<Map<String, dynamic>> locataires,
  List<Map<String, dynamic>> echeancesEnRetard,
) {
  return locataires.map((locataire) {
    final id = locataire['id']?.toString();
    return {
      ...locataire,
      'jours_retard': joursRetardLocataire(id, echeancesEnRetard),
    };
  }).toList();
}
