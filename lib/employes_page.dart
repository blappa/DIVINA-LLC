import 'package:divina_shopping/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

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

  static const _roles = [
    ('TOUS', 'Tous'),
    ('PROPRIETAIRE', 'Propriétaire'),
    ('GESTIONNAIRE', 'Gestionnaire'),
    ('VENDEUR', 'Vendeur'),
  ];

  Future<void> _executer(Future<void> Function() action) async {
    await action();
    if (mounted) setState(() {});
  }

  Future<void> _ouvrirEmail(String email) async {
    try {
      final ouvert = await launchUrl(
        Uri(scheme: 'mailto', path: email),
        mode: LaunchMode.externalApplication,
      );
      if (!ouvert && mounted) {
        _message('Aucune application e-mail disponible.');
      }
    } catch (_) {
      if (mounted) _message('Impossible d’ouvrir cette adresse e-mail.');
    }
  }

  Future<void> _copierEmail(String email) async {
    await Clipboard.setData(ClipboardData(text: email));
    if (mounted) _message('Adresse e-mail copiée.');
  }

  void _message(String texte) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(texte)));
  }

  @override
  Widget build(BuildContext context) {
    final libelles = widget.libellesGroupes();
    final recherche = _recherche.trim().toLowerCase();
    final liste = widget.employes().where((employe) {
      final nomComplet = '${employe.prenom} ${employe.nom}'.toLowerCase();
      return (_role == 'TOUS' || employe.role == _role) &&
          correspondGroupe(_groupe, employe.groupeId) &&
          (recherche.isEmpty ||
              nomComplet.contains(recherche) ||
              employe.email.toLowerCase().contains(recherche));
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Utilisateurs'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.icon(
              onPressed: () => _executer(widget.onNouveau),
              style: FilledButton.styleFrom(
                backgroundColor: rougeC,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
              icon: const Icon(Icons.person_add_alt_1, size: 18),
              label: const Text(
                'NOUVEL EMPLOYÉ',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final desktop = constraints.maxWidth >= 900;
          return Column(
            children: [
              _buildToolbar(desktop),
              const Divider(height: 1),
              Expanded(
                child: liste.isEmpty
                    ? const CadreListeVide('Aucun employé trouvé.')
                    : desktop
                    ? _buildTable(liste, libelles)
                    : _buildCards(liste, libelles),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildToolbar(bool desktop) {
    final recherche = SizedBox(
      width: desktop ? 300 : double.infinity,
      child: TextField(
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          hintText: 'Rechercher un employé',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        onChanged: (value) => setState(() => _recherche = value),
      ),
    );
    final filtresRoles = Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final (valeur, libelle) in _roles)
          ChoiceChip(
            key: ValueKey('role-filter-$valeur'),
            label: Text(libelle),
            selected: _role == valeur,
            onSelected: (_) => setState(() => _role = valeur),
            visualDensity: VisualDensity.compact,
          ),
      ],
    );
    final groupe = SizedBox(
      width: desktop ? 210 : double.infinity,
      child: FiltreGroupe(
        valeur: _groupe,
        onChanged: (value) => setState(() => _groupe = value),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
      child: desktop
          ? Row(
              children: [
                recherche,
                const SizedBox(width: 12),
                Expanded(child: filtresRoles),
                const SizedBox(width: 12),
                groupe,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                recherche,
                const SizedBox(height: 8),
                filtresRoles,
                groupe,
              ],
            ),
    );
  }

  Widget _buildTable(List<Employe> employes, Map<String, String> libelles) {
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: DataTable(
          headingRowHeight: 48,
          dataRowMinHeight: 62,
          dataRowMaxHeight: 72,
          columns: const [
            DataColumn(label: Text('EMPLOYÉ / NOM')),
            DataColumn(label: Text('E-MAIL')),
            DataColumn(label: Text('RÔLE')),
            DataColumn(label: Text('GROUPE / AGENCE')),
            DataColumn(label: Text('STATUT')),
            DataColumn(label: Text('ACTIONS')),
          ],
          rows: [
            for (final personne in employes)
              DataRow(
                key: ValueKey('employee-row-${personne.id}'),
                cells: [
                  DataCell(
                    InkWell(
                      onTap: () => _executer(() => widget.onModifier(personne)),
                      child: SizedBox(
                        width: 185,
                        child: Text(
                          '${personne.prenom} ${personne.nom}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                  ),
                  DataCell(_emailCell(personne.email)),
                  DataCell(_roleBadge(personne.role)),
                  DataCell(
                    SizedBox(
                      width: 150,
                      child: Text(
                        libelles[personne.groupeId] ?? 'Sans groupe',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  DataCell(_statutBadge(personne.actif)),
                  DataCell(_actions(personne)),
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCards(List<Employe> employes, Map<String, String> libelles) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 20),
      itemCount: employes.length,
      itemBuilder: (context, index) {
        final personne = employes[index];
        final couleur = _couleurRole(personne.role);
        return Card(
          key: ValueKey('employee-row-${personne.id}'),
          margin: const EdgeInsets.symmetric(vertical: 5),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 10, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 19,
                      backgroundColor: couleur,
                      child: Text(
                        personne.prenom.isEmpty
                            ? '?'
                            : personne.prenom[0].toUpperCase(),
                        style: const TextStyle(color: Colors.white),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        onTap: () =>
                            _executer(() => widget.onModifier(personne)),
                        child: Text(
                          '${personne.prenom} ${personne.nom}',
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontSize: 16,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    _roleBadge(personne.role),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 48, top: 4),
                  child: _emailCell(personne.email, compact: true),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 48, top: 4),
                  child: Wrap(
                    spacing: 14,
                    runSpacing: 4,
                    children: [
                      _detail(
                        Icons.groups_outlined,
                        libelles[personne.groupeId] ?? 'Sans groupe',
                      ),
                      _statutBadge(personne.actif),
                    ],
                  ),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: _actions(personne),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _emailCell(String email, {bool compact = false}) {
    return SizedBox(
      width: compact ? double.infinity : 245,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: InkWell(
              onTap: () => _ouvrirEmail(email),
              child: Text(
                email,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  decoration: TextDecoration.underline,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Copier l’adresse e-mail',
            visualDensity: VisualDensity.compact,
            iconSize: 18,
            onPressed: () => _copierEmail(email),
            icon: const Icon(Icons.copy_outlined),
          ),
        ],
      ),
    );
  }

  Widget _actions(Employe personne) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Modifier l’employé',
          visualDensity: VisualDensity.compact,
          iconSize: 19,
          onPressed: () => _executer(() => widget.onModifier(personne)),
          icon: const Icon(Icons.edit_outlined),
        ),
        IconButton(
          tooltip: 'Réinitialiser le mot de passe',
          visualDensity: VisualDensity.compact,
          iconSize: 19,
          onPressed: () =>
              _executer(() => widget.onAction('reinitialiser', personne)),
          icon: const Icon(Icons.lock_reset_outlined),
        ),
        PopupMenuButton<String>(
          tooltip: 'Autres actions',
          padding: EdgeInsets.zero,
          onSelected: (action) =>
              _executer(() => widget.onAction(action, personne)),
          itemBuilder: (context) => [
            if (personne.role != 'PROPRIETAIRE')
              const PopupMenuItem(
                value: 'livraisons',
                child: Text('Accès aux livraisons'),
              ),
            PopupMenuItem(
              value: 'basculer_acces',
              child: Text(personne.actif ? 'Bloquer' : 'Activer'),
            ),
            const PopupMenuItem(
              value: 'reinitialiser',
              child: Text('Réinitialiser le mot de passe'),
            ),
            const PopupMenuItem(value: 'modifier', child: Text('Modifier')),
          ],
          icon: const Icon(Icons.more_vert),
        ),
      ],
    );
  }

  Widget _roleBadge(String role) {
    final couleur = _couleurRole(role);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: couleur.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        _libelleRole(role),
        style: TextStyle(
          color: couleur,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }

  Widget _statutBadge(bool actif) {
    final couleur = actif ? const Color(0xFF218653) : const Color(0xFFB54735);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: couleur.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            actif ? Icons.check_circle : Icons.block,
            size: 14,
            color: couleur,
          ),
          const SizedBox(width: 4),
          Text(
            actif ? 'Actif' : 'Bloqué',
            style: TextStyle(
              color: couleur,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _detail(IconData icon, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: Colors.blueGrey),
        const SizedBox(width: 4),
        Text(label, style: const TextStyle(fontSize: 13)),
      ],
    );
  }

  Color _couleurRole(String role) => switch (role) {
    'PROPRIETAIRE' => rougeC,
    'GESTIONNAIRE' => vertC,
    _ => bleuC,
  };

  String _libelleRole(String role) => switch (role) {
    'PROPRIETAIRE' => 'Propriétaire',
    'GESTIONNAIRE' => 'Gestionnaire',
    'VENDEUR' => 'Vendeur',
    _ => role,
  };
}
