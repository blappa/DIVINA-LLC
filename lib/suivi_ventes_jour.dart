import 'package:flutter/material.dart';
import 'position_liste.dart';
import 'messages_erreur.dart';

import 'app.dart';
import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'commandes_vente.dart';
import 'details_article.dart';
import 'heure_cameroun.dart';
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

class SuiviVentesJour extends StatelessWidget {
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

  @override
  Widget build(BuildContext context) {
    final directes = ventesDirectes(ventes);
    final confirmees = commandesConfirmeesDuJour(commandes, maintenant);
    final enCours = masquerRetournees
        ? commandes.where((c) => c['statut'] != 'RETOURNEE').toList()
        : commandes;
    positionCommandes?.ids = [
      for (final commande in enCours) commande['id'].toString(),
    ];
    final totalFrais = confirmees.fold<int>(
      0,
      (total, commande) => total + (commande['frais_livraison'] as num).toInt(),
    );
    return RefreshIndicator(
      onRefresh: actualiser,
      child: NotificationListener<UserScrollNotification>(
        onNotification: (notification) =>
            positionCommandes?.notifierDefilement(notification) ?? false,
        child: CustomScrollView(
          controller: positionCommandes?.controller,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            if (chargement)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (erreur != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Impossible de charger vos ${estLivreur ? 'livraisons' : 'ventes'} : ${texteErreur(erreur)}',
                      ),
                      const SizedBox(height: 12),
                      FilledButton(
                        onPressed: actualiser,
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
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: bleuNuit,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Column(
                          children: [
                            Text(
                              estLivreur
                                  ? 'TOTAL DES LIVRAISONS AUJOURD’HUI'
                                  : 'TOTAL DES VENTES AUJOURD’HUI',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '${estLivreur ? totalFrais : totalVentesConfirmeesDuJour(commandes, maintenant)} FCFA',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 24,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            Text(
                              '${confirmees.length} ${estLivreur ? 'livraison(s)' : 'vente(s)'}',
                              style: const TextStyle(color: Colors.white70),
                            ),
                          ],
                        ),
                      ),
                      if (afficherFrais && !estLivreur)
                        Card(
                          child: ListTile(
                            title: const Text('Frais de livraison confirmés'),
                            trailing: Text('$totalFrais FCFA'),
                          ),
                        ),
                      const SizedBox(height: 16),
                      Text(
                        estLivreur
                            ? 'Seules les livraisons confirmées et payées sont comptées dans le total.'
                            : 'Seules les ventes livrées et confirmées sont comptées dans le total.',
                      ),
                      const SizedBox(height: 16),
                      Text(
                        estLivreur
                            ? 'Livraisons du jour et en cours'
                            : 'Commandes du jour et en cours',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          fontSize: 18,
                        ),
                      ),
                      if (enCours.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: CadreListeVide(
                            estLivreur
                                ? 'Aucune livraison.'
                                : 'Aucune commande.',
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.builder(
                  itemCount: enCours.length,
                  itemBuilder: (context, index) {
                    final commande = enCours[index];
                    final dateCreation = dateHeureCommandeVente(
                      commande['cree_le'],
                    );
                    final statut =
                        commande['statut'] == 'LIVREE' &&
                            commande['paiement_confirme'] != true
                        ? 'EN_PAIEMENT'
                        : statutAfficheCommandeVente(
                            commande['statut'].toString(),
                            commande['livraison_statut']?.toString(),
                          );
                    return Card(
                      key: positionCommandes?.cle(commande['id'].toString()),
                      child: ListTile(
                        onTap: ouvrirCommande == null
                            ? null
                            : () => ouvrirCommande!(commande),
                        title: Text(
                          '${commande['reference']} · ${commande['client']}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (dateCreation.isNotEmpty)
                              Text('Créée le $dateCreation'),
                            if (estLivreur)
                              Text(
                                'Frais de livraison : ${commande['frais_livraison']} FCFA',
                              )
                            else
                              Text(
                                'Montant commande : ${commande['total']} FCFA',
                              ),
                            const SizedBox(height: 6),
                            StatutCommandeVente(statut: statut),
                          ],
                        ),
                        trailing: ouvrirCommande == null
                            ? null
                            : const Icon(Icons.chevron_right),
                      ),
                    );
                  },
                ),
              ),
              if (!estLivreur && directes.isNotEmpty) ...[
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 20, 16, 8),
                    child: Text(
                      'Autres ventes enregistrées aujourd’hui (non comptées dans le total)',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
                _ArticlesVentesDirectes(ventes: directes, role: role),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

class _ArticlesVentesDirectes extends StatefulWidget {
  const _ArticlesVentesDirectes({required this.ventes, required this.role});

  final List<Map<String, dynamic>> ventes;
  final String role;

  @override
  State<_ArticlesVentesDirectes> createState() =>
      _ArticlesVentesDirectesState();
}

class _ArticlesVentesDirectesState extends State<_ArticlesVentesDirectes> {
  String _recherche = '';

  @override
  Widget build(BuildContext context) {
    final ventes = widget.ventes
        .where(
          (vente) => correspondRechercheArticle(
            '${vente['produit'] ?? ''} ${vente['article_code'] ?? ''}',
            _recherche,
          ),
        )
        .toList();
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: TextField(
              onChanged: (valeur) => setState(() => _recherche = valeur),
              decoration: const InputDecoration(
                labelText: 'Rechercher un article ou un code-barres',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
        ),
        if (ventes.isEmpty)
          const SliverToBoxAdapter(
            child: Center(child: Text('Aucun article trouvé.')),
          ),
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          sliver: SliverList.builder(
            itemCount: ventes.length,
            itemBuilder: (context, index) {
              final vente = ventes[index];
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
                          role: widget.role,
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
