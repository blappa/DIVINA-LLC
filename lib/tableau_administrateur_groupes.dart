import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:intl/intl.dart';

import 'heure_cameroun.dart';
import 'messages_erreur.dart';
import 'statistiques.dart';
import 'supabase_service.dart';

Widget carteIndicateurDashboard({
  required String titre,
  required String valeur,
  required String sousTitre,
  required IconData icone,
  required Color couleur,
}) => Container(
  padding: const EdgeInsets.all(16),
  decoration: BoxDecoration(
    color: Colors.white,
    border: Border.all(color: const Color(0xFFE5E7EB)),
    borderRadius: BorderRadius.circular(14),
    boxShadow: const [
      BoxShadow(color: Color(0x0A111827), blurRadius: 12, offset: Offset(0, 3)),
    ],
  ),
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: couleur.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icone, color: couleur, size: 22),
      ),
      const SizedBox(height: 12),
      Text(
        titre,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Color(0xFF374151),
          fontSize: 14,
          fontWeight: FontWeight.w700,
        ),
      ),
      const SizedBox(height: 5),
      Text(
        valeur,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Color(0xFF111827),
          fontSize: 21,
          fontWeight: FontWeight.w900,
        ),
      ),
      const SizedBox(height: 3),
      Text(
        sousTitre,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(color: Color(0xFF6B7280), fontSize: 12),
      ),
    ],
  ),
);

class TableauAdministrateurGroupes extends StatefulWidget {
  const TableauAdministrateurGroupes({super.key});

  @override
  State<TableauAdministrateurGroupes> createState() =>
      _TableauAdministrateurGroupesState();
}

class _TableauAdministrateurGroupesState
    extends State<TableauAdministrateurGroupes> {
  static const _stockage = FlutterSecureStorage();

  late Future<List<Map<String, dynamic>>> _groupes;
  Future<Map<String, int>>? _indicateurs;
  String? _groupeId;
  int _versionSynchronisation = 0;
  int _versionCa = 0;

  @override
  void initState() {
    super.initState();
    _groupes = _chargerGroupes();
  }

  String? get _cleGroupePersistant {
    final utilisateur = Supa.client.auth.currentUser?.id;
    return utilisateur == null
        ? null
        : 'divina.admin.dashboard.groupe.$utilisateur';
  }

  Future<List<Map<String, dynamic>>> _chargerGroupes({
    bool actualiserIndicateurs = false,
  }) async {
    if (_groupeId == null) {
      final cle = _cleGroupePersistant;
      if (cle != null) {
        try {
          _groupeId = await _stockage.read(key: cle);
        } catch (error) {
          debugPrint('Groupe administrateur sauvegardé indisponible : $error');
        }
      }
    }
    final groupes = await Supa.getGroupes();
    if (groupes.any(
      (groupe) =>
          groupe['id'] is! String ||
          (groupe['id'] as String).isEmpty ||
          groupe['label'] is! String,
    )) {
      throw const FormatException('Liste des groupes invalide.');
    }
    final groupeExiste = groupes.any((groupe) => groupe['id'] == _groupeId);
    final prochainGroupe = groupeExiste
        ? _groupeId
        : groupes.isEmpty
        ? null
        : groupes.first['id'] as String;
    if (mounted &&
        (prochainGroupe != _groupeId ||
            actualiserIndicateurs ||
            (prochainGroupe != null && _indicateurs == null))) {
      _choisirGroupe(prochainGroupe);
    }
    return groupes;
  }

  void _choisirGroupe(String? groupeId) {
    setState(() {
      _groupeId = groupeId;
      _versionSynchronisation++;
      _indicateurs = groupeId == null
          ? null
          : Supa.getDashboardAdministrateurGroupe(groupeId);
    });
    unawaited(_sauvegarderGroupe(groupeId));
  }

  Future<void> _sauvegarderGroupe(String? groupeId) async {
    final cle = _cleGroupePersistant;
    if (cle == null) return;
    try {
      if (groupeId == null) {
        await _stockage.delete(key: cle);
      } else {
        await _stockage.write(key: cle, value: groupeId);
      }
    } catch (error) {
      debugPrint('Impossible de mémoriser le groupe administrateur : $error');
    }
  }

  String _montant(int valeur) => valeur.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ' ',
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final couleurs = theme.colorScheme;
    final contourGroupe = OutlineInputBorder(
      borderRadius: BorderRadius.circular(12),
      borderSide: BorderSide(color: couleurs.outlineVariant),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Groupe', style: theme.textTheme.titleLarge),
            const SizedBox(height: 12),
            FutureBuilder<List<Map<String, dynamic>>>(
              future: _groupes,
              builder: (context, snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Impossible de charger les groupes : '
                        '${texteErreur(snapshot.error!)}',
                      ),
                      TextButton(
                        onPressed: () =>
                            setState(() => _groupes = _chargerGroupes()),
                        child: const Text('RÉESSAYER'),
                      ),
                    ],
                  );
                }
                final groupes = snapshot.requireData;
                if (groupes.isEmpty) return const Text('Aucun groupe.');
                return Semantics(
                  label: 'Groupe',
                  child: DropdownButtonFormField<String>(
                    initialValue: _groupeId,
                    isExpanded: true,
                    borderRadius: BorderRadius.circular(12),
                    icon: const Icon(Icons.keyboard_arrow_down_rounded),
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: couleurs.surfaceContainerLow,
                      prefixIcon: const Icon(Icons.groups_outlined),
                      prefixIconColor: couleurs.primary,
                      border: contourGroupe,
                      enabledBorder: contourGroupe,
                      focusedBorder: contourGroupe.copyWith(
                        borderSide: BorderSide(
                          color: couleurs.primary,
                          width: 2,
                        ),
                      ),
                    ),
                    items: [
                      for (final groupe in groupes)
                        DropdownMenuItem(
                          value: groupe['id'] as String,
                          child: Text(
                            groupe['label'] as String,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: _choisirGroupe,
                  ),
                );
              },
            ),
            if (_indicateurs != null) ...[
              const SizedBox(height: 12),
              FutureBuilder<Map<String, int>>(
                future: _indicateurs,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Indicateurs indisponibles : '
                          '${texteErreur(snapshot.error!)}',
                        ),
                        TextButton(
                          onPressed: () => setState(
                            () => _groupes = _chargerGroupes(
                              actualiserIndicateurs: true,
                            ),
                          ),
                          child: const Text('RÉESSAYER'),
                        ),
                      ],
                    );
                  }
                  final valeurs = snapshot.requireData;
                  final ventesJour = valeurs['ventes_jour']!;
                  final coutJour = valeurs['cout_jour']!;
                  final depensesJour = valeurs['depenses_jour']!;
                  final recompensesJour = valeurs['recompenses_jour']!;
                  final profitJour = ventesJour - coutJour;
                  final marge = ventesJour == 0
                      ? 0.0
                      : profitJour / ventesJour * 100;
                  String montant(int valeur) => '${_montant(valeur)} FCFA';
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (valeurs['operations_sans_groupe']! > 0)
                        Text(
                          '${valeurs['operations_sans_groupe']} opération(s) '
                          'du mois sans groupe ne sont pas incluses.',
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton.icon(
                          onPressed: () => _choisirGroupe(_groupeId),
                          icon: const Icon(Icons.refresh),
                          label: const Text('SYNCHRONISER'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'AUJOURD’HUI',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                      const SizedBox(height: 12),
                      GridView.count(
                        crossAxisCount: 2,
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        mainAxisSpacing: 12,
                        crossAxisSpacing: 12,
                        mainAxisExtent: 190,
                        children: [
                          carteIndicateurDashboard(
                            titre: 'Ventes Jour',
                            valeur: montant(ventesJour),
                            sousTitre: 'Commandes livrées',
                            icone: Icons.account_balance_wallet_outlined,
                            couleur: const Color(0xFF16A34A),
                          ),
                          carteIndicateurDashboard(
                            titre: 'Dépenses Jour',
                            valeur: montant(depensesJour),
                            sousTitre: 'Sorties de caisse',
                            icone: Icons.receipt_long_outlined,
                            couleur: const Color(0xFFD97706),
                          ),
                          carteIndicateurDashboard(
                            titre: 'Profit Jour',
                            valeur: montant(profitJour),
                            sousTitre: 'Bénéfice net du jour',
                            icone: Icons.trending_up,
                            couleur: const Color(0xFF2563EB),
                          ),
                          carteIndicateurDashboard(
                            titre: 'Marge',
                            valeur: '${marge.toStringAsFixed(1)} %',
                            sousTitre: 'Rentabilité du jour',
                            icone: Icons.percent,
                            couleur: const Color(0xFF9333EA),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEAF8EF),
                          border: Border.all(color: const Color(0xFFB7E4C7)),
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'BÉNÉFICE NET DU JOUR',
                              style: TextStyle(
                                color: Color(0xFF166534),
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            const Text('(Profit - Dépenses + Récompenses)'),
                            Text(
                              montant(
                                profitJour - depensesJour + recompensesJour,
                              ),
                              style: const TextStyle(
                                color: Color(0xFF15803D),
                                fontSize: 21,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 24),
                      if (_groupeId case final groupeId?) ...[
                        _TresorerieGroupe(
                          key: ValueKey(
                            'tresorerie-$groupeId-$_versionSynchronisation',
                          ),
                          groupeId: groupeId,
                          onMouvement: () => setState(() => _versionCa++),
                        ),
                        const SizedBox(height: 24),
                        _ChiffreAffairesGroupe(
                          key: ValueKey(
                            'ca-$groupeId-$_versionSynchronisation',
                          ),
                          groupeId: groupeId,
                          version: _versionCa,
                          montant: montant,
                        ),
                      ],
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

typedef _CaGroupe = ({
  int total,
  int precedent,
  int? beneficeNet,
  Map<DateTime, int> jours,
  Map<DateTime, int> commandes,
  Map<DateTime, int> quantites,
});

class _ChiffreAffairesGroupe extends StatefulWidget {
  const _ChiffreAffairesGroupe({
    super.key,
    required this.groupeId,
    required this.version,
    required this.montant,
  });

  final String groupeId;
  final int version;
  final String Function(int) montant;

  @override
  State<_ChiffreAffairesGroupe> createState() => _ChiffreAffairesGroupeState();
}

class _ChiffreAffairesGroupeState extends State<_ChiffreAffairesGroupe> {
  late DateTime _mois;
  late DateTime _debutCarte;
  late Future<_CaGroupe> _donnees;
  String _periode = 'Mois';
  int _periodesPrecedentes = 0;

  @override
  void initState() {
    super.initState();
    final aujourdHui = heureCameroun(DateTime.now());
    _mois = DateTime(aujourdHui.year, aujourdHui.month);
    _charger();
  }

  @override
  void didUpdateWidget(covariant _ChiffreAffairesGroupe ancien) {
    super.didUpdateWidget(ancien);
    if (ancien.version != widget.version) _charger();
  }

  void _charger() {
    _debutCarte = debutPeriodeCa(
      heureCameroun(DateTime.now()),
      _periode,
      _periodesPrecedentes,
    );
    _donnees = Supa.getCaAdministrateurGroupe(
      widget.groupeId,
      _mois,
      periode: switch (_periode) {
        'Semaine' => 'week',
        'Mois' => 'month',
        _ => 'year',
      },
      debutPeriode: _debutCarte,
    );
  }

  void _changerMois(int decalage) => setState(() {
    _mois = DateTime(_mois.year, _mois.month + decalage);
    _charger();
  });

  void _changerPeriode(int decalage) => setState(() {
    _periodesPrecedentes += decalage;
    _charger();
  });

  void _ouvrirCommandesDuJour(DateTime jour) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => _VentesCalendrierAdministrateur(
          groupeId: widget.groupeId,
          jour: jour,
          montant: widget.montant,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<_CaGroupe>(
    future: _donnees,
    builder: (context, snapshot) {
      final chargement = snapshot.connectionState != ConnectionState.done;
      final ca = chargement ? null : snapshot.data;
      final erreur = !chargement && snapshot.hasError
          ? texteErreur(snapshot.error!)
          : null;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CarteChiffreAffaires(
            periode: _periode,
            debutPeriode: _debutCarte,
            total: ca?.total,
            totalPrecedent: ca?.precedent,
            benefice: ca?.beneficeNet,
            beneficeNet: true,
            chargementIndicateurs: chargement,
            erreurIndicateurs: erreur,
            onPeriodeChange: (periode) => setState(() {
              _periode = periode;
              _periodesPrecedentes = 0;
              _charger();
            }),
            onPrecedent: () => _changerPeriode(1),
            onSuivant: _periodesPrecedentes == 0
                ? null
                : () => _changerPeriode(-1),
          ),
          if (erreur != null)
            TextButton(
              onPressed: () => setState(_charger),
              child: const Text('RÉESSAYER'),
            ),
          const SizedBox(height: 20),
          CalendrierChiffreAffaires(
            moisAffiche: _mois,
            caParJourMois: snapshot.data?.jours ?? const {},
            commandesParJourMois: snapshot.data?.commandes ?? const {},
            quantitesParJourMois: snapshot.data?.quantites ?? const {},
            onMoisPrecedent: () => _changerMois(-1),
            onMoisSuivant: () => _changerMois(1),
            onJour: _ouvrirCommandesDuJour,
          ),
        ],
      );
    },
  );
}

class _VentesCalendrierAdministrateur extends StatefulWidget {
  const _VentesCalendrierAdministrateur({
    required this.groupeId,
    required this.jour,
    required this.montant,
    this.commandeId,
  });

  final String groupeId;
  final DateTime jour;
  final String Function(int) montant;
  final String? commandeId;

  @override
  State<_VentesCalendrierAdministrateur> createState() =>
      _VentesCalendrierAdministrateurState();
}

class _VentesCalendrierAdministrateurState
    extends State<_VentesCalendrierAdministrateur> {
  late Future<List<Map<String, dynamic>>> _ventes = _charger();

  Future<List<Map<String, dynamic>>> _charger() =>
      Supa.consulterVentesCalendrierAdministrateur(
        widget.groupeId,
        widget.jour,
        commandeId: widget.commandeId,
      );

  String _montant(Object? montant) =>
      montant is num ? widget.montant(montant.toInt()) : '—';

  @override
  Widget build(BuildContext context) {
    final detail = widget.commandeId != null;
    final jour = DateFormat('dd/MM/yyyy').format(widget.jour);
    return Scaffold(
      appBar: AppBar(
        title: Text(detail ? 'Commande de vente' : 'Commandes du $jour'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _ventes,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(texteErreur(snapshot.error!)),
                    TextButton(
                      onPressed: () => setState(() => _ventes = _charger()),
                      child: const Text('RÉESSAYER'),
                    ),
                  ],
                ),
              ),
            );
          }
          final ventes = snapshot.requireData;
          if (ventes.isEmpty) {
            return Center(
              child: Text(
                detail
                    ? 'Commande introuvable.'
                    : 'Aucune commande de vente pour ce jour.',
              ),
            );
          }
          if (detail) return _detail(ventes.single);
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              for (final vente in ventes)
                Card(
                  child: ListTile(
                    title: Text(vente['reference'].toString()),
                    subtitle: Text(vente['client']?.toString() ?? ''),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => _VentesCalendrierAdministrateur(
                          groupeId: widget.groupeId,
                          jour: widget.jour,
                          montant: widget.montant,
                          commandeId: vente['id'].toString(),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _detail(Map<String, dynamic> vente) {
    final lignes = List<Map<String, dynamic>>.from(vente['lignes'] as List);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: Text(vente['reference'].toString()),
            subtitle: Text(vente['client']?.toString() ?? ''),
          ),
        ),
        for (final ligne in lignes)
          ListTile(
            title: Text(ligne['produit'].toString()),
            subtitle: Text(
              [
                if (ligne['code'] != null) ligne['code'].toString(),
                '${ligne['quantite']} × ${_montant(ligne['prix_unitaire'])}',
              ].join(' · '),
            ),
            trailing: Text(_montant(ligne['total'])),
          ),
        if (lignes.isEmpty)
          const ListTile(title: Text('Aucun article dans cette commande.')),
        const Divider(),
        ListTile(
          title: const Text('Frais de livraison'),
          trailing: Text(_montant(vente['frais_livraison'])),
        ),
        ListTile(
          title: const Text('Total de la commande'),
          trailing: Text(_montant(vente['total'])),
        ),
      ],
    );
  }
}

typedef _Tresorerie = ({
  Map<String, int> soldes,
  List<Map<String, dynamic>> mouvements,
  List<Map<String, dynamic>> retraits,
  List<Map<String, dynamic>> depenses,
  List<Map<String, dynamic>> recompenses,
});

/// Soldes, saisie et historique des mouvements du groupe choisi.
class _TresorerieGroupe extends StatefulWidget {
  const _TresorerieGroupe({
    super.key,
    required this.groupeId,
    required this.onMouvement,
  });

  final String groupeId;
  final VoidCallback onMouvement;

  @override
  State<_TresorerieGroupe> createState() => _TresorerieGroupeState();
}

class _TresorerieGroupeState extends State<_TresorerieGroupe> {
  _Tresorerie? _donnees;
  Object? _erreur;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<_Tresorerie> _lire() =>
      Supa.getTresorerieAdministrateurGroupe(widget.groupeId);

  Future<void> _charger() async {
    try {
      final donnees = await _lire();
      if (!mounted) return;
      setState(() {
        _donnees = donnees;
        _erreur = null;
      });
    } catch (error) {
      if (mounted) setState(() => _erreur = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final donnees = _donnees;
    final erreur = _erreur == null ? null : texteErreur(_erreur!);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SoldesComptesTresorerie(
          soldes: donnees?.soldes ?? const {},
          chargement: donnees == null && erreur == null,
          erreur: erreur,
        ),
        if (erreur != null)
          TextButton(onPressed: _charger, child: const Text('RÉESSAYER')),
        const SizedBox(height: 16),
        FormulaireMouvementTresorerie(
          suffixeStockage: widget.groupeId,
          onMouvementComplete: () {
            _charger();
            widget.onMouvement();
          },
          enregistrer:
              ({
                required cleOperation,
                required type,
                required montant,
                compteSourceType,
                compteDestType,
                required description,
              }) => Supa.enregistrerMouvementAdministrateurGroupe(
                groupeId: widget.groupeId,
                cleOperation: cleOperation,
                type: type,
                montant: montant,
                compteSourceType: compteSourceType,
                compteDestType: compteDestType,
                description: description,
              ),
        ),
        const SizedBox(height: 16),
        if (donnees != null)
          HistoriqueMouvementsTresorerie(
            mouvements: donnees.mouvements,
            enChargement: false,
            filtreGroupe: false,
            afficherResume: false,
            roleCommande: 'ADMINISTRATEUR',
            chargerRetraits: () async => (await _lire()).retraits,
            chargerDepenses: () async => (await _lire()).depenses,
            chargerRecompenses: () async => (await _lire()).recompenses,
          ),
      ],
    );
  }
}
