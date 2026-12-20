import 'dart:async';
import 'messages_erreur.dart';

import 'package:flutter/material.dart';
import 'app.dart';
import 'commandes_vente.dart';
import 'groupes.dart';
import 'liens_partage.dart';
import 'supabase_service.dart';
import 'suivi_ventes_jour.dart';
import 'heure_cameroun.dart';
import 'position_liste.dart';
import 'whatsapp.dart';

int _montant(Object? valeur) => valeur is num ? valeur.toInt() : 0;

String _heure(Object? valeur) {
  final instant = DateTime.tryParse(valeur?.toString() ?? '');
  if (instant == null) return '';
  final date = heureCameroun(instant);
  return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

class VentesJourPage extends StatefulWidget {
  const VentesJourPage({super.key, required this.role, this.onRapport});

  final String role;
  final VoidCallback? onRapport;

  @override
  State<VentesJourPage> createState() => _VentesJourPageState();
}

class _VentesJourPageState extends State<VentesJourPage> {
  List<Map<String, dynamic>> _commandes = [];
  List<Map<String, dynamic>> _ventes = [];
  late DateTime _jourSelectionne;
  String? _erreur;
  bool _chargement = true;
  int _generation = 0;
  final _positionCommandes = PositionListe();

  @override
  void initState() {
    super.initState();
    final jour = heureCameroun(DateTime.now());
    _jourSelectionne = DateTime(jour.year, jour.month, jour.day);
    unawaited(_charger());
  }

  @override
  void dispose() {
    _positionCommandes.dispose();
    super.dispose();
  }

  Future<void> _charger() async {
    final generation = ++_generation;
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    final debut = debutDateCameroun(_jourSelectionne);
    final fin = debut.add(const Duration(days: 1));
    try {
      final commandes = await Supa.getCommandesVentesJour(debut, fin);
      final ventes = widget.role == 'LIVREUR'
          ? <Map<String, dynamic>>[]
          : await Supa.getMesVentesDuJour(debutJour: debut, finJour: fin);
      if (!mounted || generation != _generation) return;
      setState(() {
        _commandes = commandes;
        _ventes = ventes;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  DateTime get _aujourdhui {
    final jour = heureCameroun(DateTime.now());
    return DateTime(jour.year, jour.month, jour.day);
  }

  void _changerJour(DateTime jour) {
    final selection = DateTime(jour.year, jour.month, jour.day);
    if (selection.isAfter(_aujourdhui)) return;
    setState(() => _jourSelectionne = selection);
    unawaited(_charger());
  }

  Future<void> _choisirJour() async {
    final jour = await showDatePicker(
      context: context,
      initialDate: _jourSelectionne,
      firstDate: DateTime(2000),
      lastDate: _aujourdhui,
    );
    if (jour != null && mounted) _changerJour(jour);
  }

  Future<void> _ouvrirCommande(Map<String, dynamic> commande) async {
    final position = _positionCommandes.capturer(commande['id'].toString());
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            DetailCommandeVentePage(commande: commande, role: widget.role),
      ),
    );
    if (!mounted) return;
    await _charger();
    if (mounted && _erreur == null)
      await _positionCommandes.restaurer(position);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.role == 'LIVREUR' ? 'Livraisons du jour' : 'Ventes du jour',
        ),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: widget.onRapport == null
            ? []
            : [
                IconButton(
                  tooltip: 'Rapport du jour',
                  onPressed: widget.onRapport,
                  icon: const Icon(Icons.assessment_outlined),
                ),
              ],
      ),
      body: SuiviVentesJour(
        ventes: _ventes,
        commandes: _commandes,
        maintenant: DateTime.utc(
          _jourSelectionne.year,
          _jourSelectionne.month,
          _jourSelectionne.day,
          12,
        ),
        chargement: _chargement,
        erreur: _erreur,
        actualiser: _charger,
        ouvrirCommande: widget.role == 'LIVREUR' ? null : _ouvrirCommande,
        positionCommandes: _positionCommandes,
        afficherFrais: true,
        estLivreur: widget.role == 'LIVREUR',
        masquerRetournees: true,
        role: widget.role,
        dateSelectionnee: _jourSelectionne,
        ouvrirCalendrier: _choisirJour,
        changerDate: _changerJour,
      ),
      floatingActionButton: widget.onRapport == null
          ? null
          : FloatingActionButton.extended(
              onPressed: widget.onRapport,
              icon: const Icon(Icons.assessment_outlined),
              label: const Text('RAPPORT DU JOUR'),
              backgroundColor: bleuNuit,
              foregroundColor: Colors.white,
            ),
    );
  }
}

class DepenseSaisie {
  const DepenseSaisie({
    required this.libelle,
    required this.montant,
    required this.modeRetrait,
    this.description = '',
    this.recompensee = false,
  });

  final String libelle;
  final int montant;
  final String modeRetrait; // ESPECE, MOMO
  final String description;
  final bool recompensee;
}

Future<DepenseSaisie?> saisirNouvelleDepense(
  BuildContext context, {
  bool autoriserRecompense = false,
}) async {
  final formulaire = GlobalKey<FormState>();
  final libelle = TextEditingController();
  final description = TextEditingController();
  final montant = TextEditingController();
  String modeRetrait = 'ESPECE'; // défaut
  var recompensee = false;

  final route = DialogRoute<DepenseSaisie>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(
        title: const Text('Nouvelle dépense'),
        content: SingleChildScrollView(
          child: Form(
            key: formulaire,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: libelle,
                  decoration: const InputDecoration(labelText: 'Libellé'),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Indiquez le motif de la dépense.'
                      : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: description,
                  maxLines: 3,
                  minLines: 1,
                  decoration: const InputDecoration(
                    labelText: 'Description (facultative)',
                  ),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: montant,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Montant FCFA'),
                  validator: (value) {
                    final parsed = int.tryParse(value?.trim() ?? '');
                    return parsed == null || parsed <= 0
                        ? 'Saisissez un montant supérieur à zéro.'
                        : null;
                  },
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  value: modeRetrait,
                  decoration: const InputDecoration(
                    labelText: 'Mode de retrait',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'ESPECE', child: Text('Espèces')),
                    DropdownMenuItem(
                      value: 'MOMO',
                      child: Text('Mobile Money'),
                    ),
                  ].toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => modeRetrait = value);
                    }
                  },
                ),
                if (autoriserRecompense)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Récompensé'),
                    value: recompensee,
                    onChanged: (value) =>
                        setDialogState(() => recompensee = value == true),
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
          ElevatedButton(
            onPressed: () {
              if (!formulaire.currentState!.validate()) return;
              Navigator.pop(
                dialogContext,
                DepenseSaisie(
                  libelle: libelle.text.trim(),
                  montant: int.parse(montant.text.trim()),
                  modeRetrait: modeRetrait,
                  description: description.text.trim(),
                  recompensee: recompensee,
                ),
              );
            },
            child: const Text('ENREGISTRER'),
          ),
        ],
      ),
    ),
  );
  final saisie = await Navigator.of(context, rootNavigator: true).push(route);
  await route.completed;
  libelle.dispose();
  description.dispose();
  montant.dispose();
  return saisie;
}

DateTime? _dateDepense(Map<String, dynamic> depense) {
  final date = lireHeureCameroun(
    depense['date_depense'] ?? depense['created_at'],
  );
  return date == null ? null : DateTime(date.year, date.month, date.day);
}

String? _nomCreateurDepense(Map<String, dynamic> depense) {
  final auteur = depense['auteur'];
  if (auteur is! Map) return null;
  final nom = [auteur['prenom'], auteur['nom']]
      .whereType<String>()
      .map((partie) => partie.trim())
      .where((partie) => partie.isNotEmpty)
      .join(' ');
  return nom.isEmpty ? null : nom;
}

/// Une dépense est archivée automatiquement un mois après sa date.
bool depenseArchivee(Map<String, dynamic> depense, DateTime maintenant) {
  final date = _dateDepense(depense);
  return date != null &&
      date.isBefore(
        DateTime(maintenant.year, maintenant.month - 1, maintenant.day),
      );
}

/// Suppression possible uniquement après 6 mois.
bool depenseSupprimable(Map<String, dynamic> depense, DateTime maintenant) {
  final date = _dateDepense(depense);
  return date != null &&
      !date.isAfter(
        DateTime(maintenant.year, maintenant.month - 6, maintenant.day),
      );
}

class DepensesJourPage extends StatefulWidget {
  const DepensesJourPage({
    super.key,
    required this.role,
    this.depenseInitialeId,
    this.modeJour = false,
    this.archives = false,
  });

  final String role;
  final String? depenseInitialeId;
  final bool modeJour;
  final bool archives;

  @override
  State<DepensesJourPage> createState() => _DepensesJourPageState();
}

class _DepensesJourPageState extends State<DepensesJourPage> {
  bool _chargement = false;
  List<Map<String, dynamic>> _depenses = [];
  List<Map<String, dynamic>> _demandes = [];
  String? _groupeFiltre;
  String? _employeFiltre;
  DateTimeRange? _periode;

  @override
  void initState() {
    super.initState();
    unawaited(_charger().then((_) {}));
  }

  Future<bool> _charger() async {
    setState(() => _chargement = true);
    try {
      final depenses = await Supa.getDepenses();
      final demandes = widget.role == 'GESTIONNAIRE'
          ? await Supa.getDepensesAValiderGestionnaire()
          : <Map<String, dynamic>>[];
      final id = widget.depenseInitialeId;
      final depensesAffichees = id == null
          ? depenses
          : depenses.where((d) => d['id'].toString() == id).toList();
      final demandesAffichees = id == null
          ? demandes
          : demandes.where((d) => d['id'].toString() == id).toList();
      if (id != null &&
          depensesAffichees.isEmpty &&
          demandesAffichees.isEmpty) {
        throw StateError('Dépense introuvable ou accès non autorisé.');
      }
      if (!mounted) return false;
      setState(() {
        Donnees.depenses = depenses;
        _depenses = depensesAffichees;
        _demandes = demandesAffichees;
        if (_employeFiltre != null &&
            ![
              ..._depenses,
              ..._demandes,
            ].any((d) => d['cree_par']?.toString() == _employeFiltre)) {
          _employeFiltre = null;
        }
        _chargement = false;
      });
      return true;
    } catch (error) {
      if (!mounted) return false;
      setState(() => _chargement = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de charger les dépenses : ${texteErreur(error)}',
          ),
        ),
      );
      return false;
    }
  }

  Future<void> _ajouter() async {
    final saisie = await saisirNouvelleDepense(
      context,
      autoriserRecompense: widget.role == 'PROPRIETAIRE',
    );
    if (saisie == null) return;
    try {
      await Supa.ajouterDepense(
        saisie.libelle,
        saisie.montant,
        saisie.modeRetrait,
        description: saisie.description,
        recompensee: saisie.recompensee,
      );
      if (!await _charger()) return;
      if (!mounted) return;
      final message = switch (widget.role) {
        'VENDEUR' || 'GESTIONNAIRE' => 'Dépense soumise pour validation.',
        _ => 'Dépense enregistrée et validée.',
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer la dépense : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<String?> _demanderMotifRefus() async {
    var motif = '';
    final formulaire = GlobalKey<FormState>();
    final resultat = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Refuser la dépense'),
        content: Form(
          key: formulaire,
          child: TextFormField(
            onChanged: (value) => motif = value,
            autofocus: true,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Motif du refus'),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Indiquez le motif du refus.'
                : null,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          ElevatedButton(
            onPressed: () {
              if (!formulaire.currentState!.validate()) return;
              Navigator.pop(dialogContext, motif.trim());
            },
            child: const Text('REFUSER'),
          ),
        ],
      ),
    );
    return resultat;
  }

  Future<void> _traiter(
    Map<String, dynamic> depense, {
    required bool approuver,
  }) async {
    final id = depense['id']?.toString();
    if (id == null || id.isEmpty) return;
    try {
      if (approuver) {
        var recompensee = false;
        if (widget.role == 'PROPRIETAIRE') {
          final choix = await showDialog<bool>(
            context: context,
            builder: (dialogContext) {
              var selection = false;
              return StatefulBuilder(
                builder: (context, actualiser) => AlertDialog(
                  title: const Text('Valider la dépense'),
                  content: CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: selection,
                    onChanged: (value) =>
                        actualiser(() => selection = value ?? false),
                    title: const Text('Récompensé'),
                    subtitle: const Text(
                      'Une compensation sera créée sur le même compte.',
                    ),
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(dialogContext),
                      child: const Text('ANNULER'),
                    ),
                    ElevatedButton(
                      onPressed: () => Navigator.pop(dialogContext, selection),
                      child: const Text('VALIDER'),
                    ),
                  ],
                ),
              );
            },
          );
          if (choix == null || !mounted) return;
          recompensee = choix;
        }
        await Supa.validerDepense(id, recompensee: recompensee);
      } else {
        final motif = await _demanderMotifRefus();
        if (motif == null) return;
        await Supa.refuserDepense(id, motif);
      }
      if (!await _charger()) return;
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(approuver ? 'Dépense validée.' : 'Dépense refusée.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de traiter la dépense : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _choisirPeriode() async {
    final periode = await showDateRangePicker(
      context: context,
      firstDate: DateTime(1970),
      lastDate: DateTime(2100),
      initialDateRange: _periode,
    );
    if (periode != null && mounted) setState(() => _periode = periode);
  }

  Future<void> _ouvrirArchives() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => DepensesJourPage(role: widget.role, archives: true),
      ),
    );
  }

  Future<void> _supprimer(Map<String, dynamic> depense) async {
    final confirmation = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer la dépense ?'),
        content: Text(
          '${depense['libelle']} sera supprimée définitivement. Cette action ne peut pas être annulée.',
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
    if (confirmation != true) return;
    try {
      await Supa.supprimerDepenseArchivee(depense['id'].toString());
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer la dépense : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  bool _peutTraiter(String statut) =>
      (widget.role == 'PROPRIETAIRE' &&
          (statut == 'EN_ATTENTE_GESTIONNAIRE' ||
              statut == 'EN_ATTENTE_PROPRIETAIRE')) ||
      (widget.role == 'GESTIONNAIRE' && statut == 'EN_ATTENTE_GESTIONNAIRE');

  Widget _carteDepense(Map<String, dynamic> depense) {
    final statut = depense['statut_validation']?.toString() ?? 'VALIDEE';
    final auteur = _nomCreateurDepense(depense);
    final description = depense['description']?.toString().trim() ?? '';
    final libelle = depense['libelle']?.toString().trim() ?? '';
    final peutTraiter = _peutTraiter(statut);
    final couleurStatut = switch (statut) {
      'VALIDEE' => Colors.green,
      'REFUSEE' => Colors.red,
      _ => Colors.orange,
    };
    return Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ListTile(
            leading: Icon(
              statut == 'VALIDEE'
                  ? Icons.check_circle_outline
                  : statut == 'REFUSEE'
                  ? Icons.cancel_outlined
                  : Icons.hourglass_top,
              color: couleurStatut,
            ),
            title: Text(depense['libelle']?.toString() ?? 'Dépense'),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(_heure(depense['created_at'])),
                Text('Créée par : ${auteur ?? 'Inconnu'}'),
                if (description.isNotEmpty && description != libelle)
                  Text('Description : $description'),
                Text(
                  libelleStatutDepense(statut),
                  style: TextStyle(color: couleurStatut),
                ),
                if (statut == 'REFUSEE' &&
                    depense['motif_refus']?.toString().isNotEmpty == true)
                  Text('Motif : ${depense['motif_refus']}'),
              ],
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '-${_montant(depense['montant'])} FCFA',
                  style: const TextStyle(
                    color: Colors.red,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (widget.archives &&
                    widget.role == 'PROPRIETAIRE' &&
                    depenseSupprimable(depense, DateTime.now()))
                  IconButton(
                    tooltip: 'Supprimer',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => unawaited(_supprimer(depense)),
                    icon: const Icon(Icons.delete_outline, color: Colors.red),
                  ),
                if (peutTraiter)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Valider',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            unawaited(_traiter(depense, approuver: true)),
                        icon: const Icon(Icons.check, color: Colors.green),
                      ),
                      IconButton(
                        tooltip: 'Refuser',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            unawaited(_traiter(depense, approuver: false)),
                        icon: const Icon(Icons.close, color: Colors.red),
                      ),
                    ],
                  ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => unawaited(
                partagerParWhatsApp(
                  context,
                  TypeLienPartage.depense,
                  depense['id'].toString(),
                ),
              ),
              icon: const Icon(Icons.share_outlined),
              label: const Text('PARTAGER PAR WHATSAPP'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final maintenant = DateTime.now();
    bool correspondFiltres(Map<String, dynamic> d) {
      if (!correspondGroupe(_groupeFiltre, d['groupe_id'])) return false;
      if (_employeFiltre != null &&
          d['cree_par']?.toString() != _employeFiltre) {
        return false;
      }
      final periode = _periode;
      if (periode == null) return true;
      final date = _dateDepense(d);
      if (date == null) return false;
      final jour = DateTime(date.year, date.month, date.day);
      return !jour.isBefore(periode.start) && !jour.isAfter(periode.end);
    }

    final depenses = _depenses.where((d) {
      if (!correspondFiltres(d)) return false;
      if (widget.depenseInitialeId != null) return true;
      if (widget.archives) return depenseArchivee(d, maintenant);
      if (widget.modeJour) return depensesDuJour([d]).isNotEmpty;
      return !depenseArchivee(d, maintenant);
    }).toList();
    final demandes = _demandes.where(correspondFiltres).toList();
    final employes = <String, String>{};
    for (final d in [..._depenses, ..._demandes]) {
      final id = d['cree_par']?.toString();
      if (id == null || id.isEmpty) continue;
      final nom = _nomCreateurDepense(d);
      if (nom != null) {
        employes[id] = nom;
      } else {
        employes.putIfAbsent(
          id,
          () =>
              'Employé inconnu (${id.substring(0, id.length < 8 ? id.length : 8)})',
        );
      }
    }
    final employesTries = employes.entries.toList()
      ..sort((a, b) => a.value.toLowerCase().compareTo(b.value.toLowerCase()));
    final employeSelectionne = employes.containsKey(_employeFiltre)
        ? _employeFiltre
        : null;
    final total = depenses
        .where((d) {
          final statut = d['statut_validation']?.toString();
          return statut == null || statut == 'VALIDEE';
        })
        .fold<int>(0, (somme, depense) => somme + _montant(depense['montant']));
    final enAttente = depenses
        .where(
          (depense) => (depense['statut_validation']?.toString() ?? '')
              .startsWith('EN_ATTENTE_'),
        )
        .toList();
    final totalEnAttente = enAttente.fold<int>(
      0,
      (somme, depense) => somme + _montant(depense['montant']),
    );
    final groupes = depensesGroupeesParDate(depenses);
    final dates = groupes.keys.toList()..sort((a, b) => b.compareTo(a));

    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.archives
              ? 'Archives des dépenses'
              : widget.modeJour
              ? 'Dépenses du jour'
              : 'Dépenses',
        ),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: [
          if (!widget.archives &&
              !widget.modeJour &&
              widget.depenseInitialeId == null)
            IconButton(
              tooltip: 'Archives',
              onPressed: _ouvrirArchives,
              icon: const Icon(Icons.archive_outlined),
            ),
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _chargement
                ? null
                : () => unawaited(_charger().then((_) {})),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _chargement && depenses.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: ExpansionTile(
                    leading: const Icon(Icons.tune),
                    title: const Text('Filtres'),
                    childrenPadding: const EdgeInsets.all(16),
                    children: [
                      FiltreGroupe(
                        visible: widget.role == 'PROPRIETAIRE',
                        valeur: _groupeFiltre,
                        onChanged: (v) => setState(() => _groupeFiltre = v),
                      ),
                      DropdownButtonFormField<String?>(
                        key: const ValueKey('filtre-employe-depenses'),
                        initialValue: employeSelectionne,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Employé',
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('Tous les employés'),
                          ),
                          for (final employe in employesTries)
                            DropdownMenuItem<String?>(
                              value: employe.key,
                              child: Text(employe.value),
                            ),
                        ],
                        onChanged: (v) => setState(() => _employeFiltre = v),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _choisirPeriode,
                            icon: const Icon(Icons.date_range),
                            label: Text(
                              _periode == null
                                  ? 'Date'
                                  : '${_periode!.start.day}/${_periode!.start.month}/${_periode!.start.year} – ${_periode!.end.day}/${_periode!.end.month}/${_periode!.end.year}',
                            ),
                          ),
                          if (_periode != null)
                            TextButton(
                              onPressed: () => setState(() => _periode = null),
                              child: const Text('EFFACER'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Card(
                  child: ListTile(
                    leading: const Icon(
                      Icons.payments_outlined,
                      color: Colors.orange,
                    ),
                    title: const Text('Total des dépenses validées'),
                    subtitle: enAttente.isEmpty
                        ? null
                        : Text(
                            '${enAttente.length} en attente · $totalEnAttente FCFA non comptabilisés',
                          ),
                    trailing: Text('$total FCFA'),
                  ),
                ),
                const SizedBox(height: 12),
                if (depenses.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: Text('Aucune dépense enregistrée.')),
                    ),
                  )
                else
                  for (final date in dates) ...[
                    ListTile(
                      title: Text(date == 'Unknown' ? 'Date inconnue' : date),
                      trailing: Text(
                        'Total : ${groupes[date]!.fold<int>(0, (somme, depense) => somme + _montant(depense['montant']))} FCFA',
                      ),
                    ),
                    const Divider(),
                    ...groupes[date]!.map(_carteDepense),
                  ],
                if (!widget.archives && demandes.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'Demandes des vendeurs à valider',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                  ...demandes.map(_carteDepense),
                ],
              ],
            ),
      floatingActionButton: widget.archives
          ? null
          : FloatingActionButton.extended(
              onPressed: _chargement ? null : _ajouter,
              icon: const Icon(Icons.add),
              label: const Text('NOUVELLE DÉPENSE'),
              backgroundColor: bleuNuit,
              foregroundColor: Colors.white,
            ),
    );
  }
}
