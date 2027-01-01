/// Inclut les règlements des factures type contrat sans compter deux fois les
/// paiements déjà liés à la facture ou à son échéance. Une facture non réglée
/// apparaît à titre d'information avec un montant encaissé nul.
List<Map<String, dynamic>> inclureFacturesContratDansPaiements(
  List<Map<String, dynamic>> paiements,
  List<Map<String, dynamic>> factures, {
  String? locataireId,
}) {
  int montant(Object? valeur) => valeur is num ? valeur.toInt() : 0;
  final lignes = paiements.map(Map<String, dynamic>.from).toList();
  for (final facture in factures) {
    final tenant = facture['locataire_id']?.toString();
    if ((locataireId != null && tenant != locataireId) ||
        facture['archive'] == true ||
        !(facture['type_contrat'] == true ||
            facture['contrat_facture_id'] != null ||
            facture['frequence_recurrence'] == 'CONTRAT')) {
      continue;
    }
    final id = facture['id']?.toString();
    if (id == null) continue;
    final lies = lignes
        .where(
          (paiement) =>
              paiement['locataire_id']?.toString() == tenant &&
              (paiement['facture_id']?.toString() == id ||
                  (facture['echeance_id'] != null &&
                      paiement['echeance_id'] == facture['echeance_id'])),
        )
        .toList();
    var dejaEncaisse = 0;
    for (final paiement in lies) {
      paiement['facture_type_contrat'] = true;
      paiement['facture_reference'] = facture['reference'];
      paiement['facture_id'] ??= id;
      if (paiement['sens'] == 'ENTREE')
        dejaEncaisse += montant(paiement['montant']);
      if (paiement['sens'] == 'SORTIE')
        dejaEncaisse -= montant(paiement['montant']);
    }
    final soldeEncaisse =
        montant(facture['montant_paye']) -
        montant(facture['montant_caution_impute']) -
        montant(facture['montant_pris_en_charge_divina']) -
        dejaEncaisse;
    if (soldeEncaisse > 0 || lies.isEmpty) {
      lignes.add({
        'id': 'facture-contrat-paiement:$id',
        'locataire_id': tenant,
        'proprietaire_id': facture['proprietaire_id'],
        'facture_id': id,
        'facture_type_contrat': true,
        'facture_reference': facture['reference'],
        'nature': 'FACTURE_TYPE_CONTRAT',
        'sens': soldeEncaisse > 0 ? 'ENTREE' : 'NEUTRE',
        'montant': soldeEncaisse > 0 ? soldeEncaisse : 0,
        'date_paiement':
            facture['date_paiement'] ??
            facture['date_limite'] ??
            facture['created_at'],
        'reference_transaction': facture['reference'],
        'statut': facture['statut'],
        'description': facture['libelle'],
        'justificatif_path': facture['document_path'],
      });
    }
  }
  return lignes;
}
