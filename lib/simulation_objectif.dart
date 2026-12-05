import 'dart:async';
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
import 'article_image.dart';
import 'commandes_fournisseur.dart';
import 'montants.dart';
import 'notification_service.dart';
import 'rapport_simulation_export.dart';
import 'supabase_service.dart';

Future<void> synchroniserObjectifEtNotifier() async {
  final objectifs = await Supa.getObjectifsActifs();
  if (objectifs.isEmpty) return;
  final ventes = await Supa.getVentes();
  Donnees.ventesJour = ventes;
  for (final objectif in objectifs) {
    await _evaluerNotificationsObjectif(objectif, ventes);
  }
}

Future<void> _evaluerNotificationsObjectif(
  Map<String, dynamic> objectif,
  List<Map<String, dynamic>> ventes,
) async {
  final debut = _dateLocale(objectif['debut']);
  final fin = _dateLocale(objectif['fin']);
  final aujourdhui = _dateLocale(DateTime.now());
  final cible = (objectif['montant_cible'] as num).toInt();
  final actuel = _chiffreAffaires(ventes, debut, fin);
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
        titre: 'Suivi de l’objectif',
        message: message,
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

int _chiffreAffaires(
  List<Map<String, dynamic>> ventes,
  DateTime debut,
  DateTime fin,
) {
  return ventes
      .where((vente) {
        final date = DateTime.tryParse(vente['created_at']?.toString() ?? '');
        return date != null &&
            !date.toLocal().isBefore(debut) &&
            date.toLocal().isBefore(fin.add(const Duration(days: 1))) &&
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
    final date = DateTime.tryParse(vente['created_at']?.toString() ?? '');
    if (date == null ||
        date.toLocal().isBefore(debut) ||
        !date.toLocal().isBefore(fin.add(const Duration(days: 1)))) {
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
  const SimulationObjectifPage({super.key, this.simulationInitialeId});

  final String? simulationInitialeId;

  @override
  State<SimulationObjectifPage> createState() => _SimulationObjectifPageState();
}

class _SimulationObjectifPageState extends State<SimulationObjectifPage> {
  final _montantCtrl = TextEditingController();
  final _prixMinCtrl = TextEditingController();
  final _prixMaxCtrl = TextEditingController();
  final _nombreArticlesCtrl = TextEditingController();
  final _defilement = ScrollController();
  DateTime _debut = _dateLocale(DateTime.now());
  DateTime _fin = _dateLocale(DateTime.now().add(const Duration(days: 30)));
  String _frequence = 'QUOTIDIENNE';
  bool _suivre = true;
  String? _fournisseurSimulationId;
  List<Map<String, dynamic>> _fournisseursSimulation = [];
  bool _chargement = false;
  bool _initialisation = true;
  List<LigneRapportSimulation> _lignes = [];
  List<Map<String, dynamic>> _simulations = [];
  String? _simulationSelectionneeId;
  bool _ouvertureSimulationEnCours = false;
  bool _rapportModifie = false;
  bool _structureModifiee = false;
  bool _lignesModifiees = false;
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
  String? _versionSimulation;
  String? _bonId;
  String? _versionBon;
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
      (_verrouillageEffectif ?? _simulationVerrouillee);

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
    _debut = _dateLocale(DateTime.now());
    _fin = _dateLocale(DateTime.now().add(const Duration(days: 30)));
    _frequence = 'QUOTIDIENNE';
    _suivre = true;
    _fournisseurSimulationId = null;
    _lignes = [];
    _simulationSelectionneeId = null;
    _rapportModifie = false;
    _structureModifiee = false;
    _lignesModifiees = false;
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

  List<LigneRapportSimulation> _calculerLignes(
    int cible,
    DateTime debut,
    DateTime fin,
    Map<String, Map<String, dynamic>> fournisseurs,
    String? tauxUsd,
    Map<String, dynamic> criteres,
  ) {
    final produitsActifs = Donnees.produits
        .where((p) => _articleEligible(p, fournisseurs, criteres))
        .toList();
    if (produitsActifs.isEmpty) {
      throw StateError(
        criteres['fournisseur_id'] == null
            ? 'Aucun article actif à inclure dans la simulation.'
            : 'Aucun article admissible pour ce fournisseur et ces prix. Les articles sans prix USD sont exclus des filtres USD.',
      );
    }
    final nombre = criteres['nombre'] as int?;
    if (nombre != null) {
      if (nombre > produitsActifs.length) {
        throw StateError(
          'Seulement ${produitsActifs.length} références admissibles pour $nombre demandées. Les articles sans prix USD sont exclus des filtres USD.',
        );
      }
      produitsActifs.shuffle();
      produitsActifs.removeRange(nombre, produitsActifs.length);
    }

    final jours = fin.add(const Duration(days: 1)).difference(debut).inDays;
    if (jours <= 0) {
      throw StateError('La période de simulation est invalide.');
    }
    final semaines = jours / 7;
    final lignes = <LigneRapportSimulation>[];
    for (var index = 0; index < produitsActifs.length; index++) {
      final catalogue = produitsActifs[index];
      final stockRecu = _stocksRecus[catalogue.code];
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
    }
    return lignes;
  }

  void _calculerCaMoisPrecedent(List<Map<String, dynamic>> ventes) {
    final now = DateTime.now();
    final debut = DateTime(now.year, now.month - 1, 1);
    final fin = DateTime(now.year, now.month, 1);
    _caMoisPrecedent = ventes
        .where((vente) {
          if (vente['is_delivery_fee'] == true) return false;
          final date = DateTime.tryParse(vente['created_at']?.toString() ?? '');
          return date != null &&
              !date.toLocal().isBefore(debut) &&
              date.toLocal().isBefore(fin);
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
      _erreur = null;
    });
    try {
      final criteres = _lireCriteres();
      final ventes = Donnees.ventesJour;
      final fournisseurs = await Supa.getFournisseursArticlesSimulation();
      final taux = fournisseurs.any((f) => f['localisation'] == 'ETRANGER')
          ? await Supa.getTauxChangeUsd()
          : null;
      final lignes = _calculerLignes(
        cible,
        _debut,
        _fin,
        {
          for (final fournisseur in fournisseurs)
            fournisseur['code'].toString(): fournisseur,
        },
        taux,
        criteres,
      );
      _calculerCaMoisPrecedent(ventes);
      if (!mounted) return;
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
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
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

  Future<void> _enregistrerSimulation() async {
    if (_lignes.isEmpty ||
        _chargement ||
        _formulaireModifie ||
        _formulaireVerrouille)
      return;
    final simulationId = _simulationSelectionneeId;
    setState(() {
      _chargement = true;
      _erreur = null;
    });

    Object? erreurObjectif;
    try {
      if (simulationId == null) {
        var objectifId = _objectifSimulationId;
        if (objectifId == null) {
          try {
            final objectif = await Supa.creerObjectifCa(
              montant: _cible,
              debut: _debut,
              fin: _fin,
              frequence: _frequence,
              suivre: _suivre,
            );
            objectifId = objectif['id'].toString();
            await _evaluerNotificationsObjectif(objectif, Donnees.ventesJour);
          } catch (error) {
            erreurObjectif = error;
          }
        }

        await Supa.enregistrerSimulationObjectif(
          objectifId: objectifId,
          montant: _cible,
          debut: _debut,
          fin: _fin,
          coutAchatTotal: _coutAchatTotal,
          revenuPrevuTotal: _revenuPrevuTotal,
          quantiteTotale: _quantiteTotale,
          lignes: _lignesEnregistrees(),
          criteres: _criteresRapport,
        );
      } else {
        if (_recalculFormulaire) {
          final version = _versionSimulation;
          final criteres = _criteresRapport;
          if (version == null || criteres == null) {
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

      List<Map<String, dynamic>>? simulations;
      Object? erreurChargement;
      try {
        simulations = await Supa.getSimulationsObjectif();
      } catch (error) {
        erreurChargement = error;
      }
      if (!mounted) return;
      setState(() {
        _reinitialiserFormulaire();
        _chargement = false;
        if (simulations != null) _simulations = simulations;
        _erreurHistorique = erreurChargement?.toString();
      });

      final message = erreurChargement != null
          ? 'Simulation enregistrée, mais l’historique n’a pas pu être actualisé : $erreurChargement'
          : erreurObjectif != null
          ? 'Simulation enregistrée, mais le suivi de l’objectif a échoué : $erreurObjectif'
          : 'Simulation enregistrée.';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: erreurChargement == null && erreurObjectif == null
              ? vertC
              : null,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() => _chargement = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer la simulation : ${texteErreur(error)}',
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
    final demain = _dateLocale(DateTime.now()).add(const Duration(days: 1));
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
        _formulaireModifie = false;
        _recalculFormulaire = false;
        _criteresRapport = criteres;
        _objectifSimulationId = actuelle['objectif_id']?.toString();
        _simulationVerrouillee = actuelle['bon_commande_cree'] == true;
        _bonId = edition['bon_id']?.toString();
        _versionBon = edition['bon_version']?.toString();
        _versionSimulation = edition['version'].toString();
        _stocksRecus = stocks is Map
            ? {
                for (final entry in stocks.entries)
                  if (entry.value is num)
                    entry.key.toString(): (entry.value as num).toInt(),
              }
            : {};
        _verrouillageEffectif = _bonId == null
            ? (simulation['verrouillee'] as bool? ?? _simulationVerrouillee)
            : edition['bon_payee'] == true ||
                  edition['bon_verrouillage_anticipe'] == true;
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

  Future<void> _basculerSimulation(Map<String, dynamic> simulation) async {
    final autre = _simulationSelectionneeId != simulation['id'].toString();
    if (autre && !_rapportModifie) {
      await _ouvrirSimulation(simulation);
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
      await _ouvrirSimulation(simulation);
    } else {
      setState(_reinitialiserFormulaire);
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
    if (_simulationVerrouillee || _chargement) return;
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
      _lignes = [
        for (var i = 0; i < restantes.length; i++)
          _avecPartCible(
            restantes[i],
            cible ~/ restantes.length + (i < cible % restantes.length ? 1 : 0),
          ),
      ];
      _rapportModifie = true;
      _structureModifiee = true;
      _lignesModifiees = true;
    });
  }

  Future<void> _remplacerLigneRapport(LigneRapportSimulation ligne) async {
    if (_simulationVerrouillee || _chargement) return;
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
                for (final p in choix)
                  ListTile(
                    title: Text(p.nom),
                    subtitle: Text(p.code),
                    onTap: () => Navigator.pop(dialogContext, p),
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

  Future<void> _modifierLigneSimulation(LigneRapportSimulation ligne) async {
    if (_simulationVerrouillee) return;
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
    final quantite = ligne.partCible == 0
        ? 0
        : (ligne.partCible / prixVente).ceil();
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
          partCible: ligne.partCible,
          quantite: quantite,
          parSemaine: jours <= 0 ? 0 : quantite * 7 / jours,
          aCommander: aCommander,
        );
      }
    });
  }

  Future<void> _supprimerSimulation(Map<String, dynamic> simulation) async {
    if (simulation['bon_commande_cree'] == true) return;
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
    final premiereDate = _dateLocale(DateTime.now());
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
      final chemin = ligne.produit.imageUrl?.trim();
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
    if (simulationId == null || _simulationVerrouillee || _rapportModifie) {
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
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('SIMULATION D’OBJECTIF'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      body: _initialisation
          ? const Center(child: CircularProgressIndicator())
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 900),
                child: ListView(
                  controller: _defilement,
                  padding: const EdgeInsets.all(16),
                  children: [
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Objectif de chiffre d’affaires',
                              style: TextStyle(fontWeight: FontWeight.w900),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              controller: _montantCtrl,
                              enabled: !_formulaireVerrouille && !_chargement,
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Montant visé (FCFA)',
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) =>
                                  setState(_marquerFormulaireModifie),
                            ),
                            const SizedBox(height: 14),
                            ListTile(
                              enabled: !_formulaireVerrouille && !_chargement,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.calendar_month),
                              title: const Text('Début de période'),
                              subtitle: Text(_dateTexte(_debut)),
                              onTap: _formulaireVerrouille || _chargement
                                  ? null
                                  : () => _choisirDate(debut: true),
                            ),
                            ListTile(
                              enabled: !_formulaireVerrouille && !_chargement,
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.event),
                              title: const Text('Fin de période'),
                              subtitle: Text(_dateTexte(_fin)),
                              onTap: _formulaireVerrouille || _chargement
                                  ? null
                                  : () => _choisirDate(debut: false),
                            ),
                            DropdownButtonFormField<String?>(
                              key: ValueKey(_fournisseurSimulationId),
                              initialValue: _fournisseurSimulationId,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Fournisseur',
                                suffixIcon: IconButton(
                                  tooltip: 'Filtres facultatifs',
                                  onPressed: () => setState(
                                    () => _filtresVisibles = !_filtresVisibles,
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
                                    value: f['fournisseur_id'].toString(),
                                    child: Text(
                                      '${f['fournisseur_nom']} · ${f['localisation'] == 'CAMEROUN'
                                          ? 'FCFA'
                                          : f['localisation'] == 'ETRANGER'
                                          ? 'USD'
                                          : 'devise inconnue'}',
                                    ),
                                  ),
                              ],
                              onChanged: _formulaireVerrouille || _chargement
                                  ? null
                                  : (value) => setState(() {
                                      _marquerFormulaireModifie();
                                      _fournisseurSimulationId = value;
                                      _prixMinCtrl.clear();
                                      _prixMaxCtrl.clear();
                                    }),
                            ),
                            if (_criteresInconnus)
                              const Text(
                                'Les anciens critères de sélection n’ont pas été enregistrés.',
                              ),
                            if (_filtresVisibles) ...[
                              if (_fournisseursSimulation.any(
                                (f) =>
                                    f['fournisseur_id']?.toString() ==
                                        _fournisseurSimulationId &&
                                    f['localisation'] == 'ETRANGER',
                              ))
                                const Text(
                                  'Les filtres USD excluent les articles sans prix d’achat USD.',
                                ),
                              TextField(
                                controller: _prixMinCtrl,
                                enabled: !_formulaireVerrouille && !_chargement,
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
                                ),
                              ),
                              TextField(
                                controller: _prixMaxCtrl,
                                enabled: !_formulaireVerrouille && !_chargement,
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
                                ),
                              ),
                              TextField(
                                controller: _nombreArticlesCtrl,
                                enabled: !_formulaireVerrouille && !_chargement,
                                onChanged: (_) =>
                                    setState(_marquerFormulaireModifie),
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  labelText: 'Nombre de références',
                                  helperText:
                                      'Sélection aléatoire parmi les articles admissibles',
                                ),
                              ),
                            ],
                            DropdownButtonFormField<String>(
                              isExpanded: true,
                              key: ValueKey('$_frequenceInconnue-$_frequence'),
                              initialValue: _frequenceInconnue
                                  ? null
                                  : _frequence,
                              decoration: const InputDecoration(
                                labelText: 'Fréquence de suivi',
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
                              onChanged: _formulaireVerrouille || _chargement
                                  ? null
                                  : (value) => setState(() {
                                      if (value == null) return;
                                      _marquerFormulaireModifie();
                                      _frequence = value;
                                      _frequenceInconnue = false;
                                    }),
                            ),
                            SwitchListTile(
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
                              onChanged: _formulaireVerrouille || _chargement
                                  ? null
                                  : (value) => setState(() {
                                      _marquerFormulaireModifie();
                                      _suivre = value;
                                      _suiviInconnu = false;
                                    }),
                            ),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                onPressed: _chargement || _formulaireVerrouille
                                    ? null
                                    : _lancerSimulation,
                                child: _chargement
                                    ? const CircularProgressIndicator()
                                    : const Text('LANCER LA SIMULATION'),
                              ),
                            ),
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
                    const SizedBox(height: 12),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Text(
                              'SIMULATIONS ENREGISTRÉES',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: bleuNuit,
                              ),
                            ),
                            if (_erreurHistorique != null)
                              Text(
                                'Historique indisponible : $_erreurHistorique',
                                style: const TextStyle(color: Colors.red),
                              ),
                            if (_simulations.isEmpty &&
                                _erreurHistorique == null)
                              const Padding(
                                padding: EdgeInsets.all(12),
                                child: CadreListeVide(
                                  'Aucune simulation enregistrée.',
                                ),
                              )
                            else if (_simulations.isNotEmpty)
                              SizedBox(
                                height: _simulations.length > 5 ? 360 : null,
                                child: Scrollbar(
                                  thumbVisibility: _simulations.length > 5,
                                  child: ListView.builder(
                                    shrinkWrap: _simulations.length <= 5,
                                    physics: _simulations.length > 5
                                        ? const ClampingScrollPhysics()
                                        : const NeverScrollableScrollPhysics(),
                                    itemCount: _simulations.length,
                                    itemBuilder: (context, index) {
                                      final simulation = _simulations[index];
                                      final ouverte =
                                          _simulationSelectionneeId ==
                                          simulation['id'].toString();
                                      final date = DateTime.tryParse(
                                        simulation['created_at'].toString(),
                                      )?.toLocal();
                                      final dateTexte = date == null
                                          ? 'Date inconnue'
                                          : '${date.day}/${date.month}/${date.year}';
                                      final statut =
                                          simulation['statut_calcul'];
                                      final libelleStatut = switch (statut) {
                                        'A_VENIR' => 'À venir',
                                        'EN_COURS' => 'En cours',
                                        'ECHOUEE' => 'Échouée',
                                        'REUSSIE' => 'Réussie',
                                        'REUSSIE_EN_RETARD' =>
                                          'Réussie mais en retard',
                                        'ANNULEE' => 'Annulée',
                                        _ => 'Statut indisponible',
                                      };
                                      final achatTexte = formaterTotalAchat(
                                        decimalEnMicros(
                                          '${simulation['cout_achat_usd'] ?? 0}',
                                        ),
                                        ((simulation['cout_achat_fcfa'] ??
                                                    simulation['cout_achat_total'] ??
                                                    0)
                                                as num)
                                            .round(),
                                      );
                                      Widget ligneInfo(
                                        String libelle,
                                        String valeur,
                                      ) => Padding(
                                        padding: const EdgeInsets.only(top: 2),
                                        child: Text.rich(
                                          TextSpan(
                                            children: [
                                              TextSpan(text: '$libelle : '),
                                              TextSpan(
                                                text: valeur,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w600,
                                                  color: Colors.black87,
                                                ),
                                              ),
                                            ],
                                          ),
                                          style: const TextStyle(fontSize: 13),
                                        ),
                                      );
                                      return ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        isThreeLine: true,
                                        title: Text(
                                          'Simulation n° ${simulation['numero']} · $dateTexte',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 15,
                                          ),
                                        ),
                                        subtitle: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text.rich(
                                              TextSpan(
                                                children: [
                                                  TextSpan(
                                                    text:
                                                        '${simulation['debut']} → ${simulation['fin']} · ',
                                                  ),
                                                  TextSpan(
                                                    text: libelleStatut,
                                                    style: TextStyle(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: switch (statut) {
                                                        'ECHOUEE' ||
                                                        'ANNULEE' =>
                                                          Colors.red.shade700,
                                                        'EN_COURS' =>
                                                          Colors.amber.shade800,
                                                        'REUSSIE' ||
                                                        'REUSSIE_EN_RETARD' =>
                                                          Colors.green.shade700,
                                                        _ => null,
                                                      },
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              style: const TextStyle(
                                                fontSize: 13,
                                              ),
                                            ),
                                            ligneInfo(
                                              'Objectif',
                                              '${simulation['montant_cible']} FCFA',
                                            ),
                                            ligneInfo(
                                              'Réalisé',
                                              '${simulation['ca_realise']} FCFA',
                                            ),
                                            ligneInfo('Achat', achatTexte),
                                            ligneInfo(
                                              'Revenu prévu',
                                              '${simulation['revenu_prevu_total']} FCFA',
                                            ),
                                            if (simulation['bon_commande_cree'] ==
                                                true)
                                              const Padding(
                                                padding: EdgeInsets.only(
                                                  top: 2,
                                                ),
                                                child: Text(
                                                  'Bon créé, verrouillée',
                                                  style: TextStyle(
                                                    fontSize: 13,
                                                    fontStyle: FontStyle.italic,
                                                  ),
                                                ),
                                              ),
                                          ],
                                        ),
                                        trailing: Wrap(
                                          spacing: 0,
                                          children: [
                                            if (statut == 'ANNULEE')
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
                                            if (statut == 'ECHOUEE' ||
                                                statut == 'REUSSIE' ||
                                                statut == 'REUSSIE_EN_RETARD')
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
                                                  : () => _basculerSimulation(
                                                      simulation,
                                                    ),
                                              icon: Icon(
                                                ouverte
                                                    ? Icons.visibility
                                                    : Icons.visibility_outlined,
                                              ),
                                            ),
                                            IconButton(
                                              tooltip:
                                                  simulation['bon_commande_cree'] ==
                                                      true
                                                  ? 'Simulation verrouillée'
                                                  : 'Supprimer',
                                              onPressed:
                                                  simulation['bon_commande_cree'] ==
                                                      true
                                                  ? null
                                                  : () => _supprimerSimulation(
                                                      simulation,
                                                    ),
                                              icon: Icon(
                                                Icons.delete_outline,
                                                color:
                                                    simulation['bon_commande_cree'] ==
                                                        true
                                                    ? Colors.grey
                                                    : Colors.red,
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
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _rapport() {
    final ambitieux = _caMoisPrecedent > 0 && _variationVsMois >= 20;
    final jours = _fin.add(const Duration(days: 1)).difference(_debut).inDays;
    final parJour = jours <= 0 ? 0 : _revenuPrevuTotal / jours;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              children: [
                Text(
                  'RAPPORT DE SIMULATION',
                  style: TextStyle(
                    color: bleuNuit,
                    fontSize: 18,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                if (_simulationVerrouillee)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _verrouillageEffectif == true
                          ? 'Cette simulation est verrouillée. Modifiez son bon pour mettre le rapport à jour.'
                          : 'Cette simulation est liée à un bon non payé. Relancez le formulaire pour synchroniser le bon.',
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
        for (final groupe in grouperSimulation(_lignes))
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
                                ArticleImage(
                                  chemin: ligne.produit.imageUrl,
                                  code: ligne.produit.code,
                                  taille: 42,
                                  conserverPhotoHistorique: true,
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
                                          _chargement || _simulationVerrouillee
                                          ? null
                                          : () =>
                                                _modifierLigneSimulation(ligne),
                                      icon: const Icon(Icons.edit_outlined),
                                    ),
                                    IconButton(
                                      tooltip: 'Remplacer cet article',
                                      onPressed:
                                          _chargement || _simulationVerrouillee
                                          ? null
                                          : () => _remplacerLigneRapport(ligne),
                                      icon: const Icon(Icons.swap_horiz),
                                    ),
                                    IconButton(
                                      tooltip: 'Supprimer cet article',
                                      onPressed:
                                          _chargement || _simulationVerrouillee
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
                      onPressed:
                          _chargement ||
                              _formulaireVerrouille ||
                              (_simulationVerrouillee && !_recalculFormulaire)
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
                              _rapportModifie ||
                              _simulationVerrouillee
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
