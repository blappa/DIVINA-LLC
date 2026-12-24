import 'dart:async';
import 'messages_erreur.dart';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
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
    late final Map<String, dynamic> commandeComplete;
    try {
      commandeComplete = await Supa.getCommandeVente(commande['id'].toString());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Commande indisponible : ${texteErreur(error)}'),
        ),
      );
      return;
    }
    if (!mounted) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => DetailCommandeVentePage(
          commande: commandeComplete,
          role: widget.role,
        ),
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
  Map<String, dynamic>? _depenseSelectionnee;
  final ScrollController _defilementDepenses = ScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(_charger().then((_) {}));
  }

  @override
  void dispose() {
    _defilementDepenses.dispose();
    super.dispose();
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
        final idSelectionne =
            widget.depenseInitialeId ?? _depenseSelectionnee?['id']?.toString();
        _depenseSelectionnee = idSelectionne == null
            ? null
            : [
                ...depensesAffichees,
                ...demandesAffichees,
              ].where((d) => d['id'].toString() == idSelectionne).firstOrNull;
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
    final resultat = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Refuser la dépense'),
        content: TextField(
          onChanged: (value) => motif = value,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            labelText: 'Motif du refus (facultatif)',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(dialogContext, motif.trim()),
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
        await Supa.refuserDepense(
          id,
          motif.trim().isEmpty ? null : motif.trim(),
        );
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

  void _selectionnerDepense(Map<String, dynamic> depense) {
    setState(() => _depenseSelectionnee = depense);
    if (MediaQuery.sizeOf(context).width < 1000) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_defilementDepenses.hasClients) {
          _defilementDepenses.animateTo(
            0,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      });
    }
  }

  String? _justificatifDepense(Map<String, dynamic> depense) {
    for (final cle in const [
      'justificatif_url',
      'recu_url',
      'receipt_url',
      'piece_jointe_url',
      'photo_url',
    ]) {
      final valeur = depense[cle];
      if (valeur is String && valeur.trim().isNotEmpty) return valeur.trim();
      if (valeur is Map) {
        final chemin = valeur['url'] ?? valeur['chemin'] ?? valeur['path'];
        if (chemin is String && chemin.trim().isNotEmpty) return chemin.trim();
      }
    }
    return null;
  }

  String _dateDetailDepense(Map<String, dynamic> depense) {
    final date = _dateDepense(depense);
    if (date == null) return 'Date inconnue';
    const mois = [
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
    return '${date.day} ${mois[date.month - 1]} ${date.year}';
  }

  String _modeDepense(Map<String, dynamic> depense) =>
      switch ((depense['mode_retrait'] ?? depense['mode_paiement'])
          ?.toString()) {
        'ESPECE' || 'ESPECES' => 'Espèces',
        'MOMO' || 'MOBILE_MONEY' => 'Mobile Money',
        'ORANGE_MONEY' => 'Orange Money',
        final mode? when mode.isNotEmpty => mode,
        _ => '',
      };

  Future<void> _ouvrirJustificatifDepense(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Justificatif indisponible.')),
      );
      return;
    }
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication) &&
        mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Impossible d’ouvrir le justificatif.')),
      );
    }
  }

  Widget _ligneDepense(Map<String, dynamic> depense) {
    final id = depense['id'].toString();
    final selectionnee = _depenseSelectionnee?['id'].toString() == id;
    final statut = depense['statut_validation']?.toString() ?? 'VALIDEE';
    final couleurStatut = switch (statut) {
      'VALIDEE' => const Color(0xFF15803D),
      'REFUSEE' => const Color(0xFFB91C1C),
      _ => const Color(0xFFB45309),
    };
    final date = _dateDetailDepense(depense);
    return Card(
      margin: EdgeInsets.zero,
      color: selectionnee ? const Color(0xFFF0F9F2) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(
          color: selectionnee
              ? const Color(0xFF2E4F3E)
              : const Color(0xFFE5E7EB),
          width: selectionnee ? 2 : 1,
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _selectionnerDepense(depense),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final compact = constraints.maxWidth < 560;
            final icone = Container(
              width: 40,
              height: 40,
              decoration: const BoxDecoration(
                color: Color(0xFFF3F4F6),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.description_outlined,
                color: Color(0xFF374151),
              ),
            );
            final texte = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  depense['libelle']?.toString() ?? 'Dépense',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF111827),
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  date,
                  style: const TextStyle(
                    color: Color(0xFF6B7280),
                    fontSize: 12,
                  ),
                ),
              ],
            );
            final badge = Container(
              constraints: compact ? const BoxConstraints(maxWidth: 145) : null,
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(
                color: couleurStatut.withValues(alpha: 0.13),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Text(
                libelleStatutDepense(statut),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: couleurStatut,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
            );
            final montant = Text(
              '${_montant(depense['montant'])} FCFA',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800),
            );
            return Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: compact
                  ? Column(
                      children: [
                        Row(
                          children: [
                            icone,
                            const SizedBox(width: 12),
                            Expanded(child: texte),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            const SizedBox(width: 52),
                            badge,
                            const Spacer(),
                            Flexible(child: montant),
                            const SizedBox(width: 4),
                            const Icon(
                              Icons.chevron_right,
                              color: Color(0xFF6B7280),
                            ),
                          ],
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        icone,
                        const SizedBox(width: 12),
                        Expanded(child: texte),
                        const SizedBox(width: 10),
                        badge,
                        const SizedBox(width: 14),
                        montant,
                        const SizedBox(width: 8),
                        const Icon(
                          Icons.chevron_right,
                          color: Color(0xFF6B7280),
                        ),
                      ],
                    ),
            );
          },
        ),
      ),
    );
  }

  Widget _detailDepenseRow(String titre, String valeur) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: Text(
            '$titre :',
            style: const TextStyle(fontWeight: FontWeight.w500),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(flex: 6, child: Text(valeur, textAlign: TextAlign.end)),
      ],
    ),
  );

  Widget _panneauDetailDepense(
    Map<String, dynamic>? depense, {
    required double hauteurMin,
  }) {
    final statut = depense?['statut_validation']?.toString() ?? 'VALIDEE';
    final couleurStatut = switch (statut) {
      'VALIDEE' => const Color(0xFF15803D),
      'REFUSEE' => const Color(0xFFB91C1C),
      _ => const Color(0xFFB45309),
    };
    final justificatif = depense == null ? null : _justificatifDepense(depense);
    final auteur = depense == null ? null : _nomCreateurDepense(depense);
    final categorie = depense == null
        ? ''
        : [depense['categorie'], depense['motif'] ?? depense['libelle']]
              .whereType<String>()
              .map((partie) => partie.trim())
              .where((partie) => partie.isNotEmpty)
              .toSet()
              .join(' / ');
    final description = depense?['description']?.toString().trim() ?? '';
    final peutTraiter = depense != null && _peutTraiter(statut);
    final peutSupprimer =
        depense != null &&
        widget.archives &&
        widget.role == 'PROPRIETAIRE' &&
        depenseSupprimable(depense, DateTime.now());

    return Card(
      margin: EdgeInsets.zero,
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: const BorderSide(color: Color(0xFFE5E7EB)),
      ),
      child: SingleChildScrollView(
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: hauteurMin),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'DÉTAILS DE LA DÉPENSE',
                        style: TextStyle(
                          color: Color(0xFF111827),
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (depense != null)
                      IconButton(
                        tooltip: 'Fermer',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            setState(() => _depenseSelectionnee = null),
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
                const Divider(height: 20),
                if (depense == null)
                  SizedBox(
                    height: hauteurMin - 80,
                    child: const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 38,
                            backgroundColor: Color(0xFFF3F4F6),
                            child: Icon(
                              Icons.receipt_long_outlined,
                              color: Color(0xFF6B7280),
                              size: 38,
                            ),
                          ),
                          SizedBox(height: 18),
                          Text(
                            'Aucune dépense sélectionnée',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          SizedBox(height: 8),
                          Text(
                            'Cliquez sur une dépense dans la liste à gauche pour afficher ses détails complets.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: Color(0xFF6B7280),
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else ...[
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          '${_montant(depense['montant'])} FCFA',
                          style: const TextStyle(
                            color: Color(0xFF111827),
                            fontSize: 24,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: couleurStatut.withValues(alpha: 0.13),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          libelleStatutDepense(statut),
                          style: TextStyle(
                            color: couleurStatut,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Divider(height: 24),
                  _detailDepenseRow('Catégorie / Motif', categorie),
                  const Divider(height: 1),
                  _detailDepenseRow('Date', _dateDetailDepense(depense)),
                  if (auteur != null) ...[
                    const Divider(height: 1),
                    _detailDepenseRow('Enregistré par', auteur),
                  ],
                  if (_modeDepense(depense).isNotEmpty) ...[
                    const Divider(height: 1),
                    _detailDepenseRow(
                      'Mode de paiement',
                      _modeDepense(depense),
                    ),
                  ],
                  if (description.isNotEmpty) ...[
                    const Divider(height: 1),
                    _detailDepenseRow('Description', description),
                  ],
                  if (statut == 'REFUSEE' &&
                      depense['motif_refus']?.toString().trim().isNotEmpty ==
                          true) ...[
                    const Divider(height: 1),
                    _detailDepenseRow(
                      'Motif du refus',
                      depense['motif_refus'].toString(),
                    ),
                  ],
                  if (justificatif != null) ...[
                    const Divider(height: 20),
                    const Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Justificatif / Reçu',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () =>
                          unawaited(_ouvrirJustificatifDepense(justificatif)),
                      icon: const Icon(Icons.description_outlined),
                      label: const Text(
                        'Cliquer pour visualiser le justificatif',
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  const Divider(height: 1),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.end,
                    children: [
                      if (peutSupprimer)
                        OutlinedButton.icon(
                          onPressed: () => unawaited(_supprimer(depense)),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Supprimer'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFB91C1C),
                          ),
                        ),
                      OutlinedButton.icon(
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
                      if (peutTraiter)
                        OutlinedButton.icon(
                          onPressed: () =>
                              unawaited(_traiter(depense, approuver: false)),
                          icon: const Icon(Icons.close),
                          label: const Text('Refuser'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFB91C1C),
                          ),
                        ),
                      if (peutTraiter)
                        FilledButton.icon(
                          onPressed: () =>
                              unawaited(_traiter(depense, approuver: true)),
                          icon: const Icon(Icons.check),
                          label: const Text('Valider'),
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF2E4F3E),
                          ),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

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
    final carteFiltres = Card(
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
    );
    final carteTotal = Card(
      child: ListTile(
        leading: const Icon(Icons.payments_outlined, color: Colors.orange),
        title: const Text('Total des dépenses validées'),
        subtitle: enAttente.isEmpty
            ? null
            : Text(
                '${enAttente.length} en attente · $totalEnAttente FCFA non comptabilisés',
              ),
        trailing: Text('$total FCFA'),
      ),
    );
    final contenusDepenses = <Widget>[];
    if (depenses.isEmpty) {
      contenusDepenses.add(
        const Card(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Center(child: Text('Aucune dépense enregistrée.')),
          ),
        ),
      );
    } else {
      for (final date in dates) {
        contenusDepenses.add(
          ListTile(
            title: Text(date == 'Unknown' ? 'Date inconnue' : date),
            trailing: Text(
              'Total : ${groupes[date]!.fold<int>(0, (somme, depense) => somme + _montant(depense['montant']))} FCFA',
            ),
          ),
        );
        contenusDepenses.add(const Divider(height: 1));
        contenusDepenses.addAll(groupes[date]!.map(_ligneDepense));
        contenusDepenses.add(const SizedBox(height: 8));
      }
    }
    if (!widget.archives && demandes.isNotEmpty) {
      contenusDepenses.addAll([
        const SizedBox(height: 16),
        const Text(
          'Demandes des vendeurs à valider',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const SizedBox(height: 8),
        ...demandes.map(_ligneDepense),
      ]);
    }
    final contenusJour = <Widget>[
      carteFiltres,
      carteTotal,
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
    ];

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
      backgroundColor: const Color(0xFFF4F5F7),
      body: _chargement && depenses.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : widget.modeJour
          ? ListView(padding: const EdgeInsets.all(16), children: contenusJour)
          : LayoutBuilder(
              builder: (context, constraints) {
                final bureau = constraints.maxWidth >= 1000;
                final hauteurPanneau = constraints.maxHeight > 380
                    ? constraints.maxHeight - 40
                    : 340.0;
                if (bureau) {
                  return Center(
                    child: Container(
                      width: double.infinity,
                      height: constraints.maxHeight,
                      constraints: const BoxConstraints(maxWidth: 1440),
                      padding: const EdgeInsets.all(20),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 7,
                            child: ListView(
                              padding: EdgeInsets.zero,
                              children: [
                                carteFiltres,
                                carteTotal,
                                const SizedBox(height: 12),
                                ...contenusDepenses,
                              ],
                            ),
                          ),
                          const SizedBox(width: 20),
                          Expanded(
                            flex: 5,
                            child: SizedBox(
                              height: hauteurPanneau,
                              child: _panneauDetailDepense(
                                _depenseSelectionnee,
                                hauteurMin: hauteurPanneau,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                return ListView(
                  controller: _defilementDepenses,
                  padding: const EdgeInsets.all(16),
                  children: [
                    carteFiltres,
                    carteTotal,
                    if (_depenseSelectionnee != null) ...[
                      const SizedBox(height: 12),
                      _panneauDetailDepense(
                        _depenseSelectionnee,
                        hauteurMin: 340,
                      ),
                    ],
                    const SizedBox(height: 12),
                    ...contenusDepenses,
                  ],
                );
              },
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
