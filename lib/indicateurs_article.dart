import 'dart:async';

import 'package:flutter/material.dart';

import 'app.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

class DemandeCodeBarres {
  const DemandeCodeBarres({
    required this.id,
    required this.nom,
    required this.statut,
    required this.aMoi,
    required this.confirmee,
  });

  final String id;
  final String nom;
  final String statut;
  final bool aMoi;
  final bool confirmee;

  bool get enAttente => statut == 'A_VALIDER';
  bool get decisionAConfirmer => aMoi && !enAttente && !confirmee;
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
        demandes
            .putIfAbsent(code, () => [])
            .add(
              DemandeCodeBarres(
                id: demande['demande_id'] as String,
                nom: demande['demandeur_nom'] as String,
                statut: demande['statut'] as String,
                aMoi: demande['a_moi'] == true,
                confirmee: demande['confirme_le'] != null,
              ),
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

  bool demandeEnCours(String code) => _demandesEnCours.contains(code);

  Future<void> demander(String code) async {
    if (!_demandesEnCours.add(code)) {
      throw StateError('Une demande est déjà en cours.');
    }
    notifyListeners();
    try {
      await Supa.demanderNouveauCodeBarres(code);
      await _actualiserApresMutation();
    } finally {
      _demandesEnCours.remove(code);
      if (!_dispose) notifyListeners();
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

  Future<void> confirmer(String id) async {
    await Supa.confirmerDecisionCodeBarres(id);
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
    final nombre =
        _textesAlertes().length +
        demandes.where((d) => d.enAttente || d.decisionAConfirmer).length;
    final erreur = controleur?.erreur;
    return PopupMenuButton<void>(
      tooltip: 'Alertes de l’article',
      constraints: const BoxConstraints(minWidth: 280, maxWidth: 360),
      onOpened: controleur == null
          ? null
          : () => unawaited(controleur.actualiser()),
      icon: Badge(
        isLabelVisible: erreur != null || nombre > 0,
        label: Text(erreur != null ? '!' : '$nombre'),
        child: const Icon(Icons.notifications_outlined),
      ),
      itemBuilder: (context) => [
        PopupMenuItem<void>(enabled: false, child: _PanneauAlertes(this)),
      ],
    );
  }

  List<String> _textesAlertes() => [
    if (stock <= 0)
      'Rupture de stock'
    else if (stock < 5)
      'Stock faible : $stock article(s)',
    ...autresAlertes,
  ];
}

/// Contenu de la fenêtre d'alerte, actualisé sans la refermer.
class _PanneauAlertes extends StatefulWidget {
  const _PanneauAlertes(this.alerte);

  final AlertesArticle alerte;

  @override
  State<_PanneauAlertes> createState() => _PanneauAlertesState();
}

class _PanneauAlertesState extends State<_PanneauAlertes> {
  late String? _code = widget.alerte.code;
  bool _traitement = false;
  String? _message;

  Future<void> _decider(String id, {required bool accepte}) async {
    final controleur = widget.alerte.controleur!;
    setState(() {
      _traitement = true;
      _message = null;
    });
    try {
      if (accepte) {
        final nouveauCode = await controleur.valider(id);
        widget.alerte.onCodeModifie?.call(nouveauCode);
        if (mounted) setState(() => _code = nouveauCode);
      } else {
        await controleur.refuser(id);
      }
    } catch (error) {
      if (mounted) {
        setState(
          () => _message =
              'Impossible de traiter la demande : ${texteErreur(error)}',
        );
      }
    } finally {
      if (mounted) setState(() => _traitement = false);
    }
  }

  Future<void> _demander() async {
    setState(() => _message = null);
    try {
      await widget.alerte.controleur!.demander(_code!);
    } catch (error) {
      if (mounted) {
        setState(
          () => _message =
              'Impossible d’envoyer la demande : ${texteErreur(error)}',
        );
      }
    }
  }

  Future<void> _confirmer(String id) async {
    setState(() {
      _traitement = true;
      _message = null;
    });
    try {
      await widget.alerte.controleur!.confirmer(id);
    } catch (error) {
      if (mounted) {
        setState(
          () => _message =
              'Impossible de confirmer la décision : ${texteErreur(error)}',
        );
      }
    } finally {
      if (mounted) setState(() => _traitement = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controleur = widget.alerte.controleur;
    if (controleur == null) return _contenu(const []);
    return ListenableBuilder(
      listenable: controleur,
      builder: (context, _) =>
          _contenu(_code == null ? const [] : controleur.demandesPour(_code!)),
    );
  }

  Widget _contenu(List<DemandeCodeBarres> demandes) {
    final alerte = widget.alerte;
    final controleur = alerte.controleur;
    final textes = alerte._textesAlertes();
    final administrateur =
        alerte.role == 'ADMINISTRATEUR' && alerte.onCodeModifie != null;
    final peutDemander =
        controleur != null &&
        _code != null &&
        const ['VENDEUR', 'GESTIONNAIRE', 'PROPRIETAIRE'].contains(alerte.role);
    const rougeGras = TextStyle(color: rougeC, fontWeight: FontWeight.bold);
    return SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (controleur?.erreur != null)
            TextButton(
              onPressed: () => unawaited(controleur!.actualiser()),
              child: const Text('Alertes indisponibles — réessayer'),
            ),
          if (textes.isEmpty && demandes.isEmpty && controleur?.erreur == null)
            const Text('Aucune alerte'),
          for (final texte in textes)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Text(texte, style: rougeGras),
            ),
          if (administrateur)
            for (final demande in demandes)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: switch (demande.statut) {
                    'VALIDEE' => Colors.green.shade200,
                    'REFUSEE' => Colors.red.shade200,
                    _ => Colors.yellow.shade200,
                  },
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Demande de nouveau code-barres - par ${demande.nom}',
                        style: const TextStyle(
                          color: Colors.black87,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (demande.enAttente) ...[
                      IconButton(
                        tooltip: 'Valider',
                        visualDensity: VisualDensity.compact,
                        onPressed: _traitement
                            ? null
                            : () => _decider(demande.id, accepte: true),
                        icon: const Text('✅'),
                      ),
                      IconButton(
                        tooltip: 'Rejeter',
                        visualDensity: VisualDensity.compact,
                        onPressed: _traitement
                            ? null
                            : () => _decider(demande.id, accepte: false),
                        icon: const Text('❌'),
                      ),
                    ],
                  ],
                ),
              ),
          if (peutDemander)
            for (final demande in demandes.where(
              (demande) => demande.aMoi && !demande.enAttente,
            ))
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Checkbox(
                  value: demande.confirmee,
                  onChanged: demande.confirmee || _traitement
                      ? null
                      : (_) => _confirmer(demande.id),
                ),
                title: Text(
                  demande.statut == 'VALIDEE'
                      ? 'Demande de code-barres validée'
                      : 'Demande de code-barres rejetée',
                ),
                subtitle: demande.confirmee
                    ? const Text('Décision confirmée')
                    : const Text('Cochez pour confirmer la décision'),
              ),
          if (peutDemander) _boutonGenerer(demandes),
          if (_message != null) Text(_message!, style: rougeGras),
        ],
      ),
    );
  }

  Widget _boutonGenerer(List<DemandeCodeBarres> demandes) {
    final envoye =
        widget.alerte.controleur!.demandeEnCours(_code!) ||
        demandes.any(
          (demande) => demande.enAttente || demande.decisionAConfirmer,
        );
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: FilledButton(
        onPressed: envoye ? null : _demander,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Générer'),
            const SizedBox(width: 6),
            const Icon(Icons.qr_code_2, size: 18),
            if (envoye) const Text(' envoyé'),
          ],
        ),
      ),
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
