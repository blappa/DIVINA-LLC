import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'messages_erreur.dart';

import 'package:flutter/material.dart';
import 'cadre_liste_vide.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';

import 'app.dart';
import 'groupes.dart';
import 'heure_cameroun.dart';
import 'liens_partage.dart';
import 'article_image.dart';
import 'galerie_articles.dart';
import 'details_article.dart';
import 'commandes_fournisseur.dart';
import 'montants.dart';
import 'notification_service.dart';
import 'recherche_article.dart';
import 'rapport_simulation_export.dart';
import 'supabase_service.dart';

Future<void> synchroniserObjectifEtNotifier() async {
  final objectifs = await Supa.getObjectifsActifs();
  if (objectifs.isEmpty) return;
  final simulations = await Supa.getSimulationsObjectif();
  final simulationsParObjectif = {
    for (final simulation in simulations)
      if (simulation['objectif_id'] != null)
        simulation['objectif_id'].toString(): simulation,
  };
  final ventes = await Supa.getVentes();
  Donnees.ventesJour = ventes;
  await actualiserCaNet();
  for (final objectif in objectifs) {
    final simulation = simulationsParObjectif[objectif['id'].toString()];
    if (simulation != null &&
        !{
          'EN_COURS',
          'REUSSIE',
          'REUSSIE_EN_RETARD',
          'ECHOUEE',
        }.contains(simulation['statut_calcul'])) {
      continue;
    }
    await _evaluerNotificationsObjectif(
      objectif,
      ventes,
      Donnees.mouvementsCa,
      realiseSimulation: simulation?['ca_realise'] as num?,
    );
  }
}

Future<void> _evaluerNotificationsObjectif(
  Map<String, dynamic> objectif,
  List<Map<String, dynamic>> ventes,
  List<Map<String, dynamic>> mouvementsCa, {
  num? realiseSimulation,
}) async {
  final debut = _dateLocale(objectif['debut']);
  final fin = _dateLocale(objectif['fin']);
  final aujourdhui = _dateLocale(heureCameroun(DateTime.now()));
  final cible = (objectif['montant_cible'] as num).toInt();
  final actuel =
      realiseSimulation?.toInt() ?? _chiffreAffaires(mouvementsCa, debut, fin);
  final id = objectif['id'].toString();
  final finIncluse = fin.add(const Duration(days: 1));
  final nombreJours = finIncluse.difference(debut).inDays;
  final joursEcoules = aujourdhui.isBefore(debut)
      ? 0
      : math.min(nombreJours, aujourdhui.difference(debut).inDays + 1);
  final attendu = nombreJours <= 0
      ? cible
      : cible * joursEcoules ~/ nombreJours;
  final suivre = objectif['suivre'] == true;
  final frequence = objectif['frequence_notification'];
  final jourDeSuivi =
      frequence == 'QUOTIDIENNE' ||
      aujourdhui.weekday == DateTime.monday ||
      !aujourdhui.isBefore(fin);

  Future<void> notifier(String type, String message, DateTime periode) async {
    final nouvelle = await Supa.enregistrerNotificationObjectif(
      objectifId: id,
      type: type,
      message: message,
      periode: periode,
    );
    if (nouvelle) {
      await NotificationService.afficher(
        id: '$id-$type-${_dateTexte(periode)}'.hashCode,
        tag: 'objectif-$id-$type-${_dateTexte(periode)}',
        titre: 'Suivi de l’objectif',
        message: message,
        payload: jsonEncode({'type': 'objectif', 'id': id}),
      );
    }
  }

  if (suivre && !aujourdhui.isBefore(debut) && jourDeSuivi) {
    final enRetard = actuel < attendu;
    await notifier(
      enRetard ? 'RETARD' : 'BON_RYTHME',
      enRetard
          ? 'Objectif en retard : $actuel FCFA réalisés sur $attendu FCFA prévus à cette date.'
          : 'Objectif en bonne voie : $actuel FCFA réalisés sur $attendu FCFA prévus à cette date.',
      aujourdhui,
    );
  }
  if (suivre && actuel >= (cible * 0.9).ceil()) {
    await notifier(
      '90_POURCENT',
      '90 % de l’objectif atteints : $actuel FCFA sur $cible FCFA.',
      fin,
    );
  }
  if (suivre && actuel >= cible) {
    await notifier(
      'ATTEINT',
      'Objectif atteint : $actuel FCFA sur $cible FCFA.',
      fin,
    );
  }
  if (aujourdhui.isAfter(fin)) {
    final ecart = actuel - cible;
    final produits = _topProduits(ventes, debut, fin);
    final detailProduits = produits.isEmpty
        ? 'Aucune vente de produit enregistrée.'
        : 'Produits principaux : ${produits.join(', ')}.';
    final bilan = ecart >= 0
        ? 'Objectif atteint : $actuel FCFA, soit +$ecart FCFA. $detailProduits'
        : 'Objectif non atteint : $actuel FCFA, soit ${ecart.abs()} FCFA de moins. $detailProduits';
    await notifier('BILAN', bilan, fin);
  }
}

DateTime _dateLocale(Object? valeur) {
  final date = valeur is DateTime ? valeur : DateTime.parse(valeur.toString());
  return DateTime(date.year, date.month, date.day);
}

String _dateTexte(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _montantFcfa(Object? valeur) {
  if (valeur is! num) return '—';
  return '${valeur.round().toString().replaceAllMapped(RegExp(r'(\d)(?=(\d{3})+(?!\d))'), (m) => '${m[1]} ')} FCFA';
}

Color _couleurProgressionSimulation(
  Map<String, dynamic> simulation,
  DateTime aujourdhui,
) {
  final statut = simulation['statut_calcul'];
  if (statut == 'ECHOUEE') return Colors.red.shade700;
  if (statut == 'REUSSIE' || statut == 'REUSSIE_EN_RETARD') {
    return const Color(0xFF10B981);
  }
  if (statut != 'EN_COURS' && statut != 'A_VENIR') {
    return Colors.grey.shade600;
  }
  final cible = simulation['montant_cible'];
  final realise = simulation['ca_realise'];
  final debut = DateTime.tryParse('${simulation['debut']}');
  final fin = DateTime.tryParse('${simulation['fin']}');
  if (cible is! num ||
      cible <= 0 ||
      realise is! num ||
      debut == null ||
      fin == null ||
      fin.isBefore(debut)) {
    return Colors.grey.shade600;
  }
  final jour = DateTime.utc(aujourdhui.year, aujourdhui.month, aujourdhui.day);
  final debutCivil = DateTime.utc(debut.year, debut.month, debut.day);
  final finCivil = DateTime.utc(fin.year, fin.month, fin.day);
  final nombreJours = finCivil.difference(debutCivil).inDays + 1;
  final joursEcoules = jour.isBefore(debutCivil)
      ? 0
      : math.min(nombreJours, jour.difference(debutCivil).inDays + 1);
  return realise < cible * joursEcoules / nombreJours
      ? Colors.amber.shade800
      : const Color(0xFF10B981);
}

int _chiffreAffaires(
  List<Map<String, dynamic>> ventes,
  DateTime debut,
  DateTime fin,
) {
  return ventes
      .where((vente) {
        final date = DateTime.tryParse(
          (vente['date_comptable'] ?? vente['created_at'])?.toString() ?? '',
        );
        return date != null &&
            !date.isBefore(debutDateCameroun(debut)) &&
            date.isBefore(
              debutDateCameroun(fin).add(const Duration(days: 1)),
            ) &&
            vente['is_delivery_fee'] != true;
      })
      .fold<int>(
        0,
        (total, vente) => total + ((vente['total'] as num?)?.toInt() ?? 0),
      );
}

List<String> _topProduits(
  List<Map<String, dynamic>> ventes,
  DateTime debut,
  DateTime fin,
) {
  final parProduit = <String, int>{};
  for (final vente in ventes) {
    if (vente['is_delivery_fee'] == true) continue;
    final date = DateTime.tryParse(
      (vente['date_comptable'] ?? vente['created_at'])?.toString() ?? '',
    );
    if (date == null ||
        date.isBefore(debutDateCameroun(debut)) ||
        !date.isBefore(debutDateCameroun(fin).add(const Duration(days: 1)))) {
      continue;
    }
    final produit = vente['produit']?.toString() ?? 'Article';
    parProduit[produit] =
        (parProduit[produit] ?? 0) + ((vente['total'] as num?)?.toInt() ?? 0);
  }
  final produits = parProduit.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  return produits.take(3).map((entry) => entry.key).toList();
}

class SimulationObjectifPage extends StatefulWidget {
  const SimulationObjectifPage({
    super.key,
    this.simulationInitialeId,
    this.administrateur = false,
    this.groupeProprietaireInitialId,
  });

  final String? simulationInitialeId;
  final bool administrateur;
  final String? groupeProprietaireInitialId;

  @override
  State<SimulationObjectifPage> createState() => _SimulationObjectifPageState();
}

class _SimulationObjectifPageState extends State<SimulationObjectifPage> {
  String _rechercheRapport = '';
  final _rechercheRapportCtrl = TextEditingController();
  final _montantCtrl = TextEditingController();
  final _prixMinCtrl = TextEditingController();
  final _prixMaxCtrl = TextEditingController();
  final _nombreArticlesCtrl = TextEditingController();
  final _defilement = ScrollController();
  final _historiqueKey = GlobalKey();
  DateTime _debut = _dateLocale(heureCameroun(DateTime.now()));
  DateTime _fin = _dateLocale(
    heureCameroun(DateTime.now()).add(const Duration(days: 30)),
  );
  String _frequence = 'QUOTIDIENNE';
  bool _suivre = true;
  String? _fournisseurSimulationId;
  List<Map<String, dynamic>> _fournisseursSimulation = [];
  List<Map<String, dynamic>> _groupes = [];
  String? _groupeSimulationId;
  String? _groupeProprietaireId;
  bool _groupesCharges = false;
  bool _chargement = false;
  bool _afficherArchives = false;
  bool _calculEnCours = false;
  double? _progressionCalcul;
  bool _initialisation = true;
  List<LigneRapportSimulation> _lignes = [];
  List<Map<String, dynamic>> _simulations = [];
  String? _groupeFiltreListe;
  List<Map<String, dynamic>> get _simulationsAffichees => _simulations
      .where(
        (s) =>
            ((s['archive_le'] != null) == _afficherArchives) &&
            (!widget.administrateur ||
                correspondGroupe(_groupeFiltreListe, s['groupe_id'])),
      )
      .toList();
  String? _simulationSelectionneeId;
  bool _ouvertureSimulationEnCours = false;
  bool _ouverteDepuisListe = false;
  bool _rapportModifie = false;
  bool _structureModifiee = false;
  bool _lignesModifiees = false;
  final Map<String, String> _photosLignesModifiees = {};
  bool _formulaireModifie = false;
  bool _recalculFormulaire = false;
  bool _suiviInconnu = false;
  bool _frequenceInconnue = false;
  bool _criteresInconnus = false;
  Map<String, dynamic>? _criteresRapport;
  bool _filtresVisibles = false;
  String? _objectifSimulationId;
  bool _simulationVerrouillee = false;
  bool? _verrouillageEffectif;
  Timer? _actualisationDebut;
  String? _versionSimulation;
  String? _bonId;
  String? _versionBon;
  Map<String, dynamic>? _bonSimulation;
  List<Map<String, dynamic>> _sousBonsSimulation = [];
  List<Map<String, dynamic>> _lignesBonSimulation = [];
  Map<String, int> _stocksRecus = {};
  int _caMoisPrecedent = 0;
  String? _erreurHistorique;
  String? _erreur;

  int get _cible => int.tryParse(_montantCtrl.text.trim()) ?? 0;
  int get _quantiteTotale =>
      _lignes.fold(0, (total, ligne) => total + ligne.quantite);
  int get _aCommander =>
      _lignes.fold(0, (total, ligne) => total + ligne.aCommander);
  int get _coutAchatTotal =>
      _lignes.fold(0, (total, ligne) => total + ligne.coutAchat);
  int get _revenuPrevuTotal =>
      _lignes.fold(0, (total, ligne) => total + ligne.revenuPrevu);
  bool get _formulaireVerrouille =>
      _simulationSelectionneeId != null &&
      ((_verrouillageEffectif ?? _simulationVerrouillee) ||
          widget.administrateur);

  void _marquerFormulaireModifie() {
    if (_lignes.isEmpty) return;
    _formulaireModifie = true;
    _rapportModifie = true;
  }

  @override
  void initState() {
    super.initState();
    unawaited(_chargerObjectif());
    unawaited(_chargerFournisseursSimulation());
    unawaited(_chargerGroupes());
    _programmerActualisationDebut();
  }

  void _programmerActualisationDebut() {
    final maintenant = DateTime.now();
    final prochainJour = debutJourCameroun(
      maintenant,
    ).add(const Duration(days: 1));
    _actualisationDebut = Timer(
      prochainJour.difference(maintenant.toUtc()),
      () async {
        try {
          await _chargerHistorique();
          if (!mounted) return;
          final selection = _simulations
              .where((s) => s['id'].toString() == _simulationSelectionneeId)
              .firstOrNull;
          if (selection != null) {
            setState(() {
              _simulationVerrouillee = selection['bon_commande_cree'] == true;
              _verrouillageEffectif = selection['verrouillee'] == true;
            });
          }
        } catch (error) {
          if (mounted) {
            setState(() => _erreurHistorique = texteErreur(error));
          }
        } finally {
          if (mounted) _programmerActualisationDebut();
        }
      },
    );
  }

  Future<void> _chargerGroupes() async {
    try {
      final groupes = await Supa.getGroupes();
      var groupeProprietaire = widget.groupeProprietaireInitialId;
      if (!widget.administrateur && groupeProprietaire == null) {
        try {
          groupeProprietaire = (await Supa.getEmployeConnecte())?.groupeId;
        } catch (_) {}
      }
      if (mounted) {
        setState(() {
          _groupes = groupes;
          _groupeProprietaireId = groupeProprietaire;
          if (_simulationSelectionneeId == null && !widget.administrateur) {
            _groupeSimulationId = groupeProprietaire;
          }
          _groupesCharges = true;
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _groupesCharges = true;
          _erreur ??=
              'Impossible de charger les groupes : ${texteErreur(error)}';
        });
      }
    }
  }

  Future<void> _chargerFournisseursSimulation() async {
    try {
      final liste = await Supa.getFournisseursArticlesSimulation();
      final vus = <String>{};
      final distincts = [
        for (final f in liste)
          if (f['fournisseur_id'] != null &&
              vus.add(f['fournisseur_id'].toString()))
            f,
      ];
      if (mounted) {
        setState(() {
          final selection = _fournisseursSimulation
              .where(
                (f) =>
                    f['fournisseur_id']?.toString() == _fournisseurSimulationId,
              )
              .firstOrNull;
          _fournisseursSimulation = [
            ...distincts,
            if (selection != null &&
                !distincts.any(
                  (f) =>
                      f['fournisseur_id']?.toString() ==
                      _fournisseurSimulationId,
                ))
              selection,
          ];
        });
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _erreur =
              'Impossible de charger les fournisseurs : ${texteErreur(error)}',
        );
      }
    }
  }

  @override
  void dispose() {
    _actualisationDebut?.cancel();
    _rechercheRapportCtrl.dispose();
    _montantCtrl.dispose();
    _prixMinCtrl.dispose();
    _prixMaxCtrl.dispose();
    _nombreArticlesCtrl.dispose();
    _defilement.dispose();
    super.dispose();
  }

  Future<void> _chargerObjectif() async {
    try {
      final simulations = await Supa.getSimulationsObjectif();
      if (!mounted) return;
      setState(() {
        _simulations = simulations;
        _erreurHistorique = null;
        _initialisation = false;
      });
      if (widget.simulationInitialeId != null) {
        final correspondances = simulations.where(
          (simulation) =>
              simulation['id'].toString() == widget.simulationInitialeId,
        );
        if (correspondances.isEmpty) {
          throw StateError('Simulation associée introuvable.');
        }
        await _ouvrirSimulation(correspondances.first);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreurHistorique = texteErreur(error);
        _initialisation = false;
      });
    }
  }

  void _reinitialiserFormulaire() {
    _montantCtrl.clear();
    _prixMinCtrl.clear();
    _prixMaxCtrl.clear();
    _nombreArticlesCtrl.clear();
    _debut = _dateLocale(heureCameroun(DateTime.now()));
    _fin = _dateLocale(
      heureCameroun(DateTime.now()).add(const Duration(days: 30)),
    );
    _frequence = 'QUOTIDIENNE';
    _suivre = true;
    _fournisseurSimulationId = null;
    _groupeSimulationId = widget.administrateur ? null : _groupeProprietaireId;
    _lignes = [];
    _simulationSelectionneeId = null;
    _rapportModifie = false;
    _structureModifiee = false;
    _lignesModifiees = false;
    _photosLignesModifiees.clear();
    _formulaireModifie = false;
    _recalculFormulaire = false;
    _suiviInconnu = false;
    _frequenceInconnue = false;
    _criteresInconnus = false;
    _criteresRapport = null;
    _filtresVisibles = false;
    _objectifSimulationId = null;
    _simulationVerrouillee = false;
    _verrouillageEffectif = null;
    _versionSimulation = null;
    _bonId = null;
    _versionBon = null;
    _bonSimulation = null;
    _sousBonsSimulation = [];
    _ouverteDepuisListe = false;
    _lignesBonSimulation = [];
    _stocksRecus = {};
    _erreur = null;
  }

  Map<String, dynamic> _lireCriteres() {
    if (_frequenceInconnue || _suiviInconnu) {
      throw StateError('Choisissez la fréquence et le suivi non enregistrés.');
    }
    final minimum = _prixMinCtrl.text.trim();
    final maximum = _prixMaxCtrl.text.trim();
    final nombreTexte = _nombreArticlesCtrl.text.trim();
    final nombre = nombreTexte.isEmpty ? null : int.tryParse(nombreTexte);
    if (nombreTexte.isNotEmpty && (nombre == null || nombre <= 0)) {
      throw StateError('Le nombre de références doit être un entier positif.');
    }
    if ((minimum.isNotEmpty || maximum.isNotEmpty) &&
        _fournisseurSimulationId == null) {
      throw StateError('Choisissez un fournisseur pour filtrer les prix.');
    }
    final fournisseur = _fournisseursSimulation
        .where(
          (f) => f['fournisseur_id']?.toString() == _fournisseurSimulationId,
        )
        .firstOrNull;
    final devise = fournisseur?['localisation'] == 'ETRANGER'
        ? 'USD'
        : fournisseur?['localisation'] == 'CAMEROUN'
        ? 'FCFA'
        : null;
    if ((minimum.isNotEmpty || maximum.isNotEmpty) && devise == null) {
      throw StateError('La devise de ce fournisseur est inconnue.');
    }
    String? montant(String texte) {
      if (texte.isEmpty) return null;
      final valeur = normaliserDecimal(texte, positif: false);
      if (valeur == null || (devise == 'FCFA' && valeur.contains('.'))) {
        throw StateError('Saisissez un prix $devise valide et non négatif.');
      }
      return valeur;
    }

    final min = montant(minimum);
    final max = montant(maximum);
    if (min != null &&
        max != null &&
        decimalEnMicros(min) > decimalEnMicros(max)) {
      throw StateError('Le prix minimum dépasse le prix maximum.');
    }
    return {
      'fournisseur_id': _fournisseurSimulationId,
      'fournisseur_nom': fournisseur?['fournisseur_nom'],
      'devise': devise,
      'prix_min': min,
      'prix_max': max,
      'nombre': nombre,
      'frequence': _frequence,
      'suivre': _suivre,
    };
  }

  bool _articleEligible(
    Produit produit,
    Map<String, Map<String, dynamic>> fournisseurs,
    Map<String, dynamic> criteres,
  ) {
    final fournisseur = criteres['fournisseur_id'];
    if (fournisseur != null &&
        fournisseurs[produit.code]?['fournisseur_id']?.toString() !=
            fournisseur) {
      return false;
    }
    final min = criteres['prix_min'] as String?;
    final max = criteres['prix_max'] as String?;
    if (min == null && max == null) return true;
    final usd = criteres['devise'] == 'USD';
    if (usd && produit.prixAchatUsd == null) return false;
    final prix = decimalEnMicros(
      usd ? formaterUsd(produit.prixAchatUsd!) : '${produit.prixAchat}',
    );
    return (min == null || prix >= decimalEnMicros(min)) &&
        (max == null || prix <= decimalEnMicros(max));
  }

  Future<List<LigneRapportSimulation>> _calculerLignes(
    int cible,
    DateTime debut,
    DateTime fin,
    Map<String, Map<String, dynamic>> fournisseurs,
    String? tauxUsd,
    Map<String, dynamic> criteres,
    List<Produit> catalogue, {
    bool conserverSelection = false,
  }) async {
    final stocksRecus = Map<String, int>.of(_stocksRecus);
    final produitsActifs = <Produit>[];
    for (var index = 0; index < catalogue.length; index++) {
      final produit = catalogue[index];
      if (_articleEligible(produit, fournisseurs, criteres)) {
        produitsActifs.add(produit);
      }
      if ((index + 1) % 32 == 0 || index + 1 == catalogue.length) {
        if (mounted) {
          setState(
            () => _progressionCalcul = (index + 1) / catalogue.length * 0.5,
          );
        }
        await Future<void>.delayed(Duration.zero);
        if (!mounted) return [];
      }
    }
    if (produitsActifs.isEmpty) {
      throw StateError(
        criteres['fournisseur_id'] == null
            ? 'Aucun article actif à inclure dans la simulation.'
            : 'Aucun article admissible pour ce fournisseur et ces prix. Les articles sans prix USD sont exclus des filtres USD.',
      );
    }
    if (conserverSelection && produitsActifs.length != catalogue.length) {
      throw StateError(
        'Certains articles ne correspondent plus aux filtres. Modifiez les critères avant de relancer.',
      );
    }
    final nombre = criteres['nombre'] as int?;
    if (nombre != null) {
      if (nombre > produitsActifs.length) {
        throw StateError(
          'Seulement ${produitsActifs.length} références admissibles pour $nombre demandées. Les articles sans prix USD sont exclus des filtres USD.',
        );
      }
      if (!conserverSelection) {
        produitsActifs.shuffle();
        produitsActifs.removeRange(nombre, produitsActifs.length);
      } else if (nombre != produitsActifs.length) {
        throw StateError(
          'Les articles de la simulation ne correspondent plus aux filtres. Modifiez les critères avant de relancer.',
        );
      }
    }

    final jours = fin.add(const Duration(days: 1)).difference(debut).inDays;
    if (jours <= 0) {
      throw StateError('La période de simulation est invalide.');
    }
    final semaines = jours / 7;
    final lignes = <LigneRapportSimulation>[];
    for (var index = 0; index < produitsActifs.length; index++) {
      final catalogue = produitsActifs[index];
      final stockRecu = stocksRecus[catalogue.code];
      final produit = stockRecu == null
          ? catalogue
          : Produit(
              catalogue.code,
              catalogue.nom,
              catalogue.prixVente,
              stockRecu,
              catalogue.categorie,
              catalogue.prixAchat,
              prixAchatUsd: catalogue.prixAchatUsd,
              localisationFournisseur: catalogue.localisationFournisseur,
              imageUrl: catalogue.imageUrl,
            );
      if (produit.prixVente <= 0) {
        throw StateError(
          'Définissez un prix de vente pour ${produit.nom} avant la simulation.',
        );
      }
      final partCible =
          cible ~/ produitsActifs.length +
          (index < cible % produitsActifs.length ? 1 : 0);
      final quantite = (partCible / produit.prixVente).ceil();
      lignes.add(
        LigneRapportSimulation(
          produit: produit,
          fournisseurId: fournisseurs[produit.code]?['fournisseur_id']
              ?.toString(),
          fournisseurNom: fournisseurs[produit.code]?['fournisseur_nom']
              ?.toString(),
          deviseAchat: fournisseurs[produit.code]?['localisation'] == 'ETRANGER'
              ? 'USD'
              : fournisseurs[produit.code]?['localisation'] == 'CAMEROUN'
              ? 'FCFA'
              : null,
          prixAchatUsd: produit.prixAchatUsd,
          tauxUsd: tauxUsd,
          partCible: partCible,
          quantite: quantite,
          parSemaine: quantite / semaines,
          aCommander: math.max(0, quantite - produit.stock),
        ),
      );
      if ((index + 1) % 32 == 0 || index + 1 == produitsActifs.length) {
        if (mounted) {
          setState(
            () => _progressionCalcul =
                0.5 + (index + 1) / produitsActifs.length * 0.5,
          );
        }
        await Future<void>.delayed(Duration.zero);
        if (!mounted) return [];
      }
    }
    return lignes;
  }

  void _calculerCaMoisPrecedent(List<Map<String, dynamic>> ventes) {
    final now = heureCameroun(DateTime.now());
    final debut = debutDateCameroun(DateTime(now.year, now.month - 1, 1));
    final fin = debutDateCameroun(DateTime(now.year, now.month, 1));
    _caMoisPrecedent = ventes
        .where((vente) {
          if (vente['is_delivery_fee'] == true) return false;
          final date = DateTime.tryParse(
            (vente['date_comptable'] ?? vente['created_at'])?.toString() ?? '',
          );
          return date != null && !date.isBefore(debut) && date.isBefore(fin);
        })
        .fold<int>(
          0,
          (total, vente) => total + ((vente['total'] as num?)?.toInt() ?? 0),
        );
  }

  Future<void> _lancerSimulation() async {
    if (_formulaireVerrouille) return;
    if (_lignesModifiees) {
      final confirmer = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Recalculer le rapport ?'),
          content: const Text(
            'Les modifications non enregistrées des articles seront remplacées.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('RECALCULER'),
            ),
          ],
        ),
      );
      if (confirmer != true || !mounted) return;
    }
    final cible = _cible;
    if (cible <= 0 || _fin.isBefore(_debut)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Entrez un objectif positif et une période valide.'),
        ),
      );
      return;
    }
    setState(() {
      _chargement = true;
      _calculEnCours = true;
      _progressionCalcul = null;
      _erreur = null;
    });
    try {
      final criteres = _lireCriteres();
      final ventes = Donnees.mouvementsCa;
      final fournisseurs = await Supa.getFournisseursArticlesSimulation();
      final catalogue = await Supa.getArticles();
      final conserverSelection =
          _simulationSelectionneeId != null && !_formulaireModifie;
      var articles = catalogue;
      if (conserverSelection) {
        final parCode = {
          for (final produit in catalogue) produit.code: produit,
        };
        articles = [
          for (final ligne in _lignes)
            if (parCode[ligne.produit.code] case final produit?)
              produit
            else
              throw StateError(
                'L’article ${ligne.produit.nom} est indisponible dans le catalogue. Modifiez les critères avant de relancer.',
              ),
        ];
      }
      final taux = fournisseurs.any((f) => f['localisation'] == 'ETRANGER')
          ? await Supa.getTauxChangeUsd()
          : null;
      final lignes = await _calculerLignes(
        cible,
        _debut,
        _fin,
        {
          for (final fournisseur in fournisseurs)
            fournisseur['code'].toString(): fournisseur,
        },
        taux,
        criteres,
        articles,
        conserverSelection: conserverSelection,
      );
      if (!mounted) return;
      _calculerCaMoisPrecedent(ventes);
      setState(() {
        _lignes = lignes;
        _rapportModifie = _simulationSelectionneeId != null;
        _structureModifiee = false;
        _lignesModifiees = false;
        _formulaireModifie = false;
        _recalculFormulaire = _simulationSelectionneeId != null;
        _criteresInconnus = false;
        _criteresRapport = criteres;
        _chargement = false;
        _calculEnCours = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
        _calculEnCours = false;
      });
    }
  }

  List<Map<String, dynamic>> _lignesEnregistrees() => _lignes
      .map(
        (ligne) => {
          'code': ligne.produit.code,
          'produit': ligne.produit.nom,
          'image_url': ligne.produit.imageUrl,
          'fournisseur_id_snapshot': ligne.fournisseurId,
          'fournisseur_nom_snapshot': ligne.fournisseurNom,
          'devise_achat_snapshot': ligne.deviseAchat,
          'prix_achat_usd_snapshot': ligne.prixAchatUsd,
          'taux_usd_snapshot': ligne.tauxUsd,
          'prix_achat': ligne.produit.prixAchat,
          'prix_vente': ligne.produit.prixVente,
          'stock': ligne.produit.stock,
          'part_cible': ligne.partCible,
          'quantite': ligne.quantite,
          'par_semaine': ligne.parSemaine,
          'a_commander': ligne.aCommander,
        },
      )
      .toList();

  Future<String?> _enregistrerSimulation({bool pourPartage = false}) async {
    if (_lignes.isEmpty ||
        _chargement ||
        _formulaireModifie ||
        _formulaireVerrouille) {
      if (pourPartage && mounted && !_chargement) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Actualisez le rapport avant d’enregistrer et de partager la simulation.',
            ),
          ),
        );
      }
      return null;
    }
    final simulationId = _simulationSelectionneeId;
    final photos = [
      for (final entry in _photosLignesModifiees.entries)
        {'code': entry.key, 'photo_url': entry.value},
    ];
    if (simulationId != null &&
        photos.isNotEmpty &&
        !_recalculFormulaire &&
        !_structureModifiee &&
        !_lignesModifiees) {
      setState(() {
        _chargement = true;
        _erreur = null;
      });
      try {
        await Supa.modifierPhotosLignesSimulation(
          simulationId: simulationId,
          photos: photos,
        );
        if (!mounted) return null;
        setState(() {
          _photosLignesModifiees.clear();
          _rapportModifie = false;
          _chargement = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Photo mise à jour pour cette simulation.'),
          ),
        );
        return simulationId;
      } catch (error) {
        if (!mounted) return null;
        setState(() => _chargement = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de mettre à jour la photo : ${texteErreur(error)}',
            ),
          ),
        );
      }
      return null;
    }
    if (simulationId == null && !_groupesCharges) {
      await _chargerGroupes();
    }
    final groupePourEnregistrement = widget.administrateur
        ? _groupeSimulationId
        : _groupeProprietaireId;
    if (simulationId == null && groupePourEnregistrement == null) {
      setState(
        () => _erreur = widget.administrateur
            ? 'Choisissez le groupe de la simulation.'
            : 'Le profil propriétaire doit être rattaché à un groupe pour lancer une simulation.',
      );
      return null;
    }
    setState(() {
      _chargement = true;
      _erreur = null;
    });

    var idEnregistre = simulationId;
    try {
      if (simulationId == null) {
        idEnregistre = widget.administrateur
            ? await Supa.enregistrerSimulationObjectifAdministrateur(
                objectifId: _objectifSimulationId,
                groupeId: groupePourEnregistrement!,
                frequence: _frequence,
                suivre: _suivre,
                montant: _cible,
                debut: _debut,
                fin: _fin,
                coutAchatTotal: _coutAchatTotal,
                revenuPrevuTotal: _revenuPrevuTotal,
                quantiteTotale: _quantiteTotale,
                lignes: _lignesEnregistrees(),
                criteres: _criteresRapport,
              )
            : await Supa.enregistrerSimulationObjectif(
                objectifId: _objectifSimulationId,
                groupeId: groupePourEnregistrement,
                frequence: _frequence,
                suivre: _suivre,
                montant: _cible,
                debut: _debut,
                fin: _fin,
                coutAchatTotal: _coutAchatTotal,
                revenuPrevuTotal: _revenuPrevuTotal,
                quantiteTotale: _quantiteTotale,
                lignes: _lignesEnregistrees(),
                criteres: _criteresRapport,
              );
        if (!mounted) return null;
        if (pourPartage) {
          setState(() => _simulationSelectionneeId = idEnregistre);
        }
      } else {
        if (_recalculFormulaire || _bonId != null) {
          final version = _versionSimulation;
          final criteres = _criteresRapport ?? <String, dynamic>{};
          if (version == null || _frequenceInconnue || _suiviInconnu) {
            throw StateError('Actualisez la simulation avant de la modifier.');
          }
          await Supa.modifierFormulaireSimulation(
            simulationId: simulationId,
            version: version,
            bonId: _bonId,
            bonVersion: _versionBon,
            montant: _cible,
            debut: _debut,
            fin: _fin,
            frequence: _frequence,
            suivre: _suivre,
            criteres: criteres,
            lignes: _lignesEnregistrees(),
          );
        } else if (_structureModifiee) {
          await Supa.remplacerLignesSimulationObjectif(
            simulationId: simulationId,
            lignes: _lignesEnregistrees(),
          );
        } else {
          await Supa.mettreAJourSimulationObjectif(
            simulationId: simulationId,
            lignes: _lignes
                .map(
                  (ligne) => {
                    'code': ligne.produit.code,
                    'prix_achat': ligne.produit.prixAchat,
                    'prix_achat_usd_snapshot': ligne.prixAchatUsd,
                    'prix_vente': ligne.produit.prixVente,
                    'a_commander': ligne.aCommander,
                  },
                )
                .toList(),
          );
        }
      }

      if (simulationId != null && photos.isNotEmpty) {
        try {
          await Supa.modifierPhotosLignesSimulation(
            simulationId: simulationId,
            photos: photos,
          );
        } catch (error) {
          Object? erreurVersion;
          try {
            final edition = await Supa.getSimulationEdition(simulationId);
            _versionSimulation = edition['version']?.toString();
            _versionBon = edition['bon_version']?.toString();
          } catch (refreshError) {
            erreurVersion = refreshError;
          }
          if (!mounted) return null;
          setState(() => _chargement = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Simulation enregistrée, mais la photo n’a pas été mise à jour : '
                '${texteErreur(error)}'
                '${erreurVersion == null ? '' : ' Actualisez la simulation avant de réessayer.'}',
              ),
            ),
          );
          return null;
        }
      }

      List<Map<String, dynamic>>? simulations;
      Object? erreurChargement;
      try {
        simulations = await Supa.getSimulationsObjectif();
      } catch (error) {
        erreurChargement = error;
      }
      if (!mounted) return null;
      if (pourPartage) {
        setState(() {
          _chargement = false;
          if (simulations != null) _simulations = simulations;
          _erreurHistorique = erreurChargement?.toString();
        });
        if (erreurChargement != null) {
          throw StateError(
            'Simulation enregistrée, mais impossible de la recharger : $erreurChargement',
          );
        }
        final correspondances = _simulations.where(
          (simulation) => simulation['id']?.toString() == idEnregistre,
        );
        if (correspondances.isEmpty ||
            !await _ouvrirSimulation(correspondances.first)) {
          throw StateError(
            'Simulation enregistrée, mais impossible de recharger son rapport.',
          );
        }
        return idEnregistre;
      }
      setState(() {
        _reinitialiserFormulaire();
        _chargement = false;
        if (simulations != null) _simulations = simulations;
        _erreurHistorique = erreurChargement?.toString();
      });

      final message = erreurChargement != null
          ? 'Simulation enregistrée, mais l’historique n’a pas pu être actualisé : $erreurChargement'
          : 'Simulation enregistrée.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: erreurChargement == null ? vertC : null,
        ),
      );
      return idEnregistre;
    } catch (error) {
      if (!mounted) return null;
      setState(() => _chargement = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer la simulation : ${texteErreur(error)}',
          ),
        ),
      );
      return null;
    }
  }

  Future<void> _partagerSimulation() async {
    var id = _simulationSelectionneeId;
    if (id == null || _rapportModifie || _formulaireModifie) {
      id = await _enregistrerSimulation(pourPartage: true);
    }
    if (id == null || !mounted) return;
    try {
      await SharePlus.instance.share(
        ShareParams(
          title: 'Rapport de simulation',
          text: lienPartage(
            TypeLienPartage.simulation,
            await Supa.lienPartageCourt('simulation', id),
          ).toString(),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de partager la simulation : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _chargerHistorique() async {
    final simulations = await Supa.getSimulationsObjectif();
    if (!mounted) return;
    setState(() {
      _simulations = simulations;
      _erreurHistorique = null;
    });
  }

  Future<void> _resimulerSimulation(Map<String, dynamic> simulation) async {
    try {
      await Supa.resimulerSimulationAnnulee(simulation['id'].toString());
      await _chargerHistorique();
      if (!mounted) return;
      final actualisee = _simulations.firstWhere(
        (element) => element['id'] == simulation['id'],
      );
      await _ouvrirSimulation(actualisee);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de re-simuler : ${texteErreur(error)}'),
        ),
      );
    }
  }

  Future<void> _relancerSimulation(Map<String, dynamic> simulation) async {
    final ancienneFin = _dateLocale(simulation['fin']);
    final demain = _dateLocale(
      heureCameroun(DateTime.now()),
    ).add(const Duration(days: 1));
    final apresFin = ancienneFin.add(const Duration(days: 1));
    final premiereDate = apresFin.isAfter(demain) ? apresFin : demain;
    final nouvelleFin = await showDatePicker(
      context: context,
      initialDate: premiereDate,
      firstDate: premiereDate,
      lastDate: premiereDate.add(const Duration(days: 3650)),
      helpText: 'Nouvelle date de fin',
    );
    if (nouvelleFin == null || !mounted) return;
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Relancer la simulation ?'),
        content: Text(
          'Les ventes depuis le début seront conservées. La première échéance '
          '(${simulation['fin_initiale']}) restera la référence pour déterminer '
          'si l’objectif est atteint en retard.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('RELANCER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    try {
      await Supa.prolongerSimulationObjectif(
        simulation['id'].toString(),
        nouvelleFin,
      );
      await _chargerHistorique();
      if (!mounted) return;
      if (_simulationSelectionneeId == simulation['id'].toString()) {
        final actualisee = _simulations.firstWhere(
          (element) => element['id'] == simulation['id'],
        );
        await _ouvrirSimulation(actualisee);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Simulation relancée.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de relancer la simulation : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<bool> _ouvrirSimulation(Map<String, dynamic> simulation) async {
    if (_ouvertureSimulationEnCours) return false;
    setState(() => _ouvertureSimulationEnCours = true);
    try {
      final edition = await Supa.getSimulationEdition(
        simulation['id'].toString(),
      );
      final donnees = edition['simulation'];
      if (donnees is! Map || edition['version'] == null) {
        throw StateError(
          'Les informations de la simulation sont indisponibles.',
        );
      }
      final actuelle = {...simulation, ...Map<String, dynamic>.from(donnees)};
      final lignes = await Supa.getLignesSimulationObjectif(
        simulation['id'].toString(),
      );
      final bonId = edition['bon_id']?.toString();
      Map<String, dynamic>? bon;
      var sousBons = <Map<String, dynamic>>[];
      var lignesBon = <Map<String, dynamic>>[];
      if (bonId != null) {
        if (edition['bon_payee'] is! bool) {
          throw StateError('Le statut de paiement du bon est indisponible.');
        }
        final bons = await Supa.getCommandesFournisseurs();
        bon = bons
            .where((element) => element['id']?.toString() == bonId)
            .firstOrNull;
        if (bon == null) {
          throw StateError('Le bon fournisseur associé est indisponible.');
        }
        sousBons = bons
            .where(
              (element) =>
                  element['bon_principal_id']?.toString() == bonId &&
                  element['statut'] != 'ANNULEE',
            )
            .toList();
        for (final membre in bons.where(
          (element) =>
              (element['id']?.toString() == bonId ||
                  element['bon_principal_id']?.toString() == bonId) &&
              element['statut'] != 'ANNULEE',
        )) {
          final membreId = membre['id'].toString();
          final lignesMembre = await Supa.getLignesCommandeFournisseur(
            membreId,
          );
          lignesBon.addAll([
            for (final ligne in lignesMembre)
              {
                ...ligne,
                '_bon_id': membreId,
                '_bon_reference': membre['reference']?.toString() ?? membreId,
                '_bon_version': membre['updated_at']?.toString(),
              },
          ]);
        }
      }
      final debut = _dateLocale(actuelle['debut']);
      final fin = _dateLocale(actuelle['fin']);
      if (lignes.isEmpty) {
        throw StateError('Cette simulation ne contient aucune ligne.');
      }
      final resultat = lignes.map((ligne) {
        final produit = Produit(
          ligne['code'].toString(),
          ligne['produit'].toString(),
          (ligne['prix_vente'] as num).toInt(),
          (ligne['stock'] as num).toInt(),
          'Divers',
          (ligne['prix_achat'] as num).toInt(),
          imageUrl: ligne['image_url']?.toString(),
        );
        return LigneRapportSimulation(
          produit: produit,
          fournisseurId: ligne['fournisseur_id_snapshot']?.toString(),
          fournisseurNom: ligne['fournisseur_nom_snapshot']?.toString(),
          deviseAchat: ligne['devise_achat_snapshot']?.toString(),
          prixAchatUsd: (ligne['prix_achat_usd_snapshot'] as num?)?.toDouble(),
          tauxUsd: ligne['taux_usd_snapshot']?.toString(),
          partCible: (ligne['part_cible'] as num).toInt(),
          quantite: (ligne['quantite'] as num).toInt(),
          parSemaine:
              (ligne['quantite'] as num).toInt() *
              7 /
              (fin.add(const Duration(days: 1)).difference(debut).inDays),
          aCommander: (ligne['a_commander'] as num).toInt(),
        );
      }).toList();
      final criteres = actuelle['criteres_selection'] is Map
          ? Map<String, dynamic>.from(actuelle['criteres_selection'] as Map)
          : null;
      final fournisseurId = criteres?['fournisseur_id']?.toString();
      String? groupeId;
      try {
        groupeId = await Supa.getGroupeSimulation(simulation['id'].toString());
      } catch (_) {}
      final frequence = edition['frequence']?.toString();
      final suivi = edition['suivre'];
      final stocks = edition['stocks_recus'];
      if (!mounted) return false;
      setState(() {
        _montantCtrl.text = actuelle['montant_cible'].toString();
        _prixMinCtrl.text = criteres?['prix_min']?.toString() ?? '';
        _prixMaxCtrl.text = criteres?['prix_max']?.toString() ?? '';
        _nombreArticlesCtrl.text = criteres?['nombre']?.toString() ?? '';
        _fournisseurSimulationId = fournisseurId;
        _groupeSimulationId = groupeId;
        if (fournisseurId != null &&
            !_fournisseursSimulation.any(
              (f) => f['fournisseur_id']?.toString() == fournisseurId,
            )) {
          final fournisseurLigne = resultat
              .where((l) => l.fournisseurId == fournisseurId)
              .firstOrNull;
          _fournisseursSimulation = [
            ..._fournisseursSimulation,
            {
              'fournisseur_id': fournisseurId,
              'fournisseur_nom':
                  criteres?['fournisseur_nom'] ??
                  fournisseurLigne?.fournisseurNom ??
                  'Fournisseur indisponible',
              'localisation': criteres?['devise'] == 'USD'
                  ? 'ETRANGER'
                  : criteres?['devise'] == 'FCFA'
                  ? 'CAMEROUN'
                  : null,
            },
          ];
        }
        _frequenceInconnue =
            frequence != 'QUOTIDIENNE' && frequence != 'HEBDOMADAIRE';
        if (!_frequenceInconnue) _frequence = frequence!;
        _suiviInconnu = suivi is! bool;
        if (suivi is bool) _suivre = suivi;
        _criteresInconnus = criteres == null;
        _filtresVisibles = true;
        _debut = debut;
        _fin = fin;
        _lignes = resultat;
        _simulationSelectionneeId = simulation['id'].toString();
        _rapportModifie = false;
        _structureModifiee = false;
        _lignesModifiees = false;
        _photosLignesModifiees.clear();
        _formulaireModifie = false;
        _recalculFormulaire = false;
        _criteresRapport = criteres;
        _objectifSimulationId = actuelle['objectif_id']?.toString();
        _simulationVerrouillee = actuelle['bon_commande_cree'] == true;
        _bonId = edition['bon_id']?.toString();
        _versionBon = edition['bon_version']?.toString();
        _bonSimulation = bon;
        _sousBonsSimulation = sousBons;
        _lignesBonSimulation = lignesBon;
        _versionSimulation = edition['version'].toString();
        _stocksRecus = stocks is Map
            ? {
                for (final entry in stocks.entries)
                  if (entry.value is num)
                    entry.key.toString(): (entry.value as num).toInt(),
              }
            : {};
        _verrouillageEffectif = bonId == null
            ? simulation['verrouillee'] == true
            : edition['bon_payee'] == true;
        _erreur = null;
      });
      if (_defilement.hasClients) {
        await _defilement.animateTo(
          0,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
      return true;
    } catch (error) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’ouvrir la simulation : ${texteErreur(error)}',
          ),
        ),
      );
      return false;
    } finally {
      if (mounted) setState(() => _ouvertureSimulationEnCours = false);
    }
  }

  Future<void> _modifierQuantitesBonSimulation() async {
    final bon = _bonSimulation;
    if (bon == null) return;
    var enregistre = false;
    void noterEnregistrement() => enregistre = true;
    Future<void> modifierSousBon(Map<String, dynamic> sousBon) async {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ModifierBonCommandePage(
            commande: sousBon,
            actualiserBons: Supa.getCommandesFournisseurs,
            onEnregistre: noterEnregistrement,
          ),
        ),
      );
    }

    Future<void> consulterSousBon(Map<String, dynamic> sousBon) async {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => ReceptionCommandePage(
            commande: sousBon,
            role: 'PROPRIETAIRE',
            lectureSeule: true,
            consultation: true,
          ),
        ),
      );
    }

    final modifie = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ModifierBonCommandePage(
          commande: bon,
          sousBons: _sousBonsSimulation,
          ouvrirSousBon: consulterSousBon,
          modifierSousBon: modifierSousBon,
          actualiserBons: Supa.getCommandesFournisseurs,
          onEnregistre: noterEnregistrement,
        ),
      ),
    );
    if ((!enregistre && modifie != true) || !mounted) return;
    try {
      await _chargerHistorique();
      if (!mounted) return;
      final simulation = _simulations
          .where(
            (element) => element['id']?.toString() == _simulationSelectionneeId,
          )
          .firstOrNull;
      if (simulation == null) {
        throw StateError('Simulation associée introuvable.');
      }
      await _ouvrirSimulation(simulation);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Bon modifié, mais actualisation impossible : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _basculerSimulation(Map<String, dynamic> simulation) async {
    final autre = _simulationSelectionneeId != simulation['id'].toString();
    if (autre && !_rapportModifie) {
      if (await _ouvrirSimulation(simulation) && mounted) {
        setState(() => _ouverteDepuisListe = true);
      }
      return;
    }
    if (_rapportModifie) {
      final fermer = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Fermer la simulation ?'),
          content: const Text(
            'Les modifications non enregistrées seront perdues.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('FERMER'),
            ),
          ],
        ),
      );
      if (fermer != true || !mounted) return;
    }
    if (autre) {
      if (await _ouvrirSimulation(simulation) && mounted) {
        setState(() => _ouverteDepuisListe = true);
      }
    } else {
      setState(_reinitialiserFormulaire);
    }
  }

  Future<void> _retourListeSimulations() async {
    final simulation = _simulations
        .where(
          (element) => element['id']?.toString() == _simulationSelectionneeId,
        )
        .firstOrNull;
    if (simulation == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Simulation associée introuvable.')),
        );
      }
      return;
    }
    await _basculerSimulation(simulation);
    if (!mounted || _simulationSelectionneeId != null) return;
    final cible = _historiqueKey.currentContext;
    if (cible != null && cible.mounted) {
      await Scrollable.ensureVisible(
        cible,
        duration: const Duration(milliseconds: 200),
      );
    }
  }

  LigneRapportSimulation _avecPartCible(
    LigneRapportSimulation ligne,
    int part,
  ) {
    final quantite = (part / ligne.produit.prixVente).ceil();
    final jours = _fin.add(const Duration(days: 1)).difference(_debut).inDays;
    return LigneRapportSimulation(
      produit: ligne.produit,
      fournisseurId: ligne.fournisseurId,
      fournisseurNom: ligne.fournisseurNom,
      deviseAchat: ligne.deviseAchat,
      prixAchatUsd: ligne.prixAchatUsd,
      tauxUsd: ligne.tauxUsd,
      partCible: part,
      quantite: quantite,
      parSemaine: quantite * 7 / jours,
      aCommander: math.max(0, quantite - ligne.produit.stock),
    );
  }

  void _supprimerLigneRapport(LigneRapportSimulation ligne) {
    if (_formulaireVerrouille || _chargement) return;
    if (_lignes.length == 1) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('La simulation doit conserver au moins un article.'),
        ),
      );
      return;
    }
    final cible = _lignes.fold<int>(0, (total, l) => total + l.partCible);
    final restantes = _lignes.where((l) => l != ligne).toList();
    setState(() {
      _photosLignesModifiees.remove(ligne.produit.code);
      _lignes = _bonId != null
          ? restantes
          : [
              for (var i = 0; i < restantes.length; i++)
                _avecPartCible(
                  restantes[i],
                  cible ~/ restantes.length +
                      (i < cible % restantes.length ? 1 : 0),
                ),
            ];
      if (_bonId != null) {
        _montantCtrl.text = _lignes
            .fold<int>(0, (total, l) => total + l.partCible)
            .toString();
      }
      _rapportModifie = true;
      _structureModifiee = true;
      _lignesModifiees = true;
    });
  }

  Future<void> _remplacerLigneRapport(LigneRapportSimulation ligne) async {
    if (_formulaireVerrouille || _chargement) return;
    try {
      final liste = await Supa.getFournisseursArticlesSimulation();
      final fournisseurs = {for (final f in liste) f['code'].toString(): f};
      final codesExistants = _lignes.map((l) => l.produit.code).toSet();
      final choix = Donnees.produits.where((p) {
        return !codesExistants.contains(p.code) &&
            p.prixVente > 0 &&
            fournisseurs[p.code]?['fournisseur_id']?.toString() ==
                ligne.fournisseurId &&
            _articleEligible(p, fournisseurs, _criteresRapport ?? {});
      }).toList();
      if (!mounted) return;
      if (choix.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Aucun article de remplacement admissible pour ce fournisseur et ces filtres.',
            ),
          ),
        );
        return;
      }
      final produit = await showDialog<Produit>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: Text('Remplacer ${ligne.produit.nom}'),
          content: SizedBox(
            width: double.maxFinite,
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  leading: IgnorePointer(
                    child: ArticleImage(
                      chemin: ligne.produit.imageUrl,
                      code: ligne.produit.code,
                      taille: 48,
                      conserverPhotoHistorique: true,
                    ),
                  ),
                  title: Text(ligne.produit.nom),
                  subtitle: const Text('Article à remplacer'),
                ),
                ListeArticlesFiltrable<Produit>(
                  articles: choix,
                  texteRecherche: (produit) => '${produit.nom} ${produit.code}',
                  construire: (context, p) => ListTile(
                    leading: IgnorePointer(
                      child: ArticleImage(
                        chemin: p.imageUrl,
                        code: p.code,
                        taille: 48,
                      ),
                    ),
                    title: Text(p.nom),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(p.code),
                        DetailsArticle(produit: p, role: 'PROPRIETAIRE'),
                      ],
                    ),
                    onTap: () => Navigator.pop(dialogContext, p),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
          ],
        ),
      );
      if (produit == null || !mounted) return;
      final f = fournisseurs[produit.code];
      final nouveau = _avecPartCible(
        LigneRapportSimulation(
          produit: produit,
          fournisseurId: f?['fournisseur_id']?.toString(),
          fournisseurNom: f?['fournisseur_nom']?.toString(),
          deviseAchat: f?['localisation'] == 'ETRANGER'
              ? 'USD'
              : f?['localisation'] == 'CAMEROUN'
              ? 'FCFA'
              : null,
          prixAchatUsd: produit.prixAchatUsd,
          tauxUsd: ligne.tauxUsd,
          partCible: ligne.partCible,
          quantite: 0,
          parSemaine: 0,
          aCommander: 0,
        ),
        ligne.partCible,
      );
      setState(() {
        _photosLignesModifiees.remove(ligne.produit.code);
        _lignes = [
          for (final l in _lignes)
            if (l == ligne) nouveau else l,
        ];
        _rapportModifie = true;
        _structureModifiee = true;
        _lignesModifiees = true;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de remplacer cet article : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _choisirPhotoLigneSimulation(
    LigneRapportSimulation ligne,
  ) async {
    if (_formulaireVerrouille || _chargement) return;
    if (_bonSimulation != null) {
      final correspondances = _lignesBonSimulation
          .where((element) => element['code'] == ligne.produit.code)
          .toList();
      if (correspondances.isNotEmpty) {
        final selection = await showDialog<Map<String, dynamic>>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Choisir la ligne à modifier'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final element in correspondances)
                      ListTile(
                        leading: ArticleImage(
                          chemin: element['photo_commande_url']?.toString(),
                          code: ligne.produit.code,
                          taille: 48,
                          conserverPhotoHistorique: true,
                        ),
                        title: Text(element['_bon_reference'].toString()),
                        subtitle: Text(
                          'Commandé : ${element['qte_commandee']} · Reçu : ${element['qte_recue']}',
                        ),
                        onTap: () => Navigator.pop(dialogContext, element),
                      ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('ANNULER'),
              ),
            ],
          ),
        );
        if (!mounted || selection == null) return;
        final chemin = await Navigator.of(context).push<String>(
          MaterialPageRoute(
            builder: (_) => GalerieArticlePage(
              code: ligne.produit.code,
              photoInitiale: selection['photo_commande_url']?.toString(),
              selectionCommande: true,
            ),
          ),
        );
        if (!mounted || chemin == null) return;
        setState(() => _chargement = true);
        try {
          final version = selection['_bon_version'];
          if (version is! String) {
            throw StateError('Actualisez la simulation avant de la modifier.');
          }
          final nouvelleVersion = await Supa.modifierPhotosBonFournisseur(
            bonId: selection['_bon_id'].toString(),
            version: version,
            photos: [
              {'ligne_id': selection['id'].toString(), 'photo_url': chemin},
            ],
          );
          if (!mounted) return;
          setState(() {
            selection['photo_commande_url'] = chemin;
            for (final element in _lignesBonSimulation) {
              if (element['_bon_id'] == selection['_bon_id']) {
                element['_bon_version'] = nouvelleVersion;
              }
            }
            if (_bonId == selection['_bon_id']) {
              _versionBon = nouvelleVersion;
              _bonSimulation!['updated_at'] = nouvelleVersion;
            }
            _chargement = false;
          });
        } catch (error) {
          if (!mounted) return;
          setState(() => _chargement = false);
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Impossible de mettre à jour la photo : ${texteErreur(error)}',
              ),
            ),
          );
        }
        return;
      }
    }
    final chemin = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: ligne.produit.code,
          photoInitiale: ligne.produit.imageUrl,
          selectionCommande: true,
        ),
      ),
    );
    if (!mounted || chemin == null || !_lignes.contains(ligne)) return;
    if (chemin == ligne.produit.imageUrl) return;
    final produit = Produit(
      ligne.produit.code,
      ligne.produit.nom,
      ligne.produit.prixVente,
      ligne.produit.stock,
      ligne.produit.categorie,
      ligne.produit.prixAchat,
      imageUrl: chemin,
    );
    final nouvelleLigne = LigneRapportSimulation(
      produit: produit,
      fournisseurId: ligne.fournisseurId,
      fournisseurNom: ligne.fournisseurNom,
      deviseAchat: ligne.deviseAchat,
      prixAchatUsd: ligne.prixAchatUsd,
      tauxUsd: ligne.tauxUsd,
      partCible: ligne.partCible,
      quantite: ligne.quantite,
      parSemaine: ligne.parSemaine,
      aCommander: ligne.aCommander,
    );
    setState(() {
      _lignes = [
        for (final actuelle in _lignes)
          if (actuelle == ligne) nouvelleLigne else actuelle,
      ];
      _photosLignesModifiees[ligne.produit.code] = chemin;
      _rapportModifie = true;
    });
  }

  String? _photoRapportSimulation(LigneRapportSimulation ligne) {
    final lignes = _lignesBonSimulation.where(
      (element) => element['code'] == ligne.produit.code,
    );
    if (lignes.isEmpty) return ligne.produit.imageUrl;
    return lignes.first['photo_commande_url']?.toString() ??
        ligne.produit.imageUrl;
  }

  Future<void> _modifierLigneSimulation(LigneRapportSimulation ligne) async {
    if (_formulaireVerrouille) return;
    final usd = ligne.deviseAchat == 'USD';
    final achatCtrl = TextEditingController(
      text: usd
          ? (ligne.prixAchatUsd == null ? '' : formaterUsd(ligne.prixAchatUsd!))
          : ligne.produit.prixAchat.toString(),
    );
    final venteCtrl = TextEditingController(
      text: ligne.produit.prixVente.toString(),
    );
    final commanderCtrl = TextEditingController(
      text: ligne.aCommander.toString(),
    );
    final formulaire = GlobalKey<FormState>();
    final navigator = Navigator.of(context);
    final route = DialogRoute<bool>(
      context: context,
      themes: InheritedTheme.capture(from: context, to: navigator.context),
      builder: (dialogContext) => AlertDialog(
        title: Text('Modifier ${ligne.produit.nom}'),
        content: SingleChildScrollView(
          child: Form(
            key: formulaire,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ArticleImage(
                  chemin: ligne.produit.imageUrl,
                  code: ligne.produit.code,
                  taille: 80,
                  conserverPhotoHistorique: true,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: achatCtrl,
                  keyboardType: TextInputType.numberWithOptions(decimal: usd),
                  decoration: InputDecoration(
                    labelText: 'Prix d’achat',
                    suffixText: usd ? 'USD' : 'FCFA',
                  ),
                  validator: (value) {
                    if (!usd) {
                      return _validerEntierNonNegatif(value, 'Le prix d’achat');
                    }
                    final montant = normaliserDecimal(
                      value ?? '',
                      positif: false,
                    );
                    if (montant == null) return 'Prix USD invalide.';
                    if (double.tryParse(montant) == ligne.prixAchatUsd) {
                      return null;
                    }
                    if (ligne.tauxUsd == null) {
                      return 'Définissez le taux USD avant de modifier ce prix.';
                    }
                    final converti = convertirUsdEnFcfa(
                      decimalEnMicros(montant),
                      decimalEnMicros(ligne.tauxUsd!),
                    );
                    return converti > BigInt.from(2147483647)
                        ? 'Prix converti trop élevé.'
                        : null;
                  },
                ),
                TextFormField(
                  controller: venteCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Prix de vente',
                    suffixText: 'FCFA',
                  ),
                  validator: (value) {
                    final prix = int.tryParse(value?.trim() ?? '');
                    return prix == null || prix <= 0
                        ? 'Le prix de vente doit être supérieur à zéro'
                        : null;
                  },
                ),
                TextFormField(
                  controller: commanderCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Quantité à commander',
                  ),
                  validator: (value) => _validerEntierNonNegatif(
                    value,
                    'La quantité à commander',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () {
              if (!formulaire.currentState!.validate()) return;
              Navigator.pop(dialogContext, true);
            },
            child: const Text('ENREGISTRER'),
          ),
        ],
      ),
    );
    final enregistrer = await navigator.push(route);
    await route.completed;
    final texteAchat = achatCtrl.text.trim();
    final montantUsd = usd
        ? normaliserDecimal(texteAchat, positif: false)
        : null;
    final usdModifie =
        usd &&
        montantUsd != null &&
        double.tryParse(montantUsd) != ligne.prixAchatUsd;
    final prixAchat = usd && !usdModifie
        ? ligne.produit.prixAchat
        : usd && montantUsd != null && ligne.tauxUsd != null
        ? convertirUsdEnFcfa(
            decimalEnMicros(montantUsd),
            decimalEnMicros(ligne.tauxUsd!),
          ).toInt()
        : int.tryParse(texteAchat);
    final prixVente = int.tryParse(venteCtrl.text.trim());
    final aCommander = int.tryParse(commanderCtrl.text.trim());
    achatCtrl.dispose();
    venteCtrl.dispose();
    commanderCtrl.dispose();
    if (!mounted) return;
    if (enregistrer != true ||
        prixAchat == null ||
        prixVente == null ||
        aCommander == null) {
      return;
    }
    final partCible =
        _bonId != null &&
            (prixVente != ligne.produit.prixVente ||
                aCommander != ligne.aCommander)
        ? (ligne.produit.stock + aCommander) * prixVente
        : ligne.partCible;
    final quantite = partCible == 0 ? 0 : (partCible / prixVente).ceil();
    final jours = _fin.add(const Duration(days: 1)).difference(_debut).inDays;
    final produit = Produit(
      ligne.produit.code,
      ligne.produit.nom,
      prixVente,
      ligne.produit.stock,
      ligne.produit.categorie,
      prixAchat,
      imageUrl: ligne.produit.imageUrl,
    );
    setState(() {
      final index = _lignes.indexOf(ligne);
      if (index >= 0) {
        if (prixAchat != ligne.produit.prixAchat ||
            usdModifie ||
            prixVente != ligne.produit.prixVente ||
            aCommander != ligne.aCommander) {
          _rapportModifie = true;
          _lignesModifiees = true;
        }
        _lignes[index] = LigneRapportSimulation(
          produit: produit,
          fournisseurId: ligne.fournisseurId,
          fournisseurNom: ligne.fournisseurNom,
          deviseAchat: ligne.deviseAchat,
          prixAchatUsd: usd && montantUsd != null
              ? double.parse(montantUsd)
              : ligne.prixAchatUsd,
          tauxUsd: ligne.tauxUsd,
          partCible: partCible,
          quantite: quantite,
          parSemaine: jours <= 0 ? 0 : quantite * 7 / jours,
          aCommander: aCommander,
        );
        if (_bonId != null) {
          _montantCtrl.text = _lignes
              .fold<int>(0, (total, l) => total + l.partCible)
              .toString();
        }
      }
    });
  }

  Future<void> _supprimerSimulation(Map<String, dynamic> simulation) async {
    if (simulation['verrouillee'] == true ||
        simulation['bon_commande_cree'] == true ||
        simulation['archive_le'] != null ||
        const {
          'ECHOUEE',
          'REUSSIE',
          'REUSSIE_EN_RETARD',
        }.contains(simulation['statut_calcul'])) {
      return;
    }
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer cette simulation ?'),
        content: const Text('Cette action est définitive.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirmer != true) return;
    try {
      final simulationId = simulation['id'].toString();
      final rapportOuvert = simulationId == _simulationSelectionneeId;
      await Supa.supprimerSimulationObjectif(simulationId);
      if (!mounted) return;
      setState(() {
        _simulations.removeWhere(
          (element) => element['id'].toString() == simulationId,
        );
        if (rapportOuvert) {
          _simulationSelectionneeId = null;
          _objectifSimulationId = simulation['objectif_id']?.toString();
          _simulationVerrouillee = false;
          _verrouillageEffectif = null;
        }
      });
      try {
        await _chargerHistorique();
      } catch (error) {
        if (!mounted) return;
        setState(() => _erreurHistorique = texteErreur(error));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Simulation supprimée, mais l’historique n’a pas pu être actualisé : ${texteErreur(error)}',
            ),
          ),
        );
        return;
      }
      if (rapportOuvert && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Simulation supprimée de la liste. Le rapport reste ouvert : enregistrez-le à nouveau pour le sauvegarder.',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer la simulation : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _archiverSimulation(Map<String, dynamic> simulation) async {
    final statut = simulation['statut_calcul'];
    if (simulation['archive_le'] != null ||
        !const {'ECHOUEE', 'REUSSIE', 'REUSSIE_EN_RETARD'}.contains(statut)) {
      return;
    }
    try {
      await Supa.archiverSimulationObjectif(simulation['id'].toString());
      await _chargerHistorique();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Simulation déplacée dans les archives.'),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Archivage impossible : ${texteErreur(error)}')),
      );
    }
  }

  bool _simulationArchiveePurgeable(Map<String, dynamic> simulation) {
    final archiveLe = lireHeureCameroun(simulation['archive_le']);
    if (archiveLe == null) return false;
    final dateLimite = DateTime(
      archiveLe.year + 1,
      archiveLe.month,
      archiveLe.day,
      archiveLe.hour,
      archiveLe.minute,
      archiveLe.second,
    );
    return !DateTime.now().isBefore(dateLimite);
  }

  Future<void> _supprimerSimulationArchivee(
    Map<String, dynamic> simulation,
  ) async {
    if (!_simulationArchiveePurgeable(simulation)) return;
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer définitivement cette archive ?'),
        content: const Text(
          'La simulation archivée depuis au moins un an sera définitivement supprimée.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirmer != true) return;
    try {
      await Supa.supprimerSimulationObjectif(simulation['id'].toString());
      await _chargerHistorique();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Archive supprimée.')));
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Suppression impossible : ${texteErreur(error)}'),
        ),
      );
    }
  }

  String? _validerEntierNonNegatif(String? valeur, String champ) {
    final nombre = int.tryParse(valeur?.trim() ?? '');
    if (nombre == null || nombre < 0) {
      return '$champ doit être un nombre positif ou nul';
    }
    return null;
  }

  Future<void> _choisirDate({required bool debut}) async {
    if (_formulaireVerrouille || _chargement) return;
    final valeur = debut ? _debut : _fin;
    final premiereDate = _dateLocale(heureCameroun(DateTime.now()));
    final derniereDate = premiereDate.add(const Duration(days: 730));
    final date = await showDatePicker(
      context: context,
      initialDate: valeur.isBefore(premiereDate)
          ? premiereDate
          : valeur.isAfter(derniereDate)
          ? derniereDate
          : valeur,
      firstDate: premiereDate,
      lastDate: derniereDate,
    );
    if (date == null || !mounted) return;
    setState(() {
      _marquerFormulaireModifie();
      if (debut) {
        _debut = date;
        if (_fin.isBefore(date)) _fin = date;
      } else {
        _fin = date;
      }
    });
  }

  Future<Map<String, Uint8List>> _chargerImages(
    List<LigneRapportSimulation> lignes,
  ) async {
    final images = <String, Uint8List>{};
    for (final ligne in lignes) {
      final chemin = _photoRapportSimulation(ligne)?.trim();
      if (chemin == null || chemin.isEmpty) continue;
      try {
        final uri = Uri.tryParse(chemin);
        final Uint8List octets;
        if (uri != null && uri.hasScheme) {
          if (uri.scheme != 'https' && uri.scheme != 'http') {
            throw const FormatException(
              'Adresse de photo non prise en charge.',
            );
          }
          final reponse = await http
              .get(uri)
              .timeout(const Duration(seconds: 30));
          if (reponse.statusCode != 200) {
            throw StateError('HTTP ${reponse.statusCode}');
          }
          octets = reponse.bodyBytes;
        } else {
          octets = await Supa.telechargerImage(
            chemin,
          ).timeout(const Duration(seconds: 30));
        }
        final image = img.decodeImage(octets);
        if (image == null) throw const FormatException('Image invalide.');
        final reduite = image.width > 256 || image.height > 256
            ? img.copyResize(
                image,
                width: image.width >= image.height ? 256 : null,
                height: image.height > image.width ? 256 : null,
              )
            : image;
        images[ligne.produit.code] = Uint8List.fromList(img.encodeJpg(reduite));
      } catch (error) {
        throw StateError(
          'Photo de ${ligne.produit.nom} : ${texteErreur(error)}',
        );
      }
    }
    return images;
  }

  Future<void> _exporterRapport({required bool pdf}) async {
    final lignes = List<LigneRapportSimulation>.of(_lignes);
    final cible = _cible;
    final debut = _dateTexte(_debut);
    final fin = _dateTexte(_fin);
    final comparaison = _caMoisPrecedent > 0
        ? 'Comparaison au mois précédent : ${_variationVsMois.toStringAsFixed(1)} %.'
        : null;
    try {
      final images = await _chargerImages(lignes);
      if (pdf) {
        final bytes = await creerPdfSimulation(
          lignes: lignes,
          images: images,
          cible: cible,
          debut: debut,
          fin: fin,
          comparaison: comparaison,
        );
        await Printing.layoutPdf(
          name: 'simulation-objectif-$debut.pdf',
          onLayout: (_) async => bytes,
        );
      } else {
        final bytes = creerExcelSimulation(
          lignes: lignes,
          images: images,
          cible: cible,
          debut: debut,
          fin: fin,
        );
        await SharePlus.instance.share(
          ShareParams(
            title: 'Rapport de simulation',
            files: [
              XFile.fromData(
                bytes,
                mimeType:
                    'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
                name: 'simulation-objectif-$debut.xlsx',
              ),
            ],
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’exporter le rapport ${pdf ? 'PDF' : 'Excel'} : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _creerBonCommande() async {
    final simulationId = _simulationSelectionneeId;
    if (simulationId == null || _formulaireVerrouille || _rapportModifie) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Enregistrez la simulation avant de créer le bon fournisseur.',
          ),
        ),
      );
      return;
    }
    final quantites = {
      for (final ligne in _lignes)
        if (ligne.aCommander > 0) ligne.produit.code: ligne.aCommander,
    };
    if (quantites.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Aucun article à commander.')),
      );
      return;
    }
    final bonCree = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NouveauBonCommandePage(
          initialQuantites: quantites,
          initialPhotos: {
            for (final ligne in _lignes)
              if (ligne.aCommander > 0 && ligne.produit.imageUrl != null)
                ligne.produit.code: ligne.produit.imageUrl!,
          },
          simulationId: simulationId,
        ),
      ),
    );
    if (!mounted) return;
    if (bonCree == false) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Augmentez le montant visé, puis relancez et enregistrez la '
            'simulation. Environ 200 unités à commander sont conseillées.',
          ),
        ),
      );
      return;
    }
    if (bonCree != true) return;
    setState(() {
      final index = _simulations.indexWhere(
        (simulation) => simulation['id'].toString() == simulationId,
      );
      if (index >= 0) {
        _simulations[index] = {
          ..._simulations[index],
          'bon_commande_cree': true,
        };
      }
      _lignes = [];
      _simulationSelectionneeId = null;
      _objectifSimulationId = null;
      _simulationVerrouillee = false;
      _verrouillageEffectif = null;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Bon créé. Modifiez le bon pour mettre à jour le rapport.',
        ),
      ),
    );
    try {
      await _chargerHistorique();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Simulation verrouillée, mais l’historique n’a pas pu être actualisé : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  double get _variationVsMois => _caMoisPrecedent == 0
      ? 0
      : (_cible - _caMoisPrecedent) / _caMoisPrecedent * 100;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, contraintesPage) {
        final grandEcran = contraintesPage.maxWidth >= 768;

        Widget champDate({required bool debut}) {
          final actif = !_formulaireVerrouille && !_chargement;
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: actif ? () => _choisirDate(debut: debut) : null,
            child: InputDecorator(
              decoration: InputDecoration(
                labelText: debut ? 'Début de période' : 'Fin de période',
                prefixIcon: Icon(debut ? Icons.calendar_month : Icons.event),
                border: const OutlineInputBorder(),
                enabled: actif,
              ),
              child: Text(_dateTexte(debut ? _debut : _fin)),
            ),
          );
        }

        Widget grilleTroisColonnes(List<Widget> enfants) {
          if (!grandEcran) {
            return Column(
              children: [
                for (var index = 0; index < enfants.length; index++)
                  Padding(
                    padding: EdgeInsets.only(
                      bottom: index == enfants.length - 1 ? 0 : 12,
                    ),
                    child: enfants[index],
                  ),
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var index = 0; index < enfants.length; index++) ...[
                if (index > 0) const SizedBox(width: 14),
                Expanded(child: enfants[index]),
              ],
            ],
          );
        }

        return PopScope<Object?>(
          canPop: !_ouverteDepuisListe || _simulationSelectionneeId == null,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop &&
                _ouverteDepuisListe &&
                _simulationSelectionneeId != null) {
              unawaited(_retourListeSimulations());
            }
          },
          child: Scaffold(
            backgroundColor: const Color(0xFFF4F6F9),
            appBar: AppBar(
              leading: _ouverteDepuisListe && _simulationSelectionneeId != null
                  ? BackButton(onPressed: _retourListeSimulations)
                  : const BackButton(),
              title: const Text('SIMULATION D’OBJECTIF'),
              actions: [
                if (grandEcran)
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 20),
                    child: Center(
                      child: Text(
                        'Tableau de bord / Simulations',
                        style: TextStyle(
                          color: Color(0xFF64748B),
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
              ],
              backgroundColor: const Color(0xFFF4F6F9),
              foregroundColor: bleuNuit,
              elevation: 0,
              scrolledUnderElevation: 0,
            ),
            body: _initialisation
                ? const Center(child: CircularProgressIndicator())
                : Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1180),
                      child: ListView(
                        controller: _defilement,
                        padding: EdgeInsets.fromLTRB(
                          grandEcran ? 24 : 12,
                          16,
                          grandEcran ? 24 : 12,
                          32,
                        ),
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              border: Border.all(
                                color: const Color(0xFFE2E8F0),
                              ),
                              borderRadius: BorderRadius.circular(12),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x0A0F172A),
                                  blurRadius: 12,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                            child: Padding(
                              padding: EdgeInsets.all(grandEcran ? 22 : 16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(
                                        Icons.track_changes,
                                        color: bleuNuit,
                                      ),
                                      const SizedBox(width: 10),
                                      const Expanded(
                                        child: Text(
                                          'Objectif de chiffre d’affaires',
                                          style: TextStyle(
                                            fontWeight: FontWeight.w900,
                                            fontSize: 17,
                                            color: bleuNuit,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 20),
                                  grilleTroisColonnes([
                                    TextField(
                                      controller: _montantCtrl,
                                      enabled:
                                          !_formulaireVerrouille &&
                                          !_chargement,
                                      keyboardType: TextInputType.number,
                                      decoration: const InputDecoration(
                                        labelText: 'Montant visé (FCFA)',
                                        border: OutlineInputBorder(),
                                      ),
                                      onChanged: (_) =>
                                          setState(_marquerFormulaireModifie),
                                    ),
                                    champDate(debut: true),
                                    champDate(debut: false),
                                  ]),
                                  const SizedBox(height: 14),
                                  grilleTroisColonnes([
                                    DropdownButtonFormField<String?>(
                                      key: ValueKey(_fournisseurSimulationId),
                                      initialValue: _fournisseurSimulationId,
                                      isExpanded: true,
                                      decoration: InputDecoration(
                                        labelText: 'Fournisseur',
                                        border: const OutlineInputBorder(),
                                        suffixIcon: IconButton(
                                          tooltip: 'Filtres facultatifs',
                                          onPressed: () => setState(
                                            () => _filtresVisibles =
                                                !_filtresVisibles,
                                          ),
                                          icon: const Icon(Icons.filter_list),
                                        ),
                                      ),
                                      items: [
                                        const DropdownMenuItem<String?>(
                                          value: null,
                                          child: Text('Tous les fournisseurs'),
                                        ),
                                        for (final f in _fournisseursSimulation)
                                          DropdownMenuItem<String?>(
                                            value: f['fournisseur_id']
                                                .toString(),
                                            child: Text(
                                              '${f['fournisseur_nom']} · ${f['localisation'] == 'CAMEROUN'
                                                  ? 'FCFA'
                                                  : f['localisation'] == 'ETRANGER'
                                                  ? 'USD'
                                                  : 'devise inconnue'}',
                                            ),
                                          ),
                                      ],
                                      onChanged:
                                          _formulaireVerrouille || _chargement
                                          ? null
                                          : (value) => setState(() {
                                              _marquerFormulaireModifie();
                                              _fournisseurSimulationId = value;
                                              _prixMinCtrl.clear();
                                              _prixMaxCtrl.clear();
                                            }),
                                    ),
                                    if (widget.administrateur &&
                                        _simulationSelectionneeId == null)
                                      DropdownButtonFormField<String?>(
                                        key: ValueKey(
                                          'groupe-$_groupeSimulationId',
                                        ),
                                        initialValue: _groupeSimulationId,
                                        isExpanded: true,
                                        decoration: const InputDecoration(
                                          labelText: 'Groupe de la simulation',
                                          border: OutlineInputBorder(),
                                        ),
                                        items: [
                                          const DropdownMenuItem<String?>(
                                            value: null,
                                            child: Text('Choisir un groupe'),
                                          ),
                                          for (final g in _groupes.where(
                                            (g) => g['actif'] == true,
                                          ))
                                            DropdownMenuItem<String?>(
                                              value: g['id'].toString(),
                                              child: Text(
                                                g['label'].toString(),
                                              ),
                                            ),
                                        ],
                                        onChanged:
                                            _chargement || _groupes.isEmpty
                                            ? null
                                            : (value) => setState(
                                                () =>
                                                    _groupeSimulationId = value,
                                              ),
                                      ),
                                    DropdownButtonFormField<String>(
                                      isExpanded: true,
                                      key: ValueKey(
                                        '$_frequenceInconnue-$_frequence',
                                      ),
                                      initialValue: _frequenceInconnue
                                          ? null
                                          : _frequence,
                                      decoration: const InputDecoration(
                                        labelText: 'Fréquence de suivi',
                                        border: OutlineInputBorder(),
                                      ),
                                      hint: const Text('Non enregistrée'),
                                      items: const [
                                        DropdownMenuItem(
                                          value: 'QUOTIDIENNE',
                                          child: Text('Quotidienne'),
                                        ),
                                        DropdownMenuItem(
                                          value: 'HEBDOMADAIRE',
                                          child: Text('Hebdomadaire'),
                                        ),
                                      ],
                                      onChanged:
                                          _formulaireVerrouille || _chargement
                                          ? null
                                          : (value) => setState(() {
                                              if (value == null) return;
                                              _marquerFormulaireModifie();
                                              _frequence = value;
                                              _frequenceInconnue = false;
                                            }),
                                    ),
                                  ]),
                                  if (_criteresInconnus) ...[
                                    const SizedBox(height: 10),
                                    const Text(
                                      'Les anciens critères de sélection n’ont pas été enregistrés.',
                                    ),
                                  ],
                                  if (_filtresVisibles) ...[
                                    const SizedBox(height: 12),
                                    if (_fournisseursSimulation.any(
                                      (f) =>
                                          f['fournisseur_id']?.toString() ==
                                              _fournisseurSimulationId &&
                                          f['localisation'] == 'ETRANGER',
                                    ))
                                      const Padding(
                                        padding: EdgeInsets.only(bottom: 8),
                                        child: Text(
                                          'Les filtres USD excluent les articles sans prix d’achat USD.',
                                        ),
                                      ),
                                    grilleTroisColonnes([
                                      TextField(
                                        controller: _prixMinCtrl,
                                        enabled:
                                            !_formulaireVerrouille &&
                                            !_chargement,
                                        onChanged: (_) =>
                                            setState(_marquerFormulaireModifie),
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                        decoration: const InputDecoration(
                                          labelText: 'Prix d’achat minimum',
                                          helperText:
                                              'Dans la devise du fournisseur sélectionné',
                                          border: OutlineInputBorder(),
                                        ),
                                      ),
                                      TextField(
                                        controller: _prixMaxCtrl,
                                        enabled:
                                            !_formulaireVerrouille &&
                                            !_chargement,
                                        onChanged: (_) =>
                                            setState(_marquerFormulaireModifie),
                                        keyboardType:
                                            const TextInputType.numberWithOptions(
                                              decimal: true,
                                            ),
                                        decoration: const InputDecoration(
                                          labelText: 'Prix d’achat maximum',
                                          helperText:
                                              'Dans la devise du fournisseur sélectionné',
                                          border: OutlineInputBorder(),
                                        ),
                                      ),
                                      TextField(
                                        controller: _nombreArticlesCtrl,
                                        enabled:
                                            !_formulaireVerrouille &&
                                            !_chargement,
                                        onChanged: (_) =>
                                            setState(_marquerFormulaireModifie),
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          labelText: 'Nombre de références',
                                          helperText:
                                              'Sélection aléatoire parmi les articles admissibles',
                                          border: OutlineInputBorder(),
                                        ),
                                      ),
                                    ]),
                                  ],
                                  const SizedBox(height: 18),
                                  const Divider(height: 1),
                                  const SizedBox(height: 12),
                                  if (grandEcran)
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Material(
                                            type: MaterialType.transparency,
                                            child: SwitchListTile(
                                              contentPadding: EdgeInsets.zero,
                                              title: const Text(
                                                'Suivre l’objectif et notifier',
                                              ),
                                              subtitle: _suiviInconnu
                                                  ? const Text(
                                                      'Valeur non enregistrée : choisissez le suivi.',
                                                    )
                                                  : null,
                                              value: _suivre,
                                              onChanged:
                                                  _formulaireVerrouille ||
                                                      _chargement
                                                  ? null
                                                  : (value) => setState(() {
                                                      _marquerFormulaireModifie();
                                                      _suivre = value;
                                                      _suiviInconnu = false;
                                                    }),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 20),
                                        SizedBox(
                                          width: 280,
                                          child: FilledButton(
                                            style: FilledButton.styleFrom(
                                              backgroundColor: bleuNuit,
                                              foregroundColor: Colors.white,
                                            ),
                                            onPressed:
                                                _chargement ||
                                                    _formulaireVerrouille
                                                ? null
                                                : _lancerSimulation,
                                            child:
                                                _chargement && !_calculEnCours
                                                ? const CircularProgressIndicator()
                                                : const Text(
                                                    'LANCER LA SIMULATION',
                                                  ),
                                          ),
                                        ),
                                      ],
                                    )
                                  else ...[
                                    Material(
                                      type: MaterialType.transparency,
                                      child: SwitchListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: const Text(
                                          'Suivre l’objectif et notifier',
                                        ),
                                        subtitle: _suiviInconnu
                                            ? const Text(
                                                'Valeur non enregistrée : choisissez le suivi.',
                                              )
                                            : null,
                                        value: _suivre,
                                        onChanged:
                                            _formulaireVerrouille || _chargement
                                            ? null
                                            : (value) => setState(() {
                                                _marquerFormulaireModifie();
                                                _suivre = value;
                                                _suiviInconnu = false;
                                              }),
                                      ),
                                    ),
                                    SizedBox(
                                      width: double.infinity,
                                      child: FilledButton(
                                        style: FilledButton.styleFrom(
                                          backgroundColor: bleuNuit,
                                          foregroundColor: Colors.white,
                                        ),
                                        onPressed:
                                            _chargement || _formulaireVerrouille
                                            ? null
                                            : _lancerSimulation,
                                        child: _chargement && !_calculEnCours
                                            ? const CircularProgressIndicator()
                                            : const Text(
                                                'LANCER LA SIMULATION',
                                              ),
                                      ),
                                    ),
                                  ],
                                  if (_calculEnCours) ...[
                                    const SizedBox(height: 8),
                                    Row(
                                      children: [
                                        Expanded(
                                          child: LinearProgressIndicator(
                                            value: _progressionCalcul,
                                          ),
                                        ),
                                        if (_progressionCalcul != null) ...[
                                          const SizedBox(width: 8),
                                          Text(
                                            '${(_progressionCalcul! * 100).round()} %',
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          if (_erreur != null)
                            Card(
                              color: Colors.red.shade50,
                              child: Padding(
                                padding: const EdgeInsets.all(12),
                                child: Text(_erreur!),
                              ),
                            ),
                          if (_formulaireModifie)
                            const Card(
                              child: Padding(
                                padding: EdgeInsets.all(12),
                                child: Text(
                                  'Relancez la simulation pour recalculer le rapport avant de l’enregistrer.',
                                ),
                              ),
                            ),
                          if (_lignes.isNotEmpty && !_formulaireModifie) ...[
                            const SizedBox(height: 12),
                            _rapport(),
                          ],
                          const SizedBox(height: 20),
                          Container(
                            key: _historiqueKey,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                if (grandEcran)
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${_afficherArchives ? 'ARCHIVES DES SIMULATIONS' : 'SIMULATIONS ENREGISTRÉES'} (${_simulationsAffichees.length})',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w900,
                                            color: bleuNuit,
                                            fontSize: 16,
                                          ),
                                        ),
                                      ),
                                      if (widget.administrateur)
                                        SizedBox(
                                          width: 260,
                                          child: FiltreGroupe(
                                            valeur: _groupeFiltreListe,
                                            onChanged: (v) => setState(
                                              () => _groupeFiltreListe = v,
                                            ),
                                          ),
                                        ),
                                      IconButton(
                                        tooltip: _afficherArchives
                                            ? 'Simulations actives'
                                            : 'Archives',
                                        onPressed: () => setState(
                                          () => _afficherArchives =
                                              !_afficherArchives,
                                        ),
                                        icon: Icon(
                                          _afficherArchives
                                              ? Icons.arrow_back
                                              : Icons.archive_outlined,
                                        ),
                                      ),
                                    ],
                                  )
                                else
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      Text(
                                        '${_afficherArchives ? 'ARCHIVES DES SIMULATIONS' : 'SIMULATIONS ENREGISTRÉES'} (${_simulationsAffichees.length})',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w900,
                                          color: bleuNuit,
                                          fontSize: 16,
                                        ),
                                      ),
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.end,
                                        children: [
                                          if (widget.administrateur)
                                            SizedBox(
                                              width: 260,
                                              child: FiltreGroupe(
                                                valeur: _groupeFiltreListe,
                                                onChanged: (v) => setState(
                                                  () => _groupeFiltreListe = v,
                                                ),
                                              ),
                                            ),
                                          IconButton(
                                            tooltip: _afficherArchives
                                                ? 'Simulations actives'
                                                : 'Archives',
                                            onPressed: () => setState(
                                              () => _afficherArchives =
                                                  !_afficherArchives,
                                            ),
                                            icon: Icon(
                                              _afficherArchives
                                                  ? Icons.arrow_back
                                                  : Icons.archive_outlined,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                if (_erreurHistorique != null)
                                  Text(
                                    'Historique indisponible : $_erreurHistorique',
                                    style: const TextStyle(color: Colors.red),
                                  ),
                                if (_simulationsAffichees.isEmpty &&
                                    _erreurHistorique == null)
                                  const Padding(
                                    padding: EdgeInsets.all(16),
                                    child: CadreListeVide(
                                      'Aucune simulation enregistrée.',
                                    ),
                                  )
                                else if (_simulationsAffichees.isNotEmpty)
                                  SizedBox(
                                    height: _simulationsAffichees.length > 5
                                        ? 360
                                        : null,
                                    child: Scrollbar(
                                      thumbVisibility:
                                          _simulationsAffichees.length > 5,
                                      child: ListView.builder(
                                        shrinkWrap:
                                            _simulationsAffichees.length <= 5,
                                        physics:
                                            _simulationsAffichees.length > 5
                                            ? const ClampingScrollPhysics()
                                            : const NeverScrollableScrollPhysics(),
                                        itemCount: _simulationsAffichees.length,
                                        itemBuilder: (context, index) {
                                          final simulation =
                                              _simulationsAffichees[index];
                                          final ouverte =
                                              _simulationSelectionneeId ==
                                              simulation['id'].toString();
                                          final date = lireHeureCameroun(
                                            simulation['created_at'],
                                          );
                                          final dateTexte = date == null
                                              ? 'Date inconnue'
                                              : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
                                          final statut =
                                              simulation['statut_calcul'];
                                          final archivee =
                                              simulation['archive_le'] != null;
                                          final statutTermine = const {
                                            'ECHOUEE',
                                            'REUSSIE',
                                            'REUSSIE_EN_RETARD',
                                          }.contains(statut);
                                          final archivePurgeable =
                                              _simulationArchiveePurgeable(
                                                simulation,
                                              );
                                          final libelleStatut =
                                              switch (statut) {
                                                'A_VENIR' => 'À venir',
                                                'EN_RETARD' => 'EN RETARD',
                                                'EN_COURS' => 'En cours',
                                                'ECHOUEE' => 'Échouée',
                                                'REUSSIE' => 'Réussie',
                                                'REUSSIE_EN_RETARD' =>
                                                  'Réussie mais en retard',
                                                'ANNULEE' => 'Annulée',
                                                _ => 'Statut indisponible',
                                              };
                                          final devises =
                                              (simulation['devises_achat']
                                                      as List?)
                                                  ?.whereType<String>()
                                                  .toSet() ??
                                              <String>{};
                                          if (devises.isEmpty &&
                                              simulation['criteres_selection']
                                                  is Map) {
                                            final devise =
                                                (simulation['criteres_selection']
                                                    as Map)['devise'];
                                            if (devise is String &&
                                                (devise == 'USD' ||
                                                    devise == 'FCFA')) {
                                              devises.add(devise);
                                            }
                                          }
                                          final achat = formaterTotalAchat(
                                            decimalEnMicros(
                                              '${simulation['cout_achat_usd'] ?? 0}',
                                            ),
                                            ((simulation['cout_achat_fcfa'] ??
                                                        simulation['cout_achat_total'] ??
                                                        0)
                                                    as num)
                                                .round(),
                                            inclureUsd: devises.contains('USD'),
                                            inclureFcfa: devises.contains(
                                              'FCFA',
                                            ),
                                          );
                                          final achatTexte =
                                              simulation['cout_achat_incomplet'] ==
                                                  true
                                              ? '$achat (incomplet : prix ou devise manquant)'
                                              : achat;
                                          Widget ligneInfo(
                                            String libelle,
                                            String valeur,
                                          ) => Padding(
                                            padding: const EdgeInsets.all(10),
                                            child: Text.rich(
                                              TextSpan(
                                                children: [
                                                  TextSpan(text: '$libelle\n'),
                                                  TextSpan(
                                                    text: valeur,
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: Color(0xFF0B1230),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              style: const TextStyle(
                                                fontSize: 13,
                                                color: Color(0xFF4B5563),
                                              ),
                                            ),
                                          );
                                          final groupeId =
                                              simulation['groupe_id'];
                                          final groupeLabel = groupeId == null
                                              ? null
                                              : _groupes
                                                    .where(
                                                      (g) =>
                                                          g['id'].toString() ==
                                                          groupeId.toString(),
                                                    )
                                                    .map(
                                                      (g) =>
                                                          g['label'].toString(),
                                                    )
                                                    .firstOrNull;
                                          final cible =
                                              simulation['montant_cible'];
                                          final realise =
                                              simulation['ca_realise'];
                                          final progression =
                                              cible is num &&
                                                  cible > 0 &&
                                                  realise is num
                                              ? realise / cible
                                              : null;
                                          final afficherBadgeAVenir =
                                              simulation['sans_commande'] ==
                                                  true
                                              ? statut == 'A_VENIR'
                                              : statut != 'EN_RETARD' &&
                                                    (progression == 0 ||
                                                        realise == 0);
                                          final texteStatut = libelleStatut;
                                          final couleurStatut =
                                              statut == 'EN_RETARD'
                                              ? Colors.red.shade700
                                              : statut == 'ECHOUEE'
                                              ? const Color(0xFFB91C1C)
                                              : statut == 'EN_COURS' ||
                                                    statut == 'REUSSIE' ||
                                                    statut ==
                                                        'REUSSIE_EN_RETARD'
                                              ? const Color(0xFF047857)
                                              : statut == 'ANNULEE'
                                              ? const Color(0xFF64748B)
                                              : const Color(0xFF2563EB);
                                          final fondStatut =
                                              statut == 'EN_RETARD' ||
                                                  statut == 'ECHOUEE'
                                              ? const Color(0xFFFEF2F2)
                                              : statut == 'EN_COURS' ||
                                                    statut == 'REUSSIE' ||
                                                    statut ==
                                                        'REUSSIE_EN_RETARD'
                                              ? const Color(0xFFECFDF5)
                                              : statut == 'ANNULEE'
                                              ? const Color(0xFFF1F5F9)
                                              : const Color(0xFFEFF6FF);
                                          final verrouillee =
                                              simulation['verrouillee'] == true;
                                          final couleurProgression =
                                              _couleurProgressionSimulation(
                                                simulation,
                                                heureCameroun(DateTime.now()),
                                              );
                                          return Container(
                                            margin: const EdgeInsets.only(
                                              top: 10,
                                            ),
                                            padding: const EdgeInsets.all(16),
                                            decoration: BoxDecoration(
                                              color: Colors.white,
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                              border: Border.all(
                                                color: const Color(0xFFE2E8F0),
                                              ),
                                              boxShadow: const [
                                                BoxShadow(
                                                  color: Color(0x0A0F172A),
                                                  blurRadius: 12,
                                                  offset: Offset(0, 3),
                                                ),
                                              ],
                                            ),
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Expanded(
                                                      child: Wrap(
                                                        spacing: 6,
                                                        runSpacing: 4,
                                                        crossAxisAlignment:
                                                            WrapCrossAlignment
                                                                .center,
                                                        children: [
                                                          Text(
                                                            'Simulation n° ${simulation['numero']}',
                                                            style:
                                                                const TextStyle(
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                  color: Color(
                                                                    0xFF0B1230,
                                                                  ),
                                                                  fontSize: 16,
                                                                ),
                                                          ),
                                                          Container(
                                                            padding:
                                                                const EdgeInsets.symmetric(
                                                                  horizontal: 9,
                                                                  vertical: 4,
                                                                ),
                                                            decoration:
                                                                BoxDecoration(
                                                                  color:
                                                                      fondStatut,
                                                                  borderRadius:
                                                                      BorderRadius.circular(
                                                                        20,
                                                                      ),
                                                                ),
                                                            child: Text(
                                                              texteStatut,
                                                              style: TextStyle(
                                                                color:
                                                                    couleurStatut,
                                                                fontSize: 12,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w700,
                                                              ),
                                                            ),
                                                          ),
                                                          if (afficherBadgeAVenir &&
                                                              statut !=
                                                                  'A_VENIR')
                                                            Container(
                                                              padding:
                                                                  const EdgeInsets.symmetric(
                                                                    horizontal:
                                                                        8,
                                                                    vertical: 3,
                                                                  ),
                                                              decoration: BoxDecoration(
                                                                color:
                                                                    const Color(
                                                                      0xFFE7EFFA,
                                                                    ),
                                                                borderRadius:
                                                                    BorderRadius.circular(
                                                                      12,
                                                                    ),
                                                              ),
                                                              child: const Text(
                                                                'À venir',
                                                                style: TextStyle(
                                                                  color: Color(
                                                                    0xFF4168A9,
                                                                  ),
                                                                  fontSize: 12,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w600,
                                                                ),
                                                              ),
                                                            ),
                                                          Text(
                                                            '· $dateTexte',
                                                            style:
                                                                const TextStyle(
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                  color: Color(
                                                                    0xFF0B1230,
                                                                  ),
                                                                  fontSize: 16,
                                                                ),
                                                          ),
                                                          Container(
                                                            padding:
                                                                const EdgeInsets.symmetric(
                                                                  horizontal:
                                                                      10,
                                                                  vertical: 6,
                                                                ),
                                                            decoration: BoxDecoration(
                                                              color:
                                                                  const Color(
                                                                    0xFFF1F5F9,
                                                                  ),
                                                              borderRadius:
                                                                  BorderRadius.circular(
                                                                    8,
                                                                  ),
                                                            ),
                                                            child: Text(
                                                              '${simulation['debut']} → ${simulation['fin']}',
                                                              style: const TextStyle(
                                                                color: Color(
                                                                  0xFF475569,
                                                                ),
                                                                fontSize: 12,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                    IconButton(
                                                      tooltip: ouverte
                                                          ? 'Fermer le résultat'
                                                          : 'Voir le résultat',
                                                      onPressed:
                                                          _chargement ||
                                                              _ouvertureSimulationEnCours ||
                                                              (_simulationSelectionneeId !=
                                                                      null &&
                                                                  !ouverte)
                                                          ? null
                                                          : () =>
                                                                _basculerSimulation(
                                                                  simulation,
                                                                ),
                                                      icon: Icon(
                                                        ouverte
                                                            ? Icons.visibility
                                                            : Icons
                                                                  .visibility_outlined,
                                                      ),
                                                    ),
                                                    if (!widget
                                                            .administrateur &&
                                                        !archivee)
                                                      IconButton(
                                                        tooltip: verrouillee
                                                            ? 'Simulation verrouillée'
                                                            : 'Modifier',
                                                        onPressed:
                                                            verrouillee ||
                                                                _chargement ||
                                                                _ouvertureSimulationEnCours ||
                                                                ouverte ||
                                                                _simulationSelectionneeId !=
                                                                    null
                                                            ? null
                                                            : () =>
                                                                  _basculerSimulation(
                                                                    simulation,
                                                                  ),
                                                        icon: const Icon(
                                                          Icons.edit_outlined,
                                                        ),
                                                      ),
                                                    if (archivee)
                                                      IconButton(
                                                        tooltip:
                                                            archivePurgeable
                                                            ? 'Supprimer l’archive'
                                                            : 'Suppression disponible après un an',
                                                        onPressed:
                                                            archivePurgeable
                                                            ? () =>
                                                                  _supprimerSimulationArchivee(
                                                                    simulation,
                                                                  )
                                                            : null,
                                                        icon: Icon(
                                                          Icons.delete_outline,
                                                          color:
                                                              archivePurgeable
                                                              ? Colors.red
                                                              : Colors.grey,
                                                        ),
                                                      )
                                                    else if (statutTermine)
                                                      IconButton(
                                                        tooltip: 'Archiver',
                                                        onPressed: () =>
                                                            _archiverSimulation(
                                                              simulation,
                                                            ),
                                                        icon: const Icon(
                                                          Icons
                                                              .archive_outlined,
                                                        ),
                                                      )
                                                    else if (!widget
                                                        .administrateur)
                                                      IconButton(
                                                        tooltip: verrouillee
                                                            ? 'Simulation verrouillée'
                                                            : 'Supprimer',
                                                        onPressed: verrouillee
                                                            ? null
                                                            : () =>
                                                                  _supprimerSimulation(
                                                                    simulation,
                                                                  ),
                                                        icon: Icon(
                                                          Icons.delete_outline,
                                                          color: verrouillee
                                                              ? Colors.grey
                                                              : Colors.red,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                Row(
                                                  mainAxisAlignment:
                                                      MainAxisAlignment.end,
                                                  children: [
                                                    if (!archivee &&
                                                        !widget
                                                            .administrateur &&
                                                        statut == 'ANNULEE')
                                                      IconButton(
                                                        tooltip: 'Re-simuler',
                                                        onPressed: () =>
                                                            _resimulerSimulation(
                                                              simulation,
                                                            ),
                                                        icon: const Icon(
                                                          Icons.restart_alt,
                                                        ),
                                                      ),
                                                    if (!archivee &&
                                                        !widget
                                                            .administrateur &&
                                                        (statut == 'ECHOUEE' ||
                                                            statut ==
                                                                'REUSSIE' ||
                                                            statut ==
                                                                'REUSSIE_EN_RETARD'))
                                                      IconButton(
                                                        tooltip:
                                                            'Relancer la simulation',
                                                        onPressed: () =>
                                                            _relancerSimulation(
                                                              simulation,
                                                            ),
                                                        icon: const Icon(
                                                          Icons.restart_alt,
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                const SizedBox(height: 8),
                                                Container(
                                                  width: double.infinity,
                                                  decoration: BoxDecoration(
                                                    color: const Color(
                                                      0xFFF8FAFC,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          8,
                                                        ),
                                                  ),
                                                  child: LayoutBuilder(
                                                    builder: (context, contraintes) {
                                                      final colonnes =
                                                          contraintes
                                                                  .maxWidth >=
                                                              900
                                                          ? 5
                                                          : 1;
                                                      final largeur =
                                                          contraintes.maxWidth /
                                                          colonnes;
                                                      return Wrap(
                                                        children: [
                                                          SizedBox(
                                                            width: largeur,
                                                            child: ligneInfo(
                                                              'Groupe',
                                                              groupeLabel ??
                                                                  (groupeId ==
                                                                          null
                                                                      ? 'Non attribué'
                                                                      : 'Indisponible'),
                                                            ),
                                                          ),
                                                          SizedBox(
                                                            width: largeur,
                                                            child: ligneInfo(
                                                              'Objectif',
                                                              _montantFcfa(
                                                                cible,
                                                              ),
                                                            ),
                                                          ),
                                                          SizedBox(
                                                            width: largeur,
                                                            child: ligneInfo(
                                                              'Atteint',
                                                              _montantFcfa(
                                                                realise,
                                                              ),
                                                            ),
                                                          ),
                                                          SizedBox(
                                                            width: largeur,
                                                            child: ligneInfo(
                                                              'Total coût d’achat',
                                                              achatTexte,
                                                            ),
                                                          ),
                                                          SizedBox(
                                                            width: largeur,
                                                            child: ligneInfo(
                                                              'Revenu prévu',
                                                              _montantFcfa(
                                                                simulation['revenu_prevu_total'],
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      );
                                                    },
                                                  ),
                                                ),
                                                const SizedBox(height: 12),
                                                Align(
                                                  alignment:
                                                      Alignment.centerRight,
                                                  child: Text(
                                                    progression == null
                                                        ? '—'
                                                        : '${(progression * 100).round()} %',
                                                    style: const TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: Color(0xFF0B1230),
                                                    ),
                                                  ),
                                                ),
                                                const SizedBox(height: 4),
                                                ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  child:
                                                      LinearProgressIndicator(
                                                        value:
                                                            progression?.clamp(
                                                              0.0,
                                                              1.0,
                                                            ) ??
                                                            0,
                                                        minHeight: 8,
                                                        color:
                                                            couleurProgression,
                                                        backgroundColor:
                                                            const Color(
                                                              0xFFE5E7EB,
                                                            ),
                                                      ),
                                                ),
                                                const SizedBox(height: 6),
                                                Text(
                                                  progression == null
                                                      ? 'Progression indisponible'
                                                      : 'Progression : ${(progression * 100).round()} % (${_montantFcfa(realise)} / ${_montantFcfa(cible)})',
                                                  style: const TextStyle(
                                                    color: Color(0xFF64748B),
                                                    fontSize: 12,
                                                  ),
                                                ),
                                                if (simulation['bon_commande_cree'] ==
                                                    true)
                                                  const Padding(
                                                    padding: EdgeInsets.only(
                                                      top: 2,
                                                    ),
                                                    child: Text(
                                                      'Bon créé · modifiable jusqu’au paiement complet',
                                                      style: TextStyle(
                                                        fontSize: 13,
                                                        fontStyle:
                                                            FontStyle.italic,
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        );
      },
    );
  }

  Widget _rapport() {
    final ambitieux = _caMoisPrecedent > 0 && _variationVsMois >= 20;
    final jours = _fin.add(const Duration(days: 1)).difference(_debut).inDays;
    final parJour = jours <= 0 ? 0 : _revenuPrevuTotal / jours;
    final produitsSimulation = {
      for (final ligne in _lignes) ligne.produit.code: ligne.produit,
    };
    final quantitesParCode =
        <String, ({Map<String, dynamic> ligne, int commandee, int recue})>{};
    for (final ligne in _lignesBonSimulation) {
      final code = ligne['code'].toString();
      final precedente = quantitesParCode[code];
      quantitesParCode[code] = (
        ligne: precedente?.ligne ?? ligne,
        commandee:
            (precedente?.commandee ?? 0) +
            (ligne['qte_commandee'] as num).toInt(),
        recue: (precedente?.recue ?? 0) + (ligne['qte_recue'] as num).toInt(),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'RAPPORT DE SIMULATION',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: bleuNuit,
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Partager la simulation',
                      icon: const Icon(Icons.share),
                      onPressed: _chargement ? null : _partagerSimulation,
                    ),
                  ],
                ),
                if (_formulaireVerrouille)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Cette simulation est verrouillée car tous ses bons sont payés.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                const SizedBox(height: 12),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _indicateur('Objectif', '$_cible FCFA'),
                    _indicateur('Du', _dateTexte(_debut)),
                    _indicateur('Au', _dateTexte(_fin)),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _simulationVerrouillee
                        ? 'Les prévisions suivent les quantités du bon et le stock enregistré dans le rapport.'
                        : 'Le chiffre d’affaires cible est réparti aussi également que possible entre les articles.',
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _indicateur('À vendre', '$_quantiteTotale articles'),
                    _indicateur(
                      'Coût d’achat total',
                      totalAchatAffiche(_lignes),
                    ),
                    _indicateur('Revenu prévu', '$_revenuPrevuTotal FCFA'),
                    _indicateur(
                      'Par jour',
                      '${parJour.toStringAsFixed(0)} FCFA',
                    ),
                    _indicateur('À commander', '$_aCommander articles'),
                  ],
                ),
                if (_caMoisPrecedent > 0)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      '${_variationVsMois >= 0 ? '+' : ''}${_variationVsMois.toStringAsFixed(1)} % vs mois précédent'
                      '${ambitieux ? ' · Objectif ambitieux, prévoir une promotion.' : ''}',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: ambitieux ? Colors.deepOrange : bleuNuit,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        TextField(
          controller: _rechercheRapportCtrl,
          onChanged: (valeur) => setState(() => _rechercheRapport = valeur),
          decoration: InputDecoration(
            labelText: 'Rechercher un article ou un code-barres',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: scannerCodeBarresDisponible
                ? IconButton(
                    tooltip: 'Scanner un code-barres',
                    onPressed: () async {
                      final produit = await scannerArticleCatalogue(
                        context,
                        Donnees.produits,
                      );
                      if (produit == null || !mounted) return;
                      setState(() {
                        _rechercheRapport = produit.code;
                        _rechercheRapportCtrl.text = produit.code;
                      });
                    },
                    icon: const Icon(Icons.qr_code_scanner),
                  )
                : null,
          ),
        ),
        if (_bonSimulation != null)
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'Quantités commandées par photo',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                for (final entree in quantitesParCode.entries)
                  ListTile(
                    leading: ArticleImage(
                      chemin:
                          produitsSimulation[entree.key]?.imageUrl ??
                          entree.value.ligne['photo_commande_url']?.toString(),
                      code: entree.key,
                      taille: 48,
                      conserverPhotoHistorique: true,
                    ),
                    title: Text(
                      '${produitsSimulation[entree.key]?.nom ?? entree.value.ligne['produit']} · ${entree.key}',
                    ),
                    subtitle: Text(
                      'Commandé : ${entree.value.commandee} · Reçu : ${entree.value.recue}',
                    ),
                  ),
                if (_bonSimulation!['statut'] != 'RECUE' &&
                    !_formulaireVerrouille)
                  TextButton.icon(
                    onPressed: _chargement
                        ? null
                        : _modifierQuantitesBonSimulation,
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('MODIFIER LES QUANTITÉS PAR PHOTO'),
                  ),
              ],
            ),
          ),
        for (final groupe in grouperSimulation(
          _lignes
              .where(
                (ligne) => correspondRechercheArticle(
                  '${ligne.produit.nom} ${ligne.produit.code}',
                  _rechercheRapport,
                ),
              )
              .toList(),
        ))
          Card(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    'Fournisseur : ${groupe.nom}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('Image')),
                      DataColumn(label: Text('Produit')),
                      DataColumn(label: Text('Code-barres')),
                      DataColumn(label: Text('Part cible (FCFA)')),
                      DataColumn(
                        label: Text('Achat / unité (devise fournisseur)'),
                      ),
                      DataColumn(label: Text('Vente / unité (FCFA)')),
                      DataColumn(label: Text('Coût total')),
                      DataColumn(label: Text('Revenu prévu (FCFA)')),
                      DataColumn(label: Text('À vendre')),
                      DataColumn(label: Text('/ semaine')),
                      DataColumn(label: Text('Stock')),
                      DataColumn(label: Text('À commander')),
                      DataColumn(label: Text('')),
                    ],
                    rows: groupe.lignes
                        .map(
                          (ligne) => DataRow(
                            cells: [
                              DataCell(
                                Tooltip(
                                  message:
                                      'Choisir une autre photo dans la galerie de cet article',
                                  child: ArticleImage(
                                    chemin: _photoRapportSimulation(ligne),
                                    code: ligne.produit.code,
                                    taille: 42,
                                    conserverPhotoHistorique: true,
                                    onTap: _formulaireVerrouille || _chargement
                                        ? null
                                        : () => _choisirPhotoLigneSimulation(
                                            ligne,
                                          ),
                                  ),
                                ),
                              ),
                              DataCell(Text(ligne.produit.nom)),
                              DataCell(Text(ligne.produit.code)),
                              DataCell(Text('${ligne.partCible}')),
                              DataCell(Text(ligne.achatAffiche)),
                              DataCell(Text('${ligne.produit.prixVente}')),
                              DataCell(Text(ligne.coutAchatAffiche)),
                              DataCell(Text('${ligne.revenuPrevu}')),
                              DataCell(Text('${ligne.quantite}')),
                              DataCell(Text('${ligne.parSemaineArrondi}')),
                              DataCell(Text('${ligne.produit.stock}')),
                              DataCell(
                                Text(
                                  '${ligne.aCommander}',
                                  style: const TextStyle(
                                    color: rougeC,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              DataCell(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip:
                                          'Modifier les prix et la quantité à commander',
                                      onPressed:
                                          _chargement || _formulaireVerrouille
                                          ? null
                                          : () =>
                                                _modifierLigneSimulation(ligne),
                                      icon: const Icon(Icons.edit_outlined),
                                    ),
                                    IconButton(
                                      tooltip: 'Remplacer cet article',
                                      onPressed:
                                          _chargement || _formulaireVerrouille
                                          ? null
                                          : () => _remplacerLigneRapport(ligne),
                                      icon: const Icon(Icons.swap_horiz),
                                    ),
                                    IconButton(
                                      tooltip: 'Supprimer cet article',
                                      onPressed:
                                          _chargement || _formulaireVerrouille
                                          ? null
                                          : () => _supprimerLigneRapport(ligne),
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              children: [
                if (ambitieux)
                  const ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.lightbulb, color: Colors.orange),
                    title: Text(
                      'L’objectif dépasse nettement les ventes habituelles.',
                    ),
                    subtitle: Text('Pensez à planifier une promotion.'),
                  ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Suivre l’objectif et me notifier'),
                  subtitle: _suiviInconnu
                      ? const Text(
                          'Valeur non enregistrée : choisissez le suivi.',
                        )
                      : null,
                  value: _suivre,
                  onChanged: _formulaireVerrouille || _chargement
                      ? null
                      : (value) => setState(() {
                          _marquerFormulaireModifie();
                          _suivre = value;
                          _suiviInconnu = false;
                        }),
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () => _exporterRapport(pdf: true),
                      icon: const Icon(Icons.picture_as_pdf),
                      label: const Text('EXPORTER PDF'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _exporterRapport(pdf: false),
                      icon: const Icon(Icons.table_chart_outlined),
                      label: const Text('EXPORTER EXCEL'),
                    ),
                    FilledButton.icon(
                      onPressed: _chargement || _formulaireVerrouille
                          ? null
                          : _enregistrerSimulation,
                      icon: const Icon(Icons.save_outlined),
                      label: Text(
                        _simulationSelectionneeId == null
                            ? 'ENREGISTRER LA SIMULATION'
                            : 'ENREGISTRER LES MODIFICATIONS',
                      ),
                    ),
                    FilledButton.icon(
                      onPressed:
                          _chargement ||
                              _simulationSelectionneeId == null ||
                              _simulationVerrouillee ||
                              _rapportModifie ||
                              _formulaireVerrouille ||
                              _aCommander == 0
                          ? null
                          : _creerBonCommande,
                      icon: const Icon(Icons.shopping_cart),
                      label: Text(
                        _simulationVerrouillee
                            ? 'BON FOURNISSEUR DÉJÀ CRÉÉ'
                            : 'CRÉER LE BON FOURNISSEUR',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _indicateur(String titre, String valeur) => Container(
    width: 170,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFFF0ECFF),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      children: [
        Text(titre, textAlign: TextAlign.center),
        const SizedBox(height: 4),
        Text(
          valeur,
          textAlign: TextAlign.center,
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
      ],
    ),
  );
}
