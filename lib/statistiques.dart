import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'heure_cameroun.dart';
import 'filtres_dates.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:divina_shopping/app.dart';
import 'supabase_service.dart';
import 'cache_photos_produits.dart';
import 'cadre_liste_vide.dart';
import 'commandes_vente.dart';
import 'messages_erreur.dart';
import 'prix_achat.dart';
import 'groupes.dart';
import 'recherche_article.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:share_plus/share_plus.dart';
import 'xlsx_export.dart';

typedef TopProduit = ({
  String nom,
  String code,
  int quantite,
  int total,
  String? image,
});

class _TopLocataireStat {
  const _TopLocataireStat({
    required this.id,
    required this.nom,
    required this.enRegle,
    required this.joursRetard,
    required this.echeancesPayees,
    required this.montantVerse,
  });

  final String id;
  final String nom;
  final bool enRegle;
  final int joursRetard;
  final int echeancesPayees;
  final int montantVerse;
}

class _LigneTopStatistique {
  const _LigneTopStatistique.article(TopProduit valeur)
    : article = valeur,
      locataire = null;
  const _LigneTopStatistique.locataire(_TopLocataireStat valeur)
    : article = null,
      locataire = valeur;

  final TopProduit? article;
  final _TopLocataireStat? locataire;
}

List<TopProduit> calculerTopProduits(
  List<Map<String, dynamic>> ventes, {
  DateTime? maintenant,
  int limite = 10,
}) {
  final produits = <String, TopProduit>{};
  for (final vente in ventesProduitsDernier30Jours(
    ventes,
    maintenant: maintenant,
  )) {
    final nom = vente['produit']?.toString() ?? 'Article';
    final code = vente['article_code']?.toString() ?? '';
    final cle = code.isEmpty ? 'nom:$nom' : 'code:$code';
    final precedent = produits[cle];
    produits[cle] = (
      nom: nom,
      code: code,
      quantite:
          (precedent?.quantite ?? 0) + ((vente['qte'] as num?)?.toInt() ?? 0),
      total: (precedent?.total ?? 0) + ((vente['total'] as num?)?.toInt() ?? 0),
      image: vente['image_produit_url']?.toString() ?? precedent?.image,
    );
  }
  final classement = produits.values.toList()
    ..sort((a, b) {
      final parQuantite = b.quantite.compareTo(a.quantite);
      if (parQuantite != 0) return parQuantite;
      final parTotal = b.total.compareTo(a.total);
      return parTotal != 0 ? parTotal : a.nom.compareTo(b.nom);
    });
  return classement.take(limite).toList();
}

List<_LigneTopStatistique> _composerTopStatistiques(
  List<TopProduit> produits,
  List<_TopLocataireStat> locataires,
) {
  final places = List<_LigneTopStatistique?>.filled(10, null);
  final locatairesRetenus = locataires.take(2).toList();
  if (locatairesRetenus.length >= 2) {
    places[1] = _LigneTopStatistique.locataire(locatairesRetenus[0]);
    places[5] = _LigneTopStatistique.locataire(locatairesRetenus[1]);
  } else if (locatairesRetenus.length == 1) {
    places[4] = _LigneTopStatistique.locataire(locatairesRetenus.single);
  }
  var indexProduit = 0;
  for (var index = 0; index < places.length; index++) {
    if (places[index] != null || indexProduit >= produits.length) continue;
    places[index] = _LigneTopStatistique.article(produits[indexProduit++]);
  }
  return places.whereType<_LigneTopStatistique>().toList(growable: false);
}

int? calculerBeneficePeriode(
  List<Map<String, dynamic>> ventes,
  DateTime debut,
  DateTime fin,
) {
  var benefice = 0;
  for (final vente in ventes) {
    final date = lireHeureCameroun(
      vente['date_comptable'] ?? vente['created_at'],
    );
    if (date == null) return null;
    final jour = DateTime(date.year, date.month, date.day);
    if (jour.isBefore(debut) || !jour.isBefore(fin)) continue;
    final total = vente['total'];
    final cout = vente['cout'];
    if (total is! num || cout is! num) return null;
    benefice += total.toInt() - cout.toInt();
  }
  return benefice;
}

const _nomsMoisFrancais = [
  'janvier',
  'février',
  'mars',
  'avril',
  'mai',
  'juin',
  'juillet',
  'août',
  'septembre',
  'octobre',
  'novembre',
  'décembre',
];

const _nomsMoisAbregesFrancais = [
  'janv.',
  'févr.',
  'mars',
  'avr.',
  'mai',
  'juin',
  'juil.',
  'août',
  'sept.',
  'oct.',
  'nov.',
  'déc.',
];

DateTime debutPeriodeCa(DateTime maintenant, String periode, int decalage) {
  return switch (periode) {
    'Semaine' => DateTime(
      maintenant.year,
      maintenant.month,
      maintenant.day - (maintenant.weekday - 1 + decalage * 7),
    ),
    'Mois' => DateTime(maintenant.year, maintenant.month - decalage, 1),
    _ => DateTime(maintenant.year - decalage, 1, 1),
  };
}

DateTime _finPeriodeCa(DateTime debut, String periode) {
  return switch (periode) {
    'Semaine' => DateTime(debut.year, debut.month, debut.day + 7),
    'Mois' => DateTime(debut.year, debut.month + 1, 1),
    _ => DateTime(debut.year + 1, 1, 1),
  };
}

int _totalCaMouvementsPeriode(
  List<Map<String, dynamic>> mouvements,
  DateTime debut,
  DateTime fin,
) {
  var total = 0;
  for (final mouvement in mouvements) {
    final date = lireHeureCameroun(mouvement['created_at']);
    if (date == null) continue;
    final jour = DateTime(date.year, date.month, date.day);
    if (jour.isBefore(debut) || !jour.isBefore(fin)) continue;
    total += (mouvement['total'] as num?)?.toInt() ?? 0;
  }
  return total;
}

String _libelleDatePeriodeCa(String periode, DateTime debut, DateTime fin) {
  if (periode == 'Semaine') {
    final dernierJour = DateTime(fin.year, fin.month, fin.day - 1);
    String dateFormatee(DateTime date, {required bool avecAnnee}) =>
        '${date.day} ${_nomsMoisAbregesFrancais[date.month - 1]}'
        '${avecAnnee ? ' ${date.year}' : ''}';
    final debutFormate = dateFormatee(
      debut,
      avecAnnee: debut.year != dernierJour.year,
    );
    final finFormate = dateFormatee(dernierJour, avecAnnee: true);
    return '$debutFormate – $finFormate';
  }
  if (periode == 'Mois') {
    final moisAnnee = '${_nomsMoisFrancais[debut.month - 1]} ${debut.year}';
    return '${moisAnnee[0].toUpperCase()}${moisAnnee.substring(1)}';
  }
  return '${debut.year}';
}

String _libelleComparaisonPeriode(String periode) => switch (periode) {
  'Semaine' => 'semaine précédente',
  'Mois' => 'mois précédent',
  _ => 'année précédente',
};

/// Taille de police du montant du chiffre d'affaires, réduite selon le
/// nombre de chiffres pour rester lisible sans jamais faire passer
/// « FCFA » à la ligne (le FittedBox qui l'entoure garantit en plus
/// qu'il ne sera jamais découpé, même au-delà de 8 chiffres).
double _tailleMontantCa(int montant) {
  final chiffres = montant.abs().toString().length;
  if (chiffres <= 5) return 64;
  if (chiffres == 6) return 54;
  if (chiffres == 7) return 46;
  return 40;
}

String _formatMontant(int montant) {
  if (montant == 0) {
    return '0 FCFA';
  }
  // Formater avec séparateur de milliers
  return '${montant.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (Match m) => '${m[1]} ')} FCFA';
}

class CarteChiffreAffaires extends StatelessWidget {
  const CarteChiffreAffaires({
    super.key,
    required this.periode,
    required this.debutPeriode,
    required this.total,
    required this.totalPrecedent,
    required this.benefice,
    required this.onPeriodeChange,
    required this.onPrecedent,
    required this.onSuivant,
    this.erreurIndicateurs,
    this.chargementIndicateurs = false,
    this.beneficeNet = false,
  });

  final String periode;
  final DateTime debutPeriode;
  final int? total;
  final int? totalPrecedent;
  final int? benefice;
  final ValueChanged<String> onPeriodeChange;
  final VoidCallback? onPrecedent;
  final VoidCallback? onSuivant;
  final String? erreurIndicateurs;
  final bool chargementIndicateurs;
  final bool beneficeNet;

  @override
  Widget build(BuildContext context) {
    final finPeriode = _finPeriodeCa(debutPeriode, periode);
    final totalPeriode = total ?? 0;
    final precedent = totalPrecedent ?? 0;
    final diff = totalPeriode - precedent;
    final pct = precedent == 0
        ? '0.0'
        : (diff / precedent * 100).toStringAsFixed(1);
    final benefice = this.benefice;
    final libelleBenefice = beneficeNet ? 'Bénéfice net' : 'Bénéfice global';
    final libelleMarge = beneficeNet ? 'Marge nette' : 'Marge globale';
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: ['Semaine', 'Mois', 'Année'].map((p) {
              final actif = p == periode;
              return Expanded(
                child: GestureDetector(
                  onTap: actif ? null : () => onPeriodeChange(p),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: actif ? bleuNuit : Colors.transparent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      p,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: actif ? Colors.white : Colors.grey,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 16),
        Container(
          key: const ValueKey('carte_chiffre_affaires'),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF17243A), Color(0xFF040C19)],
            ),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: const Color(0xFF77674C)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Row(
                children: [
                  IconButton(
                    key: const ValueKey('navigation_ca_precedente'),
                    tooltip: 'Période précédente',
                    onPressed:
                        periodePrecedenteDisponibleDansFiltres(
                          debutPeriode,
                          periode,
                        )
                        ? onPrecedent
                        : null,
                    icon: const Icon(Icons.chevron_left),
                    style: IconButton.styleFrom(
                      foregroundColor: Colors.white70,
                      disabledForegroundColor: Colors.white24,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Chiffre d’affaires - $periode',
                          key: const ValueKey('titre_periode_ca'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          _libelleDatePeriodeCa(
                            periode,
                            debutPeriode,
                            finPeriode,
                          ),
                          key: const ValueKey('sous_titre_periode_ca'),
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: Colors.white54,
                            fontSize: 13,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    key: const ValueKey('navigation_ca_suivante'),
                    tooltip: 'Période suivante',
                    onPressed: onSuivant,
                    icon: const Icon(Icons.chevron_right),
                    style: IconButton.styleFrom(
                      foregroundColor: Colors.white70,
                      disabledForegroundColor: Colors.white24,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  total == null ? '—' : '$totalPeriode FCFA',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: _tailleMontantCa(totalPeriode),
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(height: 18),
              if (total != null && totalPrecedent != null)
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      diff >= 0 ? Icons.trending_up : Icons.trending_down,
                      color: const Color(0xFFEB454D),
                      size: 32,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        '${diff >= 0 ? '+' : ''}${_formatMontant(diff)} '
                        '(${diff >= 0 ? '+' : ''}$pct%) vs '
                        '${_libelleComparaisonPeriode(periode)}',
                        key: const ValueKey('comparaison_periode_ca'),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Color(0xFFF0C777),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 36),
              if (erreurIndicateurs != null)
                Text(
                  'Indicateurs indisponibles : $erreurIndicateurs',
                  style: const TextStyle(color: Colors.white70),
                )
              else if (chargementIndicateurs)
                const CircularProgressIndicator()
              else
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '$libelleBenefice : ${benefice == null ? 'indisponible (coût manquant)' : _formatMontant(benefice)}',
                        style: const TextStyle(color: Colors.white70),
                      ),
                      Container(
                        key: const ValueKey('separateur_indicateurs_ca'),
                        width: 1,
                        height: 32,
                        margin: const EdgeInsets.symmetric(horizontal: 20),
                        color: const Color(0xFFB09870),
                      ),
                      Text(
                        '$libelleMarge : ${benefice == null || totalPeriode == 0 ? 'indisponible' : '${(benefice / totalPeriode * 100).toStringAsFixed(1)} %'}',
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class CalendrierChiffreAffaires extends StatelessWidget {
  const CalendrierChiffreAffaires({
    super.key,
    required this.moisAffiche,
    required this.caParJourMois,
    required this.commandesParJourMois,
    required this.quantitesParJourMois,
    this.immobilierParJour = const {},
    required this.onMoisPrecedent,
    required this.onMoisSuivant,
    required this.onJour,
  });

  final DateTime moisAffiche;
  final Map<DateTime, int> caParJourMois;
  final Map<DateTime, int> commandesParJourMois;
  final Map<DateTime, int> quantitesParJourMois;
  final Map<DateTime, int> immobilierParJour;
  final VoidCallback onMoisPrecedent;
  final VoidCallback onMoisSuivant;
  final ValueChanged<DateTime> onJour;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      const Text(
        '📅 Calendrier CA',
        textAlign: TextAlign.center,
        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
      ),
      const SizedBox(height: 12),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: _grille(),
      ),
    ],
  );

  Widget _grille() {
    final annee = moisAffiche.year;
    final mois = moisAffiche.month;
    final premierDuMois = DateTime(annee, mois);
    final dernierDuMois = DateTime(annee, mois + 1, 0);
    final nbreJours = dernierDuMois.day;
    final joursAvant = premierDuMois.weekday % 7;
    final aujourdHui = heureCameroun(DateTime.now());
    final moisNom = _libelleDatePeriodeCa('Mois', premierDuMois, dernierDuMois);
    return Column(
      children: [
        // En-tête avec navigation et période
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(
            children: [
              // Navigation mois précédent/suivant avec dates période
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Tooltip(
                      message: 'Mois précédent',
                      child: GestureDetector(
                        onTap:
                            periodePrecedenteDisponibleDansFiltres(
                              premierDuMois,
                              'Mois',
                            )
                            ? onMoisPrecedent
                            : null,
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.blue.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.blue.shade200),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                const Icon(
                                  Icons.chevron_left,
                                  size: 18,
                                  color: Colors.blue,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  '${premierDuMois.day} ${premierDuMois.month}.${premierDuMois.year % 100}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Titre du mois
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(
                        moisNom,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Tooltip(
                      message: 'Mois suivant',
                      child: GestureDetector(
                        onTap: onMoisSuivant,
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.green.shade50,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: Colors.green.shade200),
                          ),
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  '${dernierDuMois.day} ${dernierDuMois.month}.${dernierDuMois.year % 100}',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                const Icon(
                                  Icons.chevron_right,
                                  size: 18,
                                  color: Colors.green,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        // En-têtes des jours
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: ['D', 'L', 'M', 'M', 'J', 'V', 'S'].map((j) {
              return Expanded(
                child: Text(
                  j,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 11,
                    color: Colors.grey,
                  ),
                ),
              );
            }).toList(),
          ),
        ),

        // Grille des jours
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 7,
            childAspectRatio: 0.56,
          ),
          itemCount: joursAvant + nbreJours,
          itemBuilder: (context, index) {
            if (index < joursAvant) {
              return Container();
            }

            final jour = index - joursAvant + 1;
            final dateCell = DateTime(annee, mois, jour);
            final ca = caParJourMois[dateCell] ?? 0;
            final quantite = quantitesParJourMois[dateCell] ?? 0;
            final nombreCommandes = commandesParJourMois[dateCell] ?? 0;
            final nombrePaiementsImmobiliers = immobilierParJour[dateCell] ?? 0;
            final estAujourdhui = DateUtils.isSameDay(dateCell, aujourdHui);

            final aDesVentes =
                nombreCommandes > 0 ||
                nombrePaiementsImmobiliers > 0 ||
                ca != 0;
            final couleurTexte = estAujourdhui ? Colors.white : bleuNuit;
            return Container(
              margin: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                color: estAujourdhui
                    ? Colors.blue
                    : aDesVentes
                    ? Colors.blue.shade50
                    : Colors.grey.shade50,
                borderRadius: BorderRadius.circular(8),
                border: estAujourdhui
                    ? Border.all(color: Colors.transparent)
                    : Border.all(color: Colors.grey.shade200, width: 1),
              ),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  key: ValueKey(dateCell),
                  borderRadius: BorderRadius.circular(8),
                  onTap: aDesVentes ? () => onJour(dateCell) : null,
                  child: Padding(
                    padding: const EdgeInsets.all(2),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '$jour',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 11,
                            color: couleurTexte,
                          ),
                        ),
                        if (nombreCommandes > 0)
                          FittedBox(
                            child: Text(
                              '$nombreCommandes cmd',
                              style: TextStyle(
                                fontSize: 8,
                                color: couleurTexte,
                              ),
                            ),
                          ),
                        if (nombrePaiementsImmobiliers > 0)
                          FittedBox(
                            child: Text(
                              '$nombrePaiementsImmobiliers immo',
                              style: TextStyle(
                                fontSize: 8,
                                color: couleurTexte,
                              ),
                            ),
                          ),
                        if (quantite > 0 ||
                            nombrePaiementsImmobiliers > 0 ||
                            ca != 0)
                          FittedBox(
                            child: Text(
                              'C.A. ${_formatMontantCourt(ca)} FCFA',
                              style: TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                color: couleurTexte,
                              ),
                            ),
                          ),
                        if (aDesVentes)
                          FittedBox(
                            child: Text(
                              '$quantite ${quantite == 1 ? 'article' : 'articles'}',
                              style: TextStyle(
                                fontSize: 8,
                                color: couleurTexte,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }

  String _formatMontantCourt(int montant) {
    if (montant >= 1000000) {
      return '${(montant / 1000000).toStringAsFixed(1)}M';
    } else if (montant >= 1000) {
      return '${(montant / 1000).toStringAsFixed(0)}k';
    }
    return '$montant';
  }
}

class SoldesComptesTresorerie extends StatelessWidget {
  const SoldesComptesTresorerie({
    super.key,
    required this.soldes,
    this.chargement = false,
    this.erreur,
  });

  final Map<String, int> soldes;
  final bool chargement;
  final String? erreur;

  Widget _compte(String libelle, int montant, Color couleur) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: couleur.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            libelle,
            style: const TextStyle(
              fontSize: 12,
              color: Colors.grey,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${montant.toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]} ')} FCFA',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w900,
              color: couleur,
            ),
          ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: Colors.grey.shade200),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Soldes des comptes',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
        ),
        const SizedBox(height: 12),
        if (chargement)
          const Center(child: CircularProgressIndicator())
        else if (erreur != null)
          Text('Soldes indisponibles : $erreur')
        else if (soldes.isEmpty)
          const CadreListeVide('Aucune donnée de solde.')
        else
          Row(
            children: [
              _compte('Espèce', soldes['ESPECE'] ?? 0, bleuNuit),
              const SizedBox(width: 10),
              _compte('MoMo', soldes['MOMO'] ?? 0, dore),
            ],
          ),
      ],
    ),
  );
}

class StatistiquesPage extends StatefulWidget {
  const StatistiquesPage({super.key});
  @override
  State<StatistiquesPage> createState() => _StatistiquesPageState();
}

class _StatistiquesPageState extends State<StatistiquesPage> {
  String periode = 'Semaine'; // Semaine, Mois, Année
  int _periodesPrecedentesCa = 0;
  int _semainesPrecedentes = 0;
  Map<String, int> soldesComptes = {};
  List<Map<String, dynamic>> historiqueMouvements = [];
  List<Map<String, dynamic>> ventesComptables = [];
  bool _immobilierActif = false;
  List<_TopLocataireStat> _topLocatairesImmobilier = [];
  bool chargementSoldes = false;
  bool chargementHistorique = false;
  bool _actualisationEnCours = false;
  String? erreurTresorerie;
  Timer? _actualisation;

  // Calendrier et sélecteur de dates
  late DateTime dateDebut;
  late DateTime dateFin;
  String affichageCalendrier = 'Mois'; // Mois, Semaine personnalisée
  late DateTime moisAffiche; // Mois actuellement affiché dans le calendrier

  @override
  void initState() {
    super.initState();
    final aujourd = heureCameroun(DateTime.now());
    dateFin = aujourd;
    dateDebut = aujourd.subtract(const Duration(days: 30));
    moisAffiche = aujourd;
    _chargerDonneesTresorerie();
    _actualisation = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _chargerDonneesTresorerie(),
    );
  }

  @override
  void dispose() {
    _actualisation?.cancel();
    super.dispose();
  }

  DateTime? _jourStatistique(Object? valeur) {
    final date = lireHeureCameroun(valeur);
    return date == null ? null : DateTime(date.year, date.month, date.day);
  }

  List<Map<String, dynamic>> _mouvementsCaImmobilier() {
    if (!_immobilierActif) return const [];
    final resultat = <Map<String, dynamic>>[];
    for (final mouvement in historiqueMouvements) {
      final estImmobilier =
          mouvement['source_transaction'] == 'IMMOBILIER' ||
          mouvement['immobilier_paiement_id'] != null ||
          mouvement['immobilier_depense_id'] != null;
      if (!estImmobilier ||
          mouvement['immobilier_paiement_id'] == null ||
          mouvement['nature_versement'] == 'CAUTION') {
        continue;
      }
      final type = mouvement['type'];
      if (type != 'VERSEMENT' && type != 'RETRAIT') continue;
      final montant = (mouvement['montant'] as num?)?.toInt() ?? 0;
      final date = mouvement['date_comptable'] ?? mouvement['created_at'];
      resultat.add({
        ...mouvement,
        'created_at': date,
        'total': type == 'VERSEMENT' ? montant : -montant,
      });
    }
    return resultat;
  }

  List<Map<String, dynamic>> _mouvementsCaStatistiques() => [
    ...Donnees.mouvementsCa,
    ..._mouvementsCaImmobilier(),
  ];

  List<Map<String, dynamic>> _caParMois(
    List<Map<String, dynamic>> mouvements,
    DateTime maintenant,
  ) {
    final totaux = <String, int>{};
    for (final mouvement in mouvements) {
      final date = lireHeureCameroun(mouvement['created_at']);
      if (date == null) continue;
      final mois = '${date.year}-${date.month.toString().padLeft(2, '0')}';
      totaux[mois] =
          (totaux[mois] ?? 0) + ((mouvement['total'] as num?)?.toInt() ?? 0);
    }
    for (final date in [
      DateTime(maintenant.year, maintenant.month - 1),
      DateTime(maintenant.year, maintenant.month),
    ]) {
      final mois = '${date.year}-${date.month.toString().padLeft(2, '0')}';
      totaux.putIfAbsent(mois, () => 0);
    }
    return totaux.entries
        .map((entree) => {'mois': entree.key, 'ca': entree.value})
        .toList()
      ..sort((a, b) => (a['mois'] as String).compareTo(b['mois'] as String));
  }

  Future<({bool actif, List<_TopLocataireStat> locataires})>
  _chargerLocatairesTopImmobilier() async {
    try {
      final proprietaires = await Supa.getImmobilierProprietairesAccessibles();
      final ids = proprietaires
          .where((row) => row['actif_module'] == true)
          .map((row) => row['proprietaire_id']?.toString())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet();
      if (ids.isEmpty) return (actif: false, locataires: <_TopLocataireStat>[]);

      final aujourdhui = heureCameroun(DateTime.now());
      final jourActuel = DateTime(
        aujourdhui.year,
        aujourdhui.month,
        aujourdhui.day,
      );
      final donneesProprietaires = await Future.wait(
        ids.map((id) async {
          try {
            return await Future.wait<List<Map<String, dynamic>>>([
              Supa.getImmobilierLocataires(id),
              Supa.getImmobilierContrats(id),
              Supa.getImmobilierEcheances(id),
            ]);
          } catch (error) {
            debugPrint('Classement des locataires immobiliers : $error');
            return <List<Map<String, dynamic>>>[[], [], []];
          }
        }),
      );
      final locatairesParId = <String, _TopLocataireStat>{};
      for (final donnees in donneesProprietaires) {
        final locataires = donnees[0];
        final contrats = donnees[1];
        final echeances = donnees[2];
        for (final locataire in locataires) {
          if (locataire['archive'] == true ||
              locataire['date_sortie'] != null) {
            continue;
          }
          final id = locataire['id']?.toString();
          if (id == null || id.isEmpty) continue;
          final contratsActifs = contrats.where((contrat) {
            if (contrat['locataire_id']?.toString() != id ||
                contrat['archive'] == true ||
                contrat['statut'] != 'ACTIF') {
              return false;
            }
            final debut = _jourStatistique(contrat['date_debut']);
            final fin = _jourStatistique(contrat['date_fin']);
            return debut != null &&
                fin != null &&
                !debut.isAfter(jourActuel) &&
                !fin.isBefore(jourActuel);
          }).toList();
          if (contratsActifs.isEmpty) continue;
          final idsContrats = contratsActifs
              .map((contrat) => contrat['id']?.toString())
              .whereType<String>()
              .toSet();
          final echeancesActives = echeances.where((echeance) {
            return echeance['locataire_id']?.toString() == id &&
                idsContrats.contains(echeance['contrat_id']?.toString()) &&
                echeance['logement_desactive'] != true &&
                echeance['contrat_supprime'] != true;
          }).toList();
          final echeancesEnRetard = echeancesActives.where((echeance) {
            return ((echeance['montant_restant'] as num?)?.toInt() ?? 0) > 0 &&
                ((echeance['jours_retard'] as num?)?.toInt() ?? 0) > 0;
          }).toList();
          final joursRetard = echeancesEnRetard.fold<int>(
            0,
            (maximum, echeance) => math.max(
              maximum,
              (echeance['jours_retard'] as num?)?.toInt() ?? 0,
            ),
          );
          final echeancesPayees = echeancesActives.where((echeance) {
            final dateLimite = _jourStatistique(echeance['date_limite']);
            return dateLimite != null &&
                !dateLimite.isAfter(jourActuel) &&
                ((echeance['montant_restant'] as num?)?.toInt() ?? 0) == 0;
          }).length;
          final montantVerse = echeancesActives.fold<int>(
            0,
            (total, echeance) =>
                total + ((echeance['montant_paye'] as num?)?.toInt() ?? 0),
          );
          final nom = '${locataire['prenom'] ?? ''} ${locataire['nom'] ?? ''}'
              .trim();
          locatairesParId.putIfAbsent(
            id,
            () => _TopLocataireStat(
              id: id,
              nom: nom.isEmpty ? 'Locataire' : nom,
              enRegle: joursRetard == 0,
              joursRetard: joursRetard,
              echeancesPayees: echeancesPayees,
              montantVerse: montantVerse,
            ),
          );
        }
      }
      final classement = locatairesParId.values.toList()
        ..sort((a, b) {
          if (a.enRegle != b.enRegle) return a.enRegle ? -1 : 1;
          final retards = a.joursRetard.compareTo(b.joursRetard);
          if (retards != 0) return retards;
          final echeances = b.echeancesPayees.compareTo(a.echeancesPayees);
          if (echeances != 0) return echeances;
          final versements = b.montantVerse.compareTo(a.montantVerse);
          return versements != 0 ? versements : a.nom.compareTo(b.nom);
        });
      return (actif: true, locataires: classement);
    } catch (error) {
      debugPrint('Classement des locataires immobiliers : $error');
      return (actif: false, locataires: <_TopLocataireStat>[]);
    }
  }

  Future<void> _chargerDonneesTresorerie() async {
    if (_actualisationEnCours) return;
    _actualisationEnCours = true;
    try {
      setState(() {
        chargementSoldes = true;
        chargementHistorique = true;
        erreurTresorerie = null;
      });
      final soldes = await Supa.getSoldesComptes();
      if (!soldes.containsKey('ESPECE') || !soldes.containsKey('MOMO')) {
        throw StateError('Un compte de trésorerie est introuvable.');
      }
      final historique = await Supa.getHistoriqueMouvements();
      final ventes = await Supa.getVentesComptables();
      final immobilier = await _chargerLocatairesTopImmobilier();
      await actualiserCaNet();
      if (!mounted) return;
      setState(() {
        soldesComptes = soldes;
        historiqueMouvements = historique;
        ventesComptables = ventes;
        _immobilierActif = immobilier.actif;
        _topLocatairesImmobilier = immobilier.locataires;
        chargementSoldes = false;
        chargementHistorique = false;
      });
    } catch (e) {
      debugPrint('Impossible de charger la trésorerie : $e');
      if (mounted) {
        final message = texteErreur(e);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('Erreur : $message')));
        setState(() {
          erreurTresorerie = message;
          soldesComptes = {};
          historiqueMouvements = [];
          ventesComptables = [];
          chargementSoldes = false;
          chargementHistorique = false;
        });
      }
    } finally {
      _actualisationEnCours = false;
    }
  }

  Map<DateTime, int> _caParJourDansPeriode(
    DateTime debut,
    DateTime fin,
    List<Map<String, dynamic>> mouvementsCa,
  ) {
    final resultats = <DateTime, int>{};
    var dateActuelle = DateTime(debut.year, debut.month, debut.day);
    final dateLimite = DateTime(
      fin.year,
      fin.month,
      fin.day,
    ).add(const Duration(days: 1));

    while (dateActuelle.isBefore(dateLimite)) {
      resultats[dateActuelle] = 0;
      dateActuelle = dateActuelle.add(const Duration(days: 1));
    }

    for (final vente in mouvementsCa) {
      final date = lireHeureCameroun(vente['created_at']);
      if (date == null) continue;
      final dateJour = DateTime(date.year, date.month, date.day);
      if (dateJour.isAfter(
            DateTime(
              debut.year,
              debut.month,
              debut.day,
            ).subtract(const Duration(days: 1)),
          ) &&
          dateJour.isBefore(
            DateTime(fin.year, fin.month, fin.day).add(const Duration(days: 1)),
          )) {
        resultats[dateJour] =
            (resultats[dateJour] ?? 0) +
            ((vente['total'] as num?)?.toInt() ?? 0);
      }
    }

    return resultats;
  }

  Map<DateTime, int> _quantitesParJourDansPeriode(
    DateTime debut,
    DateTime fin,
  ) {
    final resultats = <DateTime, int>{};
    var dateActuelle = DateTime(debut.year, debut.month, debut.day);
    final dateLimite = DateTime(
      fin.year,
      fin.month,
      fin.day,
    ).add(const Duration(days: 1));

    while (dateActuelle.isBefore(dateLimite)) {
      resultats[dateActuelle] = 0;
      dateActuelle = dateActuelle.add(const Duration(days: 1));
    }

    for (final vente in ventesComptables) {
      if (vente['is_delivery_fee'] == true) continue;
      final date = lireHeureCameroun(
        vente['date_comptable'] ?? vente['created_at'],
      );
      if (date == null) continue;
      final dateJour = DateTime(date.year, date.month, date.day);
      if (dateJour.isAfter(
            DateTime(
              debut.year,
              debut.month,
              debut.day,
            ).subtract(const Duration(days: 1)),
          ) &&
          dateJour.isBefore(
            DateTime(fin.year, fin.month, fin.day).add(const Duration(days: 1)),
          )) {
        resultats[dateJour] =
            (resultats[dateJour] ?? 0) + ((vente['qte'] as num?)?.toInt() ?? 0);
      }
    }
    return resultats;
  }

  Map<DateTime, int> _commandesParJourDansPeriode(
    DateTime debut,
    DateTime fin,
  ) {
    final debutJour = DateTime(debut.year, debut.month, debut.day);
    final finExclusive = DateTime(fin.year, fin.month, fin.day + 1);
    final commandes = <DateTime, Set<String>>{};
    for (final vente in ventesComptables) {
      if (vente['is_delivery_fee'] == true) continue;
      final id = vente['commande_vente_id']?.toString();
      final date = lireHeureCameroun(
        vente['date_comptable'] ?? vente['created_at'],
      );
      if (id == null || id.isEmpty || date == null) continue;
      final jour = DateTime(date.year, date.month, date.day);
      if (jour.isBefore(debutJour) || !jour.isBefore(finExclusive)) continue;
      commandes.putIfAbsent(jour, () => <String>{}).add(id);
    }
    return commandes.map((jour, ids) => MapEntry(jour, ids.length));
  }

  void _afficherVentesDuJour(
    DateTime jour,
    List<Map<String, dynamic>> mouvementsImmobiliers,
  ) {
    final groupes = <String, List<Map<String, dynamic>>>{};
    var index = 0;
    for (final vente in ventesComptables) {
      if (vente['is_delivery_fee'] == true) continue;
      final date = lireHeureCameroun(
        vente['date_comptable'] ?? vente['created_at'],
      );
      if (date == null ||
          date.year != jour.year ||
          date.month != jour.month ||
          date.day != jour.day) {
        continue;
      }
      final commande = vente['commande_vente_id']?.toString();
      final operation = vente['operation_id']?.toString();
      final cle = commande != null && commande.isNotEmpty
          ? 'commande:$commande'
          : operation != null && operation.isNotEmpty
          ? 'operation:$operation'
          : 'vente:${vente['id'] ?? index}';
      groupes.putIfAbsent(cle, () => []).add(vente);
      index++;
    }
    final paiementsImmobiliers = mouvementsImmobiliers.where((mouvement) {
      final date = _jourStatistique(mouvement['created_at']);
      return date != null && date == DateTime(jour.year, jour.month, jour.day);
    }).toList();
    if (groupes.isEmpty && paiementsImmobiliers.isEmpty) return;
    final commandes = groupes.keys.any((cle) => cle.startsWith('commande:'))
        ? Supa.getCommandesVente()
        : Future.value(<Map<String, dynamic>>[]);
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Transactions du ${DateFormat('dd/MM/yyyy').format(jour)}'),
        content: SizedBox(
          width: double.maxFinite,
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: commandes,
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text(
                  'Impossible de charger les commandes : ${texteErreur(snapshot.error!)}',
                );
              }
              if (!snapshot.hasData)
                return const Center(child: CircularProgressIndicator());
              final commandesParId = {
                for (final commande in snapshot.requireData)
                  commande['id'].toString(): commande,
              };
              return ListView(
                shrinkWrap: true,
                children: [
                  for (final mouvement in paiementsImmobiliers)
                    ListTile(
                      leading: const Icon(
                        Icons.apartment_outlined,
                        color: Color(0xFF0F766E),
                      ),
                      title: Text(
                        mouvement['locataire']?.toString().trim().isNotEmpty ==
                                true
                            ? mouvement['locataire'].toString()
                            : 'Paiement immobilier',
                      ),
                      subtitle: Text(
                        [
                              mouvement['immeuble']?.toString(),
                              mouvement['logement']?.toString(),
                              mouvement['nature_versement']?.toString(),
                            ]
                            .whereType<String>()
                            .where((valeur) => valeur.isNotEmpty)
                            .join(' · '),
                      ),
                      trailing: Text(
                        '${_formatMontant((mouvement['total'] as num?)?.toInt() ?? 0)}',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                  for (final entree in groupes.entries)
                    Builder(
                      builder: (context) {
                        final commande = entree.key.startsWith('commande:')
                            ? commandesParId[entree.key.substring(
                                'commande:'.length,
                              )]
                            : null;
                        return ListTile(
                          onTap: commande == null
                              ? null
                              : () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => DetailCommandeVentePage(
                                      commande: commande,
                                      role: 'PROPRIETAIRE',
                                    ),
                                  ),
                                ),
                          title: Text(
                            entree.key.startsWith('commande:')
                                ? (commande == null
                                      ? 'Commande indisponible'
                                      : commande['reference'].toString())
                                : 'Vente directe',
                            style: commande == null
                                ? null
                                : const TextStyle(
                                    color: Colors.blue,
                                    decoration: TextDecoration.underline,
                                    fontWeight: FontWeight.bold,
                                  ),
                          ),
                          subtitle: Text(
                            '${entree.value.first['client'] ?? 'Client'} · ${entree.value.fold<int>(0, (total, vente) => total + ((vente['qte'] as num?)?.toInt() ?? 0))} articles',
                          ),
                          trailing: Text(
                            '${entree.value.fold<int>(0, (total, vente) => total + ((vente['total'] as num?)?.toInt() ?? 0))} FCFA',
                          ),
                        );
                      },
                    ),
                ],
              );
            },
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('FERMER'),
          ),
        ],
      ),
    );
  }

  List<Map<String, dynamic>> _ventesDeLaSemaine(
    List<Map<String, dynamic>> mouvementsCa, [
    int semainesPrecedentes = 0,
  ]) {
    final maintenant = heureCameroun(DateTime.now());
    final debut = maintenant.subtract(
      Duration(days: maintenant.weekday - 1 + semainesPrecedentes * 7),
    );
    final jours = ['Lun', 'Mar', 'Mer', 'Jeu', 'Ven', 'Sam', 'Dim'];
    final resultats = <Map<String, dynamic>>[];

    for (var i = 0; i < 7; i++) {
      final jour = DateTime(debut.year, debut.month, debut.day + i);
      int total = 0;
      for (final vente in mouvementsCa) {
        final date = lireHeureCameroun(vente['created_at']);
        if (date != null &&
            date.year == jour.year &&
            date.month == jour.month &&
            date.day == jour.day) {
          total += (vente['total'] as num?)?.toInt() ?? 0;
        }
      }
      resultats.add({'jour': jours[i], 'total': total});
    }
    return resultats;
  }

  @override
  Widget build(BuildContext context) {
    final maintenant = heureCameroun(DateTime.now());
    final mouvementsCa = _mouvementsCaStatistiques();
    final caMois = _caParMois(mouvementsCa, maintenant);
    final totalMoisCourant = caMois.isEmpty ? 0 : caMois.last['ca'] as int;
    final totalMoisPrecedent = caMois.length < 2
        ? 0
        : caMois[caMois.length - 2]['ca'] as int;
    final differenceMois = totalMoisCourant - totalMoisPrecedent;
    final comparaisonMois = totalMoisPrecedent == 0
        ? (totalMoisCourant == 0 ? '+0.0%' : 'Nouveau')
        : '${differenceMois >= 0 ? '+' : ''}'
              '${(differenceMois / totalMoisPrecedent * 100).toStringAsFixed(1)}%';
    final debutPeriode = debutPeriodeCa(
      maintenant,
      periode,
      _periodesPrecedentesCa,
    );
    final finPeriode = _finPeriodeCa(debutPeriode, periode);
    final debutPeriodePrecedente = debutPeriodeCa(
      maintenant,
      periode,
      _periodesPrecedentesCa + 1,
    );
    final totalPeriode = _totalCaMouvementsPeriode(
      mouvementsCa,
      debutPeriode,
      finPeriode,
    );
    final totalPeriodePrecedente = _totalCaMouvementsPeriode(
      mouvementsCa,
      debutPeriodePrecedente,
      debutPeriode,
    );
    final maxCa = caMois.fold<int>(
      1,
      (maximum, e) => math.max(maximum, e['ca'] as int),
    );
    final ventesSemaineActuelle = _ventesDeLaSemaine(mouvementsCa);
    final ventesSemaine = _semainesPrecedentes == 0
        ? ventesSemaineActuelle
        : _ventesDeLaSemaine(mouvementsCa, _semainesPrecedentes);
    final maxJour = ventesSemaine.fold<int>(
      1,
      (maximum, e) => math.max(maximum, e['total'] as int),
    );

    final tops = calculerTopProduits(ventesComptables);
    final classement = _composerTopStatistiques(
      tops,
      _immobilierActif ? _topLocatairesImmobilier : const [],
    );
    final articlesParCode = {for (final p in Donnees.produits) p.code: p};

    final debutSemaineGraphique =
        DateTime(maintenant.year, maintenant.month, maintenant.day).subtract(
          Duration(days: maintenant.weekday - 1 + 7 * _semainesPrecedentes),
        );
    final finSemaineGraphique = debutSemaineGraphique.add(
      const Duration(days: 6),
    );
    final benefice = calculerBeneficePeriode(
      ventesComptables,
      debutPeriode,
      finPeriode,
    );

    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        centerTitle: true,
        title: const Text(
          'Statistiques - PROPRIÉTAIRE',
          textAlign: TextAlign.center,
        ),
      ),
      body: Center(
        child: SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // ===== SOLDES COMPTES =====
                SoldesComptesTresorerie(
                  soldes: soldesComptes,
                  chargement: chargementSoldes,
                  erreur: erreurTresorerie,
                ),
                const SizedBox(height: 16),
                // ===== FORMULAIRE MOUVEMENT =====
                FormulaireMouvementTresorerie(
                  onMouvementComplete: _chargerDonneesTresorerie,
                ),
                const SizedBox(height: 16),
                // ===== HISTORIQUE MOUVEMENTS =====
                if (erreurTresorerie != null)
                  Text('Historique indisponible : $erreurTresorerie')
                else
                  HistoriqueMouvementsTresorerie(
                    mouvements: historiqueMouvements,
                    enChargement: chargementHistorique,
                    afficherResume: false,
                  ),
                const SizedBox(height: 16),
                CarteChiffreAffaires(
                  periode: periode,
                  debutPeriode: debutPeriode,
                  total: totalPeriode,
                  totalPrecedent: totalPeriodePrecedente,
                  benefice: benefice,
                  erreurIndicateurs: erreurTresorerie,
                  chargementIndicateurs: chargementSoldes,
                  onPeriodeChange: (p) => setState(() {
                    periode = p;
                    _periodesPrecedentesCa = 0;
                  }),
                  onPrecedent: () => setState(() => _periodesPrecedentesCa++),
                  onSuivant: _periodesPrecedentesCa == 0
                      ? null
                      : () => setState(() => _periodesPrecedentesCa--),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Semaine précédente',
                      onPressed: () => setState(() => _semainesPrecedentes++),
                      icon: const Icon(Icons.keyboard_double_arrow_left),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          const Text(
                            'Ventes de la semaine - jour par jour',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontWeight: FontWeight.w900,
                              fontSize: 16,
                            ),
                          ),
                          Text(
                            '${DateFormat('dd/MM/yyyy').format(debutSemaineGraphique)} – ${DateFormat('dd/MM/yyyy').format(finSemaineGraphique)}',
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Semaine suivante',
                      onPressed: _semainesPrecedentes == 0
                          ? null
                          : () => setState(() => _semainesPrecedentes--),
                      icon: const Icon(Icons.keyboard_double_arrow_right),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: ventesSemaine.map((v) {
                          final h =
                              math.max(0, v['total'] as int) / maxJour * 110;
                          final isMax =
                              maxJour > 0 && (v['total'] as int) == maxJour;
                          return Expanded(
                            child: Column(
                              children: [
                                Text(
                                  '${((v['total'] as int) ~/ 1000)}k',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Container(
                                  height: h,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isMax ? dore : bleuNuit,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  v['jour'] as String,
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'Chiffre d’affaires mensuel',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    children: [
                      if (caMois.isEmpty)
                        const CadreListeVide('Aucune donnée mensuelle.'),
                      for (var m in caMois)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 40,
                                child: Text(
                                  m['mois'],
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              Expanded(
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: LinearProgressIndicator(
                                    value: math.max(0, m['ca'] as int) / maxCa,
                                    minHeight: 14,
                                    backgroundColor: Colors.grey.shade200,
                                    valueColor: AlwaysStoppedAnimation(
                                      m == caMois.last ? dore : bleuNuit,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                '${m['ca']} FCFA',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      const Divider(),
                      Wrap(
                        alignment: WrapAlignment.center,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          const Text(
                            'Comparaison vs mois précédent :',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            comparaisonMois,
                            style: TextStyle(
                              color: differenceMois >= 0 ? vertC : rougeC,
                              fontWeight: FontWeight.w900,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                // ===== SECTION TOPS =====
                Text(
                  _immobilierActif
                      ? 'Top 10 · Articles et locataires'
                      : 'Top 10 des articles (30 derniers jours)',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    fontSize: 18,
                  ),
                ),
                const SizedBox(height: 12),
                // Mélange les articles et les locataires les plus réguliers.
                if (classement.isNotEmpty)
                  ListeArticlesFiltrable<MapEntry<int, _LigneTopStatistique>>(
                    articles: classement.asMap().entries,
                    scannerRecherche: true,
                    hauteurMaxResultats: 560,
                    texteRecherche: (entry) =>
                        entry.value.locataire?.nom ??
                        '${entry.value.article?.nom ?? ''} ${entry.value.article?.code ?? ''}',
                    construire: (context, entry) {
                      final idx = entry.key;
                      final locataire = entry.value.locataire;
                      if (locataire != null) {
                        return _carteTopLocataire(idx, locataire);
                      }
                      final produit = entry.value.article!;
                      final produitArticle = articlesParCode[produit.code];
                      final image = produitArticle?.imageUrl ?? produit.image;

                      return Card(
                        margin: const EdgeInsets.only(bottom: 12),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              // Numéro du top
                              CircleAvatar(
                                backgroundColor: idx == 0
                                    ? dore
                                    : idx == 1
                                    ? Colors.grey.shade400
                                    : idx == 2
                                    ? Colors.orange.shade400
                                    : Colors.blue.shade200,
                                child: Text(
                                  '${idx + 1}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              // Photo du produit
                              if (image != null && image.isNotEmpty)
                                FutureBuilder<String>(
                                  future: Supa.urlImage(image),
                                  builder: (context, snapshot) => ClipRRect(
                                    borderRadius: BorderRadius.circular(8),
                                    child:
                                        snapshot.hasData &&
                                            snapshot.data!.isNotEmpty
                                        ? Tooltip(
                                            message:
                                                'Agrandir la photo de ${produit.nom}',
                                            child: InkWell(
                                              onTap: () {
                                                final index =
                                                    ValueNotifier<int>(0);
                                                showDialog<void>(
                                                  context: context,
                                                  builder: (_) =>
                                                      _buildFullScreenGallery(
                                                        [snapshot.data!],
                                                        0,
                                                        index,
                                                      ),
                                                ).then((_) => index.dispose());
                                              },
                                              child: CachedNetworkImage(
                                                imageUrl: snapshot.data!,
                                                cacheKey: cleCachePhotoProduit(
                                                  snapshot.data!,
                                                ),
                                                cacheManager:
                                                    cachePhotosProduits,
                                                width: 60,
                                                height: 60,
                                                fit: BoxFit.cover,
                                                memCacheWidth: 180,
                                                placeholder: (_, _) =>
                                                    const SizedBox(
                                                      width: 60,
                                                      height: 60,
                                                      child: Icon(Icons.image),
                                                    ),
                                                errorWidget: (_, _, _) =>
                                                    const SizedBox(
                                                      width: 60,
                                                      height: 60,
                                                      child: Icon(
                                                        Icons
                                                            .image_not_supported,
                                                      ),
                                                    ),
                                              ),
                                            ),
                                          )
                                        : const SizedBox(
                                            width: 60,
                                            height: 60,
                                            child: Icon(Icons.image),
                                          ),
                                  ),
                                )
                              else
                                Container(
                                  width: 60,
                                  height: 60,
                                  decoration: BoxDecoration(
                                    color: Colors.grey.shade200,
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: const Icon(Icons.image_not_supported),
                                ),
                              const SizedBox(width: 10),
                              // Infos du produit
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      produit.nom,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13,
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                    const SizedBox(height: 2),
                                    Wrap(
                                      spacing: 10,
                                      children: [
                                        Text(
                                          'Qté: ${produit.quantite}',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Colors.grey,
                                          ),
                                        ),
                                        Text(
                                          'Total: ${produit.total} FCFA',
                                          style: const TextStyle(
                                            fontSize: 11,
                                            color: Colors.grey,
                                          ),
                                        ),
                                      ],
                                    ),
                                    if (produitArticle != null) ...[
                                      const SizedBox(height: 4),
                                      Wrap(
                                        spacing: 10,
                                        children: [
                                          Text(
                                            'Achat: ${prixAchatAffiche(produitArticle)}',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              color: Colors.blue,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                          Text(
                                            'Vente: ${produitArticle.prixVente} FCFA',
                                            style: const TextStyle(
                                              fontSize: 10,
                                              color: Colors.green,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  )
                else
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(
                        child: Text('Aucun article ni locataire à classer'),
                      ),
                    ),
                  ),
                const SizedBox(height: 12),
                _buildCalendrierMensuel(mouvementsCa),
                const SizedBox(height: 10),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _carteTopLocataire(int rang, _TopLocataireStat locataire) {
    final couleurRang = rang == 0
        ? dore
        : rang == 1
        ? Colors.grey.shade400
        : rang == 2
        ? Colors.orange.shade400
        : Colors.blue.shade200;
    final statut = locataire.enRegle
        ? 'En règle'
        : 'Retard · ${locataire.joursRetard} j';
    final couleurStatut = locataire.enRegle
        ? const Color(0xFF15803D)
        : const Color(0xFFB91C1C);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            CircleAvatar(
              backgroundColor: couleurRang,
              child: Text(
                '${rang + 1}',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            const SizedBox(width: 10),
            CircleAvatar(
              backgroundColor: const Color(0xFFEFF6FF),
              child: Icon(Icons.person_outline, color: bleuNuit),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    locataire.nom,
                    softWrap: true,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Locataire · $statut',
                    style: TextStyle(
                      fontSize: 11,
                      color: couleurStatut,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '${locataire.echeancesPayees} échéances réglées · ${_formatMontant(locataire.montantVerse)}',
                    style: const TextStyle(fontSize: 11, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCalendrierMensuel(List<Map<String, dynamic>> mouvementsCa) {
    // Calendrier toujours pour le mois affiché (moisAffiche)
    final annee = moisAffiche.year;
    final mois = moisAffiche.month;
    final premierDuMois = DateTime(annee, mois, 1);
    final dernierDuMois = DateTime(annee, mois + 1, 0);

    // Calculer CA et commandes pour le mois affiché
    final caParJourMois = _caParJourDansPeriode(
      premierDuMois,
      dernierDuMois,
      mouvementsCa,
    );
    final mouvementsCaImmobilier = _mouvementsCaImmobilier();
    final immobilierParJour = <DateTime, int>{};
    for (final mouvement in mouvementsCaImmobilier) {
      final date = _jourStatistique(mouvement['created_at']);
      if (date == null) continue;
      immobilierParJour[date] = (immobilierParJour[date] ?? 0) + 1;
    }
    final quantitesParJourMois = _quantitesParJourDansPeriode(
      premierDuMois,
      dernierDuMois,
    );
    final commandesParJourMois = _commandesParJourDansPeriode(
      premierDuMois,
      dernierDuMois,
    );

    return CalendrierChiffreAffaires(
      moisAffiche: moisAffiche,
      caParJourMois: caParJourMois,
      commandesParJourMois: commandesParJourMois,
      quantitesParJourMois: quantitesParJourMois,
      immobilierParJour: immobilierParJour,
      onMoisPrecedent: () => setState(() {
        moisAffiche = DateTime(moisAffiche.year, moisAffiche.month - 1);
      }),
      onMoisSuivant: () => setState(() {
        moisAffiche = DateTime(moisAffiche.year, moisAffiche.month + 1);
      }),
      onJour: (jour) => _afficherVentesDuJour(jour, mouvementsCaImmobilier),
    );
  }

  Future<String?> _chargerUrlImageArticle(String codeArticle) async {
    try {
      final photos = await Supa.getPhotosArticle(codeArticle);
      if (photos.isEmpty) return null;

      // Prioriser la photo principale
      final photoPrincipale = photos.firstWhere(
        (p) => p.principale,
        orElse: () => photos.first,
      );

      return await Supa.urlImage(photoPrincipale.chemin);
    } catch (e) {
      return null;
    }
  }

  Future<List<String>> _chargerToutesUrlsImageArticle(
    String codeArticle,
  ) async {
    try {
      final photos = await Supa.getPhotosArticle(codeArticle);
      if (photos.isEmpty) return [];

      final urls = <String>[];
      for (final photo in photos) {
        try {
          final url = await Supa.urlImage(photo.chemin);
          if (url != null) urls.add(url);
        } catch (e) {
          // Ignorer les photos défectueuses
        }
      }
      return urls;
    } catch (e) {
      return [];
    }
  }

  Widget _buildGaleriePhotos(List<String> imageUrls) {
    if (imageUrls.isEmpty) {
      return Container(
        height: 200,
        color: Colors.grey.shade200,
        child: const Center(child: Icon(Icons.image_not_supported)),
      );
    }

    final indexNotifier = ValueNotifier<int>(0);

    return ValueListenableBuilder<int>(
      valueListenable: indexNotifier,
      builder: (context, currentIndex, _) {
        final imageUrl = imageUrls[currentIndex];

        return Column(
          children: [
            // Image principale avec navigation
            Stack(
              children: [
                GestureDetector(
                  onTap: () {
                    showDialog(
                      context: context,
                      builder: (context) => _buildFullScreenGallery(
                        imageUrls,
                        currentIndex,
                        indexNotifier,
                      ),
                    );
                  },
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Stack(
                      children: [
                        CachedNetworkImage(
                          imageUrl: imageUrl,
                          cacheKey: cleCachePhotoProduit(imageUrl),
                          cacheManager: cachePhotosProduits,
                          height: 200,
                          width: double.infinity,
                          fit: BoxFit.cover,
                          memCacheWidth: 600,
                          placeholder: (_, _) => Container(
                            height: 200,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: CircularProgressIndicator(),
                            ),
                          ),
                          errorWidget: (_, _, _) => Container(
                            height: 200,
                            color: Colors.grey.shade200,
                            child: const Center(
                              child: Icon(Icons.image_not_supported),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 8,
                          right: 8,
                          child: Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Colors.black54,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: const Icon(
                              Icons.zoom_in,
                              color: Colors.white,
                              size: 20,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                // Flèche gauche
                if (imageUrls.length > 1)
                  Positioned(
                    left: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: GestureDetector(
                        onTap: () {
                          indexNotifier.value =
                              (currentIndex - 1) % imageUrls.length;
                        },
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_back,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ),
                // Flèche droite
                if (imageUrls.length > 1)
                  Positioned(
                    right: 8,
                    top: 0,
                    bottom: 0,
                    child: Center(
                      child: GestureDetector(
                        onTap: () {
                          indexNotifier.value =
                              (currentIndex + 1) % imageUrls.length;
                        },
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.arrow_forward,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            // Strip de miniatures
            if (imageUrls.length > 1) ...[
              const SizedBox(height: 8),
              SizedBox(
                height: 70,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  itemCount: imageUrls.length,
                  itemBuilder: (context, index) {
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: GestureDetector(
                        onTap: () {
                          indexNotifier.value = index;
                        },
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: index == currentIndex
                                    ? Colors.blue
                                    : Colors.grey.shade300,
                                width: index == currentIndex ? 2 : 1,
                              ),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: CachedNetworkImage(
                              imageUrl: imageUrls[index],
                              cacheKey: cleCachePhotoProduit(imageUrls[index]),
                              cacheManager: cachePhotosProduits,
                              width: 60,
                              height: 60,
                              fit: BoxFit.cover,
                              memCacheWidth: 180,
                              placeholder: (_, _) => Container(
                                width: 60,
                                height: 60,
                                color: Colors.grey.shade200,
                              ),
                              errorWidget: (_, _, _) => Container(
                                width: 60,
                                height: 60,
                                color: Colors.grey.shade200,
                                child: const Icon(
                                  Icons.image_not_supported,
                                  size: 20,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildFullScreenGallery(
    List<String> imageUrls,
    int initialIndex,
    ValueNotifier<int> indexNotifier,
  ) {
    return Dialog(
      backgroundColor: Colors.black,
      insetPadding: const EdgeInsets.all(0),
      child: ValueListenableBuilder<int>(
        valueListenable: indexNotifier,
        builder: (context, currentIndex, _) {
          return Stack(
            children: [
              InteractiveViewer(
                boundaryMargin: const EdgeInsets.all(100),
                minScale: 0.5,
                maxScale: 4,
                child: CachedNetworkImage(
                  imageUrl: imageUrls[currentIndex],
                  cacheKey: cleCachePhotoProduit(imageUrls[currentIndex]),
                  cacheManager: cachePhotosProduits,
                  fit: BoxFit.contain,
                  memCacheWidth: 1200,
                  placeholder: (_, _) =>
                      const Center(child: CircularProgressIndicator()),
                  errorWidget: (_, _, _) => const Center(
                    child: Icon(
                      Icons.image_not_supported,
                      color: Colors.white,
                      size: 48,
                    ),
                  ),
                ),
              ),
              // Flèche gauche
              if (imageUrls.length > 1)
                Positioned(
                  left: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: IconButton(
                      icon: const Icon(
                        Icons.arrow_back,
                        color: Colors.white,
                        size: 32,
                      ),
                      onPressed: () {
                        indexNotifier.value =
                            (currentIndex - 1) % imageUrls.length;
                      },
                    ),
                  ),
                ),
              // Flèche droite
              if (imageUrls.length > 1)
                Positioned(
                  right: 16,
                  top: 0,
                  bottom: 0,
                  child: Center(
                    child: IconButton(
                      icon: const Icon(
                        Icons.arrow_forward,
                        color: Colors.white,
                        size: 32,
                      ),
                      onPressed: () {
                        indexNotifier.value =
                            (currentIndex + 1) % imageUrls.length;
                      },
                    ),
                  ),
                ),
              // Compteur images
              Positioned(
                top: 16,
                left: 16,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black54,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Text(
                    '${currentIndex + 1}/${imageUrls.length}',
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
              // Bouton fermer
              Positioned(
                top: 16,
                right: 16,
                child: IconButton(
                  icon: const Icon(Icons.close, color: Colors.white, size: 28),
                  onPressed: () => Navigator.pop(context),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildListePeriode(Map<DateTime, int> caParJour) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: caParJour.length,
      itemBuilder: (context, index) {
        final entries = caParJour.entries.toList();
        final jour = entries[index].key;
        final ca = entries[index].value;

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: ca > 0 ? Colors.blue.shade50 : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.grey.shade200),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${jour.day}/${jour.month}/${jour.year}',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
                Text(
                  '$ca FCFA',
                  style: TextStyle(
                    fontWeight: FontWeight.w900,
                    color: ca > 0 ? bleuNuit : Colors.grey,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class FormulaireMouvementTresorerie extends StatefulWidget {
  final VoidCallback onMouvementComplete;

  /// Remplace l'enregistrement propriétaire (ex. administrateur pour un groupe).
  final Future<void> Function({
    required String cleOperation,
    required String type,
    required int montant,
    String? compteSourceType,
    String? compteDestType,
    required String description,
  })?
  enregistrer;

  /// Isole l'opération en attente par périmètre (ex. identifiant de groupe).
  final String? suffixeStockage;

  const FormulaireMouvementTresorerie({
    super.key,
    required this.onMouvementComplete,
    this.enregistrer,
    this.suffixeStockage,
  });

  @override
  State<FormulaireMouvementTresorerie> createState() =>
      _FormulaireMovementTresorierieState();
}

class _FormulaireMovementTresorierieState
    extends State<FormulaireMouvementTresorerie> {
  String typeMouvement = 'TRANSFERT';
  int montant = 0;
  final ctrlMontant = TextEditingController();
  final ctrlDescription = TextEditingController();
  String compteSource = 'ESPECE';
  String compteDest = 'MOMO';
  bool enCours = false;
  bool _restauration = true;
  String? _erreurStockage;
  Map<String, dynamic>? _operationEnAttente;
  final _stockage = const FlutterSecureStorage();
  String? _cleStockage;

  @override
  void initState() {
    super.initState();
    _restaurerOperation();
  }

  Future<void> _restaurerOperation() async {
    try {
      final utilisateur = Supa.client.auth.currentUser?.id;
      if (utilisateur == null) {
        throw StateError('Session utilisateur indisponible.');
      }
      _cleStockage =
          'divina.mouvement.en_attente.$utilisateur'
          '${widget.suffixeStockage == null ? '' : '.${widget.suffixeStockage}'}';
      final enregistre = await _stockage.read(key: _cleStockage!);
      if (!mounted) return;
      if (enregistre != null) {
        final operation = jsonDecode(enregistre);
        if (operation is! Map<String, dynamic> ||
            operation['cle'] is! String ||
            operation['type'] is! String ||
            !const {
              'VERSEMENT',
              'RETRAIT',
              'TRANSFERT',
            }.contains(operation['type']) ||
            operation['montant'] is! int ||
            (operation['montant'] as int) <= 0 ||
            !const {'ESPECE', 'MOMO'}.contains(operation['source']) ||
            !const {'ESPECE', 'MOMO'}.contains(operation['destination']) ||
            operation['motif'] is! String) {
          throw const FormatException('Mouvement en attente invalide.');
        }
        _operationEnAttente = operation;
        typeMouvement = operation['type'] as String;
        montant = operation['montant'] as int;
        compteSource = operation['source'] as String;
        compteDest = operation['destination'] as String;
        ctrlMontant.text = '$montant';
        ctrlDescription.text = operation['motif'] as String;
      }
    } catch (error) {
      _erreurStockage = texteErreur(error);
    } finally {
      if (mounted) setState(() => _restauration = false);
    }
  }

  String _nouvelleCleOperation() {
    final random = math.Random.secure();
    final octets = List<int>.generate(16, (_) => random.nextInt(256));
    octets[6] = (octets[6] & 15) | 64;
    octets[8] = (octets[8] & 63) | 128;
    final hex = octets.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  @override
  void dispose() {
    ctrlMontant.dispose();
    ctrlDescription.dispose();
    super.dispose();
  }

  Future<void> _enregistrerMouvement() async {
    if (enCours || _restauration || _erreurStockage != null) return;
    if (montant <= 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Montant invalide')));
      return;
    }
    if (typeMouvement == 'TRANSFERT' && compteSource == compteDest) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choisissez deux comptes différents.')),
      );
      return;
    }

    setState(() => enCours = true);
    try {
      final operation =
          _operationEnAttente ??
          {
            'cle': _nouvelleCleOperation(),
            'type': typeMouvement,
            'montant': montant,
            'source': compteSource,
            'destination': compteDest,
            'motif': ctrlDescription.text.trim(),
          };
      if (_operationEnAttente == null) {
        await _stockage.write(key: _cleStockage!, value: jsonEncode(operation));
        _operationEnAttente = operation;
      }
      final motif = operation['motif'] as String;
      final type = operation['type'] as String;
      final source = operation['source'] as String;
      final destination = operation['destination'] as String;
      final templateDesc = switch (type) {
        'TRANSFERT' => 'Transfert $source → $destination',
        'VERSEMENT' => 'Versement sur $destination',
        _ => 'Retrait de $source',
      };

      final desc = motif.isNotEmpty ? '$templateDesc\n$motif' : templateDesc;

      await (widget.enregistrer ?? Supa.enregistrerMouvementTresorerie)(
        cleOperation: operation['cle'] as String,
        type: type,
        montant: operation['montant'] as int,
        compteSourceType: type == 'VERSEMENT' ? null : source,
        compteDestType: type == 'RETRAIT' ? null : destination,
        description: desc,
      );

      await _stockage.delete(key: _cleStockage!);
      _operationEnAttente = null;
      if (!mounted) return;
      montant = 0;
      ctrlMontant.clear();
      ctrlDescription.clear();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Mouvement enregistré')));
        widget.onMouvementComplete();
      }
    } on PostgrestException catch (error) {
      if (const {'22023', '42501', 'P0002', '55000'}.contains(error.code)) {
        try {
          await _stockage.delete(key: _cleStockage!);
          _operationEnAttente = null;
        } catch (stockageError) {
          _erreurStockage = texteErreur(stockageError);
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Impossible d’enregistrer : ${texteErreur(error)}'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Impossible d’enregistrer : ${texteErreur(e)}'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => enCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final editable =
        !enCours &&
        !_restauration &&
        _erreurStockage == null &&
        _operationEnAttente == null;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Mouvement de trésorerie',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            children: [
              for (final (valeur, libelle) in [
                ('TRANSFERT', 'Transfert'),
                ('RETRAIT', 'Retrait'),
                ('VERSEMENT', 'Dépôt'),
              ])
                ChoiceChip(
                  label: Text(libelle),
                  selected: typeMouvement == valeur,
                  onSelected: editable
                      ? (_) => setState(() => typeMouvement = valeur)
                      : null,
                ),
            ],
          ),
          if (_erreurStockage != null)
            Text(
              'Mouvement indisponible : $_erreurStockage',
              style: TextStyle(color: Colors.red.shade800),
            )
          else if (_operationEnAttente != null)
            const Text(
              'Mouvement en attente de confirmation : réessayez pour éviter un doublon.',
            ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrlMontant,
            enabled: editable,
            decoration: InputDecoration(
              labelText: 'Montant (FCFA)',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              suffixIcon: const Icon(Icons.attach_money),
            ),
            keyboardType: TextInputType.number,
            onChanged: (v) => setState(() => montant = int.tryParse(v) ?? 0),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: ctrlDescription,
            enabled: editable,
            decoration: InputDecoration(
              labelText: 'Motif / Description (optionnel)',
              hintText: 'Exemple: Paiement fournisseur, Dépôt banque',
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              suffixIcon: const Icon(Icons.description),
            ),
            maxLines: 2,
          ),
          const SizedBox(height: 12),
          if (typeMouvement == 'TRANSFERT')
            Column(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        isExpanded: true,
                        value: compteSource,
                        items: const [
                          DropdownMenuItem(
                            value: 'ESPECE',
                            child: Text('Espèce'),
                          ),
                          DropdownMenuItem(value: 'MOMO', child: Text('MoMo')),
                        ],
                        onChanged: editable
                            ? (v) =>
                                  setState(() => compteSource = v ?? 'ESPECE')
                            : null,
                        decoration: InputDecoration(
                          labelText: 'De',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        isExpanded: true,
                        value: compteDest,
                        items: const [
                          DropdownMenuItem(
                            value: 'ESPECE',
                            child: Text('Espèce'),
                          ),
                          DropdownMenuItem(value: 'MOMO', child: Text('MoMo')),
                        ],
                        onChanged: editable
                            ? (v) => setState(() => compteDest = v ?? 'MOMO')
                            : null,
                        decoration: InputDecoration(
                          labelText: 'Vers',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
              ],
            )
          else
            Column(
              children: [
                DropdownButtonFormField<String>(
                  value: typeMouvement == 'VERSEMENT'
                      ? compteDest
                      : compteSource,
                  items: const [
                    DropdownMenuItem(value: 'ESPECE', child: Text('Espèce')),
                    DropdownMenuItem(value: 'MOMO', child: Text('MoMo')),
                  ],
                  onChanged: editable
                      ? (v) => setState(() {
                          if (typeMouvement == 'VERSEMENT') {
                            compteDest = v ?? 'MOMO';
                          } else {
                            compteSource = v ?? 'ESPECE';
                          }
                        })
                      : null,
                  decoration: InputDecoration(
                    labelText: 'Compte',
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
              ],
            ),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: enCours || _restauration || _erreurStockage != null
                  ? null
                  : _enregistrerMouvement,
              style: ElevatedButton.styleFrom(
                backgroundColor: bleuNuit,
                padding: const EdgeInsets.symmetric(vertical: 12),
              ),
              child: enCours
                  ? const SizedBox(
                      height: 20,
                      width: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text(
                      'ENREGISTRER',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class HistoriqueMouvementsTresorerie extends StatefulWidget {
  final List<Map<String, dynamic>> mouvements;
  final bool enChargement;

  /// Sources des rapports ; par défaut, celles du propriétaire connecté.
  final Future<List<Map<String, dynamic>>> Function()? chargerRetraits;
  final Future<List<Map<String, dynamic>>> Function()? chargerDepenses;
  final Future<List<Map<String, dynamic>>> Function()? chargerRecompenses;
  final bool filtreGroupe;
  final bool afficherResume;
  final String roleCommande;

  const HistoriqueMouvementsTresorerie({
    super.key,
    required this.mouvements,
    required this.enChargement,
    this.chargerRetraits,
    this.chargerDepenses,
    this.chargerRecompenses,
    this.filtreGroupe = true,
    this.afficherResume = true,
    this.roleCommande = 'PROPRIETAIRE',
  });

  @override
  State<HistoriqueMouvementsTresorerie> createState() =>
      _HistoriqueMouvementsTresorierieState();
}

class _HistoriqueMouvementsTresorierieState
    extends State<HistoriqueMouvementsTresorerie> {
  String periodeFiltrage = 'Tout'; // Tout, Aujourd'hui, Cette semaine, Ce mois
  String _sourceFiltrage = 'TOUTES';
  String? _typeFiltrage;
  String? _compteFiltrage;
  String? _modePaiementFiltrage;
  String? _immeubleFiltrage;
  String? _logementFiltrage;
  String? _locataireFiltrage;
  String? _natureFiltrage;
  bool _ouvertureCommande = false;
  bool _rapportRetraits = false;
  bool _chargementRetraits = false;
  String? _erreurRetraits;
  List<Map<String, dynamic>> _retraits = [];
  bool _rapportDepenses = false;
  bool _chargementDepenses = false;
  String? _erreurDepenses;
  List<Map<String, dynamic>> _depenses = [];
  bool _rapportRecompenses = false;
  bool _chargementRecompenses = false;
  String? _erreurRecompenses;
  List<Map<String, dynamic>> _recompenses = [];
  List<Map<String, dynamic>> get _sourceRapport => [
    if (_rapportRetraits) ..._retraits,
    if (_rapportDepenses) ..._depenses,
    if (_rapportRecompenses) ..._recompenses,
  ];
  final Set<String> _employesSelectionnes = {};
  final Set<String> _groupesSelectionnes = {};
  String? _groupeMouvements;
  DateTimeRange? _periodeCommandes;

  Map<String, String> get _groupesRetraits {
    final groupes = <String, String>{};
    for (final retrait in _sourceRapport) {
      final id = retrait['groupe_id']?.toString();
      if (id == null || id.isEmpty) continue;
      final label = (retrait['groupe_label'] as String?)?.trim();
      groupes[id] = label == null || label.isEmpty ? 'Groupe $id' : label;
    }
    return groupes;
  }

  Map<String, String> get _employesRetraits {
    final employes = <String, String>{};
    for (final retrait in _sourceRapport) {
      final id = retrait['employe_id'] as String?;
      if (id == null || id.isEmpty) continue;
      final nom = (retrait['employe_nom'] as String?)?.trim();
      employes[id] = nom == null || nom.isEmpty ? 'Employé $id' : nom;
    }
    return employes;
  }

  Future<void> _choisirPeriodeCommandes() async {
    final periode = await showDateRangePicker(
      context: context,
      firstDate: premiereDateFiltres,
      lastDate: DateTime(2100),
      initialDateRange: bornerPeriodeFiltre(_periodeCommandes),
      helpText: 'Période des commandes',
      saveText: 'VALIDER',
    );
    if (periode != null && mounted) {
      setState(() => _periodeCommandes = periode);
    }
  }

  Future<void> _chargerRetraits() async {
    setState(() {
      _chargementRetraits = true;
      _erreurRetraits = null;
    });
    try {
      final retraits =
          await (widget.chargerRetraits ?? Supa.getRetraitsCommandes)();
      if (!mounted) return;
      setState(() {
        _retraits = retraits;
        _chargementRetraits = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreurRetraits = texteErreur(error);
        _chargementRetraits = false;
      });
    }
  }

  List<Map<String, dynamic>> get _retraitsFiltres => _retraits.where((r) {
    final dateCommande = heureCameroun(
      DateTime.parse(r['date_commande'] as String),
    );
    final jourCommande = DateTime(
      dateCommande.year,
      dateCommande.month,
      dateCommande.day,
    );
    final periode = _periodeCommandes;
    return (_employesSelectionnes.isEmpty ||
            _employesSelectionnes.contains(r['employe_id'])) &&
        (_groupesSelectionnes.isEmpty ||
            _groupesSelectionnes.contains(r['groupe_id']?.toString())) &&
        (periode == null ||
            (!jourCommande.isBefore(periode.start) &&
                !jourCommande.isAfter(periode.end)));
  }).toList();

  bool _estAnnulationVente(Map<String, dynamic> mouvement) {
    final reference = mouvement['reference'];
    final description = mouvement['description'];
    // Libellés des contre-passations générées par maj_soldes_apres_vente.
    return reference is String &&
        (description == 'Retour commande $reference' ||
            description == 'Correction commande $reference');
  }

  ({int ventes, int retraits, int articles}) _totauxRetraits(
    List<Map<String, dynamic>> retraits,
  ) {
    final commandes = <String>{};
    var ventes = 0;
    var montant = 0;
    var articles = 0;
    for (final retrait in retraits) {
      if (_estAnnulationVente(retrait)) continue;
      montant += (retrait['montant_retrait'] as num).toInt();
      if (commandes.add(retrait['commande_id'] as String)) {
        ventes += (retrait['total_vente'] as num).toInt();
        articles += (retrait['quantite'] as num).toInt();
      }
    }
    return (ventes: ventes, retraits: montant, articles: articles);
  }

  Future<void> _imprimerRapportSelection() async {
    try {
      final retraits = _retraitsFiltres;
      final totaux = _totauxRetraits(retraits);
      final ecart = totaux.ventes - totaux.retraits;
      final lignes = _lignesRapport;
      final recompenses = _totauxRecompenses;
      final format = DateFormat('dd/MM/yyyy');
      final periode = _periodeCommandes;
      final noms = _employesRetraits;
      final employes =
          _employesSelectionnes.map((id) => noms[id] ?? 'Employé $id').toList()
            ..sort();
      final labelsGroupes = _groupesRetraits;
      final groupes =
          _groupesSelectionnes
              .map((id) => labelsGroupes[id] ?? 'Groupe $id')
              .toList()
            ..sort();
      final police = pw.Font.ttf(
        await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
      );
      final pdf = pw.Document(
        theme: pw.ThemeData.withFont(base: police, bold: police),
      );
      pdf.addPage(
        pw.MultiPage(
          pageFormat: PdfPageFormat.a4.landscape,
          maxPages: lignes.length + 20,
          build: (_) => [
            pw.Text(
              'Historique des mouvements',
              style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
            ),
            pw.SizedBox(height: 8),
            pw.Text(
              'Date commande : ${periode == null ? 'Toutes' : '${format.format(periode.start)} - ${format.format(periode.end)}'}',
            ),
            pw.Text(
              'Employés : ${employes.isEmpty ? 'Tous' : employes.join(', ')}',
            ),
            pw.Text(
              'Groupes : ${groupes.isEmpty ? 'Tous' : groupes.join(', ')}',
            ),
            pw.SizedBox(height: 12),
            pw.TableHelper.fromTextArray(
              headers: [
                'Ref Transaction',
                'Catégorie',
                'Détail',
                'Date',
                'Dépense',
                'Récompense',
                'Retrait',
                'Compte',
              ],
              data: [
                for (final ligne in lignes)
                  [
                    ligne['reference'] ?? '-',
                    ligne['categorie'],
                    ligne['detail'],
                    format.format(lireHeureCameroun(ligne['date'])!),
                    ligne['depense'] ?? '-',
                    ligne['recompense'] ?? '-',
                    ligne['retrait'] ?? '-',
                    ligne['compte'] ?? '-',
                  ],
              ],
            ),
            pw.SizedBox(height: 12),
            if (_rapportRetraits) ...[
              pw.Text(
                'Totaux bruts : annulations de vente exclues et annulations de retrait non déduites.',
              ),
              pw.Text('Total commandes : ${totaux.ventes} FCFA'),
              pw.Text('Total retraits : ${totaux.retraits} FCFA'),
              pw.Text('Total articles vendus : ${totaux.articles}'),
              pw.Text(
                ecart < 0
                    ? 'Déficit détecté : ${-ecart} FCFA'
                    : 'Aucun déficit — écart : $ecart FCFA',
              ),
            ],
            if (_rapportDepenses)
              pw.Text(
                'Total des dépenses : ${_depensesFiltrees.fold<int>(0, (s, d) => s + (d['montant'] as num).toInt())} FCFA',
              ),
            if (_rapportRecompenses) ...[
              pw.Text(
                'Total dépenses récompensées : ${recompenses.depenses} FCFA',
              ),
              pw.Text('Total récompenses : ${recompenses.recompenses} FCFA'),
              pw.Text(_libelleEcartRecompenses(recompenses.ecart)),
            ],
            if (_rapportRetraits && _rapportRecompenses) ...[
              pw.SizedBox(height: 8),
              pw.Text(
                _libelleEcartGlobal(
                  totaux.retraits - totaux.ventes,
                  recompenses.ecart,
                ),
              ),
              pw.Text(
                'Écart total = retraits - commandes + dépenses récompensées - récompenses.',
              ),
            ],
          ],
        ),
      );
      await Printing.layoutPdf(onLayout: (_) => pdf.save());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’imprimer : ${texteErreur(error)}'),
        ),
      );
    }
  }

  List<Widget> _filtresRapport() {
    final employes = _employesRetraits.entries.toList()
      ..sort((a, b) {
        final parNom = a.value.toLowerCase().compareTo(b.value.toLowerCase());
        return parNom != 0 ? parNom : a.key.compareTo(b.key);
      });
    final periode = _periodeCommandes;
    final format = DateFormat('dd/MM/yyyy');
    final groupes = _groupesRetraits.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    return [
      if (groupes.isNotEmpty)
        Material(
          color: Colors.transparent,
          child: ExpansionTile(
            title: Text(
              _groupesSelectionnes.isEmpty
                  ? 'Groupes : tous'
                  : 'Groupes : ${_groupesSelectionnes.length} sélectionné(s)',
            ),
            children: [
              TextButton(
                onPressed: _groupesSelectionnes.isEmpty
                    ? null
                    : () => setState(_groupesSelectionnes.clear),
                child: const Text('Tous les groupes'),
              ),
              for (final groupe in groupes)
                CheckboxListTile(
                  title: Text(groupe.value),
                  value: _groupesSelectionnes.contains(groupe.key),
                  onChanged: (value) => setState(() {
                    if (value == true) {
                      _groupesSelectionnes.add(groupe.key);
                    } else {
                      _groupesSelectionnes.remove(groupe.key);
                    }
                  }),
                ),
            ],
          ),
        ),
      Material(
        color: Colors.transparent,
        child: ExpansionTile(
          title: Text(
            _employesSelectionnes.isEmpty
                ? 'Employés : tous'
                : 'Employés : ${_employesSelectionnes.length} sélectionné(s)',
          ),
          children: [
            TextButton(
              onPressed: _employesSelectionnes.isEmpty
                  ? null
                  : () => setState(_employesSelectionnes.clear),
              child: const Text('Tous les employés'),
            ),
            for (final employe in employes)
              CheckboxListTile(
                title: Text(employe.value),
                value: _employesSelectionnes.contains(employe.key),
                onChanged: (value) => setState(() {
                  if (value == true) {
                    _employesSelectionnes.add(employe.key);
                  } else {
                    _employesSelectionnes.remove(employe.key);
                  }
                }),
              ),
          ],
        ),
      ),
      Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            onPressed: _choisirPeriodeCommandes,
            icon: const Icon(Icons.date_range),
            label: Text(
              periode == null
                  ? 'Dates des commandes : toutes'
                  : 'Commandes : ${format.format(periode.start)} - ${format.format(periode.end)}',
            ),
          ),
          if (periode != null)
            TextButton(
              onPressed: () => setState(() => _periodeCommandes = null),
              child: const Text('Effacer les dates des commandes'),
            ),
        ],
      ),
    ];
  }

  Widget _construireRapportDepenses() {
    if (_chargementDepenses) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_erreurDepenses != null) {
      return Column(
        children: [
          Text('Dépenses indisponibles : $_erreurDepenses'),
          TextButton(
            onPressed: _chargerDepenses,
            child: const Text('Réessayer'),
          ),
        ],
      );
    }
    final depenses = _depensesFiltrees;
    final total = depenses.fold<int>(
      0,
      (somme, d) => somme + (d['montant'] as num).toInt(),
    );
    final format = DateFormat('dd/MM/yyyy');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        if (depenses.isEmpty)
          const CadreListeVide('Aucune dépense pour ces critères.')
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: const [
                DataColumn(label: Text('N° dépense')),
                DataColumn(label: Text('Libellé')),
                DataColumn(label: Text('Montant')),
                DataColumn(label: Text('Date')),
                DataColumn(label: Text('Employé')),
                DataColumn(label: Text('Groupe')),
                DataColumn(label: Text('Statut')),
              ],
              rows: [
                for (final d in depenses)
                  DataRow(
                    cells: [
                      DataCell(Text('${d['numero_depense'] ?? '-'}')),
                      DataCell(Text('${d['libelle'] ?? ''}')),
                      DataCell(Text('${d['montant']} FCFA')),
                      DataCell(
                        Text(
                          format.format(lireHeureCameroun(d['date_depense'])!),
                        ),
                      ),
                      DataCell(Text('${d['employe_nom'] ?? '-'}')),
                      DataCell(Text('${d['groupe_label'] ?? '-'}')),
                      DataCell(Text('${d['statut'] ?? ''}')),
                    ],
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Text(
          'Total des dépenses : $total FCFA (${depenses.length})',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        TextButton.icon(
          onPressed: _chargerDepenses,
          icon: const Icon(Icons.refresh),
          label: const Text('ACTUALISER'),
        ),
      ],
    );
  }

  Future<void> _chargerDepenses() async {
    setState(() {
      _chargementDepenses = true;
      _erreurDepenses = null;
    });
    try {
      final depenses =
          await (widget.chargerDepenses ?? Supa.getDepensesEmployes)();
      if (!mounted) return;
      setState(() {
        _depenses = depenses;
        _chargementDepenses = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreurDepenses = texteErreur(error);
        _chargementDepenses = false;
      });
    }
  }

  List<Map<String, dynamic>> get _depensesFiltrees => _depenses.where((d) {
    final date = lireHeureCameroun(d['date_depense'])!;
    final jour = DateTime(date.year, date.month, date.day);
    final periode = _periodeCommandes;
    return (_employesSelectionnes.isEmpty ||
            _employesSelectionnes.contains(d['employe_id'])) &&
        (_groupesSelectionnes.isEmpty ||
            _groupesSelectionnes.contains(d['groupe_id']?.toString())) &&
        (periode == null ||
            (!jour.isBefore(periode.start) && !jour.isAfter(periode.end)));
  }).toList();

  Future<void> _chargerRecompenses() async {
    setState(() {
      _chargementRecompenses = true;
      _erreurRecompenses = null;
    });
    try {
      final recompenses =
          await (widget.chargerRecompenses ?? Supa.getDepensesRecompensees)();
      if (!mounted) return;
      setState(() {
        _recompenses = recompenses;
        _chargementRecompenses = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreurRecompenses = texteErreur(error);
        _chargementRecompenses = false;
      });
    }
  }

  List<Map<String, dynamic>> get _recompensesFiltrees =>
      _recompenses.where((d) {
        final date = lireHeureCameroun(d['date_depense'])!;
        final jour = DateTime(date.year, date.month, date.day);
        final periode = _periodeCommandes;
        return (_employesSelectionnes.isEmpty ||
                _employesSelectionnes.contains(d['employe_id'])) &&
            (_groupesSelectionnes.isEmpty ||
                _groupesSelectionnes.contains(d['groupe_id']?.toString())) &&
            (periode == null ||
                (!jour.isBefore(periode.start) && !jour.isAfter(periode.end)));
      }).toList();

  List<Map<String, dynamic>> get _lignesRapport {
    final recompenses = _rapportRecompenses
        ? _recompensesFiltrees
        : <Map<String, dynamic>>[];
    final idsRecompenses = recompenses
        .map((d) => d['depense_id']?.toString())
        .whereType<String>()
        .toSet();
    final lignes = <Map<String, dynamic>>[
      if (_rapportRetraits)
        for (final r in _retraitsFiltres)
          {
            'date': r['date_retrait'],
            'reference': r['mouvement_id'],
            'categorie': 'Retrait commande',
            'detail':
                '${r['quantite']} articles · Vente ${r['total_vente']} FCFA · '
                'Commande ${r['reference']} · ${r['date_commande']} · ${r['description']} · '
                '${r['employe_nom'] ?? '-'} · ${r['groupe_label'] ?? '-'} · ${r['statut'] ?? '-'}'
                '${_estAnnulationVente(r) ? ' · annulation vente, hors total' : ''}',
            'retrait': r['montant_retrait'],
            'compte': r['compte'],
            'reference_commande': r['reference'],
          },
      if (_rapportDepenses)
        for (final d in _depensesFiltrees)
          if (!idsRecompenses.contains(
            (d['id'] ?? d['depense_id'])?.toString(),
          ))
            {
              'date': d['date_depense'],
              'reference': d['numero_depense'],
              'categorie': 'Dépense',
              'detail':
                  '${d['libelle']} · ${d['statut']} · '
                  '${d['employe_nom'] ?? '-'} · ${d['groupe_label'] ?? '-'}',
              'depense': d['montant'],
              'compte': d['mode_retrait'],
            },
      for (final d in recompenses)
        {
          'date': d['date_depense'],
          'reference': d['numero_depense'],
          'categorie': 'Dépense récompensée',
          'detail':
              '${d['libelle']} · ${d['employe_nom'] ?? '-'} · ${d['groupe_label'] ?? '-'}',
          'depense': d['montant'],
          'recompense': d['montant_recompense'],
          'compte': d['compte'],
        },
    ];
    lignes.sort(
      (a, b) => DateTime.parse(
        b['date'] as String,
      ).compareTo(DateTime.parse(a['date'] as String)),
    );
    return lignes;
  }

  ({int depenses, int recompenses, int ecart}) get _totauxRecompenses {
    var depenses = 0;
    var recompenses = 0;
    for (final d in _recompensesFiltrees) {
      depenses += (d['montant'] as num).toInt();
      recompenses += (d['montant_recompense'] as num).toInt();
    }
    return (
      depenses: depenses,
      recompenses: recompenses,
      ecart: depenses - recompenses,
    );
  }

  String _libelleEcartRecompenses(int ecart) => switch (ecart) {
    > 0 => 'Compensation insuffisante : +$ecart FCFA',
    < 0 => 'Compensation supérieure : $ecart FCFA',
    _ => 'Équilibré — écart : 0 FCFA',
  };

  String _libelleEcartGlobal(int ecartRetraits, int ecartRecompenses) {
    final total = ecartRetraits + ecartRecompenses;
    if (total > 0) return 'Déficit global — écart total : +$total FCFA';
    if (total < 0) return 'Excédent global — écart total : $total FCFA';
    if (ecartRetraits != 0 || ecartRecompenses != 0) {
      return 'Écart global nul — écarts par catégorie à contrôler';
    }
    return 'Aucun déficit global — écart total : 0 FCFA';
  }

  Widget _recapitulatifCombine(
    ({int ventes, int retraits, int articles}) retraits,
    ({int depenses, int recompenses, int ecart}) recompenses,
  ) {
    final ecartRetraits = retraits.retraits - retraits.ventes;
    final ecartGlobal = ecartRetraits + recompenses.ecart;
    final equilibre = ecartRetraits == 0 && recompenses.ecart == 0;
    Widget ligne(String label, String valeur) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text('•  $label')),
          Text(valeur, style: const TextStyle(fontWeight: FontWeight.bold)),
        ],
      ),
    );
    return Card(
      clipBehavior: Clip.antiAlias,
      color: Colors.white,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(height: 8, color: const Color(0xFF126C68)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Commandes & Retraits',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'Annulations de vente exclues et annulations de retrait non déduites.',
                ),
                const SizedBox(height: 8),
                ligne('Total commandes :', '${retraits.ventes} FCFA'),
                ligne('Total retraits :', '${retraits.retraits} FCFA'),
                ligne('Total articles vendus :', '${retraits.articles}'),
                Text('Écart retraits − commandes : $ecartRetraits FCFA'),
                const Divider(height: 24),
                Text(
                  'Dépenses & Récompenses',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                ligne(
                  'Total dépenses récompensées :',
                  '${recompenses.depenses} FCFA',
                ),
                ligne(
                  'Total des récompenses :',
                  '${recompenses.recompenses} FCFA',
                ),
                Text(_libelleEcartRecompenses(recompenses.ecart)),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: equilibre
                        ? vertC
                        : (ecartGlobal > 0 ? rougeC : Colors.orange.shade800),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _libelleEcartGlobal(ecartRetraits, recompenses.ecart),
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Écart total = retraits − commandes + dépenses récompensées − récompenses.',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _construireRapportCombine() {
    if ((_rapportRetraits && _chargementRetraits) ||
        (_rapportDepenses && _chargementDepenses) ||
        (_rapportRecompenses && _chargementRecompenses)) {
      return const Center(child: CircularProgressIndicator());
    }
    final erreurs = [
      if (_rapportRetraits && _erreurRetraits != null) _erreurRetraits!,
      if (_rapportDepenses && _erreurDepenses != null) _erreurDepenses!,
      if (_rapportRecompenses && _erreurRecompenses != null)
        _erreurRecompenses!,
    ];
    if (erreurs.isNotEmpty) {
      return Column(
        children: [
          Text('Rapport indisponible : ${erreurs.join(' · ')}'),
          TextButton(
            onPressed: () {
              if (_rapportRetraits && _erreurRetraits != null) {
                _chargerRetraits();
              }
              if (_rapportDepenses && _erreurDepenses != null) {
                _chargerDepenses();
              }
              if (_rapportRecompenses && _erreurRecompenses != null) {
                _chargerRecompenses();
              }
            },
            child: const Text('Réessayer'),
          ),
        ],
      );
    }
    final lignes = _lignesRapport;
    final totaux = _totauxRecompenses;
    final format = DateFormat('dd/MM/yyyy');
    final retraits = _totauxRetraits(_retraitsFiltres);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        if (lignes.isEmpty)
          const CadreListeVide('Aucun mouvement pour ces critères.')
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: const [
                DataColumn(label: Text('Ref Transaction')),
                DataColumn(label: Text('Catégorie')),
                DataColumn(label: Text('Détail')),
                DataColumn(label: Text('Date')),
                DataColumn(label: Text('Dépense')),
                DataColumn(label: Text('Récompense')),
                DataColumn(label: Text('Retrait')),
                DataColumn(label: Text('Compte')),
              ],
              rows: [
                for (final ligne in lignes)
                  DataRow(
                    cells: [
                      DataCell(
                        ligne['reference_commande'] == null
                            ? Text('${ligne['reference'] ?? '-'}')
                            : TextButton(
                                onPressed: _ouvertureCommande
                                    ? null
                                    : () => _ouvrirCommande(
                                        ligne['reference_commande'] as String,
                                      ),
                                child: Text('${ligne['reference']}'),
                              ),
                      ),
                      DataCell(Text('${ligne['categorie']}')),
                      DataCell(Text('${ligne['detail']}')),
                      DataCell(
                        Text(format.format(lireHeureCameroun(ligne['date'])!)),
                      ),
                      DataCell(
                        Text(
                          ligne['depense'] == null
                              ? '-'
                              : '${ligne['depense']} FCFA',
                        ),
                      ),
                      DataCell(
                        Text(
                          ligne['recompense'] == null
                              ? '-'
                              : '${ligne['recompense']} FCFA',
                        ),
                      ),
                      DataCell(
                        Text(
                          ligne['retrait'] == null
                              ? '-'
                              : '${ligne['retrait']} FCFA',
                        ),
                      ),
                      DataCell(Text('${ligne['compte'] ?? '-'}')),
                    ],
                  ),
              ],
            ),
          ),
        if (_rapportRetraits && _rapportRecompenses)
          _recapitulatifCombine(retraits, totaux)
        else if (_rapportRetraits) ...[
          Text('Total commandes : ${retraits.ventes} FCFA'),
          Text('Total retraits : ${retraits.retraits} FCFA'),
          Text('Total articles vendus : ${retraits.articles}'),
        ],
        if (_rapportDepenses)
          Text(
            'Total des dépenses : ${_depensesFiltrees.fold<int>(0, (s, d) => s + (d['montant'] as num).toInt())} FCFA (${_depensesFiltrees.length})',
          ),
        if (_rapportRecompenses && !_rapportRetraits) ...[
          Text('Total dépenses récompensées : ${totaux.depenses} FCFA'),
          Text('Total récompenses : ${totaux.recompenses} FCFA'),
          Text(_libelleEcartRecompenses(totaux.ecart)),
        ],
      ],
    );
  }

  Widget _construireRapportRetraits() {
    if (_chargementRetraits) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_erreurRetraits != null) {
      return Column(
        children: [
          Text('Rapport indisponible : $_erreurRetraits'),
          TextButton(
            onPressed: _chargerRetraits,
            child: const Text('Réessayer'),
          ),
        ],
      );
    }
    final retraits = _retraitsFiltres;
    final totaux = _totauxRetraits(retraits);
    final ecart = totaux.ventes - totaux.retraits;
    final format = DateFormat('dd/MM/yyyy');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 12),
        if (retraits.isEmpty)
          const CadreListeVide('Aucun retrait lié pour cette période.')
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: const [
                DataColumn(label: Text('Ref Transaction')),
                DataColumn(label: Text('Commande')),
                DataColumn(label: Text('Articles')),
                DataColumn(label: Text('Total vente')),
                DataColumn(label: Text('Date commande')),
                DataColumn(label: Text('Date retrait')),
                DataColumn(label: Text('Retrait')),
                DataColumn(label: Text('Compte / motif')),
              ],
              rows: [
                for (final r in retraits)
                  DataRow(
                    cells: [
                      DataCell(Text(r['mouvement_id'] as String)),
                      DataCell(
                        TextButton(
                          onPressed: _ouvertureCommande
                              ? null
                              : () => _ouvrirCommande(r['reference'] as String),
                          child: Text(r['reference'] as String),
                        ),
                      ),
                      DataCell(Text('${r['quantite']}')),
                      DataCell(Text('${r['total_vente']} FCFA')),
                      DataCell(
                        Text(
                          format.format(
                            heureCameroun(
                              DateTime.parse(r['date_commande'] as String),
                            ),
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          format.format(
                            heureCameroun(
                              DateTime.parse(r['date_retrait'] as String),
                            ),
                          ),
                        ),
                      ),
                      DataCell(
                        Text(
                          _estAnnulationVente(r)
                              ? '${r['montant_retrait']} FCFA · annulation vente, hors total'
                              : '${r['montant_retrait']} FCFA',
                        ),
                      ),
                      DataCell(Text('${r['compte']} · ${r['description']}')),
                    ],
                  ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        const Text(
          'Totaux bruts : annulations de vente exclues et annulations de retrait non déduites.',
        ),
        Text('Total commandes : ${totaux.ventes} FCFA'),
        Text('Total retraits : ${totaux.retraits} FCFA'),
        Text('Total articles vendus : ${totaux.articles}'),
        Text(
          ecart < 0
              ? 'Déficit détecté : ${-ecart} FCFA'
              : 'Aucun déficit — écart : $ecart FCFA',
          style: TextStyle(
            fontWeight: FontWeight.bold,
            color: ecart < 0 ? rougeC : vertC,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            TextButton.icon(
              onPressed: _chargerRetraits,
              icon: const Icon(Icons.refresh),
              label: const Text('ACTUALISER'),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _ouvrirCommande(String reference) async {
    if (_ouvertureCommande) return;
    setState(() => _ouvertureCommande = true);
    try {
      final commande = await Supa.getCommandeVenteParReference(reference);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => DetailCommandeVentePage(
            commande: commande,
            role: widget.roleCommande,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’ouvrir la commande : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _ouvertureCommande = false);
    }
  }

  List<Map<String, dynamic>> _filtrerParPeriode() => _filtrerParPeriodeBrute()
      .where((m) => correspondGroupe(_groupeMouvements, m['groupe_id']))
      .toList();

  List<Map<String, dynamic>> _filtrerParPeriodeBrute() {
    final maintenant = heureCameroun(DateTime.now());
    final mouvementsFiltres = <Map<String, dynamic>>[];

    for (final mv in widget.mouvements) {
      final source = _estImmobilier(mv) ? 'IMMOBILIER' : 'COMMERCE';
      if (_sourceFiltrage != 'TOUTES' && source != _sourceFiltrage) continue;
      if (_typeFiltrage != null && mv['type'] != _typeFiltrage) continue;
      if (_compteFiltrage != null &&
          mv['compte_source_type'] != _compteFiltrage &&
          mv['compte_dest_type'] != _compteFiltrage) {
        continue;
      }
      if (_modePaiementFiltrage != null &&
          mv['mode_paiement'] != _modePaiementFiltrage)
        continue;
      if (_sourceFiltrage == 'IMMOBILIER') {
        if (_immeubleFiltrage != null &&
            mv['immeuble_id']?.toString() != _immeubleFiltrage)
          continue;
        if (_logementFiltrage != null &&
            mv['logement_id']?.toString() != _logementFiltrage)
          continue;
        if (_locataireFiltrage != null &&
            mv['locataire_id']?.toString() != _locataireFiltrage)
          continue;
        if (_natureFiltrage != null &&
            mv['nature_versement'] != _natureFiltrage) {
          continue;
        }
      }
      if (periodeFiltrage == 'Tout') {
        mouvementsFiltres.add(mv);
        continue;
      }
      final dateStr = (mv['date_comptable'] ?? mv['created_at'])?.toString();
      if (dateStr == null) continue;
      final date = lireHeureCameroun(dateStr);
      if (date == null) continue;

      bool inclure = false;
      if (periodeFiltrage == 'Aujourd\'hui') {
        inclure =
            date.year == maintenant.year &&
            date.month == maintenant.month &&
            date.day == maintenant.day;
      } else if (periodeFiltrage == 'Cette semaine') {
        final debut = maintenant.subtract(
          Duration(days: maintenant.weekday - 1),
        );
        final fin = debut.add(const Duration(days: 6));
        inclure =
            date.isAfter(debut) && date.isBefore(fin.add(Duration(days: 1)));
      } else if (periodeFiltrage == 'Ce mois') {
        inclure =
            date.year == maintenant.year && date.month == maintenant.month;
      }

      if (inclure) mouvementsFiltres.add(mv);
    }

    return mouvementsFiltres;
  }

  int _total(
    List<Map<String, dynamic>> mouvements,
    bool Function(Map<String, dynamic>) filtre,
  ) => mouvements
      .where(filtre)
      .fold<int>(
        0,
        (somme, mv) => somme + ((mv['montant'] as num?)?.toInt() ?? 0),
      );

  List<Map<String, dynamic>> _optionsImmobilier(
    String idField,
    String labelField,
  ) {
    final uniques = <String, Map<String, dynamic>>{};
    for (final mv in widget.mouvements.where(_estImmobilier)) {
      final id = mv[idField]?.toString();
      if (id != null && id.isNotEmpty) uniques[id] = mv;
    }
    return uniques.values.toList();
  }

  bool _estImmobilier(Map<String, dynamic> mv) {
    final source = mv['source_transaction']?.toString();
    if (source != null && source.isNotEmpty) return source == 'IMMOBILIER';
    return mv['immobilier_paiement_id'] != null ||
        mv['immobilier_depense_id'] != null ||
        (mv['description']?.toString() ?? '').startsWith('Immobilier · ');
  }

  String _nomSource(Map<String, dynamic> mv) =>
      _estImmobilier(mv) ? 'Immobilier' : 'Commerce';

  String _descriptionMouvement(Map<String, dynamic> mv) {
    final description = mv['description']?.toString() ?? '';
    if (!_estImmobilier(mv)) return description;
    return description.replaceAllMapped(
      RegExp(
        r'(?<=· )[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}\b',
      ),
      (match) => match.group(0)!.substring(0, 6).toUpperCase(),
    );
  }

  bool _estRemboursement(Map<String, dynamic> mv) {
    if (mv['nature_versement'] == 'REMBOURSEMENT') return true;
    final description = mv['description']?.toString().toLowerCase() ?? '';
    return mv['type'] == 'RETRAIT' &&
        (description.startsWith('retour commande ') ||
            description.startsWith('remboursement ') ||
            description.startsWith('retour de commande '));
  }

  Future<void> _ouvrirDetailMouvement(Map<String, dynamic> mv) async {
    final reference = mv['numero_commande']?.toString().trim();
    if (_nomSource(mv) == 'Commerce' &&
        reference != null &&
        reference.isNotEmpty) {
      await _ouvrirCommande(reference);
      return;
    }
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Détail du mouvement'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                _ligneDetail('Source', _nomSource(mv)),
                _ligneDetail('Type', mv['type']?.toString() ?? '—'),
                _ligneDetail('Montant', '${mv['montant'] ?? 0} FCFA'),
                _ligneDetail(
                  'Date',
                  (mv['date_comptable'] ?? mv['created_at'])?.toString() ?? '—',
                ),
                _ligneDetail(
                  'Référence',
                  (mv['reference_transaction'] ??
                              mv['numero_commande'] ??
                              mv['numero_depense'])
                          ?.toString() ??
                      '—',
                ),
                _ligneDetail('Locataire', mv['locataire']?.toString() ?? '—'),
                _ligneDetail('Immeuble', mv['immeuble']?.toString() ?? '—'),
                _ligneDetail('Logement', mv['logement']?.toString() ?? '—'),
                _ligneDetail(
                  'Nature',
                  mv['nature_versement']?.toString() ?? '—',
                ),
                const SizedBox(height: 8),
                Text(
                  _descriptionMouvement(mv),
                  style: const TextStyle(color: Colors.black54),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('FERMER'),
          ),
        ],
      ),
    );
  }

  Widget _ligneDetail(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(
      children: [
        SizedBox(
          width: 100,
          child: Text(
            label,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );

  Widget _filtreSelect({
    required String label,
    required String? value,
    required List<(String, String)> options,
    required ValueChanged<String?> onChanged,
  }) => SizedBox(
    width: 190,
    child: DropdownButtonFormField<String>(
      initialValue: value ?? '',
      isExpanded: true,
      isDense: label != 'Locataire',
      itemHeight: label == 'Locataire' ? null : kMinInteractiveDimension,
      decoration: InputDecoration(labelText: label, isDense: true),
      items: [
        const DropdownMenuItem(value: '', child: Text('Tous')),
        for (final (id, text) in options)
          DropdownMenuItem(
            value: id,
            child: Text(
              text,
              softWrap: label == 'Locataire',
              overflow: label == 'Locataire'
                  ? TextOverflow.visible
                  : TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: (v) => onChanged(v == null || v.isEmpty ? null : v),
    ),
  );

  Widget _resumeMouvements(List<Map<String, dynamic>> mouvements) {
    final entrees = _total(mouvements, (m) => m['type'] == 'VERSEMENT');
    final sorties = _total(mouvements, (m) => m['type'] == 'RETRAIT');
    final indicateurs = <(String, String, IconData, Color)>[
      ('Total des entrées', '$entrees FCFA', Icons.south_west, vertC),
      ('Total des sorties', '$sorties FCFA', Icons.north_east, rougeC),
      (
        'Solde net',
        '${entrees - sorties} FCFA',
        Icons.account_balance,
        bleuNuit,
      ),
      (
        'Transactions',
        '${mouvements.length}',
        Icons.receipt_long,
        Colors.blueGrey,
      ),
      (
        'Encaissements commerciaux',
        '${_total(mouvements, (m) => _nomSource(m) == 'Commerce' && m['type'] == 'VERSEMENT')} FCFA',
        Icons.storefront,
        Colors.blue,
      ),
      (
        'Encaissements immobiliers',
        '${_total(mouvements, (m) => _nomSource(m) == 'Immobilier' && m['type'] == 'VERSEMENT')} FCFA',
        Icons.apartment,
        Colors.deepPurple,
      ),
      (
        'Remboursements',
        '${_total(mouvements, _estRemboursement)} FCFA',
        Icons.keyboard_return,
        Colors.orange,
      ),
      (
        'Dépenses',
        '${_total(mouvements, (m) => m['type'] == 'RETRAIT' && (m['numero_depense'] != null || m['immobilier_depense_id'] != null))} FCFA',
        Icons.money_off,
        Colors.redAccent,
      ),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 1000
            ? 4
            : constraints.maxWidth >= 560
            ? 2
            : 1;
        return GridView.count(
          crossAxisCount: columns,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          childAspectRatio: columns == 1 ? 3.4 : 2.15,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          children: [
            for (final (label, value, icon, color) in indicateurs)
              Card(
                margin: EdgeInsets.zero,
                elevation: 0,
                color: color.withValues(alpha: .06),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                  side: BorderSide(color: color.withValues(alpha: .2)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Row(
                    children: [
                      Icon(icon, color: color),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(label, style: const TextStyle(fontSize: 12)),
                            Text(
                              value,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _exporterExcelMouvements() async {
    try {
      final mouvements = _filtrerParPeriode();
      final entrees = _total(mouvements, (m) => m['type'] == 'VERSEMENT');
      final sorties = _total(mouvements, (m) => m['type'] == 'RETRAIT');
      final rows = <List<Object?>>[
        for (final mv in mouvements)
          [
            mv['date_comptable'] ?? mv['created_at'],
            _nomSource(mv),
            mv['type'],
            mv['montant'],
            _descriptionMouvement(mv),
            mv['reference_transaction'] ??
                mv['numero_commande'] ??
                mv['numero_depense'],
            mv['locataire'],
            mv['immeuble'],
            mv['logement'],
            mv['nature_versement'],
          ],
        for (final (label, total) in <(String, int)>[
          ('TOTAL ENTRÉES', entrees),
          ('TOTAL SORTIES', sorties),
          ('SOLDE NET', entrees - sorties),
          ('NOMBRE DE TRANSACTIONS', mouvements.length),
          (
            'ENCAISSEMENTS COMMERCIAUX',
            _total(
              mouvements,
              (m) => _nomSource(m) == 'Commerce' && m['type'] == 'VERSEMENT',
            ),
          ),
          (
            'ENCAISSEMENTS IMMOBILIERS',
            _total(
              mouvements,
              (m) => _nomSource(m) == 'Immobilier' && m['type'] == 'VERSEMENT',
            ),
          ),
          ('REMBOURSEMENTS', _total(mouvements, _estRemboursement)),
          (
            'DÉPENSES',
            _total(
              mouvements,
              (m) =>
                  m['type'] == 'RETRAIT' &&
                  (m['numero_depense'] != null ||
                      m['immobilier_depense_id'] != null),
            ),
          ),
        ])
          [label, '', '', total, '', '', '', '', '', ''],
      ];
      final bytes = creerClasseurExcel(
        headers: const [
          'Date',
          'Source',
          'Type',
          'Montant FCFA',
          'Description',
          'Référence',
          'Locataire',
          'Immeuble',
          'Logement',
          'Nature',
        ],
        rows: rows,
        nomFeuille: 'Mouvements trésorerie',
      );
      const nom = 'historique-tresorerie.xlsx';
      await SharePlus.instance.share(
        ShareParams(
          title: 'Historique des mouvements',
          files: [
            XFile.fromData(
              bytes,
              name: nom,
              mimeType:
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            ),
          ],
          fileNameOverrides: const [nom],
        ),
      );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export Excel impossible : ${texteErreur(error)}'),
          ),
        );
    }
  }

  Future<void> _exporterPDF() async {
    if (_rapportRetraits || _rapportDepenses || _rapportRecompenses) {
      await _imprimerRapportSelection();
      return;
    }
    try {
      await _imprimerHistorique();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’imprimer : ${texteErreur(error)}'),
        ),
      );
    }
  }

  Future<void> _imprimerHistorique() async {
    final mouvementsFiltres = _filtrerParPeriode();

    // Calculer les totaux par type
    int totalVersements = 0;
    int totalRetraits = 0;
    for (final mv in mouvementsFiltres) {
      final montant = (mv['montant'] as num?)?.toInt() ?? 0;
      if (mv['type'] == 'VERSEMENT') {
        totalVersements += montant;
      } else if (mv['type'] == 'RETRAIT') {
        totalRetraits += montant;
      }
    }

    final police = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Roboto-Regular.ttf'),
    );
    final pdf = pw.Document(
      theme: pw.ThemeData.withFont(base: police, bold: police),
    );
    final formatter = DateFormat('dd/MM/yyyy');
    final now = heureCameroun(DateTime.now());

    // Déterminer la période affichée
    String periodeTexte = 'Toute période';
    if (periodeFiltrage == 'Aujourd\'hui') {
      periodeTexte = 'Aujourd\'hui (${formatter.format(now)})';
    } else if (periodeFiltrage == 'Cette semaine') {
      final debut = now.subtract(Duration(days: now.weekday - 1));
      final fin = debut.add(const Duration(days: 6));
      periodeTexte =
          'Semaine du ${formatter.format(debut)} au ${formatter.format(fin)}';
    } else if (periodeFiltrage == 'Ce mois') {
      periodeTexte = 'Mois de ${DateFormat('MMMM yyyy', 'fr_FR').format(now)}';
    }

    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(20),
        maxPages: mouvementsFiltres.length + 20,
        build: (pw.Context context) => [
          pw.Text(
            'Historique des mouvements de trésorerie',
            style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Période: $periodeTexte',
            style: const pw.TextStyle(fontSize: 12),
          ),
          pw.Text(
            'Source: ${switch (_sourceFiltrage) {
              'COMMERCE' => 'Commerce / Ventes',
              'IMMOBILIER' => 'Immobilier',
              _ => 'Toutes les transactions',
            }}',
          ),
          pw.Text(
            'Généré le ${formatter.format(now)} à ${DateFormat('HH:mm:ss').format(now)}',
            style: const pw.TextStyle(fontSize: 10),
          ),
          pw.SizedBox(height: 16),
          pw.Table(
            border: pw.TableBorder.all(),
            columnWidths: {
              0: const pw.FlexColumnWidth(1.6),
              1: const pw.FlexColumnWidth(1.5),
              2: const pw.FlexColumnWidth(3.2),
              3: const pw.FlexColumnWidth(1.5),
              4: const pw.FlexColumnWidth(1.5),
              5: const pw.FlexColumnWidth(1.8),
            },
            children: [
              pw.TableRow(
                decoration: pw.BoxDecoration(color: PdfColor(0.2, 0.2, 0.2)),
                children: [
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(8),
                    child: pw.Text(
                      'Date',
                      style: pw.TextStyle(
                        color: PdfColor(1, 1, 1),
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(8),
                    child: pw.Text(
                      'Source',
                      style: pw.TextStyle(
                        color: PdfColor(1, 1, 1),
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(8),
                    child: pw.Text(
                      'Description',
                      style: pw.TextStyle(
                        color: PdfColor(1, 1, 1),
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(8),
                    child: pw.Text(
                      'Type',
                      style: pw.TextStyle(
                        color: PdfColor(1, 1, 1),
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(8),
                    child: pw.Text(
                      'Montant (FCFA)',
                      style: pw.TextStyle(
                        color: PdfColor(1, 1, 1),
                        fontWeight: pw.FontWeight.bold,
                      ),
                      textAlign: pw.TextAlign.right,
                    ),
                  ),
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(8),
                    child: pw.Text(
                      'Ref Transaction',
                      style: pw.TextStyle(
                        color: PdfColor(1, 1, 1),
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
              ...mouvementsFiltres.map((mv) {
                final dateStr =
                    (mv['date_comptable'] ?? mv['created_at']) as String;
                final date = lireHeureCameroun(dateStr);
                final dateFormatted = date != null
                    ? formatter.format(date)
                    : '';
                final montant = (mv['montant'] as num?)?.toInt() ?? 0;
                final numeroCommande =
                    mv['numero_commande'] as String? ??
                    mv['numero_depense'] as String? ??
                    '-';

                return pw.TableRow(
                  children: [
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        dateFormatted,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        _nomSource(mv),
                        style: const pw.TextStyle(fontSize: 9),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        [
                              _descriptionMouvement(mv),
                              mv['locataire'],
                              mv['immeuble'],
                              mv['logement'],
                              mv['nature_versement'],
                            ]
                            .where(
                              (v) =>
                                  v != null && v.toString().trim().isNotEmpty,
                            )
                            .join(' · '),
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        mv['type'] as String,
                        style: const pw.TextStyle(fontSize: 10),
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        '$montant',
                        style: const pw.TextStyle(fontSize: 10),
                        textAlign: pw.TextAlign.right,
                      ),
                    ),
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(8),
                      child: pw.Text(
                        numeroCommande,
                        style: const pw.TextStyle(fontSize: 9),
                      ),
                    ),
                  ],
                );
              }),
            ],
          ),
          pw.SizedBox(height: 16),
          pw.Text(
            'RÉSUMÉ',
            style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Text('Nombre de transactions : ${mouvementsFiltres.length}'),
          pw.Text(
            'Encaissements commerciaux : ${_total(mouvementsFiltres, (m) => _nomSource(m) == 'Commerce' && m['type'] == 'VERSEMENT')} FCFA',
          ),
          pw.Text(
            'Encaissements immobiliers : ${_total(mouvementsFiltres, (m) => _nomSource(m) == 'Immobilier' && m['type'] == 'VERSEMENT')} FCFA',
          ),
          pw.Text(
            'Remboursements : ${_total(mouvementsFiltres, _estRemboursement)} FCFA',
          ),
          pw.Text(
            'Dépenses : ${_total(mouvementsFiltres, (m) => m['type'] == 'RETRAIT' && (m['numero_depense'] != null || m['immobilier_depense_id'] != null))} FCFA',
          ),
          pw.Row(
            children: [
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'Total VERSEMENTS: $totalVersements FCFA',
                      style: const pw.TextStyle(fontSize: 11),
                    ),
                    pw.Text(
                      'Total RETRAITS: $totalRetraits FCFA',
                      style: const pw.TextStyle(fontSize: 11),
                    ),
                    pw.Text(
                      'SOLDE NET: ${totalVersements - totalRetraits} FCFA',
                      style: pw.TextStyle(
                        fontSize: 11,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );

    await Printing.layoutPdf(onLayout: (_) => pdf.save());
  }

  @override
  Widget build(BuildContext context) {
    final mouvementsFiltres = _filtrerParPeriode();
    final trop = mouvementsFiltres.length > 10;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const Text(
                'Historique des mouvements',
                style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
              ),
              FilledButton.icon(
                onPressed:
                    (_rapportRetraits &&
                            (_chargementRetraits || _erreurRetraits != null)) ||
                        (_rapportDepenses &&
                            (_chargementDepenses || _erreurDepenses != null)) ||
                        (_rapportRecompenses &&
                            (_chargementRecompenses ||
                                _erreurRecompenses != null))
                    ? null
                    : _exporterPDF,
                icon: const Icon(Icons.picture_as_pdf, size: 18),
                label: const Text('EXPORTER PDF'),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.deepOrange,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed:
                    _rapportRetraits || _rapportDepenses || _rapportRecompenses
                    ? null
                    : _exporterExcelMouvements,
                icon: const Icon(Icons.table_view, size: 18),
                label: const Text('EXPORTER EXCEL'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Material(
            color: Colors.transparent,
            child: ExpansionTile(
              key: const ValueKey('filtres-mouvements'),
              leading: const Icon(Icons.tune),
              title: const Text('Filtres'),
              childrenPadding: const EdgeInsets.only(bottom: 8),
              children: [
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children:
                        ['Tout', 'Aujourd\'hui', 'Cette semaine', 'Ce mois']
                            .map(
                              (p) => Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: FilterChip(
                                  label: Text(p),
                                  selected: p == periodeFiltrage,
                                  onSelected: (_) =>
                                      setState(() => periodeFiltrage = p),
                                ),
                              ),
                            )
                            .toList(),
                  ),
                ),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    _filtreSelect(
                      label: 'Source de transaction',
                      value: _sourceFiltrage,
                      options: const [
                        ('TOUTES', 'Toutes les transactions'),
                        ('COMMERCE', 'Commerce / Ventes'),
                        ('IMMOBILIER', 'Immobilier'),
                      ],
                      onChanged: (v) => setState(() {
                        _sourceFiltrage = v ?? 'TOUTES';
                        if (_sourceFiltrage != 'IMMOBILIER') {
                          _immeubleFiltrage = null;
                          _logementFiltrage = null;
                          _locataireFiltrage = null;
                          _natureFiltrage = null;
                        }
                      }),
                    ),
                    _filtreSelect(
                      label: 'Type de mouvement',
                      value: _typeFiltrage,
                      options: const [
                        ('VERSEMENT', 'Encaissement'),
                        ('RETRAIT', 'Sortie / remboursement'),
                        ('TRANSFERT', 'Transfert'),
                      ],
                      onChanged: (v) => setState(() => _typeFiltrage = v),
                    ),
                    _filtreSelect(
                      label: 'Compte de trésorerie',
                      value: _compteFiltrage,
                      options: [
                        for (final value
                            in widget.mouvements
                                .expand(
                                  (m) => [
                                    m['compte_source_type'],
                                    m['compte_dest_type'],
                                  ],
                                )
                                .whereType<String>()
                                .where((v) => v.isNotEmpty)
                                .toSet()
                                .toList()
                              ..sort())
                          (value, value),
                      ],
                      onChanged: (v) => setState(() => _compteFiltrage = v),
                    ),
                    _filtreSelect(
                      label: 'Mode de paiement',
                      value: _modePaiementFiltrage,
                      options: [
                        for (final value
                            in widget.mouvements
                                .map((m) => m['mode_paiement']?.toString())
                                .whereType<String>()
                                .where((v) => v.isNotEmpty)
                                .toSet()
                                .toList()
                              ..sort())
                          (value, value.replaceAll('_', ' ')),
                      ],
                      onChanged: (v) =>
                          setState(() => _modePaiementFiltrage = v),
                    ),
                    if (_sourceFiltrage == 'IMMOBILIER') ...[
                      _filtreSelect(
                        label: 'Immeuble',
                        value: _immeubleFiltrage,
                        options: [
                          for (final row in _optionsImmobilier(
                            'immeuble_id',
                            'immeuble',
                          ))
                            (
                              row['immeuble_id'].toString(),
                              row['immeuble']?.toString() ?? 'Immeuble',
                            ),
                        ],
                        onChanged: (v) => setState(() => _immeubleFiltrage = v),
                      ),
                      _filtreSelect(
                        label: 'Logement',
                        value: _logementFiltrage,
                        options: [
                          for (final row in _optionsImmobilier(
                            'logement_id',
                            'logement',
                          ))
                            (
                              row['logement_id'].toString(),
                              row['logement']?.toString() ?? 'Logement',
                            ),
                        ],
                        onChanged: (v) => setState(() => _logementFiltrage = v),
                      ),
                      _filtreSelect(
                        label: 'Locataire',
                        value: _locataireFiltrage,
                        options: [
                          for (final row in _optionsImmobilier(
                            'locataire_id',
                            'locataire',
                          ))
                            (
                              row['locataire_id'].toString(),
                              row['locataire']?.toString() ?? 'Locataire',
                            ),
                        ],
                        onChanged: (v) =>
                            setState(() => _locataireFiltrage = v),
                      ),
                      _filtreSelect(
                        label: 'Nature du versement',
                        value: _natureFiltrage,
                        options: const [
                          ('LOYER', 'Loyer'),
                          ('CAUTION', 'Caution'),
                          ('EAU', 'Eau'),
                          ('ELECTRICITE', 'Électricité'),
                          ('AUTRE_CHARGE', 'Autres charges'),
                          ('REMBOURSEMENT', 'Remboursement'),
                        ],
                        onChanged: (v) => setState(() => _natureFiltrage = v),
                      ),
                    ],
                  ],
                ),
                if (widget.filtreGroupe &&
                    !_rapportRetraits &&
                    !_rapportDepenses &&
                    !_rapportRecompenses)
                  FiltreGroupe(
                    valeur: _groupeMouvements,
                    onChanged: (v) => setState(() => _groupeMouvements = v),
                  ),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilterChip(
                      label: const Text('Retraits liés aux commandes de vente'),
                      selected: _rapportRetraits,
                      onSelected: (value) {
                        setState(() {
                          _rapportRetraits = value;
                          _employesSelectionnes.clear();
                          _groupesSelectionnes.clear();
                        });
                        if (value) _chargerRetraits();
                      },
                    ),
                    FilterChip(
                      label: const Text('Les dépenses'),
                      selected: _rapportDepenses,
                      onSelected: (value) {
                        setState(() {
                          _rapportDepenses = value;
                          _employesSelectionnes.clear();
                          _groupesSelectionnes.clear();
                        });
                        if (value) _chargerDepenses();
                      },
                    ),
                    FilterChip(
                      label: const Text('Dépenses avec Récompense'),
                      selected: _rapportRecompenses,
                      onSelected: (value) {
                        setState(() {
                          _rapportRecompenses = value;
                          _employesSelectionnes.clear();
                          _groupesSelectionnes.clear();
                        });
                        if (value) _chargerRecompenses();
                      },
                    ),
                  ],
                ),
                if (_rapportRetraits || _rapportDepenses || _rapportRecompenses)
                  ..._filtresRapport(),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (widget.afficherResume &&
              !widget.enChargement &&
              !_rapportRetraits &&
              !_rapportDepenses &&
              !_rapportRecompenses) ...[
            _resumeMouvements(mouvementsFiltres),
            const SizedBox(height: 12),
          ],
          if (widget.enChargement)
            const Center(child: CircularProgressIndicator())
          else if (_rapportRetraits || _rapportDepenses || _rapportRecompenses)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_rapportRecompenses ||
                    (_rapportRetraits && _rapportDepenses))
                  _construireRapportCombine()
                else if (_rapportRetraits)
                  _construireRapportRetraits(),
                if (_rapportDepenses &&
                    !_rapportRetraits &&
                    !_rapportRecompenses)
                  _construireRapportDepenses(),
              ],
            )
          else if (mouvementsFiltres.isEmpty)
            const CadreListeVide('Aucun mouvement pour cette période.')
          else
            SizedBox(
              height: trop ? 400 : null,
              child: Scrollbar(
                child: ListView.separated(
                  shrinkWrap: true,
                  physics: trop
                      ? const AlwaysScrollableScrollPhysics()
                      : const NeverScrollableScrollPhysics(),
                  itemCount: mouvementsFiltres.length,
                  separatorBuilder: (_, __) => const Divider(),
                  itemBuilder: (_, idx) {
                    final mv = mouvementsFiltres[idx];
                    final type = mv['type'] as String;
                    final icone = type == 'VERSEMENT'
                        ? Icons.arrow_downward
                        : type == 'RETRAIT'
                        ? Icons.arrow_upward
                        : Icons.swap_horiz;
                    final couleur = type == 'VERSEMENT'
                        ? vertC
                        : type == 'RETRAIT'
                        ? rougeC
                        : Colors.orange;
                    final reference = mv['numero_commande']?.toString().trim();
                    final referenceDepense = mv['numero_depense']
                        ?.toString()
                        .trim();
                    return Material(
                      color: Colors.transparent,
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        onTap: () => _ouvrirDetailMouvement(mv),
                        leading: CircleAvatar(
                          backgroundColor: couleur.withOpacity(0.2),
                          child: Icon(icone, color: couleur),
                        ),
                        title: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: () {
                            final fullDesc = mv['description'] == null
                                ? type
                                : _descriptionMouvement(mv);
                            final lines = fullDesc.split('\n');
                            final suffixeReference = reference == null
                                ? ''
                                : ' $reference';
                            var titre = lines[0];
                            if (reference != null && reference.isNotEmpty) {
                              if (titre.trim() == reference) {
                                titre = '';
                              } else if (titre.endsWith(suffixeReference)) {
                                titre = titre
                                    .substring(
                                      0,
                                      titre.length - suffixeReference.length,
                                    )
                                    .trimRight();
                              }
                            }
                            return [
                              Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _nomSource(mv) == 'Immobilier'
                                        ? Colors.deepPurple.withValues(
                                            alpha: .10,
                                          )
                                        : Colors.blue.withValues(alpha: .10),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                    _nomSource(mv),
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: _nomSource(mv) == 'Immobilier'
                                          ? Colors.deepPurple
                                          : Colors.blue.shade800,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              if (titre.isNotEmpty)
                                Text(
                                  titre,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              if (reference != null && reference.isNotEmpty)
                                TextButton(
                                  onPressed: _ouvertureCommande
                                      ? null
                                      : () => _ouvrirCommande(reference),
                                  child: Text(reference),
                                ),
                              if (referenceDepense != null &&
                                  referenceDepense.isNotEmpty)
                                Text('Ref Transaction : $referenceDepense'),
                              if (lines.length > 1) ...[
                                const SizedBox(height: 4),
                                Text(
                                  lines.sublist(1).join('\n'),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ],
                              if (_nomSource(mv) == 'Immobilier') ...[
                                const SizedBox(height: 3),
                                Text(
                                  [
                                        mv['locataire'],
                                        mv['immeuble'],
                                        mv['logement'],
                                        mv['nature_versement'],
                                      ]
                                      .where(
                                        (value) =>
                                            value != null &&
                                            value.toString().trim().isNotEmpty,
                                      )
                                      .join(' · '),
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.deepPurple,
                                  ),
                                ),
                              ],
                            ];
                          }(),
                        ),
                        subtitle: Text(() {
                          final dateTimeStr =
                              (mv['date_comptable'] ?? mv['created_at'])
                                  as String;
                          final parts = dateTimeStr.split('T');
                          final date = parts[0];
                          final time = parts.length > 1
                              ? parts[1].split('.')[0]
                              : '00:00:00';
                          final timeFormatted = time.substring(0, 5);
                          return '$date $timeFormatted';
                        }(), style: const TextStyle(fontSize: 11)),
                        trailing: Text(
                          '${type == 'RETRAIT'
                              ? '-'
                              : type == 'VERSEMENT'
                              ? '+'
                              : ''}${mv['montant']} FCFA',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            color: couleur,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
        ],
      ),
    );
  }
}
