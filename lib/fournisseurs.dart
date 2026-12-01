import 'package:flutter/material.dart';

import 'app.dart';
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

  @override
  void initState() {
    super.initState();
    if (widget.role == 'PROPRIETAIRE') {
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
        erreur = error.toString();
        chargement = false;
      });
    }
  }

  Future<void> _ajouter() async {
    final nom = TextEditingController();
    final contact = TextEditingController();
    final valeurs = await showDialog<(String, String)>(
      context: context,
      builder: (dialogContext) => AlertDialog(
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
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () {
              if (nom.text.trim().isEmpty) return;
              Navigator.pop(dialogContext, (
                nom.text.trim(),
                contact.text.trim(),
              ));
            },
            child: const Text('ENREGISTRER'),
          ),
        ],
      ),
    );
    nom.dispose();
    contact.dispose();
    if (valeurs == null) return;

    try {
      await Supa.ajouterFournisseur(nom: valeurs.$1, contact: valeurs.$2);
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d’ajouter le fournisseur : $error')),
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
          content: Text('Impossible de supprimer le fournisseur : $error'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.role != 'PROPRIETAIRE') {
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
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Impossible de charger les fournisseurs : $erreur'),
              ),
            )
          : fournisseurs.isEmpty
          ? const Center(child: Text('Aucun fournisseur enregistré.'))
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
                      fournisseur['contact']?.toString().isNotEmpty == true
                          ? fournisseur['contact'].toString()
                          : 'Aucun contact',
                    ),
                    trailing: IconButton(
                      tooltip: 'Supprimer',
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      onPressed: () => _supprimer(fournisseur),
                    ),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _ajouter,
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add),
        label: const Text('NOUVEAU FOURNISSEUR'),
      ),
    );
  }
}
