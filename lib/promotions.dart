import 'dart:async';
import 'messages_erreur.dart';

import 'package:flutter/material.dart';

import 'supabase_service.dart';

DateTime? _datePromotion(Object? value) {
  if (value == null) return null;
  return DateTime.tryParse(value.toString())?.toLocal();
}

DateTime _dateSansHeure(DateTime value) =>
    DateTime(value.year, value.month, value.day);

String _texteDatePromotion(DateTime? value) {
  if (value == null) return 'Aucune limite';
  return '${value.day.toString().padLeft(2, '0')}/'
      '${value.month.toString().padLeft(2, '0')}/${value.year}';
}

class PromotionsPage extends StatefulWidget {
  const PromotionsPage({super.key, required this.role});

  final String role;

  @override
  State<PromotionsPage> createState() => _PromotionsPageState();
}

class _PromotionsPageState extends State<PromotionsPage> {
  List<Map<String, dynamic>> _promotions = [];
  List<Map<String, dynamic>> _articles = [];
  Object? _erreur;
  bool _chargement = true;

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
  }

  Future<void> _charger({bool afficherChargement = false}) async {
    if (afficherChargement && mounted) {
      setState(() {
        _chargement = true;
        _erreur = null;
      });
    }
    try {
      final promotions = await Supa.getPromotions();
      final articles = await Supa.getArticlesPourPromotion();
      if (!mounted) return;
      setState(() {
        _promotions = promotions;
        _articles = articles;
        _erreur = null;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = error;
        _chargement = false;
      });
    }
  }

  String _articlePromotion(Map<String, dynamic> promotion) {
    if (promotion['article_id'] == null) return 'Tous les articles';
    final article = promotion['article'];
    if (article is Map) {
      final nom = article['nom']?.toString();
      if (nom != null && nom.isNotEmpty) return nom;
    }
    return 'Article inactif ou indisponible';
  }

  String _etatPromotion(Map<String, dynamic> promotion) {
    if (promotion['actif'] != true) return 'Désactivée';
    final maintenant = DateTime.now();
    final debut = _datePromotion(promotion['debut']);
    final fin = _datePromotion(promotion['fin']);
    if (debut != null && maintenant.isBefore(debut)) return 'À venir';
    if (fin != null && !maintenant.isBefore(fin)) return 'Terminée';
    return 'En cours';
  }

  Future<void> _ouvrirFormulaire([Map<String, dynamic>? promotion]) async {
    final brouillon = await showDialog<_BrouillonPromotion>(
      context: context,
      builder: (_) =>
          _FormulairePromotionDialog(articles: _articles, promotion: promotion),
    );
    if (brouillon == null) return;
    try {
      await Supa.enregistrerPromotion(
        id: promotion?['id']?.toString(),
        articleId: brouillon.articleId,
        titre: brouillon.titre,
        description: brouillon.description,
        remisePourcentage: brouillon.remisePourcentage,
        debut: brouillon.debut,
        fin: brouillon.fin,
        actif: brouillon.actif,
      );
      await _charger(afficherChargement: true);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Promotion enregistrée.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer la promotion : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _changerEtat(Map<String, dynamic> promotion, bool actif) async {
    try {
      await Supa.definirPromotionActive(promotion['id'].toString(), actif);
      await _charger(afficherChargement: true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de modifier la promotion : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _supprimer(Map<String, dynamic> promotion) async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Supprimer cette promotion ?'),
        content: Text('« ${promotion['titre']} » sera supprimée.'),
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
      await Supa.supprimerPromotion(promotion['id'].toString());
      await _charger(afficherChargement: true);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Promotion supprimée.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de supprimer la promotion : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Widget _cartePromotion(Map<String, dynamic> promotion) {
    final debut = _datePromotion(promotion['debut']);
    final fin = _datePromotion(promotion['fin']);
    final etat = _etatPromotion(promotion);
    final remise = promotion['remise_pourcentage'];
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    promotion['titre']?.toString() ?? 'Promotion',
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (_proprietaire)
                  PopupMenuButton<String>(
                    tooltip: 'Actions sur la promotion',
                    onSelected: (action) {
                      if (action == 'modifier') {
                        unawaited(_ouvrirFormulaire(promotion));
                      } else if (action == 'supprimer') {
                        unawaited(_supprimer(promotion));
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'modifier', child: Text('Modifier')),
                      PopupMenuItem(
                        value: 'supprimer',
                        child: Text('Supprimer'),
                      ),
                    ],
                  ),
              ],
            ),
            Text(
              '${remise is num ? remise : remise ?? 0} % de remise',
              style: const TextStyle(
                color: Colors.deepOrange,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                Chip(
                  avatar: const Icon(Icons.inventory_2_outlined, size: 18),
                  label: Text(_articlePromotion(promotion)),
                ),
                Chip(
                  avatar: const Icon(Icons.local_offer_outlined, size: 18),
                  label: Text(etat),
                ),
              ],
            ),
            if ((promotion['description']?.toString() ?? '').trim().isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(promotion['description'].toString()),
              ),
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'Du ${_texteDatePromotion(debut)} au ${_texteDatePromotion(fin)}',
                style: TextStyle(color: Colors.grey.shade700),
              ),
            ),
            if (_proprietaire)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Promotion active'),
                value: promotion['actif'] == true,
                onChanged: _chargement
                    ? null
                    : (value) => _changerEtat(promotion, value),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('PROMOTIONS'),
        backgroundColor: const Color(0xFF102A43),
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _chargement
                ? null
                : () => unawaited(_charger(afficherChargement: true)),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _chargement && _promotions.isEmpty
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_erreur != null)
                  Card(
                    color: Colors.red.shade50,
                    child: ListTile(
                      leading: const Icon(
                        Icons.error_outline,
                        color: Colors.red,
                      ),
                      title: const Text(
                        'Impossible de charger les promotions.',
                      ),
                      subtitle: Text(_erreur.toString()),
                      trailing: IconButton(
                        tooltip: 'Réessayer',
                        onPressed: () =>
                            unawaited(_charger(afficherChargement: true)),
                        icon: const Icon(Icons.refresh),
                      ),
                    ),
                  ),
                if (!_chargement && _erreur == null && _promotions.isEmpty)
                  const Card(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(
                        child: Text('Aucune promotion enregistrée.'),
                      ),
                    ),
                  ),
                ..._promotions.map(_cartePromotion),
                if (!_proprietaire)
                  const Padding(
                    padding: EdgeInsets.only(top: 4),
                    child: Text(
                      'Consultation seulement : la gestion des promotions est réservée au propriétaire.',
                      textAlign: TextAlign.center,
                    ),
                  ),
              ],
            ),
      floatingActionButton: _proprietaire
          ? FloatingActionButton.extended(
              onPressed: _chargement ? null : () => _ouvrirFormulaire(),
              icon: const Icon(Icons.add),
              label: const Text('NOUVELLE PROMOTION'),
            )
          : null,
    );
  }
}

class _BrouillonPromotion {
  const _BrouillonPromotion({
    required this.articleId,
    required this.titre,
    required this.description,
    required this.remisePourcentage,
    required this.debut,
    required this.fin,
    required this.actif,
  });

  final String? articleId;
  final String titre;
  final String? description;
  final double remisePourcentage;
  final DateTime? debut;
  final DateTime? fin;
  final bool actif;
}

class _FormulairePromotionDialog extends StatefulWidget {
  const _FormulairePromotionDialog({
    required this.articles,
    required this.promotion,
  });

  final List<Map<String, dynamic>> articles;
  final Map<String, dynamic>? promotion;

  @override
  State<_FormulairePromotionDialog> createState() =>
      _FormulairePromotionDialogState();
}

class _FormulairePromotionDialogState
    extends State<_FormulairePromotionDialog> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _titreCtrl;
  late final TextEditingController _descriptionCtrl;
  late final TextEditingController _remiseCtrl;
  String _articleId = '';
  DateTime? _debut;
  DateTime? _fin;
  bool _actif = false;
  String? _erreurDates;

  @override
  void initState() {
    super.initState();
    final promotion = widget.promotion;
    final maintenant = _dateSansHeure(DateTime.now());
    _titreCtrl = TextEditingController(
      text: promotion?['titre']?.toString() ?? '',
    );
    _descriptionCtrl = TextEditingController(
      text: promotion?['description']?.toString() ?? '',
    );
    _remiseCtrl = TextEditingController(
      text: promotion?['remise_pourcentage']?.toString() ?? '10',
    );
    _articleId = promotion?['article_id']?.toString() ?? '';
    _debut = _datePromotion(promotion?['debut']) ?? maintenant;
    _fin =
        _datePromotion(promotion?['fin']) ??
        maintenant.add(const Duration(days: 7));
    _actif = promotion?['actif'] == true;
  }

  @override
  void dispose() {
    _titreCtrl.dispose();
    _descriptionCtrl.dispose();
    _remiseCtrl.dispose();
    super.dispose();
  }

  Future<void> _choisirDate({required bool debut}) async {
    final valeur = debut ? _debut : _fin;
    final maintenant = _dateSansHeure(DateTime.now());
    final date = await showDatePicker(
      context: context,
      initialDate: valeur ?? maintenant,
      firstDate: DateTime(2020),
      lastDate: DateTime(2035),
    );
    if (date == null || !mounted) return;
    setState(() {
      if (debut) {
        _debut = _dateSansHeure(date);
      } else {
        _fin = _dateSansHeure(date);
      }
      _erreurDates = null;
    });
  }

  void _enregistrer() {
    if (!_formKey.currentState!.validate()) return;
    if (_debut != null &&
        _fin != null &&
        _dateSansHeure(_fin!).isBefore(_dateSansHeure(_debut!))) {
      setState(() => _erreurDates = 'La fin doit être après le début.');
      return;
    }
    final remise = double.parse(_remiseCtrl.text.trim().replaceAll(',', '.'));
    final finIncluse = _fin == null
        ? null
        : DateTime(_fin!.year, _fin!.month, _fin!.day, 23, 59, 59);
    Navigator.pop(
      context,
      _BrouillonPromotion(
        articleId: _articleId.isEmpty ? null : _articleId,
        titre: _titreCtrl.text.trim(),
        description: _descriptionCtrl.text.trim().isEmpty
            ? null
            : _descriptionCtrl.text.trim(),
        remisePourcentage: remise,
        debut: _debut,
        fin: finIncluse,
        actif: _actif,
      ),
    );
  }

  Widget _champDate(String titre, bool debut) {
    final valeur = debut ? _debut : _fin;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(titre),
      subtitle: Text(_texteDatePromotion(valeur)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextButton(
            onPressed: () => _choisirDate(debut: debut),
            child: const Text('CHOISIR'),
          ),
          if (valeur != null)
            IconButton(
              tooltip: 'Effacer la date',
              onPressed: () => setState(() {
                if (debut) {
                  _debut = null;
                } else {
                  _fin = null;
                }
                _erreurDates = null;
              }),
              icon: const Icon(Icons.close),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text(
        widget.promotion == null
            ? 'Nouvelle promotion'
            : 'Modifier la promotion',
      ),
      content: SizedBox(
        width: 440,
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                controller: _titreCtrl,
                decoration: const InputDecoration(
                  labelText: 'Titre de la promotion',
                ),
                validator: (value) => value == null || value.trim().isEmpty
                    ? 'Le titre est obligatoire.'
                    : null,
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _descriptionCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Description (facultative)',
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: _articleId,
                decoration: const InputDecoration(
                  labelText: 'Article concerné',
                ),
                items: [
                  const DropdownMenuItem(
                    value: '',
                    child: Text('Tous les articles'),
                  ),
                  ...widget.articles.map(
                    (article) => DropdownMenuItem(
                      value: article['id'].toString(),
                      child: Text(
                        '${article['nom']}'
                        '${article['actif'] == true ? '' : ' (inactif)'}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _articleId = value ?? ''),
              ),
              const SizedBox(height: 10),
              TextFormField(
                controller: _remiseCtrl,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Remise proposée (%)',
                ),
                validator: (value) {
                  final remise = double.tryParse(
                    (value ?? '').trim().replaceAll(',', '.'),
                  );
                  if (remise == null || remise <= 0 || remise > 100) {
                    return 'Entrez une remise entre 0 et 100 %.';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 8),
              _champDate('Début', true),
              _champDate('Fin', false),
              if (_erreurDates != null)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _erreurDates!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Activer la promotion'),
                value: _actif,
                onChanged: (value) => setState(() => _actif = value),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('ANNULER'),
        ),
        FilledButton(onPressed: _enregistrer, child: const Text('ENREGISTRER')),
      ],
    );
  }
}
