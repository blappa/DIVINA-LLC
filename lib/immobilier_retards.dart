/// Retard historique d'un encaissement. Le retard de renouvellement est figé
/// à l'enregistrement, même si le versement couvre plusieurs échéances.
int joursRetardPaiementImmobilier(
  Map<String, dynamic> paiement, {
  Object? dateLimite,
}) {
  DateTime? jour(Object? valeur) {
    final date = DateTime.tryParse(valeur?.toString() ?? '');
    return date == null ? null : DateTime.utc(date.year, date.month, date.day);
  }

  final retardRenouvellement = paiement['jours_retard_renouvellement'];
  var retard = retardRenouvellement is num ? retardRenouvellement.toInt() : 0;
  if (retard < 0) retard = 0;
  final limite = jour(dateLimite);
  final reglement = jour(paiement['date_paiement']);
  if (paiement['sens'] == 'ENTREE' && limite != null && reglement != null) {
    final retardEcheance = reglement.difference(limite).inDays;
    if (retardEcheance > retard) retard = retardEcheance;
  }
  return retard;
}
