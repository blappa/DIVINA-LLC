import 'package:flutter/material.dart';

import 'messages_erreur.dart';
import 'supabase_service.dart';

class GroupesPage extends StatefulWidget {
  const GroupesPage({super.key});

  @override
  State<GroupesPage> createState() => _GroupesPageState();
}

class _GroupesPageState extends State<GroupesPage> {
  List<Map<String, dynamic>> _groupes = [];
  bool _chargement = true;
  String? _erreur;
  final Set<String> _modificationsEnCours = {};

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final groupes = await Supa.getGroupes();
      if (!mounted) return;
      setState(() {
        _groupes = groupes;
        _erreur = null;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = 'Impossible de charger les groupes : ${texteErreur(error)}';
        _chargement = false;
      });
    }
  }

  Future<void> _editer([Map<String, dynamic>? groupe]) async {
    final label = TextEditingController(text: groupe?['label']?.toString());
    final description = TextEditingController(
      text: groupe?['description']?.toString(),
    );
    String? erreur;
    bool enCours = false;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialog) => AlertDialog(
          title: Text(groupe == null ? 'Nouveau groupe' : 'Modifier le groupe'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (erreur != null)
                  Text(
                    erreur!,
                    style: TextStyle(
                      color: Theme.of(dialogContext).colorScheme.error,
                    ),
                  ),
                TextField(
                  key: const Key('groupe-label'),
                  controller: label,
                  maxLength: 60,
                  decoration: const InputDecoration(labelText: 'Label'),
                ),
                TextField(
                  key: const Key('groupe-description'),
                  controller: description,
                  maxLength: 500,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Description'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: enCours
                  ? null
                  : () async {
                      if (label.text.trim().isEmpty) {
                        setDialog(() => erreur = 'Le label est requis.');
                        return;
                      }
                      setDialog(() {
                        erreur = null;
                        enCours = true;
                      });
                      try {
                        if (groupe == null) {
                          await Supa.creerGroupe(
                            label.text.trim(),
                            description.text,
                          );
                        } else {
                          await Supa.modifierGroupe(
                            groupe['id'].toString(),
                            label.text.trim(),
                            description.text,
                          );
                        }
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                        await _charger();
                      } catch (error) {
                        if (!dialogContext.mounted) return;
                        setDialog(() {
                          erreur = texteErreur(error);
                          enCours = false;
                        });
                      }
                    },
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
    label.dispose();
    description.dispose();
  }

  Future<void> _changerEtat(Map<String, dynamic> groupe) async {
    final id = groupe['id'].toString();
    final actif = groupe['actif'];
    if (actif is! bool) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('État du groupe indisponible.')),
      );
      return;
    }
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(actif ? 'Désactiver le groupe' : 'Réactiver le groupe'),
        content: Text(
          actif
              ? 'Confirmer la désactivation de ${groupe['label']} ? '
                    'Les opérations existantes resteront accessibles.'
              : 'Les nouvelles opérations de ${groupe['label']} seront à nouveau autorisées.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(actif ? 'DÉSACTIVER' : 'RÉACTIVER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted || !_modificationsEnCours.add(id)) return;
    setState(() {});
    try {
      await Supa.definirGroupeActif(id, !actif);
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier le groupe : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _modificationsEnCours.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Groupes')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _editer(),
        icon: const Icon(Icons.add),
        label: const Text('NOUVEAU GROUPE'),
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(child: Text(_erreur!))
          : _groupes.isEmpty
          ? const Center(child: Text('Aucun groupe créé.'))
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
              itemCount: _groupes.length,
              itemBuilder: (context, index) {
                final groupe = _groupes[index];
                final description = groupe['description']?.toString() ?? '';
                final actif = groupe['actif'];
                final id = groupe['id'].toString();
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.groups),
                    title: Text(
                      groupe['label'].toString(),
                      style: const TextStyle(fontWeight: FontWeight.bold),
                    ),
                    subtitle: Text(
                      [
                        if (description.isNotEmpty) description,
                        if (actif is bool)
                          actif ? 'Actif' : 'Désactivé'
                        else
                          'État indisponible',
                      ].join(' · '),
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          tooltip: 'Modifier',
                          icon: const Icon(Icons.edit),
                          onPressed: () => _editer(groupe),
                        ),
                        IconButton(
                          tooltip: actif == true
                              ? 'Désactiver le groupe'
                              : 'Réactiver le groupe',
                          icon: Icon(
                            actif == true
                                ? Icons.pause_circle_outline
                                : Icons.play_circle_outline,
                          ),
                          onPressed:
                              actif is! bool ||
                                  _modificationsEnCours.contains(id)
                              ? null
                              : () => _changerEtat(groupe),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}

/// Vrai si une ligne de groupe [groupeId] passe le filtre [filtre]
/// (null = tous les groupes).
bool correspondGroupe(String? filtre, Object? groupeId) {
  if (filtre == null) return true;
  final id = groupeId?.toString();
  return id == filtre;
}

/// Sélecteur de groupe ; masqué s'il n'existe aucun groupe.
class FiltreGroupe extends StatefulWidget {
  const FiltreGroupe({
    super.key,
    required this.valeur,
    required this.onChanged,
    this.visible = true,
  });

  final String? valeur;
  final ValueChanged<String?> onChanged;
  final bool visible;

  @override
  State<FiltreGroupe> createState() => _FiltreGroupeState();
}

class _FiltreGroupeState extends State<FiltreGroupe> {
  List<Map<String, dynamic>> _groupes = [];
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    if (widget.visible) _charger();
  }

  @override
  void didUpdateWidget(covariant FiltreGroupe oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible == oldWidget.visible) return;
    if (widget.visible) {
      _charger();
    } else {
      _generation++;
      _groupes = [];
    }
  }

  Future<void> _charger() async {
    final generation = ++_generation;
    try {
      final groupes = await Supa.getGroupes();
      if (mounted && widget.visible && generation == _generation) {
        setState(() => _groupes = groupes);
      }
    } catch (error) {
      debugPrint('Impossible de charger le filtre de groupe : $error');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible || _groupes.isEmpty) return const SizedBox.shrink();
    final valeur = widget.valeur;
    final connu =
        valeur == null || _groupes.any((g) => g['id'].toString() == valeur);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: DropdownButtonFormField<String?>(
        key: const ValueKey('filtre-groupe'),
        initialValue: connu ? valeur : null,
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Groupe',
          filled: true,
          fillColor: Colors.white,
          isDense: true,
          border: OutlineInputBorder(),
        ),
        items: [
          const DropdownMenuItem<String?>(
            value: null,
            child: Text('Tous les groupes'),
          ),
          for (final g in _groupes)
            DropdownMenuItem<String?>(
              value: g['id'].toString(),
              child: Text(g['label'].toString()),
            ),
        ],
        onChanged: widget.onChanged,
      ),
    );
  }
}
