import 'package:flutter/material.dart';

import 'app.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

class FormulaireValidationVentes extends StatefulWidget {
  const FormulaireValidationVentes({
    super.key,
    this.onModification,
    this.indisponible = false,
  });

  final VoidCallback? onModification;
  final bool indisponible;

  @override
  State<FormulaireValidationVentes> createState() =>
      FormulaireValidationVentesState();
}

class FormulaireValidationVentesState
    extends State<FormulaireValidationVentes> {
  bool _chargement = true;
  String? _erreur;
  bool _autorisees = false;
  bool _autoriseesInitial = false;
  List<Employe> _employes = [];
  Set<String> _exclusions = {};
  Set<String> _exclusionsInitiales = {};
  final ScrollController _controleurEmployes = ScrollController();

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final autorisees = await Supa.getVentesDirectesAutorisees();
      final exclusions = await Supa.getExclusionsVentesDirectes();
      final employes = await Supa.getEmployes();
      if (!mounted) return;
      setState(() {
        _autorisees = _autoriseesInitial = autorisees;
        _exclusions = {...exclusions};
        _exclusionsInitiales = {...exclusions};
        _employes = employes
            .where((e) => e.role == 'VENDEUR' || e.role == 'GESTIONNAIRE')
            .toList();
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  /// Enregistre uniquement les réglages modifiés.
  Future<void> enregistrer() async {
    if (_chargement || _erreur != null) return;
    if (_autorisees != _autoriseesInitial) {
      await Supa.reglerVentesDirectes(_autorisees);
      _autoriseesInitial = _autorisees;
    }
    final modifies = _exclusions
        .difference(_exclusionsInitiales)
        .map((id) => (id, true))
        .followedBy(
          _exclusionsInitiales.difference(_exclusions).map((id) => (id, false)),
        );
    for (final (id, exclu) in modifies) {
      await Supa.reglerExclusionVentesDirectes(id, exclu);
    }
    _exclusionsInitiales = {..._exclusions};
  }

  @override
  void dispose() {
    _controleurEmployes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_chargement) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_erreur != null) {
      return Column(
        children: [
          Text('Impossible de charger les réglages : $_erreur'),
          TextButton(onPressed: _charger, child: const Text('RÉESSAYER')),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          visualDensity: VisualDensity.compact,
          title: const Text('Autoriser les ventes sans versement'),
          subtitle: const Text(
            'Désactivé : votre validation est exigée pour toutes les ventes.',
          ),
          value: _autorisees,
          onChanged: widget.indisponible
              ? null
              : (value) {
                  setState(() => _autorisees = value);
                  widget.onModification?.call();
                },
        ),
        const Divider(),
        const Text(
          'Exceptions par employé',
          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
        ),
        const Text(
          'Les exceptions bloquées doivent toujours obtenir votre validation.',
        ),
        if (_employes.isEmpty)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('Aucun vendeur ou gestionnaire.'),
          )
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final colonnes = constraints.maxWidth >= 560 ? 2 : 1;
              final lignes = (_employes.length + colonnes - 1) ~/ colonnes;
              final hauteurContenu = lignes * 72 + (lignes - 1) * 8;
              final hauteur = hauteurContenu > 168
                  ? 168.0
                  : hauteurContenu.toDouble();
              return SizedBox(
                key: const ValueKey('exceptions-employes'),
                height: hauteur,
                child: Scrollbar(
                  controller: _controleurEmployes,
                  thumbVisibility: hauteurContenu > 168,
                  child: GridView.builder(
                    controller: _controleurEmployes,
                    padding: EdgeInsets.zero,
                    itemCount: _employes.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: colonnes,
                      mainAxisExtent: 72,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 8,
                    ),
                    itemBuilder: (context, index) =>
                        _carteException(_employes[index]),
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  Widget _carteException(Employe employe) {
    const couleurs = [
      Color(0xFF0F766E),
      Color(0xFF2563EB),
      Color(0xFF65A30D),
      Color(0xFFDB2777),
      Color(0xFF7C3AED),
    ];
    final couleur = couleurs[employe.id.hashCode.abs() % couleurs.length];
    final initiales =
        ('${employe.prenom.isEmpty ? '' : employe.prenom.substring(0, 1)}'
                '${employe.nom.isEmpty ? '' : employe.nom.substring(0, 1)}')
            .toUpperCase();
    final autorisee = !_exclusions.contains(employe.id);
    final nom = '${employe.prenom} ${employe.nom}'.trim();

    return Container(
      key: ValueKey('exception-employe-${employe.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFBFC),
        border: Border.all(color: const Color(0xFFE1E5EB)),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 16,
            backgroundColor: couleur,
            child: Text(
              initiales.isEmpty ? '?' : initiales,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        nom,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 12,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF2FF),
                        borderRadius: BorderRadius.circular(5),
                      ),
                      child: Text(
                        employe.role,
                        style: const TextStyle(
                          color: Color(0xFF1D4ED8),
                          fontWeight: FontWeight.bold,
                          fontSize: 8,
                        ),
                      ),
                    ),
                  ],
                ),
                Text(
                  '${autorisee ? 'Autorisé si le réglage général est activé' : 'Validation obligatoire'}'
                  '${employe.actif ? '' : ' · inactif'}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, color: Colors.black54),
                ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Switch(
            value: autorisee,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onChanged: widget.indisponible
                ? null
                : (value) {
                    setState(() {
                      if (value) {
                        _exclusions.remove(employe.id);
                      } else {
                        _exclusions.add(employe.id);
                      }
                    });
                    widget.onModification?.call();
                  },
          ),
        ],
      ),
    );
  }
}

class VentesDirectesPage extends StatefulWidget {
  const VentesDirectesPage({super.key});

  @override
  State<VentesDirectesPage> createState() => _VentesDirectesPageState();
}

class _VentesDirectesPageState extends State<VentesDirectesPage> {
  bool _chargement = true;
  bool _modification = false;
  bool _autorisees = false;
  String? _erreur;
  List<Employe> _employes = [];
  Set<String> _exclusions = {};

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final autorisees = await Supa.getVentesDirectesAutorisees();
      final exclusions = await Supa.getExclusionsVentesDirectes();
      final employes = await Supa.getEmployes();
      if (!mounted) return;
      setState(() {
        _autorisees = autorisees;
        _exclusions = exclusions;
        _employes = employes
            .where((e) => e.role == 'VENDEUR' || e.role == 'GESTIONNAIRE')
            .toList();
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  Future<void> _modifier(Future<void> Function() action) async {
    setState(() => _modification = true);
    try {
      await action();
      await _charger();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Modification non confirmée : ${texteErreur(error)}'),
        ),
      );
      await _charger();
    } finally {
      if (mounted) setState(() => _modification = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Validation des ventes')),
    body: _chargement
        ? const Center(child: CircularProgressIndicator())
        : _erreur != null
        ? Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Impossible de charger les réglages : $_erreur'),
                TextButton(onPressed: _charger, child: const Text('RÉESSAYER')),
              ],
            ),
          )
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SwitchListTile(
                title: const Text('Autoriser les ventes sans validation'),
                subtitle: const Text(
                  'Les ventes autorisées sont proposées aux livreurs et suivies par leur créateur. Désactivez ce réglage pour exiger votre validation pour tous.',
                ),
                value: _autorisees,
                onChanged: _modification
                    ? null
                    : (value) =>
                          _modifier(() => Supa.reglerVentesDirectes(value)),
              ),
              const Divider(),
              const Text(
                'EXCEPTIONS PAR EMPLOYÉ',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
              const Text(
                'Les employés bloqués doivent toujours obtenir votre validation, même lorsque les ventes directes sont autorisées.',
              ),
              for (final employe in _employes)
                SwitchListTile(
                  title: Text('${employe.prenom} ${employe.nom}'),
                  subtitle: Text(
                    '${employe.role}${employe.actif ? '' : ' · inactif'}\n'
                    '${_exclusions.contains(employe.id) ? 'Validation obligatoire' : 'Autorisé si le réglage général est activé'}',
                  ),
                  value: !_exclusions.contains(employe.id),
                  secondary: const Icon(Icons.person_outline),
                  onChanged: _modification
                      ? null
                      : (value) => _modifier(
                          () => Supa.reglerExclusionVentesDirectes(
                            employe.id,
                            !value,
                          ),
                        ),
                ),
              if (_employes.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('Aucun vendeur ou gestionnaire.'),
                ),
              if (!_autorisees)
                const Text(
                  'Les ventes directes sont désactivées pour tous. Les exceptions seront conservées lors de leur réactivation.',
                ),
            ],
          ),
  );
}
