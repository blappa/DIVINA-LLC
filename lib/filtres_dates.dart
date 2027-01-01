import 'package:flutter/material.dart' show DateTimeRange;

import 'heure_cameroun.dart';

const premiereAnneeFiltres = 2026;

DateTime get premiereDateFiltres => DateTime(premiereAnneeFiltres);

bool dateDisponibleDansFiltres(DateTime date) =>
    date.year >= premiereAnneeFiltres;

DateTime bornerDateFiltre(DateTime date) =>
    dateDisponibleDansFiltres(date) ? date : premiereDateFiltres;

DateTimeRange? bornerPeriodeFiltre(DateTimeRange? periode) =>
    periode == null || !dateDisponibleDansFiltres(periode.end)
    ? null
    : DateTimeRange(start: bornerDateFiltre(periode.start), end: periode.end);

List<int> anneesDisponiblesDansFiltres({int? derniereAnnee}) {
  final maintenant = heureCameroun(DateTime.now());
  final derniere = derniereAnnee ?? maintenant.year;
  final fin = derniere < premiereAnneeFiltres ? premiereAnneeFiltres : derniere;
  return [for (var annee = fin; annee >= premiereAnneeFiltres; annee--) annee];
}

bool periodePrecedenteDisponibleDansFiltres(DateTime debut, String periode) {
  final precedente = switch (periode) {
    'Semaine' => DateTime.utc(debut.year, debut.month, debut.day - 7),
    'Mois' => DateTime.utc(debut.year, debut.month - 1),
    _ => DateTime.utc(debut.year - 1),
  };
  return dateDisponibleDansFiltres(precedente);
}
