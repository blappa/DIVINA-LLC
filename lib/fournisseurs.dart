import 'package:flutter/material.dart';
import 'messages_erreur.dart';

import 'app.dart';
import 'cadre_liste_vide.dart';
import 'supabase_service.dart';

class FournisseursPage extends StatefulWidget {
  const FournisseursPage({super.key, required this.role});

  final String role;

  @override
  State<FournisseursPage> createState() => _FournisseursPageState();
}

class _FournisseursPageState extends State<FournisseursPage> {
  List<Map<String, dynamic>> fournisseurs = [];
  bool chargement = true;
  String? erreur;
  bool get _administrateur => widget.role == 'ADMINISTRATEUR';
  bool get _roleAutorise =>
      widget.role == 'PROPRIETAIRE' || widget.role == 'ADMINISTRATEUR';

  @override
  void initState() {
    super.initState();
    if (_roleAutorise) {
      _charger();
    } else {
      chargement = false;
    }
  }

  Future<void> _charger() async {
    setState(() {
      chargement = true;
      erreur = null;
    });
    try {
      final liste = await Supa.getFournisseursDetails();
      if (!mounted) return;
      setState(() {
        fournisseurs = liste;
        chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        erreur = texteErreur(error);
        chargement = false;
      });
    }
  }

  Future<void> _ajouter() async {
    final nom = TextEditingController();
    final contact = TextEditingController();
    String? localisation;
    final route = DialogRoute<(String, String, String)>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: const Text('Nouveau fournisseur'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nom,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Nom *'),
              ),
              TextField(
                controller: contact,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Contact'),
              ),
              DropdownButtonFormField<String>(
                initialValue: localisation,
                decoration: const InputDecoration(labelText: 'Localisation *'),
                items: const [
                  DropdownMenuItem(value: 'CAMEROUN', child: Text('Cameroun')),
                  DropdownMenuItem(value: 'ETRANGER', child: Text('Étranger')),
                ],
                onChanged: (value) =>
                    setDialogState(() => localisation = value),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () {
                if (nom.text.trim().isEmpty || localisation == null) return;
                Navigator.pop(dialogContext, (
                  nom.text.trim(),
                  contact.text.trim(),
                  localisation!,
                ));
              },
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    final valeurs = await Navigator.of(
      context,
      rootNavigator: true,
    ).push(route);
    await route.completed;
    nom.dispose();
    contact.dispose();
    if (valeurs == null) return;

    try {
      await Supa.ajouterFournisseur(
        nom: valeurs.$1,
        contact: valeurs.$2,
        localisation: valeurs.$3,
      );
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’ajouter le fournisseur : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _modifierLocalisation(Map<String, dynamic> fournisseur) async {
    final localisation = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: Text('Localisation de ${fournisseur['nom']}'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'CAMEROUN'),
            child: const Text('Cameroun · FCFA'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'ETRANGER'),
            child: const Text('Étranger · USD'),
          ),
        ],
      ),
    );
    if (localisation == null) return;
    try {
      await Supa.modifierLocalisationFournisseur(
        fournisseur['id'].toString(),
        localisation,
      );
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier la localisation : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _supprimer(Map<String, dynamic> fournisseur) async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer ce fournisseur ?'),
        content: Text(
          '${fournisseur['nom']} sera retiré de la liste. Les bons existants seront conservés.',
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
    if (confirmer != true) return;
    try {
      await Supa.supprimerFournisseur(fournisseur['id'].toString());
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer le fournisseur : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_roleAutorise) {
      return Scaffold(
        appBar: AppBar(title: const Text('Fournisseurs')),
        body: const Center(
          child: Text('Cette page est réservée au propriétaire.'),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: const Text('Fournisseurs'),
        actions: [
          if (_administrateur)
            IconButton(
              tooltip: 'Nouveau fournisseur',
              onPressed: _ajouter,
              icon: const Icon(Icons.add),
            ),
        ],
      ),
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Impossible de charger les fournisseurs : ${texteErreur(erreur)}',
                ),
              ),
            )
          : fournisseurs.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(12),
              child: Align(
                alignment: Alignment.topCenter,
                child: CadreListeVide('Aucun fournisseur enregistré.'),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: fournisseurs.length,
              itemBuilder: (context, index) {
                final fournisseur = fournisseurs[index];
                return Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.local_shipping_outlined),
                    ),
                    title: Text(fournisseur['nom']?.toString() ?? ''),
                    subtitle: Text(
                      '${fournisseur['contact']?.toString().isNotEmpty == true ? fournisseur['contact'] : 'Aucun contact'}'
                      '\n${switch (fournisseur['localisation']) {
                        'CAMEROUN' => 'Cameroun · FCFA',
                        'ETRANGER' => 'Étranger · USD',
                        _ => 'Localisation à renseigner',
                      }}',
                    ),
                    trailing: _administrateur
                        ? Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Modifier la localisation',
                                icon: const Icon(
                                  Icons.edit_location_alt_outlined,
                                ),
                                onPressed: () =>
                                    _modifierLocalisation(fournisseur),
                              ),
                              IconButton(
                                tooltip: 'Supprimer',
                                icon: const Icon(
                                  Icons.delete_outline,
                                  color: Colors.red,
                                ),
                                onPressed: () => _supprimer(fournisseur),
                              ),
                            ],
                          )
                        : null,
                  ),
                );
              },
            ),
      floatingActionButton: _administrateur
          ? FloatingActionButton.extended(
              onPressed: _ajouter,
              backgroundColor: bleuNuit,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add),
              label: const Text('NOUVEAU FOURNISSEUR'),
            )
          : null,
    );
  }
}
