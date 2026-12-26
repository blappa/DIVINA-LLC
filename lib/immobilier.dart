import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:uuid/uuid.dart';

import 'app.dart';
import 'heure_cameroun.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';
import 'xlsx_export.dart';

const _sectionsImmobilier = <(String, IconData)>[
  ('Tableau de bord immobilier', Icons.dashboard_outlined),
  ('Immeubles et logements', Icons.apartment_outlined),
  ('Locataires', Icons.people_alt_outlined),
  ('Contrats de location', Icons.description_outlined),
  ('Échéances de paiement', Icons.event_outlined),
  ('Paiements', Icons.account_balance_wallet_outlined),
  ('Factures et charges', Icons.receipt_long_outlined),
  ('Dépenses immobilières', Icons.money_off_csred_outlined),
  ('Statistiques immobilières', Icons.query_stats_outlined),
];

class ImmobilierPage extends StatefulWidget {
  const ImmobilierPage({
    super.key,
    required this.role,
    this.section = 'Tableau de bord immobilier',
  });

  final String role;
  final String section;

  @override
  State<ImmobilierPage> createState() => _ImmobilierPageState();
}

class _ImmobilierPageState extends State<ImmobilierPage> {
  late String _section;
  bool _chargement = true;
  bool _enregistrement = false;
  String? _erreur;
  String? _proprietaireId;
  List<Map<String, dynamic>> _proprietaires = [];
  List<Map<String, dynamic>> _immeubles = [];
  List<Map<String, dynamic>> _logements = [];
  List<Map<String, dynamic>> _locataires = [];
  List<Map<String, dynamic>> _contrats = [];
  List<Map<String, dynamic>> _echeances = [];
  List<Map<String, dynamic>> _factures = [];
  List<Map<String, dynamic>> _paiements = [];
  List<Map<String, dynamic>> _depenses = [];
  List<Map<String, dynamic>> _resumeGestionnaire = [];
  String _periodeStats = 'Ce mois';
  String? _filtreImmeuble;
  String? _filtreLogement;
  String? _filtreLocataire;
  String? _filtreNature;
  String? _filtreTypeLogement;
  DateTimeRange? _periodePersonnalisee;

  bool get _gestionnaire => widget.role == 'GESTIONNAIRE';
  bool get _administrateur => widget.role == 'ADMINISTRATEUR';
  bool get _proprietaire => widget.role == 'PROPRIETAIRE';
  bool get _financeVisible => !_gestionnaire;
  bool get _peutGerer => _administrateur || _proprietaire;

  @override
  void initState() {
    super.initState();
    _section = _sectionsImmobilier.any((item) => item.$1 == widget.section)
        ? widget.section
        : _sectionsImmobilier.first.$1;
    unawaited(_charger());
  }

  Future<List<Map<String, dynamic>>> _chargerPourProprietaires(
    Future<List<Map<String, dynamic>>> Function(String) charger,
  ) async {
    final ids = _proprietaireId == null ? <String>[] : [_proprietaireId!];
    final resultats = await Future.wait(ids.map(charger));
    return resultats.expand((lignes) => lignes).toList();
  }

  Future<void> _charger({bool afficherChargement = true}) async {
    if (afficherChargement && mounted) {
      setState(() {
        _chargement = true;
        _erreur = null;
      });
    }
    try {
      final accessibles = await Supa.getImmobilierProprietairesAccessibles();
      if (accessibles.isEmpty) {
        throw StateError(
          'Le module Immobilier n’est pas activé pour ce profil.',
        );
      }
      var selection = _proprietaireId;
      if (!accessibles.any(
        (p) => p['proprietaire_id']?.toString() == selection,
      )) {
        selection = accessibles.first['proprietaire_id']?.toString();
      }
      if (selection == null || selection.isEmpty) {
        throw StateError('Aucun propriétaire immobilier accessible.');
      }
      _proprietaireId = selection;
      final proprietaireSelectionne = accessibles.firstWhere(
        (p) => p['proprietaire_id']?.toString() == selection,
      );
      final moduleActif = proprietaireSelectionne['actif_module'] == true;
      if (!_gestionnaire && (!_administrateur || moduleActif)) {
        await Supa.genererEcheancesImmobilier(selection);
      }
      final resultats = await Future.wait([
        _chargerPourProprietaires(Supa.getImmobilierImmeubles),
        _chargerPourProprietaires(Supa.getImmobilierLogements),
        _chargerPourProprietaires(Supa.getImmobilierLocataires),
        _chargerPourProprietaires(Supa.getImmobilierFactures),
        if (_financeVisible) ...[
          _chargerPourProprietaires(Supa.getImmobilierContrats),
          _chargerPourProprietaires(Supa.getImmobilierEcheances),
          _chargerPourProprietaires(Supa.getImmobilierPaiements),
          _chargerPourProprietaires(Supa.getImmobilierDepenses),
        ],
        if (_gestionnaire) Supa.getResumeImmobilierGestionnaire(),
      ]);
      if (!mounted) return;
      var index = 4;
      setState(() {
        _proprietaires = accessibles;
        _immeubles = resultats[0];
        _logements = resultats[1];
        _locataires = resultats[2];
        _factures = resultats[3];
        if (_financeVisible) {
          _contrats = resultats[index++];
          _echeances = resultats[index++];
          _paiements = resultats[index++];
          _depenses = resultats[index++];
        }
        if (_gestionnaire) _resumeGestionnaire = resultats[index];
        _erreur = null;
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

  DateTime? _date(Object? valeur) {
    if (valeur is DateTime) return heureCameroun(valeur);
    if (valeur == null || valeur.toString().isEmpty) return null;
    try {
      return heureCameroun(DateTime.parse(valeur.toString()));
    } catch (_) {
      return null;
    }
  }

  int _nombre(Object? valeur) => valeur is num ? valeur.toInt() : 0;

  String _montant(Object? valeur) => _nombre(
    valeur,
  ).toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ' ');

  String _jour(Object? valeur) {
    final date = _date(valeur);
    if (date == null) return '—';
    return '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
  }

  String _titreProprietaire(String? id) {
    for (final row in _proprietaires) {
      if (row['proprietaire_id']?.toString() == id) {
        return row['nom']?.toString() ?? 'Propriétaire';
      }
    }
    return 'Propriétaire';
  }

  bool get _moduleProprietaireActif => _proprietaires.any(
    (p) =>
        p['proprietaire_id']?.toString() == _proprietaireId &&
        p['actif_module'] == true,
  );

  Future<void> _definirAccesModule(bool actif) async {
    if (!_administrateur || _proprietaireId == null) return;
    try {
      await Supa.definirAccesImmobilier(
        proprietaireId: _proprietaireId!,
        actif: actif,
      );
      await _charger(afficherChargement: false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              actif
                  ? 'Module Immobilier activé pour ce propriétaire.'
                  : 'Module Immobilier désactivé pour ce propriétaire.',
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Modification impossible : ${texteErreur(error)}'),
          ),
        );
      }
    }
  }

  List<Map<String, dynamic>> get _locatairesActifs =>
      _locataires.where((e) => e['archive'] != true).toList();

  List<Map<String, dynamic>> get _logementsActifs =>
      _logements.where((e) => e['archive'] != true).toList();

  List<Map<String, dynamic>> get _echeancesEnRetard => _echeances
      .where(
        (e) =>
            _nombre(e['montant_restant']) > 0 && _nombre(e['jours_retard']) > 0,
      )
      .toList();

  List<Map<String, dynamic>> get _paiementsValides =>
      _paiements.where((e) => e['sens'] == 'ENTREE').toList();

  int get _totalEncaisse => _paiementsValides
      .where((p) => p['nature'] != 'CAUTION')
      .fold(0, (s, p) => s + _nombre(p['montant']));

  int get _totalDepenses =>
      _depenses.fold(0, (s, row) => s + _nombre(row['montant']));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F8),
      body: SafeArea(
        child: _chargement
            ? const Center(child: CircularProgressIndicator())
            : _erreur != null
            ? _ecranErreur()
            : Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1440),
                  child: Column(
                    children: [
                      _entete(),
                      _navigationInterne(),
                      Expanded(
                        child: RefreshIndicator(
                          onRefresh: () => _charger(afficherChargement: false),
                          child: ListView(
                            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
                            children: [_contenuSection()],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }

  Widget _ecranErreur() => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.apartment, size: 44, color: rougeC),
          const SizedBox(height: 10),
          Text(_erreur!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _charger,
            icon: const Icon(Icons.refresh),
            label: const Text('RÉESSAYER'),
          ),
        ],
      ),
    ),
  );

  Widget _entete() => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Column(
      children: [
        Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: rougeC.withValues(alpha: .09),
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.apartment, color: rougeC, size: 26),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Immobilier',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900),
                  ),
                  Text(
                    _titreProprietaire(_proprietaireId),
                    style: const TextStyle(color: Color(0xFF6B7280)),
                  ),
                ],
              ),
            ),
            if (_proprietaires.length > 1)
              SizedBox(
                width: 220,
                child: DropdownButtonFormField<String>(
                  initialValue: _proprietaireId,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Propriétaire',
                    isDense: true,
                    border: OutlineInputBorder(),
                  ),
                  items: [
                    for (final row in _proprietaires)
                      DropdownMenuItem<String>(
                        value: row['proprietaire_id'].toString(),
                        child: Text(
                          row['nom'].toString(),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (value) {
                    if (value == null) return;
                    setState(() => _proprietaireId = value);
                    unawaited(_charger());
                  },
                ),
              ),
          ],
        ),
        if (_administrateur && _proprietaireId != null)
          Align(
            alignment: Alignment.centerRight,
            child: SwitchListTile.adaptive(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: const Text('Activer le module pour ce propriétaire'),
              value: _moduleProprietaireActif,
              onChanged: _definirAccesModule,
            ),
          ),
      ],
    ),
  );

  Widget _navigationInterne() => SizedBox(
    height: 54,
    child: ListView(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      scrollDirection: Axis.horizontal,
      children: [
        for (final item in _sectionsImmobilier)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
            child: ChoiceChip(
              avatar: Icon(item.$2, size: 17),
              label: Text(item.$1),
              selected: _section == item.$1,
              selectedColor: rougeC,
              labelStyle: TextStyle(
                color: _section == item.$1
                    ? Colors.white
                    : const Color(0xFF374151),
                fontWeight: FontWeight.w700,
              ),
              onSelected: (_) => setState(() => _section = item.$1),
            ),
          ),
      ],
    ),
  );

  Widget _contenuSection() => switch (_section) {
    'Tableau de bord immobilier' => _dashboard(),
    'Immeubles et logements' => _sectionImmeubles(),
    'Locataires' => _sectionLocataires(),
    'Contrats de location' => _sectionContrats(),
    'Échéances de paiement' => _sectionEcheances(),
    'Paiements' => _sectionPaiements(),
    'Factures et charges' => _sectionFactures(),
    'Dépenses immobilières' => _sectionDepenses(),
    _ => _sectionStatistiques(),
  };

  Widget _titreSection(String titre, String sousTitre, {Widget? action}) => Row(
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              titre,
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 3),
            Text(sousTitre, style: const TextStyle(color: Color(0xFF6B7280))),
          ],
        ),
      ),
      if (action != null) action,
    ],
  );

  Widget _carteStat({
    required String titre,
    required String valeur,
    required IconData icone,
    Color couleur = rougeC,
    String? detail,
    VoidCallback? onTap,
  }) => Card(
    elevation: 0,
    color: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: Color(0xFFE5E7EB)),
    ),
    child: InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icone, color: couleur),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    titre,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              valeur,
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900),
            ),
            if (detail != null) ...[
              const SizedBox(height: 3),
              Text(
                detail,
                style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280)),
              ),
            ],
          ],
        ),
      ),
    ),
  );

  Widget _grilleCartes(List<Widget> cartes) => LayoutBuilder(
    builder: (context, constraints) {
      final colonnes = constraints.maxWidth >= 1000
          ? 4
          : constraints.maxWidth >= 600
          ? 2
          : 1;
      return GridView.count(
        crossAxisCount: colonnes,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: colonnes == 1 ? 3.1 : 2.2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        children: cartes,
      );
    },
  );

  Widget _dashboard() {
    final occupes = _logementsActifs
        .where((e) => e['statut'] == 'OCCUPE')
        .length;
    final disponibles = _logementsActifs
        .where((e) => e['statut'] == 'DISPONIBLE')
        .length;
    final enMaintenance = _logementsActifs
        .where((e) => e['statut'] == 'MAINTENANCE')
        .length;
    final retards = _gestionnaire
        ? _resumeGestionnaire.where((e) => e['statut'] == 'RETARD').length
        : _echeancesEnRetard.map((e) => e['locataire_id']).toSet().length;
    final regle = _gestionnaire
        ? _resumeGestionnaire.where((e) => e['statut'] == 'EN_REGLE').length
        : (_locatairesActifs.length - retards).clamp(
            0,
            _locatairesActifs.length,
          );
    final prochaines = _gestionnaire
        ? _resumeGestionnaire
        : _echeances.where((e) => e['statut'] != 'PAYEE').toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Tableau de bord immobilier',
          _gestionnaire
              ? 'Occupation et situation des locataires'
              : 'Gestion locative, paiements et suivi des contrats',
          action: Wrap(
            spacing: 8,
            children: [
              if (_peutGerer)
                OutlinedButton.icon(
                  onPressed: _nouveauLocataire,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('NOUVEAU LOCATAIRE'),
                ),
              if (_peutGerer)
                FilledButton.icon(
                  onPressed: _enregistrerPaiement,
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('ENREGISTRER UN PAIEMENT'),
                ),
              if (_gestionnaire)
                FilledButton.icon(
                  onPressed: _nouvelleFacture,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('IMPORTER UNE FACTURE'),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_gestionnaire)
          _grilleCartes([
            _carteStat(
              titre: 'Logements',
              valeur: '${_logementsActifs.length}',
              icone: Icons.apartment,
              couleur: bleuNuit,
              onTap: () => setState(() => _section = 'Immeubles et logements'),
            ),
            _carteStat(
              titre: 'Occupés',
              valeur: '$occupes',
              icone: Icons.key,
              couleur: const Color(0xFF2563EB),
              onTap: () => setState(() => _section = 'Immeubles et logements'),
            ),
            _carteStat(
              titre: 'En règle',
              valeur: '$regle',
              icone: Icons.check_circle,
              couleur: const Color(0xFF16A34A),
              onTap: () => setState(() => _section = 'Locataires'),
            ),
            _carteStat(
              titre: 'En retard',
              valeur: '$retards',
              icone: Icons.warning_amber,
              couleur: const Color(0xFFDC2626),
              onTap: () => setState(() => _section = 'Locataires'),
            ),
          ])
        else ...[
          _grilleCartes([
            _carteStat(
              titre: 'Logements',
              valeur: '${_logementsActifs.length}',
              icone: Icons.apartment,
              couleur: bleuNuit,
              detail:
                  '$disponibles disponibles · $enMaintenance en maintenance',
            ),
            _carteStat(
              titre: 'Occupés',
              valeur: '$occupes',
              icone: Icons.key,
              couleur: const Color(0xFF2563EB),
              detail:
                  '${_pourcentage(occupes, _logementsActifs.length)} % d’occupation',
            ),
            _carteStat(
              titre: 'En règle',
              valeur: '$regle',
              icone: Icons.check_circle,
              couleur: const Color(0xFF16A34A),
            ),
            _carteStat(
              titre: 'En retard',
              valeur: '$retards',
              icone: Icons.warning_amber,
              couleur: const Color(0xFFDC2626),
            ),
          ]),
          const SizedBox(height: 10),
          _grilleCartes([
            _carteStat(
              titre: 'Loyers attendus',
              valeur:
                  '${_montant(_echeances.fold<int>(0, (s, e) => s + _nombre(e['montant_attendu'])))} FCFA',
              icone: Icons.request_quote,
              couleur: const Color(0xFF2563EB),
            ),
            _carteStat(
              titre: 'Encaissements nets',
              valeur:
                  '${_montant(_totalEncaisse - _paiements.where((p) => p['nature'] == 'REMBOURSEMENT').fold<int>(0, (s, p) => s + _nombre(p['montant'])))} FCFA',
              icone: Icons.savings,
              couleur: const Color(0xFF16A34A),
            ),
            _carteStat(
              titre: 'Factures impayées',
              valeur:
                  '${_montant(_factures.fold<int>(0, (s, f) => s + _nombre(f['montant_restant'])))} FCFA',
              icone: Icons.receipt_long,
              couleur: const Color(0xFFD97706),
            ),
            _carteStat(
              titre: 'Dépenses',
              valeur: '${_montant(_totalDepenses)} FCFA',
              icone: Icons.money_off,
              couleur: const Color(0xFFDC2626),
            ),
          ]),
        ],
        const SizedBox(height: 18),
        if (_peutGerer) ...[_resumeFinancier(), const SizedBox(height: 14)],
        _situationLocataires(prochaines),
      ],
    );
  }

  double _pourcentage(int valeur, int total) =>
      total == 0 ? 0 : valeur / total * 100;

  Widget _resumeFinancier() {
    final loyersAttendus = _echeances.fold<int>(
      0,
      (s, e) => s + _nombre(e['montant_attendu']),
    );
    final loyersEncaisses = _paiements
        .where((p) => p['nature'] == 'LOYER' && p['sens'] == 'ENTREE')
        .fold<int>(0, (s, p) => s + _nombre(p['montant']));
    final loyersRestants = _echeances.fold<int>(
      0,
      (s, e) => s + _nombre(e['montant_restant']),
    );
    final loyersRetard = _echeancesEnRetard.fold<int>(
      0,
      (s, e) => s + _nombre(e['montant_restant']),
    );
    final brut = _paiements
        .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
        .fold<int>(0, (s, p) => s + _nombre(p['montant']));
    final remboursements = _paiements
        .where((p) => p['nature'] == 'REMBOURSEMENT')
        .fold<int>(0, (s, p) => s + _nombre(p['montant']));
    final net = brut - remboursements - _totalDepenses;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Situation financière',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 18,
            runSpacing: 8,
            children: [
              _texteResume(
                'Loyers encaissés',
                '${_montant(loyersEncaisses)} FCFA',
              ),
              _texteResume(
                'Loyers restant',
                '${_montant(loyersRestants)} FCFA',
              ),
              _texteResume(
                'Loyers en retard',
                '${_montant(loyersRetard)} FCFA',
              ),
              _texteResume('Revenus bruts', '${_montant(brut)} FCFA'),
              _texteResume(
                'Remboursements',
                '${_montant(remboursements)} FCFA',
              ),
              _texteResume('Bénéfice net', '${_montant(net)} FCFA'),
            ],
          ),
          const SizedBox(height: 12),
          _barreComparaison(
            'Loyers attendus / encaissés',
            loyersEncaisses,
            loyersAttendus,
            const Color(0xFF16A34A),
          ),
          _barreComparaison(
            'Loyers restant dû',
            loyersRestants,
            loyersAttendus,
            const Color(0xFFD97706),
          ),
        ],
      ),
    );
  }

  Widget _texteResume(String titre, String valeur) => SizedBox(
    width: 180,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          titre,
          style: const TextStyle(color: Color(0xFF6B7280), fontSize: 12),
        ),
        Text(valeur, style: const TextStyle(fontWeight: FontWeight.w800)),
      ],
    ),
  );

  Widget _barreComparaison(String titre, int valeur, int total, Color couleur) {
    final ratio = total <= 0 ? 0.0 : (valeur / total).clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        children: [
          SizedBox(
            width: 200,
            child: Text(titre, style: const TextStyle(fontSize: 12)),
          ),
          Expanded(
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 8,
              color: couleur,
              backgroundColor: couleur.withValues(alpha: .12),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${(ratio * 100).toStringAsFixed(1)} %',
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }

  Widget _situationLocataires(List<Map<String, dynamic>> lignes) {
    final visibles = lignes.take(12).toList();
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Situation des locataires',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
                ),
              ),
              TextButton(
                onPressed: () => setState(() => _section = 'Locataires'),
                child: const Text('Voir tout'),
              ),
            ],
          ),
          if (visibles.isEmpty)
            const Padding(
              padding: EdgeInsets.all(18),
              child: Text(
                'Aucun locataire enregistré.',
                textAlign: TextAlign.center,
              ),
            )
          else
            for (final row in visibles) _ligneSituation(row),
        ],
      ),
    );
  }

  Widget _ligneSituation(Map<String, dynamic> row) {
    final managerRow = _gestionnaire && row.containsKey('statut');
    final locataireId =
        row['locataire_id']?.toString() ?? row['id']?.toString();
    final nom =
        row['locataire']?.toString() ??
        '${row['prenom'] ?? ''} ${row['nom'] ?? ''}'.trim();
    final status = managerRow
        ? row['statut']?.toString() ?? 'EN_REGLE'
        : (_echeancesEnRetard.any((e) => e['locataire_id'] == locataireId)
              ? 'RETARD'
              : 'EN_REGLE');
    final retard = _nombre(row['jours_retard']);
    final couleur = status == 'RETARD'
        ? (retard >= 7 ? const Color(0xFFDC2626) : const Color(0xFFD97706))
        : const Color(0xFF16A34A);
    final detail = managerRow
        ? '${row['immeuble'] ?? 'Immeuble'} · ${row['logement'] ?? 'Logement'} · ${status == 'RETARD' ? '$retard j de retard' : 'À jour'}'
        : '${_nomImmeublePourLocataire(locataireId)} · ${_referenceLogementPourLocataire(locataireId)}';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: couleur.withValues(alpha: .12),
        child: Icon(
          status == 'RETARD' ? Icons.priority_high : Icons.check,
          color: couleur,
        ),
      ),
      title: Text(
        nom.isEmpty ? 'Locataire' : nom,
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(detail),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: couleur.withValues(alpha: .12),
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          status == 'RETARD' ? '$retard j de retard' : 'En règle',
          style: TextStyle(
            color: couleur,
            fontWeight: FontWeight.w700,
            fontSize: 12,
          ),
        ),
      ),
      onTap: () => _ouvrirDetails(row, nom.isEmpty ? 'Locataire' : nom),
    );
  }

  String _nomImmeublePourLocataire(String? id) {
    final tenant = _chercher(_locataires, (e) => e['id']?.toString() == id);
    final unit = _chercher(
      _logements,
      (e) => e['id']?.toString() == tenant?['logement_id']?.toString(),
    );
    final building = _chercher(
      _immeubles,
      (e) => e['id']?.toString() == unit?['immeuble_id']?.toString(),
    );
    return building?['nom']?.toString() ?? 'Immeuble';
  }

  String _referenceLogementPourLocataire(String? id) {
    final tenant = _chercher(_locataires, (e) => e['id']?.toString() == id);
    final unit = _chercher(
      _logements,
      (e) => e['id']?.toString() == tenant?['logement_id']?.toString(),
    );
    return unit?['reference']?.toString() ?? 'Logement';
  }

  Map<String, dynamic>? _chercher(
    List<Map<String, dynamic>> lignes,
    bool Function(Map<String, dynamic>) inclure,
  ) {
    for (final ligne in lignes) {
      if (inclure(ligne)) return ligne;
    }
    return null;
  }

  Widget _sectionImmeubles() {
    final actions = <Widget>[
      if (_peutGerer)
        OutlinedButton.icon(
          onPressed: _nouvelImmeuble,
          icon: const Icon(Icons.add_business),
          label: const Text('NOUVEL IMMEUBLE'),
        ),
      if (_peutGerer)
        FilledButton.icon(
          onPressed: _nouveauLogement,
          icon: const Icon(Icons.add_home_work_outlined),
          label: const Text('NOUVEAU LOGEMENT'),
        ),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Immeubles et logements',
          'Parc immobilier et occupation',
          action: Wrap(spacing: 8, children: actions),
        ),
        const SizedBox(height: 14),
        _grilleCartes([
          _carteStat(
            titre: 'Immeubles',
            valeur: '${_immeubles.where((e) => e['archive'] != true).length}',
            icone: Icons.apartment,
            couleur: rougeC,
          ),
          _carteStat(
            titre: 'Logements',
            valeur: '${_logementsActifs.length}',
            icone: Icons.home_work_outlined,
            couleur: bleuNuit,
          ),
          _carteStat(
            titre: 'Occupés',
            valeur:
                '${_logementsActifs.where((e) => e['statut'] == 'OCCUPE').length}',
            icone: Icons.key,
            couleur: const Color(0xFF16A34A),
          ),
          _carteStat(
            titre: 'Disponibles',
            valeur:
                '${_logementsActifs.where((e) => e['statut'] == 'DISPONIBLE').length}',
            icone: Icons.meeting_room_outlined,
            couleur: const Color(0xFFD97706),
          ),
        ]),
        const SizedBox(height: 18),
        for (final immeuble in _immeubles.where(
          (e) => e['archive'] != true,
        )) ...[
          _panneau(
            titre: immeuble['nom']?.toString() ?? 'Immeuble',
            sousTitre:
                '${immeuble['adresse'] ?? ''} ${immeuble['localisation'] ?? ''}'
                    .trim(),
            action: IconButton(
              tooltip: 'Détails',
              onPressed: () => _ouvrirDetails(immeuble, 'Immeuble'),
              icon: const Icon(Icons.more_horiz),
            ),
            contenu: _listeLogementsImmeuble(immeuble),
          ),
          const SizedBox(height: 12),
        ],
        if (_immeubles.isEmpty) _messageVide('Aucun immeuble enregistré.'),
      ],
    );
  }

  Widget _listeLogementsImmeuble(Map<String, dynamic> immeuble) {
    final logements = _logementsActifs
        .where(
          (e) => e['immeuble_id']?.toString() == immeuble['id']?.toString(),
        )
        .toList();
    if (logements.isEmpty)
      return _messageVide('Aucun logement dans cet immeuble.');
    return Column(
      children: [
        for (final logement in logements)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(
              backgroundColor: const Color(0xFFF3F4F6),
              child: Icon(
                Icons.home_outlined,
                color: logement['statut'] == 'OCCUPE'
                    ? const Color(0xFF16A34A)
                    : const Color(0xFF6B7280),
              ),
            ),
            title: Text(
              '${logement['reference'] ?? 'Logement'} · ${_libelleType(logement['type_logement'])}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            subtitle: Text(
              'Étage ${logement['etage'] ?? '—'}${_financeVisible ? ' · ${_montant(logement['loyer_mensuel'])} FCFA/mois' : ''}',
            ),
            trailing: _badge(
              _libelleStatutLogement(logement['statut']?.toString() ?? ''),
              logement['statut'] == 'OCCUPE'
                  ? const Color(0xFF16A34A)
                  : logement['statut'] == 'MAINTENANCE'
                  ? const Color(0xFFD97706)
                  : const Color(0xFF2563EB),
            ),
            onTap: () => _ouvrirDetails(logement, 'Logement'),
          ),
      ],
    );
  }

  Widget _sectionLocataires() {
    final rows = _locatairesActifs.toList()
      ..sort((a, b) => '${a['nom']}'.compareTo('${b['nom']}'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Locataires',
          _gestionnaire
              ? 'Nom, logement et statut de paiement'
              : 'Profils locataires et historique',
          action: _peutGerer
              ? FilledButton.icon(
                  onPressed: _nouveauLocataire,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('NOUVEAU LOCATAIRE'),
                )
              : null,
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Locataires actifs',
          sousTitre: '${rows.length} profil(s)',
          contenu: rows.isEmpty
              ? _messageVide('Aucun locataire enregistré.')
              : Column(
                  children: [for (final row in rows) _ligneSituation(row)],
                ),
        ),
      ],
    );
  }

  Widget _sectionContrats() {
    if (!_financeVisible) return _accesFinanceGestionnaire();
    final rows = _contrats.toList()
      ..sort((a, b) => '${a['date_fin']}'.compareTo('${b['date_fin']}'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Contrats de location',
          'Durée, renouvellement et échéancier',
          action: _peutGerer
              ? FilledButton.icon(
                  onPressed: _nouveauContrat,
                  icon: const Icon(Icons.add),
                  label: const Text('NOUVEAU CONTRAT'),
                )
              : null,
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Contrats',
          sousTitre: '${rows.length} contrat(s)',
          contenu: rows.isEmpty
              ? _messageVide('Aucun contrat enregistré.')
              : Column(children: [for (final row in rows) _ligneContrat(row)]),
        ),
      ],
    );
  }

  Widget _ligneContrat(Map<String, dynamic> row) {
    final locataire = _chercher(
      _locataires,
      (e) => e['id']?.toString() == row['locataire_id']?.toString(),
    );
    final logement = _chercher(
      _logements,
      (e) => e['id']?.toString() == row['logement_id']?.toString(),
    );
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const CircleAvatar(child: Icon(Icons.description_outlined)),
      title: Text(
        '${locataire?['prenom'] ?? ''} ${locataire?['nom'] ?? ''}'.trim(),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        '${logement?['reference'] ?? 'Logement'} · ${_jour(row['date_debut'])} au ${_jour(row['date_fin'])} · ${row['frequence'] ?? 'MENSUELLE'}',
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            '${_montant(row['loyer_mensuel'])} FCFA',
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
          _badge(row['statut']?.toString() ?? 'ACTIF', const Color(0xFF16A34A)),
        ],
      ),
      onTap: () => _ouvrirDetails(row, 'Contrat'),
    );
  }

  Widget _sectionEcheances() {
    if (!_financeVisible) return _accesFinanceGestionnaire();
    final rows = _echeances.toList()
      ..sort((a, b) => '${a['date_limite']}'.compareTo('${b['date_limite']}'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Échéances de paiement',
          'Suivi des loyers attendus, partiels et en retard',
          action: IconButton(
            tooltip: 'Actualiser les échéances',
            onPressed: _charger,
            icon: const Icon(Icons.refresh),
          ),
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Échéances',
          sousTitre: '${rows.length} échéance(s)',
          contenu: rows.isEmpty
              ? _messageVide('Aucune échéance générée.')
              : Column(children: [for (final row in rows) _ligneEcheance(row)]),
        ),
      ],
    );
  }

  Widget _ligneEcheance(Map<String, dynamic> row) {
    final locataire = _chercher(
      _locataires,
      (e) => e['id']?.toString() == row['locataire_id']?.toString(),
    );
    final logement = _chercher(
      _logements,
      (e) => e['id']?.toString() == row['logement_id']?.toString(),
    );
    final retard = _nombre(row['jours_retard']);
    final couleur = row['statut'] == 'PAYEE'
        ? const Color(0xFF16A34A)
        : retard >= 7
        ? const Color(0xFFDC2626)
        : retard > 0
        ? const Color(0xFFD97706)
        : const Color(0xFF2563EB);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const CircleAvatar(child: Icon(Icons.event_available_outlined)),
      title: Text(
        '${locataire?['prenom'] ?? ''} ${locataire?['nom'] ?? ''}'.trim(),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        '${logement?['reference'] ?? 'Logement'} · échéance ${_jour(row['date_limite'])} · payé ${_montant(row['montant_paye'])} / ${_montant(row['montant_attendu'])} FCFA',
      ),
      trailing: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Text(
            '${_montant(row['montant_restant'])} FCFA',
            style: TextStyle(color: couleur, fontWeight: FontWeight.w900),
          ),
          _badge(_libelleStatutEcheance(row), couleur),
        ],
      ),
      onTap: () => _ouvrirDetails(row, 'Échéance'),
    );
  }

  Widget _sectionPaiements() {
    if (!_financeVisible) return _accesFinanceGestionnaire();
    final rows = _paiements.toList()
      ..sort(
        (a, b) => '${b['date_paiement']}'.compareTo('${a['date_paiement']}'),
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Paiements',
          'Encaissements, remboursements et reçus',
          action: _peutGerer
              ? FilledButton.icon(
                  onPressed: _enregistrerPaiement,
                  icon: const Icon(Icons.add),
                  label: const Text('ENREGISTRER UN PAIEMENT'),
                )
              : null,
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Historique des paiements',
          sousTitre: '${rows.length} mouvement(s)',
          contenu: rows.isEmpty
              ? _messageVide('Aucun paiement enregistré.')
              : Column(children: [for (final row in rows) _lignePaiement(row)]),
        ),
      ],
    );
  }

  Widget _lignePaiement(Map<String, dynamic> row) {
    final locataire = _chercher(
      _locataires,
      (e) => e['id']?.toString() == row['locataire_id']?.toString(),
    );
    final positif = row['sens'] == 'ENTREE';
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor:
            (positif ? const Color(0xFF16A34A) : const Color(0xFFDC2626))
                .withValues(alpha: .1),
        child: Icon(
          positif ? Icons.call_received : Icons.call_made,
          color: positif ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
        ),
      ),
      title: Text(
        '${locataire?['prenom'] ?? ''} ${locataire?['nom'] ?? ''}'.trim(),
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        '${row['nature'] ?? 'Paiement'} · ${_jour(row['date_paiement'])} · ${row['mode_paiement'] ?? ''}',
      ),
      trailing: Text(
        '${positif ? '+' : '−'}${_montant(row['montant'])} FCFA',
        style: TextStyle(
          color: positif ? const Color(0xFF16A34A) : const Color(0xFFDC2626),
          fontWeight: FontWeight.w900,
        ),
      ),
      onTap: () => _ouvrirDetails(row, 'Paiement'),
    );
  }

  Widget _sectionFactures() {
    final rows = _factures.toList()
      ..sort((a, b) => '${a['date_limite']}'.compareTo('${b['date_limite']}'));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Factures et charges',
          'Eau, électricité et autres charges',
          action: FilledButton.icon(
            onPressed: _nouvelleFacture,
            icon: const Icon(Icons.upload_file),
            label: const Text('IMPORTER UNE FACTURE'),
          ),
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Factures',
          sousTitre: '${rows.length} facture(s)',
          contenu: rows.isEmpty
              ? _messageVide('Aucune facture enregistrée.')
              : Column(children: [for (final row in rows) _ligneFacture(row)]),
        ),
      ],
    );
  }

  Widget _ligneFacture(Map<String, dynamic> row) {
    final locataire = _chercher(
      _locataires,
      (e) => e['id']?.toString() == row['locataire_id']?.toString(),
    );
    final logement = _chercher(
      _logements,
      (e) => e['id']?.toString() == row['logement_id']?.toString(),
    );
    final unpaid = _nombre(row['montant_restant']);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        child: Icon(
          row['nature'] == 'EAU'
              ? Icons.water_drop_outlined
              : row['nature'] == 'ELECTRICITE'
              ? Icons.bolt
              : Icons.receipt_long_outlined,
        ),
      ),
      title: Text(
        row['libelle']?.toString() ?? row['nature']?.toString() ?? 'Facture',
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      subtitle: Text(
        '${locataire?['prenom'] ?? ''} ${locataire?['nom'] ?? ''} · ${logement?['reference'] ?? 'Logement'} · échéance ${_jour(row['date_limite'])}',
      ),
      trailing: _gestionnaire
          ? _badge(
              unpaid > 0
                  ? (row['statut'] == 'RETARD' ? 'En retard' : 'À régler')
                  : 'Réglée',
              unpaid > 0 ? const Color(0xFFD97706) : const Color(0xFF16A34A),
            )
          : Text(
              '${_montant(unpaid)} FCFA',
              style: TextStyle(
                color: unpaid > 0
                    ? const Color(0xFFDC2626)
                    : const Color(0xFF16A34A),
                fontWeight: FontWeight.w900,
              ),
            ),
      onTap: () => _ouvrirDetails(row, 'Facture'),
    );
  }

  Widget _sectionDepenses() {
    if (!_financeVisible) return _accesFinanceGestionnaire();
    final rows = _depenses.toList()
      ..sort(
        (a, b) => '${b['date_depense']}'.compareTo('${a['date_depense']}'),
      );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Dépenses immobilières',
          'Entretien, réparations, personnel et charges',
          action: _peutGerer
              ? FilledButton.icon(
                  onPressed: _nouvelleDepense,
                  icon: const Icon(Icons.add),
                  label: const Text('NOUVELLE DÉPENSE'),
                )
              : null,
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Dépenses',
          sousTitre:
              '${rows.length} opération(s) · ${_montant(_totalDepenses)} FCFA',
          contenu: rows.isEmpty
              ? _messageVide('Aucune dépense enregistrée.')
              : Column(
                  children: [
                    for (final row in rows)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const CircleAvatar(
                          child: Icon(Icons.money_off),
                        ),
                        title: Text(
                          row['description']?.toString() ?? '',
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: Text(
                          '${row['categorie'] ?? ''} · ${_jour(row['date_depense'])}',
                        ),
                        trailing: Text(
                          '−${_montant(row['montant'])} FCFA',
                          style: const TextStyle(
                            color: Color(0xFFDC2626),
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        onTap: () => _ouvrirDetails(row, 'Dépense'),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _accesFinanceGestionnaire() => Container(
    padding: const EdgeInsets.all(22),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
    ),
    child: const Column(
      children: [
        Icon(Icons.lock_outline, size: 34, color: Color(0xFF6B7280)),
        SizedBox(height: 8),
        Text(
          'Cette section financière est réservée au propriétaire et à l’administrateur.',
          textAlign: TextAlign.center,
        ),
      ],
    ),
  );

  Widget _panneau({
    required String titre,
    required String sousTitre,
    required Widget contenu,
    Widget? action,
  }) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFE5E7EB)),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    titre,
                    style: const TextStyle(fontWeight: FontWeight.w900),
                  ),
                  Text(
                    sousTitre,
                    style: const TextStyle(
                      color: Color(0xFF6B7280),
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),
            if (action != null) action,
          ],
        ),
        const SizedBox(height: 8),
        contenu,
      ],
    ),
  );

  Widget _messageVide(String texte) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 22),
    child: Text(
      texte,
      textAlign: TextAlign.center,
      style: const TextStyle(color: Color(0xFF6B7280)),
    ),
  );

  Widget _badge(String texte, Color couleur) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: couleur.withValues(alpha: .12),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Text(
      texte,
      style: TextStyle(
        color: couleur,
        fontWeight: FontWeight.w700,
        fontSize: 11,
      ),
    ),
  );

  String _libelleType(Object? valeur) => switch (valeur?.toString()) {
    'APPARTEMENT' => 'Appartement',
    'STUDIO' => 'Studio',
    'MAISON' => 'Maison',
    'LOCAL_COMMERCIAL' => 'Local commercial',
    _ => 'Autre',
  };

  String _libelleStatutLogement(String valeur) => switch (valeur) {
    'OCCUPE' => 'Occupé',
    'MAINTENANCE' => 'Maintenance',
    _ => 'Disponible',
  };

  String _libelleStatutEcheance(Map<String, dynamic> row) {
    final restant = _nombre(row['montant_restant']);
    if (restant <= 0) return 'Payée';
    final retard = _nombre(row['jours_retard']);
    if (retard >= 7) return '$retard jours de retard';
    if (retard > 0) return '$retard jours de retard';
    if (_nombre(row['montant_paye']) > 0) return 'Partielle';
    return 'À venir';
  }

  Future<void> _ouvrirDetails(Map<String, dynamic> row, String titre) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(titre),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final item in row.entries.where(
                  (e) => !e.key.endsWith('_path') && e.value != null,
                ))
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 3),
                    child: Text(
                      '${item.key.replaceAll('_', ' ')} : ${item.value}',
                    ),
                  ),
              ],
            ),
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

  DateTimeRange _bornesStats() {
    if (_periodePersonnalisee != null && _periodeStats == 'Personnalisée') {
      return DateTimeRange(
        start: debutDateCameroun(_periodePersonnalisee!.start),
        end: debutDateCameroun(_periodePersonnalisee!.end),
      );
    }
    final now = heureCameroun(DateTime.now());
    final today = DateTime(now.year, now.month, now.day);
    switch (_periodeStats) {
      case 'Aujourd’hui':
        return DateTimeRange(start: today, end: today);
      case 'Cette semaine':
        final start = today.subtract(Duration(days: today.weekday - 1));
        return DateTimeRange(
          start: start,
          end: start.add(const Duration(days: 6)),
        );
      case 'Mois précédent':
        final start = DateTime(today.year, today.month - 1);
        return DateTimeRange(
          start: start,
          end: DateTime(today.year, today.month, 0),
        );
      case 'Ce trimestre':
        final month = ((today.month - 1) ~/ 3) * 3 + 1;
        final start = DateTime(today.year, month);
        return DateTimeRange(
          start: start,
          end: DateTime(today.year, month + 3, 0),
        );
      case 'Cette année':
        return DateTimeRange(
          start: DateTime(today.year),
          end: DateTime(today.year, 12, 31),
        );
      case 'Année précédente':
        return DateTimeRange(
          start: DateTime(today.year - 1),
          end: DateTime(today.year - 1, 12, 31),
        );
      default:
        return DateTimeRange(
          start: DateTime(today.year, today.month),
          end: DateTime(today.year, today.month + 1, 0),
        );
    }
  }

  bool _dansPeriode(Object? value, DateTimeRange range) {
    final date = _date(value);
    if (date == null) return false;
    final jour = DateTime(date.year, date.month, date.day);
    return !jour.isBefore(range.start) && !jour.isAfter(range.end);
  }

  bool _respecteFiltres(Map<String, dynamic> row) {
    final unitId = row['logement_id']?.toString();
    final tenantId = row['locataire_id']?.toString();
    final unit = unitId == null
        ? null
        : _chercher(_logements, (e) => e['id']?.toString() == unitId);
    final buildingId = unit?['immeuble_id']?.toString();
    return (_filtreImmeuble == null || buildingId == _filtreImmeuble) &&
        (_filtreLogement == null || unitId == _filtreLogement) &&
        (_filtreLocataire == null || tenantId == _filtreLocataire) &&
        (_filtreTypeLogement == null ||
            unit?['type_logement'] == _filtreTypeLogement) &&
        (_filtreNature == null || row['nature'] == _filtreNature);
  }

  List<Map<String, dynamic>> _statsEcheances(DateTimeRange range) => _echeances
      .where(
        (e) => _dansPeriode(e['date_limite'], range) && _respecteFiltres(e),
      )
      .toList();

  List<Map<String, dynamic>> _statsPaiements(DateTimeRange range) => _paiements
      .where(
        (p) => _dansPeriode(p['date_paiement'], range) && _respecteFiltres(p),
      )
      .toList();

  List<Map<String, dynamic>> _statsFactures(DateTimeRange range) => _factures
      .where(
        (f) => _dansPeriode(f['date_limite'], range) && _respecteFiltres(f),
      )
      .toList();

  List<Map<String, dynamic>> _statsDepenses(DateTimeRange range) => _depenses
      .where(
        (d) => _dansPeriode(d['date_depense'], range) && _respecteFiltres(d),
      )
      .toList();

  int _somme(List<Map<String, dynamic>> rows, String field) =>
      rows.fold(0, (total, row) => total + _nombre(row[field]));

  Future<void> _choisirPeriodeStats() async {
    final now = heureCameroun(DateTime.now());
    final value = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
      initialDateRange: _periodePersonnalisee ?? _bornesStats(),
      helpText: 'Période des statistiques immobilières',
      saveText: 'APPLIQUER',
    );
    if (value != null && mounted) {
      setState(() {
        _periodePersonnalisee = value;
        _periodeStats = 'Personnalisée';
      });
    }
  }

  Widget _sectionStatistiques() {
    if (!_financeVisible) return _accesFinanceGestionnaire();
    final period = _bornesStats();
    final dues = _statsEcheances(period);
    final receipts = _statsPaiements(period);
    final bills = _statsFactures(period);
    final costs = _statsDepenses(period);
    final expectedRent = _somme(dues, 'montant_attendu');
    final rentPaidByDue = _somme(dues, 'montant_paye');
    final rentOutstanding = _somme(dues, 'montant_restant');
    final rentLate = _somme(
      dues.where((e) => _nombre(e['jours_retard']) > 0).toList(),
      'montant_restant',
    );
    final water = _somme(
      receipts
          .where((p) => p['nature'] == 'EAU' && p['sens'] == 'ENTREE')
          .toList(),
      'montant',
    );
    final electricity = _somme(
      receipts
          .where((p) => p['nature'] == 'ELECTRICITE' && p['sens'] == 'ENTREE')
          .toList(),
      'montant',
    );
    final charges = _somme(
      receipts
          .where(
            (p) =>
                const {'AUTRE_CHARGE'}.contains(p['nature']) &&
                p['sens'] == 'ENTREE',
          )
          .toList(),
      'montant',
    );
    final gross = _somme(
      receipts
          .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
          .toList(),
      'montant',
    );
    final refunds = _somme(
      receipts.where((p) => p['nature'] == 'REMBOURSEMENT').toList(),
      'montant',
    );
    final expenses = _somme(costs, 'montant');
    final net = gross - refunds - expenses;
    final margin = gross == 0 ? 0.0 : net / gross * 100;
    final billsOwed = _somme(bills, 'montant_restant');
    final cautionReceived = _somme(
      receipts
          .where((p) => p['nature'] == 'CAUTION' && p['sens'] == 'ENTREE')
          .toList(),
      'montant',
    );
    final cautionReturned = _somme(
      receipts.where((p) => p['nature'] == 'REMBOURSEMENT').toList(),
      'montant',
    );
    final activeUnits = _logementsActifs
        .where(
          (u) =>
              _filtreImmeuble == null ||
              u['immeuble_id']?.toString() == _filtreImmeuble,
        )
        .where(
          (u) =>
              _filtreLogement == null || u['id']?.toString() == _filtreLogement,
        )
        .where(
          (u) =>
              _filtreTypeLogement == null ||
              u['type_logement'] == _filtreTypeLogement,
        )
        .toList();
    final occupied = activeUnits.where((u) => u['statut'] == 'OCCUPE').length;
    final available = activeUnits
        .where((u) => u['statut'] == 'DISPONIBLE')
        .length;
    final maintenance = activeUnits
        .where((u) => u['statut'] == 'MAINTENANCE')
        .length;
    final tenants = _locatairesActifs
        .where(
          (t) =>
              _filtreLocataire == null ||
              t['id']?.toString() == _filtreLocataire,
        )
        .toList();
    final lateTenantIds = dues
        .where(
          (e) =>
              _nombre(e['montant_restant']) > 0 &&
              _nombre(e['jours_retard']) > 0,
        )
        .map((e) => e['locataire_id']?.toString())
        .toSet();
    final safeTenants =
        tenants.length -
        tenants
            .where((t) => lateTenantIds.contains(t['id']?.toString()))
            .length;
    final late1to6 = dues
        .where(
          (e) =>
              _nombre(e['montant_restant']) > 0 &&
              _nombre(e['jours_retard']) >= 1 &&
              _nombre(e['jours_retard']) <= 6,
        )
        .map((e) => e['locataire_id']?.toString())
        .toSet()
        .length;
    final late7 = dues
        .where(
          (e) =>
              _nombre(e['montant_restant']) > 0 &&
              _nombre(e['jours_retard']) >= 7,
        )
        .map((e) => e['locataire_id']?.toString())
        .toSet()
        .length;
    final today = DateTime.now();
    final expired = _contrats
        .where(
          (c) =>
              c['statut'] == 'ACTIF' &&
              (_date(
                    c['date_fin'],
                  )?.isBefore(DateTime(today.year, today.month, today.day)) ??
                  false),
        )
        .length;
    final renewal = _contrats.where((c) {
      final end = _date(c['date_fin']);
      return c['statut'] == 'ACTIF' &&
          end != null &&
          end.isAfter(today) &&
          end.difference(today).inDays <= 30;
    }).length;
    final rangeMonths =
        ((period.end.year - period.start.year) * 12 +
                period.end.month -
                period.start.month +
                1)
            .clamp(1, 12);
    final vacancyLoss = activeUnits
        .where((u) => u['statut'] == 'DISPONIBLE')
        .fold<int>(0, (s, u) => s + _nombre(u['loyer_mensuel']) * rangeMonths);
    final recovery = expectedRent == 0
        ? 0.0
        : rentPaidByDue / expectedRent * 100;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSection(
          'Statistiques immobilières',
          'Analyse des revenus, dépenses et performances locatives',
        ),
        const SizedBox(height: 12),
        _filtresStatistiques(),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            Text(
              'Période : ${_jour(period.start)} – ${_jour(period.end)}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            OutlinedButton.icon(
              onPressed: _exporterPdfStats,
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('PDF'),
            ),
            OutlinedButton.icon(
              onPressed: _exporterExcelStats,
              icon: const Icon(Icons.table_view_outlined),
              label: const Text('EXCEL'),
            ),
            OutlinedButton.icon(
              onPressed: _imprimerStats,
              icon: const Icon(Icons.print_outlined),
              label: const Text('IMPRIMER'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _grilleCartes([
          _carteStat(
            titre: 'Loyers attendus',
            valeur: '${_montant(expectedRent)} FCFA',
            icone: Icons.request_quote_outlined,
            couleur: const Color(0xFF2563EB),
            onTap: () => setState(() => _section = 'Échéances de paiement'),
          ),
          _carteStat(
            titre: 'Loyers encaissés',
            valeur: '${_montant(rentPaidByDue)} FCFA',
            icone: Icons.check_circle_outline,
            couleur: const Color(0xFF16A34A),
            onTap: () => setState(() => _section = 'Paiements'),
          ),
          _carteStat(
            titre: 'Loyers restant à payer',
            valeur: '${_montant(rentOutstanding)} FCFA',
            icone: Icons.hourglass_bottom,
            couleur: const Color(0xFFD97706),
            onTap: () => setState(() => _section = 'Échéances de paiement'),
          ),
          _carteStat(
            titre: 'Loyers en retard',
            valeur: '${_montant(rentLate)} FCFA',
            icone: Icons.warning_amber,
            couleur: const Color(0xFFDC2626),
            onTap: () => setState(() => _section = 'Échéances de paiement'),
          ),
          _carteStat(
            titre: 'Factures d’eau encaissées',
            valeur: '${_montant(water)} FCFA',
            icone: Icons.water_drop_outlined,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'Électricité encaissée',
            valeur: '${_montant(electricity)} FCFA',
            icone: Icons.bolt_outlined,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Autres charges encaissées',
            valeur: '${_montant(charges)} FCFA',
            icone: Icons.receipt_long_outlined,
            couleur: const Color(0xFF9333EA),
          ),
          _carteStat(
            titre: 'Factures et charges impayées',
            valeur: '${_montant(billsOwed)} FCFA',
            icone: Icons.receipt_long,
            couleur: const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'Revenus immobiliers bruts',
            valeur: '${_montant(gross)} FCFA',
            icone: Icons.savings_outlined,
            couleur: const Color(0xFF16A34A),
          ),
          _carteStat(
            titre: 'Dépenses immobilières',
            valeur: '${_montant(expenses)} FCFA',
            icone: Icons.money_off,
            couleur: const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'Bénéfice immobilier net',
            valeur: '${_montant(net)} FCFA',
            icone: Icons.trending_up,
            couleur: net >= 0
                ? const Color(0xFF16A34A)
                : const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'Marge bénéficiaire',
            valeur: '${margin.toStringAsFixed(1)} %',
            icone: Icons.percent,
            couleur: const Color(0xFF9333EA),
          ),
          _carteStat(
            titre: 'Cautions reçues',
            valeur: '${_montant(cautionReceived)} FCFA',
            icone: Icons.lock_outline,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'Cautions remboursées',
            valeur: '${_montant(cautionReturned)} FCFA',
            icone: Icons.undo,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Solde des cautions',
            valeur: '${_montant(cautionReceived - cautionReturned)} FCFA',
            icone: Icons.account_balance,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'Pertes locatives estimées',
            valeur: '${_montant(vacancyLoss)} FCFA',
            icone: Icons.home_work_outlined,
            couleur: const Color(0xFFDC2626),
            detail: '$rangeMonths mois selon les logements vacants',
          ),
        ]),
        const SizedBox(height: 18),
        _grilleCartes([
          _carteStat(
            titre: 'Immeubles',
            valeur: '${_immeubles.length}',
            icone: Icons.apartment,
          ),
          _carteStat(
            titre: 'Logements',
            valeur: '${activeUnits.length}',
            icone: Icons.home_work_outlined,
          ),
          _carteStat(
            titre: 'Logements occupés',
            valeur: '$occupied',
            icone: Icons.key,
            couleur: const Color(0xFF16A34A),
          ),
          _carteStat(
            titre: 'Disponibles',
            valeur: '$available',
            icone: Icons.meeting_room_outlined,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'En maintenance',
            valeur: '$maintenance',
            icone: Icons.handyman_outlined,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Locataires actifs',
            valeur: '${tenants.length}',
            icone: Icons.people_alt_outlined,
          ),
          _carteStat(
            titre: 'En règle',
            valeur: '$safeTenants',
            icone: Icons.check_circle_outline,
            couleur: const Color(0xFF16A34A),
          ),
          _carteStat(
            titre: 'Retard 1 à 6 jours',
            valeur: '$late1to6',
            icone: Icons.schedule,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Retard 7 jours ou plus',
            valeur: '$late7',
            icone: Icons.error_outline,
            couleur: const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'Contrats expirés',
            valeur: '$expired',
            icone: Icons.event_busy,
            couleur: const Color(0xFFDC2626),
          ),
          _carteStat(
            titre: 'À renouveler (30 j)',
            valeur: '$renewal',
            icone: Icons.event_repeat,
            couleur: const Color(0xFFD97706),
          ),
          _carteStat(
            titre: 'Taux d’occupation',
            valeur:
                '${_pourcentage(occupied, activeUnits.length).toStringAsFixed(1)} %',
            icone: Icons.pie_chart_outline,
            couleur: const Color(0xFF2563EB),
          ),
          _carteStat(
            titre: 'Taux de recouvrement',
            valeur: '${recovery.toStringAsFixed(1)} %',
            icone: Icons.task_alt,
            couleur: const Color(0xFF16A34A),
          ),
        ]),
        const SizedBox(height: 18),
        _panneau(
          titre: 'Évolution financière',
          sousTitre: 'Revenus encaissés, dépenses et bénéfice par mois',
          contenu: _graphiqueFinancier(period),
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Répartition des revenus',
          sousTitre: 'Encaissements hors cautions remboursables',
          contenu: _graphiqueCategories(
            receipts
                .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
                .toList(),
            const {
              'LOYER': 'Loyers',
              'EAU': 'Eau',
              'ELECTRICITE': 'Électricité',
              'AUTRE_CHARGE': 'Autres charges',
            },
            const Color(0xFF16A34A),
          ),
        ),
        const SizedBox(height: 12),
        _panneau(
          titre: 'Répartition des dépenses',
          sousTitre: 'Montants payés par catégorie',
          contenu: _graphiqueCategories(
            costs,
            const {},
            const Color(0xFFDC2626),
          ),
        ),
        const SizedBox(height: 12),
        _comparaisonPeriode(period),
        const SizedBox(height: 12),
        _tableauImmeubles(period),
        const SizedBox(height: 12),
        _classements(period),
        const SizedBox(height: 12),
        _tableauImpayes(dues),
      ],
    );
  }

  Widget _filtresStatistiques() => ExpansionTile(
    initiallyExpanded: MediaQuery.sizeOf(context).width >= 800,
    tilePadding: EdgeInsets.zero,
    title: const Text(
      'Filtres des statistiques',
      style: TextStyle(fontWeight: FontWeight.w800),
    ),
    leading: const Icon(Icons.tune, color: rougeC),
    children: [
      Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          _menuFiltre<String>(
            label: 'Période',
            value: _periodeStats,
            width: 190,
            items: const [
              'Aujourd’hui',
              'Cette semaine',
              'Ce mois',
              'Mois précédent',
              'Ce trimestre',
              'Cette année',
              'Année précédente',
              'Personnalisée',
            ],
            onChanged: (value) {
              if (value == 'Personnalisée') {
                unawaited(_choisirPeriodeStats());
              } else if (value != null) {
                setState(() {
                  _periodeStats = value;
                  _periodePersonnalisee = null;
                });
              }
            },
          ),
          _menuFiltre<String?>(
            label: 'Immeuble',
            value: _filtreImmeuble,
            width: 190,
            items: [null, ..._immeubles.map((e) => e['id']?.toString())],
            labels: {
              for (final e in _immeubles)
                e['id']?.toString() ?? '': e['nom']?.toString() ?? 'Immeuble',
            },
            onChanged: (value) => setState(() => _filtreImmeuble = value),
          ),
          _menuFiltre<String?>(
            label: 'Logement',
            value: _filtreLogement,
            width: 170,
            items: [null, ..._logements.map((e) => e['id']?.toString())],
            labels: {
              for (final e in _logements)
                e['id']?.toString() ?? '':
                    e['reference']?.toString() ?? 'Logement',
            },
            onChanged: (value) => setState(() => _filtreLogement = value),
          ),
          _menuFiltre<String?>(
            label: 'Type logement',
            value: _filtreTypeLogement,
            width: 175,
            items: const [
              null,
              'APPARTEMENT',
              'STUDIO',
              'MAISON',
              'LOCAL_COMMERCIAL',
              'AUTRE',
            ],
            labels: const {
              'APPARTEMENT': 'Appartement',
              'STUDIO': 'Studio',
              'MAISON': 'Maison',
              'LOCAL_COMMERCIAL': 'Local commercial',
              'AUTRE': 'Autre',
            },
            onChanged: (value) => setState(() => _filtreTypeLogement = value),
          ),
          _menuFiltre<String?>(
            label: 'Locataire',
            value: _filtreLocataire,
            width: 190,
            items: [null, ..._locatairesActifs.map((e) => e['id']?.toString())],
            labels: {
              for (final e in _locatairesActifs)
                e['id']?.toString() ?? '':
                    '${e['prenom'] ?? ''} ${e['nom'] ?? ''}'.trim(),
            },
            onChanged: (value) => setState(() => _filtreLocataire = value),
          ),
          _menuFiltre<String?>(
            label: 'Nature du paiement',
            value: _filtreNature,
            width: 190,
            items: const [
              null,
              'LOYER',
              'EAU',
              'ELECTRICITE',
              'CAUTION',
              'AUTRE_CHARGE',
            ],
            labels: const {
              'LOYER': 'Loyer',
              'EAU': 'Eau',
              'ELECTRICITE': 'Électricité',
              'CAUTION': 'Caution',
              'AUTRE_CHARGE': 'Autres charges',
            },
            onChanged: (value) => setState(() => _filtreNature = value),
          ),
          OutlinedButton.icon(
            onPressed: () => setState(() {
              _periodeStats = 'Ce mois';
              _periodePersonnalisee = null;
              _filtreImmeuble = null;
              _filtreLogement = null;
              _filtreLocataire = null;
              _filtreNature = null;
              _filtreTypeLogement = null;
            }),
            icon: const Icon(Icons.restart_alt),
            label: const Text('RÉINITIALISER'),
          ),
        ],
      ),
    ],
  );

  Widget _menuFiltre<T>({
    required String label,
    required T value,
    required double width,
    required List<T> items,
    required ValueChanged<T?> onChanged,
    Map<String, String> labels = const {},
  }) {
    String title(T? item) {
      if (item == null)
        return label == 'Immeuble'
            ? 'Tous les immeubles'
            : label == 'Logement'
            ? 'Tous les logements'
            : label == 'Locataire'
            ? 'Tous les locataires'
            : label == 'Nature du paiement'
            ? 'Toutes les natures'
            : 'Tous';
      final key = item.toString();
      return labels[key] ?? key;
    }

    return SizedBox(
      width: width,
      child: DropdownButtonFormField<T>(
        initialValue: value,
        isExpanded: true,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          isDense: true,
        ),
        items: [
          for (final item in items)
            DropdownMenuItem<T>(
              value: item,
              child: Text(title(item), overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: onChanged,
      ),
    );
  }

  Widget _graphiqueFinancier(DateTimeRange period) {
    final payments = _statsPaiements(
      period,
    ).where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION').toList();
    final expenses = _statsDepenses(period);
    final months = <DateTime>[];
    var cursor = DateTime(period.start.year, period.start.month);
    final end = DateTime(period.end.year, period.end.month);
    while (!cursor.isAfter(end) && months.length < 12) {
      months.add(cursor);
      cursor = DateTime(cursor.year, cursor.month + 1);
    }
    final data = [
      for (final month in months)
        (
          label: '${month.month.toString().padLeft(2, '0')}/${month.year}',
          income: payments
              .where((p) {
                final d = _date(p['date_paiement']);
                return d != null &&
                    d.year == month.year &&
                    d.month == month.month;
              })
              .fold(0, (s, p) => s + _nombre(p['montant'])),
          expense: expenses
              .where((p) {
                final d = _date(p['date_depense']);
                return d != null &&
                    d.year == month.year &&
                    d.month == month.month;
              })
              .fold(0, (s, p) => s + _nombre(p['montant'])),
        ),
    ];
    if (data.isEmpty) return _messageVide('Aucune donnée pour cette période.');
    final maxValue = data.fold<int>(
      1,
      (max, row) =>
          [max, row.income, row.expense].reduce((a, b) => a > b ? a : b),
    );
    return Column(
      children: [
        for (final row in data)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.label,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
                _barreComparaison(
                  'Revenus ${_montant(row.income)} FCFA',
                  row.income,
                  maxValue,
                  const Color(0xFF16A34A),
                ),
                _barreComparaison(
                  'Dépenses ${_montant(row.expense)} FCFA',
                  row.expense,
                  maxValue,
                  const Color(0xFFDC2626),
                ),
                _barreComparaison(
                  'Bénéfice ${_montant(row.income - row.expense)} FCFA',
                  (row.income - row.expense).abs(),
                  maxValue,
                  row.income >= row.expense
                      ? const Color(0xFF2563EB)
                      : const Color(0xFFDC2626),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _graphiqueCategories(
    List<Map<String, dynamic>> rows,
    Map<String, String> labels,
    Color color,
  ) {
    final totals = <String, int>{};
    for (final row in rows) {
      final category =
          row['nature']?.toString() ?? row['categorie']?.toString() ?? 'AUTRE';
      totals[labels[category] ?? category.replaceAll('_', ' ')] =
          (totals[labels[category] ?? category.replaceAll('_', ' ')] ?? 0) +
          _nombre(row['montant']);
    }
    if (totals.isEmpty)
      return _messageVide('Aucune donnée pour cette période.');
    final max = totals.values.fold<int>(1, (a, b) => a > b ? a : b);
    return Column(
      children: [
        for (final item
            in totals.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value)))
          _barreComparaison(
            '${item.key} · ${_montant(item.value)} FCFA',
            item.value,
            max,
            color,
          ),
      ],
    );
  }

  Widget _comparaisonPeriode(DateTimeRange period) {
    final jours = period.end.difference(period.start).inDays + 1;
    final previous = DateTimeRange(
      start: period.start.subtract(Duration(days: jours)),
      end: period.start.subtract(const Duration(days: 1)),
    );
    int revenus(DateTimeRange range) => _statsPaiements(range)
        .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
        .fold(0, (s, p) => s + _nombre(p['montant']));
    int couts(DateTimeRange range) => _somme(_statsDepenses(range), 'montant');
    final currentRevenue = revenus(period);
    final previousRevenue = revenus(previous);
    final currentExpense = couts(period);
    final previousExpense = couts(previous);
    final currentProfit = currentRevenue - currentExpense;
    final previousProfit = previousRevenue - previousExpense;
    String variation(int current, int old) {
      if (old == 0) return current == 0 ? '0 %' : 'Nouveau';
      final value = ((current - old) / old * 100);
      return '${value >= 0 ? '+' : ''}${value.toStringAsFixed(1)} %';
    }

    return _panneau(
      titre: 'Comparaison avec la période précédente',
      sousTitre: '${_jour(previous.start)} – ${_jour(previous.end)}',
      contenu: Wrap(
        spacing: 14,
        runSpacing: 10,
        children: [
          _texteResume(
            'Revenus',
            '${_montant(currentRevenue)} FCFA · ${variation(currentRevenue, previousRevenue)}',
          ),
          _texteResume(
            'Dépenses',
            '${_montant(currentExpense)} FCFA · ${variation(currentExpense, previousExpense)}',
          ),
          _texteResume(
            'Bénéfice',
            '${_montant(currentProfit)} FCFA · ${variation(currentProfit, previousProfit)}',
          ),
        ],
      ),
    );
  }

  Widget _tableauImmeubles(DateTimeRange period) {
    final payments = _statsPaiements(period);
    final costs = _statsDepenses(period);
    final lines = <Map<String, Object?>>[];
    for (final building in _immeubles.where(
      (e) => _filtreImmeuble == null || e['id']?.toString() == _filtreImmeuble,
    )) {
      final units = _logementsActifs
          .where(
            (u) => u['immeuble_id']?.toString() == building['id']?.toString(),
          )
          .toList();
      final unitIds = units.map((u) => u['id']?.toString()).toSet();
      final dueRows = _statsEcheances(
        period,
      ).where((e) => unitIds.contains(e['logement_id']?.toString())).toList();
      final paid = payments
          .where(
            (p) =>
                unitIds.contains(p['logement_id']?.toString()) &&
                p['nature'] != 'CAUTION' &&
                p['sens'] == 'ENTREE',
          )
          .fold<int>(0, (s, p) => s + _nombre(p['montant']));
      final expense = costs
          .where(
            (d) =>
                unitIds.contains(d['logement_id']?.toString()) ||
                d['immeuble_id']?.toString() == building['id']?.toString(),
          )
          .fold<int>(0, (s, d) => s + _nombre(d['montant']));
      final expected = _somme(dueRows, 'montant_attendu');
      final remaining = _somme(dueRows, 'montant_restant');
      final net = paid - expense;
      lines.add({
        'name': building['nom']?.toString() ?? 'Immeuble',
        'units': units.length,
        'occupied': units.where((u) => u['statut'] == 'OCCUPE').length,
        'occupancy': _pourcentage(
          units.where((u) => u['statut'] == 'OCCUPE').length,
          units.length,
        ),
        'expected': expected,
        'paid': paid,
        'unpaid': remaining,
        'charges': _somme(
          payments
              .where(
                (p) =>
                    unitIds.contains(p['logement_id']?.toString()) &&
                    const {
                      'EAU',
                      'ELECTRICITE',
                      'AUTRE_CHARGE',
                    }.contains(p['nature']) &&
                    p['sens'] == 'ENTREE',
              )
              .toList(),
          'montant',
        ),
        'revenue': paid,
        'expense': expense,
        'net': net,
        'margin': paid == 0 ? 0.0 : net / paid * 100,
        'recovery': expected == 0
            ? 0.0
            : _somme(dueRows, 'montant_paye') / expected * 100,
      });
    }
    final total = <String, Object?>{
      'name': 'TOTAL GLOBAL',
      'units': lines.fold<int>(0, (s, e) => s + (e['units'] as int)),
      'occupied': lines.fold<int>(0, (s, e) => s + (e['occupied'] as int)),
      'expected': lines.fold<int>(0, (s, e) => s + (e['expected'] as int)),
      'paid': lines.fold<int>(0, (s, e) => s + (e['paid'] as int)),
      'unpaid': lines.fold<int>(0, (s, e) => s + (e['unpaid'] as int)),
      'charges': lines.fold<int>(0, (s, e) => s + (e['charges'] as int)),
      'revenue': lines.fold<int>(0, (s, e) => s + (e['revenue'] as int)),
      'expense': lines.fold<int>(0, (s, e) => s + (e['expense'] as int)),
      'net': lines.fold<int>(0, (s, e) => s + (e['net'] as int)),
      'occupancy': 0.0,
      'margin': 0.0,
      'recovery': 0.0,
    };
    final ordered = [...lines, total];
    return _panneau(
      titre: 'Récapitulatif par immeuble',
      sousTitre: 'Totaux de la période sélectionnée',
      contenu: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          columns: const [
            DataColumn(label: Text('Immeuble')),
            DataColumn(label: Text('Logements')),
            DataColumn(label: Text('Occupés')),
            DataColumn(label: Text('Occupation')),
            DataColumn(label: Text('Attendus')),
            DataColumn(label: Text('Encaissés')),
            DataColumn(label: Text('Impayés')),
            DataColumn(label: Text('Charges')),
            DataColumn(label: Text('Dépenses')),
            DataColumn(label: Text('Bénéfice')),
            DataColumn(label: Text('Recouvrement')),
          ],
          rows: [
            for (final row in ordered)
              DataRow(
                cells: [
                  DataCell(
                    Text(
                      row['name'].toString(),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  DataCell(Text('${row['units']}')),
                  DataCell(Text('${row['occupied']}')),
                  DataCell(
                    Text('${(row['occupancy'] as num).toStringAsFixed(1)} %'),
                  ),
                  DataCell(Text(_montant(row['expected']))),
                  DataCell(Text(_montant(row['paid']))),
                  DataCell(Text(_montant(row['unpaid']))),
                  DataCell(Text(_montant(row['charges']))),
                  DataCell(Text(_montant(row['expense']))),
                  DataCell(Text(_montant(row['net']))),
                  DataCell(
                    Text('${(row['recovery'] as num).toStringAsFixed(1)} %'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _classements(DateTimeRange period) {
    final payments = _statsPaiements(
      period,
    ).where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION').toList();
    final byBuilding = <String, int>{};
    final byUnit = <String, int>{};
    final byTenantUnpaid = <String, int>{};
    final byTenantDelay = <String, int>{};
    final expenseCategories = <String, int>{};
    for (final payment in payments) {
      final unit = _chercher(
        _logements,
        (e) => e['id']?.toString() == payment['logement_id']?.toString(),
      );
      final building = _chercher(
        _immeubles,
        (e) => e['id']?.toString() == unit?['immeuble_id']?.toString(),
      );
      final key = building?['nom']?.toString() ?? 'Immeuble';
      byBuilding[key] = (byBuilding[key] ?? 0) + _nombre(payment['montant']);
      final unitLabel =
          '${building?['nom'] ?? ''} · ${unit?['reference'] ?? ''}';
      byUnit[unitLabel] =
          (byUnit[unitLabel] ?? 0) + _nombre(payment['montant']);
    }
    for (final due in _statsEcheances(period)) {
      final id = due['locataire_id']?.toString() ?? '';
      byTenantUnpaid[id] =
          (byTenantUnpaid[id] ?? 0) + _nombre(due['montant_restant']);
      byTenantDelay[id] = [
        byTenantDelay[id] ?? 0,
        _nombre(due['jours_retard']),
      ].reduce((a, b) => a > b ? a : b);
    }
    for (final expense in _statsDepenses(period)) {
      final category = expense['categorie']?.toString() ?? 'AUTRE';
      expenseCategories[category] =
          (expenseCategories[category] ?? 0) + _nombre(expense['montant']);
    }
    List<MapEntry<String, int>> top(Map<String, int> values) =>
        values.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    Widget rank(
      String title,
      List<MapEntry<String, int>> values, {
      MapEntry<String, int> Function(MapEntry<String, int>)? transform,
    }) => _panneau(
      titre: title,
      sousTitre: '5 premières lignes',
      contenu: values.isEmpty
          ? _messageVide('Aucune donnée.')
          : Column(
              children: [
                for (final item in values.take(5))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(
                      transform?.call(item).key ?? item.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: Text(
                      '${_montant(item.value)} FCFA',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    onTap: () => _ouvrirDetails({
                      'élément': item.key,
                      'montant': item.value,
                    }, title),
                  ),
              ],
            ),
    );
    final tenantsByUnpaid = top(
      byTenantUnpaid,
    ).map((entry) => MapEntry(_nomTenant(entry.key), entry.value)).toList();
    final tenantsByDelay = top(
      byTenantDelay,
    ).map((entry) => MapEntry(_nomTenant(entry.key), entry.value)).toList();
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth >= 900
            ? (constraints.maxWidth - 12) / 2
            : constraints.maxWidth;
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(
              width: width,
              child: rank('Top 5 immeubles par revenus', top(byBuilding)),
            ),
            SizedBox(
              width: width,
              child: rank('Top 5 logements par revenus', top(byUnit)),
            ),
            SizedBox(
              width: width,
              child: rank('Top 5 impayés par locataire', tenantsByUnpaid),
            ),
            SizedBox(
              width: width,
              child: rank(
                'Top 5 retards les plus longs',
                tenantsByDelay,
                transform: (entry) =>
                    MapEntry('${entry.key} · ${entry.value} j', entry.value),
              ),
            ),
            SizedBox(
              width: width,
              child: rank(
                'Top 5 catégories de dépenses',
                top(expenseCategories),
              ),
            ),
          ],
        );
      },
    );
  }

  String _nomTenant(String id) {
    final row = _chercher(_locataires, (e) => e['id']?.toString() == id);
    return '${row?['prenom'] ?? ''} ${row?['nom'] ?? ''}'.trim().isEmpty
        ? 'Locataire'
        : '${row?['prenom'] ?? ''} ${row?['nom'] ?? ''}'.trim();
  }

  Widget _tableauImpayes(List<Map<String, dynamic>> dues) {
    final rows = dues.where((e) => _nombre(e['montant_restant']) > 0).toList()
      ..sort(
        (a, b) =>
            _nombre(b['jours_retard']).compareTo(_nombre(a['jours_retard'])),
      );
    return _panneau(
      titre: 'Impayés par locataire',
      sousTitre: '${rows.length} échéance(s) à régler',
      contenu: rows.isEmpty
          ? _messageVide('Aucun impayé pour la période.')
          : Column(children: [for (final row in rows) _ligneEcheance(row)]),
    );
  }

  Future<Uint8List> _pdfStatistiques() async {
    final period = _bornesStats();
    final dues = _statsEcheances(period);
    final payments = _statsPaiements(period);
    final costs = _statsDepenses(period);
    final gross = payments
        .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
        .fold<int>(0, (s, p) => s + _nombre(p['montant']));
    final expense = _somme(costs, 'montant');
    final font = pw.Font.ttf(
      await DefaultAssetBundle.of(
        context,
      ).load('assets/fonts/Roboto-Regular.ttf'),
    );
    final pdf = pw.Document(
      theme: pw.ThemeData.withFont(base: font, bold: font),
    );
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        build: (_) => [
          pw.Text(
            'DIVINA LLC',
            style: pw.TextStyle(
              fontSize: 18,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.red900,
            ),
          ),
          pw.Text(
            'Statistiques immobilières · ${_titreProprietaire(_proprietaireId)}',
          ),
          pw.Text(
            'Période : ${_jour(period.start)} – ${_jour(period.end)} · Généré le ${_jour(DateTime.now())}',
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: const ['Indicateur', 'Montant / valeur'],
            data: [
              [
                'Loyers attendus',
                '${_montant(_somme(dues, 'montant_attendu'))} FCFA',
              ],
              [
                'Loyers encaissés',
                '${_montant(_somme(dues, 'montant_paye'))} FCFA',
              ],
              [
                'Loyers impayés',
                '${_montant(_somme(dues, 'montant_restant'))} FCFA',
              ],
              ['Revenus bruts', '${_montant(gross)} FCFA'],
              ['Dépenses immobilières', '${_montant(expense)} FCFA'],
              ['Bénéfice net', '${_montant(gross - expense)} FCFA'],
            ],
          ),
          pw.SizedBox(height: 14),
          pw.Text(
            'Synthèse graphique : revenus ${_montant(gross)} FCFA · dépenses ${_montant(expense)} FCFA',
          ),
          pw.SizedBox(height: 8),
          pw.Row(
            children: [
              pw.Expanded(
                flex: gross.clamp(1, 1000000000),
                child: pw.Container(height: 18, color: PdfColors.green600),
              ),
              pw.SizedBox(width: 4),
              pw.Expanded(
                flex: expense.clamp(1, 1000000000),
                child: pw.Container(height: 18, color: PdfColors.red600),
              ),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: const [
              'Locataire',
              'Échéance',
              'Attendu',
              'Payé',
              'Restant',
              'Retard',
            ],
            data: dues
                .where((e) => _nombre(e['montant_restant']) > 0)
                .map(
                  (e) => [
                    _nomTenant(e['locataire_id']?.toString() ?? ''),
                    _jour(e['date_limite']),
                    '${_montant(e['montant_attendu'])} FCFA',
                    '${_montant(e['montant_paye'])} FCFA',
                    '${_montant(e['montant_restant'])} FCFA',
                    '${_nombre(e['jours_retard'])} j',
                  ],
                )
                .toList(),
          ),
        ],
      ),
    );
    return pdf.save();
  }

  Future<void> _exporterPdfStats() async {
    try {
      final bytes = await _pdfStatistiques();
      await Printing.sharePdf(
        bytes: bytes,
        filename: 'statistiques-immobilier.pdf',
      );
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export PDF impossible : ${texteErreur(error)}'),
          ),
        );
    }
  }

  Future<void> _imprimerStats() async {
    try {
      final bytes = await _pdfStatistiques();
      await Printing.layoutPdf(onLayout: (_) async => bytes);
    } catch (error) {
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Impression impossible : ${texteErreur(error)}'),
          ),
        );
    }
  }

  Future<void> _exporterExcelStats() async {
    try {
      final period = _bornesStats();
      final dues = _statsEcheances(period);
      final payments = _statsPaiements(period);
      final costs = _statsDepenses(period);
      final rows = <List<Object?>>[
        ['Période', '${_jour(period.start)} - ${_jour(period.end)}'],
        ['Propriétaire', _titreProprietaire(_proprietaireId)],
        ['Loyers attendus', _somme(dues, 'montant_attendu')],
        ['Loyers encaissés', _somme(dues, 'montant_paye')],
        ['Loyers restant à payer', _somme(dues, 'montant_restant')],
        [
          'Revenus immobiliers',
          payments
              .where((p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION')
              .fold<int>(0, (s, p) => s + _nombre(p['montant'])),
        ],
        ['Dépenses immobilières', _somme(costs, 'montant')],
        [
          'Bénéfice net',
          payments
                  .where(
                    (p) => p['sens'] == 'ENTREE' && p['nature'] != 'CAUTION',
                  )
                  .fold<int>(0, (s, p) => s + _nombre(p['montant'])) -
              _somme(costs, 'montant'),
        ],
      ];
      final excel = creerClasseurExcel(
        headers: const ['Indicateur', 'Valeur'],
        rows: rows,
        nomFeuille: 'Statistiques immobilier',
      );
      const name = 'statistiques-immobilier.xlsx';
      await SharePlus.instance.share(
        ShareParams(
          title: 'Statistiques immobilières',
          files: [
            XFile.fromData(
              excel,
              name: name,
              mimeType:
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            ),
          ],
          fileNameOverrides: const [name],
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

  Widget _champ(
    TextEditingController controller,
    String label, {
    bool nombre = false,
    int lignes = 1,
  }) => TextField(
    controller: controller,
    maxLines: lignes,
    keyboardType: nombre ? TextInputType.number : TextInputType.text,
    decoration: InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
      isDense: true,
    ),
  );

  Future<void> _nouvelImmeuble() async {
    if (!_peutGerer || _proprietaireId == null) return;
    final name = TextEditingController();
    final address = TextEditingController();
    final location = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Nouvel immeuble'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _champ(name, 'Nom de l’immeuble'),
              const SizedBox(height: 10),
              _champ(address, 'Adresse'),
              const SizedBox(height: 10),
              _champ(location, 'Ville / localisation'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('ENREGISTRER'),
          ),
        ],
      ),
    );
    if (ok == true && name.text.trim().isNotEmpty) {
      await _executerAction(
        () => Supa.creerImmeubleImmobilier({
          'proprietaire_id': _proprietaireId,
          'nom': name.text.trim(),
          'adresse': address.text.trim(),
          'localisation': location.text.trim(),
        }),
        'Immeuble enregistré.',
      );
    } else if (ok == true) {
      _message('Le nom de l’immeuble est obligatoire.');
    }
    name.dispose();
    address.dispose();
    location.dispose();
  }

  Future<void> _nouveauLogement() async {
    if (!_peutGerer || _immeubles.isEmpty || _proprietaireId == null) {
      _message('Créez d’abord un immeuble.');
      return;
    }
    final reference = TextEditingController();
    final floor = TextEditingController();
    final rent = TextEditingController();
    String? buildingId = _immeubles.first['id']?.toString();
    String kind = 'APPARTEMENT';
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Nouveau logement'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: buildingId,
                    decoration: const InputDecoration(labelText: 'Immeuble'),
                    items: [
                      for (final e in _immeubles)
                        DropdownMenuItem(
                          value: e['id'].toString(),
                          child: Text(e['nom'].toString()),
                        ),
                    ],
                    onChanged: (v) => refresh(() => buildingId = v),
                  ),
                  const SizedBox(height: 10),
                  _champ(reference, 'Référence du logement'),
                  const SizedBox(height: 10),
                  _champ(floor, 'Étage'),
                  const SizedBox(height: 10),
                  _champ(rent, 'Loyer mensuel (FCFA)', nombre: true),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: kind,
                    decoration: const InputDecoration(
                      labelText: 'Type de logement',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'APPARTEMENT',
                        child: Text('Appartement'),
                      ),
                      DropdownMenuItem(value: 'STUDIO', child: Text('Studio')),
                      DropdownMenuItem(value: 'MAISON', child: Text('Maison')),
                      DropdownMenuItem(
                        value: 'LOCAL_COMMERCIAL',
                        child: Text('Local commercial'),
                      ),
                      DropdownMenuItem(value: 'AUTRE', child: Text('Autre')),
                    ],
                    onChanged: (v) => refresh(() => kind = v ?? kind),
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
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    final montant = int.tryParse(rent.text.replaceAll(RegExp(r'[^0-9]'), ''));
    if (ok == true &&
        buildingId != null &&
        reference.text.trim().isNotEmpty &&
        montant != null) {
      await _executerAction(
        () => Supa.creerLogementImmobilier({
          'proprietaire_id': _proprietaireId,
          'immeuble_id': buildingId,
          'reference': reference.text.trim(),
          'etage': floor.text.trim(),
          'type_logement': kind,
          'loyer_mensuel': montant,
        }),
        'Logement enregistré.',
      );
    }
    reference.dispose();
    floor.dispose();
    rent.dispose();
  }

  Future<void> _nouveauLocataire() async {
    if (!_peutGerer || _logementsActifs.isEmpty || _proprietaireId == null) {
      _message('Créez d’abord un logement disponible.');
      return;
    }
    final prenom = TextEditingController();
    final nom = TextEditingController();
    final phone = TextEditingController();
    final whatsapp = TextEditingController();
    final email = TextEditingController();
    final deposit = TextEditingController();
    String? unit = _logementsActifs.first['id']?.toString();
    final entryDate = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Nouveau locataire'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: unit,
                    decoration: const InputDecoration(labelText: 'Logement'),
                    items: [
                      for (final e in _logementsActifs)
                        DropdownMenuItem(
                          value: e['id'].toString(),
                          child: Text(
                            '${_nomImmeublePourUnit(e)} · ${e['reference']}',
                          ),
                        ),
                    ],
                    onChanged: (v) => refresh(() => unit = v),
                  ),
                  const SizedBox(height: 10),
                  _champ(prenom, 'Prénom'),
                  const SizedBox(height: 10),
                  _champ(nom, 'Nom'),
                  const SizedBox(height: 10),
                  _champ(phone, 'Téléphone'),
                  const SizedBox(height: 10),
                  _champ(whatsapp, 'WhatsApp'),
                  const SizedBox(height: 10),
                  _champ(email, 'E-mail'),
                  const SizedBox(height: 10),
                  _champ(deposit, 'Caution prévue (FCFA)', nombre: true),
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
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    final caution =
        int.tryParse(deposit.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    if (ok == true &&
        unit != null &&
        prenom.text.trim().isNotEmpty &&
        nom.text.trim().isNotEmpty) {
      await _executerAction(
        () => Supa.creerLocataireImmobilier({
          'proprietaire_id': _proprietaireId,
          'logement_id': unit,
          'prenom': prenom.text.trim(),
          'nom': nom.text.trim(),
          'telephone': phone.text.trim(),
          'whatsapp': whatsapp.text.trim(),
          'email': email.text.trim(),
          'montant_caution': caution,
          'date_entree': entryDate.toIso8601String().split('T').first,
        }),
        'Locataire enregistré.',
      );
    }
    for (final c in [prenom, nom, phone, whatsapp, email, deposit]) {
      c.dispose();
    }
  }

  String _nomImmeublePourUnit(Map<String, dynamic> unit) =>
      _chercher(
        _immeubles,
        (e) => e['id']?.toString() == unit['immeuble_id']?.toString(),
      )?['nom']?.toString() ??
      'Immeuble';

  Future<void> _nouveauContrat() async {
    if (!_peutGerer || _locatairesActifs.isEmpty || _proprietaireId == null) {
      _message('Créez d’abord un profil locataire.');
      return;
    }
    final rent = TextEditingController();
    final deposit = TextEditingController();
    final today = DateTime.now();
    DateTime start = today;
    DateTime end = DateTime(today.year + 1, today.month, today.day);
    DateTime firstDue = today;
    String? tenantId = _locatairesActifs.first['id']?.toString();
    String frequency = 'MENSUELLE';
    Future<void> pick(
      StateSetter refresh,
      DateTime initial,
      ValueChanged<DateTime> set,
    ) async {
      final date = await showDatePicker(
        context: context,
        initialDate: initial,
        firstDate: DateTime(2000),
        lastDate: DateTime(today.year + 20),
      );
      if (date != null) refresh(() => set(date));
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Nouveau contrat'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: tenantId,
                    decoration: const InputDecoration(labelText: 'Locataire'),
                    items: [
                      for (final e in _locatairesActifs)
                        DropdownMenuItem(
                          value: e['id'].toString(),
                          child: Text('${e['prenom']} ${e['nom']}'),
                        ),
                    ],
                    onChanged: (v) => refresh(() => tenantId = v),
                  ),
                  const SizedBox(height: 10),
                  _champ(rent, 'Loyer mensuel (FCFA)', nombre: true),
                  const SizedBox(height: 10),
                  _champ(deposit, 'Caution (FCFA)', nombre: true),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: frequency,
                    decoration: const InputDecoration(labelText: 'Fréquence'),
                    items: const [
                      DropdownMenuItem(
                        value: 'MENSUELLE',
                        child: Text('Mensuelle'),
                      ),
                      DropdownMenuItem(
                        value: 'TRIMESTRIELLE',
                        child: Text('Trimestrielle'),
                      ),
                      DropdownMenuItem(
                        value: 'SEMESTRIELLE',
                        child: Text('Semestrielle'),
                      ),
                      DropdownMenuItem(
                        value: 'ANNUELLE',
                        child: Text('Annuelle'),
                      ),
                    ],
                    onChanged: (v) => refresh(() => frequency = v ?? frequency),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 4,
                    children: [
                      TextButton(
                        onPressed: () => pick(refresh, start, (v) => start = v),
                        child: Text('Début ${_jour(start)}'),
                      ),
                      TextButton(
                        onPressed: () => pick(refresh, end, (v) => end = v),
                        child: Text('Fin ${_jour(end)}'),
                      ),
                      TextButton(
                        onPressed: () =>
                            pick(refresh, firstDue, (v) => firstDue = v),
                        child: Text('1re échéance ${_jour(firstDue)}'),
                      ),
                    ],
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
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    final amount = int.tryParse(rent.text.replaceAll(RegExp(r'[^0-9]'), ''));
    if (ok == true && tenantId != null && amount != null && amount > 0) {
      final tenant = _chercher(
        _locatairesActifs,
        (e) => e['id']?.toString() == tenantId,
      );
      if (tenant != null) {
        await _executerAction(() async {
          await Supa.creerContratImmobilier({
            'proprietaire_id': _proprietaireId,
            'locataire_id': tenantId,
            'logement_id': tenant['logement_id'],
            'date_debut': start.toIso8601String().split('T').first,
            'date_fin': end.toIso8601String().split('T').first,
            'premiere_echeance': firstDue.toIso8601String().split('T').first,
            'loyer_mensuel': amount,
            'montant_caution':
                int.tryParse(deposit.text.replaceAll(RegExp(r'[^0-9]'), '')) ??
                0,
            'frequence': frequency,
          });
          await Supa.genererEcheancesImmobilier(_proprietaireId!);
        }, 'Contrat et échéances enregistrés.');
      }
    }
    rent.dispose();
    deposit.dispose();
  }

  Future<void> _enregistrerPaiement() async {
    if (!_peutGerer || _proprietaireId == null || _locatairesActifs.isEmpty) {
      _message('Aucun locataire actif à encaisser.');
      return;
    }
    final amount = TextEditingController();
    final reference = TextEditingController();
    final note = TextEditingController();
    String? tenantId = _locatairesActifs.first['id']?.toString();
    String nature = 'LOYER';
    String mode = 'ESPECE';
    String? dueId;
    String? billId;
    String? originalPaymentId;
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) {
          final tenantDues = _echeances
              .where(
                (e) =>
                    e['locataire_id']?.toString() == tenantId &&
                    _nombre(e['montant_restant']) > 0,
              )
              .toList();
          final tenantBills = _factures
              .where(
                (e) =>
                    e['locataire_id']?.toString() == tenantId &&
                    _nombre(e['montant_restant']) > 0 &&
                    e['nature'] == nature,
              )
              .toList();
          final originals = _paiements
              .where(
                (e) =>
                    e['locataire_id']?.toString() == tenantId &&
                    e['sens'] == 'ENTREE' &&
                    e['nature'] != 'REMBOURSEMENT',
              )
              .toList();
          return AlertDialog(
            title: const Text('Enregistrer un paiement immobilier'),
            content: SizedBox(
              width: 460,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: tenantId,
                      decoration: const InputDecoration(labelText: 'Locataire'),
                      items: [
                        for (final e in _locatairesActifs)
                          DropdownMenuItem(
                            value: e['id'].toString(),
                            child: Text('${e['prenom']} ${e['nom']}'),
                          ),
                      ],
                      onChanged: (v) => refresh(() {
                        tenantId = v;
                        dueId = null;
                        billId = null;
                        originalPaymentId = null;
                      }),
                    ),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: nature,
                      decoration: const InputDecoration(labelText: 'Nature'),
                      items: const [
                        DropdownMenuItem(value: 'LOYER', child: Text('Loyer')),
                        DropdownMenuItem(
                          value: 'CAUTION',
                          child: Text('Caution'),
                        ),
                        DropdownMenuItem(value: 'EAU', child: Text('Eau')),
                        DropdownMenuItem(
                          value: 'ELECTRICITE',
                          child: Text('Électricité'),
                        ),
                        DropdownMenuItem(
                          value: 'AUTRE_CHARGE',
                          child: Text('Autres charges'),
                        ),
                        DropdownMenuItem(
                          value: 'REMBOURSEMENT',
                          child: Text('Remboursement'),
                        ),
                      ],
                      onChanged: (v) => refresh(() {
                        nature = v ?? nature;
                        dueId = null;
                        billId = null;
                        originalPaymentId = null;
                      }),
                    ),
                    if (nature == 'LOYER') ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: dueId,
                        decoration: const InputDecoration(
                          labelText: 'Échéance à régler',
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Paiement anticipé / non affecté'),
                          ),
                          for (final e in tenantDues)
                            DropdownMenuItem<String?>(
                              value: e['id'].toString(),
                              child: Text(
                                '${_jour(e['date_limite'])} · reste ${_montant(e['montant_restant'])} FCFA',
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          refresh(() {
                            dueId = v;
                          });
                          if (v != null) {
                            final due = _chercher(
                              tenantDues,
                              (e) => e['id'].toString() == v,
                            );
                            if (due != null && amount.text.isEmpty)
                              amount.text = _nombre(
                                due['montant_restant'],
                              ).toString();
                          }
                        },
                      ),
                    ],
                    if (const {
                          'EAU',
                          'ELECTRICITE',
                          'AUTRE_CHARGE',
                        }.contains(nature) &&
                        tenantBills.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: billId,
                        decoration: const InputDecoration(
                          labelText: 'Facture à régler',
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Paiement non affecté'),
                          ),
                          for (final e in tenantBills)
                            DropdownMenuItem<String?>(
                              value: e['id'].toString(),
                              child: Text(
                                '${e['libelle']} · ${_montant(e['montant_restant'])} FCFA',
                              ),
                            ),
                        ],
                        onChanged: (v) {
                          refresh(() => billId = v);
                          if (v != null) {
                            final bill = _chercher(
                              tenantBills,
                              (e) => e['id'].toString() == v,
                            );
                            if (bill != null && amount.text.isEmpty)
                              amount.text = _nombre(
                                bill['montant_restant'],
                              ).toString();
                          }
                        },
                      ),
                    ],
                    if (nature == 'REMBOURSEMENT') ...[
                      const SizedBox(height: 10),
                      DropdownButtonFormField<String?>(
                        initialValue: originalPaymentId,
                        decoration: const InputDecoration(
                          labelText: 'Paiement d’origine',
                        ),
                        items: [
                          for (final e in originals)
                            DropdownMenuItem<String?>(
                              value: e['id'].toString(),
                              child: Text(
                                '${e['nature']} · ${_jour(e['date_paiement'])} · ${_montant(e['montant'])} FCFA',
                              ),
                            ),
                        ],
                        onChanged: (v) => refresh(() {
                          originalPaymentId = v;
                        }),
                      ),
                    ],
                    const SizedBox(height: 10),
                    _champ(amount, 'Montant (FCFA)', nombre: true),
                    const SizedBox(height: 10),
                    DropdownButtonFormField<String>(
                      initialValue: mode,
                      decoration: const InputDecoration(
                        labelText: 'Mode de paiement',
                      ),
                      items: const [
                        DropdownMenuItem(
                          value: 'ESPECE',
                          child: Text('Espèces'),
                        ),
                        DropdownMenuItem(
                          value: 'MOMO',
                          child: Text('Mobile Money'),
                        ),
                        DropdownMenuItem(
                          value: 'ORANGE_MONEY',
                          child: Text('Orange Money'),
                        ),
                        DropdownMenuItem(
                          value: 'VIREMENT',
                          child: Text('Virement'),
                        ),
                        DropdownMenuItem(value: 'AUTRE', child: Text('Autre')),
                      ],
                      onChanged: (v) => refresh(() => mode = v ?? mode),
                    ),
                    const SizedBox(height: 8),
                    TextButton.icon(
                      onPressed: () async {
                        final picked = await showDatePicker(
                          context: dialogContext,
                          initialDate: date,
                          firstDate: DateTime(2000),
                          lastDate: DateTime(DateTime.now().year + 2),
                        );
                        if (picked != null) refresh(() => date = picked);
                      },
                      icon: const Icon(Icons.calendar_month),
                      label: Text('Date : ${_jour(date)}'),
                    ),
                    const SizedBox(height: 8),
                    _champ(reference, 'Référence de transaction'),
                    const SizedBox(height: 8),
                    _champ(note, 'Observation', lignes: 2),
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
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('ENREGISTRER'),
              ),
            ],
          );
        },
      ),
    );
    final value = int.tryParse(amount.text.replaceAll(RegExp(r'[^0-9]'), ''));
    if (ok == true &&
        tenantId != null &&
        value != null &&
        value > 0 &&
        (nature != 'REMBOURSEMENT' || originalPaymentId != null)) {
      final tenant = _chercher(
        _locatairesActifs,
        (e) => e['id']?.toString() == tenantId,
      );
      if (tenant != null) {
        await _executerAction(
          () => Supa.enregistrerPaiementImmobilier(
            cleOperation: const Uuid().v4(),
            proprietaireId: _proprietaireId!,
            locataireId: tenantId!,
            logementId: tenant['logement_id'].toString(),
            echeanceId: dueId,
            factureId: billId,
            nature: nature,
            sens: nature == 'REMBOURSEMENT' ? 'SORTIE' : 'ENTREE',
            montant: value,
            datePaiement: date,
            modePaiement: mode,
            referenceTransaction: reference.text.trim(),
            observations: note.text.trim(),
            remboursementDe: originalPaymentId,
          ),
          'Paiement enregistré dans la trésorerie.',
        );
      }
    } else if (ok == true) {
      _message('Vérifiez le locataire, le montant et le paiement d’origine.');
    }
    amount.dispose();
    reference.dispose();
    note.dispose();
  }

  Future<void> _nouvelleFacture() async {
    if (_proprietaireId == null || _locatairesActifs.isEmpty) {
      _message('Aucun locataire actif pour cette facture.');
      return;
    }
    final label = TextEditingController();
    final amount = TextEditingController();
    String nature = 'EAU';
    String? tenantId = _locatairesActifs.first['id']?.toString();
    DateTime due = DateTime.now().add(const Duration(days: 7));
    PlatformFile? file;
    Uint8List? fileBytes;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Importer une facture'),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: tenantId,
                    decoration: const InputDecoration(labelText: 'Locataire'),
                    items: [
                      for (final e in _locatairesActifs)
                        DropdownMenuItem(
                          value: e['id'].toString(),
                          child: Text('${e['prenom']} ${e['nom']}'),
                        ),
                    ],
                    onChanged: (v) => refresh(() => tenantId = v),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: nature,
                    decoration: const InputDecoration(labelText: 'Nature'),
                    items: const [
                      DropdownMenuItem(value: 'EAU', child: Text('Eau')),
                      DropdownMenuItem(
                        value: 'ELECTRICITE',
                        child: Text('Électricité'),
                      ),
                      DropdownMenuItem(
                        value: 'AUTRE_CHARGE',
                        child: Text('Autres charges'),
                      ),
                    ],
                    onChanged: (v) => refresh(() => nature = v ?? nature),
                  ),
                  const SizedBox(height: 10),
                  _champ(label, 'Libellé de la facture'),
                  const SizedBox(height: 10),
                  _champ(amount, 'Montant (FCFA)', nombre: true),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () async {
                      final selection = await FilePicker.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: const [
                          'pdf',
                          'jpg',
                          'jpeg',
                          'png',
                          'webp',
                        ],
                      );
                      if (selection.isNotEmpty) {
                        final selectedFile = selection.first;
                        final bytes = await selectedFile.readAsBytes();
                        refresh(() {
                          file = selectedFile;
                          fileBytes = bytes;
                        });
                      }
                    },
                    icon: const Icon(Icons.attach_file),
                    label: Text(file?.name ?? 'Joindre PDF ou image'),
                  ),
                  TextButton.icon(
                    onPressed: () async {
                      final chosen = await showDatePicker(
                        context: dialogContext,
                        initialDate: due,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(DateTime.now().year + 5),
                      );
                      if (chosen != null) refresh(() => due = chosen);
                    },
                    icon: const Icon(Icons.event),
                    label: Text('Échéance : ${_jour(due)}'),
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
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    final value = int.tryParse(amount.text.replaceAll(RegExp(r'[^0-9]'), ''));
    final tenant = tenantId == null
        ? null
        : _chercher(_locatairesActifs, (e) => e['id']?.toString() == tenantId);
    if (ok == true &&
        tenant != null &&
        value != null &&
        value > 0 &&
        label.text.trim().isNotEmpty) {
      await _executerAction(() async {
        String? path;
        if (file != null && fileBytes != null && fileBytes!.isNotEmpty) {
          final extension = file!.extension?.toLowerCase() ?? 'pdf';
          final mime = extension == 'pdf'
              ? 'application/pdf'
              : extension == 'png'
              ? 'image/png'
              : extension == 'webp'
              ? 'image/webp'
              : 'image/jpeg';
          path = await Supa.televerserDocumentImmobilier(
            proprietaireId: _proprietaireId!,
            nomFichier: file!.name,
            contenu: fileBytes!,
            typeContenu: mime,
          );
        }
        await Supa.creerFactureImmobiliere({
          'proprietaire_id': _proprietaireId,
          'locataire_id': tenantId,
          'logement_id': tenant['logement_id'],
          'nature': nature,
          'libelle': label.text.trim(),
          'date_limite': due.toIso8601String().split('T').first,
          'montant': value,
          'document_path': path,
        });
      }, 'Facture ajoutée au suivi immobilier.');
    } else if (ok == true) {
      _message('Renseignez le locataire, le libellé et un montant valide.');
    }
    label.dispose();
    amount.dispose();
  }

  Future<void> _nouvelleDepense() async {
    if (!_peutGerer || _proprietaireId == null) return;
    final description = TextEditingController();
    final amount = TextEditingController();
    final reference = TextEditingController();
    String category = 'ENTRETIEN';
    String mode = 'ESPECE';
    String? buildingId;
    String? unitId;
    DateTime date = DateTime.now();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refresh) => AlertDialog(
          title: const Text('Nouvelle dépense immobilière'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _champ(description, 'Description'),
                  const SizedBox(height: 10),
                  _champ(amount, 'Montant (FCFA)', nombre: true),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: category,
                    decoration: const InputDecoration(labelText: 'Catégorie'),
                    items: const [
                      DropdownMenuItem(
                        value: 'ENTRETIEN',
                        child: Text('Entretien'),
                      ),
                      DropdownMenuItem(
                        value: 'REPARATIONS',
                        child: Text('Réparations'),
                      ),
                      DropdownMenuItem(value: 'EAU', child: Text('Eau')),
                      DropdownMenuItem(
                        value: 'ELECTRICITE',
                        child: Text('Électricité'),
                      ),
                      DropdownMenuItem(
                        value: 'CARBURANT',
                        child: Text('Carburant'),
                      ),
                      DropdownMenuItem(
                        value: 'SECURITE',
                        child: Text('Sécurité'),
                      ),
                      DropdownMenuItem(
                        value: 'PERSONNEL',
                        child: Text('Personnel'),
                      ),
                      DropdownMenuItem(value: 'TAXES', child: Text('Taxes')),
                      DropdownMenuItem(value: 'AUTRE', child: Text('Autre')),
                    ],
                    onChanged: (v) => refresh(() => category = v ?? category),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String?>(
                    initialValue: buildingId,
                    decoration: const InputDecoration(
                      labelText: 'Immeuble (optionnel)',
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Tous les immeubles'),
                      ),
                      for (final e in _immeubles)
                        DropdownMenuItem<String?>(
                          value: e['id'].toString(),
                          child: Text(e['nom'].toString()),
                        ),
                    ],
                    onChanged: (v) => refresh(() {
                      buildingId = v;
                      unitId = null;
                    }),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String?>(
                    initialValue: unitId,
                    decoration: const InputDecoration(
                      labelText: 'Logement (optionnel)',
                    ),
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Aucun logement'),
                      ),
                      for (final e in _logements.where(
                        (e) =>
                            buildingId == null ||
                            e['immeuble_id']?.toString() == buildingId,
                      ))
                        DropdownMenuItem<String?>(
                          value: e['id'].toString(),
                          child: Text(e['reference'].toString()),
                        ),
                    ],
                    onChanged: (v) => refresh(() => unitId = v),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue: mode,
                    decoration: const InputDecoration(
                      labelText: 'Mode de paiement',
                    ),
                    items: const [
                      DropdownMenuItem(value: 'ESPECE', child: Text('Espèces')),
                      DropdownMenuItem(
                        value: 'MOMO',
                        child: Text('Mobile Money'),
                      ),
                      DropdownMenuItem(
                        value: 'ORANGE_MONEY',
                        child: Text('Orange Money'),
                      ),
                      DropdownMenuItem(
                        value: 'VIREMENT',
                        child: Text('Virement'),
                      ),
                      DropdownMenuItem(value: 'AUTRE', child: Text('Autre')),
                    ],
                    onChanged: (v) => refresh(() => mode = v ?? mode),
                  ),
                  const SizedBox(height: 8),
                  TextButton.icon(
                    onPressed: () async {
                      final value = await showDatePicker(
                        context: dialogContext,
                        initialDate: date,
                        firstDate: DateTime(2000),
                        lastDate: DateTime(DateTime.now().year + 5),
                      );
                      if (value != null) refresh(() => date = value);
                    },
                    icon: const Icon(Icons.calendar_month),
                    label: Text('Date : ${_jour(date)}'),
                  ),
                  _champ(reference, 'Référence de transaction'),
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
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    final value = int.tryParse(amount.text.replaceAll(RegExp(r'[^0-9]'), ''));
    if (ok == true &&
        value != null &&
        value > 0 &&
        description.text.trim().isNotEmpty) {
      await _executerAction(
        () => Supa.enregistrerDepenseImmobiliere(
          cleOperation: const Uuid().v4(),
          proprietaireId: _proprietaireId!,
          immeubleId: buildingId,
          logementId: unitId,
          categorie: category,
          description: description.text.trim(),
          montant: value,
          dateDepense: date,
          modePaiement: mode,
          referenceTransaction: reference.text.trim(),
        ),
        'Dépense enregistrée dans la trésorerie.',
      );
    }
    description.dispose();
    amount.dispose();
    reference.dispose();
  }

  Future<void> _executerAction(
    Future<Object?> Function() action,
    String succes,
  ) async {
    if (_enregistrement) return;
    setState(() => _enregistrement = true);
    try {
      await action();
      if (!mounted) return;
      await _charger(afficherChargement: false);
      if (mounted) _message(succes);
    } catch (error) {
      if (mounted) _message('Opération impossible : ${texteErreur(error)}');
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }
}
