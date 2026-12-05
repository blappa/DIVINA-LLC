import 'package:flutter/material.dart';

import 'app.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

class FormulaireValidationVentes extends StatefulWidget {
  const FormulaireValidationVentes({super.key});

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
          title: const Text('Autoriser les ventes sans validation'),
          subtitle: const Text(
            'Désactivé : votre validation est exigée pour toutes les ventes.',
          ),
          value: _autorisees,
          onChanged: (value) => setState(() => _autorisees = value),
        ),
        const Divider(),
        const Text(
          'EXCEPTIONS PAR EMPLOYÉ',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        const Text(
          'Les employés bloqués doivent toujours obtenir votre validation.',
        ),
        if (_employes.isEmpty)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('Aucun vendeur ou gestionnaire.'),
          )
        else
          Expanded(
            child: ListView.builder(
              itemCount: _employes.length,
              itemBuilder: (context, index) {
                final employe = _employes[index];
                return SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${employe.prenom} ${employe.nom}'),
                  subtitle: Text(
                    '${employe.role}${employe.actif ? '' : ' · inactif'}\n'
                    '${_exclusions.contains(employe.id) ? 'Validation obligatoire' : 'Autorisé si le réglage général est activé'}',
                  ),
                  value: !_exclusions.contains(employe.id),
                  onChanged: (value) => setState(() {
                    if (value) {
                      _exclusions.remove(employe.id);
                    } else {
                      _exclusions.add(employe.id);
                    }
                  }),
                );
              },
            ),
          ),
      ],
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
    appBar: AppBar(
      title: const Text('Validation des ventes'),
      backgroundColor: bleuNuit,
      foregroundColor: Colors.white,
    ),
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
