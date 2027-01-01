import 'package:flutter/material.dart' show DateTimeRange;

/// Loyers pas encore payés, en retard ou à venir. Les périodes postérieures à
/// la clôture d'un contrat sont exclues : elles comptent déjà comme vacantes.
int loyersNonPayesImmobilier(
  Iterable<Map<String, dynamic>> echeances,
  Iterable<Map<String, dynamic>> contrats,
) {
  final clotures = {
    for (final contrat in contrats)
      if (contrat['date_cloture'] != null)
        contrat['id']: DateTime.parse(contrat['date_cloture'].toString()),
  };
  return echeances.fold(0, (total, echeance) {
    final cloture = clotures[echeance['contrat_id']];
    final debut = DateTime.tryParse('${echeance['periode_debut']}');
    if (cloture != null && debut != null && debut.isAfter(cloture)) {
      return total;
    }
    return total + ((echeance['montant_restant'] as num?)?.round() ?? 0);
  });
}

/// Loyer perdu d'un logement : chaque jour de la période, passé ou à venir,
/// qu'aucun contrat ne couvre.
int perteVacanceImmobilier({
  required int loyerMensuel,
  required Iterable<Map<String, dynamic>> contrats,
  required DateTimeRange periode,
}) {
  if (loyerMensuel <= 0) return 0;
  // En UTC : un changement d'heure ne doit pas faire perdre un jour.
  DateTime jourUtc(DateTime date) =>
      DateTime.utc(date.year, date.month, date.day);
  DateTime? lire(Object? valeur) {
    final date = DateTime.tryParse(valeur?.toString() ?? '');
    return date == null ? null : jourUtc(date);
  }

  final couvertures = <(DateTime, DateTime)>[];
  for (final contrat in contrats) {
    final debut = lire(contrat['date_debut']);
    var fin = lire(contrat['date_fin']);
    if (contrat['archive'] == true || debut == null || fin == null) continue;
    // Un contrat résilié ou clôturé ne couvre plus après sa clôture.
    final cloture = lire(contrat['date_cloture']);
    if (cloture != null && cloture.isBefore(fin)) fin = cloture;
    couvertures.add((debut, fin));
  }

  final debut = jourUtc(periode.start);
  final fin = jourUtc(periode.end);
  var perte = 0;
  var mois = DateTime.utc(debut.year, debut.month);
  while (!mois.isAfter(fin)) {
    final joursDuMois = DateTime.utc(mois.year, mois.month + 1, 0).day;
    var joursVides = 0;
    for (var numero = 1; numero <= joursDuMois; numero++) {
      final jour = DateTime.utc(mois.year, mois.month, numero);
      if (jour.isBefore(debut) || jour.isAfter(fin)) continue;
      if (!couvertures.any(
        (c) => !jour.isBefore(c.$1) && !jour.isAfter(c.$2),
      )) {
        joursVides++;
      }
    }
    perte += (loyerMensuel * joursVides / joursDuMois).round();
    mois = DateTime.utc(mois.year, mois.month + 1);
  }
  return perte;
}
