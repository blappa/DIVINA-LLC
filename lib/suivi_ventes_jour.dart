import 'package:flutter/material.dart';
import 'position_liste.dart';
import 'messages_erreur.dart';

import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'commandes_vente.dart';
import 'details_article.dart';
import 'heure_cameroun.dart';
import 'ligne_copiable.dart';
import 'recherche_article.dart';

List<Map<String, dynamic>> ventesDirectes(List<Map<String, dynamic>> ventes) =>
    ventes
        .where(
          (vente) =>
              vente['is_delivery_fee'] != true &&
              vente['commande_vente_id'] == null,
        )
        .toList();

List<Map<String, dynamic>> commandesConfirmeesDuJour(
  List<Map<String, dynamic>> commandes,
  DateTime maintenant,
) {
  final jour = heureCameroun(maintenant);
  return commandes.where((commande) {
    final instant = DateTime.tryParse(commande['livree_le']?.toString() ?? '');
    final date = instant == null ? null : heureCameroun(instant);
    return date != null &&
        date.year == jour.year &&
        date.month == jour.month &&
        date.day == jour.day &&
        commande['paiement_confirme'] == true &&
        commande['annulee_le'] == null &&
        const {
          'LIVREE',
          'RETOUR_DEMANDE',
          'IMPRESSION_CODE_BARRE',
        }.contains(commande['statut']);
  }).toList();
}

int totalVentesConfirmeesDuJour(
  List<Map<String, dynamic>> commandes,
  DateTime maintenant,
) {
  return commandesConfirmeesDuJour(commandes, maintenant).fold<int>(
    0,
    (total, commande) =>
        total +
        (commande['total'] as num).toInt() -
        (commande['frais_livraison'] as num).toInt(),
  );
}

List<Map<String, dynamic>> commandesEnCoursNonConfirmees(
  List<Map<String, dynamic>> commandes,
  DateTime maintenant,
) {
  final confirmees = commandesConfirmeesDuJour(
    commandes,
    maintenant,
  ).map((commande) => commande['id'].toString()).toSet();
  return commandes.where((commande) {
    final statut = commande['statut']?.toString();
    return !confirmees.contains(commande['id'].toString()) &&
        !const {'ANNULEE', 'RETOURNEE'}.contains(statut);
  }).toList();
}

int totalCommandesEnCoursNonConfirmees(
  List<Map<String, dynamic>> commandes,
  DateTime maintenant,
) => commandesEnCoursNonConfirmees(commandes, maintenant).fold<int>(0, (
  total,
  commande,
) {
  final montant = commande['total'];
  return total + (montant is num ? montant.toInt() : 0);
});

class SuiviVentesJour extends StatefulWidget {
  const SuiviVentesJour({
    super.key,
    required this.ventes,
    required this.commandes,
    required this.maintenant,
    required this.chargement,
    required this.erreur,
    required this.actualiser,
    this.ouvrirCommande,
    this.positionCommandes,
    this.afficherFrais = false,
    this.estLivreur = false,
    this.masquerRetournees = false,
    this.role = 'VENDEUR',
    this.dateSelectionnee,
    this.dateMinimum,
    this.ouvrirCalendrier,
    this.changerDate,
  });

  final List<Map<String, dynamic>> ventes;
  final List<Map<String, dynamic>> commandes;
  final DateTime maintenant;
  final bool chargement;
  final String? erreur;
  final Future<void> Function() actualiser;
  final ValueChanged<Map<String, dynamic>>? ouvrirCommande;
  final PositionListe? positionCommandes;
  final bool afficherFrais;
  final bool estLivreur;
  final bool masquerRetournees;
  final String role;
  final DateTime? dateSelectionnee;
  final DateTime? dateMinimum;
  final VoidCallback? ouvrirCalendrier;
  final ValueChanged<DateTime>? changerDate;

  @override
  State<SuiviVentesJour> createState() => _SuiviVentesJourState();
}

class _SuiviVentesJourState extends State<SuiviVentesJour> {
  String _recherche = '';
  final _rechercheController = TextEditingController();

  @override
  void dispose() {
    _rechercheController.dispose();
    super.dispose();
  }

  Future<void> _scannerRecherche() async {
    final code = await ouvrirScannerCodeBarres(context);
    if (code == null || !mounted) return;
    setState(() {
      _recherche = code.trim();
      _rechercheController.text = _recherche;
    });
  }

  bool _correspondRechercheCommande(Map<String, dynamic> commande) {
    final recherche = _recherche.trim().toLowerCase();
    if (recherche.isEmpty) return true;
    return [commande['reference'], commande['client']].any(
      (valeur) => valeur?.toString().toLowerCase().contains(recherche) == true,
    );
  }

  String _formaterMontant(int montant) => montant.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => ' ',
  );

  String _dateLisible(DateTime date) =>
      '${date.day.toString().padLeft(2, '0')}/'
      '${date.month.toString().padLeft(2, '0')}/${date.year}';

  bool _estAujourdhui(DateTime date) {
    final maintenant = heureCameroun(DateTime.now());
    return date.year == maintenant.year &&
        date.month == maintenant.month &&
        date.day == maintenant.day;
  }

  Widget _barreFiltres() {
    final date = widget.dateSelectionnee;
    final afficherDate =
        date != null &&
        widget.ouvrirCalendrier != null &&
        widget.changerDate != null;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: Color(0xFFE1E5EB))),
      ),
      child: Column(
        children: [
          if (afficherDate)
            Row(
              children: [
                IconButton(
                  tooltip: 'Jour précédent',
                  onPressed:
                      widget.dateMinimum != null &&
                          !date.isAfter(widget.dateMinimum!)
                      ? null
                      : () => widget.changerDate!(
                          date.subtract(const Duration(days: 1)),
                        ),
                  icon: const Icon(Icons.chevron_left),
                ),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: widget.ouvrirCalendrier,
                    icon: const Icon(Icons.calendar_today_outlined, size: 18),
                    label: Text(
                      '${_estAujourdhui(date) ? 'Aujourd’hui · ' : ''}${_dateLisible(date)}',
                      overflow: TextOverflow.ellipsis,
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: const Color(0xFF1F2937),
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Jour suivant',
                  onPressed: _estAujourdhui(date)
                      ? null
                      : () => widget.changerDate!(
                          date.add(const Duration(days: 1)),
                        ),
                  icon: const Icon(Icons.chevron_right),
                ),
              ],
            ),
          TextField(
            controller: _rechercheController,
            onChanged: (valeur) => setState(() => _recherche = valeur),
            decoration: InputDecoration(
              labelText: 'Rechercher une référence, un client ou un article',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: scannerCodeBarresDisponible
                  ? IconButton(
                      tooltip: 'Scanner un code-barres',
                      onPressed: _scannerRecherche,
                      icon: const Icon(Icons.qr_code_scanner),
                    )
                  : null,
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ],
      ),
    );
  }

  Widget _carteKpi({
    required String titre,
    required String valeur,
    required String sousTitre,
    required Color couleur,
    required Color couleurTexte,
    required IconData icone,
    Color? bordure,
  }) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: couleur,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: bordure ?? couleur),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icone, size: 18, color: couleurTexte),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                titre,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: couleurTexte,
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          valeur,
          style: TextStyle(
            color: couleurTexte,
            fontSize: 21,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          sousTitre,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: couleurTexte.withValues(alpha: 0.78)),
        ),
      ],
    ),
  );

  String _statutAffiche(Map<String, dynamic> commande) =>
      commande['statut'] == 'LIVREE' && commande['paiement_confirme'] != true
      ? 'EN_PAIEMENT'
      : statutAfficheCommandeVente(
          commande['statut'].toString(),
          commande['livraison_statut']?.toString(),
        );

  Widget _ligneCommande(Map<String, dynamic> commande, Set<String> confirmees) {
    final id = commande['id'].toString();
    final dateCreation = dateHeureCommandeVente(commande['cree_le']);
    final comptabilisee = confirmees.contains(id);
    final montant = widget.estLivreur
        ? commande['frais_livraison']
        : commande['total'];
    final details = widget.ouvrirCommande;
    return Card(
      key: widget.positionCommandes?.cle(id),
      child: ListTile(
        onTap: details == null ? null : () => details(commande),
        title: LigneCopiable(
          valeur: commande['reference']?.toString(),
          libelle: 'la référence',
          enfant: Text(
            commande['reference']?.toString() ?? 'Commande',
            style: const TextStyle(
              fontWeight: FontWeight.bold,
              fontFamily: 'monospace',
            ),
          ),
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(commande['client']?.toString() ?? 'Client'),
            if (dateCreation.isNotEmpty) Text('Créée le $dateCreation'),
            Text(
              '${widget.estLivreur ? 'Frais de livraison' : 'Montant commande'} : '
              '${_formaterMontant(_montantJour(montant))} FCFA',
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatutCommandeVente(statut: _statutAffiche(commande)),
                Text(
                  comptabilisee ? 'Inclus' : 'Non inclus',
                  style: TextStyle(
                    color: comptabilisee ? Colors.green.shade700 : Colors.grey,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ],
        ),
        trailing: details == null ? null : const Icon(Icons.chevron_right),
      ),
    );
  }

  Widget _tableauCommandes(
    List<Map<String, dynamic>> commandes,
    Set<String> confirmees,
  ) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: DataTable(
      columnSpacing: 18,
      headingRowHeight: 44,
      dataRowMinHeight: 58,
      dataRowMaxHeight: 76,
      columns: const [
        DataColumn(label: Text('RÉFÉRENCE & DATE')),
        DataColumn(label: Text('CLIENT / CANAL')),
        DataColumn(label: Text('STATUT')),
        DataColumn(label: Text('COMPTABILISÉ')),
        DataColumn(label: Text('MONTANT'), numeric: true),
        DataColumn(label: Text('DÉTAILS')),
      ],
      rows: [
        for (final commande in commandes)
          DataRow(
            onSelectChanged: widget.ouvrirCommande == null
                ? null
                : (_) => widget.ouvrirCommande!(commande),
            cells: [
              DataCell(
                SizedBox(
                  width: 185,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      LigneCopiable(
                        valeur: commande['reference']?.toString(),
                        libelle: 'la référence',
                        enfant: Text(
                          commande['reference']?.toString() ?? 'Commande',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.bold,
                            fontFamily: 'monospace',
                          ),
                        ),
                      ),
                      Text(
                        dateHeureCommandeVente(commande['cree_le']),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              DataCell(
                SizedBox(
                  width: 150,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        commande['client']?.toString() ?? 'Client',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        commande['canal']?.toString() ??
                            commande['canal_vente']?.toString() ??
                            'Client',
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              DataCell(StatutCommandeVente(statut: _statutAffiche(commande))),
              DataCell(
                Text(
                  confirmees.contains(commande['id'].toString())
                      ? 'Inclus'
                      : 'Non inclus',
                  style: TextStyle(
                    color: confirmees.contains(commande['id'].toString())
                        ? Colors.green.shade700
                        : Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              DataCell(
                Text(
                  '${_formaterMontant(_montantJour(commande['total']))} FCFA',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              DataCell(
                TextButton(
                  onPressed: widget.ouvrirCommande == null
                      ? null
                      : () => widget.ouvrirCommande!(commande),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('Voir'),
                      SizedBox(width: 4),
                      Icon(Icons.chevron_right, size: 18),
                    ],
                  ),
                ),
              ),
            ],
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final directes = ventesDirectes(widget.ventes)
        .where(
          (vente) => correspondRechercheArticle(
            '${vente['produit'] ?? ''} ${vente['article_code'] ?? ''}',
            _recherche,
          ),
        )
        .toList();
    final confirmees = commandesConfirmeesDuJour(
      widget.commandes,
      widget.maintenant,
    );
    final idsConfirmees = confirmees
        .map((commande) => commande['id'].toString())
        .toSet();
    final nonConfirmees = commandesEnCoursNonConfirmees(
      widget.commandes,
      widget.maintenant,
    );
    final commandesVisibles = widget.masquerRetournees
        ? widget.commandes.where((c) => c['statut'] != 'RETOURNEE').toList()
        : widget.commandes;
    final recherche = _recherche.trim().toLowerCase();
    final commandesFiltrees = commandesVisibles
        .where(_correspondRechercheCommande)
        .toList();
    widget.positionCommandes?.ids = [
      for (final commande in commandesFiltrees) commande['id'].toString(),
    ];
    final totalFrais = confirmees.fold<int>(
      0,
      (total, commande) => total + _montantJour(commande['frais_livraison']),
    );
    final stats = widget.estLivreur
        ? [
            _carteKpi(
              titre: 'Livraisons confirmées',
              valeur: '${_formaterMontant(totalFrais)} FCFA',
              sousTitre: '${confirmees.length} livraison(s) encaissée(s)',
              couleur: const Color(0xFF064E3B),
              couleurTexte: Colors.white,
              icone: Icons.check_circle_outline,
            ),
          ]
        : [
            _carteKpi(
              titre: 'Ventes confirmées (livrées)',
              valeur:
                  '${_formaterMontant(totalVentesConfirmeesDuJour(widget.commandes, widget.maintenant))} FCFA',
              sousTitre: '${confirmees.length} vente(s) · Comptabilisé',
              couleur: const Color(0xFF064E3B),
              couleurTexte: Colors.white,
              icone: Icons.check_circle_outline,
            ),
            if (widget.afficherFrais)
              _carteKpi(
                titre: 'Frais de livraison confirmés',
                valeur: '${_formaterMontant(totalFrais)} FCFA',
                sousTitre: 'Livraisons encaissées',
                couleur: Colors.white,
                couleurTexte: const Color(0xFF1F2937),
                icone: Icons.local_shipping_outlined,
                bordure: const Color(0xFFE1E5EB),
              ),
            _carteKpi(
              titre: 'Commandes en cours',
              valeur:
                  '${_formaterMontant(totalCommandesEnCoursNonConfirmees(widget.commandes, widget.maintenant))} FCFA',
              sousTitre:
                  '${nonConfirmees.length} commande(s) en attente / expédiée(s)',
              couleur: Colors.white,
              couleurTexte: const Color(0xFF1F2937),
              icone: Icons.pending_actions_outlined,
              bordure: const Color(0xFFF3C969),
            ),
          ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _barreFiltres(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: widget.actualiser,
            child: NotificationListener<UserScrollNotification>(
              onNotification: (notification) =>
                  widget.positionCommandes?.notifierDefilement(notification) ??
                  false,
              child: CustomScrollView(
                controller: widget.positionCommandes?.controller,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (widget.chargement)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(child: CircularProgressIndicator()),
                    )
                  else if (widget.erreur != null)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Impossible de charger vos ${widget.estLivreur ? 'livraisons' : 'ventes'} : ${texteErreur(widget.erreur)}',
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: widget.actualiser,
                              child: const Text('RÉESSAYER'),
                            ),
                          ],
                        ),
                      ),
                    )
                  else ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            LayoutBuilder(
                              builder: (context, constraints) {
                                final espacement = 12.0;
                                final largeurCarte = stats.length == 1
                                    ? constraints.maxWidth
                                    : constraints.maxWidth >= 760
                                    ? (constraints.maxWidth -
                                              espacement * (stats.length - 1)) /
                                          stats.length
                                    : constraints.maxWidth;
                                return Wrap(
                                  spacing: espacement,
                                  runSpacing: espacement,
                                  children: [
                                    for (final stat in stats)
                                      SizedBox(
                                        width: largeurCarte,
                                        child: stat,
                                      ),
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: 12),
                            Text(
                              widget.estLivreur
                                  ? 'Seules les livraisons confirmées et payées sont comptées dans le total.'
                                  : 'Seules les ventes livrées et confirmées sont comptées dans le total.',
                              style: const TextStyle(
                                color: Colors.black54,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(height: 16),
                            Text(
                              widget.estLivreur
                                  ? 'Livraisons du jour et en cours'
                                  : 'Commandes du jour et en cours',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 18,
                              ),
                            ),
                            if (commandesFiltrees.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                child: CadreListeVide(
                                  widget.estLivreur
                                      ? 'Aucune livraison.'
                                      : recherche.isEmpty
                                      ? 'Aucune commande.'
                                      : 'Aucune commande ne correspond à la recherche.',
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (commandesFiltrees.isNotEmpty)
                      SliverPadding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        sliver: SliverToBoxAdapter(
                          child: LayoutBuilder(
                            builder: (context, constraints) =>
                                !widget.estLivreur &&
                                    constraints.maxWidth >= 760
                                ? _tableauCommandes(
                                    commandesFiltrees,
                                    idsConfirmees,
                                  )
                                : Column(
                                    children: [
                                      for (final commande in commandesFiltrees)
                                        _ligneCommande(commande, idsConfirmees),
                                    ],
                                  ),
                          ),
                        ),
                      ),
                    if (!widget.estLivreur && directes.isNotEmpty) ...[
                      const SliverToBoxAdapter(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
                          child: Text(
                            'Autres ventes enregistrées (non comptées dans le total)',
                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      ),
                      _ArticlesVentesDirectes(
                        ventes: directes,
                        role: widget.role,
                        recherche: _recherche,
                      ),
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

int _montantJour(Object? montant) => montant is num
    ? montant.toInt()
    : int.tryParse(montant?.toString() ?? '') ?? 0;

class _ArticlesVentesDirectes extends StatelessWidget {
  const _ArticlesVentesDirectes({
    required this.ventes,
    required this.role,
    required this.recherche,
  });

  final List<Map<String, dynamic>> ventes;
  final String role;
  final String recherche;

  @override
  Widget build(BuildContext context) {
    final listeVentes = this.ventes;
    return SliverMainAxisGroup(
      slivers: [
        if (listeVentes.isEmpty)
          const SliverToBoxAdapter(
            child: Center(child: Text('Aucun article trouvé.')),
          ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.builder(
            itemCount: listeVentes.length,
            itemBuilder: (context, index) {
              final vente = listeVentes[index];
              final code = vente['article_code']?.toString();
              final produit = produitCatalogueParCode(code);
              final quantite = int.tryParse(vente['qte']?.toString() ?? '');
              return Card(
                child: ListTile(
                  leading: ArticleImage(
                    chemin: vente['image_produit_url']?.toString(),
                    code: vente['article_code']?.toString(),
                    conserverPhotoHistorique: true,
                  ),
                  title: Text(vente['produit']?.toString() ?? 'Vente'),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('${vente['qte']} article(s)'),
                      if (produit != null)
                        DetailsArticle(
                          produit: produit,
                          role: role,
                          quantite: quantite,
                        ),
                    ],
                  ),
                  trailing: Text('${vente['total']} FCFA'),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
