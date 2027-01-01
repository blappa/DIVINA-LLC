/// Mensualités contractuelles utilisées pour les statistiques de loyers.
/// Les montants des échéances et les paiements anticipés ne changent pas le tarif.
List<Map<String, dynamic>> mensualitesLoyersStatistiques({
  required List<Map<String, dynamic>> contrats,
  required List<Map<String, dynamic>> factures,
  required List<Map<String, dynamic>> logements,
}) {
  DateTime? date(Object? valeur) {
    final DateTime? jour = valeur is DateTime
        ? valeur
        : DateTime.tryParse(valeur?.toString() ?? '');
    return jour == null ? null : DateTime.utc(jour.year, jour.month, jour.day);
  }

  int montant(Object? valeur) =>
      valeur is num ? valeur.toInt() : int.tryParse('$valeur') ?? 0;

  DateTime mois(DateTime ancre, int index) {
    final debut = DateTime.utc(ancre.year, ancre.month + index);
    final dernierJour = DateTime.utc(debut.year, debut.month + 1, 0).day;
    return DateTime.utc(
      debut.year,
      debut.month,
      ancre.day <= dernierJour ? ancre.day : dernierJour,
    );
  }

  final baux = contrats.where((c) {
    return c['archive'] != true &&
        const {
          'ACTIF',
          'TERMINE',
          'RENOUVELE',
          'RESILIE',
          'RUPTURE',
        }.contains(c['statut']) &&
        date(c['date_debut']) != null &&
        date(c['date_fin']) != null &&
        montant(c['loyer_mensuel']) > 0;
  }).toList();

  final mensualites = <Map<String, dynamic>>[];
  final couvertures = <String, List<Map<String, dynamic>>>{};
  void ajouter(
    Map<String, dynamic> source,
    DateTime debut,
    DateTime fin,
    int tarif, {
    int supplementDernierMois = 0,
    int? indexDernierMois,
  }) {
    if ((tarif <= 0 && supplementDernierMois <= 0) ||
        source['locataire_id'] == null ||
        source['logement_id'] == null) {
      return;
    }
    final cle =
        '${source['proprietaire_id']}:${source['locataire_id']}:${source['logement_id']}';
    final couverture = couvertures.putIfAbsent(cle, () => []);
    final nombre = (fin.year - debut.year) * 12 + fin.month - debut.month;
    for (var index = 0; index < nombre; index++) {
      final premier = mois(debut, index);
      final dernier = mois(debut, index + 1);
      if (dernier.isAfter(fin)) break;
      // Le contrat prime sur les factures qui répètent sa période. Deux
      // factures (acompte/solde) ne créent pas deux fois le même mois de loyer.
      final dejaCouvert = couverture.any(
        (m) =>
            m['locataire_id'] == source['locataire_id'] &&
            m['logement_id'] == source['logement_id'] &&
            premier.isBefore(m['periode_fin'] as DateTime) &&
            dernier.isAfter(m['periode_debut'] as DateTime),
      );
      if (dejaCouvert) continue;
      final mensualite = <String, dynamic>{
        'locataire_id': source['locataire_id'],
        'logement_id': source['logement_id'],
        'proprietaire_id': source['proprietaire_id'],
        'source_id': source['id'],
        'nature': 'LOYER',
        'periode_debut': premier,
        'periode_fin': dernier,
        'montant_attendu':
            tarif + (index == indexDernierMois ? supplementDernierMois : 0),
      };
      mensualites.add(mensualite);
      couverture.add(mensualite);
    }
  }

  for (final bail in baux) {
    final debut = date(bail['date_debut'])!;
    var fin = date(bail['date_fin'])!;
    final cloture = date(bail['date_cloture']);
    if (cloture != null && cloture.isBefore(fin)) fin = cloture;
    ajouter(bail, debut, fin, montant(bail['loyer_mensuel']));
  }

  for (final facture in factures) {
    if (facture['nature'] != 'LOYER' ||
        facture['archive'] == true ||
        facture['echeance_id'] != null)
      continue;
    final debut = date(facture['periode_debut']);
    final dernier = date(facture['periode_fin']);
    if (debut == null || dernier == null || dernier.isBefore(debut)) continue;
    // Les anciennes factures utilisent parfois une borne de fin inclusive.
    // Ajouter un jour permet de retrouver la mensualité ancrée sans compter
    // une période incomplète comme un mois entier.
    final fin = dernier.add(const Duration(days: 1));
    final tarifs =
        baux
            .where(
              (bail) =>
                  bail['locataire_id'] == facture['locataire_id'] &&
                  bail['logement_id'] == facture['logement_id'],
            )
            .toList()
          ..sort(
            (a, b) => debut
                .difference(date(a['date_fin'])!)
                .inDays
                .abs()
                .compareTo(debut.difference(date(b['date_fin'])!).inDays.abs()),
          );
    var tarif = tarifs.isEmpty ? 0 : montant(tarifs.first['loyer_mensuel']);
    if (tarif <= 0) {
      for (final logement in logements) {
        if (logement['id'] == facture['logement_id']) {
          tarif = montant(logement['loyer_mensuel']);
          break;
        }
      }
    }
    // Une facture type contrat peut exister avant le premier bail formel.
    var supplementDernierMois = 0;
    int? indexDernierMois;
    if (tarif <= 0 && facture['type_contrat'] == true) {
      var nombre = 0;
      while (!mois(debut, nombre + 1).isAfter(fin)) {
        nombre++;
      }
      if (nombre > 0) {
        tarif = montant(facture['montant']) ~/ nombre;
        supplementDernierMois = montant(facture['montant']) % nombre;
        indexDernierMois = nombre - 1;
      }
    }
    ajouter(
      facture,
      debut,
      fin,
      tarif,
      supplementDernierMois: supplementDernierMois,
      indexDernierMois: indexDernierMois,
    );
  }
  return mensualites;
}
