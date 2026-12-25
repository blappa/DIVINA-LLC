import 'dart:async';

import 'package:flutter/material.dart';

import 'app.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

class DemandeCodeBarres {
  const DemandeCodeBarres({required this.id, required this.nom});

  final String id;
  final String nom;
}

class ControleurAlertesArticles extends ChangeNotifier {
  final Map<String, List<DemandeCodeBarres>> _demandes = {};
  final Set<String> _demandesEnCours = {};
  Timer? _timer;
  Future<void>? _chargement;
  bool _dispose = false;
  Object? erreur;

  List<DemandeCodeBarres> demandesPour(String code) =>
      _demandes[code] ?? const [];

  void demarrer() {
    unawaited(actualiser());
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(actualiser());
    });
  }

  Future<void> actualiser() {
    final enCours = _chargement;
    if (enCours != null) return enCours;
    final futur = _charger();
    _chargement = futur;
    return futur.whenComplete(() => _chargement = null);
  }

  Future<void> _charger() async {
    try {
      final resultat = await Supa.getDemandesCodeBarresArticles();
      final demandes = <String, List<DemandeCodeBarres>>{};
      for (final demande in resultat) {
        final code = demande['article_code'] as String;
        final nom = demande['demandeur_nom'] as String;
        demandes
            .putIfAbsent(code, () => [])
            .add(
              DemandeCodeBarres(id: demande['demande_id'] as String, nom: nom),
            );
      }
      if (_dispose) return;
      _demandes
        ..clear()
        ..addAll(demandes);
      erreur = null;
    } catch (error) {
      if (_dispose) return;
      erreur = error;
    }
    notifyListeners();
  }

  Future<void> demander(String code) async {
    if (!_demandesEnCours.add(code)) {
      throw StateError('Une demande est déjà en cours.');
    }
    try {
      await Supa.demanderNouveauCodeBarres(code);
      await _actualiserApresMutation();
    } finally {
      _demandesEnCours.remove(code);
    }
  }

  Future<String> valider(String id) async {
    final code = await Supa.validerDemandeCodeBarres(id);
    await _actualiserApresMutation();
    return code;
  }

  Future<void> refuser(String id) async {
    await Supa.refuserDemandeCodeBarres(id);
    await _actualiserApresMutation();
  }

  Future<void> _actualiserApresMutation() async {
    final enCours = _chargement;
    if (enCours != null) await enCours;
    if (_dispose) return;
    await actualiser();
  }

  @override
  void dispose() {
    _dispose = true;
    _timer?.cancel();
    super.dispose();
  }
}

class CarteArticle extends StatelessWidget {
  const CarteArticle({
    super.key,
    required this.child,
    this.onTap,
    this.color,
    this.actionEnHautADroite,
    this.margin = const EdgeInsets.only(bottom: 10),
  });

  final Widget child;
  final VoidCallback? onTap;
  final Color? color;
  final Widget? actionEnHautADroite;
  final EdgeInsetsGeometry margin;

  @override
  Widget build(BuildContext context) => Padding(
    padding: margin,
    child: Material(
      color: color ?? Theme.of(context).cardColor,
      borderRadius: BorderRadius.circular(16),
      elevation: 1,
      shadowColor: Colors.black26,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: actionEnHautADroite == null
            ? Padding(padding: const EdgeInsets.all(16), child: child)
            : Stack(
                children: [
                  Padding(padding: const EdgeInsets.all(16), child: child),
                  Positioned(top: 0, right: 0, child: actionEnHautADroite!),
                ],
              ),
      ),
    ),
  );
}

class AlertesArticle extends StatelessWidget {
  const AlertesArticle({
    super.key,
    required this.stock,
    this.autresAlertes = const [],
    this.controleur,
    this.code,
    this.role,
    this.onCodeModifie,
  });

  final int stock;
  final List<String> autresAlertes;
  final ControleurAlertesArticles? controleur;
  final String? code;
  final String? role;
  final ValueChanged<String>? onCodeModifie;

  @override
  Widget build(BuildContext context) {
    final controleur = this.controleur;
    if (controleur == null) return _construireMenu(context);
    return ListenableBuilder(
      listenable: controleur,
      builder: (context, _) => _construireMenu(context),
    );
  }

  Widget _construireMenu(BuildContext context) {
    final controleur = this.controleur;
    final code = this.code;
    final demandes = controleur != null && code != null
        ? controleur.demandesPour(code)
        : const <DemandeCodeBarres>[];
    final alertes = <String>[
      if (stock <= 0)
        'Rupture de stock'
      else if (stock < 5)
        'Stock faible : $stock article(s)',
      ...autresAlertes,
    ];
    final erreur = controleur?.erreur;
    final peutDemander =
        controleur != null &&
        code != null &&
        const ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE'].contains(role);
    return PopupMenuButton<String>(
      tooltip: 'Alertes de l’article',
      onOpened: controleur == null
          ? null
          : () => unawaited(controleur.actualiser()),
      onSelected: (action) async {
        if (action == 'actualiser') {
          await controleur!.actualiser();
          return;
        }
        if (action.startsWith('traiter:')) {
          final decision = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Demande de nouveau code-barres'),
              content: const Text(
                'Valider remplacera immédiatement le code-barres existant.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('ANNULER'),
                ),
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('REFUSER'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(context, true),
                  child: const Text('VALIDER'),
                ),
              ],
            ),
          );
          if (decision == null || !context.mounted) return;
          try {
            final id = action.substring('traiter:'.length);
            if (decision) {
              final nouveauCode = await controleur!.valider(id);
              if (!context.mounted) return;
              onCodeModifie!(nouveauCode);
            } else {
              await controleur!.refuser(id);
            }
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  decision ? 'Code-barres remplacé.' : 'Demande refusée.',
                ),
              ),
            );
          } catch (error) {
            if (!context.mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Impossible de traiter la demande : ${texteErreur(error)}',
                ),
              ),
            );
          }
          return;
        }
        if (action != 'demander') return;
        try {
          await controleur!.demander(code!);
          if (!context.mounted) return;
          final erreurChargement = controleur.erreur;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                erreurChargement == null
                    ? 'Demande de nouveau code-barres envoyée.'
                    : 'Demande envoyée, mais les alertes ne peuvent pas être '
                          'actualisées : ${texteErreur(erreurChargement)}',
              ),
            ),
          );
        } catch (error) {
          if (!context.mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Impossible d’envoyer la demande : ${texteErreur(error)}',
              ),
            ),
          );
        }
      },
      icon: Badge(
        isLabelVisible:
            erreur != null || alertes.isNotEmpty || demandes.isNotEmpty,
        label: Text(
          erreur != null ? '!' : '${alertes.length + demandes.length}',
        ),
        child: const Icon(Icons.notifications_outlined),
      ),
      itemBuilder: (context) => [
        if (erreur != null)
          const PopupMenuItem<String>(
            value: 'actualiser',
            child: Text('Alertes indisponibles — réessayer'),
          ),
        if (alertes.isEmpty && demandes.isEmpty && erreur == null)
          const PopupMenuItem<String>(
            enabled: false,
            child: Text('Aucune alerte'),
          )
        else
          for (final alerte in alertes)
            PopupMenuItem<String>(enabled: false, child: Text(alerte)),
        for (final demande in demandes)
          PopupMenuItem<String>(
            enabled: role == 'ADMINISTRATEUR' && onCodeModifie != null,
            value: 'traiter:${demande.id}',
            child: Text('Nouveau code-barres demandé par ${demande.nom}'),
          ),
        if (peutDemander)
          const PopupMenuItem<String>(
            value: 'demander',
            child: Text('Demander un nouveau code-barres'),
          ),
      ],
    );
  }
}

class BadgeStockArticle extends StatelessWidget {
  const BadgeStockArticle({super.key, required this.stock});

  final int stock;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(
      color: const Color(0xFFEAF0F8),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Text(
      'Stock : $stock',
      style: const TextStyle(
        color: bleuNuit,
        fontSize: 12,
        fontWeight: FontWeight.w700,
      ),
    ),
  );
}

class BadgePrixVenteArticle extends StatelessWidget {
  const BadgePrixVenteArticle({super.key, required this.prix});

  final int? prix;

  @override
  Widget build(BuildContext context) {
    final sansPrix = prix == null || prix! <= 0;
    final couleur = sansPrix ? Colors.red.shade50 : doreClair;
    final couleurTexte = sansPrix ? Colors.red.shade800 : bleuNuit;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: couleur,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: sansPrix ? Colors.red.shade200 : dore),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'PRIX DE VENTE',
            style: TextStyle(
              color: couleurTexte,
              fontSize: 10,
              fontWeight: FontWeight.w600,
            ),
          ),
          Text(
            prix == null ? 'Prix indisponible' : '$prix FCFA',
            style: TextStyle(fontWeight: FontWeight.w900, color: couleurTexte),
          ),
        ],
      ),
    );
  }
}
