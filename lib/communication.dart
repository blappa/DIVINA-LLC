import 'dart:async';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';

import 'apercu_document_immobilier.dart';
import 'document_notification_automatique.dart';
import 'heure_cameroun.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

const menusCommunication = <(String, String, IconData)>[
  ('Annonce', 'ANNONCE', Icons.campaign_outlined),
  ('Notification', 'NOTIFICATION', Icons.notifications_outlined),
  ('Autre', 'AUTRE', Icons.description_outlined),
];

String? categorieMenuCommunication(String menu) =>
    menusCommunication.where((item) => item.$1 == menu).firstOrNull?.$2;

class MenuCommunication extends StatelessWidget {
  const MenuCommunication({
    super.key,
    required this.onSelected,
    this.selection,
  });
  final ValueChanged<String> onSelected;
  final String? selection;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Row(
          children: [
            Expanded(child: Divider(color: Colors.grey.shade400)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9),
              child: Text(
                'COMMUNICATION',
                style: TextStyle(
                  color: Colors.blueGrey.shade700,
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  letterSpacing: .7,
                ),
              ),
            ),
            Expanded(child: Divider(color: Colors.grey.shade400)),
          ],
        ),
      ),
      for (final item in menusCommunication)
        ListTile(
          leading: Icon(item.$3),
          title: Text(item.$1),
          selected: selection == item.$1,
          onTap: () => onSelected(item.$1),
        ),
    ],
  );
}

class CommunicationPage extends StatefulWidget {
  const CommunicationPage({
    super.key,
    required this.role,
    this.categorie = 'ANNONCE',
    this.elementInitialId,
  });
  final String role;
  final String categorie;
  final String? elementInitialId;

  @override
  State<CommunicationPage> createState() => _CommunicationPageState();
}

class _CommunicationPageState extends State<CommunicationPage> {
  static const violet = Color(0xFF6546A0);
  static const encre = Color(0xFF202637);
  final _apercuKey = GlobalKey();
  final _scroll = ScrollController();
  Timer? _timer;
  bool _chargement = true;
  bool _actualisation = false;
  bool _rechargementDemande = false;
  bool _elementInitialTraite = false;
  String? _erreur;
  String? _module;
  String? _groupe;
  String? _selection;
  Map<String, dynamic> _contexte = {};
  List<Map<String, dynamic>> _elements = [];

  bool get _admin => widget.role == 'ADMINISTRATEUR';
  bool get _ecriture =>
      widget.role != 'GESTIONNAIRE' && _contexte['peut_creer'] == true;
  List<String> get _modules => [
    for (final module in ['COMMERCE', 'IMMOBILIER'])
      if ((_contexte['modules'] as Map?)?[module] == true) module,
  ];
  List<Map<String, dynamic>> _lignesContexte(String nom) =>
      List<Map<String, dynamic>>.from((_contexte[nom] as List?) ?? []);
  String get _titre =>
      menusCommunication.where((item) => item.$2 == widget.categorie).first.$1;
  IconData get _icone =>
      menusCommunication.where((item) => item.$2 == widget.categorie).first.$3;
  String _cle(Map<String, dynamic> item) => '${item['source']}:${item['id']}';
  String _moduleNom(String? module) =>
      module == 'COMMERCE' ? 'Commerce' : 'Immobilier';
  String _date(Object? value) {
    final date = DateTime.tryParse(value?.toString() ?? '');
    if (date == null) return '—';
    final local = heureCameroun(date);
    return '${local.day.toString().padLeft(2, '0')}/${local.month.toString().padLeft(2, '0')}/${local.year} '
        'à ${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
  }

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
    _timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => unawaited(_charger(discret: true)),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _charger({bool discret = false}) async {
    if (_actualisation) {
      if (!discret) _rechargementDemande = true;
      return;
    }
    _actualisation = true;
    if (!discret && mounted)
      setState(() {
        _chargement = true;
        _erreur = null;
      });
    try {
      final contexte = await Supa.contexteCommunication();
      if (!mounted) return;
      final modules = contexte['modules'] as Map? ?? {};
      if (_module != null && modules[_module] != true) _module = null;
      final rows = await Supa.getCommunications(
        categorie: widget.categorie,
        module: _module,
        groupeId: _admin ? _groupe : null,
      );
      if (!mounted) return;
      setState(() {
        _contexte = contexte;
        _elements = rows;
        _erreur = null;
        _chargement = false;
        if (!_elementInitialTraite && widget.elementInitialId != null) {
          _elementInitialTraite = true;
          final initial = rows
              .where((row) => row['id']?.toString() == widget.elementInitialId)
              .firstOrNull;
          if (initial != null) _selection = _cle(initial);
        }
        if (!_elements.any((item) => _cle(item) == _selection))
          _selection = null;
      });
    } catch (error) {
      if (mounted && (!discret || _elements.isEmpty)) {
        setState(() {
          _erreur = texteErreur(error);
          _chargement = false;
        });
      }
    } finally {
      _actualisation = false;
      if (_rechargementDemande && mounted) {
        _rechargementDemande = false;
        unawaited(_charger());
      }
    }
  }

  Future<void> _selectionner(Map<String, dynamic> item) async {
    setState(() => _selection = _cle(item));
    if (MediaQuery.sizeOf(context).width < 760) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final cible = _apercuKey.currentContext;
        if (mounted && cible != null)
          unawaited(
            Scrollable.ensureVisible(
              cible,
              alignment: 0,
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeOutCubic,
            ),
          );
      });
    }
    if (item['lue'] == true) return;
    try {
      await Supa.lireCommunication(
        item['id'].toString(),
        item['source'].toString(),
      );
      if (mounted) setState(() => item['lue'] = true);
    } catch (error) {
      if (mounted) _message('Lecture non enregistrée : ${texteErreur(error)}');
    }
  }

  void _message(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  Widget _badge(String texte, Color couleur) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
    decoration: BoxDecoration(
      color: couleur.withValues(alpha: .10),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      texte,
      style: TextStyle(
        color: couleur,
        fontSize: 11,
        fontWeight: FontWeight.w700,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF5F6F8),
    body: SafeArea(
      child: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(_icone, size: 44, color: violet),
                    const SizedBox(height: 10),
                    Text(_erreur!, textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: _charger,
                      icon: const Icon(Icons.refresh),
                      label: const Text('RÉESSAYER'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: () => _charger(discret: true),
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 28),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1440),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: violet.withValues(alpha: .09),
                                  borderRadius: BorderRadius.circular(13),
                                ),
                                child: Icon(_icone, color: violet, size: 26),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Communication',
                                      style: TextStyle(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w900,
                                      ),
                                    ),
                                    Text(
                                      _titre,
                                      style: const TextStyle(
                                        color: Color(0xFF6B7280),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 16,
                            runSpacing: 10,
                            children: [
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _titre,
                                    style: const TextStyle(
                                      color: encre,
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const Text(
                                    'Informations partagées du groupe',
                                    style: TextStyle(color: Color(0xFF697386)),
                                  ),
                                ],
                              ),
                              if (_ecriture && _modules.isNotEmpty)
                                FilledButton.icon(
                                  onPressed: () => _formulaire(),
                                  icon: const Icon(Icons.add),
                                  label: Text('Créer ${_titre.toLowerCase()}'),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (_modules.length > 1)
                                SizedBox(
                                  width: 240,
                                  child: DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    initialValue: _module ?? 'TOUS',
                                    decoration: const InputDecoration(
                                      labelText: 'Module',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    items: [
                                      const DropdownMenuItem(
                                        value: 'TOUS',
                                        child: Text('Tous les modules'),
                                      ),
                                      for (final module in _modules)
                                        DropdownMenuItem(
                                          value: module,
                                          child: Text(_moduleNom(module)),
                                        ),
                                    ],
                                    onChanged: (value) {
                                      setState(() {
                                        _module = value == 'TOUS'
                                            ? null
                                            : value;
                                        _selection = null;
                                      });
                                      unawaited(_charger());
                                    },
                                  ),
                                )
                              else if (_modules.isNotEmpty)
                                _badge(_moduleNom(_modules.single), violet),
                              if (_admin)
                                SizedBox(
                                  width: 240,
                                  child: DropdownButtonFormField<String>(
                                    isExpanded: true,
                                    initialValue: _groupe ?? 'TOUS',
                                    decoration: const InputDecoration(
                                      labelText: 'Groupe',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                    items: [
                                      const DropdownMenuItem(
                                        value: 'TOUS',
                                        child: Text('Tous les groupes'),
                                      ),
                                      for (final groupe in _lignesContexte(
                                        'groupes',
                                      ))
                                        DropdownMenuItem(
                                          value: groupe['id'].toString(),
                                          child: Text(
                                            groupe['label'].toString(),
                                          ),
                                        ),
                                    ],
                                    onChanged: (value) {
                                      setState(() {
                                        _groupe = value == 'TOUS'
                                            ? null
                                            : value;
                                        _selection = null;
                                      });
                                      unawaited(_charger());
                                    },
                                  ),
                                ),
                              if (!_admin &&
                                  _lignesContexte('groupes').isNotEmpty)
                                _badge(
                                  'Groupe ${_lignesContexte('groupes').first['label']}',
                                  const Color(0xFF64748B),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final selection = _elements
                                  .where((item) => _cle(item) == _selection)
                                  .firstOrNull;
                              final mobile = constraints.maxWidth < 760;
                              if (mobile)
                                return Column(
                                  children: [
                                    if (selection != null) ...[
                                      SizedBox(
                                        key: _apercuKey,
                                        height: 560,
                                        child: _detail(selection, fermer: true),
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                    SizedBox(height: 300, child: _liste()),
                                  ],
                                );
                              return SizedBox(
                                height: 620,
                                child: Row(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    SizedBox(width: 360, child: _liste()),
                                    const SizedBox(width: 12),
                                    Expanded(child: _detail(selection)),
                                  ],
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
    ),
  );

  Widget _liste() => Card(
    clipBehavior: Clip.antiAlias,
    child: _elements.isEmpty
        ? const Center(child: Text('Aucun élément enregistré.'))
        : ListView.separated(
            padding: const EdgeInsets.all(8),
            itemCount: _elements.length,
            separatorBuilder: (_, _) => const SizedBox(height: 4),
            itemBuilder: (context, index) {
              final item = _elements[index];
              final selectionne = _selection == _cle(item);
              return Card(
                margin: EdgeInsets.zero,
                color: selectionne
                    ? Theme.of(context).colorScheme.primaryContainer
                    : null,
                child: ListTile(
                  selected: selectionne,
                  leading: Icon(_icone),
                  title: Text(
                    item['libelle']?.toString() ?? '—',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  subtitle: Text(
                    '${_moduleNom(item['module']?.toString())}${_admin ? ' · Groupe ${item['groupe']}' : ''}\n${_date(item['created_at'])}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11),
                  ),
                  trailing: item['source'] != 'COMMUNICATION'
                      ? _badge(
                          item['lue'] == true ? 'Vue' : 'À lire',
                          item['lue'] == true
                              ? const Color(0xFF6B7280)
                              : const Color(0xFFD97706),
                        )
                      : (item['document_path']?.toString() ?? '').isEmpty
                      ? null
                      : const Icon(Icons.attach_file),
                  onTap: () => unawaited(_selectionner(item)),
                ),
              );
            },
          ),
  );

  Widget _detail(Map<String, dynamic>? item, {bool fermer = false}) => Card(
    clipBehavior: Clip.antiAlias,
    child: item == null
        ? Center(
            child: Container(
              margin: const EdgeInsets.all(20),
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: const Color(0xFFF8F9FB),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: const Color(0xFFE1E5EC)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircleAvatar(
                    radius: 26,
                    backgroundColor: const Color(0xFFF0EAF8),
                    child: Icon(_icone, color: violet),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    'Sélectionnez un élément',
                    style: TextStyle(color: encre, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Son contenu apparaîtra ici.',
                    style: TextStyle(color: Color(0xFF697386)),
                  ),
                ],
              ),
            ),
          )
        : Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    CircleAvatar(
                      radius: 21,
                      backgroundColor: const Color(0xFFF0EAF8),
                      child: Icon(_icone, color: violet),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        item['libelle']?.toString() ?? '—',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: encre,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                    if (item['peut_modifier'] == true && _ecriture)
                      PopupMenuButton<String>(
                        tooltip: 'Actions',
                        onSelected: (action) {
                          if (action == 'modifier')
                            unawaited(_formulaire(item: item));
                          if (action == 'supprimer')
                            unawaited(_supprimer(item));
                        },
                        itemBuilder: (_) => const [
                          PopupMenuItem(
                            value: 'modifier',
                            child: Text('Modifier'),
                          ),
                          PopupMenuItem(
                            value: 'supprimer',
                            child: Text('Supprimer'),
                          ),
                        ],
                      ),
                    if ((item['document_path']?.toString() ?? '').isNotEmpty)
                      IconButton.filledTonal(
                        tooltip: 'Télécharger le document',
                        icon: const Icon(Icons.download_outlined),
                        onPressed: () => _telecharger(item),
                      ),
                    if (fermer)
                      IconButton(
                        tooltip: 'Fermer l’aperçu',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(() => _selection = null),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8F6FB),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: const Color(0xFFE9E2F2)),
                  ),
                  child: Wrap(
                    spacing: 7,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Icon(
                        Icons.schedule_outlined,
                        size: 17,
                        color: violet,
                      ),
                      Text(_date(item['created_at'])),
                      _badge(_moduleNom(item['module']?.toString()), violet),
                      if (_admin)
                        _badge(
                          'Groupe ${item['groupe']}',
                          const Color(0xFF64748B),
                        ),
                      if (item['source'] != 'COMMUNICATION')
                        _badge('Automatique', const Color(0xFFB45309)),
                    ],
                  ),
                ),
                if ((item['description']?.toString() ?? '').isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Container(
                    constraints: const BoxConstraints(maxHeight: 250),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [Color(0xFFF9F6FC), Color(0xFFF3F6FA)],
                      ),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: const Color(0xFFE5E7EB)),
                    ),
                    child: SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.notes_outlined,
                                size: 18,
                                color: violet,
                              ),
                              SizedBox(width: 7),
                              Text(
                                'Contenu',
                                style: TextStyle(
                                  color: encre,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          Text(
                            item['description'].toString(),
                            style: const TextStyle(
                              color: Color(0xFF465166),
                              height: 1.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Expanded(
                  child: item['source'] != 'COMMUNICATION'
                      ? ApercuNotificationAutomatique(
                          key: ValueKey(_cle(item)),
                          source: item['source'].toString(),
                          id: item['id'].toString(),
                        )
                      : (item['document_path']?.toString() ?? '').isEmpty
                      ? Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: const Color(0xFFF8F9FB),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFFE5E7EB)),
                          ),
                          child: const Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.description_outlined,
                                size: 30,
                                color: Color(0xFF9AA3B2),
                              ),
                              SizedBox(height: 7),
                              Text(
                                'Aucun document joint',
                                style: TextStyle(
                                  color: Color(0xFF697386),
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        )
                      : ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: ApercuDocumentImmobilier(
                            key: ValueKey(
                              '${item['document_bucket']}:${item['document_path']}',
                            ),
                            chemin: item['document_path'].toString(),
                            charger: () =>
                                Supa.telechargerDocumentCommunication(
                                  item['document_path'].toString(),
                                  item['document_bucket'].toString(),
                                ),
                          ),
                        ),
                ),
              ],
            ),
          ),
  );

  Future<void> _telecharger(Map<String, dynamic> item) async {
    try {
      final url = await Supa.urlDocumentCommunication(
        item['document_path'].toString(),
        item['document_bucket'].toString(),
      );
      if (!await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      ))
        throw StateError('Téléchargement impossible.');
    } catch (error) {
      if (mounted) _message(texteErreur(error));
    }
  }

  Future<void> _supprimer(Map<String, dynamic> item) async {
    if (!_ecriture || item['peut_modifier'] != true) return;
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer cet élément ?'),
        content: Text(item['libelle'].toString()),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirme != true) return;
    try {
      await Supa.supprimerCommunication(item['id'].toString());
      await _charger(discret: true);
    } catch (error) {
      if (mounted) _message(texteErreur(error));
    }
  }

  Future<void> _formulaire({Map<String, dynamic>? item}) async {
    if (!_ecriture || _modules.isEmpty) return;
    final groupes = _lignesContexte('groupes');
    if (groupes.isEmpty) return;
    var groupe =
        item?['groupe_id']?.toString() ??
        _groupe ??
        groupes.first['id'].toString();
    var module = item?['module']?.toString() ?? _module ?? _modules.first;
    if (!_modules.contains(module)) module = _modules.first;
    var owner = item?['proprietaire_id']?.toString();
    String? ownerPourGroupe() => _lignesContexte('proprietaires')
        .where((row) => row['groupe_id']?.toString() == groupe)
        .firstOrNull?['id']
        ?.toString();
    owner ??= ownerPourGroupe();
    final titre = TextEditingController(
      text: item?['libelle']?.toString() ?? '',
    );
    final description = TextEditingController(
      text: item?['description']?.toString() ?? '',
    );
    var type = item?['type_notification']?.toString() ?? 'GROUPE';
    String? immeuble = item?['immeuble_id']?.toString();
    final locataires = Set<String>.from(
      (item?['locataire_ids'] as List? ?? []).map((id) => id.toString()),
    );
    var chemin = item?['document_path']?.toString();
    var bucket =
        item?['document_bucket']?.toString() ?? 'communications-documents';
    PlatformFile? fichier;
    Uint8List? bytes;
    bool saving = false;
    String? erreur;
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => _ControleursFormulaireCommunication(
        controleurs: [titre, description],
        child: StatefulBuilder(
          builder: (dialogContext, refresh) {
            final owners = _lignesContexte(
              'proprietaires',
            ).where((row) => row['groupe_id']?.toString() == groupe).toList();
            final immeubles = _lignesContexte('immeubles')
                .where(
                  (row) =>
                      row['groupe_id']?.toString() == groupe &&
                      row['proprietaire_id']?.toString() == owner,
                )
                .toList();
            final tenants = _lignesContexte('locataires')
                .where(
                  (row) =>
                      row['groupe_id']?.toString() == groupe &&
                      row['proprietaire_id']?.toString() == owner,
                )
                .toList();
            return AlertDialog(
              title: Text(
                '${item == null ? 'Créer' : 'Modifier'} ${_titre.toLowerCase()}',
              ),
              content: SizedBox(
                width: 480,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (erreur != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Text(
                            erreur!,
                            style: const TextStyle(color: Colors.red),
                          ),
                        ),
                      if (_admin) ...[
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: groupe,
                          decoration: const InputDecoration(
                            labelText: 'Groupe',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (final row in groupes)
                              DropdownMenuItem(
                                value: row['id'].toString(),
                                child: Text(row['label'].toString()),
                              ),
                          ],
                          onChanged: saving || item != null
                              ? null
                              : (value) => refresh(() {
                                  groupe = value!;
                                  owner = ownerPourGroupe();
                                  immeuble = null;
                                  locataires.clear();
                                }),
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (_modules.length > 1) ...[
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: module,
                          decoration: const InputDecoration(
                            labelText: 'Module',
                            border: OutlineInputBorder(),
                          ),
                          items: [
                            for (final valeur in _modules)
                              DropdownMenuItem(
                                value: valeur,
                                child: Text(_moduleNom(valeur)),
                              ),
                          ],
                          onChanged: saving
                              ? null
                              : (value) => refresh(() {
                                  module = value!;
                                  type = 'GROUPE';
                                  immeuble = null;
                                  locataires.clear();
                                }),
                        ),
                        const SizedBox(height: 10),
                      ],
                      TextField(
                        controller: titre,
                        maxLength: 200,
                        decoration: const InputDecoration(
                          labelText: 'Libellé *',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      TextField(
                        controller: description,
                        maxLines: 4,
                        decoration: const InputDecoration(
                          labelText: 'Description',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 10),
                      if (module == 'IMMOBILIER' &&
                          widget.categorie == 'NOTIFICATION') ...[
                        if (owners.length > 1) ...[
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            key: ValueKey('owner:$groupe'),
                            initialValue: owner,
                            decoration: const InputDecoration(
                              labelText: 'Propriétaire',
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              for (final row in owners)
                                DropdownMenuItem(
                                  value: row['id'].toString(),
                                  child: Text(row['nom'].toString()),
                                ),
                            ],
                            onChanged: saving
                                ? null
                                : (value) => refresh(() {
                                    owner = value;
                                    immeuble = null;
                                    locataires.clear();
                                  }),
                          ),
                          const SizedBox(height: 10),
                        ],
                        DropdownButtonFormField<String>(
                          isExpanded: true,
                          initialValue: type,
                          decoration: const InputDecoration(
                            labelText: 'Type de notification',
                            border: OutlineInputBorder(),
                          ),
                          items: const [
                            DropdownMenuItem(
                              value: 'GROUPE',
                              child: Text('Groupe'),
                            ),
                            DropdownMenuItem(
                              value: 'LOCATAIRE',
                              child: Text('Locataire(s) sélectionné(s)'),
                            ),
                            DropdownMenuItem(
                              value: 'GLOBALE',
                              child: Text('Globale · immeuble entier'),
                            ),
                          ],
                          onChanged: saving
                              ? null
                              : (value) => refresh(() {
                                  type = value!;
                                  immeuble = null;
                                  locataires.clear();
                                }),
                        ),
                        const SizedBox(height: 10),
                        if (type == 'GLOBALE')
                          DropdownButtonFormField<String>(
                            isExpanded: true,
                            key: ValueKey('immeuble:$groupe:$owner'),
                            initialValue: immeuble,
                            decoration: const InputDecoration(
                              labelText: 'Immeuble *',
                              border: OutlineInputBorder(),
                            ),
                            items: [
                              for (final row in immeubles)
                                DropdownMenuItem(
                                  value: row['id'].toString(),
                                  child: Text(row['nom'].toString()),
                                ),
                            ],
                            onChanged: saving
                                ? null
                                : (value) => refresh(() => immeuble = value),
                          ),
                        if (type == 'LOCATAIRE')
                          Container(
                            height: 176,
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: const Color(0xFFD1D5DB),
                              ),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: tenants.isEmpty
                                ? const Center(
                                    child: Text(
                                      'Aucun locataire actif disponible.',
                                    ),
                                  )
                                : ListView(
                                    children: [
                                      for (final row in tenants)
                                        CheckboxListTile(
                                          dense: true,
                                          value: locataires.contains(
                                            row['id'].toString(),
                                          ),
                                          title: Text(row['nom'].toString()),
                                          onChanged: saving
                                              ? null
                                              : (selected) => refresh(() {
                                                  if (selected == true) {
                                                    locataires.add(
                                                      row['id'].toString(),
                                                    );
                                                  } else {
                                                    locataires.remove(
                                                      row['id'].toString(),
                                                    );
                                                  }
                                                }),
                                        ),
                                    ],
                                  ),
                          ),
                        const SizedBox(height: 10),
                      ],
                      TextButton.icon(
                        onPressed: saving
                            ? null
                            : () async {
                                final selection = await FilePicker.pickFiles(
                                  type: FileType.custom,
                                  allowedExtensions: const [
                                    'pdf',
                                    'jpg',
                                    'jpeg',
                                    'png',
                                    'webp',
                                  ],
                                );
                                if (selection.isEmpty) return;
                                final choisi = selection.first;
                                final contenu = await choisi.readAsBytes();
                                if (!dialogContext.mounted) return;
                                refresh(() {
                                  fichier = choisi;
                                  bytes = contenu;
                                });
                              },
                        icon: const Icon(Icons.attach_file),
                        label: Text(
                          fichier?.name ??
                              (chemin == null
                                  ? 'Importer un document (facultatif)'
                                  : 'Remplacer le document'),
                        ),
                      ),
                      if (chemin != null || fichier != null)
                        TextButton(
                          onPressed: saving
                              ? null
                              : () => refresh(() {
                                  chemin = null;
                                  fichier = null;
                                  bytes = null;
                                }),
                          child: const Text('Retirer le document'),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving
                      ? null
                      : () => Navigator.pop(dialogContext, false),
                  child: const Text('ANNULER'),
                ),
                FilledButton(
                  onPressed: saving
                      ? null
                      : () async {
                          if (titre.text.trim().isEmpty) {
                            refresh(() => erreur = 'Indiquez un libellé.');
                            return;
                          }
                          if (module == 'IMMOBILIER' &&
                              widget.categorie == 'NOTIFICATION' &&
                              ((type == 'LOCATAIRE' && locataires.isEmpty) ||
                                  (type == 'GLOBALE' && immeuble == null))) {
                            refresh(
                              () => erreur =
                                  'Choisissez les destinataires de la notification.',
                            );
                            return;
                          }
                          refresh(() {
                            saving = true;
                            erreur = null;
                          });
                          try {
                            if (fichier != null && bytes != null) {
                              final extension = fichier!.extension
                                  ?.toLowerCase();
                              chemin =
                                  await Supa.televerserDocumentCommunication(
                                    groupeId: groupe,
                                    module: module,
                                    nomFichier: fichier!.name,
                                    contenu: bytes!,
                                    typeContenu: switch (extension) {
                                      'jpg' || 'jpeg' => 'image/jpeg',
                                      'png' => 'image/png',
                                      'webp' => 'image/webp',
                                      _ => 'application/pdf',
                                    },
                                  );
                              bucket = 'communications-documents';
                            }
                            await Supa.enregistrerCommunication(
                              id: item?['id']?.toString(),
                              donnees: {
                                'groupe_id': groupe,
                                'proprietaire_id': owner,
                                'module': module,
                                'categorie': widget.categorie,
                                'libelle': titre.text.trim(),
                                'description': description.text.trim(),
                                'document_path': chemin,
                                'document_bucket': bucket,
                                'type_notification': type,
                                'immeuble_id': immeuble,
                                'locataire_ids': locataires.toList(),
                              },
                            );
                            if (dialogContext.mounted)
                              Navigator.pop(dialogContext, true);
                          } catch (error) {
                            if (dialogContext.mounted)
                              refresh(() {
                                saving = false;
                                erreur = texteErreur(error);
                              });
                          }
                        },
                  child: saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('ENREGISTRER'),
                ),
              ],
            );
          },
        ),
      ),
    );
    if (ok == true && mounted) await _charger(discret: true);
  }
}

class ApercuNotificationAutomatique extends StatefulWidget {
  const ApercuNotificationAutomatique({
    super.key,
    required this.source,
    required this.id,
  });

  final String source;
  final String id;

  @override
  State<ApercuNotificationAutomatique> createState() =>
      _ApercuNotificationAutomatiqueState();
}

class _ApercuNotificationAutomatiqueState
    extends State<ApercuNotificationAutomatique> {
  late Future<DocumentNotificationAutomatique> _document;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  @override
  void didUpdateWidget(covariant ApercuNotificationAutomatique oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.id != oldWidget.id || widget.source != oldWidget.source) {
      _charger();
    }
  }

  void _charger() {
    _document = Supa.documentNotificationAutomatique(
      widget.source,
      widget.id,
    ).then(DocumentNotificationAutomatique.depuisInstantane);
  }

  Future<void> _telecharger(DocumentNotificationAutomatique document) async {
    try {
      await Printing.sharePdf(
        bytes: await document.creerPdf(),
        filename: 'notification-${widget.id}.pdf',
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Export PDF impossible : ${texteErreur(error)}'),
          ),
        );
      }
    }
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<DocumentNotificationAutomatique>(
    future: _document,
    builder: (context, resultat) {
      if (resultat.connectionState != ConnectionState.done) {
        return const Center(child: CircularProgressIndicator());
      }
      if (resultat.hasError) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Document indisponible : ${texteErreur(resultat.error!)}'),
              TextButton(
                onPressed: () => setState(_charger),
                child: const Text('RÉESSAYER'),
              ),
            ],
          ),
        );
      }
      final document = resultat.requireData;
      return Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFE5E7EB)),
        ),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  const Icon(
                    Icons.description_outlined,
                    color: Color(0xFF6546A0),
                  ),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text(
                      'Document automatique',
                      style: TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Télécharger le document',
                    icon: const Icon(Icons.download_outlined),
                    onPressed: () => _telecharger(document),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      document.titre,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: Color(0xFF202637),
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      'Notification automatique · ${document.dateFormatee}',
                      style: const TextStyle(color: Color(0xFF697386)),
                    ),
                    for (final section in document.sections) ...[
                      const SizedBox(height: 16),
                      Text(
                        section.titre,
                        style: const TextStyle(
                          color: Color(0xFF6546A0),
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(section.texte, style: const TextStyle(height: 1.5)),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    },
  );
}

class _ControleursFormulaireCommunication extends StatefulWidget {
  const _ControleursFormulaireCommunication({
    required this.controleurs,
    required this.child,
  });
  final List<TextEditingController> controleurs;
  final Widget child;

  @override
  State<_ControleursFormulaireCommunication> createState() =>
      _ControleursFormulaireCommunicationState();
}

class _ControleursFormulaireCommunicationState
    extends State<_ControleursFormulaireCommunication> {
  @override
  void dispose() {
    for (final controleur in widget.controleurs) {
      controleur.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
