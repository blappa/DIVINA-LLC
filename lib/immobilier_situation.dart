/// Construit une ligne par locataire, en ne tenant compte que de ses échéances.
List<Map<String, dynamic>> construireSituationLocataires(
  List<Map<String, dynamic>> locataires,
  List<Map<String, dynamic>> echeancesEnRetard,
) {
  return locataires.map((locataire) {
    final id = locataire['id']?.toString();
    var jours = 0;
    for (final echeance in echeancesEnRetard) {
      if (id == null || echeance['locataire_id']?.toString() != id) continue;
      final valeur = echeance['jours_retard'];
      final retard = valeur is num ? valeur.toInt() : 0;
      if (retard > jours) jours = retard;
    }
    return {...locataire, 'jours_retard': jours};
  }).toList();
}
