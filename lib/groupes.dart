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
  List<Map<String, dynamic>> _employes = [];
  bool _chargement = true;
  String? _erreur;
  final Set<String> _modificationsEnCours = {};
  final _recherche = TextEditingController();
  final _label = TextEditingController();
  final _description = TextEditingController();
  String? _groupeSelectionneId;
  bool _detailsOuvertsMobile = false;
  String _filtre = 'Tous';
  String _termeRecherche = '';
  bool _edition = false;
  bool _enregistrementEdition = false;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void dispose() {
    _recherche.dispose();
    _label.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _charger({
    String? selectionnerId,
    String? selectionnerLabel,
  }) async {
    try {
      final groupes = await Supa.getGroupes();
      List<Map<String, dynamic>> employes = [];
      try {
        final resultats = await Supa.getEmployes();
        employes = resultats
            .map(
              (employe) => <String, dynamic>{
                'id': employe.id,
                'prenom': employe.prenom,
                'nom': employe.nom,
                'role': employe.role,
                'groupe_id': employe.groupeId,
                'actif': employe.actif,
              },
            )
            .toList(growable: false);
      } catch (_) {
        // La liste de groupes reste consultable si les membres sont indisponibles.
      }
      if (!mounted) return;
      final idDemande = selectionnerId ?? _groupeSelectionneId;
      final choix = groupes.where((g) => g['id']?.toString() == idDemande);
      final parLibelle = selectionnerLabel == null
          ? const <Map<String, dynamic>>[]
          : groupes
                .where((g) => g['label']?.toString() == selectionnerLabel)
                .toList();
      final selection = parLibelle.isNotEmpty
          ? parLibelle.first
          : choix.isNotEmpty
          ? choix.first
          : groupes.firstOrNull;
      setState(() {
        _groupes = groupes;
        _employes = employes;
        _groupeSelectionneId = selection?['id']?.toString();
        _edition = false;
        _erreur = null;
        _chargement = false;
      });
      _copierDansEdition(selection);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = 'Impossible de charger les groupes : ${texteErreur(error)}';
        _chargement = false;
      });
    }
  }

  void _copierDansEdition(Map<String, dynamic>? groupe) {
    _label.text = groupe?['label']?.toString() ?? '';
    _description.text = groupe?['description']?.toString() ?? '';
  }

  Map<String, dynamic>? get _groupeSelectionne {
    for (final groupe in _groupes) {
      if (groupe['id']?.toString() == _groupeSelectionneId) return groupe;
    }
    return null;
  }

  List<Map<String, dynamic>> get _groupesFiltres {
    final terme = _termeRecherche.trim().toLowerCase();
    return _groupes
        .where((groupe) {
          final actif = groupe['actif'] == true;
          if (_filtre == 'Actifs' && !actif) return false;
          if (_filtre == 'Inactifs' && actif) return false;
          if (terme.isEmpty) return true;
          return '${groupe['label'] ?? ''} ${groupe['description'] ?? ''}'
              .toLowerCase()
              .contains(terme);
        })
        .toList(growable: false);
  }

  List<Map<String, dynamic>> _membres(Map<String, dynamic> groupe) => _employes
      .where(
        (employe) =>
            employe['groupe_id']?.toString() == groupe['id']?.toString(),
      )
      .toList(growable: false);

  Map<String, dynamic>? _responsable(Map<String, dynamic> groupe) {
    for (final employe in _membres(groupe)) {
      if (employe['role'] == 'PROPRIETAIRE') return employe;
    }
    return null;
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
                        final libelle = label.text.trim();
                        final descriptionValue = description.text;
                        if (groupe == null) {
                          await Supa.creerGroupe(libelle, descriptionValue);
                        } else {
                          await Supa.modifierGroupe(
                            groupe['id'].toString(),
                            libelle,
                            descriptionValue,
                          );
                        }
                        if (dialogContext.mounted) Navigator.pop(dialogContext);
                        await _charger(
                          selectionnerId: groupe?['id']?.toString(),
                          selectionnerLabel: groupe == null ? libelle : null,
                        );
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

  Future<void> _enregistrerEdition() async {
    final groupe = _groupeSelectionne;
    if (groupe == null || _enregistrementEdition) return;
    if (_label.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Le nom du groupe est requis.')),
      );
      return;
    }
    setState(() => _enregistrementEdition = true);
    try {
      await Supa.modifierGroupe(
        groupe['id'].toString(),
        _label.text.trim(),
        _description.text,
      );
      await _charger(selectionnerId: groupe['id'].toString());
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
      if (mounted) setState(() => _enregistrementEdition = false);
    }
  }

  Widget _badgeEtat(bool actif, {bool compact = false}) => Container(
    padding: EdgeInsets.symmetric(
      horizontal: compact ? 8 : 10,
      vertical: compact ? 4 : 6,
    ),
    decoration: BoxDecoration(
      color: actif ? const Color(0xFFDCFCE7) : const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      actif ? 'Actif' : 'Inactif',
      style: TextStyle(
        color: actif ? const Color(0xFF166534) : const Color(0xFF475569),
        fontSize: compact ? 11 : 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  Widget _carteGroupe(Map<String, dynamic> groupe) {
    final selectionne = groupe['id']?.toString() == _groupeSelectionneId;
    final actif = groupe['actif'] == true;
    final description = groupe['description']?.toString().trim() ?? '';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => setState(() {
            _groupeSelectionneId = groupe['id'].toString();
            _detailsOuvertsMobile = true;
            _edition = false;
            _copierDansEdition(groupe);
          }),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: selectionne ? const Color(0xFFF1F5F9) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: selectionne
                    ? const Color(0xFF111827)
                    : const Color(0xFFE2E8F0),
                width: selectionne ? 1.5 : 1,
              ),
            ),
            child: Row(
              children: [
                const CircleAvatar(
                  backgroundColor: Color(0xFFEFF6FF),
                  foregroundColor: Color(0xFF1D4ED8),
                  child: Icon(Icons.groups_outlined),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              groupe['label']?.toString() ?? 'Groupe',
                              style: const TextStyle(
                                color: Color(0xFF111827),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          _badgeEtat(actif, compact: true),
                        ],
                      ),
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          description,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Color(0xFF64748B),
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right, color: Color(0xFF64748B)),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _panneauListe({required bool large}) {
    final groupes = _groupesFiltres;
    final compteTous = _groupes.length;
    final compteActifs = _groupes.where((g) => g['actif'] == true).length;
    final compteInactifs = compteTous - compteActifs;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Liste des groupes',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _recherche,
            onChanged: (value) => setState(() => _termeRecherche = value),
            decoration: InputDecoration(
              hintText: 'Rechercher un groupe...',
              prefixIcon: const Icon(Icons.search, size: 20),
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children:
                [
                  ('Tous', compteTous),
                  ('Actifs', compteActifs),
                  ('Inactifs', compteInactifs),
                ].map((option) {
                  final selectionne = _filtre == option.$1;
                  return ChoiceChip(
                    label: Text('${option.$1} (${option.$2})'),
                    selected: selectionne,
                    onSelected: (_) => setState(() => _filtre = option.$1),
                    selectedColor: const Color(0xFF111827),
                    labelStyle: TextStyle(
                      color: selectionne
                          ? Colors.white
                          : const Color(0xFF475569),
                      fontWeight: FontWeight.w600,
                    ),
                    backgroundColor: const Color(0xFFF8FAFC),
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                    showCheckmark: false,
                  );
                }).toList(),
          ),
          const SizedBox(height: 14),
          if (large)
            Expanded(child: _listeCartes(groupes))
          else
            SizedBox(height: 330, child: _listeCartes(groupes)),
        ],
      ),
    );
  }

  Widget _listeCartes(List<Map<String, dynamic>> groupes) {
    if (groupes.isEmpty) {
      return Center(
        child: Text(
          _groupes.isEmpty ? 'Aucun groupe créé.' : 'Aucun résultat.',
          style: const TextStyle(color: Color(0xFF64748B)),
        ),
      );
    }
    return ListView.builder(
      itemCount: groupes.length,
      itemBuilder: (context, index) => _carteGroupe(groupes[index]),
    );
  }

  Widget _resume(String titre, String valeur, IconData icone) => Expanded(
    child: Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icone, size: 18, color: const Color(0xFF475569)),
          const SizedBox(height: 9),
          Text(
            titre,
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 11),
          ),
          const SizedBox(height: 3),
          Text(
            valeur,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Color(0xFF111827),
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );

  Widget _panneauDetails({bool avecFermeture = false}) {
    final groupe = _groupeSelectionne;
    if (groupe == null) {
      return Container(
        constraints: const BoxConstraints(minHeight: 280),
        alignment: Alignment.center,
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: const Text(
          'Sélectionnez un groupe pour afficher ses détails.',
          textAlign: TextAlign.center,
          style: TextStyle(color: Color(0xFF64748B)),
        ),
      );
    }
    final actif = groupe['actif'] == true;
    final membres = _membres(groupe);
    final responsable = _responsable(groupe);
    final nomResponsable = responsable == null
        ? 'Aucun responsable'
        : '${responsable['prenom'] ?? ''} ${responsable['nom'] ?? ''}'.trim();
    final id = groupe['id'].toString();
    final actionEnCours = _modificationsEnCours.contains(id);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A0F172A),
            blurRadius: 14,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const CircleAvatar(
                radius: 23,
                backgroundColor: Color(0xFFEFF6FF),
                foregroundColor: Color(0xFF1D4ED8),
                child: Icon(Icons.groups_outlined),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        Text(
                          groupe['label']?.toString() ?? 'Groupe',
                          style: const TextStyle(
                            color: Color(0xFF111827),
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        _badgeEtat(actif),
                      ],
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Aperçu et configuration du groupe',
                      style: TextStyle(color: Color(0xFF64748B), fontSize: 12),
                    ),
                  ],
                ),
              ),
              if (avecFermeture)
                IconButton(
                  tooltip: 'Fermer le groupe',
                  onPressed: () => setState(() {
                    _detailsOuvertsMobile = false;
                    _edition = false;
                  }),
                  icon: const Icon(Icons.close),
                ),
            ],
          ),
          const SizedBox(height: 18),
          if (_edition) ...[
            TextField(
              controller: _label,
              maxLength: 60,
              decoration: const InputDecoration(
                labelText: 'Nom du groupe',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _description,
              maxLength: 500,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Description',
                border: OutlineInputBorder(),
                alignLabelWithHint: true,
              ),
            ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _enregistrementEdition
                      ? null
                      : () => setState(() {
                          _edition = false;
                          _copierDansEdition(groupe);
                        }),
                  child: const Text('Annuler'),
                ),
                FilledButton.icon(
                  onPressed: _enregistrementEdition
                      ? null
                      : _enregistrerEdition,
                  icon: _enregistrementEdition
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save_outlined, size: 17),
                  label: const Text('Enregistrer'),
                ),
              ],
            ),
          ] else ...[
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () {
                    _copierDansEdition(groupe);
                    setState(() => _edition = true);
                  },
                  icon: const Icon(Icons.edit_outlined, size: 17),
                  label: const Text('Modifier'),
                ),
                OutlinedButton.icon(
                  onPressed: actionEnCours ? null : () => _changerEtat(groupe),
                  icon: actionEnCours
                      ? const SizedBox(
                          width: 15,
                          height: 15,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          actif
                              ? Icons.pause_circle_outline
                              : Icons.play_circle_outline,
                          size: 17,
                        ),
                  label: Text(actif ? 'Désactiver' : 'Activer'),
                ),
              ],
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: [
              _resume('Responsable', nomResponsable, Icons.person_outline),
              const SizedBox(width: 10),
              _resume(
                'Statut',
                actif ? 'Actif · visible dans les opérations' : 'Inactif',
                Icons.check_circle_outline,
              ),
            ],
          ),
          const SizedBox(height: 20),
          const Text(
            'DESCRIPTION',
            style: TextStyle(
              color: Color(0xFF64748B),
              fontSize: 11,
              fontWeight: FontWeight.w800,
              letterSpacing: .6,
            ),
          ),
          const SizedBox(height: 7),
          Text(
            groupe['description']?.toString().trim().isNotEmpty == true
                ? groupe['description'].toString()
                : 'Aucune description.',
            style: const TextStyle(color: Color(0xFF1F2937), height: 1.45),
          ),
          const Divider(height: 30),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Membres du groupe (${membres.length})',
                  style: const TextStyle(
                    color: Color(0xFF111827),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (membres.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: Text(
                'Aucun employé rattaché à ce groupe.',
                style: TextStyle(color: Color(0xFF64748B)),
              ),
            )
          else
            for (final membre in membres)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: CircleAvatar(
                  backgroundColor: membre['actif'] == true
                      ? const Color(0xFFEFF6FF)
                      : const Color(0xFFF1F5F9),
                  child: Text(
                    '${membre['prenom'] ?? ' '}'.trim().isEmpty
                        ? '?'
                        : membre['prenom'].toString()[0].toUpperCase(),
                    style: const TextStyle(
                      color: Color(0xFF334155),
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                title: Text(
                  '${membre['prenom'] ?? ''} ${membre['nom'] ?? ''}'.trim(),
                  style: const TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: Text(
                  membre['actif'] == true ? 'Actif' : 'Inactif',
                  style: const TextStyle(fontSize: 11),
                ),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    (membre['role']?.toString() ?? 'Employé').replaceAll(
                      '_',
                      ' ',
                    ),
                    style: const TextStyle(
                      fontSize: 10,
                      color: Color(0xFF475569),
                    ),
                  ),
                ),
              ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: Colors.white,
        foregroundColor: const Color(0xFF111827),
        surfaceTintColor: Colors.white,
        title: const Text(
          'Groupes',
          style: TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: FilledButton.icon(
              onPressed: () => _editer(),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF111827),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Nouveau groupe'),
            ),
          ),
        ],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(child: Text(_erreur!))
          : LayoutBuilder(
              builder: (context, contraintes) {
                final large = contraintes.maxWidth >= 960;
                final contenu = large
                    ? SizedBox(
                        height: (contraintes.maxHeight - 40)
                            .clamp(520.0, 100000.0)
                            .toDouble(),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 5,
                              child: _panneauListe(large: true),
                            ),
                            const SizedBox(width: 24),
                            Expanded(
                              flex: 7,
                              child: SingleChildScrollView(
                                child: _panneauDetails(),
                              ),
                            ),
                          ],
                        ),
                      )
                    : _detailsOuvertsMobile && _groupeSelectionne != null
                    ? _panneauDetails(avecFermeture: true)
                    : _panneauListe(large: false);
                return SingleChildScrollView(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1152),
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: contenu,
                      ),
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
