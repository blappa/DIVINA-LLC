import 'dart:async';
import 'messages_erreur.dart';
import 'cadre_navigation.dart';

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
import 'immobilier.dart';
import 'communication.dart';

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

class _GestionnairePageState extends State<GestionnairePage>
    with WidgetsBindingObserver {
  bool get _dansCadre => widget.integreAuCadre || widget.cleCadre != null;
  bool synchro = false;
  bool enLigne = true;
  String derniereSynchro = '—';
  String _rechercheAlertes = '';
  int livraisonsEnAttente = 0;
  int commandesFournisseursEnAttente = 0;
  bool _immobilierDisponible = false;
  bool _verificationAccesImmobilierConfirmee = false;
  int _reponsesImmobilierSansAcces = 0;
  bool _verificationAccesImmobilierEnCours = false;
  List<Map<String, dynamic>> _ventesGroupe = [];
  List<Map<String, dynamic>> _depensesGroupe = [];
  bool _chargementIndicateurs = true;
  bool _indicateursEnCours = false;
  String? _erreurIndicateurs;
  StreamSubscription<List<ConnectivityResult>>? _connectivite;
  Timer? _notificationsTimer;
  final ScrollController _dashboardScrollController = ScrollController();
  final TextEditingController _controleurRechercheAlertes =
      TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_actualiserNotifications());
    unawaited(_verifierAccesImmobilier());
    unawaited(_actualiserEtatConnexion());
    unawaited(_chargerIndicateurs());
    _notificationsTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(verifierNotificationsTelephone());
      unawaited(_chargerIndicateurs());
      unawaited(_verifierAccesImmobilier());
    });
    _connectivite = Connectivity().onConnectivityChanged.listen((resultats) {
      final disponible = resultats.any(
        (resultat) => resultat != ConnectivityResult.none,
      );
      if (mounted && enLigne != disponible) {
        setState(() => enLigne = disponible);
      }
      if (resultats.any((resultat) => resultat != ConnectivityResult.none)) {
        unawaited(_actualiserNotifications());
        unawaited(_chargerIndicateurs());
        unawaited(_verifierAccesImmobilier());
      }
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_verifierAccesImmobilier());
    }
  }

  Future<void> _verifierAccesImmobilier() async {
    if (_verificationAccesImmobilierEnCours) return;
    _verificationAccesImmobilierEnCours = true;
    try {
      final proprietaires = await Supa.getImmobilierProprietairesAccessibles();
      if (!mounted) return;
      final disponible = proprietaires.isNotEmpty;
      if (disponible) {
        _reponsesImmobilierSansAcces = 0;
      } else {
        _reponsesImmobilierSansAcces++;
      }
      final accesConfirme = disponible || _reponsesImmobilierSansAcces >= 2;
      if (!accesConfirme) return;
      if (_immobilierDisponible != disponible ||
          !_verificationAccesImmobilierConfirmee) {
        final retirerAcces = _immobilierDisponible && !disponible;
        setState(() {
          _immobilierDisponible = disponible;
          _verificationAccesImmobilierConfirmee = true;
        });
        CadreNavigation.actualiserMenu(context);
        if (retirerAcces) {
          final navigation = Navigator.of(context);
          if (navigation.canPop()) {
            navigation.popUntil((route) => route.isFirst);
          }
        }
      }
    } catch (_) {
      // Garder le dernier état confirmé et réessayer au prochain cycle.
    } finally {
      _verificationAccesImmobilierEnCours = false;
    }
  }

  Widget _titreSectionMenu(String libelle) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
    child: Row(
      children: [
        Expanded(child: Divider(color: Colors.grey.shade400)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 9),
          child: Text(
            libelle,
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
  );

  Widget _blocNavigationImmobilier() {
    if (!_immobilierDisponible && _verificationAccesImmobilierConfirmee) {
      return const SizedBox.shrink();
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _titreSectionMenu('IMMOBILIER'),
        for (final (libelle, icone) in sectionsNavigationImmobilierPourRole(
          'GESTIONNAIRE',
        ))
          ListTile(
            leading: Icon(icone),
            title: Text(libelle),
            onTap: () => unawaited(ouvrirMenuGestionnaire(libelle)),
          ),
      ],
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_connectivite?.cancel());
    _notificationsTimer?.cancel();
    _dashboardScrollController.dispose();
    _controleurRechercheAlertes.dispose();
    super.dispose();
  }

  Future<void> _actualiserEtatConnexion() async {
    try {
      final resultats = await Connectivity().checkConnectivity();
      if (!mounted) return;
      setState(
        () => enLigne = resultats.any(
          (resultat) => resultat != ConnectivityResult.none,
        ),
      );
    } catch (_) {}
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

  Future<void> _chargerIndicateurs() async {
    if (_indicateursEnCours) return;
    _indicateursEnCours = true;
    try {
      final donnees = await Supa.getDashboardGestionnaireGroupe();
      if (!mounted) return;
      setState(() {
        _ventesGroupe = donnees.ventes;
        _depensesGroupe = donnees.depenses;
        _erreurIndicateurs = null;
        _chargementIndicateurs = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _ventesGroupe = [];
        _depensesGroupe = [];
        _erreurIndicateurs = texteErreur(error);
        _chargementIndicateurs = false;
      });
    } finally {
      _indicateursEnCours = false;
    }
  }

  int get totalVentes {
    int s = 0;
    for (var e in _ventesGroupe) {
      s += (e['total'] as num).toInt();
    }
    return s;
  }

  int get totalDepenses {
    int s = 0;
    for (var e in _depensesGroupe) {
      s += (e['montant'] as num).toInt();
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
    if (_chargementIndicateurs || _erreurIndicateurs != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _erreurIndicateurs == null
                ? 'Chargement des indicateurs du groupe.'
                : 'Indicateurs du groupe indisponibles : $_erreurIndicateurs',
          ),
        ),
      );
      return;
    }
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
    if (mounted) await _chargerIndicateurs();
  }

  Future<void> ouvrirDepensesJour() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const DepensesJourPage(role: 'GESTIONNAIRE'),
      ),
    );
    if (mounted) await _chargerIndicateurs();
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
          fermerPageApresSaisieInitiale: produitInitial != null,
        ),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  Future<void> _scannerAlerteRupture() async {
    final produit = await scannerArticleCatalogue(context, Donnees.produits);
    if (produit == null || !mounted) return;
    setState(() {
      _rechercheAlertes = produit.code;
      _controleurRechercheAlertes.text = produit.code;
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
        await _actualiserNotifications();
        await _chargerIndicateurs();
        if (_erreurIndicateurs != null) {
          throw StateError(_erreurIndicateurs!);
        }
        if (!mounted) return;
        setState(() {
          synchro = false;
          enLigne = true;
          derniereSynchro = 'Maintenant';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Donnees synchronisees !'),
            backgroundColor: Colors.green,
          ),
        );
      } catch (_) {
        if (!mounted) return;
        setState(() {
          synchro = false;
          enLigne = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Synchronisation impossible'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }();
  }

  Future<void> ouvrirMenuGestionnaire(
    String entree, {
    bool depuisMenu = true,
  }) async {
    if (depuisMenu) {
      CadreNavigation.fermerMenu(context, dansCadre: _dansCadre);
    }
    switch (entree) {
      case 'Tableau de bord':
      case 'Tableau de bord commerce':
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
        if (mounted) await _chargerIndicateurs();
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
      case 'Annonce':
      case 'Notification':
      case 'Autre':
      case 'Annonce et Notification':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => CommunicationPage(
              role: 'GESTIONNAIRE',
              categorie: categorieMenuCommunication(entree) ?? 'ANNONCE',
            ),
          ),
        );
        return;
      case 'Immobilier':
      case 'Tableau de bord immobilier':
      case 'Immeubles et logements':
      case 'Locataires':
      case 'Dépenses et charges':
      case 'Dépenses immobilières':
      case 'Statistiques immobilières':
        await Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => ImmobilierPage(
              role: 'GESTIONNAIRE',
              section: entree == 'Immobilier'
                  ? 'Tableau de bord immobilier'
                  : entree,
            ),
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
    final ventesAujourdhui = _ventesGroupe;
    final maintenant = DateTime.now();
    final dateDashboard =
        '${maintenant.day.toString().padLeft(2, '0')}/${maintenant.month.toString().padLeft(2, '0')}/${maintenant.year}';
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
              title: const BandeauRole('GESTIONNAIRE'),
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
              _titreSectionMenu('COMMERCE'),
              ListTile(
                leading: const Icon(Icons.dashboard),
                title: const Text('Tableau de bord commerce'),
                onTap: () => ouvrirMenuGestionnaire('Tableau de bord commerce'),
              ),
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
              if (_immobilierDisponible ||
                  !_verificationAccesImmobilierConfirmee)
                _blocNavigationImmobilier(),
              MenuCommunication(
                onSelected: (entree) =>
                    unawaited(ouvrirMenuGestionnaire(entree)),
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
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: enLigne
                          ? const Color(0xFFEAF8EF)
                          : const Color(0xFFFEF2F2),
                      border: Border.all(
                        color: enLigne
                            ? const Color(0xFFB7E4C7)
                            : const Color(0xFFFECACA),
                      ),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(
                            color: enLigne
                                ? const Color(0xFF16A34A)
                                : const Color(0xFFDC2626),
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                enLigne ? 'EN LIGNE' : 'HORS LIGNE',
                                style: TextStyle(
                                  color: enLigne
                                      ? const Color(0xFF166534)
                                      : const Color(0xFF991B1B),
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              Text(
                                'Dernière synchro : $derniereSynchro',
                                style: const TextStyle(
                                  color: Color(0xFF4B5563),
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.icon(
                          onPressed: synchro ? null : synchroniser,
                          style: FilledButton.styleFrom(
                            backgroundColor: const Color(0xFF334155),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            textStyle: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          icon: const Icon(Icons.refresh, size: 15),
                          label: Text(synchro ? 'EN COURS...' : 'SYNCHRONISER'),
                        ),
                      ],
                    ),
                  ),
                  if (commandesFournisseursEnAttente > 0) ...[
                    const SizedBox(height: 12),
                    const CommandesFournisseursEnAttenteBanniere(
                      role: 'GESTIONNAIRE',
                      compact: true,
                    ),
                  ],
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
                      final columns = constraints.maxWidth >= 600 ? 3 : 1;
                      final cardWidth =
                          (constraints.maxWidth - (columns - 1) * 12) / columns;
                      return Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        children: [
                          SizedBox(
                            width: constraints.maxWidth,
                            child: FilledButton(
                              style: FilledButton.styleFrom(
                                backgroundColor: vertC,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 18,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(16),
                                ),
                              ),
                              onPressed: () async {
                                await Navigator.push<bool>(
                                  context,
                                  MaterialPageRoute(
                                    builder: (_) =>
                                        const NouvelleCommandeVentePage(
                                          role: 'GESTIONNAIRE',
                                        ),
                                  ),
                                );
                                if (mounted) await _actualiserNotifications();
                              },
                              child: const Row(
                                children: [
                                  Icon(
                                    Icons.add_shopping_cart_rounded,
                                    size: 28,
                                  ),
                                  SizedBox(width: 14),
                                  Expanded(
                                    child: Text(
                                      'Créer une commande',
                                      style: TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  Icon(Icons.arrow_forward_rounded),
                                ],
                              ),
                            ),
                          ),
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
                              const Color(0xFF7C3AED),
                              Icons.local_offer_outlined,
                              'Promotions',
                              'Consulter les promotions',
                              () => ouvrirMenuGestionnaire(
                                'Promotions',
                                depuisMenu: false,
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
                      const title = Text(
                        'AUJOURD’HUI',
                        style: TextStyle(
                          color: Color(0xFF111827),
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      );
                      final date = Text(
                        dateDashboard,
                        style: const TextStyle(
                          color: Color(0xFF6B7280),
                          fontSize: 13,
                        ),
                      );
                      if (constraints.maxWidth < 420) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            title,
                            Align(
                              alignment: Alignment.centerRight,
                              child: date,
                            ),
                          ],
                        );
                      }
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [title, date],
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      const columns = 2;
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
                              _chargementIndicateurs ||
                                      _erreurIndicateurs != null
                                  ? '—'
                                  : '$totalVentes FCFA',
                              _erreurIndicateurs != null
                                  ? 'Indisponible'
                                  : _chargementIndicateurs
                                  ? 'Chargement'
                                  : '${ventesAujourdhui.length} ventes',
                              const Color(0xFF15803D),
                              Icons.account_balance_wallet_outlined,
                            ),
                          ),
                          SizedBox(
                            width: cardWidth,
                            child: kpiSimple(
                              'Dépenses Jour',
                              _chargementIndicateurs ||
                                      _erreurIndicateurs != null
                                  ? '—'
                                  : '$totalDepenses FCFA',
                              _erreurIndicateurs != null
                                  ? 'Indisponible'
                                  : 'Sorties validées',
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
                  Builder(
                    builder: (context) {
                      final ventesCard = _carteDashboard(
                        title: 'Ventes par vendeur',
                        icon: Icons.groups_outlined,
                        child: _erreurIndicateurs != null
                            ? Text(
                                'Indicateurs indisponibles : $_erreurIndicateurs',
                              )
                            : _chargementIndicateurs
                            ? const Center(child: CircularProgressIndicator())
                            : parVendeur.isEmpty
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
                              controller: _controleurRechercheAlertes,
                              onChanged: (valeur) =>
                                  setState(() => _rechercheAlertes = valeur),
                              decoration: InputDecoration(
                                hintText:
                                    'Rechercher un article ou un code-barres',
                                prefixIcon: const Icon(Icons.search_rounded),
                                suffixIcon: scannerCodeBarresDisponible
                                    ? IconButton(
                                        tooltip: 'Scanner un code-barres',
                                        onPressed: _scannerAlerteRupture,
                                        icon: const Icon(Icons.qr_code_scanner),
                                      )
                                    : null,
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
                                              Text(
                                                'Vente : ${produit.prixVente} FCFA',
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
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          ventesCard,
                          const SizedBox(height: 16),
                          stockCard,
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
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border.all(color: const Color(0xFFE5E7EB)),
            borderRadius: BorderRadius.circular(16),
            boxShadow: const [
              BoxShadow(
                color: Color(0x0A111827),
                blurRadius: 10,
                offset: Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: c.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Icon(i, color: c, size: 23),
                  ),
                  const Spacer(),
                  if (onTap != null)
                    const Icon(Icons.chevron_right, color: Color(0xFF9CA3AF)),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                t,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xFF374151),
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                v,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.w900,
                  color: c,
                  decoration: onTap == null ? null : TextDecoration.underline,
                  decorationColor: c,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                s,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Color(0xFF6B7280), fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget actionSimple(
    Color couleur,
    IconData icone,
    String titre,
    String description,
    VoidCallback ouvrir,
  ) {
    return Material(
      color: Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFFE5E7EB)),
      ),
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: ouvrir,
        leading: CircleAvatar(
          backgroundColor: couleur.withValues(alpha: 0.1),
          child: Icon(icone, color: couleur, size: 22),
        ),
        title: Text(
          titre,
          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        subtitle: Text(description, style: const TextStyle(fontSize: 12)),
      ),
    );
  }
}
