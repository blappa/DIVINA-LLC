import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import 'package:divina_shopping/app.dart';
import 'article_image.dart';
import 'vendeuse.dart';
import 'statistiques.dart';
import 'approvisionnement.dart';
import 'supabase_service.dart';
import 'commandes_fournisseur.dart';
import 'commandes_vente.dart';
import 'simulation_objectif.dart';
import 'notifications_employes.dart';
import 'ventes_jour.dart';
import 'articles_stock.dart';
import 'fournisseurs.dart';
import 'reimpression_etiquettes.dart';
import 'livreur.dart';
import 'promotions.dart';
import 'xlsx_import.dart';

int _entier(Object? valeur) => valeur is num ? valeur.toInt() : 0;

class ProprietairePage extends StatefulWidget {
  const ProprietairePage({super.key});
  @override
  State<ProprietairePage> createState() => _P();
}

class _P extends State<ProprietairePage> with WidgetsBindingObserver {
  String filtre = 'TOUS', rech = '';
  bool enLigne = true;
  bool synchronisationEnCours = false;
  bool notificationsEnCours = false;
  int commandesFournisseursEnAttente = 0;
  int livraisonsEnAttente = 0;
  StreamSubscription<List<ConnectivityResult>>? _connectivite;
  Timer? _suiviObjectifTimer;
  Timer? _notificationsTimer;
  final ScrollController _dashboardScrollController = ScrollController();
  final GlobalKey _employesSectionKey = GlobalKey();
  String derniereSynchro = '29/11/2026 - 14:32';
  int navIndex = 0; // 0=Dashboard, 1=Statistiques, 2=Employes

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_actualiserNotifications());
    _programmerSuiviObjectif();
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
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_connectivite?.cancel());
    _suiviObjectifTimer?.cancel();
    _notificationsTimer?.cancel();
    _dashboardScrollController.dispose();
    super.dispose();
  }

  void _programmerSuiviObjectif() {
    final maintenant = DateTime.now();
    final prochainJour = DateTime(
      maintenant.year,
      maintenant.month,
      maintenant.day + 1,
      0,
      1,
    );
    _suiviObjectifTimer = Timer(prochainJour.difference(maintenant), () {
      if (!mounted) return;
      unawaited(_actualiserNotifications());
      _programmerSuiviObjectif();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_actualiserNotifications());
    }
  }

  Future<void> _actualiserNotifications() async {
    if (notificationsEnCours) return;
    notificationsEnCours = true;
    try {
      final commandesFournisseurs = await Supa.getCommandesFournisseurs();
      final livraisons = await Supa.getCommandesVente();
      await notifierNouveauxCodesBarres();
      await synchroniserObjectifEtNotifier();
      if (!mounted) return;
      setState(() {
        commandesFournisseursEnAttente = commandesFournisseurs
            .where(
              (commande) =>
                  commande['statut'] == 'EN_ATTENTE' ||
                  commande['statut'] == 'PARTIELLE',
            )
            .length;
        livraisonsEnAttente = livraisons
            .where(
              (commande) =>
                  commande['statut'] == 'EN_ATTENTE' ||
                  commande['statut'] == 'EN_LIVRAISON' ||
                  commande['statut'] == 'A_VALIDER' ||
                  commande['statut'] == 'RETOUR_DEMANDE' ||
                  commande['statut'] == 'IMPRESSION_CODE_BARRE',
            )
            .length;
      });
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de synchroniser les notifications : $error',
            ),
          ),
        );
      }
    } finally {
      notificationsEnCours = false;
    }
  }

  Future<void> nouvelleCommandeVente() async {
    final enregistrer = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => const NouvelleCommandeVentePage(role: 'PROPRIETAIRE'),
      ),
    );
    if (enregistrer == true && mounted) {
      await ouvrirCommandesVente();
    }
  }

  Future<void> ouvrirCommandesVente() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => const CommandesVentePage(role: 'PROPRIETAIRE'),
      ),
    );
    if (mounted) await _actualiserNotifications();
  }

  Future<void> modifierCodeBarres(Produit produit) async {
    final confirmer = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Générer un nouveau code-barres ?'),
        content: Text(
          'Le code actuel de ${produit.nom} sera remplacé et les vendeurs et gestionnaires seront notifiés.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('GÉNÉRER'),
          ),
        ],
      ),
    );
    if (confirmer != true) return;
    try {
      final nouveauCode = await Supa.regenererCodeBarresArticle(produit.code);
      if (!mounted) return;
      setState(() => produit.code = nouveauCode);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Nouveau code-barres : $nouveauCode. Les employés ont été notifiés.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de modifier le code-barres : $error'),
        ),
      );
    }
  }

  int get ventesTotal {
    int s = 0;
    for (var v in ventesProduitsDuJour(Donnees.ventesJour)) {
      s += _entier(v['total']);
    }
    return s;
  }

  int get coutTotal {
    int s = 0;
    for (var v in ventesProduitsDuJour(Donnees.ventesJour)) {
      s += _entier(v['cout']);
    }
    return s;
  }

  int get depensesTotal {
    int s = 0;
    for (var d in depensesValideesDuJour(Donnees.depenses)) {
      s += _entier(d['montant']);
    }
    return s;
  }

  int get fraisLivraisonTotal => fraisLivraisonDuJour(
    Donnees.ventesJour,
  ).fold<int>(0, (total, vente) => total + _entier(vente['total']));

  int get profitJour => ventesTotal - coutTotal;
  int get beneficeNetJour => profitJour - depensesTotal;
  double get marge => ventesTotal == 0 ? 0 : profitJour / ventesTotal * 100;
  int get caMoisActuel =>
      Donnees.caMois.isEmpty ? 0 : _entier(Donnees.caMois.last['ca']);
  int get caMoisPrec => Donnees.caMois.length < 2
      ? 0
      : _entier(Donnees.caMois[Donnees.caMois.length - 2]['ca']);
  double get evolMois =>
      caMoisPrec == 0 ? 0 : (caMoisActuel - caMoisPrec) / caMoisPrec * 100;
  int get beneficeMois => caMoisActuel - depensesTotal * 30;

  String get topProduit {
    final ventes = ventesProduitsDuJour(Donnees.ventesJour);
    if (ventes.isEmpty) return 'Aucune vente';
    Map<String, int> q = {}, ca = {};
    for (var v in ventes) {
      String p = v['produit'];
      q[p] = (q[p] ?? 0) + _entier(v['qte']);
      ca[p] = (ca[p] ?? 0) + _entier(v['total']);
    }
    String top = q.entries.reduce((a, b) => a.value > b.value ? a : b).key;
    return '$top - ${q[top]} ventes - ${ca[top]} FCFA';
  }

  String get topClient {
    final ventes = ventesProduitsDuJour(Donnees.ventesJour);
    if (ventes.isEmpty) return 'Aucun client';
    Map<String, int> nb = {}, tot = {};
    for (var v in ventes) {
      String c = v['client'];
      nb[c] = (nb[c] ?? 0) + 1;
      tot[c] = (tot[c] ?? 0) + _entier(v['total']);
    }
    String top = tot.entries.reduce((a, b) => a.value > b.value ? a : b).key;
    return '$top - ${nb[top]} achats - ${tot[top]} FCFA';
  }

  Future<void> sync() async {
    if (synchronisationEnCours) return;
    setState(() => synchronisationEnCours = true);
    try {
      Donnees.produits = await Supa.getArticles();
      Donnees.ventesJour = await Supa.getVentes();
      Donnees.depenses = await Supa.getDepenses();
      Donnees.approvisionnements = await Supa.getApprovisionnements();
      GestionEmployes.liste = await Supa.getEmployes();
      await _actualiserNotifications();
      if (!mounted) return;
      setState(() {
        enLigne = true;
        derniereSynchro = 'Maintenant';
        synchronisationEnCours = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Synchronisation reussie !'),
          backgroundColor: Colors.green,
        ),
      );
    } catch (error) {
      if (!mounted) return;
      setState(() {
        enLigne = false;
        synchronisationEnCours = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Synchronisation impossible : $error'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  void depense() => unawaited(_ajouterDepense());

  Future<void> _ajouterDepense() async {
    final saisie = await saisirNouvelleDepense(context);
    if (saisie == null) return;
    try {
      await Supa.ajouterDepense(saisie.libelle, saisie.montant);
      Donnees.depenses = await Supa.getDepenses();
      if (!mounted) return;
      setState(() {});
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Dépense enregistrée et validée.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’enregistrer la dépense : $error'),
          backgroundColor: Colors.red,
        ),
      );
    }
  }

  Future<void> appro() async {
    await _approvisionner();
  }

  Future<void> _approvisionner({Produit? produitInitial}) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => ApprovisionnementPage(
          role: 'Propriétaire',
          produitInitial: produitInitial,
        ),
      ),
    );
    if (!mounted) return;
    setState(() {});
    await _actualiserNotifications();
  }

  Future<void> creerArticle() async {
    final formulaire = GlobalKey<FormState>();
    final code = TextEditingController();
    final description = TextEditingController();
    final prixAchat = TextEditingController();
    XFile? photo;
    Uint8List? photoOctets;

    try {
      final fournisseurs = await Supa.getFournisseurs();
      if (!mounted) return;
      if (fournisseurs.isEmpty) {
        throw StateError('Aucun fournisseur actif n’est disponible.');
      }
      var fournisseurChoisi = fournisseurs.first;
      final navigator = Navigator.of(context);
      final route = DialogRoute<Map<String, Object?>>(
        context: context,
        themes: InheritedTheme.capture(from: context, to: navigator.context),
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: const Text('Créer un article'),
            content: SizedBox(
              width: 420,
              child: Form(
                key: formulaire,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: code,
                        decoration: InputDecoration(
                          labelText: 'Code-barres',
                          hintText: 'Laisser vide pour générer un code unique',
                          suffixIcon: IconButton(
                            onPressed: () => genererCodeBarres(code),
                            tooltip: 'Générer un code-barres',
                            icon: const Icon(Icons.qr_code),
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          if (photoOctets != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.memory(
                                photoOctets!,
                                width: 64,
                                height: 64,
                                fit: BoxFit.cover,
                              ),
                            )
                          else
                            const ArticleImage(chemin: null, taille: 64),
                          const SizedBox(width: 12),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final nouvellePhoto = await ImagePicker()
                                    .pickImage(
                                      source: ImageSource.gallery,
                                      imageQuality: 85,
                                      maxWidth: 1400,
                                    );
                                if (nouvellePhoto == null) return;
                                final octets = await nouvellePhoto
                                    .readAsBytes();
                                setDialogState(() {
                                  photo = nouvellePhoto;
                                  photoOctets = octets;
                                });
                              },
                              icon: const Icon(Icons.image_outlined),
                              label: const Text('Photo (facultative)'),
                            ),
                          ),
                        ],
                      ),
                      TextFormField(
                        controller: description,
                        decoration: const InputDecoration(
                          labelText: 'Description de l’article',
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'La description est obligatoire'
                            : null,
                      ),
                      DropdownButtonFormField<String>(
                        initialValue: fournisseurChoisi,
                        decoration: const InputDecoration(
                          labelText: 'Fournisseur',
                        ),
                        items: fournisseurs
                            .map(
                              (nom) => DropdownMenuItem(
                                value: nom,
                                child: Text(nom),
                              ),
                            )
                            .toList(),
                        onChanged: (value) {
                          if (value != null) fournisseurChoisi = value;
                        },
                        validator: (value) =>
                            value == null ? 'Sélectionne un fournisseur' : null,
                      ),
                      TextFormField(
                        controller: prixAchat,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Prix d’achat (FCFA)',
                        ),
                        validator: (value) =>
                            _validerEntierNonNegatif(value, 'Le prix d’achat'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: () {
                  if (!formulaire.currentState!.validate()) return;
                  Navigator.pop(dialogContext, {
                    'code': code.text.trim(),
                    'description': description.text.trim(),
                    'prixAchat': prixAchat.text.trim(),
                    'fournisseur': fournisseurChoisi,
                    'photo': photo,
                  });
                },
                child: const Text('ENREGISTRER'),
              ),
            ],
          ),
        ),
      );
      final valeurs = await navigator.push(route);
      await route.completed;
      if (!mounted) return;
      if (valeurs == null) return;

      var article = await Supa.creerArticle(
        code: valeurs['code']! as String,
        description: valeurs['description']! as String,
        prixAchat: int.parse(valeurs['prixAchat']! as String),
        fournisseur: valeurs['fournisseur']! as String,
      );
      final image = valeurs['photo'] as XFile?;
      if (image != null) {
        String? chemin;
        try {
          chemin = await _televerserPhotoArticle(article.code, image);
          article = await Supa.modifierArticle(
            code: article.code,
            nom: article.nom,
            prixAchat: article.prixAchat,
            prixVente: article.prixVente,
            imageUrl: chemin,
          );
        } catch (error) {
          if (chemin != null) await Supa.supprimerImage(chemin);
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  'Article créé, mais la photo n’a pas été enregistrée : $error',
                ),
              ),
            );
          }
        }
      }
      if (!mounted) return;
      setState(() => Donnees.produits.add(article));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Article enregistré avec un code-barres unique.'),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de créer l’article : $error')),
      );
    } finally {
      code.dispose();
      description.dispose();
      prixAchat.dispose();
    }
  }

  Future<String> _televerserPhotoArticle(String code, XFile photo) async {
    final extension = photo.name.split('.').last.toLowerCase();
    final typeContenu = switch (extension) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => 'image/jpeg',
    };
    final chemin =
        'articles/$code/${DateTime.now().microsecondsSinceEpoch}.$extension';
    await Supa.televerserImage(
      chemin: chemin,
      contenu: await photo.readAsBytes(),
      typeContenu: typeContenu,
    );
    return chemin;
  }

  Future<void> importerArticlesExcel() async {
    try {
      final selection = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['xlsx'],
      );
      if (selection == null) return;
      final bytes = await selection.readAsBytes();
      if (bytes.isEmpty) {
        throw StateError('Le fichier Excel est vide ou illisible.');
      }

      final produits = lireProduitsExcel(bytes);
      final imagesTeleversees = <String>[];
      var importEnregistre = false;
      try {
        final lignes = <Map<String, dynamic>>[];
        for (final produit in produits) {
          String? imageUrl;
          if (produit.image != null && produit.extensionImage != null) {
            final codeFichier = produit.code.replaceAll(
              RegExp(r'[^A-Za-z0-9_-]'),
              '_',
            );
            final extension = produit.extensionImage!;
            final chemin =
                'articles/import/${codeFichier}_${DateTime.now().microsecondsSinceEpoch}.$extension';
            await Supa.televerserImage(
              chemin: chemin,
              contenu: produit.image!,
              typeContenu: extension == 'png' ? 'image/png' : 'image/jpeg',
            );
            imagesTeleversees.add(chemin);
            imageUrl = chemin;
          }
          lignes.add({
            'code': produit.code,
            'nom': produit.nom,
            'quantite': produit.quantite,
            'prix_achat': produit.prixAchat,
            'prix_vente': produit.prixVente,
            'image_url': imageUrl,
          });
        }

        final nombre = await Supa.importerArticles(lignes);
        importEnregistre = true;
        try {
          Donnees.produits = await Supa.getArticles();
          if (mounted) setState(() {});
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('$nombre article(s) importé(s) avec succès.'),
              backgroundColor: vertC,
            ),
          );
        } catch (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '$nombre article(s) importé(s), mais la liste n’a pas pu être actualisée : $error',
              ),
            ),
          );
        }
      } catch (error) {
        final erreursNettoyage = <String>[];
        if (!importEnregistre) {
          for (final chemin in imagesTeleversees) {
            try {
              await Supa.supprimerImage(chemin);
            } catch (erreur) {
              erreursNettoyage.add('$chemin : $erreur');
            }
          }
        }
        if (!mounted) return;
        final detailNettoyage = erreursNettoyage.isEmpty
            ? ''
            : '\nNettoyage incomplet : ${erreursNettoyage.join('; ')}';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Import Excel impossible : $error$detailNettoyage'),
          ),
        );
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de lire le fichier Excel : $error')),
      );
    }
  }

  Future<void> modifierArticle(Produit article) async {
    final formulaire = GlobalKey<FormState>();
    final nom = TextEditingController(text: article.nom);
    final prixAchat = TextEditingController(text: '${article.prixAchat}');
    final prixVente = TextEditingController(text: '${article.prixVente}');
    XFile? nouvellePhoto;
    Uint8List? nouvellePhotoOctets;
    var retirerPhoto = false;
    try {
      final navigator = Navigator.of(context);
      final route = DialogRoute<Map<String, Object?>>(
        context: context,
        themes: InheritedTheme.capture(from: context, to: navigator.context),
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) => AlertDialog(
            title: Text('Modifier ${article.nom}'),
            content: SizedBox(
              width: 420,
              child: Form(
                key: formulaire,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: nom,
                        decoration: const InputDecoration(
                          labelText: 'Nom / description',
                        ),
                        validator: (value) =>
                            value == null || value.trim().isEmpty
                            ? 'Le nom est obligatoire'
                            : null,
                      ),
                      TextFormField(
                        controller: prixAchat,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Prix d’achat (FCFA)',
                        ),
                        validator: (value) =>
                            _validerEntierNonNegatif(value, 'Le prix d’achat'),
                      ),
                      TextFormField(
                        controller: prixVente,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Prix de vente par défaut (FCFA)',
                        ),
                        validator: (value) =>
                            _validerEntierNonNegatif(value, 'Le prix de vente'),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          if (nouvellePhotoOctets != null)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
                              child: Image.memory(
                                nouvellePhotoOctets!,
                                width: 64,
                                height: 64,
                                fit: BoxFit.cover,
                              ),
                            )
                          else
                            ArticleImage(
                              chemin: retirerPhoto ? null : article.imageUrl,
                              taille: 64,
                            ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () async {
                                final photo = await ImagePicker().pickImage(
                                  source: ImageSource.gallery,
                                  imageQuality: 85,
                                  maxWidth: 1400,
                                );
                                if (photo == null) return;
                                setDialogState(() {
                                  nouvellePhoto = photo;
                                  retirerPhoto = false;
                                });
                                nouvellePhotoOctets = await photo.readAsBytes();
                                setDialogState(() {});
                              },
                              icon: const Icon(Icons.image_outlined),
                              label: const Text('Changer la photo'),
                            ),
                          ),
                        ],
                      ),
                      if (article.imageUrl != null || nouvellePhoto != null)
                        TextButton.icon(
                          onPressed: () => setDialogState(() {
                            nouvellePhoto = null;
                            nouvellePhotoOctets = null;
                            retirerPhoto = true;
                          }),
                          icon: const Icon(Icons.delete_outline),
                          label: const Text('Retirer la photo'),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext),
                child: const Text('ANNULER'),
              ),
              FilledButton(
                onPressed: () {
                  if (!formulaire.currentState!.validate()) return;
                  Navigator.pop(dialogContext, {
                    'nom': nom.text.trim(),
                    'prixAchat': prixAchat.text.trim(),
                    'prixVente': prixVente.text.trim(),
                    'retirerPhoto': retirerPhoto,
                    'photo': nouvellePhoto,
                  });
                },
                child: const Text('ENREGISTRER'),
              ),
            ],
          ),
        ),
      );
      final valeurs = await navigator.push(route);
      await route.completed;
      if (!mounted) return;
      if (valeurs == null) return;

      final photo = valeurs['photo'] as XFile?;
      var photoUrl = retirerPhoto ? null : article.imageUrl;
      String? nouveauChemin;
      if (photo != null) {
        nouveauChemin = await _televerserPhotoArticle(article.code, photo);
        photoUrl = nouveauChemin;
      }
      try {
        final articleModifie = await Supa.modifierArticle(
          code: article.code,
          nom: valeurs['nom']! as String,
          prixAchat: int.parse(valeurs['prixAchat']! as String),
          prixVente: int.parse(valeurs['prixVente']! as String),
          imageUrl: photoUrl,
        );
        if (!mounted) return;
        setState(() {
          final index = Donnees.produits.indexWhere(
            (element) => element.code == article.code,
          );
          if (index >= 0) Donnees.produits[index] = articleModifie;
        });
      } catch (_) {
        if (nouveauChemin != null) await Supa.supprimerImage(nouveauChemin);
        rethrow;
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible de modifier l’article : $error')),
      );
    } finally {
      nom.dispose();
      prixAchat.dispose();
      prixVente.dispose();
    }
  }

  String? _validerEntierNonNegatif(String? valeur, String champ) {
    final nombre = int.tryParse(valeur?.trim() ?? '');
    if (nombre == null || nombre < 0) {
      return '$champ doit être un nombre positif ou nul';
    }
    return null;
  }

  void genererCodeBarres(TextEditingController code) {
    final random = Random.secure();
    final chiffres = List.generate(12, (_) => random.nextInt(10));
    final somme = chiffres.indexed.fold<int>(
      0,
      (total, chiffre) => total + chiffre.$2 * (chiffre.$1.isOdd ? 3 : 1),
    );
    final cle = (10 - somme % 10) % 10;
    code.text = '${chiffres.join()}$cle';
  }

  Future<void> ouvrirMenuAdmin(String entree) async {
    Navigator.pop(context);
    switch (entree) {
      case 'Tableau de bord':
        return;
      case 'Articles & stock':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ArticlesStockPage(
              role: 'PROPRIETAIRE',
              onCreateArticle: creerArticle,
              onImportProducts: importerArticlesExcel,
            ),
          ),
        );
        return;
      case 'Fournisseurs':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const FournisseursPage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Réimprimer étiquette':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                const ReimpressionEtiquettesPage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Historique des livraisons':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const LivreurPage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Ventes du jour':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => VentesJourPage(onRapport: rapport)),
        );
        return;
      case 'Dépenses du jour':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const DepensesJourPage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Vendre':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const VendeusePage()),
        );
        return;
      case 'Approvisionner le stock':
        appro();
        return;
      case 'Commandes fournisseurs':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                const CommandesFournisseurPage(role: 'PROPRIETAIRE'),
          ),
        );
        if (mounted) await _actualiserNotifications();
        return;
      case 'Commandes de vente':
        await ouvrirCommandesVente();
        return;
      case 'Simulation d’objectif':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const SimulationObjectifPage()),
        );
        return;
      case 'Statistiques':
        await Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => const StatistiquesPage()),
        );
        return;
      case 'Promotions':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => const PromotionsPage(role: 'PROPRIETAIRE'),
          ),
        );
        return;
      case 'Créer un profil / Utilisateurs':
        employe(null);
        return;
      case 'Synchronisation des données':
        await sync();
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

  void rapport() {
    showDialog(
      context: context,
      builder: (x) => AlertDialog(
        title: const Text('RAPPORT DU JOUR'),
        content: Text(
          'Ventes produits : $ventesTotal FCFA\nFrais de livraison (livreur) : $fraisLivraisonTotal FCFA\nCout : $coutTotal FCFA\nProfit : $profitJour FCFA\nDepenses : $depensesTotal FCFA\nBenefice Net : $beneficeNetJour FCFA\nNb ventes : ${ventesProduitsDuJour(Donnees.ventesJour).length}',
        ),
        actions: [
          ElevatedButton(
            onPressed: () => Navigator.pop(x),
            child: const Text('FERMER'),
          ),
        ],
      ),
    );
  }

  Future<void> envoyerLienReinitialisation(Employe personne) async {
    if (personne.email.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Aucune adresse e-mail n’est enregistrée pour cet employé.',
          ),
        ),
      );
      return;
    }
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Réinitialiser le mot de passe'),
        content: Text(
          'Choisis comment transmettre le lien à ${personne.prenom}.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('ANNULER'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, 'email'),
            child: const Text('PAR E-MAIL'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'partager'),
            child: const Text('WHATSAPP / AUTRE'),
          ),
        ],
      ),
    );
    if (action == null) return;
    try {
      if (action == 'email') {
        await Supa.demanderLienReinitialisation(personne.email);
      } else {
        final lien = await Supa.creerLienReinitialisationEmploye(personne.id);
        await SharePlus.instance.share(
          ShareParams(
            title: 'Réinitialisation du mot de passe DIVINA LLC',
            text:
                'Bonjour ${personne.prenom}, voici ton lien sécurisé à usage unique pour choisir un nouveau mot de passe :\n$lien',
          ),
        );
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            action == 'email'
                ? 'Lien de réinitialisation envoyé à ${personne.email}.'
                : 'Le lien sécurisé est prêt à être partagé.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d’envoyer le lien : $error')),
      );
    }
  }

  void employe(Employe? e) {
    final pr = TextEditingController(text: e?.prenom ?? '');
    final id = TextEditingController(text: e?.nom ?? '');
    final email = TextEditingController(text: e?.email ?? '');
    String role = e?.role ?? 'VENDEUR';
    showDialog(
      context: context,
      builder: (x) => StatefulBuilder(
        builder: (x, sd) => AlertDialog(
          title: Text(e == null ? 'Nouvel Employé' : 'Modifier ${e.prenom}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: pr,
                decoration: const InputDecoration(labelText: 'Prénom'),
              ),
              TextField(
                controller: id,
                decoration: const InputDecoration(labelText: 'Nom'),
              ),
              TextField(
                controller: email,
                enabled: e == null || e.email.isEmpty,
                keyboardType: TextInputType.emailAddress,
                decoration: InputDecoration(
                  labelText: 'E-mail',
                  helperText: e == null || e.email.isEmpty
                      ? 'Une invitation sera envoyée à cette adresse.'
                      : 'L’e-mail du compte Auth ne se modifie pas ici.',
                ),
              ),
              DropdownButton<String>(
                value: role,
                isExpanded: true,
                items: const [
                  DropdownMenuItem(value: 'VENDEUR', child: Text('VENDEUR')),
                  DropdownMenuItem(
                    value: 'GESTIONNAIRE',
                    child: Text('GESTIONNAIRE'),
                  ),
                  DropdownMenuItem(
                    value: 'PROPRIETAIRE',
                    child: Text('PROPRIETAIRE'),
                  ),
                  DropdownMenuItem(value: 'LIVREUR', child: Text('LIVREUR')),
                ],
                onChanged: (value) => sd(() => role = value ?? 'VENDEUR'),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(x),
              child: const Text('ANNULER'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (pr.text.trim().isEmpty ||
                    id.text.trim().isEmpty ||
                    ((e == null || e.email.isEmpty) &&
                        email.text.trim().isEmpty)) {
                  return;
                }
                try {
                  if (e == null) {
                    final nouvelEmploye = Employe(
                      id: '',
                      prenom: pr.text.trim(),
                      nom: id.text.trim(),
                      email: email.text.trim().toLowerCase(),
                      role: role,
                      actif: true,
                      dateEntree: DateTime.now().toIso8601String().substring(
                        0,
                        10,
                      ),
                    );
                    final employeInvite = await Supa.inviterEmploye(
                      nouvelEmploye,
                    );
                    if (!mounted) return;
                    setState(() => GestionEmployes.liste.add(employeInvite));
                  } else if (e.email.isEmpty && email.text.trim().isNotEmpty) {
                    final employeInvite = await Supa.inviterEmploye(
                      Employe(
                        id: e.id,
                        prenom: pr.text.trim(),
                        nom: id.text.trim(),
                        email: email.text.trim().toLowerCase(),
                        role: role,
                        actif: e.actif,
                        dateEntree: e.dateEntree.isEmpty
                            ? DateTime.now().toIso8601String().substring(0, 10)
                            : e.dateEntree,
                      ),
                    );
                    if (!mounted) return;
                    final index = GestionEmployes.liste.indexOf(e);
                    if (index >= 0) {
                      setState(
                        () => GestionEmployes.liste[index] = employeInvite,
                      );
                    }
                  } else {
                    final ancienNom = e.nom;
                    e.prenom = pr.text.trim();
                    e.nom = id.text.trim();
                    e.role = role;
                    await Supa.modifierEmploye(e, ancienNom: ancienNom);
                    if (!mounted) return;
                    setState(() {});
                  }
                  if (!mounted || !x.mounted) return;
                  Navigator.pop(x);
                } catch (error) {
                  debugPrint('Échec de l’enregistrement de l’employé : $error');
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Impossible d’enregistrer ou d’inviter cet employé',
                      ),
                      backgroundColor: Colors.red,
                    ),
                  );
                }
              },
              child: const Text('ENREGISTRER'),
            ),
          ],
        ),
      ),
    );
  }

  // CENTRÉ : titre + stat centrés
  Widget stat(String t, String v, Color c) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(14),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          t,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.grey, fontSize: 12),
        ),
        const SizedBox(height: 4),
        Text(
          v,
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: c),
        ),
      ],
    ),
  );
  Widget titre(String t) => Center(
    child: Text(
      t,
      textAlign: TextAlign.center,
      style: const TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w900,
        color: bleuNuit,
      ),
    ),
  );

  void onNavTap(int i) {
    if (i == 1) {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const StatistiquesPage()),
      );
      return;
    }
    setState(() => navIndex = i);
    if (i == 0) {
      if (_dashboardScrollController.hasClients) {
        unawaited(
          _dashboardScrollController.animateTo(
            0,
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeInOut,
          ),
        );
      }
      return;
    }
    if (i == 2) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final sectionContext = _employesSectionKey.currentContext;
        if (sectionContext == null) return;
        unawaited(
          Scrollable.ensureVisible(
            sectionContext,
            duration: const Duration(milliseconds: 450),
            curve: Curves.easeInOut,
          ),
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ventesAujourdhui = ventesProduitsDuJour(Donnees.ventesJour);
    final depensesAujourdhui = depensesDuJour(Donnees.depenses);
    List<Employe> lf = GestionEmployes.liste
        .where(
          (e) =>
              (filtre == 'TOUS' || e.role == filtre) &&
              (rech.isEmpty ||
                  e.prenom.toLowerCase().contains(rech.toLowerCase())),
        )
        .toList();
    List<Produit> alertes = Donnees.produits.where((p) => p.stock < 5).toList();
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
        centerTitle: true,
        title: const Text(
          'PROPRIETAIRE - Grace - Yaounde',
          textAlign: TextAlign.center,
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () => fermerSession(context),
          ),
        ],
      ),
      drawer: Drawer(
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            const DrawerHeader(
              decoration: BoxDecoration(color: rougeC),
              child: Text(
                'DIVINA LLC\nADMIN',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
            for (final entree in const [
              ('Tableau de bord', Icons.dashboard),
              ('Vendre', Icons.point_of_sale),
              ('Approvisionner le stock', Icons.inventory),
              ('Commandes fournisseurs', Icons.pending_actions),
              ('Commandes de vente', Icons.local_shipping),
              ('Simulation d’objectif', Icons.track_changes),
              ('Fournisseurs', Icons.local_shipping),
              ('Articles & stock', Icons.category),
              ('Réimprimer étiquette', Icons.local_printshop),
              ('Historique des livraisons', Icons.history),
              ('Ventes du jour', Icons.receipt_long),
              ('Dépenses du jour', Icons.payments),
              ('Statistiques', Icons.bar_chart),
              ('Promotions', Icons.local_offer),
              ('Créer un profil / Utilisateurs', Icons.person_add),
              ('Synchronisation des données', Icons.sync),
            ])
              ListTile(
                leading: Icon(entree.$2),
                title: Text(entree.$1),
                trailing: switch (entree.$1) {
                  'Commandes fournisseurs'
                      when commandesFournisseursEnAttente > 0 =>
                    Badge(label: Text('$commandesFournisseursEnAttente')),
                  'Commandes de vente' when livraisonsEnAttente > 0 => Badge(
                    label: Text('$livraisonsEnAttente'),
                  ),
                  _ => null,
                },
                onTap: () => ouvrirMenuAdmin(entree.$1),
              ),
          ],
        ),
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: navIndex,
        selectedItemColor: rougeC,
        onTap: onNavTap,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.dashboard),
            label: 'Dashboard',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.bar_chart),
            label: 'Statistiques',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.people), label: 'Employés'),
        ],
      ),
      // ===== CENTRÉ ICI =====
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: SingleChildScrollView(
            controller: _dashboardScrollController,
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 112),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: enLigne ? Colors.green.shade50 : Colors.red.shade50,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: enLigne ? Colors.green : Colors.red,
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        enLigne ? Icons.wifi : Icons.wifi_off,
                        color: enLigne ? Colors.green : Colors.red,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              enLigne ? 'EN LIGNE' : 'HORS LIGNE',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: enLigne ? Colors.green : Colors.red,
                              ),
                            ),
                            Text(
                              'Derniere synchro : $derniereSynchro',
                              style: const TextStyle(fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      ElevatedButton(
                        onPressed: synchronisationEnCours ? null : sync,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.black87,
                          foregroundColor: Colors.white,
                        ),
                        child: Text(
                          synchronisationEnCours
                              ? 'EN COURS...'
                              : 'SYNCHRONISER',
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const CommandesFournisseursEnAttenteBanniere(
                  role: 'PROPRIETAIRE',
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  height: 50,
                  child: ElevatedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const StatistiquesPage(),
                      ),
                    ),
                    icon: const Icon(Icons.bar_chart),
                    label: const Text('VOIR STATISTIQUES'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: bleuNuit,
                      foregroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: OutlinedButton.icon(
                    onPressed: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const SimulationObjectifPage(),
                      ),
                    ),
                    icon: const Icon(Icons.track_changes),
                    label: const Text('SIMULATION D’OBJECTIF'),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const VendeusePage(),
                          ),
                        ),
                        icon: const Icon(Icons.point_of_sale),
                        label: const Text('VENDRE'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.black87,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 50),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: appro,
                        icon: const Icon(Icons.inventory),
                        label: const Text('APPROVISIONNER'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: bleuC,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(0, 50),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: depense,
                        icon: const Icon(Icons.money_off),
                        label: const Text('AJOUT DEPENSE'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.orange,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => VentesJourPage(onRapport: rapport),
                          ),
                        ),
                        icon: const Icon(Icons.receipt_long),
                        label: const Text('VENTES DU JOUR'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: vertC,
                          foregroundColor: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                const SizedBox(height: 20),
                titre('AUJOURD HUI'), const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: stat('Ventes Jour', '$ventesTotal FCFA', rougeC),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: stat(
                        'Depenses Jour',
                        '$depensesTotal FCFA',
                        Colors.orange,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: stat(
                        'Profit Jour',
                        '$profitJour FCFA',
                        Colors.green,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: stat(
                        'Marge',
                        '${marge.toStringAsFixed(1)} %',
                        bleuC,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.green,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    'BENEFICE NET DU JOUR : $beneficeNetJour FCFA  (Profit - Depenses)',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 15,
                    ),
                  ),
                ),
                const SizedBox(height: 20),
                titre('DEPENSES DU JOUR'), const SizedBox(height: 10),
                if (depensesAujourdhui.isEmpty)
                  const Text(
                    'Aucune dépense aujourd’hui.',
                    textAlign: TextAlign.center,
                  )
                else
                  _listeAvecDefilement(
                    nombre: depensesAujourdhui.length,
                    hauteurElement: 74,
                    construire: (context, index) {
                      final depense = depensesAujourdhui[index];
                      return Card(
                        child: ListTile(
                          title: Text(
                            depense['libelle']?.toString() ?? 'Dépense',
                          ),
                          subtitle: Text(
                            libelleStatutDepense(depense['statut_validation']),
                          ),
                          trailing: Text(
                            '-${_entier(depense['montant'])} FCFA',
                            style: const TextStyle(
                              color: Colors.red,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 20),
                titre('DERNIERES VENTES DU JOUR'), const SizedBox(height: 10),
                if (ventesAujourdhui.isEmpty)
                  const Text(
                    'Aucune vente aujourd’hui.',
                    textAlign: TextAlign.center,
                  )
                else
                  _listeAvecDefilement(
                    nombre: ventesAujourdhui.length,
                    hauteurElement: 62,
                    construire: (context, index) {
                      final vente = ventesAujourdhui[index];
                      return Card(
                        child: ListTile(
                          title: Text(
                            vente['produit']?.toString() ?? 'Article',
                          ),
                          subtitle: Text(
                            '${vente['qte'] ?? 0} article(s) - ${vente['client'] ?? 'Client'}',
                          ),
                          trailing: Text(
                            '${_entier(vente['total'])} FCFA',
                            style: const TextStyle(fontWeight: FontWeight.bold),
                          ),
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 20),
                titre('TOPS'), const SizedBox(height: 10),
                Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: Colors.amber,
                      child: Icon(Icons.star, color: Colors.white),
                    ),
                    title: const Text('Produit le plus vendu'),
                    subtitle: Text(topProduit),
                  ),
                ),
                Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      backgroundColor: bleuC,
                      child: Icon(Icons.person, color: Colors.white),
                    ),
                    title: const Text('Client le plus fidele'),
                    subtitle: Text(topClient),
                  ),
                ),
                const SizedBox(height: 20),
                titre('CHIFFRE D AFFAIRES DU MOIS'), const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: stat('CA Mois', '$caMoisActuel FCFA', bleuNuit),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: stat(
                        'Mois precedent',
                        '$caMoisPrec FCFA',
                        Colors.grey,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Text(
                        'Evolution : +${evolMois.toStringAsFixed(1)} % vs mois precedent',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: Colors.green,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        'Benefice Net Mois: $beneficeMois FCFA',
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                titre('VENTES PAR VENDEUR'), const SizedBox(height: 10),
                for (var v in GestionEmployes.liste.where(
                  (e) => e.role == 'VENDEUR',
                ))
                  Card(
                    child: ListTile(
                      title: Text(
                        v.prenom,
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '${ventesAujourdhui.where((e) => e['vendeuse'] == v.prenom).length} ventes',
                      ),
                      trailing: Text(
                        '${ventesAujourdhui.where((e) => e['vendeuse'] == v.prenom).fold<int>(0, (s, e) => s + _entier(e['total']))} FCFA',
                        style: const TextStyle(
                          fontWeight: FontWeight.w900,
                          color: vertC,
                        ),
                      ),
                    ),
                  ),
                const SizedBox(height: 20),
                titre('ALERTES STOCK'), const SizedBox(height: 10),
                if (alertes.isEmpty)
                  const Text('Aucune alerte', textAlign: TextAlign.center),
                if (alertes.isNotEmpty)
                  _listeAvecDefilement(
                    nombre: alertes.length,
                    hauteurElement: 68,
                    construire: (context, index) {
                      final produit = alertes[index];
                      return Card(
                        color: const Color(0xFFFFEBEE),
                        child: ListTile(
                          leading: const Icon(Icons.warning, color: Colors.red),
                          title: Text(
                            '${produit.nom} - Stock bas : ${produit.stock}',
                          ),
                          trailing: ElevatedButton(
                            onPressed: () =>
                                _approvisionner(produitInitial: produit),
                            child: const Text('APPRO.'),
                          ),
                        ),
                      );
                    },
                  ),
                const SizedBox(height: 20),
                Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    titre('ARTICLES EN STOCK'),
                    FilledButton.icon(
                      onPressed: creerArticle,
                      icon: const Icon(Icons.add),
                      label: const Text('NOUVEL ARTICLE'),
                      style: FilledButton.styleFrom(
                        backgroundColor: rougeC,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _listeAvecDefilement(
                  nombre: Donnees.produits.length,
                  hauteurElement: 76,
                  construire: (context, index) {
                    final produit = Donnees.produits[index];
                    return Card(
                      child: ListTile(
                        leading: ArticleImage(chemin: produit.imageUrl),
                        onTap: () => modifierArticle(produit),
                        title: Text(
                          produit.nom,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          '${produit.prixVente} FCFA - ${produit.categorie} - Code: ${produit.code}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${produit.stock}',
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: produit.stock < 5
                                    ? Colors.red
                                    : Colors.green,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Modifier l’article',
                              icon: const Icon(Icons.edit_outlined),
                              onPressed: () => modifierArticle(produit),
                            ),
                            IconButton(
                              tooltip: 'Générer un nouveau code-barres',
                              icon: const Icon(Icons.qr_code_2),
                              onPressed: () => modifierCodeBarres(produit),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 20),
                // ===== EMPLOYÉS CENTRÉ =====
                Row(
                  key: _employesSectionKey,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Text(
                      'EMPLOYES',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: bleuNuit,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  onChanged: (v) => setState(() => rech = v),
                  decoration: InputDecoration(
                    hintText: 'Rechercher...',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    fillColor: Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Center(
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 6,
                    children: [
                      ChoiceChip(
                        label: const Text('TOUS'),
                        selected: filtre == 'TOUS',
                        onSelected: (_) => setState(() => filtre = 'TOUS'),
                      ),
                      ChoiceChip(
                        label: const Text('VENDEUR'),
                        selected: filtre == 'VENDEUR',
                        onSelected: (_) => setState(() => filtre = 'VENDEUR'),
                      ),
                      ChoiceChip(
                        label: const Text('GESTIONNAIRE'),
                        selected: filtre == 'GESTIONNAIRE',
                        onSelected: (_) =>
                            setState(() => filtre = 'GESTIONNAIRE'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _listeAvecDefilement(
                  nombre: lf.length,
                  hauteurElement: 82,
                  construire: (context, index) {
                    final personne = lf[index];
                    return Card(
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: personne.role == 'PROPRIETAIRE'
                              ? rougeC
                              : personne.role == 'GESTIONNAIRE'
                              ? vertC
                              : bleuC,
                          child: Text(
                            personne.prenom.isEmpty ? '?' : personne.prenom[0],
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                        title: Text(
                          '${personne.prenom} - ${personne.role}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        subtitle: Text(
                          'Nom: ${personne.nom} | ${personne.email}'
                          '${personne.actif ? '' : '\nAccès bloqué'}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PopupMenuButton<String>(
                              tooltip: 'Actions sur l’employé',
                              onSelected: (action) async {
                                if (action == 'modifier') {
                                  employe(personne);
                                } else if (action == 'basculer_acces') {
                                  final ancien = personne.actif;
                                  personne.actif = !ancien;
                                  try {
                                    await Supa.modifierEmploye(personne);
                                  } catch (error) {
                                    personne.actif = ancien;
                                    if (!mounted) return;
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                          'Impossible de modifier l’accès : $error',
                                        ),
                                      ),
                                    );
                                  }
                                  if (!mounted) return;
                                  setState(() {});
                                } else {
                                  envoyerLienReinitialisation(personne);
                                }
                              },
                              itemBuilder: (context) => [
                                const PopupMenuItem(
                                  value: 'modifier',
                                  child: Text('Modifier'),
                                ),
                                PopupMenuItem(
                                  value: 'basculer_acces',
                                  child: Text(
                                    personne.actif ? 'Bloquer' : 'Activer',
                                  ),
                                ),
                                const PopupMenuItem(
                                  value: 'reinitialiser',
                                  child: Text('Réinitialiser le mot de passe'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: nouvelleCommandeVente,
        backgroundColor: rougeC,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_shopping_cart),
        label: const Text('NOUVELLE COMMANDE'),
      ),
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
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
}
