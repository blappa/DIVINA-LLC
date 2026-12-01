import 'dart:async';

import 'package:flutter/material.dart';
import 'app.dart';
import 'supabase_service.dart';

int _montant(Object? valeur) => valeur is num ? valeur.toInt() : 0;

String _heure(Object? valeur) {
  final date = DateTime.tryParse(valeur?.toString() ?? '')?.toLocal();
  if (date == null) return '';
  return '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
}

class VentesJourPage extends StatefulWidget {
  const VentesJourPage({super.key, this.onRapport});

  final VoidCallback? onRapport;

  @override
  State<VentesJourPage> createState() => _VentesJourPageState();
}

class _VentesJourPageState extends State<VentesJourPage> {
  int? _totalFrais;
  Object? _erreurFrais;
  bool _chargementFrais = true;

  @override
  void initState() {
    super.initState();
    unawaited(_chargerFrais());
  }

  Future<void> _chargerFrais() async {
    setState(() {
      _chargementFrais = true;
      _erreurFrais = null;
    });
    final now = DateTime.now();
    final debut = DateTime(now.year, now.month, now.day);
    final fin = debut.add(const Duration(days: 1));
    try {
      final total = await Supa.getFraisLivraisonVentesJour(debut, fin);
      if (!mounted) return;
      setState(() {
        _totalFrais = total;
        _chargementFrais = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreurFrais = error;
        _chargementFrais = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ventes = ventesProduitsDuJour(Donnees.ventesJour);
    final totalVentes = ventes.fold<int>(
      0,
      (total, vente) => total + _montant(vente['total']),
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Ventes du jour'),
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
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.point_of_sale, color: bleuNuit),
                  title: const Text('Ventes de produits'),
                  trailing: Text('$totalVentes FCFA'),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(
                    Icons.delivery_dining,
                    color: Colors.orange,
                  ),
                  title: const Text('Frais de livraison des commandes'),
                  subtitle: _erreurFrais == null
                      ? null
                      : const Text(
                          'Impossible de charger le total. Touchez pour réessayer.',
                        ),
                  onTap: _erreurFrais == null
                      ? null
                      : () => unawaited(_chargerFrais()),
                  trailing: _chargementFrais
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : _erreurFrais != null
                      ? const Icon(Icons.error_outline, color: Colors.red)
                      : _totalFrais == null
                      ? const Text('—')
                      : Text('$_totalFrais FCFA'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (ventes.isEmpty)
            const Card(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: Text('Aucune vente aujourd’hui.')),
              ),
            )
          else
            ...ventes.map(
              (vente) => Card(
                child: ListTile(
                  leading: const Icon(Icons.shopping_bag_outlined),
                  title: Text(vente['produit']?.toString() ?? 'Article'),
                  subtitle: Text(
                    '${vente['qte'] ?? 0} article(s) • ${vente['client'] ?? 'Client'} ${_heure(vente['created_at'])}',
                  ),
                  trailing: Text(
                    '${_montant(vente['total'])} F',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
        ],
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
  const DepenseSaisie({required this.libelle, required this.montant});

  final String libelle;
  final int montant;
}

Future<DepenseSaisie?> saisirNouvelleDepense(BuildContext context) async {
  final formulaire = GlobalKey<FormState>();
  final libelle = TextEditingController();
  final montant = TextEditingController();
  final saisie = await showDialog<DepenseSaisie>(
    context: context,
    builder: (dialogContext) => AlertDialog(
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
              ),
            );
          },
          child: const Text('ENREGISTRER'),
        ),
      ],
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
        SnackBar(content: Text('Impossible de charger les dépenses : $error')),
      );
      return false;
    }
  }

  Future<void> _ajouter() async {
    final saisie = await saisirNouvelleDepense(context);
    if (saisie == null) return;
    try {
      await Supa.ajouterDepense(saisie.libelle, saisie.montant);
      if (!await _charger()) return;
      if (!mounted) return;
      final message = switch (widget.role) {
        'VENDEUR' => 'Dépense envoyée au gestionnaire pour validation.',
        'GESTIONNAIRE' => 'Dépense soumise au propriétaire.',
        _ => 'Dépense enregistrée et validée.',
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d’enregistrer la dépense : $error')),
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
        SnackBar(content: Text('Impossible de traiter la dépense : $error')),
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
