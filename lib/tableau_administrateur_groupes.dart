import 'package:flutter/material.dart';

import 'messages_erreur.dart';
import 'supabase_service.dart';

class TableauAdministrateurGroupes extends StatefulWidget {
  const TableauAdministrateurGroupes({super.key});

  @override
  State<TableauAdministrateurGroupes> createState() =>
      _TableauAdministrateurGroupesState();
}

class _TableauAdministrateurGroupesState
    extends State<TableauAdministrateurGroupes> {
  late Future<List<Map<String, dynamic>>> _groupes;
  Future<Map<String, int>>? _indicateurs;
  String? _groupeId;

  @override
  void initState() {
    super.initState();
    _groupes = _chargerGroupes();
  }

  Future<List<Map<String, dynamic>>> _chargerGroupes() async {
    final groupes = await Supa.getGroupes();
    if (groupes.any(
      (groupe) =>
          groupe['id'] is! String ||
          (groupe['id'] as String).isEmpty ||
          groupe['label'] is! String,
    )) {
      throw const FormatException('Liste des groupes invalide.');
    }
    // Le premier groupe est affiché d'emblée.
    if (mounted && _groupeId == null && groupes.isNotEmpty) {
      _choisirGroupe(groupes.first['id'] as String);
    }
    return groupes;
  }

  void _choisirGroupe(String? groupeId) {
    setState(() {
      _groupeId = groupeId;
      _indicateurs = groupeId == null
          ? null
          : Supa.getDashboardAdministrateurGroupe(groupeId);
    });
  }

  String _montant(int valeur) => valeur.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ' ',
  );

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Tableau de bord par groupe',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _groupes,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Impossible de charger les groupes : '
                        '${texteErreur(snapshot.error!)}',
                      ),
                      TextButton(
                        onPressed: () =>
                            setState(() => _groupes = _chargerGroupes()),
                        child: const Text('RÉESSAYER'),
                      ),
                    ],
                  );
                }
                final groupes = snapshot.requireData;
                if (groupes.isEmpty) return const Text('Aucun groupe.');
                return DropdownButtonFormField<String>(
                  initialValue: _groupeId,
                  decoration: const InputDecoration(labelText: 'Groupe'),
                  items: [
                    for (final groupe in groupes)
                      DropdownMenuItem(
                        value: groupe['id'] as String,
                        child: Text(groupe['label'] as String),
                      ),
                  ],
                  onChanged: _choisirGroupe,
                );
              },
            ),
            if (_indicateurs != null) ...[
              const SizedBox(height: 12),
              FutureBuilder<Map<String, int>>(
                future: _indicateurs,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Indicateurs indisponibles : '
                          '${texteErreur(snapshot.error!)}',
                        ),
                        TextButton(
                          onPressed: () => _choisirGroupe(_groupeId),
                          child: const Text('RÉESSAYER'),
                        ),
                      ],
                    );
                  }
                  final valeurs = snapshot.requireData;
                  final ventesJour = valeurs['ventes_jour']!;
                  final coutJour = valeurs['cout_jour']!;
                  final depensesJour = valeurs['depenses_jour']!;
                  final recompensesJour = valeurs['recompenses_jour']!;
                  final ventesMois = valeurs['ventes_mois']!;
                  final beneficeMois =
                      ventesMois -
                      valeurs['cout_mois']! -
                      valeurs['depenses_mois']!;
                  Widget ligne(String titre, int montant) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(titre),
                    trailing: Text('${_montant(montant)} FCFA'),
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (valeurs['operations_sans_groupe']! > 0)
                        Text(
                          '${valeurs['operations_sans_groupe']} opération(s) '
                          'du mois sans groupe ne sont pas incluses.',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ligne('Ventes du jour', ventesJour),
                      ligne('Dépenses du jour', depensesJour),
                      ligne(
                        'Bénéfice net du jour',
                        ventesJour - coutJour - depensesJour + recompensesJour,
                      ),
                      const Divider(),
                      ligne('Ventes du mois', ventesMois),
                      ligne('Bénéfice net du mois', beneficeMois),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => _choisirGroupe(_groupeId),
                          icon: const Icon(Icons.refresh),
                          label: const Text('ACTUALISER'),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
