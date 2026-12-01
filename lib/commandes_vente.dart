import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:divina_shopping/article_image.dart';

import 'app.dart';
import 'supabase_service.dart';

class NouvelleCommandeVentePage extends StatefulWidget {
  const NouvelleCommandeVentePage({super.key, required this.role});

  final String role;

  @override
  State<NouvelleCommandeVentePage> createState() =>
      _NouvelleCommandeVentePageState();
}

class _NouvelleCommandeVentePageState extends State<NouvelleCommandeVentePage> {
  final _formKey = GlobalKey<FormState>();
  final _clientCtrl = TextEditingController();
  final _telephoneCtrl = TextEditingController();
  final _adresseCtrl = TextEditingController();
  final _livraisonCtrl = TextEditingController(text: '0');
  final Map<String, int> _quantites = {};
  final Map<String, int> _prixUnitaires = {};
  final Set<String> _assignees = {};
  List<Employe> _employes = [];
  bool _chargement = true;
  bool _enregistrement = false;
  String? _erreur;

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';

  int get _sousTotal => Donnees.produits.fold<int>(0, (total, produit) {
    final prix = _proprietaire
        ? (_prixUnitaires[produit.code] ?? produit.prixVente)
        : produit.prixVente;
    return total + prix * (_quantites[produit.code] ?? 0);
  });

  int get _fraisLivraison => int.tryParse(_livraisonCtrl.text.trim()) ?? 0;

  @override
  void initState() {
    super.initState();
    if (_proprietaire) {
      unawaited(_chargerEmployes());
    } else {
      _chargement = false;
    }
  }

  @override
  void dispose() {
    _clientCtrl.dispose();
    _telephoneCtrl.dispose();
    _adresseCtrl.dispose();
    _livraisonCtrl.dispose();
    super.dispose();
  }

  Future<void> _chargerEmployes() async {
    try {
      final employes = await Supa.getEmployes();
      if (!mounted) return;
      setState(() {
        _employes = employes
            .where(
              (employe) =>
                  employe.actif &&
                  (employe.role == 'GESTIONNAIRE' || employe.role == 'VENDEUR'),
            )
            .toList();
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = error.toString();
        _chargement = false;
      });
    }
  }

  Future<void> _ajouterArticle() async {
    final article = await showModalBottomSheet<Produit>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Choisir un article',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              for (final produit in Donnees.produits)
                ListTile(
                  title: Text(produit.nom),
                  subtitle: Text(
                    'Code ${produit.code} · Stock ${produit.stock}',
                  ),
                  trailing: Text('${produit.prixVente} FCFA'),
                  onTap: () => Navigator.pop(context, produit),
                ),
            ],
          ),
        ),
      ),
    );
    if (article == null || !mounted) return;
    setState(() {
      _prixUnitaires.putIfAbsent(article.code, () => article.prixVente);
      _quantites[article.code] = (_quantites[article.code] ?? 0) + 1;
    });
  }

  Future<void> _enregistrer() async {
    if (!_formKey.currentState!.validate()) return;
    if (_quantites.isEmpty || (_proprietaire && _assignees.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Ajoutez un article et attribuez le suivi à un employé.',
          ),
        ),
      );
      return;
    }

    setState(() => _enregistrement = true);
    try {
      final commande = await Supa.creerCommandeVente(
        nomClient: _clientCtrl.text.trim(),
        telephone: _telephoneCtrl.text.trim(),
        adresse: _adresseCtrl.text.trim(),
        fraisLivraison: _fraisLivraison,
        lignes: _quantites.entries
            .map(
              (entry) => {
                'code': entry.key,
                'quantite': entry.value,
                if (_proprietaire) 'prix_unitaire': _prixUnitaires[entry.key]!,
              },
            )
            .toList(),
        assignees: _proprietaire ? _assignees.toList() : const [],
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _proprietaire
                ? 'Commande ${commande['reference']} créée et proposée aux livreurs actifs.'
                : 'Commande ${commande['reference']} soumise au propriétaire.',
          ),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de créer la commande : $error')),
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final produitsChoisis = Donnees.produits
        .where((produit) => _quantites.containsKey(produit.code))
        .toList();
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('NOUVELLE COMMANDE DE VENTE'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Impossible de charger les employés : $_erreur'),
              ),
            )
          : Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: Form(
                  key: _formKey,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      TextFormField(
                        controller: _clientCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nom du client *',
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'Le nom du client est obligatoire'
                            : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _telephoneCtrl,
                        keyboardType: TextInputType.phone,
                        decoration: const InputDecoration(
                          labelText: 'Téléphone',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _adresseCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Adresse de livraison *',
                          border: OutlineInputBorder(),
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'L’adresse de livraison est obligatoire'
                            : null,
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _proprietaire
                                  ? 'Articles et prix de cette commande'
                                  : 'Articles au prix par défaut',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 17,
                              ),
                            ),
                          ),
                          FilledButton.icon(
                            onPressed: _ajouterArticle,
                            icon: const Icon(Icons.add),
                            label: const Text('ARTICLE'),
                          ),
                        ],
                      ),
                      if (produitsChoisis.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Text('Ajoutez les articles de la commande.'),
                        ),
                      for (final produit in produitsChoisis)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Row(
                              children: [
                                ArticleImage(
                                  chemin: produit.imageUrl,
                                  taille: 52,
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        produit.nom,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                      Text('Code ${produit.code}'),
                                      if (_proprietaire)
                                        SizedBox(
                                          width: 150,
                                          child: TextFormField(
                                            key: ValueKey(produit.code),
                                            initialValue:
                                                '${_prixUnitaires[produit.code] ?? produit.prixVente}',
                                            keyboardType: TextInputType.number,
                                            decoration: const InputDecoration(
                                              labelText: 'Prix de vente',
                                              suffixText: 'FCFA',
                                            ),
                                            onChanged: (value) {
                                              final prix = int.tryParse(
                                                value.trim(),
                                              );
                                              if (prix != null && prix >= 0) {
                                                setState(
                                                  () =>
                                                      _prixUnitaires[produit
                                                              .code] =
                                                          prix,
                                                );
                                              }
                                            },
                                            validator: (value) {
                                              final prix = int.tryParse(
                                                value?.trim() ?? '',
                                              );
                                              return prix == null || prix < 0
                                                  ? 'Prix invalide'
                                                  : null;
                                            },
                                          ),
                                        )
                                      else
                                        Text(
                                          'Prix par défaut : ${produit.prixVente} FCFA',
                                        ),
                                      Text(
                                        'Quantité : ${_quantites[produit.code]}',
                                      ),
                                    ],
                                  ),
                                ),
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: 'Ajouter une unité',
                                      onPressed: () => setState(
                                        () => _quantites[produit.code] =
                                            _quantites[produit.code]! + 1,
                                      ),
                                      icon: const Icon(
                                        Icons.add_circle_outline,
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Retirer une unité',
                                      onPressed: () => setState(() {
                                        final quantite =
                                            _quantites[produit.code]!;
                                        if (quantite == 1) {
                                          _quantites.remove(produit.code);
                                        } else {
                                          _quantites[produit.code] =
                                              quantite - 1;
                                        }
                                      }),
                                      icon: const Icon(
                                        Icons.remove_circle_outline,
                                      ),
                                    ),
                                  ],
                                ),
                                IconButton(
                                  tooltip: 'Supprimer l’article',
                                  onPressed: () => setState(
                                    () => _quantites.remove(produit.code),
                                  ),
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                          ),
                        ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: _livraisonCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Coût de la livraison (FCFA) *',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setState(() {}),
                        validator: (value) {
                          final montant = int.tryParse(value?.trim() ?? '');
                          return montant == null || montant < 0
                              ? 'Entrez un coût valide (0 ou plus)'
                              : null;
                        },
                      ),
                      const SizedBox(height: 12),
                      Card(
                        color: const Color(0xFFF0ECFF),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
                              _ligneTotal('Marchandise', _sousTotal),
                              _ligneTotal('Livraison', _fraisLivraison),
                              const Divider(),
                              _ligneTotal(
                                'TOTAL FIXE',
                                _sousTotal + _fraisLivraison,
                                gras: true,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_proprietaire) ...[
                        const SizedBox(height: 20),
                        const Text(
                          'Attribuer le suivi de la commande à',
                          style: TextStyle(
                            fontWeight: FontWeight.w900,
                            fontSize: 17,
                          ),
                        ),
                        if (_employes.isEmpty)
                          const Padding(
                            padding: EdgeInsets.symmetric(vertical: 12),
                            child: Text(
                              'Aucun gestionnaire ou vendeur actif à affecter.',
                            ),
                          ),
                        for (final employe in _employes)
                          CheckboxListTile(
                            value: _assignees.contains(employe.id),
                            title: Text('${employe.prenom} ${employe.nom}'),
                            subtitle: Text(employe.role),
                            onChanged: (value) => setState(() {
                              if (value == true) {
                                _assignees.add(employe.id);
                              } else {
                                _assignees.remove(employe.id);
                              }
                            }),
                          ),
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            'Les livreurs actifs recevront une alerte sonore ou vibrante : 10 minutes pour accepter, puis 2 heures pour livrer. Le premier à accepter prendra la livraison.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ] else
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Text(
                            'Le propriétaire validera le prix et les frais avant de proposer la livraison aux livreurs actifs.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: _enregistrement ? null : _enregistrer,
                        style: FilledButton.styleFrom(
                          backgroundColor: vertC,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 16),
                        ),
                        child: _enregistrement
                            ? const CircularProgressIndicator()
                            : Text(
                                _proprietaire
                                    ? 'CRÉER ET ENVOYER POUR LIVRAISON'
                                    : 'SOUMETTRE AU PROPRIÉTAIRE',
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
    );
  }

  Widget _ligneTotal(String libelle, int montant, {bool gras = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              libelle,
              style: TextStyle(fontWeight: gras ? FontWeight.w900 : null),
            ),
          ),
          Text(
            '$montant FCFA',
            style: TextStyle(fontWeight: gras ? FontWeight.w900 : null),
          ),
        ],
      ),
    );
  }
}

class CommandesVentePage extends StatefulWidget {
  const CommandesVentePage({super.key, required this.role});

  final String role;

  @override
  State<CommandesVentePage> createState() => _CommandesVentePageState();
}

String _dateHeure(Object? value) {
  final date = DateTime.tryParse(value?.toString() ?? '')?.toLocal();
  if (date == null) return '';
  String deux(int n) => n.toString().padLeft(2, '0');
  return '${deux(date.day)}/${deux(date.month)}/${date.year} '
      'à ${deux(date.hour)}:${deux(date.minute)}';
}

List<String> _lignesSuiviCommande(Map<String, dynamic>? suivi) {
  if (suivi == null) return const [];
  final lignes = <String>[];
  final noms = (suivi['suivi'] as List? ?? const [])
      .map((e) => (e as Map)['nom']?.toString() ?? '')
      .where((nom) => nom.isNotEmpty)
      .toList();
  if (noms.isNotEmpty) {
    lignes.add('Suivi par : ${noms.join(', ')}');
  } else if ((suivi['cree_par_nom'] ?? '').toString().isNotEmpty) {
    lignes.add('Créée par : ${suivi['cree_par_nom']}');
  }
  final livreur = (suivi['livreur_nom'] ?? '').toString();
  if (livreur.isNotEmpty && suivi['acceptee_le'] != null) {
    final role = switch (suivi['livreur_role']) {
      'LIVREUR' => 'Livreur',
      'VENDEUR' => 'Vendeur',
      'GESTIONNAIRE' => 'Gestionnaire',
      'PROPRIETAIRE' => 'Propriétaire',
      _ => 'Livreur',
    };
    lignes.add(
      '$role : $livreur — accepté le ${_dateHeure(suivi['acceptee_le'])}',
    );
  }
  return lignes;
}

Future<Map<String, Map<String, dynamic>>> _chargerSuivis() async {
  try {
    final suivis = await Supa.getSuiviCommandesVente();
    return {for (final s in suivis) s['commande_id'].toString(): s};
  } catch (error) {
    debugPrint('Suivi des commandes indisponible : $error');
    return {};
  }
}

class _CommandesVentePageState extends State<CommandesVentePage> {
  List<Map<String, dynamic>> _commandes = [];
  Map<String, Map<String, dynamic>> _suivis = {};
  bool _chargement = true;
  String? _erreur;
  String _filtre = 'TOUS';

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final commandes = await Supa.getCommandesVente();
      final suivis = await _chargerSuivis();
      if (!mounted) return;
      setState(() {
        _commandes = commandes;
        _suivis = suivis;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = error.toString();
        _chargement = false;
      });
    }
  }

  Future<void> _ouvrirCommande(Map<String, dynamic> commande) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            DetailCommandeVentePage(commande: commande, role: widget.role),
      ),
    );
    if (mounted) await _charger();
  }

  Future<void> _nouvelleCommande() async {
    final creee = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => NouvelleCommandeVentePage(role: widget.role),
      ),
    );
    if (creee == true && mounted) await _charger();
  }

  @override
  Widget build(BuildContext context) {
    String statutAffiche(Map<String, dynamic> commande) => _statutAffiche(
      commande['statut'].toString(),
      _suivis[commande['id'].toString()]?['livraison_statut']?.toString(),
    );
    final commandesFiltrees = _filtre == 'TOUS'
        ? _commandes
        : _commandes
              .where((commande) => statutAffiche(commande) == _filtre)
              .toList();
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: const Text('COMMANDES DE VENTE'),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _nouvelleCommande,
        icon: const Icon(Icons.add_shopping_cart),
        label: Text(
          _proprietaire ? 'NOUVELLE COMMANDE' : 'DEMANDER UNE COMMANDE',
        ),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Impossible de charger les commandes : $_erreur'),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _charger,
                    child: const Text('RÉESSAYER'),
                  ),
                ],
              ),
            )
          : RefreshIndicator(
              onRefresh: _charger,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                children: [
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final filtre in const [
                        'TOUS',
                        'A_VALIDER',
                        'EN_ATTENTE',
                        'EN_LIVRAISON',
                        'NON_LIVREE',
                        'EN_PAIEMENT',
                        'LIVREE',
                        'RETOUR_DEMANDE',
                        'IMPRESSION_CODE_BARRE',
                        'ANNULEE',
                      ])
                        ChoiceChip(
                          label: Text(_libelleStatut(filtre)),
                          selected: _filtre == filtre,
                          onSelected: (_) => setState(() => _filtre = filtre),
                        ),
                    ],
                  ),
                  if (commandesFiltrees.isEmpty)
                    const Padding(
                      padding: EdgeInsets.only(top: 80),
                      child: Text(
                        'Aucune commande de livraison.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  for (final commande in commandesFiltrees)
                    Card(
                      child: ListTile(
                        onTap: () => _ouvrirCommande(commande),
                        title: Text(
                          '${commande['reference']} · ${commande['client']}',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        subtitle: Text(
                          [
                            '${commande['adresse_livraison']}',
                            'Total : ${commande['total']} FCFA',
                            ..._lignesSuiviCommande(
                              _suivis[commande['id'].toString()],
                            ),
                          ].join('\n'),
                        ),
                        trailing: _StatutCommandeVente(
                          statut: statutAffiche(commande),
                        ),
                      ),
                    ),
                ],
              ),
            ),
    );
  }
}

class DetailCommandeVentePage extends StatefulWidget {
  const DetailCommandeVentePage({
    super.key,
    required this.commande,
    required this.role,
  });

  final Map<String, dynamic> commande;
  final String role;

  @override
  State<DetailCommandeVentePage> createState() =>
      _DetailCommandeVentePageState();
}

class _DetailCommandeVentePageState extends State<DetailCommandeVentePage> {
  List<Map<String, dynamic>> _lignes = [];
  List<Employe> _employes = [];
  Map<String, dynamic>? _livraison;
  Map<String, dynamic>? _suivi;
  String? _monId;
  final Map<String, TextEditingController> _prixControllers = {};
  final TextEditingController _fraisLivraisonCtrl = TextEditingController();
  final Set<String> _assignees = {};
  bool _chargement = true;
  bool _actionEnCours = false;
  String? _paiement;

  bool get _proprietaire => widget.role == 'PROPRIETAIRE';
  bool get _attenteValidation => widget.commande['statut'] == 'A_VALIDER';
  bool get _retourDemande => widget.commande['statut'] == 'RETOUR_DEMANDE';
  bool get _impressionRetour =>
      widget.commande['statut'] == 'IMPRESSION_CODE_BARRE';
  bool get _ouverte =>
      widget.commande['statut'] == 'EN_ATTENTE' ||
      widget.commande['statut'] == 'EN_LIVRAISON';
  @override
  void initState() {
    super.initState();
    _fraisLivraisonCtrl.text =
        widget.commande['frais_livraison']?.toString() ?? '0';
    unawaited(_chargerLignes());
  }

  @override
  void dispose() {
    for (final controller in _prixControllers.values) {
      controller.dispose();
    }
    _fraisLivraisonCtrl.dispose();
    super.dispose();
  }

  Future<void> _chargerLignes() async {
    try {
      final lignes = await Supa.getLignesCommandeVente(
        widget.commande['id'].toString(),
      );
      final employes = _proprietaire && (_attenteValidation || _ouverte)
          ? await Supa.getEmployes()
          : <Employe>[];
      final livraison = await Supa.getLivraisonCommandeVente(
        widget.commande['id'].toString(),
      );
      final suivis = await _chargerSuivis();
      final moi = await Supa.getEmployeConnecte();
      if (!mounted) return;
      setState(() {
        _lignes = lignes;
        _employes = employes
            .where(
              (employe) =>
                  employe.actif &&
                  (employe.role == 'GESTIONNAIRE' || employe.role == 'VENDEUR'),
            )
            .toList();
        if (_attenteValidation && _assignees.isEmpty) {
          final createur = widget.commande['cree_par']?.toString();
          if (_employes.any((employe) => employe.id == createur)) {
            _assignees.add(createur!);
          }
        }
        _livraison = livraison;
        _suivi = suivis[widget.commande['id'].toString()];
        _monId = moi?.id;
        for (final ligne in lignes) {
          final id = ligne['id'].toString();
          _prixControllers.putIfAbsent(
            id,
            () =>
                TextEditingController(text: ligne['prix_unitaire'].toString()),
          );
        }
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _chargement = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de charger les articles : $error')),
      );
    }
  }

  Future<void> _validerCommande() async {
    final frais = int.tryParse(_fraisLivraisonCtrl.text.trim());
    if (frais == null || frais < 0 || _assignees.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Entrez un coût valide et attribuez le suivi à un employé.',
          ),
        ),
      );
      return;
    }
    final lignesAvecPrix = <Map<String, dynamic>>[];
    for (final ligne in _lignes) {
      final prix = int.tryParse(
        _prixControllers[ligne['id'].toString()]!.text.trim(),
      );
      if (prix == null || prix < 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Entrez un prix valide pour ${ligne['produit']}.'),
          ),
        );
        return;
      }
      lignesAvecPrix.add({'id': ligne['id'].toString(), 'prix_unitaire': prix});
    }
    setState(() => _actionEnCours = true);
    try {
      await Supa.validerCommandeVente(
        commandeId: widget.commande['id'].toString(),
        fraisLivraison: frais,
        lignes: lignesAvecPrix,
        assignees: _assignees.toList(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Commande validée et proposée aux livreurs actifs.'),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de valider la commande : $error')),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  bool get _peutAccepterLivraison {
    final livraison = _livraison;
    if (livraison == null || widget.role == 'LIVREUR' || !_ouverte) {
      return false;
    }
    final limite = DateTime.tryParse(
      livraison['accepter_avant']?.toString() ?? '',
    );
    return livraison['statut'] == 'A_ACCEPTER' &&
        livraison['livreur_id'] == null &&
        limite != null &&
        limite.isAfter(DateTime.now());
  }

  bool get _jeLivre =>
      _ouverte &&
      widget.role != 'LIVREUR' &&
      _livraison?['statut'] == 'EN_COURS' &&
      _monId != null &&
      _livraison?['livreur_id']?.toString() == _monId;

  Future<void> _actionLivraison(
    Future<void> Function() action,
    String confirmation,
  ) async {
    setState(() => _actionEnCours = true);
    try {
      await action();
      await _chargerLignes();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(confirmation), backgroundColor: vertC),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('Action impossible : $error')));
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _accepterLivraison() => _actionLivraison(
    () => Supa.accepterLivraisonCommandeVente(widget.commande['id'].toString()),
    'Vous avez accepté la livraison. Vous avez 2 heures pour livrer.',
  );

  Future<void> _terminerMaLivraison(bool livree) async {
    String? motif;
    if (!livree) {
      final controller = TextEditingController();
      motif = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Signaler une non-livraison'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Motif obligatoire'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () {
                if (controller.text.trim().isEmpty) return;
                Navigator.pop(dialogContext, controller.text.trim());
              },
              child: const Text('ENVOYER'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (motif == null) return;
    }
    await _actionLivraison(
      () => Supa.terminerLivraisonCommandeVente(
        commandeId: widget.commande['id'].toString(),
        livree: livree,
        motif: motif,
      ),
      livree
          ? 'Livraison marquée comme effectuée. Enregistrez le paiement.'
          : 'Non-livraison signalée.',
    );
  }

  Future<void> _reactiverLivraison() async {
    setState(() => _actionEnCours = true);
    try {
      await Supa.reactiverLivraisonCommandeVente(
        widget.commande['id'].toString(),
      );
      await _chargerLignes();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Livraison remise à disposition des livreurs actifs.'),
          backgroundColor: vertC,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de réactiver la livraison : $error'),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _annulerCommandeNonLivree() async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Annuler la commande ?'),
        content: const Text(
          'La commande non livrée sera annulée. Le stock n’a pas été sorti : les articles restent disponibles.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('RETOUR'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('ANNULER LA COMMANDE'),
          ),
        ],
      ),
    );
    if (confirme != true) return;
    setState(() => _actionEnCours = true);
    try {
      await Supa.annulerCommandeVenteNonLivree(
        widget.commande['id'].toString(),
      );
      if (!mounted) return;
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d’annuler la commande : $error')),
      );
      setState(() => _actionEnCours = false);
    }
  }

  Future<void> _deciderRetour(bool confirmer) async {
    String? motifRefus;
    if (!confirmer) {
      final controller = TextEditingController();
      motifRefus = await showDialog<String>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Refuser le retour'),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Motif du refus'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () {
                if (controller.text.trim().isEmpty) return;
                FocusScope.of(dialogContext).unfocus();
                Navigator.pop(dialogContext, controller.text.trim());
              },
              child: const Text('REFUSER'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (motifRefus == null) return;
    } else {
      final confirmerAction = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Autoriser le retour ?'),
          content: const Text(
            'Le vendeur ou le gestionnaire devra imprimer les étiquettes avant que le stock soit réintégré.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('AUTORISER'),
            ),
          ],
        ),
      );
      if (confirmerAction != true) return;
    }

    setState(() => _actionEnCours = true);
    try {
      await Supa.deciderRetourCommandeVente(
        commandeId: widget.commande['id'].toString(),
        confirmer: confirmer,
        motifRefus: motifRefus,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            confirmer
                ? 'Retour autorisé. Les employés peuvent imprimer les codes-barres.'
                : 'Demande de retour refusée.',
          ),
          backgroundColor: confirmer ? vertC : Colors.orange,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de traiter le retour : $error')),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _demanderRetour() async {
    final motifCtrl = TextEditingController();
    final photos = <String, XFile>{};
    final apercus = <String, Uint8List>{};
    String? erreurPhoto;
    final demande = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text('Retour · ${widget.commande['reference']}'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: motifCtrl,
                    maxLines: 3,
                    decoration: const InputDecoration(
                      labelText: 'Description du retour *',
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final ligne in _lignes)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: [
                          if (apercus[ligne['id'].toString()] != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.memory(
                                apercus[ligne['id'].toString()]!,
                                width: 56,
                                height: 56,
                                fit: BoxFit.cover,
                              ),
                            )
                          else
                            ArticleImage(
                              chemin: ligne['image_produit_url']?.toString(),
                              taille: 56,
                            ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${ligne['produit']} × ${ligne['quantite']}',
                            ),
                          ),
                          IconButton(
                            tooltip: 'Prendre une photo du retour',
                            onPressed: () async {
                              final photo = await ImagePicker().pickImage(
                                source: ImageSource.camera,
                                imageQuality: 85,
                                maxWidth: 1400,
                              );
                              if (photo == null) return;
                              photos[ligne['id'].toString()] = photo;
                              apercus[ligne['id'].toString()] = await photo
                                  .readAsBytes();
                              setDialogState(() => erreurPhoto = null);
                            },
                            icon: const Icon(Icons.camera_alt_outlined),
                          ),
                        ],
                      ),
                    ),
                  if (erreurPhoto != null)
                    Text(
                      erreurPhoto!,
                      style: const TextStyle(color: Colors.red),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('ANNULER'),
            ),
            FilledButton(
              onPressed: () {
                if (motifCtrl.text.trim().isEmpty) {
                  setDialogState(
                    () => erreurPhoto = 'La description du retour est requise.',
                  );
                  return;
                }
                if (photos.length != _lignes.length) {
                  setDialogState(
                    () => erreurPhoto =
                        'Prenez une photo pour chaque produit retourné.',
                  );
                  return;
                }
                FocusScope.of(dialogContext).unfocus();
                Navigator.pop(dialogContext, true);
              },
              child: const Text('ENVOYER AU PROPRIÉTAIRE'),
            ),
          ],
        ),
      ),
    );
    final motif = motifCtrl.text.trim();
    motifCtrl.dispose();
    if (demande != true) return;

    final commandeId = widget.commande['id'].toString();
    final chemins = <String>[];
    setState(() => _actionEnCours = true);
    try {
      final photosLignes = <Map<String, String>>[];
      for (final ligne in _lignes) {
        final ligneId = ligne['id'].toString();
        final photo = photos[ligneId]!;
        final extension = photo.name.split('.').last.toLowerCase();
        final typeContenu = switch (extension) {
          'png' => 'image/png',
          'webp' => 'image/webp',
          _ => 'image/jpeg',
        };
        final chemin =
            'retours/$commandeId/$ligneId/${DateTime.now().microsecondsSinceEpoch}.$extension';
        await Supa.televerserImage(
          chemin: chemin,
          contenu: await photo.readAsBytes(),
          typeContenu: typeContenu,
        );
        chemins.add(chemin);
        photosLignes.add({'ligne_id': ligneId, 'photo': chemin});
      }
      await Supa.demanderRetourCommandeVente(
        commandeId: commandeId,
        motif: motif,
        photos: photosLignes,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Demande de retour envoyée au propriétaire.'),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      for (final chemin in chemins) {
        await Supa.supprimerImage(chemin);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de demander le retour : $error')),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _imprimerRetour() async {
    setState(() => _actionEnCours = true);
    try {
      final document = pw.Document();
      for (final ligne in _lignes) {
        final quantite = (ligne['quantite'] as num).toInt();
        for (var index = 0; index < quantite; index++) {
          document.addPage(
            pw.Page(
              pageFormat: const PdfPageFormat(
                60 * PdfPageFormat.mm,
                40 * PdfPageFormat.mm,
              ),
              build: (_) => pw.Center(
                child: pw.Column(
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  children: [
                    pw.Text(
                      ligne['produit'].toString(),
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
                    ),
                    pw.SizedBox(height: 4),
                    pw.BarcodeWidget(
                      barcode: pw.Barcode.code128(),
                      data: ligne['code'].toString(),
                      width: 48 * PdfPageFormat.mm,
                      height: 18 * PdfPageFormat.mm,
                    ),
                    pw.Text(ligne['code'].toString()),
                  ],
                ),
              ),
            ),
          );
        }
      }
      final bytes = await document.save();
      final imprime = await Printing.layoutPdf(
        name: 'retour-${widget.commande['reference']}.pdf',
        onLayout: (_) async => bytes,
      );
      if (!imprime) return;
      await Supa.terminerImpressionRetourCommandeVente(
        widget.commande['id'].toString(),
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Étiquettes imprimées, stock réintégré et vente annulée.',
          ),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de terminer le retour : $error')),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  Future<void> _terminer() async {
    if (_paiement == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sélectionnez le paiement encaissé.'),
        ),
      );
      return;
    }
    setState(() => _actionEnCours = true);
    try {
      await Supa.confirmerLivraisonCommandeVente(
        widget.commande['id'].toString(),
        _paiement!,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Livraison confirmée et vente enregistrée.'),
          backgroundColor: vertC,
        ),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de confirmer la livraison : $error'),
        ),
      );
    } finally {
      if (mounted) setState(() => _actionEnCours = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final commande = widget.commande;
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: Text(commande['reference'].toString()),
        backgroundColor: bleuNuit,
        foregroundColor: Colors.white,
      ),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          commande['client'].toString(),
                          style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        if ((commande['client_telephone'] ?? '')
                            .toString()
                            .isNotEmpty)
                          Text('Téléphone : ${commande['client_telephone']}'),
                        Text('Adresse : ${commande['adresse_livraison']}'),
                        const Divider(),
                        _StatutCommandeVente(
                          statut: _statutAffiche(
                            commande['statut'].toString(),
                            (_livraison?['statut'] ?? _suivi?['livraison_statut'])
                                ?.toString(),
                          ),
                        ),
                        for (final ligneSuivi in _lignesSuiviCommande(_suivi))
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(ligneSuivi),
                          ),
                        if (_retourDemande &&
                            (commande['motif_retour'] ?? '')
                                .toString()
                                .isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text('Motif du retour : ${commande['motif_retour']}'),
                        ],
                        if ((commande['annulee_le'] ?? '')
                            .toString()
                            .isNotEmpty)
                          Text('Annulée le : ${commande['annulee_le']}'),
                        _total('Marchandise', commande['montant_marchandise']),
                        _total('Livraison', commande['frais_livraison']),
                        _total('TOTAL FIXE', commande['total'], bold: true),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                for (final ligne in _lignes)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              ArticleImage(
                                chemin: ligne['image_produit_url']?.toString(),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      ligne['produit'].toString(),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    Text('Code-barres : ${ligne['code']}'),
                                    Text('Quantité : ${ligne['quantite']}'),
                                    if (_attenteValidation && _proprietaire)
                                      TextFormField(
                                        controller:
                                            _prixControllers[ligne['id']
                                                .toString()],
                                        keyboardType: TextInputType.number,
                                        decoration: const InputDecoration(
                                          labelText: 'Prix de vente validé',
                                          suffixText: 'FCFA',
                                        ),
                                        validator: (value) {
                                          final prix = int.tryParse(
                                            value?.trim() ?? '',
                                          );
                                          return prix == null || prix < 0
                                              ? 'Prix invalide'
                                              : null;
                                        },
                                      )
                                    else
                                      Text(
                                        'Prix de vente : ${ligne['prix_unitaire']} FCFA',
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if ((ligne['photo_retour_url'] ?? '')
                              .toString()
                              .isNotEmpty) ...[
                            const Divider(),
                            const Text('Photo du produit retourné'),
                            const SizedBox(height: 6),
                            ArticleImage(
                              chemin: ligne['photo_retour_url'].toString(),
                              taille: 120,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (_attenteValidation && _proprietaire) ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _fraisLivraisonCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Coût de livraison validé (FCFA)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Attribuer le suivi de la commande à',
                    style: TextStyle(fontWeight: FontWeight.w900, fontSize: 17),
                  ),
                  if (_employes.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        'Aucun gestionnaire ou vendeur actif à affecter.',
                      ),
                    ),
                  for (final employe in _employes)
                    CheckboxListTile(
                      value: _assignees.contains(employe.id),
                      title: Text('${employe.prenom} ${employe.nom}'),
                      subtitle: Text(employe.role),
                      onChanged: (value) => setState(() {
                        if (value == true) {
                          _assignees.add(employe.id);
                        } else {
                          _assignees.remove(employe.id);
                        }
                      }),
                    ),
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Après validation, les livreurs actifs recevront une alerte sonore ou vibrante : 10 minutes pour accepter, puis 2 heures pour livrer. Le premier à accepter prendra la livraison.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                  FilledButton(
                    onPressed: _actionEnCours ? null : _validerCommande,
                    child: Text(
                      _actionEnCours
                          ? 'VALIDATION...'
                          : 'VALIDER ET ENVOYER POUR LIVRAISON',
                    ),
                  ),
                ],
                if (_retourDemande && _proprietaire) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _actionEnCours
                        ? null
                        : () => _deciderRetour(true),
                    icon: const Icon(Icons.qr_code_2),
                    label: const Text('AUTORISER L’IMPRESSION DES ÉTIQUETTES'),
                  ),
                  OutlinedButton(
                    onPressed: _actionEnCours
                        ? null
                        : () => _deciderRetour(false),
                    child: const Text('REFUSER LE RETOUR'),
                  ),
                ],
                if (_impressionRetour && !_proprietaire) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _actionEnCours ? null : _imprimerRetour,
                    icon: const Icon(Icons.print),
                    label: const Text(
                      'IMPRIMER LES ÉTIQUETTES ET TERMINER LE RETOUR',
                    ),
                  ),
                  const Text(
                    'Après confirmation de l’impression, le stock sera réintégré et la vente annulée.',
                    textAlign: TextAlign.center,
                  ),
                ],
                if (_ouverte &&
                    (widget.role == 'PROPRIETAIRE' ||
                        widget.role == 'GESTIONNAIRE') &&
                    (_livraison?['statut'] == 'EXPIREE' ||
                        _livraison?['statut'] == 'NON_LIVREE')) ...[
                  if (_livraison?['statut'] == 'NON_LIVREE' ||
                      (_livraison?['reactivation_count'] as num? ?? 0) == 0)
                    OutlinedButton.icon(
                      onPressed: _actionEnCours ? null : _reactiverLivraison,
                      icon: const Icon(Icons.restart_alt),
                      label: const Text('RÉACTIVER LA LIVRAISON'),
                    ),
                  OutlinedButton.icon(
                    onPressed: _actionEnCours ? null : _annulerCommandeNonLivree,
                    icon: const Icon(Icons.cancel_outlined),
                    label: const Text('ANNULER LA COMMANDE'),
                  ),
                ],
                if (_peutAccepterLivraison) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _actionEnCours ? null : _accepterLivraison,
                    icon: const Icon(Icons.delivery_dining),
                    label: const Text('ACCEPTER DE LIVRER'),
                  ),
                ],
                if (_jeLivre) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: _actionEnCours
                        ? null
                        : () => _terminerMaLivraison(true),
                    icon: const Icon(Icons.check),
                    label: const Text('LIVRÉE'),
                  ),
                  OutlinedButton(
                    onPressed: _actionEnCours
                        ? null
                        : () => _terminerMaLivraison(false),
                    child: const Text('NON LIVRÉE'),
                  ),
                ],
                if (_ouverte &&
                    _livraison != null &&
                    _livraison?['statut'] != 'LIVREE') ...[
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Après confirmation de la livraison, sélectionnez le mode de paiement encaissé pour enregistrer la vente.',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
                if (commande['statut'] == 'LIVREE' && !_proprietaire) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    // Grisé: le système n'accepte pas de retour une fois livrée.
                    onPressed:
                        (_actionEnCours || commande['statut'] == 'LIVREE')
                        ? null
                        : _demanderRetour,
                    icon: const Icon(Icons.assignment_return),
                    label: const Text('DEMANDER LE RETOUR DE LA VENTE'),
                  ),
                ],
                if (_ouverte &&
                    (_livraison == null ||
                        _livraison?['statut'] == 'LIVREE')) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    initialValue: _paiement,
                    decoration: const InputDecoration(
                      labelText: 'Paiement encaissé',
                      border: OutlineInputBorder(),
                    ),
                    hint: const Text('Choisir le mode de paiement'),
                    items: const [
                      DropdownMenuItem(
                        value: 'ESPECES',
                        child: Text('Espèces'),
                      ),
                      DropdownMenuItem(
                        value: 'MOMO',
                        child: Text('Mobile Money'),
                      ),
                      DropdownMenuItem(
                        value: 'ORANGE_MONEY',
                        child: Text('Orange Money'),
                      ),
                    ],
                    onChanged: (value) =>
                        setState(() => _paiement = value),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _actionEnCours || _paiement == null
                        ? null
                        : _terminer,
                    style: FilledButton.styleFrom(
                      backgroundColor: vertC,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                    child: _actionEnCours
                        ? const CircularProgressIndicator()
                        : const Text('ENREGISTRER LE PAIEMENT ET LA LIVRAISON'),
                  ),
                ],
              ],
            ),
    );
  }

  Widget _total(String label, Object? amount, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontWeight: bold ? FontWeight.w900 : null),
            ),
          ),
          Text(
            '${amount ?? 0} FCFA',
            style: TextStyle(fontWeight: bold ? FontWeight.w900 : null),
          ),
        ],
      ),
    );
  }
}

class _StatutCommandeVente extends StatelessWidget {
  const _StatutCommandeVente({required this.statut});

  final String statut;

  @override
  Widget build(BuildContext context) {
    final couleur = switch (statut) {
      'A_VALIDER' || 'RETOUR_DEMANDE' => Colors.deepOrange,
      'EN_ATTENTE' => Colors.orange.shade800,
      'EN_LIVRAISON' => bleuC,
      'NON_LIVREE' || 'EXPIREE' => Colors.red,
      'EN_PAIEMENT' => Colors.amber.shade800,
      'LIVREE' => vertC,
      'IMPRESSION_CODE_BARRE' => Colors.purple,
      'ANNULEE' => Colors.red,
      _ => Colors.grey,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: couleur.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        _libelleStatut(statut),
        style: TextStyle(
          color: couleur,
          fontSize: 11,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

String _statutAffiche(String statut, String? livraisonStatut) {
  if (statut != 'EN_LIVRAISON') return statut;
  return switch (livraisonStatut) {
    'NON_LIVREE' => 'NON_LIVREE',
    'EXPIREE' => 'EXPIREE',
    'LIVREE' => 'EN_PAIEMENT',
    _ => statut,
  };
}

String _libelleStatut(String statut) => switch (statut) {
  'A_VALIDER' => 'À valider',
  'EN_ATTENTE' => 'En attente',
  'EN_LIVRAISON' => 'En livraison',
  'NON_LIVREE' => 'Non livrée',
  'EXPIREE' => 'Expirée',
  'EN_PAIEMENT' => 'En paiement',
  'LIVREE' => 'Livrée',
  'RETOUR_DEMANDE' => 'Retour à valider',
  'IMPRESSION_CODE_BARRE' => 'Impression code-barres',
  'ANNULEE' => 'Annulée',
  'TOUS' => 'Toutes',
  _ => statut,
};
