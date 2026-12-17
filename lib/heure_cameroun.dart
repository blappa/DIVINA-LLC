// Les composantes obtenues sont civiles : ne pas utiliser cette valeur comme instant.
DateTime heureCameroun(DateTime instant) =>
    instant.toUtc().add(const Duration(hours: 1));

DateTime? lireHeureCameroun(Object? valeur) {
  final texte = valeur?.toString() ?? '';
  final instant = DateTime.tryParse(texte);
  if (instant != null && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(texte)) {
    return DateTime.utc(instant.year, instant.month, instant.day);
  }
  return instant == null ? null : heureCameroun(instant);
}

DateTime debutDateCameroun(DateTime date) => DateTime.utc(
  date.year,
  date.month,
  date.day,
).subtract(const Duration(hours: 1));

DateTime debutJourCameroun(DateTime instant) =>
    debutDateCameroun(heureCameroun(instant));
