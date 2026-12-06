import 'dart:async';
import 'messages_erreur.dart';

import 'package:flutter/material.dart';
import 'app.dart';
import 'commandes_vente.dart';
import 'supabase_service.dart';
import 'suivi_ventes_jour.dart';

int _montant(Object? valeur) => valeur is num ? valeur.toInt() : 0;

String _heure(Object? valeur) {
  final date = DateTime.tryParse(valeur?.toString() ?? '')?.toLocal();
  if (date == null) return '';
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
  String? _erreur;
  bool _chargement = true;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
  }

  Future<void> _charger() async {
    final generation = ++_generation;
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    final now = DateTime.now();
    final debut = DateTime(now.year, now.month, now.day);
    final fin = DateTime(now.year, now.month, now.day + 1);
    try {
      final commandes = await Supa.getCommandesVentesJour(debut, fin);
      final ventes = widget.role == 'LIVREUR'
          ? <Map<String, dynamic>>[]
          : await Supa.getMesVentesDuJour();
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

  Future<void> _ouvrirCommande(Map<String, dynamic> commande) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            DetailCommandeVentePage(commande: commande, role: widget.role),
      ),
    );
    if (mounted) await _charger();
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
        maintenant: DateTime.now(),
        chargement: _chargement,
        erreur: _erreur,
        actualiser: _charger,
        ouvrirCommande: widget.role == 'LIVREUR' ? null : _ouvrirCommande,
        afficherFrais: true,
        estLivreur: widget.role == 'LIVREUR',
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
  });

  final String libelle;
  final int montant;
  final String modeRetrait; // ESPECE, MOMO
}

Future<DepenseSaisie?> saisirNouvelleDepense(BuildContext context) async {
  final formulaire = GlobalKey<FormState>();
  final libelle = TextEditingController();
  final montant = TextEditingController();
  String modeRetrait = 'ESPECE'; // défaut
  
  final saisie = await showDialog<DepenseSaisie>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (dialogContext, setDialogState) => AlertDialog(
        title: const Text('Nouvelle dépense'),
        content: Form(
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
                decoration: const InputDecoration(labelText: 'Mode de retrait'),
                items: const [
                  DropdownMenuItem(value: 'ESPECE', child: Text('Espèces')),
                  DropdownMenuItem(value: 'MOMO', child: Text('Mobile Money')),
                ]
                    .toList(),
                onChanged: (value) {
                  if (value != null) {
                    setDialogState(() => modeRetrait = value);
                  }
                },
              ),
            ],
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
                ),
              );
            },
            child: const Text('ENREGISTRER'),
          ),
        ],
      ),
    ),
  );
  libelle.dispose();
  montant.dispose();
  return saisie;
}

class DepensesJourPage extends StatefulWidget {
  const DepensesJourPage({super.key, required this.role});

  final String role;

  @override
  State<DepensesJourPage> createState() => _DepensesJourPageState();
}

class _DepensesJourPageState extends State<DepensesJourPage> {
  bool _chargement = false;

  @override
  void initState() {
    super.initState();
    unawaited(_charger().then((_) {}));
  }

  Future<bool> _charger() async {
    setState(() => _chargement = true);
    try {
      final depenses = await Supa.getDepenses();
      if (!mounted) return false;
      setState(() {
        Donnees.depenses = depenses;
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
    final saisie = await saisirNouvelleDepense(context);
    if (saisie == null) return;
    try {
      await Supa.ajouterDepense(
        saisie.libelle,
        saisie.montant,
        saisie.modeRetrait,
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
    final motif = TextEditingController();
    final formulaire = GlobalKey<FormState>();
    final resultat = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Refuser la dépense'),
        content: Form(
          key: formulaire,
          child: TextFormField(
            controller: motif,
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
              Navigator.pop(dialogContext, motif.text.trim());
            },
            child: const Text('REFUSER'),
          ),
        ],
      ),
    );
    motif.dispose();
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
        await Supa.validerDepense(id);
      } else {
        final motif = await _demanderMotifRefus();
        if (motif == null) return;
        await Supa.refuserDepense(id, motif);
      }
      // Recharger les dépenses pour mettre à jour Donnees.depenses
      Donnees.depenses = await Supa.getDepenses();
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

  bool _peutTraiter(String statut) =>
      (widget.role == 'PROPRIETAIRE' &&
          (statut == 'EN_ATTENTE_GESTIONNAIRE' ||
              statut == 'EN_ATTENTE_PROPRIETAIRE')) ||
      (widget.role == 'GESTIONNAIRE' && statut == 'EN_ATTENTE_GESTIONNAIRE');

  Widget _carteDepense(Map<String, dynamic> depense) {
    final statut = depense['statut_validation']?.toString() ?? 'VALIDEE';
    final peutTraiter = _peutTraiter(statut);
    final couleurStatut = switch (statut) {
      'VALIDEE' => Colors.green,
      'REFUSEE' => Colors.red,
      _ => Colors.orange,
    };
    return Card(
      child: ListTile(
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
              '-${_montant(depense['montant'])} F',
              style: const TextStyle(
                color: Colors.red,
                fontWeight: FontWeight.bold,
              ),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final depenses = depensesDuJour(Donnees.depenses);
    final total = depensesValideesDuJour(
      Donnees.depenses,
    ).fold<int>(0, (somme, depense) => somme + _montant(depense['montant']));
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

    return Scaffold(
      appBar: AppBar(
        title: const Text('Dépenses du jour'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        actions: [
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
                      child: Center(child: Text('Aucune dépense aujourd’hui.')),
                    ),
                  )
                else
                  ...depenses.map(_carteDepense),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _chargement ? null : _ajouter,
        icon: const Icon(Icons.add),
        label: const Text('NOUVELLE DÉPENSE'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
    );
  }
}
