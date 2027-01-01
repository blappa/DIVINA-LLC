import 'package:flutter/material.dart';

import 'heure_cameroun.dart';
import 'filtres_dates.dart';

const premiereAnneeStatistiquesImmobilier = premiereAnneeFiltres;

/// Dates civiles du Cameroun, représentées en UTC sans conversion de fuseau.
DateTimeRange bornesStatistiquesImmobilier({
  required String periode,
  required DateTime instant,
  int? annee,
  DateTimeRange? personnalisee,
  int decalage = 0,
}) {
  final maintenant = heureCameroun(instant);
  final aujourdHui = DateTime.utc(
    maintenant.year,
    maintenant.month,
    maintenant.day,
  );
  late DateTime debut;
  late DateTime fin;
  switch (periode) {
    case 'Aujourd’hui':
      debut = aujourdHui.add(Duration(days: decalage));
      fin = debut;
    case 'Cette semaine':
      debut = aujourdHui.add(
        Duration(days: 1 - aujourdHui.weekday + 7 * decalage),
      );
      fin = debut.add(const Duration(days: 6));
    case 'Ce trimestre':
      final mois = ((aujourdHui.month - 1) ~/ 3) * 3 + 1 + 3 * decalage;
      debut = DateTime.utc(aujourdHui.year, mois);
      fin = DateTime.utc(aujourdHui.year, mois + 3, 0);
    case 'Cette année' || 'Année précédente' || 'Année sélectionnée':
      final anneeBase = periode == 'Année sélectionnée'
          ? annee ?? aujourdHui.year
          : aujourdHui.year - (periode == 'Année précédente' ? 1 : 0);
      debut = DateTime.utc(anneeBase + decalage);
      fin = DateTime.utc(anneeBase + decalage, 12, 31);
    case 'Personnalisée' when personnalisee != null:
      final premier = DateTime.utc(
        personnalisee.start.year,
        personnalisee.start.month,
        personnalisee.start.day,
      );
      final dernier = DateTime.utc(
        personnalisee.end.year,
        personnalisee.end.month,
        personnalisee.end.day,
      );
      final duree = dernier.difference(premier).inDays + 1;
      debut = premier.add(Duration(days: duree * decalage));
      fin = dernier.add(Duration(days: duree * decalage));
    default:
      final mois =
          aujourdHui.month + decalage - (periode == 'Mois précédent' ? 1 : 0);
      debut = DateTime.utc(aujourdHui.year, mois);
      fin = DateTime.utc(aujourdHui.year, mois + 1, 0);
  }
  final premiereDate = DateTime.utc(premiereAnneeStatistiquesImmobilier);
  return DateTimeRange(
    start: debut.isBefore(premiereDate) ? premiereDate : debut,
    end: fin.isBefore(premiereDate) ? premiereDate : fin,
  );
}

bool peutReculerStatistiquesImmobilier(DateTimeRange periode) => DateTime.utc(
  periode.start.year,
  periode.start.month,
  periode.start.day,
).isAfter(DateTime.utc(premiereAnneeStatistiquesImmobilier));

/// Compare des jours civils, indépendamment du fuseau horaire de l'appareil.
bool dateDansPeriodeStatistiquesImmobilier(
  DateTime date,
  DateTimeRange periode,
) {
  DateTime jour(DateTime valeur) =>
      DateTime.utc(valeur.year, valeur.month, valeur.day);
  return !jour(date).isBefore(jour(periode.start)) &&
      !jour(date).isAfter(jour(periode.end));
}

DateTime prochainMinuitStatistiquesCameroun(DateTime instant) {
  final maintenant = heureCameroun(instant);
  return debutDateCameroun(
    DateTime.utc(maintenant.year, maintenant.month, maintenant.day + 1),
  );
}

class NavigationPeriodeStatistiques extends StatelessWidget {
  const NavigationPeriodeStatistiques({
    super.key,
    required this.periode,
    required this.onPrecedente,
    required this.onSuivante,
  });

  final DateTimeRange periode;
  final VoidCallback? onPrecedente;
  final VoidCallback onSuivante;

  String _jour(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 560),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Période précédente',
            onPressed: onPrecedente,
            color: const Color(0xFF6546A0),
            icon: const Icon(Icons.keyboard_double_arrow_left),
          ),
          Expanded(
            child: Text(
              'Période : ${_jour(periode.start)} – ${_jour(periode.end)}',
              textAlign: TextAlign.center,
              softWrap: true,
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
          IconButton(
            tooltip: 'Période suivante',
            onPressed: onSuivante,
            color: const Color(0xFF6546A0),
            icon: const Icon(Icons.keyboard_double_arrow_right),
          ),
        ],
      ),
    ),
  );
}
