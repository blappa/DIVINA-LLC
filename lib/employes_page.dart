import 'package:divina_shopping/app.dart';
import 'package:flutter/material.dart';

import 'cadre_liste_vide.dart';
import 'groupes.dart';

/// Liste des employés avec filtres par rôle, groupe et recherche.
class PageEmployes extends StatefulWidget {
  const PageEmployes({
    super.key,
    required this.employes,
    required this.libellesGroupes,
    required this.onNouveau,
    required this.onModifier,
    required this.onAction,
  });

  final List<Employe> Function() employes;
  final Map<String, String> Function() libellesGroupes;
  final Future<void> Function() onNouveau;
  final Future<void> Function(Employe) onModifier;
  final Future<void> Function(String action, Employe personne) onAction;

  @override
  State<PageEmployes> createState() => _PageEmployesState();
}

class _PageEmployesState extends State<PageEmployes> {
  String _role = 'TOUS';
  String _recherche = '';
  String? _groupe;

  Future<void> _executer(Future<void> Function() action) async {
    await action();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final libelles = widget.libellesGroupes();
    final liste = widget
        .employes()
        .where(
          (e) =>
              (_role == 'TOUS' || e.role == _role) &&
              correspondGroupe(_groupe, e.groupeId) &&
              (_recherche.isEmpty ||
                  e.prenom.toLowerCase().contains(_recherche.toLowerCase())),
        )
        .toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Utilisateurs')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _executer(widget.onNouveau),
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.person_add),
        label: const Text('NOUVEL EMPLOYÉ'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Rechercher un employé',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _recherche = v),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(
              spacing: 8,
              children: [
                for (final role in const ['TOUS', 'VENDEUR', 'GESTIONNAIRE'])
                  ChoiceChip(
                    label: Text(role),
                    selected: _role == role,
                    onSelected: (_) => setState(() => _role = role),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: FiltreGroupe(
              valeur: _groupe,
              onChanged: (v) => setState(() => _groupe = v),
            ),
          ),
          Expanded(
            child: liste.isEmpty
                ? const CadreListeVide('Aucun employé trouvé.')
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 88),
                    itemCount: liste.length,
                    itemBuilder: (context, index) {
                      final personne = liste[index];
                      final groupe = libelles[personne.groupeId];
                      return Card(
                        child: ListTile(
                          leading: CircleAvatar(
                            backgroundColor: personne.role == 'PROPRIETAIRE'
                                ? rougeC
                                : personne.role == 'GESTIONNAIRE'
                                ? vertC
                                : bleuC,
                            child: Text(
                              personne.prenom.isEmpty
                                  ? '?'
                                  : personne.prenom[0],
                              style: const TextStyle(color: Colors.white),
                            ),
                          ),
                          title: Text(
                            '${personne.prenom} - ${personne.role}',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                          subtitle: Text(
                            'Nom: ${personne.nom} | ${personne.email}'
                            '${groupe == null ? '' : '\nGroupe : $groupe'}'
                            '${personne.actif ? '' : '\nAccès bloqué'}',
                          ),
                          onTap: () =>
                              _executer(() => widget.onModifier(personne)),
                          trailing: PopupMenuButton<String>(
                            tooltip: 'Actions sur l’employé',
                            onSelected: (action) => _executer(
                              () => widget.onAction(action, personne),
                            ),
                            itemBuilder: (context) => [
                              const PopupMenuItem(
                                value: 'modifier',
                                child: Text('Modifier'),
                              ),
                              if (personne.role != 'PROPRIETAIRE')
                                const PopupMenuItem(
                                  value: 'livraisons',
                                  child: Text('Accès aux livraisons'),
                                ),
                              PopupMenuItem(
                                value: 'basculer_acces',
                                child: Text(
                                  personne.actif ? 'Bloquer' : 'Activer',
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'reinitialiser',
                                child: Text('Réinitialiser le mot de passe'),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}
