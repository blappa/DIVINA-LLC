import 'dart:async';
import 'messages_erreur.dart';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:divina_shopping/app.dart';
import 'cadre_liste_vide.dart';
import 'vendeuse.dart';
import 'supabase_service.dart';
import 'approvisionnement.dart';
import 'commandes_fournisseur.dart';
import 'commandes_vente.dart';
import 'notifications_employes.dart';
import 'ventes_jour.dart';
import 'articles_stock.dart';
import 'reimpression_etiquettes.dart';
import 'publicites.dart';
import 'promotions.dart';

class GestionnairePage extends StatefulWidget {
  const GestionnairePage({super.key});
  @override
  State<GestionnairePage> createState() => _GestionnairePageState();
}

class _GestionnairePageState extends State<GestionnairePage> {
  bool synchro = false;
  int livraisonsEnAttente = 0;
  int commandesFournisseursEnAttente = 0;
  StreamSubscription<List<ConnectivityResult>>? _connectivite;
  Timer? _notificationsTimer;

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
                  commande['statut'] == 'IMPRESSION_CODE_BARRE',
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

  void ajouterDepense() => unawaited(_ajouterDepense());

  Future<void> _ajouterDepense() async {
    final saisie = await saisirNouvelleDepense(context);
    if (saisie == null) return;
    try {
      await Supa.ajouterDepense(
        saisie.libelle,
        saisie.montant,
        saisie.modeRetrait,
      );
      final depenses = await Supa.getDepenses();
      if (!mounted) return;
      setState(() => Donnees.depenses = depenses);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dépense soumise pour validation.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer la dépense : ${texteErreur(error)}',
          ),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void voirRapport() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: const Text('Rapport du jour', textAlign: TextAlign.center),
          content: Text(
            'Ventes : $totalVentes FCFA\nDepenses : $totalDepenses FCFA\nSolde : ${totalVentes - totalDepenses} FCFA',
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
    Navigator.pop(context);
    switch (entree) {
      case 'Tableau de bord':
        return;
      case 'Vendre':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const VendeusePage(role: 'GESTIONNAIRE'),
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
      case 'Dépenses du jour':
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
            builder: (_) => const CommandesVentePage(role: 'GESTIONNAIRE'),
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
    final ventesAujourdhui = ventesProduitsDuJour(Donnees.ventesJour);
    final depensesAujourdhui = depensesDuJour(Donnees.depenses);
    final toutesLesDepenses = Donnees.depenses; // Show all expenses, not just today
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
      backgroundColor: fond,
      appBar: AppBar(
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
                  const PopupMenuItem(
                    value: 'Livraisons à effectuer',
                    child: Row(
                      children: [
                        Icon(Icons.local_shipping),
                        SizedBox(width: 8),
                        Text('Livraisons à effectuer'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'Ventes du jour',
                    child: Row(
                      children: [
                        Icon(Icons.receipt_long),
                        SizedBox(width: 8),
                        Text('Ventes du jour'),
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
                onSelected: (value) => ouvrirMenuGestionnaire(value),
                itemBuilder: (BuildContext context) => [
                  const PopupMenuItem(
                    value: 'Commandes en attente',
                    child: Row(
                      children: [
                        Icon(Icons.pending_actions),
                        SizedBox(width: 8),
                        Text('Commandes en attente'),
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
                onSelected: (value) => ouvrirMenuGestionnaire(value),
                itemBuilder: (BuildContext context) => [
                  const PopupMenuItem(
                    value: 'Articles & stock',
                    child: Row(
                      children: [
                        Icon(Icons.category),
                        SizedBox(width: 8),
                        Text('Articles & stock'),
                      ],
                    ),
                  ),
                  const PopupMenuItem(
                    value: 'Approvisionner le stock',
                    child: Row(
                      children: [
                        Icon(Icons.inventory_2),
                        SizedBox(width: 8),
                        Text('Approvisionner le stock'),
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
                leading: const Icon(Icons.campaign),
                title: const Text('Publicité'),
                onTap: () => ouvrirMenuGestionnaire('Publicité'),
              ),
              ListTile(
                leading: const Icon(Icons.payments),
                title: const Text('Dépenses du jour'),
                onTap: () => ouvrirMenuGestionnaire('Dépenses du jour'),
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
      // ===== CENTRÉ ICI =====
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                const NouvelleCommandeVentePage(role: 'GESTIONNAIRE'),
          ),
        ),
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_shopping_cart),
        label: const Text('PLACER UNE COMMANDE'),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: kpiSimple(
                        'VENTES DU JOUR',
                        '$totalVentes F',
                        '${ventesAujourdhui.length} ventes',
                        vertC,
                        Icons.trending_up_rounded,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: kpiSimple(
                        'DEPENSES DU JOUR',
                        '$totalDepenses F',
                        '${depensesAujourdhui.length} depenses',
                        rougeC,
                        Icons.money_off_rounded,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: kpiSimple(
                        'ARTICLES EN STOCK',
                        '$totalStock',
                        '${Donnees.produits.length} produits',
                        bleuC,
                        Icons.inventory_2_rounded,
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) =>
                                const ArticlesStockPage(role: 'GESTIONNAIRE'),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: kpiSimple(
                        'ALERTES RUPTURE',
                        '${ruptures.length}',
                        'Stock <= 3',
                        Colors.orange.shade800,
                        Icons.warning_amber_rounded,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                const Text(
                  '3 actions rapides',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: bleuNuit,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: actionSimple(
                        bleuC,
                        Icons.qr_code_scanner_rounded,
                        'VENDRE',
                        'Scan ou manuel',
                        () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) =>
                                  const VendeusePage(role: 'GESTIONNAIRE'),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: actionSimple(
                        vertC,
                        Icons.add_box_rounded,
                        'APPRO.',
                        'Ajouter stock',
                        ouvrirApprovisionnement,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: actionSimple(
                        Colors.grey.shade700,
                        Icons.sync_rounded,
                        'SYNCHRO.',
                        synchro ? 'En cours...' : 'Envoyer',
                        synchroniser,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                const Text(
                  'Ventes par vendeur',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: bleuNuit,
                  ),
                ),
                const SizedBox(height: 8),
                if (parVendeur.isEmpty) const CadreListeVide('Aucune vente'),
                for (var entry in parVendeur.entries)
                  Container(
                    margin: const EdgeInsets.only(bottom: 10),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: vertC.withValues(alpha: 0.12),
                          child: Text(
                            entry.key[0],
                            style: const TextStyle(
                              fontWeight: FontWeight.w900,
                              color: vertC,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            entry.key,
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                        Text(
                          '${entry.value} FCFA',
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: 16),
                const Text(
                  'Alertes rupture',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    color: bleuNuit,
                  ),
                ),
                const SizedBox(height: 8),
                if (ruptures.isEmpty) const CadreListeVide('Aucune alerte'),
                if (ruptures.isNotEmpty)
                  _listeAvecDefilement(
                    nombre: ruptures.length,
                    hauteurElement: 68,
                    construire: (context, index) {
                      final produit = ruptures[index];
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.orange.shade50,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.warning_rounded,
                              color: Colors.orange,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '${produit.nom} - Stock : ${produit.stock} - Code ${produit.code}',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => _ouvrirApprovisionnement(
                                produitInitial: produit,
                              ),
                              child: const Text('APPRO.'),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 16),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'Depenses du jour',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: bleuNuit,
                      ),
                    ),
                    const SizedBox(width: 10),
                    TextButton.icon(
                      onPressed: ajouterDepense,
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('AJOUTER'),
                      style: TextButton.styleFrom(foregroundColor: vertC),
                    ),
                  ],
                ),
                if (depensesAujourdhui.isEmpty)
                  const CadreListeVide('Aucune dépense.')
                else
                  _listeDepensesGroupeesParDate(toutesLesDepenses),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _listeDepensesGroupeesParDate(
    List<Map<String, dynamic>> depenses,
  ) {
    final groupees = depensesGroupeesParDate(depenses);
    final dates = groupees.keys.toList()..sort((a, b) => b.compareTo(a));
    
    final widgets = <Widget>[];
    for (final date in dates) {
      final listeJour = groupees[date]!;
      final totalJour = listeJour.fold<int>(
        0,
        (somme, dep) => somme + ((dep['montant'] as num?)?.toInt() ?? 0),
      );
      
      // Afficher la date et le total pour ce jour
      widgets.add(
        Container(
          margin: const EdgeInsets.only(top: 12, bottom: 8),
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(8),
            border: Border(
              top: BorderSide(color: Colors.grey.shade300, width: 2),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                date,
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                ),
              ),
              Text(
                'Total: $totalJour F',
                style: const TextStyle(
                  fontWeight: FontWeight.w900,
                  color: rougeC,
                ),
              ),
            ],
          ),
        ),
      );
      
      // Afficher les dépenses de ce jour
      for (final depense in listeJour) {
        widgets.add(
          Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        depense['libelle']?.toString() ?? 'Dépense',
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        libelleStatutDepense(
                          depense['statut_validation'],
                        ),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Text(
                  '-${depense['montant']} F',
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: rougeC,
                  ),
                ),
              ],
            ),
          ),
        );
      }
    }
    
    return _listeAvecDefilement(
      nombre: widgets.length,
      hauteurElement: 72,
      construire: (context, index) => widgets[index],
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
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(i, color: c, size: 16),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      t,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                v,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w900,
                  color: c,
                  decoration: onTap == null ? null : TextDecoration.underline,
                  decorationColor: c,
                ),
              ),
              Text(
                s,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 11, color: Colors.grey),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget actionSimple(Color c, IconData i, String t, String s, VoidCallback f) {
    return InkWell(
      onTap: f,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 16),
        decoration: BoxDecoration(
          color: c,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(i, color: Colors.white, size: 26),
            const SizedBox(height: 4),
            Text(
              t,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: 12,
              ),
            ),
            Text(
              s,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }
}
