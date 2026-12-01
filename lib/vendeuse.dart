import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:divina_shopping/app.dart';
import 'commandes_vente.dart';
import 'notifications_employes.dart';
import 'supabase_service.dart';
import 'ventes_jour.dart';

class VendeusePage extends StatefulWidget {
  const VendeusePage({super.key});
  @override
  State<VendeusePage> createState() => _VendeusePageState();
}

class _VendeusePageState extends State<VendeusePage> {
  bool modeScanner = true;
  String recherche = '';
  Produit? produitChoisi;
  int quantite = 1;
  String paiement = 'Especes';
  List<Map<String, dynamic>> panier = [];
  int onglet = 0;
  List<Map<String, dynamic>> mesVentes = [];
  bool chargementMesVentes = false;
  String? erreurMesVentes;
  int livraisonsEnAttente = 0;
  int etiquettesEnAttente = 0;
  StreamSubscription<List<ConnectivityResult>>? _connectivite;
  Timer? _notificationsTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_actualiserProfil());
    unawaited(chargerMesVentes());
    _notificationsTimer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => unawaited(verifierNotificationsTelephone()),
    );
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
          content: Text('Impossible de synchroniser le profil : $error'),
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

  List<Map<String, dynamic>> get ventesProduitsDuJourLocal =>
      mesVentes.where((vente) => vente['is_delivery_fee'] != true).toList();

  int get totalMesVentesDuJour => ventesProduitsDuJourLocal.fold(
    0,
    (total, vente) => total + ((vente['total'] as num?)?.toInt() ?? 0),
  );

  Future<void> chargerMesVentes() async {
    setState(() {
      chargementMesVentes = true;
      erreurMesVentes = null;
    });
    try {
      final ventes = await Supa.getMesVentesDuJour();
      if (!mounted) return;
      setState(() {
        mesVentes = ventes;
        chargementMesVentes = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        erreurMesVentes = error.toString();
        chargementMesVentes = false;
      });
    }
  }

  void ajouterAuPanier() {
    if (produitChoisi == null) return;
    setState(() {
      panier.add({'produit': produitChoisi!, 'qte': quantite});
      produitChoisi = null;
      quantite = 1;
      recherche = '';
    });
  }

  void ajouterParCode(String code) {
    Produit? trouve;
    for (var p in Donnees.produits) {
      if (p.code == code.trim()) trouve = p;
    }
    if (trouve != null) {
      setState(() {
        produitChoisi = trouve;
        quantite = 1;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${trouve.nom} trouve'), backgroundColor: vertC),
      );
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
    }
  }

  Future<void> ouvrirScanner() async {
    String? code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (context) => const ScannerPage()),
    );
    if (code == null) return;
    ajouterParCode(code);
  }

  Future<void> _scannerDepuisRecherche() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (context) => const ScannerPage()),
    );
    if (code == null || !mounted) return;
    ajouterParCode(code);
    if (produitChoisi != null) {
      setState(() {
        modeScanner = false;
        onglet = 0;
      });
    }
  }

  Future<void> validerVente() async {
    if (panier.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Panier vide !')));
      return;
    }
    for (var e in panier) {
      final p = e['produit'] as Produit;
      final q = e['qte'] as int;
      try {
        final vente = await Supa.enregistrerVente(p.code, q);
        p.stock -= q;
        Donnees.ventesJour.add(vente);
        mesVentes.insert(0, vente);
      } catch (error) {
        debugPrint('Échec de l’enregistrement de la vente : $error');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('La vente n’a pas pu être enregistrée dans Supabase'),
            backgroundColor: Colors.red,
          ),
        );
        return;
      }
    }
    if (!mounted) return;
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Vente validee !', textAlign: TextAlign.center),
        content: Text(
          'Total : $total FCFA\nPaiement : $paiement',
          textAlign: TextAlign.center,
        ),
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () {
                setState(() => panier.clear());
                Navigator.pop(context);
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: bleuNuit,
                foregroundColor: Colors.white,
              ),
              child: const Text('NOUVELLE VENTE'),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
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
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Déconnexion',
            onPressed: () => fermerSession(context),
          ),
        ],
      ),
      // ===== CENTRÉ ICI =====
      body: IndexedStack(
        index: onglet,
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 700),
              child: SingleChildScrollView(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 18,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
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
                          padding: const EdgeInsets.symmetric(vertical: 22),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [bleuNuit, Color(0xFF1E4A9A)],
                            ),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: const Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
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
                        onChanged: (v) => setState(() => recherche = v),
                        decoration: InputDecoration(
                          hintText: 'Rechercher : 001, Dentelle...',
                          prefixIcon: const Icon(Icons.search_rounded),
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
                    for (var p in resultats)
                      InkWell(
                        onTap: () => setState(() => produitChoisi = p),
                        child: Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.nom,
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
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
                              Text(
                                '${p.prixVente} F',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w900,
                                  color: bleuNuit,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    if (produitChoisi != null)
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: bleuC),
                        ),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                produitChoisi!.nom,
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                            IconButton(
                              onPressed: () => setState(() {
                                if (quantite > 1) quantite--;
                              }),
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                            Text(
                              '$quantite',
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            IconButton(
                              onPressed: () => setState(() => quantite++),
                              icon: const Icon(Icons.add_circle),
                            ),
                            ElevatedButton(
                              onPressed: ajouterAuPanier,
                              style: ElevatedButton.styleFrom(
                                backgroundColor: bleuNuit,
                                foregroundColor: Colors.white,
                              ),
                              child: const Text('AJOUTER'),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 20),
                    const Text(
                      'Panier',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: bleuNuit,
                      ),
                    ),
                    for (int i = 0; i < panier.length; i++)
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
                              child: Text(
                                '${(panier[i]['produit'] as Produit).nom} x${panier[i]['qte']}',
                              ),
                            ),
                            Text(
                              '${(panier[i]['produit'] as Produit).prixVente * (panier[i]['qte'] as int)} F',
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 18),
                              onPressed: () =>
                                  setState(() => panier.removeAt(i)),
                            ),
                          ],
                        ),
                      ),
                    if (panier.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: bleuNuit,
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Text(
                              'TOTAL',
                              style: TextStyle(
                                color: Colors.white70,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Text(
                              '$total FCFA',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 20,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(height: 20),
                    const Text(
                      'Mode de paiement',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w900,
                        color: bleuNuit,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: payBouton(
                            'Especes',
                            paiement == 'Especes',
                            () => setState(() => paiement = 'Especes'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: payBouton(
                            'MTN MoMo',
                            paiement == 'MoMo',
                            () => setState(() => paiement = 'MoMo'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: payBouton(
                            'Orange Money',
                            paiement == 'Orange Money',
                            () => setState(() => paiement = 'Orange Money'),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: ElevatedButton(
                        onPressed: validerVente,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: vertC,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: Text(
                          'VALIDER LA VENTE - $total FCFA',
                          style: const TextStyle(fontWeight: FontWeight.w900),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          _buildRecherche(),
          _buildMesVentes(),
          _buildProfil(),
        ],
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: onglet,
        selectedItemColor: bleuC,
        unselectedItemColor: Colors.grey,
        onTap: (index) {
          setState(() => onglet = index);
          if (index == 2) unawaited(chargerMesVentes());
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
          BottomNavigationBarItem(
            icon: Icon(Icons.menu),
            label: 'Menu',
          ),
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
                for (final produit in resultats)
                  ListTile(
                    tileColor: Colors.white,
                    title: Text(produit.nom),
                    subtitle: Text(
                      'Code ${produit.code} · ${produit.stock} en stock',
                    ),
                    trailing: Text('${produit.prixVente} FCFA'),
                    onTap: () => setState(() {
                      produitChoisi = produit;
                      modeScanner = false;
                      onglet = 0;
                    }),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Widget _buildMesVentes() => RefreshIndicator(
    onRefresh: chargerMesVentes,
    child: ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: bleuNuit,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(
            children: [
              const Text(
                'TOTAL DE MES VENTES AUJOURD’HUI',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white70,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '$totalMesVentesDuJour FCFA',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 24,
                  fontWeight: FontWeight.w900,
                ),
              ),
              Text(
                '${ventesProduitsDuJourLocal.length} vente(s)',
                style: const TextStyle(color: Colors.white70),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (chargementMesVentes)
          const Center(child: CircularProgressIndicator()),
        if (erreurMesVentes != null)
          Text(
            'Impossible de charger vos ventes : $erreurMesVentes',
            style: const TextStyle(color: rougeC),
          ),
        if (!chargementMesVentes &&
            erreurMesVentes == null &&
            mesVentes.isEmpty)
          const Center(child: Text('Aucune vente aujourd’hui.')),
        for (final vente in ventesProduitsDuJourLocal)
          Card(
            child: ListTile(
              title: Text(vente['produit']?.toString() ?? 'Vente'),
              subtitle: Text(
                '${vente['qte'] ?? 0} article(s) · '
                '${vente['created_at'] ?? ''}',
              ),
              trailing: Text(
                '${vente['total'] ?? 0} FCFA',
                style: const TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
          ),
      ],
    ),
  );

  String _formatFcfa(int montant) =>
      montant.toString().replaceAllMapped(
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
                decoration: BoxDecoration(
                  color: bleuC,
                  shape: BoxShape.circle,
                ),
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
                            style: TextStyle(
                              color: bleuNuit,
                              fontSize: 20,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${_formatFcfa(totalMesVentesDuJour)} FCFA',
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
                            style: TextStyle(
                              color: bleuNuit,
                              fontSize: 20,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '${ventesProduitsDuJourLocal.length}',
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
              const SizedBox(height: 16),
              _buildMenuCard(
                icon: Icons.receipt_long,
                title: 'Ventes du jour',
                subtitle:
                    'Ventes et frais des commandes\nqui vous sont attribuées',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const VentesJourPage()),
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
              const SizedBox(height: 12),
              _buildMenuCard(
                icon: Icons.qr_code_2,
                title: 'Étiquettes à imprimer',
                onTap: _ouvrirEtiquettes,
                badge: etiquettesEnAttente,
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
              if (badge != null && badge > 0)
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: Color(0xFFE53935),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    '$badge',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 22,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                )
              else
                const Icon(
                  Icons.chevron_right,
                  color: bleuNuit,
                  size: 34,
                ),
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

  Widget payBouton(String n, bool a, VoidCallback f) {
    return InkWell(
      onTap: f,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14),
        decoration: BoxDecoration(
          color: a ? const Color(0xFFE3F2FD) : Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: a ? bleuC : Colors.grey.shade200,
            width: a ? 2 : 1,
          ),
        ),
        child: Center(
          child: Text(
            n,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: a ? bleuC : Colors.black,
            ),
          ),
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
