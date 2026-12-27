import 'package:divina_shopping/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'cadre_liste_vide.dart';
import 'avatar_profil.dart';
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
    required this.administrateur,
    this.groupeProprietaire,
  }) : assert(administrateur || groupeProprietaire != null);

  final List<Employe> Function() employes;
  final Map<String, String> Function() libellesGroupes;
  final Future<void> Function() onNouveau;
  final Future<void> Function(Employe) onModifier;
  final Future<void> Function(String action, Employe personne) onAction;
  final bool administrateur;
  final String? groupeProprietaire;

  @override
  State<PageEmployes> createState() => _PageEmployesState();
}

class _PageEmployesState extends State<PageEmployes> {
  String _role = 'TOUS';
  String _recherche = '';
  String? _groupe;

  static const _roles = [
    ('TOUS', 'Tous'),
    ('ADMINISTRATEUR', 'Administrateur'),
    ('PROPRIETAIRE', 'Propriétaire'),
    ('GESTIONNAIRE', 'Gestionnaire'),
    ('VENDEUR', 'Vendeur'),
    ('LIVREUR', 'Livreur'),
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
    final tousLesEmployes = widget.employes().where((employe) {
      return widget.administrateur ||
          (widget.groupeProprietaire != null &&
              employe.groupeId == widget.groupeProprietaire);
    }).toList();
    final liste = tousLesEmployes.where((employe) {
      final nomComplet = '${employe.prenom} ${employe.nom}'.toLowerCase();
      return (_role == 'TOUS' || employe.role == _role) &&
          correspondGroupe(_groupe, employe.groupeId) &&
          (recherche.isEmpty ||
              nomComplet.contains(recherche) ||
              employe.email.toLowerCase().contains(recherche));
    }).toList();

    final proprietaires = tousLesEmployes
        .where((employe) => employe.role == 'PROPRIETAIRE')
        .length;
    final gestionnaires = tousLesEmployes
        .where((employe) => employe.role == 'GESTIONNAIRE')
        .length;
    final vendeurs = tousLesEmployes
        .where((employe) => employe.role == 'VENDEUR')
        .length;

    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F8),
      body: SafeArea(
        child: Column(
          children: [
            Container(
              decoration: const BoxDecoration(
                color: Colors.white,
                border: Border(bottom: BorderSide(color: Color(0xFFE5E7EB))),
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1180),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          tooltip: 'Retour',
                          onPressed: () => Navigator.maybePop(context),
                          icon: const Icon(Icons.arrow_back),
                          color: const Color(0xFF4B5563),
                        ),
                        const Icon(Icons.groups_outlined, color: bleuNuit),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            widget.administrateur ? 'Employés' : 'Mes employés',
                            style: const TextStyle(
                              color: bleuNuit,
                              fontSize: 20,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (widget.administrateur)
                          FilledButton.icon(
                            onPressed: () => _executer(widget.onNouveau),
                            style: FilledButton.styleFrom(
                              backgroundColor: rougeC,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                            ),
                            icon: const Icon(Icons.add, size: 18),
                            label: const Text(
                              'NOUVEL EMPLOYÉ',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1180),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final desktop = constraints.maxWidth >= 768;
                      final wide = constraints.maxWidth >= 1024;
                      return Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                        child: Column(
                          children: [
                            _buildToolbar(wide),
                            const SizedBox(height: 14),
                            Expanded(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  border: Border.all(
                                    color: const Color(0xFFE5E7EB),
                                  ),
                                  borderRadius: BorderRadius.circular(14),
                                  boxShadow: const [
                                    BoxShadow(
                                      color: Color(0x0A111827),
                                      blurRadius: 12,
                                      offset: Offset(0, 3),
                                    ),
                                  ],
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Column(
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 14,
                                      ),
                                      child: Wrap(
                                        spacing: 16,
                                        runSpacing: 6,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          Row(
                                            children: [
                                              const Icon(
                                                Icons.groups_outlined,
                                                size: 19,
                                                color: bleuNuit,
                                              ),
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  '${liste.length} employés enregistrés',
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          Text(
                                            '$proprietaires Propriétaires · '
                                            '$gestionnaires Gestionnaires · '
                                            '$vendeurs Vendeur(s)',
                                            style: const TextStyle(
                                              color: Color(0xFF6B7280),
                                              fontSize: 13,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const Divider(
                                      height: 1,
                                      color: Color(0xFFE5E7EB),
                                    ),
                                    Expanded(
                                      child: liste.isEmpty
                                          ? const CadreListeVide(
                                              'Aucun employé trouvé.',
                                            )
                                          : desktop
                                          ? _buildTable(liste, libelles)
                                          : _buildCards(liste, libelles),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToolbar(bool wide) {
    final recherche = SizedBox(
      width: wide ? 280 : double.infinity,
      child: TextField(
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search),
          hintText: 'Rechercher un employé...',
          border: OutlineInputBorder(),
          isDense: true,
        ),
        onChanged: (value) => setState(() => _recherche = value),
      ),
    );
    final filtresRoles = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final (valeur, libelle) in _roles.where(
            (role) => widget.administrateur || role.$1 != 'ADMINISTRATEUR',
          )) ...[
            if (valeur != _roles.first.$1) const SizedBox(width: 8),
            ChoiceChip(
              key: ValueKey('role-filter-$valeur'),
              label: Text(libelle),
              selected: _role == valeur,
              selectedColor: rougeC,
              labelStyle: TextStyle(
                color: _role == valeur ? Colors.white : const Color(0xFF374151),
                fontWeight: FontWeight.w600,
              ),
              onSelected: (_) => setState(() => _role = valeur),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ],
      ),
    );
    final groupe = SizedBox(
      width: wide ? 220 : double.infinity,
      child: FiltreGroupe(
        valeur: _groupe,
        onChanged: (value) => setState(() => _groupe = value),
        visible: widget.administrateur,
      ),
    );

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A111827),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: wide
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
                SizedBox(width: double.infinity, child: filtresRoles),
                const SizedBox(height: 8),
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
            DataColumn(label: Text('EMPLOYÉ')),
            DataColumn(label: Text('E-MAIL')),
            DataColumn(label: Text('RÔLE')),
            DataColumn(label: Text('GROUPE')),
            DataColumn(label: Text('ACTIONS')),
          ],
          rows: [
            for (final personne in employes)
              DataRow(
                key: ValueKey('employee-row-${personne.id}'),
                cells: [
                  DataCell(
                    InkWell(
                      onTap: widget.administrateur
                          ? () => _executer(() => widget.onModifier(personne))
                          : null,
                      child: SizedBox(
                        width: 250,
                        child: Row(
                          children: [
                            AvatarEmploye(
                              employeId: personne.id,
                              prenom: personne.prenom,
                              rayon: 18,
                              couleur: _couleurRole(personne.role),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    '${personne.prenom} ${personne.nom}',
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    personne.email,
                                    style: const TextStyle(
                                      color: Color(0xFF6B7280),
                                      fontSize: 12,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  DataCell(_emailCell(personne.email)),
                  DataCell(
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _roleBadge(personne.role),
                        const SizedBox(height: 4),
                        _statutBadge(personne.actif),
                      ],
                    ),
                  ),
                  DataCell(
                    SizedBox(
                      width: 150,
                      child: Text(
                        '${libelles[personne.groupeId] ?? 'Sans groupe'}'
                        '${personne.lectureSeule ? ' · Lecture seule' : ''}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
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
          elevation: 0,
          shape: RoundedRectangleBorder(
            side: const BorderSide(color: Color(0xFFE5E7EB)),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 10, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    AvatarEmploye(
                      employeId: personne.id,
                      prenom: personne.prenom,
                      rayon: 19,
                      couleur: couleur,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: InkWell(
                        onTap: widget.administrateur
                            ? () => _executer(() => widget.onModifier(personne))
                            : null,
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
                    _actions(personne),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 48, top: 2),
                  child: _emailCell(personne.email, compact: true),
                ),
                Padding(
                  padding: const EdgeInsets.only(left: 48, top: 5),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _roleBadge(personne.role),
                      _detail(
                        Icons.groups_outlined,
                        '${libelles[personne.groupeId] ?? 'Sans groupe'}'
                        '${personne.lectureSeule ? ' · Lecture seule' : ''}',
                      ),
                      _statutBadge(personne.actif),
                    ],
                  ),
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
        if (widget.administrateur)
          IconButton(
            tooltip: 'Modifier l’employé',
            visualDensity: VisualDensity.compact,
            iconSize: 19,
            onPressed: () => _executer(() => widget.onModifier(personne)),
            icon: const Icon(Icons.edit_outlined),
          ),
        if (widget.administrateur || personne.role != 'PROPRIETAIRE')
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
              if (widget.administrateur || personne.role != 'PROPRIETAIRE')
                PopupMenuItem(
                  value: 'basculer_acces',
                  child: Text(personne.actif ? 'Bloquer' : 'Activer'),
                ),
              if (widget.administrateur) ...[
                const PopupMenuItem(
                  value: 'reinitialiser',
                  child: Text('Réinitialiser le mot de passe'),
                ),
                const PopupMenuItem(value: 'modifier', child: Text('Modifier')),
              ],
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
    'ADMINISTRATEUR' => Colors.black,
    'PROPRIETAIRE' => const Color(0xFF7C3AED),
    'GESTIONNAIRE' => const Color(0xFF2563EB),
    'VENDEUR' => const Color(0xFF059669),
    _ => bleuC,
  };

  String _libelleRole(String role) => switch (role) {
    'ADMINISTRATEUR' => 'Administrateur',
    'LIVREUR' => 'Livreur',
    'PROPRIETAIRE' => 'Propriétaire',
    'GESTIONNAIRE' => 'Gestionnaire',
    'VENDEUR' => 'Vendeur',
    _ => role,
  };
}
