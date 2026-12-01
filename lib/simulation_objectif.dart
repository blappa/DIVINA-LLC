import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import 'app.dart';
import 'commandes_fournisseur.dart';
import 'notification_service.dart';
import 'supabase_service.dart';

Future<void> synchroniserObjectifEtNotifier() async {
  final objectif = await Supa.getObjectifActif();
  if (objectif == null) return;
  final ventes = await Supa.getVentes();
  Donnees.ventesJour = ventes;
  await _evaluerNotificationsObjectif(objectif, ventes);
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
  if (!aujourdhui.isBefore(fin)) {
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

class _LigneSimulation {
  const _LigneSimulation({
    required this.produit,
    required this.partCible,
    required this.quantite,
    required this.parSemaine,
    required this.aCommander,
  });

  final Produit produit;
  final int partCible;
  final int quantite;
  final double parSemaine;
  final int aCommander;

  int get coutAchat => produit.prixAchat * quantite;
  int get revenuPrevu => produit.prixVente * quantite;
}

class SimulationObjectifPage extends StatefulWidget {
  const SimulationObjectifPage({super.key});

  @override
  State<SimulationObjectifPage> createState() => _SimulationObjectifPageState();
}

class _SimulationObjectifPageState extends State<SimulationObjectifPage> {
  final _montantCtrl = TextEditingController();
  DateTime _debut = _dateLocale(DateTime.now());
  DateTime _fin = _dateLocale(DateTime.now().add(const Duration(days: 30)));
  String _frequence = 'QUOTIDIENNE';
  bool _suivre = true;
  bool _chargement = false;
  bool _initialisation = true;
  List<_LigneSimulation> _lignes = [];
  List<Map<String, dynamic>> _simulations = [];
  String? _simulationSelectionneeId;
  String? _objectifSimulationId;
  bool _simulationVerrouillee = false;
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

  @override
  void initState() {
    super.initState();
    unawaited(_chargerObjectif());
  }

  @override
  void dispose() {
    _montantCtrl.dispose();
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
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreurHistorique = error.toString();
        _initialisation = false;
      });
    }
  }

  void _reinitialiserFormulaire() {
    _montantCtrl.clear();
    _debut = _dateLocale(DateTime.now());
    _fin = _dateLocale(DateTime.now().add(const Duration(days: 30)));
    _frequence = 'QUOTIDIENNE';
    _suivre = true;
    _lignes = [];
    _simulationSelectionneeId = null;
    _objectifSimulationId = null;
    _simulationVerrouillee = false;
    _erreur = null;
  }

  List<_LigneSimulation> _calculerLignes(
    int cible,
    DateTime debut,
    DateTime fin,
  ) {
    final produitsActifs = Donnees.produits;
    if (produitsActifs.isEmpty) {
      throw StateError('Aucun article actif à inclure dans la simulation.');
    }

    final jours = fin.add(const Duration(days: 1)).difference(debut).inDays;
    if (jours <= 0) {
      throw StateError('La période de simulation est invalide.');
    }
    final semaines = jours / 7;
    final lignes = <_LigneSimulation>[];
    for (var index = 0; index < produitsActifs.length; index++) {
      final produit = produitsActifs[index];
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
        _LigneSimulation(
          produit: produit,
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
      final ventes = Donnees.ventesJour;
      final lignes = _calculerLignes(cible, _debut, _fin);
      _calculerCaMoisPrecedent(ventes);
      if (!mounted) return;
      setState(() {
        _lignes = lignes;
        _simulationSelectionneeId = null;
        _objectifSimulationId = null;
        _simulationVerrouillee = false;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = error.toString();
        _lignes = [];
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
    if (_lignes.isEmpty || _chargement) return;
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
        );
      } else {
        await Supa.mettreAJourSimulationObjectif(
          simulationId: simulationId,
          lignes: _lignes
              .map(
                (ligne) => {
                  'code': ligne.produit.code,
                  'prix_achat': ligne.produit.prixAchat,
                  'prix_vente': ligne.produit.prixVente,
                  'a_commander': ligne.aCommander,
                },
              )
              .toList(),
        );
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
          content: Text('Impossible d’enregistrer la simulation : $error'),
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

  Future<bool> _ouvrirSimulation(Map<String, dynamic> simulation) async {
    try {
      final lignes = await Supa.getLignesSimulationObjectif(
        simulation['id'].toString(),
      );
      final debut = _dateLocale(simulation['debut']);
      final fin = _dateLocale(simulation['fin']);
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
        return _LigneSimulation(
          produit: produit,
          partCible: (ligne['part_cible'] as num).toInt(),
          quantite: (ligne['quantite'] as num).toInt(),
          parSemaine: (ligne['par_semaine'] as num).toDouble(),
          aCommander: (ligne['a_commander'] as num).toInt(),
        );
      }).toList();
      if (!mounted) return false;
      setState(() {
        _montantCtrl.text = simulation['montant_cible'].toString();
        _debut = debut;
        _fin = fin;
        _lignes = resultat;
        _simulationSelectionneeId = simulation['id'].toString();
        _objectifSimulationId = simulation['objectif_id']?.toString();
        _simulationVerrouillee = simulation['bon_commande_cree'] == true;
        _erreur = null;
      });
      return true;
    } catch (error) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d’ouvrir la simulation : $error')),
      );
      return false;
    }
  }

  Future<void> _modifierLigneSimulation(_LigneSimulation ligne) async {
    if (_simulationVerrouillee) return;
    final achatCtrl = TextEditingController(
      text: ligne.produit.prixAchat.toString(),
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
        content: Form(
          key: formulaire,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: achatCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Prix d’achat',
                  suffixText: 'FCFA',
                ),
                validator: (value) =>
                    _validerEntierNonNegatif(value, 'Le prix d’achat'),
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
                validator: (value) =>
                    _validerEntierNonNegatif(value, 'La quantité à commander'),
              ),
            ],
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
    final prixAchat = int.tryParse(achatCtrl.text.trim());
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
        _lignes[index] = _LigneSimulation(
          produit: produit,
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
        }
      });
      try {
        await _chargerHistorique();
      } catch (error) {
        if (!mounted) return;
        setState(() => _erreurHistorique = error.toString());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Simulation supprimée, mais l’historique n’a pas pu être actualisé : $error',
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
          content: Text('Impossible de supprimer la simulation : $error'),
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
    final valeur = debut ? _debut : _fin;
    final date = await showDatePicker(
      context: context,
      initialDate: valeur,
      firstDate: _dateLocale(DateTime.now()),
      lastDate: DateTime.now().add(const Duration(days: 730)),
    );
    if (date == null || !mounted) return;
    setState(() {
      if (debut) {
        _debut = date;
        if (_fin.isBefore(date)) _fin = date;
      } else {
        _fin = date;
      }
    });
  }

  Future<Uint8List> _genererPdf() async {
    final document = pw.Document();
    document.addPage(
      pw.MultiPage(
        build: (_) => [
          pw.Text(
            'DIVINA LLC — RAPPORT DE SIMULATION',
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Objectif : $_cible FCFA · Période : ${_dateTexte(_debut)} au ${_dateTexte(_fin)}',
          ),
          pw.Text(
            'Quantité à vendre : $_quantiteTotale · Coût d’achat total : $_coutAchatTotal FCFA · Revenu prévu : $_revenuPrevuTotal FCFA · À commander : $_aCommander',
          ),
          pw.SizedBox(height: 16),
          pw.TableHelper.fromTextArray(
            headers: const [
              'Produit',
              'Code-barres',
              'Part cible',
              'Coût achat',
              'Revenu prévu',
              'Quantité',
              '/ semaine',
              'Stock',
              'À commander',
            ],
            data: _lignes
                .map(
                  (ligne) => [
                    ligne.produit.nom,
                    ligne.produit.code,
                    '${ligne.partCible} FCFA',
                    '${ligne.coutAchat} FCFA',
                    '${ligne.revenuPrevu} FCFA',
                    '${ligne.quantite}',
                    ligne.parSemaine.toStringAsFixed(1),
                    '${ligne.produit.stock}',
                    '${ligne.aCommander}',
                  ],
                )
                .toList(),
          ),
          if (_caMoisPrecedent > 0)
            pw.Padding(
              padding: const pw.EdgeInsets.only(top: 14),
              child: pw.Text(
                'Comparaison au mois précédent : ${_variationVsMois.toStringAsFixed(1)} %.',
              ),
            ),
        ],
      ),
    );
    return document.save();
  }

  Future<void> _exporterPdf() async {
    try {
      final pdf = await _genererPdf();
      await Printing.layoutPdf(
        name: 'simulation-objectif-${_dateTexte(_debut)}.pdf',
        onLayout: (_) async => pdf,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d’exporter le rapport : $error')),
      );
    }
  }

  Future<void> _creerBonCommande() async {
    final simulationId = _simulationSelectionneeId;
    if (simulationId == null || _simulationVerrouillee) {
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
        builder: (_) => NouveauBonCommandePage(initialQuantites: quantites),
      ),
    );
    if (bonCree != true || !mounted) return;
    try {
      await Supa.marquerSimulationBonCree(simulationId);
      if (!mounted) return;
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
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Bon créé. La simulation est maintenant verrouillée.'),
        ),
      );
      try {
        await _chargerHistorique();
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Simulation verrouillée, mais l’historique n’a pas pu être actualisé : $error',
            ),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Le bon a été créé, mais la simulation n’a pas pu être verrouillée : $error',
          ),
        ),
      );
      await _chargerHistorique();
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
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(
                                labelText: 'Montant visé (FCFA)',
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (_) => setState(() {}),
                            ),
                            const SizedBox(height: 14),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.calendar_month),
                              title: const Text('Début de période'),
                              subtitle: Text(_dateTexte(_debut)),
                              onTap: () => _choisirDate(debut: true),
                            ),
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.event),
                              title: const Text('Fin de période'),
                              subtitle: Text(_dateTexte(_fin)),
                              onTap: () => _choisirDate(debut: false),
                            ),
                            DropdownButtonFormField<String>(
                              initialValue: _frequence,
                              decoration: const InputDecoration(
                                labelText: 'Fréquence de suivi',
                              ),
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
                              onChanged: (value) => setState(
                                () => _frequence = value ?? 'QUOTIDIENNE',
                              ),
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text(
                                'Suivre l’objectif et notifier',
                              ),
                              value: _suivre,
                              onChanged: (value) =>
                                  setState(() => _suivre = value),
                            ),
                            SizedBox(
                              width: double.infinity,
                              child: FilledButton(
                                onPressed: _chargement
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
                    if (_lignes.isNotEmpty) ...[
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
                            if (_simulations.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(12),
                                child: Text(
                                  'Aucune simulation enregistrée.',
                                  textAlign: TextAlign.center,
                                ),
                              )
                            else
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
                                      final date = DateTime.tryParse(
                                        simulation['created_at'].toString(),
                                      )?.toLocal();
                                      final dateTexte = date == null
                                          ? 'Date inconnue'
                                          : '${date.day}/${date.month}/${date.year}';
                                      return ListTile(
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(
                                          '${simulation['montant_cible']} FCFA · $dateTexte',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                        subtitle: Text(
                                          '${simulation['debut']} → ${simulation['fin']} · '
                                          'Achat ${simulation['cout_achat_total']} FCFA · '
                                          'Revenu prévu ${simulation['revenu_prevu_total']} FCFA'
                                          '${simulation['bon_commande_cree'] == true ? ' · Bon créé, verrouillée' : ''}',
                                        ),
                                        trailing: Wrap(
                                          spacing: 0,
                                          children: [
                                            IconButton(
                                              tooltip: 'Voir le résultat',
                                              onPressed: () =>
                                                  _ouvrirSimulation(simulation),
                                              icon: const Icon(
                                                Icons.visibility_outlined,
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
    final parJour = jours <= 0 ? 0 : _cible / jours;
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
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      'Cette simulation est verrouillée car son bon fournisseur a été créé.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                const SizedBox(height: 8),
                Text(
                  'Objectif $_cible FCFA · du ${_dateTexte(_debut)} au ${_dateTexte(_fin)}',
                ),
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: Text(
                    'Le chiffre d’affaires cible est réparti aussi également que possible entre les articles.',
                    textAlign: TextAlign.center,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _indicateur('À vendre', '$_quantiteTotale articles'),
                    _indicateur('Coût d’achat total', '$_coutAchatTotal FCFA'),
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
        Card(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: const [
                DataColumn(label: Text('Produit')),
                DataColumn(label: Text('Code-barres')),
                DataColumn(label: Text('Part cible')),
                DataColumn(label: Text('Achat / unité')),
                DataColumn(label: Text('Vente / unité')),
                DataColumn(label: Text('Coût total')),
                DataColumn(label: Text('Revenu prévu')),
                DataColumn(label: Text('À vendre')),
                DataColumn(label: Text('/ semaine')),
                DataColumn(label: Text('Stock')),
                DataColumn(label: Text('À commander')),
                DataColumn(label: Text('')),
              ],
              rows: _lignes
                  .map(
                    (ligne) => DataRow(
                      cells: [
                        DataCell(Text(ligne.produit.nom)),
                        DataCell(Text(ligne.produit.code)),
                        DataCell(Text('${ligne.partCible}')),
                        DataCell(Text('${ligne.produit.prixAchat}')),
                        DataCell(Text('${ligne.produit.prixVente}')),
                        DataCell(Text('${ligne.coutAchat}')),
                        DataCell(Text('${ligne.revenuPrevu}')),
                        DataCell(Text('${ligne.quantite}')),
                        DataCell(Text(ligne.parSemaine.toStringAsFixed(1))),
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
                          IconButton(
                            tooltip:
                                'Modifier les prix et la quantité à commander',
                            onPressed: _chargement || _simulationVerrouillee
                                ? null
                                : () => _modifierLigneSimulation(ligne),
                            icon: const Icon(Icons.edit_outlined),
                          ),
                        ),
                      ],
                    ),
                  )
                  .toList(),
            ),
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
                  value: _suivre,
                  onChanged: (value) => setState(() => _suivre = value),
                ),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 10,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _exporterPdf,
                      icon: const Icon(Icons.picture_as_pdf),
                      label: const Text('EXPORTER PDF'),
                    ),
                    FilledButton.icon(
                      onPressed: _chargement || _simulationVerrouillee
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
