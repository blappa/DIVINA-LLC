import 'dart:async';
import 'messages_erreur.dart';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'avatar_profil.dart';
import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'indicateurs_article.dart';
import 'vendeuse.dart';
import 'supabase_service.dart';
import 'approvisionnement.dart';
import 'commandes_fournisseur.dart';
import 'commandes_vente.dart';
import 'notifications_employes.dart';
import 'liste_cinq_elements.dart';
import 'ventes_jour.dart';
import 'articles_stock.dart';
import 'reimpression_etiquettes.dart';
import 'publicites.dart';
import 'promotions.dart';
import 'recherche_article.dart';

class GestionnairePage extends StatefulWidget {
  const GestionnairePage({
    super.key,
    this.cleCadre,
    this.integreAuCadre = false,
  });

  final GlobalKey<ScaffoldState>? cleCadre;
  final bool integreAuCadre;
  @override
  State<GestionnairePage> createState() => _GestionnairePageState();
}

class _GestionnairePageState extends State<GestionnairePage> {
  bool get _dansCadre => widget.integreAuCadre || widget.cleCadre != null;
  bool synchro = false;
  String _rechercheAlertes = '';
  int livraisonsEnAttente = 0;
  int commandesFournisseursEnAttente = 0;
  StreamSubscription<List<ConnectivityResult>>? _connectivite;
  Timer? _notificationsTimer;
  final ScrollController _dashboardScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(_actualiserNotifications());
    _notificationsTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(verifierNotificationsTelephone()),
    );
    _connectivite = Connectivity().onConnectivityChanged.listen((resultats) {
      if (resultats.any((resultat) => resultat != ConnectivityResult.none)) {
        unawaited(_actualiserNotifications());
      }
    });
  }

  @override
  void dispose() {
    unawaited(_connectivite?.cancel());
    _notificationsTimer?.cancel();
    _dashboardScrollController.dispose();
    super.dispose();
  }

  Future<void> _actualiserNotifications() async {
    try {
      final commandes = await Supa.getCommandesVente();
      final commandesFournisseurs = await Supa.getCommandesFournisseurs();
      await notifierNouveauxCodesBarres();
      if (!mounted) return;
      setState(() {
        livraisonsEnAttente = commandes
            .where(
              (commande) =>
                  commande['statut'] == 'EN_ATTENTE' ||
                  commande['statut'] == 'EN_LIVRAISON' ||
                  commande['statut'] == 'A_VALIDER',
            )
            .length;
        commandesFournisseursEnAttente = commandesFournisseurs
            .where(
              (commande) =>
                  commande['statut'] == 'EN_ATTENTE' ||
                  commande['statut'] == 'PARTIELLE',
            )
            .length;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de synchroniser les notifications : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  int get totalVentes {
    int s = 0;
    for (var e in ventesProduitsDuJour(Donnees.ventesJour)) {
      s += (e['total'] as num?)?.toInt() ?? 0;
    }
    return s;
  }

  int get totalDepenses {
    int s = 0;
    for (var e in depensesValideesDuJour(Donnees.depenses)) {
      s += (e['montant'] as num?)?.toInt() ?? 0;
    }
    return s;
  }

  int get totalStock {
    int s = 0;
    for (var p in Donnees.produits) {
      s = s + p.stock;
    }
    return s;
  }

  List<Produit> get ruptures {
    List<Produit> liste = [];
    for (var p in Donnees.produits) {
      if (p.stock <= 3) {
        liste.add(p);
      }
    }
    return liste;
  }

  void voirRapport() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Rapport du jour', textAlign: TextAlign.center),
          content: Text(
            'Ventes : $totalVentes FCFA\nDepenses : $totalDepenses FCFA\nRécompenses : ${recompensesValideesDuJour(Donnees.depenses)} FCFA\nSolde : ${totalVentes - totalDepenses + recompensesValideesDuJour(Donnees.depenses)} FCFA',
            textAlign: TextAlign.center,
          ),
          actions: [
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: () => Navigator.pop(context),
                style: ElevatedButton.styleFrom(
                  backgroundColor: vertC,
                  foregroundColor: Colors.white,
                ),
                child: const Text('FERMER'),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> ouvrirVentesJour() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            VentesJourPage(role: 'GESTIONNAIRE', onRapport: voirRapport),
      ),
    );
  }

  Future<void> ouvrirDepensesJour() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const DepensesJourPage(role: 'GESTIONNAIRE'),
      ),
    );
  }

  void ouvrirApprovisionnement() {
    _ouvrirApprovisionnement();
  }

  void _ouvrirApprovisionnement({Produit? produitInitial}) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ApprovisionnementPage(
          role: 'Gestionnaire',
          produitInitial: produitInitial,
        ),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  void synchroniser() {
    setState(() => synchro = true);
    () async {
      try {
        Donnees.produits = await Supa.getArticles();
        Donnees.ventesJour = await Supa.getVentes();
        Donnees.depenses = await Supa.getDepenses();
        Donnees.approvisionnements = await Supa.getApprovisionnements();
        GestionEmployes.liste = await Supa.getEmployes();
        if (!mounted) return;
        setState(() => synchro = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Donnees synchronisees !'),
            backgroundColor: Colors.green,
          ),
        );
      } catch (_) {
        if (!mounted) return;
        setState(() => synchro = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Synchronisation impossible'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }();
  }

  Future<void> ouvrirMenuGestionnaire(String entree) async {
    Navigator.of(context, rootNavigator: _dansCadre).pop();
    switch (entree) {
      case 'Tableau de bord':
        if (_dansCadre && ModalRoute.of(context)?.isCurrent == false) {
          await Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => const GestionnairePage(integreAuCadre: true),
            ),
          );
        } else if (_dashboardScrollController.hasClients) {
          await _dashboardScrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeInOut,
          );
        }
        return;
      case 'Vendre':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const VendeusePage(
              role: 'GESTIONNAIRE',
              afficherActionsCompte: false,
            ),
          ),
        );
        return;
      case 'Mes catalogues':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const BrouillonsVentePage(role: 'GESTIONNAIRE'),
          ),
        );
        return;
      case 'Articles & stock':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const ArticlesStockPage(role: 'GESTIONNAIRE'),
          ),
        );
        return;
      case 'Ventes du jour':
        await ouvrirVentesJour();
        return;
      case 'Dépenses':
        await ouvrirDepensesJour();
        return;
      case 'Approvisionner le stock':
        ouvrirApprovisionnement();
        return;
      case 'Commandes en attente':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                const CommandesFournisseurPage(role: 'GESTIONNAIRE'),
          ),
        );
        await _actualiserNotifications();
        return;
      case 'Livraisons à effectuer':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const CommandesVentePage(
              role: 'GESTIONNAIRE',
              livraisonsSeulement: true,
            ),
          ),
        );
        await _actualiserNotifications();
        return;
      case 'Réimprimer étiquette':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                const ReimpressionEtiquettesPage(role: 'GESTIONNAIRE'),
          ),
        );
        return;
      case 'Promotions':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const PromotionsPage(role: 'GESTIONNAIRE'),
          ),
        );
        return;
      case 'Publicité':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const PublicitesPage()),
        );
        return;
      default:
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              '$entree sera disponible dans une prochaine mise à jour.',
            ),
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final alertesFiltrees = filtrerArticles(ruptures, _rechercheAlertes);
    final ventesAujourdhui = ventesProduitsDuJour(Donnees.ventesJour);
    Map<String, int> parVendeur = {};
    for (var v in ventesAujourdhui) {
      String nom = v['vendeuse'];
      int total = (v['total'] as num?)?.toInt() ?? 0;
      if (parVendeur.containsKey(nom)) {
        parVendeur[nom] = parVendeur[nom]! + total;
      } else {
        parVendeur[nom] = total;
      }
    }
    return Scaffold(
      key: widget.cleCadre,
      backgroundColor: const Color(0xFFF5F6F8),
      appBar: _dansCadre
          ? null
          : AppBar(
              backgroundColor: vertC,
              foregroundColor: Colors.white,
              centerTitle: true,
              leading: Builder(
                builder: (context) => IconButton(
                  icon: const Icon(Icons.menu),
                  onPressed: () => Scaffold.of(context).openDrawer(),
                  tooltip: 'Menu Gestionnaire',
                ),
              ),
              title: const Column(
                children: [
                  Text(
                    'Gestionnaire',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
                  ),
                  Text(
                    'Boutique Divina LLC - Aujourd hui',
                    style: TextStyle(fontSize: 11, color: Colors.white70),
                  ),
                ],
              ),
              actions: [
                const AvatarProfil(),
                IconButton(
                  icon: const Icon(Icons.logout),
                  tooltip: 'Déconnexion',
                  onPressed: () => fermerSession(context),
                ),
              ],
            ),
      drawer: Drawer(
        child: SafeArea(
          top: false,
          child: ListView(
            padding: EdgeInsets.zero,
            children: [
              const DrawerHeader(
                decoration: BoxDecoration(color: vertC),
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Text(
                    'DIVINA LLC\nGESTIONNAIRE',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.dashboard),
                title: const Text('Tableau de bord'),
                onTap: () => ouvrirMenuGestionnaire('Tableau de bord'),
              ),
              Divider(),
              PopupMenuButton(
                onSelected: (value) => ouvrirMenuGestionnaire(value),
                itemBuilder: (BuildContext context) => [
                  const PopupMenuItem(
                    value: 'Vendre',
                    child: Row(
                      children: [
                        Icon(Icons.point_of_sale),
                        SizedBox(width: 8),
                        Text('Vendre'),
                      ],
                    ),
                  ),
                  if (const bool.fromEnvironment('BROUILLONS_VENTE'))
                    const PopupMenuItem(
                      value: 'Mes catalogues',
                      child: Row(
                        children: [
                          Icon(Icons.drafts_outlined),
                          SizedBox(width: 8),
                          Flexible(child: Text('Mes catalogues')),
                        ],
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'Livraisons à effectuer',
                    child: Row(
                      children: [
                        Icon(Icons.local_shipping),
                        SizedBox(width: 8),
                        Flexible(child: Text('Livraisons à effectuer')),
                      ],
                    ),
                  ),
                ],
                child: ListTile(
                  leading: const Icon(Icons.shopping_cart),
                  title: const Text('Vente'),
                  trailing: const Icon(Icons.arrow_right),
                ),
              ),
              PopupMenuButton(
                constraints: const BoxConstraints(minWidth: 240, maxWidth: 280),
                onSelected: (value) => ouvrirMenuGestionnaire(value),
                itemBuilder: (BuildContext context) => [
                  const PopupMenuItem(
                    value: 'Commandes en attente',
                    child: Row(
                      children: [
                        Icon(Icons.pending_actions),
                        SizedBox(width: 8),
                        Flexible(child: Text('Commandes en attente')),
                      ],
                    ),
                  ),
                ],
                child: ListTile(
                  leading: const Icon(Icons.shopping_bag),
                  title: const Text('Achat'),
                  trailing: const Icon(Icons.arrow_right),
                ),
              ),
              PopupMenuButton(
                constraints: const BoxConstraints(minWidth: 240, maxWidth: 280),
                onSelected: (value) => ouvrirMenuGestionnaire(value),
                itemBuilder: (BuildContext context) => [
                  const PopupMenuItem(
                    value: 'Articles & stock',
                    child: Row(
                      children: [
                        Icon(Icons.category),
                        SizedBox(width: 8),
                        Flexible(child: Text('Articles & stock')),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'Approvisionner le stock',
                    child: Row(
                      children: [
                        Icon(Icons.inventory_2),
                        SizedBox(width: 8),
                        Flexible(child: Text('Approvisionner le stock')),
                      ],
                    ),
                  ),
                ],
                child: ListTile(
                  leading: const Icon(Icons.inventory),
                  title: const Text('Stock'),
                  trailing: const Icon(Icons.arrow_right),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.local_printshop),
                title: const Text('Réimprimer étiquette'),
                onTap: () => ouvrirMenuGestionnaire('Réimprimer étiquette'),
              ),
              ListTile(
                leading: const Icon(Icons.payments),
                title: const Text('Dépenses'),
                onTap: () => ouvrirMenuGestionnaire('Dépenses'),
              ),
              Divider(),
              for (final entree in const [
                ('Promotions', Icons.local_offer),
                ('Publicité', Icons.campaign),
              ])
                ListTile(
                  leading: Icon(entree.$2),
                  title: Text(entree.$1),
                  onTap: () => ouvrirMenuGestionnaire(entree.$1),
                ),
            ],
          ),
        ),
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: SizedBox(
            width: double.infinity,
            child: SingleChildScrollView(
              controller: _dashboardScrollController,
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'AUJOURD’HUI',
                    style: TextStyle(
                      color: Color(0xFF111827),
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 900
                          ? 4
                          : constraints.maxWidth >= 560
                          ? 2
                          : 1;
                      final cardWidth =
                          (constraints.maxWidth - (columns - 1) * 12) / columns;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: cardWidth,
                            child: kpiSimple(
                              'Ventes Jour',
                              '$totalVentes FCFA',
                              '${ventesAujourdhui.length} ventes',
                              const Color(0xFF15803D),
                              Icons.account_balance_wallet_outlined,
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: kpiSimple(
                              'Dépenses Jour',
                              '$totalDepenses FCFA',
                              'Sorties validées',
                              const Color(0xFFB45309),
                              Icons.receipt_long_outlined,
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: kpiSimple(
                              'Articles en stock',
                              '$totalStock',
                              '${Donnees.produits.length} produits',
                              const Color(0xFF2563EB),
                              Icons.inventory_2_outlined,
                              onTap: () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const ArticlesStockPage(
                                    role: 'GESTIONNAIRE',
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: kpiSimple(
                              'Alertes stock',
                              '${ruptures.length}',
                              'Stock inférieur ou égal à 3',
                              const Color(0xFFB45309),
                              Icons.warning_amber_rounded,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  const Text(
                    'Actions rapides',
                    style: TextStyle(
                      color: Color(0xFF111827),
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final columns = constraints.maxWidth >= 900
                          ? 4
                          : constraints.maxWidth >= 560
                          ? 2
                          : 1;
                      final cardWidth =
                          (constraints.maxWidth - (columns - 1) * 12) / columns;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: cardWidth,
                            child: actionSimple(
                              const Color(0xFFE11D48),
                              Icons.point_of_sale_rounded,
                              'Vendre',
                              'Créer une vente client',
                              () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => const VendeusePage(
                                    role: 'GESTIONNAIRE',
                                    afficherActionsCompte: false,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: actionSimple(
                              const Color(0xFF2563EB),
                              Icons.inventory_2_outlined,
                              'Approvisionner',
                              'Ajouter du stock',
                              ouvrirApprovisionnement,
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: actionSimple(
                              const Color(0xFF475569),
                              Icons.sync_rounded,
                              'Synchroniser',
                              synchro
                                  ? 'Synchronisation…'
                                  : 'Actualiser les données',
                              synchroniser,
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: actionSimple(
                              const Color(0xFFE11D48),
                              Icons.add_shopping_cart_rounded,
                              'Nouvelle commande',
                              'Créer une commande de vente',
                              () => Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      const NouvelleCommandeVentePage(
                                        role: 'GESTIONNAIRE',
                                      ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final ventesCard = _carteDashboard(
                        title: 'Ventes par vendeur',
                        icon: Icons.groups_outlined,
                        child: parVendeur.isEmpty
                            ? const CadreListeVide('Aucune vente')
                            : ListeCinqElements(
                                elements: [
                                  for (var entry in parVendeur.entries)
                                    Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF9FAFB),
                                        borderRadius: BorderRadius.circular(12),
                                      ),
                                      child: Row(
                                        children: [
                                          CircleAvatar(
                                            radius: 18,
                                            backgroundColor: const Color(
                                              0xFFEAF8EF,
                                            ),
                                            child: Text(
                                              entry.key.isEmpty
                                                  ? '?'
                                                  : entry.key[0],
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                color: Color(0xFF15803D),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Text(
                                              entry.key,
                                              style: const TextStyle(
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            '${entry.value} FCFA',
                                            style: const TextStyle(
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                      );
                      final stockCard = _carteDashboard(
                        title: 'Alertes rupture',
                        icon: Icons.warning_amber_rounded,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextField(
                              onChanged: (valeur) =>
                                  setState(() => _rechercheAlertes = valeur),
                              decoration: InputDecoration(
                                hintText:
                                    'Rechercher un article ou un code-barres',
                                prefixIcon: const Icon(Icons.search_rounded),
                                filled: true,
                                fillColor: const Color(0xFFF9FAFB),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(
                                    color: Color(0xFFE5E7EB),
                                  ),
                                ),
                                enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(12),
                                  borderSide: const BorderSide(
                                    color: Color(0xFFE5E7EB),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 10),
                            if (alertesFiltrees.isEmpty)
                              CadreListeVide(
                                ruptures.isEmpty
                                    ? 'Aucune alerte'
                                    : 'Aucun article trouvé.',
                              ),
                            if (alertesFiltrees.isNotEmpty)
                              _listeAvecDefilement(
                                nombre: alertesFiltrees.length,
                                hauteurElement: 112,
                                construire: (context, index) {
                                  final produit = alertesFiltrees[index];
                                  return Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFFFFBEB),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: const Color(0xFFFDE68A),
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        ArticleImage(
                                          chemin: produit.imageUrl,
                                          code: produit.code,
                                          taille: 44,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                produit.nom,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13,
                                                ),
                                              ),
                                              Text(
                                                'Code : ${produit.code}',
                                                style: const TextStyle(
                                                  color: Color(0xFF6B7280),
                                                  fontSize: 11,
                                                ),
                                              ),
                                              BadgeStockArticle(
                                                stock: produit.stock,
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        TextButton(
                                          onPressed: () =>
                                              _ouvrirApprovisionnement(
                                                produitInitial: produit,
                                              ),
                                          child: const Text('Appro.'),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                          ],
                        ),
                      );
                      if (constraints.maxWidth < 800) {
                        return Column(
                          children: [
                            ventesCard,
                            const SizedBox(height: 16),
                            stockCard,
                          ],
                        );
                      }
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(child: ventesCard),
                          const SizedBox(width: 16),
                          Expanded(child: stockCard),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _listeAvecDefilement({
    required int nombre,
    required double hauteurElement,
    required Widget Function(BuildContext, int) construire,
  }) {
    final defilable = nombre > 5;
    return SizedBox(
      height: defilable ? hauteurElement * 5 : null,
      child: Scrollbar(
        thumbVisibility: defilable,
        child: ListView.builder(
          itemCount: nombre,
          shrinkWrap: !defilable,
          physics: defilable
              ? const ClampingScrollPhysics()
              : const NeverScrollableScrollPhysics(),
          itemBuilder: construire,
        ),
      ),
    );
  }

  Widget _carteDashboard({
    required String title,
    required IconData icon,
    required Widget child,
  }) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: const Color(0xFFE5E7EB)),
        borderRadius: BorderRadius.circular(14),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0A111827),
            blurRadius: 12,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, color: const Color(0xFF475569), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    color: Color(0xFF111827),
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }

  Widget kpiSimple(
    String t,
    String v,
    String s,
    Color c,
    IconData i, {
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFE5E7EB)),
            borderRadius: BorderRadius.circular(14),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A111827),
                blurRadius: 10,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(i, color: c, size: 21),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF6B7280),
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      v,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w900,
                        color: c,
                        decoration: onTap == null
                            ? null
                            : TextDecoration.underline,
                        decorationColor: c,
                      ),
                    ),
                    Text(
                      s,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF9CA3AF),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              if (onTap != null)
                const Icon(Icons.chevron_right, color: Color(0xFF9CA3AF)),
            ],
          ),
        ),
      ),
    );
  }

  Widget actionSimple(Color c, IconData i, String t, String s, VoidCallback f) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      child: InkWell(
        onTap: f,
        borderRadius: BorderRadius.circular(14),
        child: Container(
          constraints: const BoxConstraints(minHeight: 76),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFE5E7EB)),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: c.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(i, color: c, size: 21),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF111827),
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      s,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Color(0xFF6B7280),
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right, color: Color(0xFF9CA3AF)),
            ],
          ),
        ),
      ),
    );
  }
}
