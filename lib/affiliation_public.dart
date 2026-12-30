import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import 'liens_partage.dart';
import 'messages_erreur.dart';
import 'recu_public.dart';
import 'supabase_service.dart';

class BoutiqueAffiliationPage extends StatefulWidget {
  const BoutiqueAffiliationPage({
    super.key,
    required this.jeton,
    this.jetonAccesAffiliation,
    this.achatPourSoi = false,
  });

  final String jeton;
  final String? jetonAccesAffiliation;
  final bool achatPourSoi;

  @override
  State<BoutiqueAffiliationPage> createState() =>
      _BoutiqueAffiliationPageState();
}

class _BoutiqueAffiliationPageState extends State<BoutiqueAffiliationPage> {
  String? _jetonPublicite;
  String? _code;
  String? _telephoneAffiliateur;
  int _commissionDisponible = 0;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    try {
      final result = await Supa.requeteAffiliationPublic({
        'action': 'boutique',
        'jeton': widget.jeton,
      });
      if (result['jeton_public'] is! String || result['code'] is! String) {
        throw const FormatException('Lien public affilié invalide.');
      }
      Map<String, dynamic>? commission;
      if (widget.jetonAccesAffiliation != null) {
        commission = await Supa.requeteAffiliationPublic({
          'action': 'commission',
          'jeton': widget.jetonAccesAffiliation,
        });
      }
      if (!mounted) return;
      setState(() {
        _jetonPublicite = result['jeton_public'] as String;
        _code = result['code'] as String;
        _telephoneAffiliateur = commission?['telephone']?.toString();
        _commissionDisponible =
            (commission?['commission_disponible'] as num?)?.toInt() ?? 0;
      });
    } catch (error) {
      if (mounted) setState(() => _erreur = texteErreur(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final jeton = _jetonPublicite;
    if (jeton != null && _code != null) {
      return RecuPublicPage(
        jeton: jeton,
        codeAffiliation: _code,
        jetonAccesAffiliation: widget.jetonAccesAffiliation,
        telephoneAffiliateur: _telephoneAffiliateur,
        commissionDisponible: _commissionDisponible,
        achatPourSoi: widget.achatPourSoi,
      );
    }
    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F8),
      body: Center(
        child: _erreur == null
            ? const CircularProgressIndicator()
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_erreur!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _charger,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Réessayer'),
                  ),
                ],
              ),
      ),
    );
  }
}

class InscriptionAffiliationPage extends StatefulWidget {
  const InscriptionAffiliationPage({super.key, required this.jeton});

  final String jeton;

  @override
  State<InscriptionAffiliationPage> createState() =>
      _InscriptionAffiliationPageState();
}

class _InscriptionAffiliationPageState
    extends State<InscriptionAffiliationPage> {
  final _telephone = TextEditingController();
  bool _chargement = false;
  String? _erreur;

  @override
  void dispose() {
    _telephone.dispose();
    super.dispose();
  }

  Future<void> _inscrire() async {
    if (_chargement) return;
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final result = await Supa.requeteAffiliationPublic({
        'action': 'inscrire',
        'jeton': widget.jeton,
        'telephone': _telephone.text.trim(),
      });
      if (result['code'] is! String ||
          result['jeton_acces'] is! String ||
          result['jeton_public'] is! String) {
        throw const FormatException('Inscription affiliée incomplète.');
      }
      if (mounted) {
        await Navigator.of(context).pushReplacement<void, void>(
          MaterialPageRoute(
            builder: (_) => CommissionAffiliationPage(
              jeton: result['jeton_acces'] as String,
            ),
          ),
        );
      }
    } catch (error) {
      if (mounted) setState(() => _erreur = texteErreur(error));
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  Future<void> _copier(String value, String message) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F8),
      appBar: AppBar(title: const Text('Affiliation · DIVINA LLC')),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Icon(
                      Icons.campaign_outlined,
                      size: 44,
                      color: Color(0xFF9F2336),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Partagez les articles et suivez vos commissions.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Enregistrez votre numéro de téléphone pour recevoir votre code d’affiliation et votre accès personnel.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    TextField(
                      controller: _telephone,
                      keyboardType: TextInputType.phone,
                      decoration: const InputDecoration(
                        labelText: 'Numéro de téléphone',
                        hintText: '+237 6XX XX XX XX',
                        prefixIcon: Icon(Icons.phone_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (_erreur != null) ...[
                      const SizedBox(height: 12),
                      Text(_erreur!, style: const TextStyle(color: Colors.red)),
                    ],
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: _chargement ? null : _inscrire,
                      icon: _chargement
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check_circle_outline),
                      label: const Text('Créer mon accès affilié'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class CommissionAffiliationPage extends StatefulWidget {
  const CommissionAffiliationPage({super.key, required this.jeton});

  final String jeton;

  @override
  State<CommissionAffiliationPage> createState() =>
      _CommissionAffiliationPageState();
}

class _CommissionAffiliationPageState extends State<CommissionAffiliationPage> {
  bool _chargement = true;
  bool _chargementLien = false;
  String? _erreur;
  String? _lienArticles;
  Map<String, dynamic>? _donnees;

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
      final result = await Supa.requeteAffiliationPublic({
        'action': 'commission',
        'jeton': widget.jeton,
      });
      if (mounted) setState(() => _donnees = result);
    } catch (error) {
      if (mounted) setState(() => _erreur = texteErreur(error));
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  Future<void> _partagerLien(String lien) async {
    await SharePlus.instance.share(
      ShareParams(
        title: 'Ma sélection DIVINA LLC',
        text:
            'Grand frère, grande sœur, les belles pièces sont arrivées chez DIVINA LLC ! Prix doux, style assuré : choisis ton coup de cœur et passe ta commande ici : $lien',
      ),
    );
  }

  Future<String?> _assurerLienArticles() async {
    if (_lienArticles != null) return _lienArticles;
    if (_chargementLien) return null;
    setState(() => _chargementLien = true);
    try {
      final result = await Supa.requeteAffiliationPublic({
        'action': 'lien_public',
        'jeton': widget.jeton,
      });
      final jeton = result['jeton'];
      if (jeton is! String) {
        throw const FormatException('Lien public affilié indisponible.');
      }
      final lien = lienBoutiqueAffilie(jeton).toString();
      if (mounted) setState(() => _lienArticles = lien);
      return lien;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(texteErreur(error))));
      }
      return null;
    } finally {
      if (mounted) setState(() => _chargementLien = false);
    }
  }

  Future<void> _copierLienArticles() async {
    final lien = await _assurerLienArticles();
    if (lien == null || !mounted) return;
    await Clipboard.setData(ClipboardData(text: lien));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Lien public personnel copié.')),
    );
  }

  Future<void> _partagerLienArticles() async {
    final lien = await _assurerLienArticles();
    if (lien != null) await _partagerLien(lien);
  }

  Future<void> _ouvrirBoutiquePourCommande({required bool pourSoi}) async {
    final lien = await _assurerLienArticles();
    if (lien == null || !mounted) return;
    final jeton = lireJetonBoutiqueAffilie(Uri.parse(lien));
    if (jeton == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BoutiqueAffiliationPage(
          jeton: jeton,
          jetonAccesAffiliation: widget.jeton,
          achatPourSoi: pourSoi,
        ),
      ),
    );
    if (mounted) await _charger();
  }

  Widget _commande(Map<String, dynamic> commande) {
    final articles = commande['articles'] is List
        ? commande['articles'] as List
        : const [];
    final statut = commande['statut']?.toString() ?? 'EN_COURS';
    final couleur = switch (statut) {
      'LIVREE' => const Color(0xFF17803D),
      'ANNULEE' => const Color(0xFFB42335),
      'PAYEE' => const Color(0xFF2563A5),
      _ => const Color(0xFFB76E00),
    };
    final titre = switch (statut) {
      'LIVREE' => 'Livrée',
      'ANNULEE' => 'Annulée',
      'PAYEE' => 'Payée',
      _ => 'En cours',
    };
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    commande['reference']?.toString() ?? 'Commande',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                Chip(
                  label: Text(titre),
                  visualDensity: VisualDensity.compact,
                  labelStyle: TextStyle(color: couleur, fontSize: 12),
                  side: BorderSide(color: couleur.withValues(alpha: .25)),
                  backgroundColor: couleur.withValues(alpha: .08),
                ),
              ],
            ),
            const SizedBox(height: 6),
            for (final item in articles)
              if (item is Map)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  leading: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: item['photo_url'] is String
                        ? Image.network(
                            item['photo_url'] as String,
                            width: 48,
                            height: 48,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox(
                              width: 48,
                              height: 48,
                              child: Icon(Icons.image_not_supported_outlined),
                            ),
                          )
                        : const SizedBox(
                            width: 48,
                            height: 48,
                            child: Icon(Icons.image_outlined),
                          ),
                  ),
                  title: Text(item['nom']?.toString() ?? 'Article'),
                  subtitle: Text(
                    'Commission estimée : ${item['commission_estimee'] ?? 0} FCFA',
                  ),
                  trailing: Text('×${item['quantite'] ?? 1}'),
                ),
          ],
        ),
      ),
    );
  }

  Widget _historiqueCommissions(Object? valeur) {
    final mouvements = valeur is List
        ? valeur.whereType<Map>().map((item) => Map<String, dynamic>.from(item))
        : const <Map<String, dynamic>>[];
    if (mouvements.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(14),
          child: Text('Aucun mouvement de commission pour le moment.'),
        ),
      );
    }
    return Card(
      child: Column(
        children: [
          for (final mouvement in mouvements)
            ListTile(
              dense: true,
              leading: Icon(
                (mouvement['variation'] as num? ?? 0) < 0
                    ? Icons.south_west
                    : Icons.north_east,
                color: (mouvement['variation'] as num? ?? 0) < 0
                    ? const Color(0xFFB42335)
                    : const Color(0xFF16803C),
              ),
              title: Text(mouvement['libelle']?.toString() ?? 'Mouvement'),
              subtitle: Text(
                [
                  if (mouvement['reference'] != null)
                    mouvement['reference'].toString(),
                  if (mouvement['cree_le'] != null)
                    mouvement['cree_le'].toString(),
                ].join(' · '),
              ),
              trailing: Text(
                '${(mouvement['variation'] as num? ?? 0).toInt()} FCFA',
                style: TextStyle(
                  color: (mouvement['variation'] as num? ?? 0) < 0
                      ? const Color(0xFFB42335)
                      : const Color(0xFF16803C),
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _copierCodeCommission(String code) async {
    if (code.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Code de commission copié.')));
  }

  Widget _carteProgrammeCommission(Map<String, dynamic>? data) {
    final code = data?['code']?.toString() ?? '';
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8F5EC),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Icon(
                    Icons.account_balance_wallet_outlined,
                    color: Color(0xFF16803C),
                    size: 27,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Programme de commission',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        'Code : $code',
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                IconButton(
                  tooltip: 'Copier le code de commission',
                  onPressed: code.isEmpty
                      ? null
                      : () => _copierCodeCommission(code),
                  icon: const Icon(Icons.copy_outlined),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              constraints: const BoxConstraints(minHeight: 156),
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF8F1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Votre taux de commission',
                          style: Theme.of(context).textTheme.titleSmall
                              ?.copyWith(color: const Color(0xFF43534A)),
                        ),
                      ),
                      const Icon(
                        Icons.verified_rounded,
                        color: Color(0xFF16803C),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${data?['taux'] ?? 0} %',
                    style: const TextStyle(
                      color: Color(0xFF16803C),
                      fontSize: 44,
                      fontWeight: FontWeight.w800,
                      height: 1.1,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Commission sur les ventes éligibles',
                    style: TextStyle(color: Color(0xFF286641)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _boutonPasserCommande({required bool pourSoi}) {
    final couleur = const Color(0xFF6849A5);
    final charge = _chargementLien;
    return SizedBox(
      width: double.infinity,
      height: 78,
      child: pourSoi
          ? OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: couleur,
                backgroundColor: Colors.white,
                side: BorderSide(color: couleur, width: 1.3),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              onPressed: charge
                  ? null
                  : () => _ouvrirBoutiquePourCommande(pourSoi: true),
              child: _contenuBoutonCommande(
                icone: Icons.shopping_bag_outlined,
                titre: 'Commander pour moi',
                sousTitre: 'Achat personnel',
                couleur: couleur,
              ),
            )
          : FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: couleur,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14),
              ),
              onPressed: charge
                  ? null
                  : () => _ouvrirBoutiquePourCommande(pourSoi: false),
              child: _contenuBoutonCommande(
                icone: Icons.person_add_alt_1,
                titre: 'Commander pour un client',
                sousTitre: 'Effectuer une vente',
                couleur: Colors.white,
              ),
            ),
    );
  }

  Widget _contenuBoutonCommande({
    required IconData icone,
    required String titre,
    required String sousTitre,
    required Color couleur,
  }) => Row(
    children: [
      Icon(icone, color: couleur),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              titre,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontWeight: FontWeight.w700, color: couleur),
            ),
            Text(
              sousTitre,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: couleur.withValues(alpha: .82),
              ),
            ),
          ],
        ),
      ),
      Icon(Icons.chevron_right, color: couleur),
    ],
  );

  Widget _cartePasserCommande() => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Passer une commande',
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 12),
          _boutonPasserCommande(pourSoi: false),
          const SizedBox(height: 10),
          _boutonPasserCommande(pourSoi: true),
        ],
      ),
    ),
  );

  Widget _sectionsCommission(Map<String, dynamic>? data) => LayoutBuilder(
    builder: (context, constraints) {
      if (constraints.maxWidth < 900) {
        return Column(
          children: [
            _carteProgrammeCommission(data),
            const SizedBox(height: 12),
            _cartePasserCommande(),
          ],
        );
      }
      return IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(flex: 4, child: _carteProgrammeCommission(data)),
            const SizedBox(width: 16),
            Expanded(flex: 6, child: _cartePasserCommande()),
          ],
        ),
      );
    },
  );
  @override
  Widget build(BuildContext context) {
    final data = _donnees;
    final lienArticles = _lienArticles;
    final commandes = data?['commandes'] is List
        ? (data!['commandes'] as List)
              .whereType<Map>()
              .map((item) => Map<String, dynamic>.from(item))
              .toList()
        : const <Map<String, dynamic>>[];
    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F8),
      appBar: AppBar(
        title: const Text('Mes commissions'),
        actions: [
          IconButton(
            tooltip: 'Copier le lien de mon espace affilié',
            onPressed: () async {
              final lien = lienCommissionAffiliation(widget.jeton).toString();
              await Clipboard.setData(ClipboardData(text: lien));
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Lien personnel copié.')),
              );
            },
            icon: const Icon(Icons.copy),
          ),
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _chargement ? null : _charger,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(_erreur!, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _charger,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Réessayer'),
                  ),
                ],
              ),
            )
          : Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(18),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1280),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _sectionsCommission(data),
                      const SizedBox(height: 12),
                      LayoutBuilder(
                        builder: (context, constraints) => Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            SizedBox(
                              width: contraintesAffiliationStat(
                                constraints.maxWidth,
                              ),
                              child: _StatAffiliation(
                                label: 'Montant initial',
                                value: data?['commission_initiale'] ?? 0,
                                suffix: 'FCFA',
                                icon: Icons.account_balance_wallet_outlined,
                                color: const Color(0xFF3169D5),
                              ),
                            ),
                            SizedBox(
                              width: contraintesAffiliationStat(
                                constraints.maxWidth,
                              ),
                              child: _StatAffiliation(
                                label: 'Déjà payé',
                                value: data?['commission_payee'] ?? 0,
                                suffix: 'FCFA',
                                icon: Icons.payments_outlined,
                                color: const Color(0xFF15966C),
                              ),
                            ),
                            SizedBox(
                              width: contraintesAffiliationStat(
                                constraints.maxWidth,
                              ),
                              child: _StatAffiliation(
                                label: 'Reste',
                                value: data?['commission_restante'] ?? 0,
                                suffix: 'FCFA',
                                icon: Icons.savings_outlined,
                                color: const Color(0xFFC78318),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: _StatAffiliation(
                              label: 'Commandes placées',
                              value: data?['commandes_placees'] ?? 0,
                              icon: Icons.shopping_bag_outlined,
                              color: const Color(0xFF6657C8),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: _StatAffiliation(
                              label: 'Commandes livrées',
                              value: data?['commandes_vendues'] ?? 0,
                              icon: Icons.check_circle_outline,
                              color: const Color(0xFF168C83),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Card(
                        child: ListTile(
                          leading: const Icon(
                            Icons.link,
                            color: Color(0xFF5B4BA1),
                          ),
                          title: const Text('Mon lien public personnel'),
                          subtitle: Text(
                            lienArticles ??
                                'Copie ou partage ce lien pour envoyer ta sélection à tes clients.',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: _chargementLien
                              ? const SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : Wrap(
                                  spacing: 0,
                                  children: [
                                    IconButton(
                                      tooltip: 'Copier mon lien public',
                                      onPressed: _copierLienArticles,
                                      icon: const Icon(Icons.copy),
                                    ),
                                    IconButton(
                                      tooltip: 'Partager avec une application',
                                      onPressed: _partagerLienArticles,
                                      icon: const Icon(Icons.ios_share),
                                    ),
                                  ],
                                ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        'Commandes suivies (${commandes.length})',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      if (commandes.isEmpty)
                        const Card(
                          child: Padding(
                            padding: EdgeInsets.all(14),
                            child: Text('Aucune commande pour le moment.'),
                          ),
                        )
                      else
                        for (final commande in commandes) _commande(commande),
                      const SizedBox(height: 16),
                      Text(
                        'Historique de mes commissions',
                        style: Theme.of(context).textTheme.titleMedium
                            ?.copyWith(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 6),
                      _historiqueCommissions(data?['mouvements_commission']),
                      const SizedBox(height: 10),
                      const Text(
                        'La commission est calculée sur les commandes livrées, livraison comprise. Une commande annulée ou retournée est retirée du calcul.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.black54, fontSize: 12),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }
}

class _StatAffiliation extends StatelessWidget {
  const _StatAffiliation({
    required this.label,
    required this.value,
    this.suffix,
    required this.icon,
    required this.color,
  });

  final String label;
  final Object value;
  final String? suffix;
  final IconData icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Card(
    color: Colors.white,
    elevation: 2,
    shadowColor: const Color(0x14202A3B),
    margin: EdgeInsets.zero,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: const BorderSide(color: Color(0xFFE3E7ED)),
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 166),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 18),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 56,
              height: 56,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Icon(icon, color: color, size: 30),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '$value${suffix == null ? '' : ' $suffix'}',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: const Color(0xFF17233B),
                    fontWeight: FontWeight.w800,
                    height: 1.05,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: const Color(0xFF667085),
                height: 1.2,
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

double contraintesAffiliationStat(double largeur) {
  if (largeur >= 600) return (largeur - 16) / 3;
  if (largeur >= 376) return (largeur - 8) / 2;
  return largeur;
}
