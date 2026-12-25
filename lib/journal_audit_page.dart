import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'heure_cameroun.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

class JournalAuditPage extends StatefulWidget {
  const JournalAuditPage({super.key});

  @override
  State<JournalAuditPage> createState() => _JournalAuditPageState();
}

class _EvenementAudit {
  _EvenementAudit({
    required this.id,
    required this.date,
    required this.action,
    required this.acteur,
    required this.objetId,
    required this.avant,
    required this.apres,
  });

  factory _EvenementAudit.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final date = DateTime.tryParse(json['date_action']?.toString() ?? '');
    final action = json['action'];
    final acteur = json['acteur_nom'];
    final objetId = json['objet_id'];
    final avant = json['avant'];
    final apres = json['apres'];
    if (id is! int ||
        date == null ||
        action is! String ||
        acteur is! String ||
        (objetId != null && objetId is! String) ||
        (avant != null && avant is! Map) ||
        (apres != null && apres is! Map)) {
      throw const FormatException('Événement du journal invalide.');
    }
    return _EvenementAudit(
      id: id,
      date: date,
      action: action,
      acteur: acteur,
      objetId: objetId,
      avant: avant == null ? null : Map<String, dynamic>.from(avant),
      apres: apres == null ? null : Map<String, dynamic>.from(apres),
    );
  }

  final int id;
  final DateTime date;
  final String action;
  final String acteur;
  final String? objetId;
  final Map<String, dynamic>? avant;
  final Map<String, dynamic>? apres;
}

class _JournalAuditPageState extends State<JournalAuditPage> {
  static const _taillePage = 50;
  final _evenements = <_EvenementAudit>[];
  bool _chargement = false;
  bool _suiteDisponible = true;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    if (_chargement) return;
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final dernier = _evenements.isEmpty ? null : _evenements.last;
      final lignes = await Supa.getJournalAuditGlobal(
        limite: _taillePage,
        avantDate: dernier?.date,
        avantId: dernier?.id,
      );
      final nouveaux = lignes.map(_EvenementAudit.fromJson).toList();
      if (!mounted) return;
      setState(() {
        _evenements.addAll(nouveaux);
        _suiteDisponible = nouveaux.length == _taillePage;
      });
    } catch (error) {
      if (mounted) setState(() => _erreur = texteErreur(error));
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  String _libelleAction(String action) => switch (action) {
    'ARTICLE_CREE' => 'Article créé',
    'ARTICLE_SUPPRIME' => 'Article supprimé',
    'ARTICLE_ARCHIVE' => 'Article archivé',
    'ARTICLE_REACTIVE' => 'Article réactivé',
    'PRIX_ARTICLE_MODIFIE' => 'Prix d’article modifié',
    'STOCK_AJUSTE' => 'Stock ajusté',
    'TRANSFERT_EMPLOYE' => 'Employé transféré',
    'COMPTE_EMPLOYE_MODIFIE' => 'Compte employé modifié',
    'PARAMETRES_PRIX_MODIFIES' => 'Paramètres de prix modifiés',
    'GROUPE_CREE' => 'Groupe créé',
    'GROUPE_MODIFIE' => 'Groupe modifié',
    'GROUPE_DESACTIVE' => 'Groupe désactivé',
    'GROUPE_REACTIVE' => 'Groupe réactivé',
    _ => action,
  };

  Widget _details(String titre, Map<String, dynamic>? valeurs) {
    if (valeurs == null || valeurs.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(titre, style: const TextStyle(fontWeight: FontWeight.bold)),
          for (final valeur in valeurs.entries)
            SelectableText('${valeur.key} : ${valeur.value ?? '—'}'),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Journal d’audit global')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (_evenements.isEmpty && !_chargement && _erreur == null)
          const Text('Aucune action enregistrée.'),
        for (final evenement in _evenements)
          Card(
            child: ExpansionTile(
              title: Text(_libelleAction(evenement.action)),
              subtitle: Text(
                '${DateFormat('dd/MM/yyyy HH:mm').format(heureCameroun(evenement.date))}'
                ' · ${evenement.acteur}',
              ),
              children: [
                if (evenement.objetId != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: SelectableText('Identifiant : ${evenement.objetId}'),
                  ),
                _details('Avant', evenement.avant),
                _details('Après', evenement.apres),
              ],
            ),
          ),
        if (_erreur != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'Impossible de charger le journal : $_erreur',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ),
        if (_chargement)
          const Center(child: CircularProgressIndicator())
        else if (_erreur != null)
          TextButton(onPressed: _charger, child: const Text('RÉESSAYER'))
        else if (_suiteDisponible && _evenements.isNotEmpty)
          TextButton(onPressed: _charger, child: const Text('CHARGER PLUS')),
      ],
    ),
  );
}
