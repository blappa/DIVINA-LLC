import 'dart:async';
import 'messages_erreur.dart';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:divina_shopping/app.dart';
import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'commandes_vente.dart';
import 'suivi_ventes_jour.dart';
import 'notifications_employes.dart';
import 'reimpression_etiquettes.dart';
import 'supabase_service.dart';
import 'ventes_jour.dart';

const _brouillonsActifs = bool.fromEnvironment('BROUILLONS_VENTE');

class VendeusePage extends StatefulWidget {
  const VendeusePage({super.key, this.role = 'VENDEUR', this.ouvrirScanner});
  final String role;
  final Future<String?> Function(BuildContext)? ouvrirScanner;
  @override
  State<VendeusePage> createState() => _VendeusePageState();
}

class _VendeusePageState extends State<VendeusePage> {
  bool modeScanner = true;
  String recherche = '';
  List<Map<String, dynamic>> panier = [];
  int onglet = 0;
  List<Map<String, dynamic>> mesVentes = [];
  List<Map<String, dynamic>> mesCommandes = [];
  bool chargementMesVentes = false;
  String? erreurMesVentes;
  int _generationChargementVentes = 0;
  int livraisonsEnAttente = 0;
  int etiquettesEnAttente = 0;
  Future<int>? _nombreBrouillons;
  StreamSubscription<List<ConnectivityResult>>? _connectivite;
  Timer? _notificationsTimer;
  final ScrollController _produitsScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(_actualiserProfil());
    unawaited(chargerMesVentes());
    if (_brouillonsActifs) {
      _nombreBrouillons = Future.sync(Supa.compterBrouillonsVente);
    }
    _notificationsTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      unawaited(verifierNotificationsTelephone());
      if (_brouillonsActifs) _actualiserBrouillons();
    });
    _connectivite = Connectivity().onConnectivityChanged.listen((resultats) {
      if (resultats.any((resultat) => resultat != ConnectivityResult.none)) {
        unawaited(_actualiserProfil());
      }
    });
  }

  @override
  void dispose() {
    unawaited(_connectivite?.cancel());
    _notificationsTimer?.cancel();
    _produitsScrollController.dispose();
    super.dispose();
  }

  Future<void> _actualiserProfil() async {
    try {
      final commandes = await Supa.getCommandesVente();
      await notifierNouveauxCodesBarres();
      final notifications = await Supa.getNotificationsEmploye();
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
        etiquettesEnAttente = notifications
            .where((notification) => notification['imprime_le'] == null)
            .length;
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de synchroniser le profil : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _ouvrirLivraisons() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const CommandesVentePage(role: 'VENDEUR'),
      ),
    );
    await _actualiserProfil();
  }

  void _actualiserBrouillons() {
    setState(() {
      _nombreBrouillons = Future.sync(Supa.compterBrouillonsVente);
    });
  }

  Future<void> _ouvrirBrouillons() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => BrouillonsVentePage(role: widget.role)),
    );
    if (mounted) _actualiserBrouillons();
  }

  Future<void> _nouvelleCommande() async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NouvelleCommandeVentePage(role: widget.role),
      ),
    );
    if (mounted && _brouillonsActifs) _actualiserBrouillons();
  }

  Future<void> _ouvrirEtiquettes() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const NotificationsEmployePage(role: 'VENDEUR'),
      ),
    );
    await _actualiserProfil();
  }

  List<Produit> get resultats {
    if (recherche.isEmpty) return Donnees.produits;
    List<Produit> liste = [];
    for (var p in Donnees.produits) {
      if (p.nom.toLowerCase().contains(recherche.toLowerCase()) ||
          p.code.contains(recherche))
        liste.add(p);
    }
    return liste;
  }

  int get total {
    int s = 0;
    for (var e in panier) {
      s = s + (e['produit'] as Produit).prixVente * (e['qte'] as int);
    }
    return s;
  }

  int get nombreArticles =>
      panier.fold(0, (nombre, ligne) => nombre + (ligne['qte'] as int));

  int get totalMesVentesDuJour =>
      totalVentesConfirmeesDuJour(mesCommandes, DateTime.now());

  Future<void> chargerMesVentes() async {
    final generation = ++_generationChargementVentes;
    setState(() {
      chargementMesVentes = true;
      erreurMesVentes = null;
    });
    try {
      final ventes = await Supa.getMesVentesDuJour();
      final now = DateTime.now();
      final commandes = await Supa.getCommandesVentesJour(
        DateTime(now.year, now.month, now.day),
        DateTime(now.year, now.month, now.day + 1),
      );
      if (!mounted || generation != _generationChargementVentes) return;
      setState(() {
        mesVentes = ventes;
        mesCommandes = commandes;
        chargementMesVentes = false;
      });
    } catch (error) {
      if (!mounted || generation != _generationChargementVentes) return;
      setState(() {
        erreurMesVentes = texteErreur(error);
        chargementMesVentes = false;
      });
    }
  }

  Future<void> _ouvrirMaCommande(Map<String, dynamic> commande) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            DetailCommandeVentePage(commande: commande, role: widget.role),
      ),
    );
    if (mounted) await chargerMesVentes();
  }

  bool _estDansPanier(Produit produit) =>
      panier.any((ligne) => (ligne['produit'] as Produit).code == produit.code);

  bool ajouterAuPanier(Produit produit) {
    if (_estDansPanier(produit)) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              '${produit.nom} est déjà dans le panier. '
              'Ouvrez le panier pour modifier la quantité.',
            ),
          ),
        );
      return false;
    }
    setState(() => panier.add({'produit': produit, 'qte': 1}));
    return true;
  }

  bool ajouterParCode(String code) {
    Produit? trouve;
    for (var p in Donnees.produits) {
      if (p.code == code.trim()) trouve = p;
    }
    if (trouve != null) {
      final produit = trouve;
      final index = panier.indexWhere(
        (ligne) => (ligne['produit'] as Produit).code == produit.code,
      );
      if (index >= 0) {
        setState(
          () => panier[index]['qte'] = (panier[index]['qte'] as int) + 1,
        );
      } else {
        ajouterAuPanier(produit);
      }
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              index >= 0
                  ? 'Quantité de ${produit.nom} augmentée dans le panier'
                  : '${produit.nom} ajouté au panier',
            ),
            backgroundColor: vertC,
          ),
        );
      return true;
    } else {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Produit introuvable', textAlign: TextAlign.center),
          content: Text('Code : $code', textAlign: TextAlign.center),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return false;
    }
  }

  Future<void> ouvrirScanner() async {
    final code =
        await (widget.ouvrirScanner?.call(context) ??
            Navigator.push<String>(
              context,
              MaterialPageRoute(builder: (context) => const ScannerPage()),
            ));
    if (code == null || !mounted) return;
    ajouterParCode(code);
  }

  Future<void> _scannerDepuisRecherche() async {
    final code =
        await (widget.ouvrirScanner?.call(context) ??
            Navigator.push<String>(
              context,
              MaterialPageRoute(builder: (context) => const ScannerPage()),
            ));
    if (code == null || !mounted) return;
    if (ajouterParCode(code)) {
      setState(() {
        modeScanner = false;
        onglet = 0;
      });
    }
  }

  Future<void> envoyerCommande() async {
    if (panier.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Panier vide !')));
      return;
    }
    final creee = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NouvelleCommandeVentePage(
          role: widget.role,
          quantitesInitiales: {
            for (final ligne in panier)
              (ligne['produit'] as Produit).code: ligne['qte'] as int,
          },
        ),
      ),
    );
    if (creee == true && mounted) setState(() => panier.clear());
  }

  Future<void> ouvrirPanier() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, setPanierState) {
          void modifierPanier(VoidCallback modification) {
            setState(modification);
            setPanierState(() {});
          }

          return SizedBox(
            height: MediaQuery.sizeOf(context).height * 0.85,
            child: SafeArea(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 700),
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Mon panier',
                                style: TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w900,
                                  color: bleuNuit,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Fermer le panier',
                              onPressed: () => Navigator.pop(sheetContext),
                              icon: const Icon(Icons.close),
                            ),
                          ],
                        ),
                        Expanded(
                          child: panier.isEmpty
                              ? const Align(
                                  alignment: Alignment.topCenter,
                                  child: CadreListeVide(
                                    'Votre panier est vide.',
                                  ),
                                )
                              : ListView.builder(
                                  key: const ValueKey('panier-vente'),
                                  itemCount: panier.length,
                                  itemBuilder: (context, i) {
                                    final produit =
                                        panier[i]['produit'] as Produit;
                                    final qte = panier[i]['qte'] as int;
                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 8),
                                      padding: const EdgeInsets.all(12),
                                      decoration: BoxDecoration(
                                        color: fond,
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.stretch,
                                        children: [
                                          Row(
                                            children: [
                                              ArticleImage(
                                                chemin: produit.imageUrl,
                                                code: produit.code,
                                                taille: 48,
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      '${produit.nom} x$qte',
                                                    ),
                                                    Text(
                                                      'Code-barres : ${produit.code}',
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        color: Colors.grey,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Flexible(
                                                child: Text(
                                                  '${produit.prixVente * qte} F',
                                                  textAlign: TextAlign.end,
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w900,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                          Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.end,
                                            children: [
                                              IconButton(
                                                tooltip: 'Retirer une unité',
                                                icon: const Icon(
                                                  Icons.remove_circle_outline,
                                                ),
                                                onPressed: () =>
                                                    modifierPanier(() {
                                                      if (qte == 1) {
                                                        panier.removeAt(i);
                                                      } else {
                                                        panier[i]['qte'] =
                                                            qte - 1;
                                                      }
                                                    }),
                                              ),
                                              IconButton(
                                                tooltip: 'Ajouter une unité',
                                                icon: const Icon(
                                                  Icons.add_circle_outline,
                                                ),
                                                onPressed: () => modifierPanier(
                                                  () => panier[i]['qte'] =
                                                      qte + 1,
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: 'Supprimer l’article',
                                                icon: const Icon(
                                                  Icons.close,
                                                  size: 18,
                                                ),
                                                onPressed: () => modifierPanier(
                                                  () => panier.removeAt(i),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                        ),
                        Text(
                          'TOTAL : $total FCFA',
                          style: const TextStyle(
                            color: bleuNuit,
                            fontSize: 20,
                            fontWeight: FontWeight.w900,
                          ),
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          widget.role == 'PROPRIETAIRE'
                              ? 'La vente sera préparée comme une commande de livraison.'
                              : 'La vente sera proposée pour livraison ou soumise au propriétaire selon vos autorisations.',
                          textAlign: TextAlign.center,
                        ),
                        const SizedBox(height: 10),
                        SizedBox(
                          width: double.infinity,
                          height: 56,
                          child: ElevatedButton(
                            onPressed: panier.isEmpty
                                ? null
                                : () async {
                                    await envoyerCommande();
                                    if (sheetContext.mounted) {
                                      setPanierState(() {});
                                    }
                                  },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: vertC,
                              foregroundColor: Colors.white,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(16),
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'VALIDER LA VENTE - $total FCFA',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final produits = resultats;
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: Text(
          const ['Vendre', 'Recherche', 'Mes ventes', 'Menu'][onglet],
          style: const TextStyle(fontWeight: FontWeight.w900),
        ),
        actions: [
          if (onglet == 0)
            IconButton(
              tooltip: 'Ouvrir le panier',
              onPressed: ouvrirPanier,
              icon: Badge(
                isLabelVisible: panier.isNotEmpty,
                label: Text('$nombreArticles'),
                child: const Icon(Icons.shopping_cart_outlined),
              ),
            ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Déconnexion',
            onPressed: () => fermerSession(context),
          ),
        ],
      ),
      body: IndexedStack(
        index: onglet,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1100),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: LayoutBuilder(
                  builder: (context, constraints) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: constraints.maxHeight * 0.65,
                        ),
                        child: SingleChildScrollView(
                          primary: false,
                          child: Column(
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: modeBouton(
                                      'SCANNER',
                                      'Camera',
                                      Icons.qr_code_scanner_rounded,
                                      modeScanner,
                                      () => setState(() => modeScanner = true),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: modeBouton(
                                      'MANUEL',
                                      'Code ou nom',
                                      Icons.keyboard_alt_rounded,
                                      !modeScanner,
                                      () => setState(() => modeScanner = false),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              if (modeScanner)
                                InkWell(
                                  onTap: ouvrirScanner,
                                  child: Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 22,
                                    ),
                                    decoration: BoxDecoration(
                                      gradient: const LinearGradient(
                                        colors: [bleuNuit, Color(0xFF1E4A9A)],
                                      ),
                                      borderRadius: BorderRadius.circular(20),
                                    ),
                                    child: const Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        Icon(
                                          Icons.qr_code_scanner_rounded,
                                          color: Colors.white,
                                          size: 42,
                                        ),
                                        Text(
                                          'SCANNER L ARTICLE',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w900,
                                            fontSize: 16,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              else
                                TextField(
                                  onChanged: (v) =>
                                      setState(() => recherche = v),
                                  decoration: InputDecoration(
                                    hintText: 'Rechercher : 001, Dentelle...',
                                    prefixIcon: const Icon(
                                      Icons.search_rounded,
                                    ),
                                    filled: true,
                                    fillColor: Colors.white,
                                    border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(16),
                                      borderSide: BorderSide.none,
                                    ),
                                  ),
                                ),
                              const SizedBox(height: 20),
                              const Text(
                                'Produits disponibles',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w900,
                                  color: bleuNuit,
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: produits.isEmpty
                            ? const Align(
                                alignment: Alignment.topCenter,
                                child: CadreListeVide('Aucun article trouvé.'),
                              )
                            : Scrollbar(
                                controller: _produitsScrollController,
                                thumbVisibility: true,
                                child: ListView.builder(
                                  key: const ValueKey('liste-articles-vente'),
                                  controller: _produitsScrollController,
                                  padding: EdgeInsets.zero,
                                  itemCount: produits.length,
                                  itemBuilder: (context, index) {
                                    final p = produits[index];
                                    final dansPanier = _estDansPanier(p);
                                    return Container(
                                      margin: const EdgeInsets.only(bottom: 10),
                                      padding: const EdgeInsets.all(14),
                                      decoration: BoxDecoration(
                                        color: Colors.white,
                                        borderRadius: BorderRadius.circular(16),
                                      ),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              ArticleImage(
                                                chemin: p.imageUrl,
                                                code: p.code,
                                              ),
                                              const SizedBox(width: 10),
                                              Expanded(
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      p.nom,
                                                      style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.bold,
                                                      ),
                                                    ),
                                                    Text(
                                                      'Code ${p.code} - Stock : ${p.stock}',
                                                      style: const TextStyle(
                                                        fontSize: 12,
                                                        color: Colors.grey,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                          Wrap(
                                            alignment:
                                                WrapAlignment.spaceBetween,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              Text(
                                                '${p.prixVente} F',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w900,
                                                  color: bleuNuit,
                                                ),
                                              ),
                                              TextButton.icon(
                                                onPressed: () =>
                                                    ajouterAuPanier(p),
                                                style: dansPanier
                                                    ? TextButton.styleFrom(
                                                        foregroundColor:
                                                            Colors.grey,
                                                      )
                                                    : null,
                                                icon: Icon(
                                                  dansPanier
                                                      ? Icons.shopping_cart
                                                      : Icons.add_shopping_cart,
                                                ),
                                                label: Text(
                                                  dansPanier
                                                      ? 'Déjà dans le panier'
                                                      : 'Ajouter au panier',
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          _buildRecherche(),
          _buildMesVentes(),
          _buildProfil(),
        ],
      ),
      floatingActionButton: onglet == 3
          ? FloatingActionButton.extended(
              onPressed: _nouvelleCommande,
              backgroundColor: rougeC,
              foregroundColor: Colors.white,
              icon: const Icon(Icons.add_shopping_cart),
              label: const Text('PLACER UNE COMMANDE'),
            )
          : null,
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: onglet,
        selectedItemColor: bleuC,
        unselectedItemColor: Colors.grey,
        onTap: (index) {
          setState(() => onglet = index);
          if (index == 2) unawaited(chargerMesVentes());
          if (index == 3 && _brouillonsActifs) _actualiserBrouillons();
        },
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.point_of_sale),
            label: 'Vendre',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.search), label: 'Recherche'),
          BottomNavigationBarItem(
            icon: Icon(Icons.receipt_long),
            label: 'Mes ventes',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.menu), label: 'Menu'),
        ],
      ),
    );
  }

  Widget _buildRecherche() => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 700),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    onChanged: (value) => setState(() => recherche = value),
                    decoration: InputDecoration(
                      hintText: 'Rechercher par code ou nom',
                      prefixIcon: const Icon(Icons.search),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(16),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                IconButton.filled(
                  onPressed: _scannerDepuisRecherche,
                  tooltip: 'Scanner un code-barres',
                  style: IconButton.styleFrom(
                    backgroundColor: bleuNuit,
                    foregroundColor: Colors.white,
                    minimumSize: const Size(52, 52),
                  ),
                  icon: const Icon(Icons.qr_code_scanner_rounded),
                ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                if (resultats.isEmpty)
                  const CadreListeVide('Aucun article trouvé.'),
                for (final produit in resultats)
                  ListTile(
                    tileColor: Colors.white,
                    title: Text(produit.nom),
                    subtitle: Text(
                      'Code ${produit.code} · ${produit.stock} en stock'
                      '${_estDansPanier(produit) ? ' · Déjà dans le panier' : ''}',
                    ),
                    trailing: Text('${produit.prixVente} FCFA'),
                    onTap: () {
                      ajouterAuPanier(produit);
                      setState(() {
                        modeScanner = false;
                        onglet = 0;
                      });
                    },
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildMesVentes() => SuiviVentesJour(
    ventes: mesVentes,
    commandes: mesCommandes,
    maintenant: DateTime.now(),
    chargement: chargementMesVentes,
    erreur: erreurMesVentes,
    actualiser: chargerMesVentes,
    ouvrirCommande: _ouvrirMaCommande,
  );

  String _formatFcfa(int montant) => montant.toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (match) => ' ',
  );

  Widget _buildProfil() => Container(
    color: const Color(0xFFF8FAFC),
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 700),
          child: Column(
            children: [
              const SizedBox(height: 6),
              Container(
                width: 108,
                height: 108,
                decoration: BoxDecoration(color: bleuC, shape: BoxShape.circle),
                child: const Icon(
                  Icons.point_of_sale,
                  color: Colors.white,
                  size: 58,
                ),
              ),
              if (Donnees.vendeuseActive.isNotEmpty) ...[
                const SizedBox(height: 14),
                Text(
                  Donnees.vendeuseActive,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: bleuNuit,
                    fontSize: 28,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 22,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: [
                    BoxShadow(
                      color: bleuNuit.withValues(alpha: 0.08),
                      blurRadius: 18,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Aujourd’hui',
                            style: TextStyle(
                              color: bleuC,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 18),
                          const Text(
                            'Ventes:',
                            style: TextStyle(color: bleuNuit, fontSize: 20),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            chargementMesVentes || erreurMesVentes != null
                                ? '—'
                                : '${_formatFcfa(totalMesVentesDuJour)} FCFA',
                            style: const TextStyle(
                              color: bleuNuit,
                              fontSize: 32,
                              height: 1,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(height: 36),
                          const Text(
                            'Livraisons:',
                            style: TextStyle(color: bleuNuit, fontSize: 20),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            chargementMesVentes || erreurMesVentes != null
                                ? '—'
                                : '${commandesConfirmeesDuJour(mesCommandes, DateTime.now()).length}',
                            style: const TextStyle(
                              color: bleuNuit,
                              fontSize: 32,
                              height: 1,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (erreurMesVentes != null)
                const Text('Impossible de charger les ventes du jour.'),
              const SizedBox(height: 16),
              _buildMenuCard(
                icon: Icons.receipt_long,
                title: 'Ventes du jour',
                subtitle:
                    'Ventes et frais des commandes\nqui vous sont attribuées',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => VentesJourPage(role: widget.role),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _buildMenuCard(
                icon: Icons.account_balance_wallet,
                title: 'Dépenses du jour',
                subtitle: 'Soumettre et suivre vos dépenses',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => const DepensesJourPage(role: 'VENDEUR'),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              _buildMenuCard(
                icon: Icons.description,
                title: 'Mes ventes',
                subtitle: '${_formatFcfa(totalMesVentesDuJour)} FCFA',
                onTap: () {
                  setState(() => onglet = 2);
                  unawaited(chargerMesVentes());
                },
                badge: null,
                compact: true,
              ),
              const SizedBox(height: 12),
              _buildMenuCard(
                icon: Icons.local_shipping,
                title: 'Livraisons à effectuer',
                onTap: _ouvrirLivraisons,
                badge: livraisonsEnAttente,
                compact: true,
              ),
              if (_brouillonsActifs) ...[
                const SizedBox(height: 12),
                FutureBuilder<int>(
                  future: _nombreBrouillons,
                  builder: (context, snapshot) => _buildMenuCard(
                    icon: Icons.drafts_outlined,
                    title: 'Mes brouillons',
                    subtitle: snapshot.hasError
                        ? 'Nombre indisponible'
                        : 'Consulter les commandes en brouillon',
                    onTap: _ouvrirBrouillons,
                    badge: snapshot.hasError ? null : snapshot.data,
                    erreurBadge: snapshot.hasError,
                    compact: true,
                  ),
                ),
              ],
              const SizedBox(height: 12),
              _buildMenuCard(
                icon: Icons.qr_code_2,
                title: 'Étiquettes à imprimer',
                onTap: _ouvrirEtiquettes,
                badge: etiquettesEnAttente,
                compact: true,
              ),
              const SizedBox(height: 12),
              _buildMenuCard(
                icon: Icons.print_outlined,
                title: 'Réimprimer étiquette',
                subtitle: 'Demander une impression et imprimer les validées',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) =>
                        const ReimpressionEtiquettesPage(role: 'VENDEUR'),
                  ),
                ),
                compact: true,
              ),
              const SizedBox(height: 20),
            ],
          ),
        ),
      ),
    ),
  );

  Widget _buildMenuCard({
    required IconData icon,
    required String title,
    String? subtitle,
    required VoidCallback onTap,
    int? badge,
    bool erreurBadge = false,
    bool compact = false,
  }) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      elevation: 0,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: compact ? 96 : 112),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFFE8EDF3)),
            boxShadow: [
              BoxShadow(
                color: bleuNuit.withValues(alpha: 0.06),
                blurRadius: 16,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          child: Row(
            children: [
              Container(
                width: 62,
                height: 62,
                decoration: BoxDecoration(
                  color: const Color(0xFFEAF1FF),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: bleuNuit, size: 38),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: subtitle == null
                    ? Text(
                        title,
                        style: const TextStyle(
                          color: bleuNuit,
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                        ),
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              color: bleuNuit,
                              fontSize: 20,
                              height: 1.05,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            subtitle,
                            style: const TextStyle(
                              color: bleuNuit,
                              fontSize: 16,
                              height: 1.15,
                            ),
                          ),
                        ],
                      ),
              ),
              if (erreurBadge || (badge != null && badge > 0))
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE53935),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    erreurBadge ? '!' : '$badge',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                )
              else
                const Icon(Icons.chevron_right, color: bleuNuit, size: 34),
            ],
          ),
        ),
      ),
    );
  }

  Widget modeBouton(String t, String s, IconData i, bool a, VoidCallback f) {
    return InkWell(
      onTap: f,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: a ? bleuNuit : Colors.white,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Icon(i, color: a ? Colors.white : bleuNuit),
            Text(
              t,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: a ? Colors.white : bleuNuit,
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              s,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: a ? Colors.white70 : Colors.grey,
                fontSize: 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ================= SCANNER CORRIGE - WEBCAM PC =================
class ScannerPage extends StatefulWidget {
  const ScannerPage({super.key});
  @override
  State<ScannerPage> createState() => _ScannerPageState();
}

class _ScannerPageState extends State<ScannerPage> {
  final MobileScannerController controller = MobileScannerController(
    facing: CameraFacing.back,
    detectionSpeed: DetectionSpeed.normal,
    autoStart: true,
  );
  final codeCtrl = TextEditingController();
  bool dejaScanne = false;
  bool showManuel = false;

  @override
  void dispose() {
    controller.dispose();
    codeCtrl.dispose();
    super.dispose();
  }

  void validerManuel() {
    final code = codeCtrl.text.trim();
    if (code.isEmpty) return;
    Navigator.pop(context, code);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: const Text('Scanner le code-barres'),
        actions: [
          IconButton(
            onPressed: () => controller.toggleTorch(),
            icon: const Icon(Icons.flash_on),
          ),
          IconButton(
            onPressed: () => controller.switchCamera(),
            icon: const Icon(Icons.cameraswitch),
          ),
        ],
      ),
      body: Stack(
        children: [
          MobileScanner(
            controller: controller,
            errorBuilder: (context, error) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const Icon(
                        Icons.videocam_off,
                        color: Colors.white,
                        size: 60,
                      ),
                      const SizedBox(height: 12),
                      const Text(
                        'Caméra bloquée ou pas de webcam',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Erreur : ${error.errorCode}',
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white70),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'Chrome : cadenas 🔒 > Caméra > Autoriser, puis F5.\nSinon utilise TAPER LE CODE ci-dessous.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              );
            },
            onDetect: (capture) {
              if (dejaScanne) return;
              if (capture.barcodes.isEmpty) return;
              String? code = capture.barcodes.first.rawValue;
              if (code != null && code.isNotEmpty) {
                dejaScanne = true;
                Navigator.pop(context, code);
              }
            },
          ),
          if (!showManuel)
            Center(
              child: Container(
                width: 280,
                height: 180,
                decoration: BoxDecoration(
                  border: Border.all(color: dore, width: 3),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Center(
                  child: Text(
                    'Place le code-barres ici',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      backgroundColor: Colors.black54,
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 20,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 500),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    children: [
                      if (showManuel)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Column(
                            children: [
                              const Text(
                                'Taper le code à la main',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontWeight: FontWeight.w900),
                              ),
                              const SizedBox(height: 8),
                              TextField(
                                controller: codeCtrl,
                                keyboardType: TextInputType.number,
                                decoration: const InputDecoration(
                                  hintText: 'Ex: 001',
                                  border: OutlineInputBorder(),
                                ),
                                onSubmitted: (_) => validerManuel(),
                              ),
                              const SizedBox(height: 8),
                              SizedBox(
                                width: double.infinity,
                                child: ElevatedButton(
                                  onPressed: validerManuel,
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: bleuNuit,
                                    foregroundColor: Colors.white,
                                  ),
                                  child: const Text('VALIDER LE CODE'),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 6,
                                children:
                                    ['001', '002', '003', '004', '005', '006']
                                        .map(
                                          (c) => ActionChip(
                                            label: Text(c),
                                            onPressed: () {
                                              codeCtrl.text = c;
                                              validerManuel();
                                            },
                                          ),
                                        )
                                        .toList(),
                              ),
                            ],
                          ),
                        ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          onPressed: () =>
                              setState(() => showManuel = !showManuel),
                          icon: const Icon(Icons.keyboard),
                          label: Text(
                            showManuel
                                ? 'CACHER CLAVIER'
                                : 'TAPER LE CODE MANUELLEMENT',
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: dore,
                            foregroundColor: Colors.black,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
