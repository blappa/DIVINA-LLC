import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'messages_erreur.dart';

import 'package:flutter/foundation.dart' show compute, listEquals;
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:share_plus/share_plus.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show PostgrestException;
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import 'app.dart';
import 'groupes.dart';
import 'heure_cameroun.dart';
import 'liens_partage.dart';
import 'ligne_copiable.dart';
import 'justificatif_paiement.dart';
import 'article_image.dart';
import 'cadre_liste_vide.dart';
import 'choix_ligne_scan.dart';
import 'details_article.dart';
import 'etiquettes_pdf.dart';
import 'galerie_articles.dart';
import 'montants.dart';
import 'prix_achat.dart';
import 'photo_commande.dart';
import 'police_pdf.dart';
import 'position_liste.dart';
import 'recherche_article.dart';
import 'reception_collaborative.dart';
import 'reconnaissance_photo.dart';
import 'selection_fournisseur.dart';
import 'simulation_objectif.dart';
import 'supabase_service.dart';
import 'whatsapp.dart';
import 'vendeuse.dart';
import 'xlsx_export.dart';

const _devisesBon = {'FCFA', 'USD'};

String _referenceFichierBon(String reference) => reference.replaceAll('/', '-');

bool _bonPayePourReception(Map<String, dynamic> bon) =>
    bon.containsKey('paye_localement')
    ? bon['paye_localement'] == true
    : bon['payee'] == true;

bool _bonPayeEtLivre(Map<String, dynamic> bon) =>
    _bonPayePourReception(bon) && bon['livre'] == true;

bool _peutMarquerLivre(Map<String, dynamic> bon) {
  final enReception = ['EN_ATTENTE', 'PARTIELLE'].contains(bon['statut']);
  return enReception &&
      ((_bonPayePourReception(bon) && bon['livre'] != true) ||
          (bon['livraison_reportee'] == true &&
              bon['livraison_complete'] == true &&
              _familleEntierementPayee(bon)));
}

bool _famillePretePourReception(Map<String, dynamic> bon) =>
    _bonPayeEtLivre(bon) ||
    bon['ligne_livree'] == true ||
    bon['sous_bon_livre'] == true;

bool _bonPretPourReception(Map<String, dynamic> bon) =>
    _bonPayeEtLivre(bon) || bon['ligne_livree'] == true;

bool _familleEntierementPayee(Map<String, dynamic> bon) =>
    bon['statut_paiement'] == 'PAYE' ||
    (bon['statut_paiement'] == null && bon['payee'] == true);

class _BadgePaiementFamille extends StatelessWidget {
  const _BadgePaiementFamille({required this.bon});

  final Map<String, dynamic> bon;

  @override
  Widget build(BuildContext context) {
    final libelle =
        bon['livraison_reportee'] == true && bon['statut_paiement'] == 'PAYE'
        ? 'PAYÉE'
        : bon['livraison_partielle'] == true
        ? 'LIVRÉ PARTIEL'
        : switch (bon['statut_paiement']) {
            'PAYE' => 'PAYÉE',
            'PARTIEL' => 'PAIEMENT PARTIEL',
            'NON_PAYE' => 'NON PAYÉE',
            'INCONNU' => 'Statut de paiement indisponible',
            _ =>
              bon['payee'] == true
                  ? 'PAYÉE'
                  : bon['payee'] == false
                  ? 'NON PAYÉE'
                  : 'Statut de paiement indisponible',
          };
    final couleur = switch (libelle) {
      'PAYÉE' => Colors.amber,
      'LIVRÉ PARTIEL' when _familleEntierementPayee(bon) => Colors.amber,
      _ => null,
    };
    return Container(
      padding: couleur == null
          ? EdgeInsets.zero
          : const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: couleur == null
          ? null
          : BoxDecoration(
              color: couleur.shade100,
              borderRadius: BorderRadius.circular(4),
            ),
      child: Text(
        libelle,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          color: couleur?.shade900 ?? Colors.deepOrange,
        ),
      ),
    );
  }
}

class _BadgePaiementSousBon extends StatelessWidget {
  const _BadgePaiementSousBon({required this.bon});

  final Map<String, dynamic> bon;

  @override
  Widget build(BuildContext context) {
    final paye = _bonPayePourReception(bon) || bon['statut_paiement'] == 'PAYE';
    final partiel = bon['statut_paiement'] == 'PARTIEL';
    final payeEtLivre =
        _bonPayeEtLivre(bon) && bon['livraison_reportee'] != true;
    if (!paye && !partiel) return const SizedBox.shrink();
    return Chip(
      label: Text(
        payeEtLivre
            ? 'PAYÉ ET LIVRÉ'
            : paye
            ? 'PAYÉ'
            : 'PAIEMENT PARTIEL',
      ),
      backgroundColor: payeEtLivre
          ? Colors.green.shade100
          : Colors.amber.shade100,
      labelStyle: TextStyle(
        color: payeEtLivre ? Colors.green.shade900 : Colors.amber.shade900,
        fontWeight: FontWeight.w700,
      ),
      visualDensity: VisualDensity.compact,
    );
  }
}

class _DessinReception extends CustomPainter {
  const _DessinReception({required this.actif});

  final bool actif;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 22, size.height / 22);
    final peinture = Paint();
    Color couleur(Color active) => actif ? active : Colors.grey;
    peinture.color = couleur(const Color(0xFFD19A64));
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(1, 5, 17, 15),
        const Radius.circular(1),
      ),
      peinture,
    );
    peinture.color = couleur(const Color(0xFFE9B982));
    canvas.drawPath(
      Path()
        ..moveTo(1, 5)
        ..lineTo(4, 1)
        ..lineTo(15, 1)
        ..lineTo(18, 5)
        ..close(),
      peinture,
    );
    peinture.color = couleur(const Color(0xFF996A45));
    canvas.drawPath(
      Path()
        ..moveTo(8, 1)
        ..lineTo(11, 1)
        ..lineTo(11.5, 8)
        ..lineTo(7.5, 8)
        ..close(),
      peinture,
    );
    peinture.strokeWidth = 1;
    peinture.strokeCap = StrokeCap.round;
    canvas.drawLine(const Offset(3, 15), const Offset(6, 15), peinture);
    canvas.drawLine(const Offset(3, 17), const Offset(6, 17), peinture);
    peinture.color = Colors.white;
    canvas.drawCircle(const Offset(17, 17), 5, peinture);
    peinture.color = couleur(const Color(0xFF16C45D));
    canvas.drawCircle(const Offset(17, 17), 4.4, peinture);
    peinture
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(
      Path()
        ..moveTo(14.8, 17)
        ..lineTo(16.3, 18.5)
        ..lineTo(19.2, 15.5),
      peinture,
    );
  }

  @override
  bool shouldRepaint(covariant _DessinReception ancien) =>
      actif != ancien.actif;
}

class _ListeArticlesFamille<T> extends StatefulWidget {
  const _ListeArticlesFamille({
    required this.articles,
    required this.texteRecherche,
    required this.construire,
    required this.sousBons,
    required this.ouvrirSousBon,
    this.actionsRecherche = const [],
    this.scannerRecherche = true,
    this.scannerActionRecherche,
    this.actionRechercheExterne,
    this.controleurRecherche,
    this.actionsApresScanner = const [],
    this.libelleRecherche = 'Rechercher un article ou un code-barres',
    this.iconeRecherche = Icons.search,
    this.aideRecherche,
  });

  final Iterable<T> articles;
  final String Function(T) texteRecherche;
  final Widget Function(BuildContext, T) construire;
  final List<Map<String, dynamic>> sousBons;
  final Future<void> Function(Map<String, dynamic>)? ouvrirSousBon;
  final List<Widget> actionsRecherche;
  final bool scannerRecherche;
  final Future<void> Function()? scannerActionRecherche;
  final Widget? actionRechercheExterne;
  final TextEditingController? controleurRecherche;
  final List<Widget> actionsApresScanner;
  final String libelleRecherche;
  final IconData iconeRecherche;
  final String? aideRecherche;

  @override
  State<_ListeArticlesFamille<T>> createState() =>
      _ListeArticlesFamilleState<T>();
}

class _ListeArticlesFamilleState<T> extends State<_ListeArticlesFamille<T>> {
  Map<String, List<Map<String, dynamic>>> _lignesSousBons = {};
  String? _erreur;
  bool _chargement = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
  }

  @override
  void didUpdateWidget(covariant _ListeArticlesFamille<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    final anciens = oldWidget.sousBons
        .map((bon) => (bon['id'], bon['updated_at']))
        .toList();
    final actuels = widget.sousBons
        .map((bon) => (bon['id'], bon['updated_at']))
        .toList();
    if (!listEquals(anciens, actuels)) unawaited(_charger());
  }

  Future<void> _charger() async {
    final generation = ++_generation;
    if (widget.sousBons.isEmpty) {
      setState(() {
        _lignesSousBons = {};
        _erreur = null;
        _chargement = false;
      });
      return;
    }
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    try {
      final resultats = await Future.wait(
        widget.sousBons.map((bon) async {
          final id = bon['id']?.toString();
          if (id == null || id.isEmpty) {
            throw StateError('Identifiant du sous-bon indisponible.');
          }
          return MapEntry(id, await Supa.getLignesCommandeFournisseur(id));
        }),
      );
      if (!mounted || generation != _generation) return;
      setState(() {
        _lignesSousBons = Map.fromEntries(resultats);
        _chargement = false;
      });
    } catch (error) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  List<Widget> _resultats(BuildContext context, String recherche) {
    if (recherche.trim().isEmpty) return const [];
    if (_chargement) {
      return [const Text('Recherche dans les sous-bons en cours…')];
    }
    if (_erreur != null) {
      return [
        ListTile(
          title: Text('Recherche dans les sous-bons indisponible : $_erreur'),
          trailing: IconButton(
            tooltip: 'Réessayer la recherche dans les sous-bons',
            onPressed: _charger,
            icon: const Icon(Icons.refresh),
          ),
        ),
      ];
    }
    return [
      for (final bon in widget.sousBons)
        if ((_lignesSousBons[bon['id']?.toString()] ?? []).any(
          (ligne) => correspondRechercheArticle(
            '${ligne['produit']} ${ligne['code']}',
            recherche,
          ),
        ))
          Card(
            child: ListTile(
              title: LigneCopiable(
                valeur: bon['reference']?.toString(),
                libelle: 'la référence',
                enfant: Text(bon['reference']?.toString() ?? 'Sous-bon'),
              ),
              subtitle: Text(
                (_lignesSousBons[bon['id']?.toString()] ?? [])
                    .where(
                      (ligne) => correspondRechercheArticle(
                        '${ligne['produit']} ${ligne['code']}',
                        recherche,
                      ),
                    )
                    .map((ligne) => '${ligne['produit']} · ${ligne['code']}')
                    .join('\n'),
              ),
              trailing: _BadgePaiementSousBon(bon: bon),
              onTap: widget.ouvrirSousBon == null
                  ? null
                  : () async {
                      await widget.ouvrirSousBon!(bon);
                      if (mounted) await _charger();
                    },
            ),
          ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListeArticlesFiltrable<T>(
    articles: widget.articles,
    texteRecherche: widget.texteRecherche,
    construire: widget.construire,
    resultatsSupplementaires: _resultats,
    actionsRecherche: widget.actionsRecherche,
    scannerRecherche: widget.scannerRecherche,
    scannerActionRecherche: widget.scannerActionRecherche,
    actionRechercheExterne: widget.actionRechercheExterne,
    controleurRecherche: widget.controleurRecherche,
    actionsApresScanner: widget.actionsApresScanner,
    libelleRecherche: widget.libelleRecherche,
    iconeRecherche: widget.iconeRecherche,
    aideRecherche: widget.aideRecherche,
  );
}

String _cleReglementEnAttente(String bonId) {
  final utilisateur = Supa.client.auth.currentUser?.id;
  if (utilisateur == null) {
    throw StateError('Session utilisateur indisponible.');
  }
  return 'divina.reglement.en_attente.$utilisateur.$bonId';
}

String _cleSousBonEnAttente(String bonId) {
  final utilisateur = Supa.client.auth.currentUser?.id;
  if (utilisateur == null) {
    throw StateError('Session utilisateur indisponible.');
  }
  return 'divina.sous_bon.en_attente.$utilisateur.$bonId';
}

class _CreationSousBon extends StatefulWidget {
  const _CreationSousBon({
    required this.bonId,
    required this.devise,
    required this.lignes,
    this.repriseSeulement = false,
  });

  final String bonId;
  final String devise;
  final List<Map<String, dynamic>> lignes;
  final bool repriseSeulement;

  @override
  State<_CreationSousBon> createState() => _CreationSousBonState();
}

class _CreationSousBonState extends State<_CreationSousBon> {
  final _stockage = const FlutterSecureStorage();
  final Map<String, TextEditingController> _quantites = {};
  final Map<String, String> _photosLignes = {};
  bool _enCours = false;
  bool _restauration = true;
  bool _operationIncertaine = false;
  String? _cleStockage;
  String? _erreurStockage;
  Map<String, dynamic>? _operationEnAttente;
  String? _erreur;

  BigInt? get _montantTransfert {
    var total = BigInt.zero;
    for (final ligne in widget.lignes) {
      final quantite = int.tryParse(
        _quantites[ligne['id'].toString()]?.text ?? '',
      );
      if (quantite == null || quantite <= 0) continue;
      final prix = ligne['prix_devise'] as num?;
      if (prix == null) return null;
      total += decimalEnMicros(prix.toString()) * BigInt.from(quantite);
    }
    return total;
  }

  @override
  void initState() {
    super.initState();
    for (final ligne in widget.lignes) {
      _quantites[ligne['id'].toString()] = TextEditingController(text: '0');
    }
    unawaited(_restaurer());
  }

  Future<void> _restaurer() async {
    try {
      _cleStockage = _cleSousBonEnAttente(widget.bonId);
      final valeur = await _stockage.read(key: _cleStockage!);
      if (valeur != null) {
        final operation = jsonDecode(valeur);
        if (operation is! Map<String, dynamic> ||
            operation['cle'] is! String ||
            operation['bon_id'] != widget.bonId ||
            operation['lignes'] is! List ||
            (operation['lignes'] as List).isEmpty ||
            (operation['lignes'] as List).any(
              (ligne) =>
                  ligne is! Map ||
                  ligne['ligne_id'] is! String ||
                  ligne['quantite'] is! int ||
                  (ligne['quantite'] as int) <= 0,
            ) ||
            (operation['photos'] != null &&
                (operation['photos'] is! List ||
                    (operation['photos'] as List).any(
                      (photo) =>
                          photo is! Map ||
                          photo['ligne_id'] is! String ||
                          photo['photo_url'] is! String,
                    )))) {
          throw const FormatException('Sous-bon en attente invalide.');
        }
        _operationEnAttente = operation;
        _operationIncertaine = true;
      }
    } catch (error) {
      _erreurStockage = texteErreur(error);
    } finally {
      if (mounted) setState(() => _restauration = false);
    }
  }

  @override
  void dispose() {
    for (final controleur in _quantites.values) {
      controleur.dispose();
    }
    super.dispose();
  }

  Future<void> _creer() async {
    if (_enCours || _restauration || _erreurStockage != null) return;
    final lignes = <Map<String, dynamic>>[];
    for (final ligne
        in _operationEnAttente == null
            ? widget.lignes
            : <Map<String, dynamic>>[]) {
      final id = ligne['id'].toString();
      final quantite = int.tryParse(_quantites[id]!.text);
      final commandee = (ligne['qte_commandee'] as num).toInt();
      final recue = ((ligne['qte_recue'] as num?) ?? 0).toInt();
      if (quantite == null || quantite < 0 || quantite > commandee - recue) {
        setState(() => _erreur = 'Vérifiez les quantités à transférer.');
        return;
      }
      if (quantite > 0) {
        lignes.add({
          'ligne_id': id,
          'quantite': quantite,
          if (_photosLignes[id] != null) 'photo_url': _photosLignes[id],
        });
      }
    }
    if (_operationEnAttente == null && lignes.isEmpty) {
      setState(() => _erreur = 'Sélectionnez au moins un article.');
      return;
    }
    setState(() {
      _enCours = true;
      _erreur = null;
    });
    try {
      final operation =
          _operationEnAttente ??
          {'cle': const Uuid().v4(), 'bon_id': widget.bonId, 'lignes': lignes};
      if (_operationEnAttente == null) {
        await _stockage.write(key: _cleStockage!, value: jsonEncode(operation));
        _operationEnAttente = operation;
      }
      final photos = operation['photos'];
      if (photos is List && photos.isNotEmpty) {
        throw StateError(
          'Ce sous-bon en attente utilise une ancienne méthode de sélection '
          'de photo. Vérifiez le bon avant de reprendre cette opération.',
        );
      }
      await Supa.creerSousBonFournisseur(
        bonId: operation['bon_id'] as String,
        cleOperation: operation['cle'] as String,
        lignes: (operation['lignes'] as List)
            .map((ligne) => Map<String, dynamic>.from(ligne as Map))
            .toList(),
      );
      await _stockage.delete(key: _cleStockage!);
      _operationEnAttente = null;
      if (mounted) Navigator.pop(context, true);
    } on PostgrestException catch (error) {
      if (!_operationIncertaine &&
          const {
            '22023',
            '22003',
            '42501',
            'P0002',
            '55000',
          }.contains(error.code)) {
        try {
          await _stockage.delete(key: _cleStockage!);
          _operationEnAttente = null;
        } catch (stockageError) {
          _erreurStockage = texteErreur(stockageError);
        }
      } else {
        _operationIncertaine = true;
      }
      if (!mounted) return;
      setState(() {
        _enCours = false;
        _erreur = texteErreur(error);
      });
    } catch (error) {
      if (_operationEnAttente != null) _operationIncertaine = true;
      if (!mounted) return;
      setState(() {
        _enCours = false;
        _erreur = texteErreur(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_enCours,
    child: AlertDialog(
      title: const Text('Créer un sous-bon de commande'),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_restauration) const CircularProgressIndicator(),
              if (_erreurStockage != null)
                Text(
                  'Stockage indisponible : $_erreurStockage',
                  style: const TextStyle(color: Colors.red),
                ),
              if (!_restauration && _operationEnAttente != null)
                const Text(
                  'Un sous-bon est en attente. Reprenez cette opération avant d’en créer un autre.',
                ),
              if (!_restauration &&
                  _erreurStockage == null &&
                  _operationEnAttente == null &&
                  widget.repriseSeulement)
                const Text('Aucun sous-bon en attente sur cet appareil.'),
              if (!_restauration &&
                  _erreurStockage == null &&
                  _operationEnAttente == null &&
                  !widget.repriseSeulement)
                const Text('Indiquez les quantités à transférer.'),
              if (!_restauration &&
                  _erreurStockage == null &&
                  _operationEnAttente == null &&
                  !widget.repriseSeulement)
                for (final ligne in widget.lignes)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Row(
                      children: [
                        Tooltip(
                          message: 'Choisir la photo du sous-bon',
                          child: ArticleImage(
                            chemin: _photoLigne(ligne),
                            code: ligne['code']?.toString(),
                            taille: 48,
                            conserverPhotoHistorique:
                                ligne['photo_commande_url'] != null,
                            onTap: _enCours
                                ? null
                                : () => _choisirPhotoLigne(ligne),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TextField(
                            controller: _quantites[ligne['id'].toString()],
                            enabled: !_enCours,
                            keyboardType: TextInputType.number,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: ligne['produit'].toString(),
                              helperText:
                                  'Commandé : ${ligne['qte_commandee']} · Reçu : ${ligne['qte_recue'] ?? 0}',
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              if (!_restauration &&
                  _erreurStockage == null &&
                  _operationEnAttente == null &&
                  !widget.repriseSeulement)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(
                    'Montant du sous-bon : '
                    '${_montantTransfert == null ? 'indisponible' : formaterMicros(_montantTransfert!)} '
                    '${widget.devise}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              if (_erreur != null)
                Text(_erreur!, style: const TextStyle(color: Colors.red)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _enCours ? null : () => Navigator.pop(context, false),
          child: const Text('ANNULER'),
        ),
        FilledButton(
          onPressed:
              _enCours ||
                  _restauration ||
                  _erreurStockage != null ||
                  (widget.repriseSeulement && _operationEnAttente == null)
              ? null
              : _creer,
          child: Text(
            _operationEnAttente == null
                ? 'CRÉER LE SOUS-BON'
                : 'REPRENDRE LE SOUS-BON',
          ),
        ),
      ],
    ),
  );

  String? _photoLigne(Map<String, dynamic> ligne) {
    final id = ligne['id'].toString();
    return _photosLignes[id] ??
        ligne['photo_commande_url']?.toString() ??
        Donnees.produits
            .where((produit) => produit.code == ligne['code']?.toString())
            .firstOrNull
            ?.imageUrl;
  }

  Future<void> _choisirPhotoLigne(Map<String, dynamic> ligne) async {
    if (_enCours) return;
    final id = ligne['id'].toString();
    final chemin = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: ligne['code']?.toString(),
          photoInitiale: _photoLigne(ligne),
          selectionCommande: true,
          utiliserPhotoAffichee: true,
        ),
      ),
    );
    if (!mounted || chemin == null) return;
    setState(() => _photosLignes[id] = chemin);
  }
}

class _ReglementFournisseur extends StatefulWidget {
  const _ReglementFournisseur({
    required this.bonId,
    required this.devise,
    required this.lignes,
    required this.remboursement,
    this.remboursementDe,
    this.repriseSeulement = false,
  });

  final String bonId;
  final String devise;
  final List<Map<String, dynamic>> lignes;
  final bool remboursement;
  final String? remboursementDe;
  final bool repriseSeulement;

  @override
  State<_ReglementFournisseur> createState() => _ReglementFournisseurState();
}

class _ReglementFournisseurState extends State<_ReglementFournisseur> {
  final _stockage = const FlutterSecureStorage();
  final _mode = TextEditingController(text: 'VIREMENT');
  final Map<String, TextEditingController> _quantites = {};
  final Map<String, TextEditingController> _montants = {};
  String _origine = 'EXTERNE';
  String _compte = 'ESPECE';
  bool _enCours = false;
  bool _restauration = true;
  bool _operationIncertaine = false;
  bool _chargementSolde = false;
  String? _cleStockage;
  String? _erreurStockage;
  String? _erreurSolde;
  int? _soldeCompte;
  Map<String, dynamic>? _operationEnAttente;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    for (final ligne in widget.lignes) {
      final id = ligne['id'].toString();
      _quantites[id] = TextEditingController(
        text: widget.remboursementDe == null
            ? ''
            : ligne['quantite']?.toString() ?? '',
      );
      _montants[id] = TextEditingController(
        text: widget.remboursementDe == null
            ? ''
            : ligne['montant_remboursable']?.toString() ?? '',
      );
    }
    unawaited(_restaurer());
  }

  Future<void> _restaurer() async {
    try {
      _cleStockage = _cleReglementEnAttente(widget.bonId);
      final valeur = await _stockage.read(key: _cleStockage!);
      if (valeur != null) {
        final operation = jsonDecode(valeur);
        if (operation is! Map<String, dynamic> ||
            operation['cle'] is! String ||
            operation['bon_id'] != widget.bonId ||
            !const {'PAIEMENT', 'REMBOURSEMENT'}.contains(operation['type']) ||
            operation['montant'] is! String ||
            !const {'INTERNE', 'EXTERNE'}.contains(operation['origine']) ||
            (operation['compte'] != null && operation['compte'] is! String) ||
            operation['mode'] is! String ||
            operation['lignes'] is! List ||
            (operation['lignes'] as List).isEmpty ||
            (operation['remboursement_de'] != null &&
                operation['remboursement_de'] is! String) ||
            (operation['lignes'] as List).any(
              (ligne) =>
                  ligne is! Map ||
                  ligne['ligne_id'] is! String ||
                  ligne['quantite'] is! int ||
                  ligne['montant'] is! String,
            )) {
          throw const FormatException('Règlement en attente invalide.');
        }
        _operationEnAttente = operation;
        _operationIncertaine = true;
      }
    } catch (error) {
      _erreurStockage = texteErreur(error);
    } finally {
      if (mounted) setState(() => _restauration = false);
    }
  }

  Future<void> _chargerSoldeCompte() async {
    setState(() {
      _chargementSolde = true;
      _erreurSolde = null;
    });
    try {
      final soldes = await Supa.getSoldesComptes();
      final solde = soldes[_compte];
      if (solde == null) {
        throw StateError('Le solde du compte $_compte est indisponible.');
      }
      if (!mounted) return;
      setState(() {
        _soldeCompte = solde;
        _chargementSolde = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _chargementSolde = false;
        _erreurSolde = texteErreur(error);
      });
    }
  }

  @override
  void dispose() {
    _mode.dispose();
    for (final controleur in [..._quantites.values, ..._montants.values]) {
      controleur.dispose();
    }
    super.dispose();
  }

  Future<void> _enregistrer() async {
    if (_enCours || _restauration || _erreurStockage != null) return;
    final lignes = <Map<String, dynamic>>[];
    var total = BigInt.zero;
    for (final ligne
        in _operationEnAttente == null
            ? widget.lignes
            : <Map<String, dynamic>>[]) {
      final id = ligne['id'].toString();
      final texteQuantite = _quantites[id]!.text.trim();
      final texteMontant = _montants[id]!.text.trim();
      if (texteQuantite.isEmpty && texteMontant.isEmpty) continue;
      final quantite = int.tryParse(texteQuantite);
      final montant = normaliserDecimal(texteMontant, positif: true);
      if (quantite == null ||
          quantite <= 0 ||
          quantite > (ligne['qte_commandee'] as num).toInt() ||
          montant == null ||
          (widget.devise == 'FCFA' && montant.contains('.'))) {
        setState(() => _erreur = 'Vérifiez les quantités et les montants.');
        return;
      }
      total += decimalEnMicros(montant);
      lignes.add({'ligne_id': id, 'quantite': quantite, 'montant': montant});
    }
    if (_operationEnAttente == null &&
        (lignes.isEmpty || _mode.text.trim().isEmpty)) {
      setState(() => _erreur = 'Renseignez le mode et au moins un article.');
      return;
    }
    setState(() {
      _enCours = true;
      _erreur = null;
    });
    try {
      final operation =
          _operationEnAttente ??
          {
            'cle': const Uuid().v4(),
            'bon_id': widget.bonId,
            'type': widget.remboursement ? 'REMBOURSEMENT' : 'PAIEMENT',
            'montant': formaterMicros(total),
            'origine': _origine,
            'compte': _origine == 'INTERNE' ? _compte : null,
            'mode': _mode.text.trim(),
            'lignes': lignes,
            'remboursement_de': widget.remboursementDe,
          };
      if (_operationEnAttente == null) {
        await _stockage.write(key: _cleStockage!, value: jsonEncode(operation));
        _operationEnAttente = operation;
      }
      await Supa.enregistrerReglementFournisseur(
        bonId: operation['bon_id'] as String,
        cleOperation: operation['cle'] as String,
        type: operation['type'] as String,
        montant: operation['montant'] as String,
        origine: operation['origine'] as String,
        compte: operation['compte'] as String?,
        mode: operation['mode'] as String,
        remboursementDeId: operation['remboursement_de'] as String?,
        lignes: (operation['lignes'] as List)
            .map((ligne) => Map<String, dynamic>.from(ligne as Map))
            .toList(),
      );
      await _stockage.delete(key: _cleStockage!);
      _operationEnAttente = null;
      if (mounted) {
        setState(() => _enCours = false);
        Navigator.pop(context, true);
      }
    } on PostgrestException catch (error) {
      if (!_operationIncertaine &&
          const {
            '22023',
            '22003',
            '42501',
            'P0002',
            '55000',
          }.contains(error.code)) {
        try {
          await _stockage.delete(key: _cleStockage!);
          _operationEnAttente = null;
        } catch (stockageError) {
          _erreurStockage = texteErreur(stockageError);
        }
      } else {
        _operationIncertaine = true;
      }
      if (!mounted) return;
      setState(() {
        _enCours = false;
        _erreur = texteErreur(error);
      });
    } catch (error) {
      if (_operationEnAttente != null) _operationIncertaine = true;
      if (!mounted) return;
      setState(() {
        _enCours = false;
        _erreur = texteErreur(error);
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_enCours,
    child: AlertDialog(
      title: Text(
        widget.remboursement
            ? 'Enregistrer un remboursement'
            : 'Enregistrer un paiement',
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (_restauration) const CircularProgressIndicator(),
              if (_erreurStockage != null)
                Text(
                  'Stockage indisponible : $_erreurStockage',
                  style: const TextStyle(color: Colors.red),
                ),
              if (!_restauration && _operationEnAttente != null)
                Text(
                  'Règlement en attente : ${_operationEnAttente!['type']} '
                  '${_operationEnAttente!['montant']} ${widget.devise}. '
                  'Reprenez cette opération avant d’en créer une autre.',
                ),
              if (!_restauration &&
                  _erreurStockage == null &&
                  _operationEnAttente == null &&
                  widget.repriseSeulement)
                const Text('Aucun règlement en attente sur cet appareil.'),
              if (!_restauration &&
                  _erreurStockage == null &&
                  _operationEnAttente == null &&
                  !widget.repriseSeulement) ...[
                for (final ligne in widget.lignes) ...[
                  Text(
                    '${ligne['produit']} · Quantité : ${ligne['qte_commandee']} · Déjà réglé : ${ligne['montant_regle'] ?? 'indisponible'} ${widget.devise}',
                  ),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _quantites[ligne['id'].toString()],
                          enabled: !_enCours,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Quantité',
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _montants[ligne['id'].toString()],
                          enabled: !_enCours,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Montant ${widget.devise}',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
                DropdownButtonFormField<String>(
                  initialValue: _origine,
                  decoration: const InputDecoration(
                    labelText: 'Origine des fonds',
                  ),
                  items: const [
                    DropdownMenuItem(value: 'EXTERNE', child: Text('Externe')),
                    DropdownMenuItem(
                      value: 'INTERNE',
                      child: Text('Trésorerie interne'),
                    ),
                  ],
                  onChanged: _enCours
                      ? null
                      : (value) {
                          setState(() => _origine = value!);
                          if (value == 'INTERNE') {
                            unawaited(_chargerSoldeCompte());
                          }
                        },
                ),
                if (_origine == 'INTERNE')
                  DropdownButtonFormField<String>(
                    initialValue: _compte,
                    decoration: const InputDecoration(
                      labelText: 'Compte de trésorerie',
                    ),
                    items: const [
                      DropdownMenuItem(value: 'ESPECE', child: Text('Espèces')),
                      DropdownMenuItem(value: 'MOMO', child: Text('MoMo')),
                    ],
                    onChanged: _enCours
                        ? null
                        : (value) {
                            setState(() => _compte = value!);
                            unawaited(_chargerSoldeCompte());
                          },
                  ),
                if (_origine == 'INTERNE')
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: _chargementSolde
                        ? const LinearProgressIndicator()
                        : _erreurSolde != null
                        ? Text(
                            'Solde indisponible : $_erreurSolde',
                            style: const TextStyle(color: Colors.red),
                          )
                        : Text(
                            'Solde disponible : '
                            '${_soldeCompte == null ? 'indisponible' : formaterMicros(BigInt.from(_soldeCompte!) * BigInt.from(1000000))} FCFA',
                          ),
                  ),
                TextField(
                  controller: _mode,
                  enabled: !_enCours,
                  decoration: const InputDecoration(
                    labelText: 'Mode de règlement',
                  ),
                ),
              ],
              if (_erreur != null)
                Text(_erreur!, style: const TextStyle(color: Colors.red)),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _enCours ? null : () => Navigator.pop(context, false),
          child: const Text('ANNULER'),
        ),
        FilledButton(
          onPressed:
              _enCours ||
                  _restauration ||
                  _erreurStockage != null ||
                  (widget.repriseSeulement && _operationEnAttente == null)
              ? null
              : _enregistrer,
          child: Text(
            _operationEnAttente == null ? 'ENREGISTRER' : 'REPRENDRE',
          ),
        ),
      ],
    ),
  );
}

typedef _Justificatif = ({
  Uint8List contenu,
  String extension,
  String typeContenu,
});

Future<void> _televerserJustificatif(
  String commandeId,
  _Justificatif fichier,
) async {
  await Supa.televerserRecuFournisseur(
    commandeId: commandeId,
    extension: fichier.extension,
    typeContenu: fichier.typeContenu,
    contenu: fichier.contenu,
  );
}

class _JustificatifsBon extends StatefulWidget {
  const _JustificatifsBon({required this.commandeId, this.modifiable = false});

  final String commandeId;
  final bool modifiable;

  @override
  State<_JustificatifsBon> createState() => _JustificatifsBonState();
}

class _JustificatifsBonState extends State<_JustificatifsBon> {
  List<String> _recus = [];
  bool _chargement = true;
  bool _occupe = false;
  String? _erreur;

  @override
  void initState() {
    super.initState();
    unawaited(_charger());
  }

  Future<void> _charger() async {
    try {
      final recus = await Supa.getRecusFournisseur(widget.commandeId);
      if (!mounted) return;
      setState(() {
        _recus = recus;
        _erreur = null;
        _chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _erreur = texteErreur(error);
        _chargement = false;
      });
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _importer({String? remplacer}) async {
    if (_occupe) return;
    setState(() => _occupe = true);
    try {
      final fichier = await choisirJustificatifPaiement();
      if (fichier == null || !mounted) return;
      await _televerserJustificatif(widget.commandeId, fichier);
      if (remplacer != null) {
        try {
          await Supa.supprimerRecuFournisseur(remplacer);
        } catch (error) {
          if (!mounted) return;
          _message(
            'Nouveau justificatif importé, mais l’ancien reste présent : '
            '${texteErreur(error)}',
          );
          await _charger();
          return;
        }
      }
      if (!mounted) return;
      await _charger();
      if (mounted) _message('Justificatif enregistré.');
    } catch (error) {
      if (mounted) _message('Import impossible : ${texteErreur(error)}');
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _supprimer(String chemin) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer ce justificatif ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('SUPPRIMER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted || _occupe) return;
    setState(() => _occupe = true);
    try {
      await Supa.supprimerRecuFournisseur(chemin);
      if (!mounted) return;
      await _charger();
      if (mounted) _message('Justificatif supprimé.');
    } catch (error) {
      if (mounted) _message('Suppression impossible : ${texteErreur(error)}');
    } finally {
      if (mounted) setState(() => _occupe = false);
    }
  }

  Future<void> _ouvrir(String chemin) async {
    try {
      final url = await Supa.urlRecuFournisseur(chemin);
      if (!await launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
      )) {
        throw StateError('Le justificatif ne peut pas être ouvert.');
      }
    } catch (error) {
      if (mounted) _message('Ouverture impossible : ${texteErreur(error)}');
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      const SizedBox(height: 16),
      const Text(
        'REÇUS ET PREUVES DE PAIEMENT',
        style: TextStyle(fontWeight: FontWeight.w900),
      ),
      if (widget.modifiable)
        OutlinedButton.icon(
          onPressed: _occupe ? null : () => _importer(),
          icon: const Icon(Icons.upload_file),
          label: const Text('IMPORTER UN REÇU OU UNE PREUVE DE PAIEMENT'),
        ),
      if (_chargement)
        const Center(child: CircularProgressIndicator())
      else if (_erreur != null)
        Row(
          children: [
            Expanded(child: Text('Chargement impossible : $_erreur')),
            TextButton(onPressed: _charger, child: const Text('RÉESSAYER')),
          ],
        )
      else if (_recus.isEmpty)
        const Text('Aucun justificatif importé.')
      else
        for (final (index, chemin) in _recus.indexed)
          Card(
            child: Column(
              children: [
                ListTile(
                  title: Text('Justificatif ${index + 1}'),
                  onTap: () => _ouvrir(chemin),
                ),
                Wrap(
                  alignment: WrapAlignment.end,
                  children: [
                    IconButton(
                      tooltip: 'Ouvrir le justificatif',
                      onPressed: () => _ouvrir(chemin),
                      icon: const Icon(Icons.open_in_new),
                    ),
                    if (widget.modifiable) ...[
                      IconButton(
                        tooltip: 'Remplacer le justificatif',
                        onPressed: _occupe
                            ? null
                            : () => _importer(remplacer: chemin),
                        icon: const Icon(Icons.change_circle_outlined),
                      ),
                      IconButton(
                        tooltip: 'Supprimer le justificatif',
                        onPressed: _occupe ? null : () => _supprimer(chemin),
                        icon: const Icon(Icons.delete_outline),
                      ),
                    ],
                  ],
                ),
                if (!chemin.toLowerCase().endsWith('.pdf'))
                  FutureBuilder<String>(
                    future: Supa.urlRecuFournisseur(chemin),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return Text(
                          'Aperçu indisponible : ${texteErreur(snapshot.error!)}',
                        );
                      }
                      if (!snapshot.hasData) {
                        return const CircularProgressIndicator();
                      }
                      return Image.network(
                        snapshot.data!,
                        height: 200,
                        fit: BoxFit.contain,
                        errorBuilder: (_, error, _) =>
                            Text('Aperçu indisponible : ${texteErreur(error)}'),
                      );
                    },
                  ),
              ],
            ),
          ),
    ],
  );
}

String _deviseBon(Map<String, dynamic> commande) {
  final devise = commande['devise']?.toString();
  return _devisesBon.contains(devise) ? devise! : 'USD';
}

Map<String, dynamic> _fournisseurDuBon(
  List<Map<String, dynamic>> fournisseurs,
  Map<String, dynamic> commande,
) {
  for (final fournisseur in fournisseurs) {
    if (fournisseur['id'].toString() == commande['fournisseur_id'].toString()) {
      return fournisseur;
    }
  }
  if (commande['reference'] == 'CF-000000-0000002') {
    return {'nom': 'Alibaba', 'contact': ''};
  }
  return {'nom': 'Fournisseur inconnu', 'contact': ''};
}

typedef _JustificatifExport = ({
  String chemin,
  Uint8List contenu,
  String extension,
  String referenceBon,
});

String? _photoLigneCommande(Map<String, dynamic> ligne) {
  final photoCommande = ligne['photo_commande_url']?.toString().trim();
  if (photoCommande != null && photoCommande.isNotEmpty) return photoCommande;
  final code = ligne['code'].toString();
  final photoArticle = Donnees.produits
      .where((produit) => produit.code == code)
      .firstOrNull
      ?.imageUrl
      ?.trim();
  return photoArticle == null || photoArticle.isEmpty ? null : photoArticle;
}

Future<Map<int, pw.MemoryImage>> _chargerPhotosCommandePdf(
  List<Map<String, dynamic>> lignes,
) async {
  final photos = <int, pw.MemoryImage>{};
  for (var index = 0; index < lignes.length; index++) {
    final chemin = _photoLigneCommande(lignes[index]);
    if (chemin == null) continue;
    photos[index] = await chargerPhotoPourPdf(
      chemin,
      lignes[index]['produit'].toString(),
    );
  }
  return photos;
}

Future<List<_JustificatifExport>> _chargerJustificatifsExport(
  List<Map<String, dynamic>> bons,
) async {
  final justificatifs = <_JustificatifExport>[];
  for (final bon in bons) {
    final recus = await Supa.getRecusFournisseur(bon['id'].toString());
    for (final chemin in recus) {
      final extension = chemin.split('.').last.toLowerCase();
      if (!const {'pdf', 'jpg', 'jpeg', 'png'}.contains(extension)) {
        throw FormatException(
          'Format de justificatif non pris en charge : $chemin',
        );
      }
      final contenu = await Supa.telechargerRecuFournisseur(chemin);
      if (contenu.isEmpty) {
        throw StateError('Le justificatif $chemin est vide.');
      }
      justificatifs.add((
        chemin: chemin,
        contenu: contenu,
        extension: extension,
        referenceBon: bon['reference'].toString(),
      ));
    }
  }
  return justificatifs;
}

pw.Page _pageJustificatifPdf(String nom, pw.ImageProvider image) => pw.Page(
  pageFormat: PdfPageFormat.a4,
  margin: const pw.EdgeInsets.all(8 * PdfPageFormat.mm),
  build: (_) => pw.Column(
    children: [
      pw.Text(
        nom,
        style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold),
      ),
      pw.SizedBox(height: 4 * PdfPageFormat.mm),
      pw.Expanded(child: pw.Image(image, fit: pw.BoxFit.contain)),
    ],
  ),
);

pw.Widget _cellPhotoPdf(pw.MemoryImage? photo) => pw.Container(
  height: 48,
  alignment: pw.Alignment.center,
  padding: const pw.EdgeInsets.all(2),
  child: photo == null
      ? pw.SizedBox()
      : pw.Image(photo, fit: pw.BoxFit.contain),
);

Future<Uint8List> _genererPdfCommande({
  required String reference,
  required String fournisseur,
  required String contact,
  required String datePrevue,
  required List<List<String>> articles,
  required String total,
  required String devise,
  required bool afficherPrix,
  bool afficherFournisseur = true,
  required Map<int, pw.MemoryImage> photos,
  required List<_JustificatifExport> justificatifs,
}) async {
  final document = pw.Document();
  final entetes = [
    'Photo',
    'Article',
    'Code-barres',
    'Qté',
    if (afficherPrix) 'Prix achat',
    if (afficherPrix) 'Total',
    if (afficherPrix) 'Statut',
  ];
  final lignesAffichees = afficherPrix
      ? articles
      : articles.map((ligne) => ligne.take(3).toList()).toList();
  document.addPage(
    pw.MultiPage(
      build: (_) => [
        pw.Text(
          'DIVINA LLC',
          style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 8),
        pw.Text('BON DE COMMANDE $reference'),
        if (afficherFournisseur) pw.Text('Fournisseur : $fournisseur'),
        if (afficherFournisseur && contact.isNotEmpty)
          pw.Text('WhatsApp fournisseur : $contact'),
        pw.Text('Devise : $devise'),
        pw.Text('Livraison prévue : $datePrevue'),
        pw.SizedBox(height: 18),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
          columnWidths: {
            0: const pw.FixedColumnWidth(42),
            1: const pw.FlexColumnWidth(3),
            2: const pw.FlexColumnWidth(2),
            3: const pw.FixedColumnWidth(30),
            if (afficherPrix) 4: const pw.FlexColumnWidth(2),
            if (afficherPrix) 5: const pw.FlexColumnWidth(2),
            if (afficherPrix) 6: const pw.FixedColumnWidth(46),
          },
          children: [
            pw.TableRow(
              decoration: const pw.BoxDecoration(color: PdfColors.grey200),
              children: [
                for (final entete in entetes)
                  pw.Padding(
                    padding: const pw.EdgeInsets.all(4),
                    child: pw.Text(
                      entete,
                      textAlign: pw.TextAlign.center,
                      style: pw.TextStyle(
                        fontSize: 8,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
            for (var index = 0; index < lignesAffichees.length; index++)
              pw.TableRow(
                verticalAlignment: pw.TableCellVerticalAlignment.middle,
                children: [
                  _cellPhotoPdf(photos[index]),
                  for (final valeur in lignesAffichees[index])
                    pw.Padding(
                      padding: const pw.EdgeInsets.all(4),
                      child: pw.Text(
                        valeur,
                        style: const pw.TextStyle(fontSize: 8),
                      ),
                    ),
                ],
              ),
          ],
        ),
        if (afficherPrix) ...[
          pw.SizedBox(height: 16),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Text(
              'TOTAL : $total $devise',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
            ),
          ),
        ],
        pw.SizedBox(height: 24),
        pw.Text(
          'Bon de commande - les étiquettes produits ne portent aucun prix.',
        ),
      ],
    ),
  );
  if (justificatifs.isNotEmpty) {
    document.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (_) => pw.Center(
          child: pw.Text(
            'DOCUMENTS ASSOCIÉS',
            style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
          ),
        ),
      ),
    );
    for (final justificatif in justificatifs) {
      final nom =
          '${justificatif.referenceBon} - ${justificatif.chemin.split('/').last}';
      if (justificatif.extension == 'pdf') {
        var nombrePages = 0;
        await for (final page in Printing.raster(
          justificatif.contenu,
          dpi: 120,
        )) {
          document.addPage(
            _pageJustificatifPdf(nom, pw.MemoryImage(await page.toPng())),
          );
          nombrePages++;
        }
        if (nombrePages == 0) {
          throw StateError('Le justificatif PDF $nom ne contient aucune page.');
        }
      } else {
        document.addPage(
          _pageJustificatifPdf(nom, pw.MemoryImage(justificatif.contenu)),
        );
      }
    }
  }
  return document.save();
}

/// Indique si une ligne est déjà réglée intégralement (PAYÉ), partiellement
/// (PARTIEL) ou pas du tout (null), d'après son prix et son montant réglé.
String? _statutPaiementLigne(Map<String, dynamic> ligne) {
  final prix = ligne['prix_devise'] as num?;
  final regle = ligne['montant_regle'] as num?;
  if (prix == null || regle == null) return null;
  final quantite = (ligne['qte_commandee'] as num).toInt();
  final total = decimalEnMicros(prix.toString()) * BigInt.from(quantite);
  final paye = decimalEnMicros(regle.toString());
  if (paye <= BigInt.zero) return null;
  return paye >= total ? 'PAYÉ' : 'PARTIEL';
}

/// Somme des montants (prix × quantité) des lignes fournies, ou null si le
/// prix d'au moins une ligne est indisponible (ex. masqué au gestionnaire).
String? _totalLignes(List<Map<String, dynamic>> lignes) {
  var total = BigInt.zero;
  for (final ligne in lignes) {
    final prix = ligne['prix_devise'] as num?;
    if (prix == null) return null;
    total +=
        decimalEnMicros(prix.toString()) *
        BigInt.from((ligne['qte_commandee'] as num).toInt());
  }
  return formaterMicros(total);
}

List<List<String>> _lignesPdf(
  List<Map<String, dynamic>> lignes,
  String devise,
) => lignes.map((ligne) {
  final prix = ligne['prix_devise'] as num?;
  final quantite = (ligne['qte_commandee'] as num).toInt();
  final micros = prix == null ? null : decimalEnMicros(prix.toString());
  return [
    ligne['produit'].toString(),
    ligne['code'].toString(),
    quantite.toString(),
    micros == null ? '—' : '${formaterMicros(micros)} $devise',
    micros == null
        ? '—'
        : '${formaterMicros(micros * BigInt.from(quantite))} $devise',
    _statutPaiementLigne(ligne) ?? '—',
  ];
}).toList();

Future<bool?> _choisirAffichagePrix(BuildContext context) => showDialog<bool>(
  context: context,
  builder: (dialogContext) => AlertDialog(
    title: const Text('Prix sur le bon PDF'),
    content: const Text('Afficher les prix d’achat et le total sur le bon ?'),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(dialogContext),
        child: const Text('ANNULER'),
      ),
      OutlinedButton(
        onPressed: () => Navigator.pop(dialogContext, false),
        child: const Text('SANS PRIX'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(dialogContext, true),
        child: const Text('AVEC PRIX'),
      ),
    ],
  ),
);

String _extensionImage(Uint8List bytes) {
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4e &&
      bytes[3] == 0x47) {
    return 'png';
  }
  if (bytes.length >= 3 &&
      bytes[0] == 0xff &&
      bytes[1] == 0xd8 &&
      bytes[2] == 0xff) {
    return 'jpeg';
  }
  throw const FormatException(
    'Le format d’image doit être PNG ou JPEG pour l’export Excel.',
  );
}

Future<Uint8List> _genererPdfEtiquettesCommande({
  required String reference,
  required List<Map<String, dynamic>> lignes,
  PdfPageFormat? formatEtiquette,
  Map<String, pw.MemoryImage> photos = const {},
}) async {
  final etiquettes = <Map<String, String>>[];
  for (final ligne in lignes) {
    final quantiteRestante =
        (ligne['qte_commandee'] as num).toInt() -
        (ligne['qte_recue'] as num).toInt();
    for (var index = 0; index < quantiteRestante; index++) {
      etiquettes.add({
        'produit': ligne['produit'].toString(),
        'code': ligne['code'].toString(),
      });
    }
  }
  if (etiquettes.isEmpty) {
    throw StateError('Aucune quantité restante à étiqueter.');
  }

  final police = formatEtiquette == null ? null : await chargerPolicePdf();
  final document = pw.Document(
    theme: police == null
        ? null
        : pw.ThemeData.withFont(base: police, bold: police),
  );
  if (formatEtiquette != null) {
    for (final etiquette in etiquettes) {
      document.addPage(
        pageCodeBarres(
          etiquette['produit']!,
          etiquette['code']!,
          formatEtiquette,
          photo: photos[etiquette['code']],
        ),
      );
    }
    return document.save();
  }
  document.addPage(
    pw.MultiPage(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(8 * PdfPageFormat.mm),
      build: (_) => [
        pw.Text(
          'ÉTIQUETTES DE RÉCEPTION · $reference',
          style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold),
        ),
        pw.SizedBox(height: 6 * PdfPageFormat.mm),
        pw.Table(
          border: pw.TableBorder.all(color: PdfColors.grey400, width: 0.4),
          children: [
            for (var debut = 0; debut < etiquettes.length; debut += 3)
              pw.TableRow(
                children: [
                  for (var colonne = 0; colonne < 3; colonne++)
                    if (debut + colonne < etiquettes.length)
                      pw.Container(
                        height: 35 * PdfPageFormat.mm,
                        padding: const pw.EdgeInsets.all(2 * PdfPageFormat.mm),
                        child:
                            photos[etiquettes[debut + colonne]['code']] != null
                            ? contenuCodeBarresAvecPhoto(
                                etiquettes[debut + colonne]['produit']!,
                                etiquettes[debut + colonne]['code']!,
                                photos[etiquettes[debut + colonne]['code']]!,
                                largeur: 60 * PdfPageFormat.mm,
                                hauteur: 31 * PdfPageFormat.mm,
                              )
                            : pw.Column(
                                mainAxisAlignment: pw.MainAxisAlignment.center,
                                children: [
                                  pw.Text(
                                    etiquettes[debut + colonne]['produit']!,
                                    maxLines: 1,
                                    textAlign: pw.TextAlign.center,
                                    style: pw.TextStyle(
                                      fontSize: 8,
                                      fontWeight: pw.FontWeight.bold,
                                    ),
                                  ),
                                  pw.SizedBox(height: 2 * PdfPageFormat.mm),
                                  pw.BarcodeWidget(
                                    barcode: pw.Barcode.code128(),
                                    data: etiquettes[debut + colonne]['code']!,
                                    width: 52 * PdfPageFormat.mm,
                                    height: 15 * PdfPageFormat.mm,
                                  ),
                                  pw.Text(
                                    etiquettes[debut + colonne]['code']!,
                                    style: const pw.TextStyle(fontSize: 7),
                                  ),
                                ],
                              ),
                      )
                    else
                      pw.SizedBox(height: 35 * PdfPageFormat.mm),
                ],
              ),
          ],
        ),
      ],
    ),
  );
  return document.save();
}

Future<void> _imprimerEtiquettesCommande(
  String reference,
  List<Map<String, dynamic>> lignes,
) async {
  final format = await chargerFormatEtiquettes();
  final codes = {
    for (final ligne in lignes)
      if ((ligne['qte_commandee'] as num) > (ligne['qte_recue'] as num))
        ligne['code'].toString(),
  };
  final photos = await chargerPhotosEtiquettes(
    Donnees.produits.where((produit) => codes.contains(produit.code)),
  );
  final pdf = await _genererPdfEtiquettesCommande(
    reference: reference,
    lignes: lignes,
    formatEtiquette: format,
    photos: photos,
  );
  await Printing.layoutPdf(
    name: 'etiquettes-${_referenceFichierBon(reference)}.pdf',
    format: format ?? PdfPageFormat.a4,
    forceCustomPrintPaper: format != null,
    onLayout: (_) async => pdf,
  );
}

class CommandesFournisseurPage extends StatefulWidget {
  const CommandesFournisseurPage({
    super.key,
    required this.role,
    this.suivreReception,
  });

  final String role;
  final Stream<void> Function(String)? suivreReception;

  @override
  State<CommandesFournisseurPage> createState() =>
      _CommandesFournisseurPageState();
}

class CommandesFournisseursEnAttenteBanniere extends StatefulWidget {
  const CommandesFournisseursEnAttenteBanniere({
    super.key,
    required this.role,
    this.compact = false,
  });

  final String role;
  final bool compact;

  @override
  State<CommandesFournisseursEnAttenteBanniere> createState() =>
      _CommandesFournisseursEnAttenteBanniereState();
}

class _CommandesFournisseursEnAttenteBanniereState
    extends State<CommandesFournisseursEnAttenteBanniere> {
  late Future<List<Map<String, dynamic>>> _commandes;

  @override
  void initState() {
    super.initState();
    _commandes = Supa.getCommandesFournisseurs();
  }

  Future<void> _ouvrirReception() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => CommandesFournisseurPage(role: widget.role),
      ),
    );
    if (mounted) setState(() => _commandes = Supa.getCommandesFournisseurs());
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _commandes,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Card(
          color: Colors.orange.shade50,
          child: ListTile(
            leading: const Icon(Icons.sync_problem, color: Colors.orange),
            title: const Text(
              'Impossible de vérifier les commandes en attente.',
            ),
            trailing: IconButton(
              tooltip: 'Réessayer',
              onPressed: () =>
                  setState(() => _commandes = Supa.getCommandesFournisseurs()),
              icon: const Icon(Icons.refresh),
            ),
          ),
        );
      }
      if (!snapshot.hasData) return const SizedBox.shrink();
      final nombre = snapshot.data!
          .where(
            (commande) =>
                commande['statut'] == 'EN_ATTENTE' ||
                commande['statut'] == 'PARTIELLE',
          )
          .length;
      if (nombre == 0 && !widget.compact) return const SizedBox.shrink();
      if (widget.compact) {
        return Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFFFFF8E7),
            border: Border.all(color: const Color(0xFFF3D58A)),
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              const Icon(Icons.inventory_2_outlined, color: Color(0xFF9A6700)),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Commande en attente ($nombre)',
                      style: const TextStyle(
                        color: Color(0xFF713F12),
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    const Text(
                      'Colis prêts à être réceptionnés en stock',
                      style: TextStyle(color: Color(0xFF854D0E), fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: nombre == 0 ? null : _ouvrirReception,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFF43F5E),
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
                child: const Text('RÉCEPTIONNER'),
              ),
            ],
          ),
        );
      }
      return Card(
        color: Colors.orange.shade100,
        child: ListTile(
          leading: const Icon(Icons.pending_actions, color: Colors.deepOrange),
          title: Text(
            'Commande en attente ($nombre)',
            style: const TextStyle(fontWeight: FontWeight.w900),
          ),
          trailing: FilledButton(
            onPressed: _ouvrirReception,
            style: FilledButton.styleFrom(backgroundColor: Colors.deepOrange),
            child: Text(
              widget.role == 'GESTIONNAIRE' ? 'VOIR LES BONS' : 'RÉCEPTIONNER',
            ),
          ),
        ),
      );
    },
  );
}

class _CommandesFournisseurPageState extends State<CommandesFournisseurPage> {
  final _positionBons = PositionListe();
  final _tableauController = ScrollController();
  final _rechercheController = TextEditingController();
  List<Map<String, dynamic>> commandes = [];
  List<Map<String, dynamic>> fournisseurs = [];
  Map<String, String> _groupesBons = {};
  Map<String, String> _libellesGroupes = {};
  bool chargement = true;
  String? erreur;
  String statutFiltre = 'TOUS';
  String _rechercheCommande = '';
  String? _codeArticleRecherche;
  Set<String> _bonsPourArticle = {};
  bool _rechercheArticleEnCours = false;
  String? _erreurRechercheArticle;
  int _generationRechercheArticle = 0;
  String? _groupeFiltre;
  bool afficherArchives = false;
  final Set<String> _autorisationsEnCours = {};
  Timer? _actualisationGestionnaire;
  Timer? _timerSurbrillanceRetour;
  String? _bonEnSurbrillance;
  bool _actualisationGestionnaireEnCours = false;
  String? _erreurActualisation;

  @override
  void initState() {
    super.initState();
    unawaited(charger());
    if (widget.role == 'GESTIONNAIRE') {
      _actualisationGestionnaire = Timer.periodic(
        const Duration(seconds: 5),
        (_) => unawaited(_actualiserCommandesGestionnaire()),
      );
    }
  }

  @override
  void dispose() {
    _actualisationGestionnaire?.cancel();
    _timerSurbrillanceRetour?.cancel();
    _positionBons.dispose();
    _tableauController.dispose();
    _rechercheController.dispose();
    super.dispose();
  }

  Future<void> _actualiserCommandesGestionnaire() async {
    if (chargement || _actualisationGestionnaireEnCours) return;
    _actualisationGestionnaireEnCours = true;
    try {
      final nouvellesCommandes = await Supa.getCommandesFournisseurs();
      final bonsModifies = !listEquals(
        commandes
            .map(
              (bon) =>
                  (bon['id'], bon['updated_at'], bon['statut'], bon['archive']),
            )
            .toList(),
        nouvellesCommandes
            .map(
              (bon) =>
                  (bon['id'], bon['updated_at'], bon['statut'], bon['archive']),
            )
            .toList(),
      );
      if (mounted)
        setState(() {
          commandes = nouvellesCommandes;
          _erreurActualisation = null;
        });
      if (mounted && bonsModifies && _codeArticleRecherche != null) {
        unawaited(_rechercherBonsPourArticle(_codeArticleRecherche!));
      }
    } catch (error) {
      if (mounted) setState(() => _erreurActualisation = texteErreur(error));
    } finally {
      _actualisationGestionnaireEnCours = false;
    }
  }

  Future<void> charger() async {
    setState(() {
      chargement = true;
      erreur = null;
    });
    try {
      final donneesFournisseurs = widget.role == 'PROPRIETAIRE'
          ? await Supa.getFournisseursDetails()
          : <Map<String, dynamic>>[];
      final donneesCommandes = await Supa.getCommandesFournisseurs();
      Map<String, String> groupesBons = {};
      Map<String, String> libelles = {};
      if (widget.role == 'PROPRIETAIRE') {
        groupesBons = await Supa.getGroupesBonsFournisseurs();
        libelles = {
          for (final g in await Supa.getGroupes())
            g['id'].toString(): g['label'].toString(),
        };
      }
      if (!mounted) return;
      setState(() {
        _groupesBons = groupesBons;
        _libellesGroupes = libelles;
        fournisseurs = donneesFournisseurs;
        commandes = donneesCommandes;
        chargement = false;
      });
      if (_codeArticleRecherche != null) {
        await _rechercherBonsPourArticle(_codeArticleRecherche!);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        erreur = texteErreur(error);
        chargement = false;
      });
    }
  }

  Future<void> nouvelleCommande() async {
    final enregistrer = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => const NouveauBonCommandePage()),
    );
    if (enregistrer == true && mounted) await charger();
  }

  Future<void> modifierBon(Map<String, dynamic> commande) async {
    if (commande['statut'] == 'RECUE') {
      await ouvrirReception(commande, lectureSeule: true, consultation: true);
      return;
    }
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ModifierBonCommandePage(
          commande: commande,
          reglerBon:
              widget.role == 'PROPRIETAIRE' &&
                  commande['statut'] != 'ANNULEE' &&
                  commande['payee'] != true
              ? marquerPaye
              : null,
          reglerLigne:
              widget.role == 'PROPRIETAIRE' &&
                  commande['statut_paiement'] != null &&
                  commande['statut'] != 'ANNULEE'
              ? (ligneId) => enregistrerReglement(
                  commande,
                  remboursement: false,
                  ligneId: ligneId,
                )
              : null,
          rembourserReglement:
              widget.role == 'PROPRIETAIRE' &&
                  commande['bon_principal_id'] == null
              ? (reglement) => enregistrerReglement(
                  commande,
                  remboursement: true,
                  remboursementDe: reglement,
                )
              : null,
          retournerReglement:
              widget.role == 'PROPRIETAIRE' &&
                  commande['bon_principal_id'] == null
              ? retournerReglement
              : null,
          ouvrirCibleReglement: _ouvrirCibleReglement,
          creerSousBon:
              widget.role == 'PROPRIETAIRE' &&
                  commande['bon_principal_id'] == null &&
                  commande['payee'] != true &&
                  commande['statut'] != 'ANNULEE' &&
                  commande['statut'] != 'RECUE' &&
                  commande['archive'] != true
              ? () => creerSousBon(commande)
              : null,
          sousBons: commandes
              .where(
                (bon) =>
                    bon['bon_principal_id']?.toString() ==
                    commande['id'].toString(),
              )
              .toList(),
          annulerSousBon: widget.role == 'PROPRIETAIRE'
              ? annulerBonFournisseur
              : null,
          ouvrirSousBon: ouvrirSousBonDepuisPage,
          receptionnerSousBon: (bon) => ouvrirReception(bon),
          marquerLivre: marquerLivre,
          modifierSousBon: widget.role == 'PROPRIETAIRE'
              ? modifierSousBonDepuisPage
              : null,
          actualiserBons: _actualiserCommandes,
          justificatifsSeuls:
              commande['archive'] == true ||
              commande['statut'] == 'ANNULEE' ||
              commande['statut'] == 'RECUE' ||
              commande['updated_at'] == null,
        ),
      ),
    );
    if (mounted) await charger();
  }

  Future<List<Map<String, dynamic>>> _actualiserCommandes() async {
    final actualisees = await Supa.getCommandesFournisseurs();
    if (mounted) setState(() => commandes = actualisees);
    return actualisees;
  }

  Future<void> ouvrirSousBonDepuisPage(Map<String, dynamic> sousBon) async {
    await ouvrirReception(sousBon, lectureSeule: true, consultation: true);
  }

  Future<void> ouvrirSousBonPourReception(Map<String, dynamic> sousBon) async {
    if (_bonPayeEtLivre(sousBon)) {
      await ouvrirReception(sousBon);
    } else {
      await ouvrirSousBonDepuisPage(sousBon);
    }
  }

  Future<void> modifierSousBonDepuisPage(Map<String, dynamic> sousBon) async {
    final modifiable =
        widget.role == 'PROPRIETAIRE' &&
        sousBon['archive'] != true &&
        sousBon['statut'] != 'ANNULEE' &&
        sousBon['statut'] != 'RECUE' &&
        !_bonPayePourReception(sousBon);
    if (modifiable) {
      await modifierBon(sousBon);
    } else {
      await ouvrirReception(sousBon, lectureSeule: true, consultation: true);
    }
  }

  Future<bool> creerSousBon(Map<String, dynamic> commande) async {
    try {
      final id = commande['id'].toString();
      final lignes = await Supa.getLignesCommandeFournisseur(id);
      if (!mounted) return false;
      final cree = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _CreationSousBon(
          bonId: id,
          devise: _deviseBon(commande),
          lignes: lignes,
        ),
      );
      if (cree == true && mounted) await charger();
      return cree == true;
    } catch (error) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de créer le sous-bon : ${texteErreur(error)}',
          ),
        ),
      );
      return false;
    }
  }

  Future<void> enregistrerReglement(
    Map<String, dynamic> commande, {
    required bool remboursement,
    Map<String, dynamic>? remboursementDe,
    String? ligneId,
    bool repriseSeulement = false,
  }) async {
    try {
      final bonReglement = remboursementDe == null
          ? commande
          : commandes
                .where(
                  (bon) =>
                      bon['id']?.toString() ==
                      remboursementDe['bon_id']?.toString(),
                )
                .firstOrNull;
      if (bonReglement == null) {
        throw StateError('Le bon du règlement initial est introuvable.');
      }
      final id = bonReglement['id'].toString();
      final lignes = remboursementDe == null
          ? (await Supa.getLignesCommandeFournisseur(id))
                .where(
                  (ligne) =>
                      ligneId == null || ligne['id'].toString() == ligneId,
                )
                .toList()
          : (remboursementDe['lignes'] as List? ?? const [])
                .whereType<Map>()
                .map((ligne) => Map<String, dynamic>.from(ligne))
                .where(
                  (ligne) =>
                      normaliserDecimal(
                        ligne['montant_remboursable']?.toString() ?? '',
                        positif: true,
                      ) !=
                      null,
                )
                .map((ligne) {
                  final quantite = int.tryParse(
                    ligne['quantite']?.toString() ?? '',
                  );
                  final idLigne = ligne['ligne_id']?.toString();
                  if (quantite == null || idLigne == null) {
                    throw const FormatException(
                      'Détail du règlement initial invalide.',
                    );
                  }
                  return {
                    ...ligne,
                    'id': idLigne,
                    'qte_commandee': quantite,
                    'montant_regle': ligne['montant'],
                  };
                })
                .toList();
      if (remboursementDe != null &&
          (remboursementDe['type'] != 'PAIEMENT' ||
              remboursementDe['id'] == null ||
              lignes.isEmpty)) {
        throw StateError(
          'Ce règlement ne contient aucun montant encore remboursable.',
        );
      }
      if (!mounted) return;
      final enregistre = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _ReglementFournisseur(
          bonId: id,
          devise: _deviseBon(bonReglement),
          lignes: lignes,
          remboursement: remboursement,
          remboursementDe: remboursementDe?['id']?.toString(),
          repriseSeulement: repriseSeulement,
        ),
      );
      if (enregistre == true && mounted) await charger();
    } catch (error) {
      if (!mounted) {
        return null;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de charger le règlement : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> retournerReglement(Map<String, dynamic> reglement) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Retourner intégralement ce règlement ?'),
        content: Text(
          'Le solde restant de ${reglement['montant']} ${reglement['devise']} '
          'sera remboursé. Le règlement initial sera conservé dans l’audit.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('CONFIRMER LE RETOUR'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    try {
      await Supa.retournerReglementFournisseur(
        reglement['id'].toString(),
        const Uuid().v4(),
      );
      if (!mounted) return;
      await charger();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Règlement retourné intégralement.')),
      );
    } catch (error) {
      if (!mounted) return null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de retourner le règlement : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _ouvrirArticlesReglement(
    BuildContext context,
    Map<String, dynamic> reglement,
    Map<String, dynamic>? ligneSelectionnee,
  ) async {
    final lignes =
        (reglement['lignes'] as List?)
            ?.map((ligne) => Map<String, dynamic>.from(ligne as Map))
            .where(
              (ligne) =>
                  ligneSelectionnee == null ||
                  ligne['ligne_id']?.toString() ==
                      ligneSelectionnee['ligne_id']?.toString(),
            )
            .toList() ??
        const <Map<String, dynamic>>[];
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Articles concernés'),
        content: SizedBox(
          width: 400,
          child: lignes.isEmpty
              ? const Text('Aucun article associé à ce règlement.')
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final ligne in lignes)
                        ListTile(
                          leading: ArticleImage(
                            chemin: ligne['photo_commande_url']?.toString(),
                            code: ligne['code']?.toString(),
                          ),
                          title: Text(
                            ligne['produit']?.toString() ?? 'Article',
                          ),
                          subtitle: Text(
                            'Code ${ligne['code']}'
                            '${ligne['quantite'] == null ? '' : ' · Qté ${ligne['quantite']}'}',
                          ),
                          trailing: Text(
                            '${ligne['montant']} ${reglement['devise']}',
                          ),
                        ),
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('FERMER'),
          ),
        ],
      ),
    );
  }

  Future<void> _ouvrirCibleReglement(
    Map<String, dynamic> reglement,
    Map<String, dynamic>? ligne,
  ) async {
    final bonId = reglement['bon_id']?.toString();
    final bon = commandes
        .where((commande) => commande['id']?.toString() == bonId)
        .firstOrNull;
    if (bon != null && bon['bon_principal_id'] != null) {
      await ouvrirReception(bon, lectureSeule: true, consultation: true);
      return;
    }
    await _ouvrirArticlesReglement(context, reglement, ligne);
  }

  Future<void> afficherReglements(Map<String, dynamic> commande) async {
    try {
      final historique = await Supa.getReglementsFournisseur(
        commande['id'].toString(),
      );
      if (!mounted) return;
      String? filtreReference;
      String? filtreArticle;
      await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
          builder: (context, actualiser) {
            final references = <String>{
              for (final r in historique)
                if (r['reference'] != null) r['reference'].toString(),
            }.toList()..sort();
            final articles = <String>{
              for (final r in historique)
                for (final l in (r['lignes'] as List? ?? const []))
                  if (l is Map && l['code'] != null) l['code'].toString(),
            }.toList()..sort();
            final filtre = historique.where((r) {
              if (filtreReference != null &&
                  r['reference']?.toString() != filtreReference) {
                return false;
              }
              if (filtreArticle != null &&
                  !(r['lignes'] as List? ?? const []).any(
                    (l) => l is Map && l['code']?.toString() == filtreArticle,
                  )) {
                return false;
              }
              return true;
            }).toList();
            return AlertDialog(
              title: const Text('Historique des règlements'),
              content: SizedBox(
                width: 440,
                child: historique.isEmpty
                    ? const Text('Aucun règlement enregistré.')
                    : SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (references.length > 1 || articles.isNotEmpty)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    if (references.length > 1)
                                      DropdownButton<String?>(
                                        key: const ValueKey(
                                          'filtre-historique-reference',
                                        ),
                                        value: filtreReference,
                                        hint: const Text('Bon ou sous-bon'),
                                        items: [
                                          const DropdownMenuItem(
                                            value: null,
                                            child: Text('Tous les bons'),
                                          ),
                                          for (final reference in references)
                                            DropdownMenuItem(
                                              value: reference,
                                              child: Text(reference),
                                            ),
                                        ],
                                        onChanged: (valeur) => actualiser(
                                          () => filtreReference = valeur,
                                        ),
                                      ),
                                    if (articles.isNotEmpty)
                                      DropdownButton<String?>(
                                        key: const ValueKey(
                                          'filtre-historique-article',
                                        ),
                                        value: filtreArticle,
                                        hint: const Text('Article'),
                                        items: [
                                          const DropdownMenuItem(
                                            value: null,
                                            child: Text('Tous les articles'),
                                          ),
                                          for (final code in articles)
                                            DropdownMenuItem(
                                              value: code,
                                              child: Text(code),
                                            ),
                                        ],
                                        onChanged: (valeur) => actualiser(
                                          () => filtreArticle = valeur,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            if (filtre.isEmpty)
                              const Text('Aucun règlement pour ce filtre.'),
                            for (final reglement in filtre)
                              Builder(
                                builder: (context) {
                                  final lignes =
                                      (reglement['lignes'] as List?) ??
                                      const [];
                                  final peutRetourner = lignes
                                      .whereType<Map>()
                                      .any(
                                        (ligne) =>
                                            normaliserDecimal(
                                              ligne['montant_remboursable']
                                                      ?.toString() ??
                                                  '',
                                              positif: true,
                                            ) !=
                                            null,
                                      );
                                  final premiere = lignes.isEmpty
                                      ? null
                                      : Map<String, dynamic>.from(
                                          lignes.first as Map,
                                        );
                                  return ListTile(
                                    leading: ArticleImage(
                                      chemin: premiere?['photo_commande_url']
                                          ?.toString(),
                                      code: premiere?['code']?.toString(),
                                      nombrePhotos: lignes.length > 1
                                          ? lignes.length
                                          : null,
                                    ),
                                    title: Text(
                                      '${reglement['type'] == 'HISTORIQUE'
                                          ? 'Paiement historique'
                                          : reglement['type'] == 'REMBOURSEMENT'
                                          ? 'Remboursement'
                                          : 'Paiement'} · ${reglement['montant']} ${reglement['devise']}',
                                    ),
                                    subtitle: Text(
                                      '${reglement['reference']}'
                                      '${reglement['created_at'] == null ? ' · date et origine non renseignées' : '\n${reglement['created_at']} · ${reglement['origine']} ${reglement['compte'] ?? ''} · ${reglement['mode']} · ${reglement['auteur']}'}'
                                      '${reglement['remboursement_de'] == null ? '' : '\nRemboursement du règlement ${reglement['remboursement_de']}'}',
                                    ),
                                    trailing:
                                        peutRetourner &&
                                            !_familleEntierementPayee(commande)
                                        ? PopupMenuButton<String>(
                                            tooltip: 'Retourner ce règlement',
                                            onSelected: (action) async {
                                              if (action == 'partiel') {
                                                await enregistrerReglement(
                                                  commande,
                                                  remboursement: true,
                                                  remboursementDe: reglement,
                                                );
                                              } else {
                                                await retournerReglement(
                                                  reglement,
                                                );
                                              }
                                            },
                                            itemBuilder: (_) => const [
                                              PopupMenuItem(
                                                value: 'partiel',
                                                child: Text(
                                                  'Remboursement partiel',
                                                ),
                                              ),
                                              PopupMenuItem(
                                                value: 'complet',
                                                child: Text('Retour intégral'),
                                              ),
                                            ],
                                            child: const Icon(Icons.undo),
                                          )
                                        : null,
                                    onTap: lignes.isEmpty
                                        ? null
                                        : () => _ouvrirArticlesReglement(
                                            context,
                                            reglement,
                                            null,
                                          ),
                                  );
                                },
                              ),
                          ],
                        ),
                      ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text('FERMER'),
                ),
              ],
            );
          },
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de charger l’historique : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> marquerPaye(Map<String, dynamic> commande) async {
    String? cleReglementEnAttente;
    if (commande['statut_paiement'] != null) {
      try {
        final cle = _cleReglementEnAttente(commande['id'].toString());
        final attente = await const FlutterSecureStorage().read(key: cle);
        if (!mounted) return;
        if (attente != null) cleReglementEnAttente = cle;
      } catch (error) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Stockage indisponible : ${texteErreur(error)}'),
          ),
        );
        return;
      }
    }
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Marquer ce bon payé ?'),
        content: Text(
          commande['statut_paiement'] != null
              ? commande['bon_principal_id'] == null
                    ? 'Le solde de tous les articles de ce bon et de ses sous-bons sera enregistré comme paiement externe. '
                          'La simulation associée sera verrouillée après le paiement.'
                    : 'Le solde de ce sous-bon sera enregistré comme paiement externe. '
                          'La simulation sera verrouillée lorsque le bon parent et tous ses sous-bons seront entièrement payés.'
              : commande['simulation_id'] == null
              ? 'Confirmez que ce bon a été payé.'
              : 'Confirmez que ce bon a été payé. La simulation associée '
                    'restera modifiable jusqu’au paiement intégral du bon, puis sera verrouillée.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('MARQUER PAYÉ'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    try {
      await Supa.marquerBonFournisseurPaye(commande['id'].toString());
      await _actualiserCommandes();
      if (!mounted) return;
      if (cleReglementEnAttente != null) {
        try {
          await const FlutterSecureStorage().delete(key: cleReglementEnAttente);
        } catch (error) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                'Bon marqué payé, mais le règlement en attente n’a pas pu être effacé : ${texteErreur(error)}',
              ),
            ),
          );
          return;
        }
      }
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Bon marqué payé.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de marquer le bon payé : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<bool> marquerLivre(Map<String, dynamic> bon) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmer la livraison ?'),
        content: Text('Marquer ${bon['reference']} comme livré ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('CONFIRMER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return false;
    try {
      if (bon['livraison_reportee'] == true &&
          bon['livraison_complete'] == true &&
          _familleEntierementPayee(bon)) {
        await Supa.confirmerLivraisonFournisseurReportee(bon['id'].toString());
      } else {
        await Supa.marquerBonFournisseurLivre(bon['id'].toString());
      }
      await _actualiserCommandes();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Livraison confirmée.')));
      }
      return true;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de confirmer la livraison : ${texteErreur(error)}',
            ),
          ),
        );
      }
      return false;
    }
  }

  Future<void> ouvrirReception(
    Map<String, dynamic> commande, {
    bool lectureSeule = false,
    bool consultation = false,
  }) async {
    Widget construireReception(Map<String, dynamic> bon) {
      final id = bon['id'].toString();
      final consultationForcee =
          !lectureSeule && !_famillePretePourReception(bon);
      return ReceptionCommandePage(
        commande: bon,
        role: widget.role,
        marquerLivre:
            widget.role == 'PROPRIETAIRE' &&
                bon['archive'] != true &&
                _peutMarquerLivre(bon)
            ? marquerLivre
            : null,
        repousserLivraison:
            widget.role == 'PROPRIETAIRE' &&
                bon['archive'] != true &&
                bon['statut'] == 'EN_ATTENTE'
            ? repousserLivraison
            : null,
        nomFournisseur: nomFournisseur(
          bon['fournisseur_id'],
          reference: bon['reference']?.toString(),
        ),
        lectureSeule: lectureSeule || consultationForcee,
        consultation: consultation || consultationForcee,
        sousBons: commandes
            .where((element) => element['bon_principal_id']?.toString() == id)
            .toList(),
        ouvrirSousBon: ouvrirSousBonPourReception,
        ouvrirCibleReglement: _ouvrirCibleReglement,
        exporterPdf: widget.role == 'PROPRIETAIRE' && consultation
            ? () => ouvrirPdf(bon)
            : null,
        exporterExcel: widget.role == 'PROPRIETAIRE' && consultation
            ? () => exporterExcel(bon)
            : null,
        suivreReception: widget.suivreReception,
      );
    }

    final actualisee = await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => construireReception(commande)),
    );
    if (actualisee == true && mounted) await charger();
  }

  Future<void> archiverBon(Map<String, dynamic> commande) async {
    if (commande['statut'] != 'RECUE') {
      final confirme = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Archiver ce bon de commande ?'),
          content: Text(
            'Le bon ${commande['reference']} restera inchangé. '
            'Sa réception sera suspendue jusqu’à sa restauration.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('RETOUR'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('ARCHIVER'),
            ),
          ],
        ),
      );
      if (confirme != true || !mounted) return;
    }

    try {
      await Supa.archiverBonFournisseur(commande['id'].toString());
      if (!mounted) return;
      await charger();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bon déplacé dans les archives.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Archivage impossible : ${texteErreur(error)}'),
          ),
        );
      }
    }
  }

  Future<bool> annulerBonFournisseur(Map<String, dynamic> commande) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Annuler ce sous-bon ?'),
        content: const Text(
          'Les quantités non réceptionnées seront réintégrées au bon parent. '
          'Remboursez d’abord intégralement les règlements du sous-bon.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('CONFIRMER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return false;
    try {
      await Supa.annulerBonFournisseur(commande['id'].toString());
      if (!mounted) return false;
      await charger();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sous-bon annulé et quantités réintégrées.'),
        ),
      );
      return true;
    } catch (error) {
      if (!mounted) return false;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’annuler le sous-bon : ${texteErreur(error)}',
          ),
        ),
      );
      return false;
    }
  }

  Future<void> restaurerBon(Map<String, dynamic> commande) async {
    try {
      await Supa.restaurerBonFournisseur(commande['id'].toString());
      if (!mounted) return;
      await charger();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Bon restauré dans la liste principale.'),
          ),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Restauration impossible : ${texteErreur(error)}'),
          ),
        );
      }
    }
  }

  Future<void> supprimerBonArchive(Map<String, dynamic> commande) async {
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Supprimer définitivement ce bon ?'),
        content: Text(
          'Le bon ${commande['reference']} disparaîtra des archives. '
          'Une trace technique sera conservée pour l’historique.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('SUPPRIMER DÉFINITIVEMENT'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted) return;
    try {
      await Supa.supprimerBonFournisseurArchive(commande['id'].toString());
      if (!mounted) return;
      await charger();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Bon supprimé des archives.')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Suppression impossible : ${texteErreur(error)}'),
          ),
        );
      }
    }
  }

  Future<void> definirAccesReception(
    Map<String, dynamic> commande,
    bool valeur,
  ) async {
    final id = commande['id'].toString();
    if (_autorisationsEnCours.contains(id)) return;
    setState(() => _autorisationsEnCours.add(id));
    try {
      await Supa.definirAccesReceptionFournisseur(id, valeur);
      if (mounted)
        setState(() => commande['reception_gestionnaire_autorisee'] = valeur);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de modifier l’autorisation : ${texteErreur(error)}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _autorisationsEnCours.remove(id));
    }
  }

  String nomFournisseur(Object? id, {String? reference}) {
    if (widget.role != 'PROPRIETAIRE') return 'Fournisseur';
    for (final fournisseur in fournisseurs) {
      if (fournisseur['id'].toString() == id?.toString()) {
        return fournisseur['nom']?.toString() ?? 'Fournisseur';
      }
    }
    return reference == 'CF-000000-0000002' ? 'Alibaba' : 'Fournisseur';
  }

  /// Lignes d'un bon fournisseur à exporter : pour un bon principal, les
  /// lignes de la famille entière (lui-même et tous ses sous-bons), pour un
  /// sous-bon, seulement les siennes.
  List<Map<String, dynamic>> _bonsFamilleBon(Map<String, dynamic> commande) {
    if (commande['bon_principal_id'] != null) return [commande];
    return [
      commande,
      ...commandes.where(
        (bon) =>
            bon['bon_principal_id']?.toString() == commande['id'].toString() &&
            bon['statut'] != 'ANNULEE',
      ),
    ];
  }

  Future<List<Map<String, dynamic>>> _lignesFamilleBon(
    Map<String, dynamic> commande,
  ) async {
    final toutes = <Map<String, dynamic>>[];
    for (final bon in _bonsFamilleBon(commande)) {
      toutes.addAll(
        await Supa.getLignesCommandeFournisseur(bon['id'].toString()),
      );
    }
    return toutes;
  }

  Future<void> ouvrirPdf(Map<String, dynamic> commande) async {
    try {
      final proprietaire = widget.role == 'PROPRIETAIRE';
      final lignes = await _lignesFamilleBon(commande);
      if (!mounted) return;
      final fournisseur = _fournisseurDuBon(fournisseurs, commande);
      final devise = _deviseBon(commande);
      final photos = await _chargerPhotosCommandePdf(lignes);
      final justificatifs = proprietaire
          ? await _chargerJustificatifsExport(_bonsFamilleBon(commande))
          : <_JustificatifExport>[];
      if (!mounted) return;
      final bytes = await _genererPdfCommande(
        reference: commande['reference'].toString(),
        fournisseur: fournisseur['nom'].toString(),
        contact: fournisseur['contact']?.toString() ?? '',
        datePrevue: commande['date_prevue']?.toString() ?? 'Non définie',
        articles: _lignesPdf(lignes, devise),
        total:
            _totalLignes(lignes) ?? commande['total_devise']?.toString() ?? '—',
        devise: devise,
        afficherPrix: proprietaire,
        afficherFournisseur: proprietaire,
        photos: photos,
        justificatifs: justificatifs,
      );
      await Printing.layoutPdf(
        name: '${_referenceFichierBon(commande['reference'].toString())}.pdf',
        onLayout: (_) async => bytes,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible de générer le PDF : ${texteErreur(error)}'),
        ),
      );
    }
  }

  Future<void> exporterExcel(Map<String, dynamic> commande) async {
    try {
      final proprietaire = widget.role == 'PROPRIETAIRE';
      final lignes = await _lignesFamilleBon(commande);
      final fournisseur = _fournisseurDuBon(fournisseurs, commande);
      final images = <XlsxEmbeddedImage>[];
      final rows = <List<Object?>>[];
      final hyperlinks = <XlsxHyperlink>[];
      final devise = _deviseBon(commande);
      for (var index = 0; index < lignes.length; index++) {
        final ligne = lignes[index];
        final imagePath = _photoLigneCommande(ligne);
        if (imagePath != null) {
          final bytes = await chargerOctetsPhoto(imagePath);
          images.add(
            XlsxEmbeddedImage(
              rowIndex: index,
              bytes: bytes,
              extension: _extensionImage(bytes),
            ),
          );
        }
        final quantite = (ligne['qte_commandee'] as num).toInt();
        final prixAchat = proprietaire ? ligne['prix_devise'] as num? : null;
        rows.add([
          '',
          ligne['produit'].toString(),
          ligne['code'].toString(),
          quantite,
          if (proprietaire) ...[
            prixAchat,
            prixAchat == null ? null : prixAchat * quantite,
            _statutPaiementLigne(ligne) ?? '',
            '',
          ],
        ]);
      }
      final recus = proprietaire
          ? await _chargerJustificatifsExport(_bonsFamilleBon(commande))
          : <_JustificatifExport>[];
      for (var index = 0; index < recus.length; index++) {
        final rowIndex = rows.length;
        rows.add([
          '',
          '',
          '',
          '',
          '',
          '',
          '',
          'Bon ${recus[index].referenceBon} · Justificatif ${index + 1} - Ouvrir',
        ]);
        hyperlinks.add(
          XlsxHyperlink(
            rowIndex: rowIndex,
            columnIndex: 7,
            url: await Supa.urlRecuFournisseurPourExport(recus[index].chemin),
          ),
        );
      }

      final bytes = creerClasseurExcel(
        headers: [
          'Image',
          'Article',
          'Code-barres',
          'Quantité',
          if (proprietaire) ...[
            'Prix d’achat ($devise)',
            'Total ($devise)',
            'Statut paiement',
            'Documents associés',
          ],
        ],
        rows: rows,
        images: images,
        hyperlinks: hyperlinks,
      );
      final nom =
          '${_referenceFichierBon(commande['reference'].toString())}.xlsx';
      await SharePlus.instance.share(
        ShareParams(
          title: 'Bon de commande ${commande['reference']}',
          text: proprietaire ? 'Fournisseur : ${fournisseur['nom']}' : null,
          files: [
            XFile.fromData(
              bytes,
              mimeType:
                  'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
              name: nom,
            ),
          ],
          fileNameOverrides: [nom],
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’exporter le fichier Excel : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<DateTime?> repousserLivraison(Map<String, dynamic> commande) async {
    final prevue = DateTime.tryParse(commande['date_prevue']?.toString() ?? '');
    final aujourdhui = heureCameroun(DateTime.now());
    final minimum = DateTime(aujourdhui.year, aujourdhui.month, aujourdhui.day);
    final apresPrevue = prevue == null
        ? minimum
        : DateTime(prevue.year, prevue.month, prevue.day + 1);
    final premiere = apresPrevue.isAfter(minimum) ? apresPrevue : minimum;
    final date = await showDatePicker(
      context: context,
      initialDate: premiere,
      firstDate: premiere,
      lastDate: premiere.add(const Duration(days: 365)),
      helpText: 'Nouvelle date de livraison',
    );
    if (date == null || !mounted) return null;
    try {
      await Supa.repousserBonFournisseur(commande['id'].toString(), date);
      if (!mounted) return null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            commande['simulation_id'] == null
                ? 'Livraison repoussée.'
                : 'Livraison repoussée. La période de la simulation est ajustée.',
          ),
        ),
      );
      await charger();
      return date;
    } catch (error) {
      if (!mounted) return null;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de repousser la livraison : ${texteErreur(error)}',
          ),
        ),
      );
      return null;
    }
  }

  bool _livraisonDepassee(Map<String, dynamic> commande) {
    final prevue = DateTime.tryParse(commande['date_prevue']?.toString() ?? '');
    if (prevue == null) return false;
    final maintenant = heureCameroun(DateTime.now());
    return DateTime(
      prevue.year,
      prevue.month,
      prevue.day,
    ).isBefore(DateTime(maintenant.year, maintenant.month, maintenant.day));
  }

  Future<void> imprimerEtiquettes(Map<String, dynamic> commande) async {
    try {
      Future<bool> autorisee() async {
        if (widget.role != 'GESTIONNAIRE') return true;
        final autorisation = await Supa.verifierAccesReceptionFournisseur(
          commande['id'].toString(),
        );
        if (!autorisation && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'La réception n’est pas autorisée par le propriétaire.',
              ),
            ),
          );
        }
        return autorisation && mounted;
      }

      if (!await autorisee()) return;
      final lignes = await Supa.getLignesCommandeFournisseur(
        commande['id'].toString(),
      );
      if (!mounted || !await autorisee()) return;
      await _imprimerEtiquettesCommande(
        commande['reference'].toString(),
        lignes,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de générer la fiche d’étiquettes : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Widget _menuActionsBon(Map<String, dynamic> commande) {
    final proprietaire = widget.role == 'PROPRIETAIRE';
    final gestionnaire = widget.role == 'GESTIONNAIRE';
    final payee = _bonPayePourReception(commande);
    final enReception = [
      'EN_ATTENTE',
      'PARTIELLE',
    ].contains(commande['statut']);
    PopupMenuItem<String> action(
      String valeur,
      String libelle,
      IconData icone, {
      bool enabled = true,
    }) => PopupMenuItem<String>(
      value: valeur,
      enabled: enabled,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icone),
          const SizedBox(width: 12),
          Flexible(child: Text(libelle)),
        ],
      ),
    );

    return PopupMenuButton<String>(
      tooltip: 'Actions du bon',
      onSelected: (valeur) {
        switch (valeur) {
          case 'pdf':
            ouvrirPdf(commande);
          case 'excel':
            exporterExcel(commande);
          case 'whatsapp':
            ecrireSurWhatsApp(
              context,
              _fournisseurDuBon(fournisseurs, commande)['contact']?.toString(),
              message:
                  'Bonjour, à propos du bon de commande ${commande['reference']} :',
            );
          case 'etiquettes':
            imprimerEtiquettes(commande);
          case 'archiver':
            archiverBon(commande);
        }
      },
      itemBuilder: (_) => [
        if (proprietaire) ...[
          action('pdf', 'VOIR LE PDF', Icons.picture_as_pdf),
          action('excel', 'EXPORTER EXCEL', Icons.table_view),
          if (lienWhatsApp(
                _fournisseurDuBon(
                  fournisseurs,
                  commande,
                )['contact']?.toString(),
              ) !=
              null)
            action('whatsapp', 'ÉCRIRE SUR WHATSAPP', Icons.chat),
        ],
        if (gestionnaire &&
            payee &&
            commande['reception_gestionnaire_autorisee'] == true) ...[
          action('pdf', 'VOIR LE PDF', Icons.picture_as_pdf),
          action('excel', 'EXPORTER EXCEL', Icons.table_view),
        ],
        if (_bonPayeEtLivre(commande) &&
            enReception &&
            (proprietaire ||
                (gestionnaire &&
                    commande['reception_gestionnaire_autorisee'] == true)))
          action('etiquettes', 'FICHE CODES-BARRES', Icons.local_print_shop),
        if (proprietaire)
          action('archiver', 'Archiver', Icons.archive_outlined),
      ],
    );
  }

  bool _correspondStatutFiltre(Map<String, dynamic> commande) {
    switch (statutFiltre) {
      case 'EN_ATTENTE':
        return ['EN_ATTENTE', 'PARTIELLE'].contains(commande['statut']);
      case 'RECUE':
        return commande['statut'] == 'RECUE';
      case 'PAYE':
        return _familleEntierementPayee(commande) ||
            _bonPayePourReception(commande);
      default:
        return true;
    }
  }

  bool _correspondRecherche(Map<String, dynamic> commande) {
    if (_codeArticleRecherche != null) {
      return _bonsPourArticle.contains(commande['id'].toString());
    }
    final recherche = _rechercheCommande.trim().toLowerCase();
    if (recherche.isEmpty) return true;
    final groupeId =
        _groupesBons[commande['id'].toString()] ?? commande['groupe_id'];
    final texte = [
      commande['reference'],
      nomFournisseur(
        commande['fournisseur_id'],
        reference: commande['reference']?.toString(),
      ),
      _libellesGroupes[groupeId?.toString()],
    ].whereType<Object>().join(' ').toLowerCase();
    return texte.contains(recherche);
  }

  bool _peutOuvrirBon(Map<String, dynamic> commande) =>
      afficherArchives ||
      widget.role == 'PROPRIETAIRE' ||
      (_famillePretePourReception(commande) &&
          commande['reception_gestionnaire_autorisee'] == true);

  Future<void> _conserverPositionBon(
    Map<String, dynamic> commande,
    Future<void> Function() ouvrir,
  ) async {
    final position = _positionBons.capturer(commande['id'].toString());
    await ouvrir();
    if (!mounted) return;
    await _positionBons.restaurer(position);
    if (mounted) _surbrillerBonAuRetour(commande['id'].toString());
  }

  void _surbrillerBonAuRetour(String id) {
    _timerSurbrillanceRetour?.cancel();
    setState(() => _bonEnSurbrillance = id);
    _timerSurbrillanceRetour = Timer(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() => _bonEnSurbrillance = null);
    });
  }

  Future<void> _ouvrirDepuisListe(Map<String, dynamic> commande) =>
      _conserverPositionBon(
        commande,
        () => afficherArchives || commande['statut'] == 'RECUE'
            ? ouvrirReception(commande, lectureSeule: true, consultation: true)
            : ouvrirReception(commande),
      );

  void _modifierRecherche(String valeur) {
    _generationRechercheArticle++;
    setState(() {
      _rechercheCommande = valeur;
      _codeArticleRecherche = null;
      _bonsPourArticle = {};
      _rechercheArticleEnCours = false;
      _erreurRechercheArticle = null;
    });
  }

  Future<void> _rechercherBonsPourArticle(String code) async {
    final generation = ++_generationRechercheArticle;
    final bons = List<Map<String, dynamic>>.of(commandes);
    setState(() {
      _codeArticleRecherche = code;
      _rechercheCommande = code;
      _rechercheController.text = code;
      _rechercheArticleEnCours = true;
      _erreurRechercheArticle = null;
      _bonsPourArticle = {};
    });
    try {
      final correspondances = <String>{};
      for (var debut = 0; debut < bons.length; debut += 8) {
        final lot = bons.skip(debut).take(8);
        final resultats = await Future.wait(
          lot.map((bon) async {
            final id = bon['id']?.toString();
            if (id == null || id.isEmpty) {
              throw StateError('Identifiant du bon indisponible.');
            }
            final lignes = await Supa.getLignesCommandeFournisseur(id);
            return MapEntry(bon, lignes);
          }),
        );
        if (!mounted || generation != _generationRechercheArticle) return;
        for (final resultat in resultats) {
          if (resultat.value.any(
            (ligne) => ligne['code']?.toString() == code,
          )) {
            final bon = resultat.key;
            correspondances.add(
              (bon['bon_principal_id'] ?? bon['id']).toString(),
            );
          }
        }
      }
      if (!mounted || generation != _generationRechercheArticle) return;
      setState(() {
        _bonsPourArticle = correspondances;
        _rechercheArticleEnCours = false;
      });
    } catch (error) {
      if (!mounted || generation != _generationRechercheArticle) return;
      setState(() {
        _erreurRechercheArticle = texteErreur(error);
        _rechercheArticleEnCours = false;
      });
    }
  }

  Future<void> _scannerArticlePourRecherche() async {
    final code = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerPage()),
    );
    if (!mounted || code == null || code.trim().isEmpty) return;
    await _rechercherBonsPourArticle(code.trim());
  }

  Future<void> _photographierArticlePourRecherche() async {
    final produit = await rechercherArticleParPhoto(
      context,
      Donnees.produits,
      role: widget.role,
    );
    if (!mounted || produit == null) return;
    await _rechercherBonsPourArticle(produit.code);
  }

  String _statutLivraison(Map<String, dynamic> commande) {
    if (commande['livraison_reportee'] == true &&
        commande['livraison_complete'] == true) {
      return 'LIVRAISON REPORTÉE';
    }
    if (commande['livraison_partielle'] == true) return 'LIVRÉ PARTIEL';
    if (commande['livre'] == true || commande['livraison_complete'] == true) {
      return 'LIVRÉE';
    }
    return 'À LIVRER';
  }

  Widget _statutsBon(Map<String, dynamic> commande, {bool enLigne = false}) {
    final statuts = <Widget>[
      if (widget.role == 'PROPRIETAIRE') _BadgePaiementFamille(bon: commande),
      Chip(
        visualDensity: VisualDensity.compact,
        label: Text(_statutLivraison(commande)),
        labelStyle: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color:
              commande['livre'] == true ||
                  commande['livraison_complete'] == true
              ? Colors.amber.shade900
              : null,
        ),
        backgroundColor:
            commande['livre'] == true || commande['livraison_complete'] == true
            ? Colors.amber.shade100
            : Colors.blueGrey.shade100,
        side: BorderSide.none,
      ),
      _StatutCommande(statut: commande['statut'].toString()),
    ];
    if (enLigne) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var index = 0; index < statuts.length; index++) ...[
            if (index > 0) const SizedBox(width: 4),
            statuts[index],
          ],
        ],
      );
    }
    return Wrap(spacing: 4, runSpacing: 2, children: statuts);
  }

  Widget _autorisationReception(Map<String, dynamic> commande) {
    if (!peutAutoriserReception(commande)) {
      return const SizedBox.shrink();
    }
    final id = commande['id'].toString();
    final enCours = _autorisationsEnCours.contains(id);
    return Tooltip(
      message: 'Autoriser la réception par les gestionnaires',
      child: enCours
          ? const SizedBox(
              width: 40,
              height: 40,
              child: Padding(
                padding: EdgeInsets.all(12),
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
            )
          : Checkbox(
              value: commande['reception_gestionnaire_autorisee'] == true,
              onChanged: (value) =>
                  definirAccesReception(commande, value == true),
            ),
    );
  }

  bool peutAutoriserReception(Map<String, dynamic> commande) =>
      widget.role == 'PROPRIETAIRE' &&
      !afficherArchives &&
      commande['statut'] != 'RECUE';

  Widget _actionsBon(Map<String, dynamic> commande) {
    final peutVoir =
        widget.role == 'PROPRIETAIRE' ||
        (widget.role == 'GESTIONNAIRE' &&
            commande['reception_gestionnaire_autorisee'] == true &&
            _bonPayePourReception(commande));
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (peutVoir)
          IconButton(
            tooltip: 'Voir le bon de commande',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.visibility_outlined),
            onPressed: () => _conserverPositionBon(
              commande,
              () => ouvrirReception(
                commande,
                lectureSeule: true,
                consultation: true,
              ),
            ),
          ),
        if (widget.role == 'PROPRIETAIRE' &&
            !afficherArchives &&
            commande['statut'] != 'RECUE')
          IconButton(
            tooltip: 'Modifier le bon',
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.edit_outlined),
            onPressed: () =>
                _conserverPositionBon(commande, () => modifierBon(commande)),
          ),
        if (afficherArchives && widget.role == 'PROPRIETAIRE')
          PopupMenuButton<String>(
            tooltip: 'Actions du bon',
            onSelected: (action) {
              if (action == 'supprimer') {
                supprimerBonArchive(commande);
              } else if (action == 'restaurer') {
                restaurerBon(commande);
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'restaurer', child: Text('Restaurer')),
              PopupMenuItem(
                value: 'supprimer',
                child: Text('Supprimer définitivement'),
              ),
            ],
          )
        else if (!afficherArchives &&
            (widget.role == 'PROPRIETAIRE' ||
                (widget.role == 'GESTIONNAIRE' &&
                    _bonPayePourReception(commande) &&
                    commande['reception_gestionnaire_autorisee'] == true)))
          _menuActionsBon(commande),
      ],
    );
  }

  String _resumeContenu(Map<String, dynamic> commande) {
    final articles = commande['nombre_articles'];
    final sousBons = commande['nombre_sous_bons'];
    return [
      if (articles != null)
        '$articles ligne${articles == 1 ? '' : 's'} d’articles',
      if (sousBons != null && commande['bon_principal_id'] == null)
        '$sousBons sous-bon${sousBons == 1 ? '' : 's'}',
      if (commande['reference_bon_principal'] != null)
        'Sous-bon de ${commande['reference_bon_principal']}',
      if (articles == null &&
          sousBons == null &&
          commande['reference_bon_principal'] == null)
        '—',
    ].join(' · ');
  }

  Widget _ligneCommandeMobile(Map<String, dynamic> commande) {
    final groupeId =
        _groupesBons[commande['id'].toString()] ?? commande['groupe_id'];
    final groupe = _libellesGroupes[groupeId?.toString()];
    final retard =
        ['EN_ATTENTE', 'PARTIELLE'].contains(commande['statut']) &&
        _livraisonDepassee(commande);
    return Card(
      key: _positionBons.cle(commande['id'].toString()),
      color: _bonEnSurbrillance == commande['id'].toString()
          ? const Color(0xFFEAF8EE)
          : null,
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: _peutOuvrirBon(commande)
            ? () => _ouvrirDepuisListe(commande)
            : null,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        LigneCopiable(
                          valeur: commande['reference']?.toString(),
                          libelle: 'la référence',
                          enfant: Text(
                            commande['reference'].toString(),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                        ),
                        Text(
                          [
                            nomFournisseur(
                              commande['fournisseur_id'],
                              reference: commande['reference']?.toString(),
                            ),
                            if (groupe != null) 'Groupe : $groupe',
                          ].join(' · '),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  _actionsBon(commande),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('Prévue : ${commande['date_prevue'] ?? 'Non définie'}'),
                  if (retard)
                    const Chip(
                      visualDensity: VisualDensity.compact,
                      label: Text('RETARD'),
                      labelStyle: TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.bold,
                        fontSize: 10,
                      ),
                      backgroundColor: Colors.red,
                    ),
                ],
              ),
              Text(_resumeContenu(commande)),
              const SizedBox(height: 4),
              _statutsBon(commande),
              if (commande['issue_de_simulation'] == true)
                widget.role == 'PROPRIETAIRE' &&
                        commande['simulation_id'] != null
                    ? TextButton.icon(
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => SimulationObjectifPage(
                              simulationInitialeId: commande['simulation_id']
                                  .toString(),
                            ),
                          ),
                        ),
                        icon: const Icon(Icons.link),
                        label: Text(
                          'Simulation n° ${commande['simulation_numero']}',
                        ),
                      )
                    : Text('Simulation n° ${commande['simulation_numero']}'),
              Row(
                children: [
                  if (peutAutoriserReception(commande)) ...[
                    _autorisationReception(commande),
                    const Flexible(
                      child: Text(
                        'Autoriser la réception par les gestionnaires',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (widget.role == 'PROPRIETAIRE')
                    Text(
                      '${commande['total_devise']} ${_deviseBon(commande)}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final peutCreer = widget.role == 'PROPRIETAIRE';
    final statusChips = const [
      ('TOUS', 'Tous'),
      ('EN_ATTENTE', 'En attente de réception'),
      ('RECUE', 'Reçus'),
      ('PAYE', 'Payés'),
    ];
    final commandesFiltrees = commandes.where((commande) {
      if (commande['bon_principal_id'] != null) return false;
      final archive =
          commande['archive'] == true || commande['statut'] == 'ANNULEE';
      return archive == afficherArchives &&
          correspondGroupe(
            _groupeFiltre,
            _groupesBons[commande['id'].toString()] ?? commande['groupe_id'],
          ) &&
          (afficherArchives || _correspondStatutFiltre(commande)) &&
          _correspondRecherche(commande);
    }).toList();
    _positionBons.ids = [
      for (final commande in commandesFiltrees) commande['id'].toString(),
    ];
    return Scaffold(
      backgroundColor: fond,
      appBar: AppBar(
        title: LayoutBuilder(
          builder: (context, contraintes) => Row(
            children: [
              const Expanded(
                child: Text(
                  'BONS DE COMMANDE',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (peutCreer && !afficherArchives) ...[
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: nouvelleCommande,
                  style: FilledButton.styleFrom(
                    backgroundColor: bleuNuit,
                    foregroundColor: Colors.white,
                    shape: const StadiumBorder(),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  icon: const Icon(Icons.add, size: 18),
                  label: Text(
                    'NOUVEAU BON',
                    style: TextStyle(
                      fontSize: contraintes.maxWidth < 390 ? 10 : 12,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          IconButton(
            tooltip: afficherArchives
                ? 'Afficher les bons actifs'
                : 'Afficher les bons archivés',
            icon: const Icon(Icons.archive_outlined),
            onPressed: () =>
                setState(() => afficherArchives = !afficherArchives),
          ),
        ],
      ),
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Impossible de charger les commandes : ${texteErreur(erreur)}',
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: charger,
                      child: const Text('RÉESSAYER'),
                    ),
                  ],
                ),
              ),
            )
          : RefreshIndicator(
              onRefresh: charger,
              child: Column(
                children: [
                  Container(
                    color: Colors.white,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_erreurActualisation != null)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Text(
                              'Actualisation des autorisations impossible : $_erreurActualisation',
                            ),
                          ),
                        TextField(
                          controller: _rechercheController,
                          decoration: InputDecoration(
                            hintText: 'Rechercher par référence ou fournisseur',
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (scannerCodeBarresDisponible) ...[
                                  IconButton(
                                    tooltip: 'Rechercher un article par photo',
                                    onPressed:
                                        _photographierArticlePourRecherche,
                                    icon: const Icon(
                                      Icons.add_a_photo_outlined,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Scanner un article',
                                    onPressed: _scannerArticlePourRecherche,
                                    icon: const Icon(Icons.qr_code_scanner),
                                  ),
                                ],
                                if (_rechercheCommande.isNotEmpty)
                                  IconButton(
                                    tooltip: 'Effacer la recherche',
                                    onPressed: () {
                                      _rechercheController.clear();
                                      _modifierRecherche('');
                                    },
                                    icon: const Icon(Icons.close),
                                  ),
                              ],
                            ),
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: _modifierRecherche,
                        ),
                        if (!afficherArchives)
                          Material(
                            color: Colors.white,
                            child: ExpansionTile(
                              title: const Text('Filtres'),
                              tilePadding: EdgeInsets.zero,
                              childrenPadding: const EdgeInsets.only(bottom: 8),
                              maintainState: true,
                              children: [
                                DropdownButtonFormField<String>(
                                  key: const ValueKey('filtre-statut-bon'),
                                  initialValue: statutFiltre,
                                  isExpanded: true,
                                  decoration: const InputDecoration(
                                    labelText: 'Statut',
                                    border: OutlineInputBorder(),
                                    isDense: true,
                                  ),
                                  items: [
                                    for (final (valeur, libelle) in statusChips)
                                      DropdownMenuItem(
                                        value: valeur,
                                        child: Text(libelle),
                                      ),
                                  ],
                                  onChanged: (valeur) {
                                    if (valeur != null) {
                                      setState(() => statutFiltre = valeur);
                                    }
                                  },
                                ),
                                if (widget.role == 'PROPRIETAIRE')
                                  FiltreGroupe(
                                    valeur: _groupeFiltre,
                                    onChanged: (v) =>
                                        setState(() => _groupeFiltre = v),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Builder(
                      builder: (context) {
                        if (_rechercheArticleEnCours) {
                          return const Center(
                            child: CircularProgressIndicator(),
                          );
                        }
                        if (_erreurRechercheArticle != null) {
                          return Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Recherche des bons impossible : $_erreurRechercheArticle',
                                ),
                                TextButton(
                                  onPressed: () => _rechercherBonsPourArticle(
                                    _codeArticleRecherche!,
                                  ),
                                  child: const Text('RÉESSAYER'),
                                ),
                              ],
                            ),
                          );
                        }
                        final liste = ListView(
                          controller: _positionBons.controller,
                          physics: const AlwaysScrollableScrollPhysics(),
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                          children: <Widget>[
                            if (commandesFiltrees.isEmpty)
                              Padding(
                                padding: const EdgeInsets.only(top: 16),
                                child: CadreListeVide(
                                  afficherArchives
                                      ? 'Aucun bon archivé.'
                                      : 'Aucun bon de commande pour le moment.',
                                ),
                              ),
                            LayoutBuilder(
                              builder: (context, contraintes) {
                                if (contraintes.maxWidth < 900) {
                                  return Column(
                                    children: [
                                      for (final commande in commandesFiltrees)
                                        _ligneCommandeMobile(commande),
                                    ],
                                  );
                                }
                                return Scrollbar(
                                  controller: _tableauController,
                                  thumbVisibility: true,
                                  child: SingleChildScrollView(
                                    controller: _tableauController,
                                    scrollDirection: Axis.horizontal,
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        minWidth: contraintes.maxWidth,
                                      ),
                                      child: DataTable(
                                        showCheckboxColumn: false,
                                        columnSpacing: 18,
                                        horizontalMargin: 12,
                                        headingRowHeight: 44,
                                        dataRowMinHeight: 60,
                                        dataRowMaxHeight: 88,
                                        columns: const [
                                          DataColumn(
                                            label: Text('BON / FOURNISSEUR'),
                                            columnWidth: IntrinsicColumnWidth(
                                              flex: 1.2,
                                            ),
                                          ),
                                          DataColumn(
                                            label: Text('LIVRAISON PRÉVUE'),
                                            columnWidth: IntrinsicColumnWidth(
                                              flex: 1,
                                            ),
                                          ),
                                          DataColumn(
                                            label: Text('CONTENU'),
                                            columnWidth: IntrinsicColumnWidth(
                                              flex: 1.1,
                                            ),
                                          ),
                                          DataColumn(
                                            label: Text('PAIEMENT / LIVRAISON'),
                                            columnWidth: IntrinsicColumnWidth(
                                              flex: 1.3,
                                            ),
                                          ),
                                          DataColumn(
                                            label: Text('TOTAL'),
                                            numeric: true,
                                            columnWidth: IntrinsicColumnWidth(
                                              flex: 0.8,
                                            ),
                                          ),
                                          DataColumn(
                                            label: Text('AUTORISATION'),
                                            numeric: true,
                                            columnWidth: IntrinsicColumnWidth(
                                              flex: 1.3,
                                            ),
                                          ),
                                          DataColumn(
                                            label: Text('ACTIONS'),
                                            columnWidth: IntrinsicColumnWidth(
                                              flex: 1,
                                            ),
                                          ),
                                        ],
                                        rows: [
                                          for (final commande
                                              in commandesFiltrees)
                                            DataRow(
                                              color:
                                                  _bonEnSurbrillance ==
                                                      commande['id'].toString()
                                                  ? const WidgetStatePropertyAll(
                                                      Color(0xFFEAF8EE),
                                                    )
                                                  : null,
                                              onSelectChanged:
                                                  _peutOuvrirBon(commande)
                                                  ? (_) => _ouvrirDepuisListe(
                                                      commande,
                                                    )
                                                  : null,
                                              cells: [
                                                DataCell(
                                                  KeyedSubtree(
                                                    key: _positionBons.cle(
                                                      commande['id'].toString(),
                                                    ),
                                                    child: SizedBox(
                                                      width: 190,
                                                      child: Column(
                                                        mainAxisAlignment:
                                                            MainAxisAlignment
                                                                .center,
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          LigneCopiable(
                                                            valeur:
                                                                commande['reference']
                                                                    ?.toString(),
                                                            libelle:
                                                                'la référence',
                                                            enfant: Text(
                                                              commande['reference']
                                                                  .toString(),
                                                              style: const TextStyle(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w800,
                                                              ),
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                            ),
                                                          ),
                                                          Text(
                                                            [
                                                              nomFournisseur(
                                                                commande['fournisseur_id'],
                                                                reference:
                                                                    commande['reference']
                                                                        ?.toString(),
                                                              ),
                                                              if (_libellesGroupes[(_groupesBons[commande['id']
                                                                              .toString()] ??
                                                                          commande['groupe_id'])
                                                                      ?.toString()] !=
                                                                  null)
                                                                'Groupe : ${_libellesGroupes[(_groupesBons[commande['id'].toString()] ?? commande['groupe_id'])?.toString()]}',
                                                            ].join(' · '),
                                                            style:
                                                                Theme.of(
                                                                      context,
                                                                    )
                                                                    .textTheme
                                                                    .bodySmall,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                DataCell(
                                                  SizedBox(
                                                    width: 128,
                                                    child: Wrap(
                                                      spacing: 4,
                                                      crossAxisAlignment:
                                                          WrapCrossAlignment
                                                              .center,
                                                      children: [
                                                        Text(
                                                          commande['date_prevue']
                                                                  ?.toString() ??
                                                              'Non définie',
                                                        ),
                                                        if ([
                                                              'EN_ATTENTE',
                                                              'PARTIELLE',
                                                            ].contains(
                                                              commande['statut'],
                                                            ) &&
                                                            _livraisonDepassee(
                                                              commande,
                                                            ))
                                                          const Text(
                                                            'RETARD',
                                                            style: TextStyle(
                                                              color: Colors.red,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                            ),
                                                          ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                DataCell(
                                                  SizedBox(
                                                    width: 140,
                                                    child: Text(
                                                      _resumeContenu(commande),
                                                      maxLines: 2,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                    ),
                                                  ),
                                                ),
                                                DataCell(
                                                  _statutsBon(
                                                    commande,
                                                    enLigne: true,
                                                  ),
                                                ),
                                                DataCell(
                                                  SizedBox(
                                                    width: 100,
                                                    child: Text(
                                                      peutCreer
                                                          ? '${commande['total_devise']} ${_deviseBon(commande)}'
                                                          : '—',
                                                      textAlign:
                                                          TextAlign.right,
                                                      style: const TextStyle(
                                                        fontWeight:
                                                            FontWeight.w800,
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                                DataCell(
                                                  Align(
                                                    alignment:
                                                        Alignment.centerLeft,
                                                    child:
                                                        _autorisationReception(
                                                          commande,
                                                        ),
                                                  ),
                                                ),
                                                DataCell(_actionsBon(commande)),
                                              ],
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ],
                        );
                        return NotificationListener<UserScrollNotification>(
                          onNotification: _positionBons.notifierDefilement,
                          child: commandesFiltrees.length <= 5
                              ? liste
                              : Scrollbar(
                                  controller: _positionBons.controller,
                                  thumbVisibility: true,
                                  child: liste,
                                ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _LigneBonModifiable {
  _LigneBonModifiable({
    this.id,
    this.sourceParentLineId,
    required this.code,
    required this.nom,
    required this.recue,
    required this.quantiteCommandee,
    this.photoCommande,
    this.montantRegle = '0',
    this.livree = false,
    required String prix,
  }) : prixInitial = prix,
       photoCommandeInitiale = photoCommande,
       quantite = TextEditingController(text: quantiteCommandee.toString()),
       prix = TextEditingController(text: prix);

  final String? id;
  String? sourceParentLineId;
  final String code;
  final String nom;
  final int recue;
  final int quantiteCommandee;
  final String prixInitial;
  final String? photoCommandeInitiale;
  String montantRegle;
  final bool livree;
  String? photoCommande;
  final TextEditingController quantite;
  final TextEditingController prix;

  void dispose() {
    quantite.dispose();
    prix.dispose();
  }
}

class ModifierBonCommandePage extends StatefulWidget {
  const ModifierBonCommandePage({
    super.key,
    required this.commande,
    this.justificatifsSeuls = false,
    this.reglerBon,
    this.reglerLigne,
    this.rembourserReglement,
    this.retournerReglement,
    this.ouvrirCibleReglement,
    this.creerSousBon,
    this.sousBons = const [],
    this.annulerSousBon,
    this.ouvrirSousBon,
    this.receptionnerSousBon,
    this.marquerLivre,
    this.modifierSousBon,
    this.actualiserBons,
    this.onEnregistre,
  });

  final Map<String, dynamic> commande;
  final bool justificatifsSeuls;
  final Future<void> Function(Map<String, dynamic> commande)? reglerBon;
  final Future<void> Function(String ligneId)? reglerLigne;
  final Future<void> Function(Map<String, dynamic>)? rembourserReglement;
  final Future<void> Function(Map<String, dynamic>)? retournerReglement;
  final Future<void> Function(Map<String, dynamic>, Map<String, dynamic>?)?
  ouvrirCibleReglement;
  final Future<bool> Function()? creerSousBon;
  final List<Map<String, dynamic>> sousBons;
  final Future<bool> Function(Map<String, dynamic>)? annulerSousBon;
  final Future<void> Function(Map<String, dynamic>)? ouvrirSousBon;
  final Future<void> Function(Map<String, dynamic>)? receptionnerSousBon;
  final Future<void> Function(Map<String, dynamic>)? marquerLivre;
  final Future<void> Function(Map<String, dynamic>)? modifierSousBon;
  final Future<List<Map<String, dynamic>>> Function()? actualiserBons;
  final VoidCallback? onEnregistre;

  @override
  State<ModifierBonCommandePage> createState() =>
      _ModifierBonCommandePageState();
}

class _ModifierBonCommandePageState extends State<ModifierBonCommandePage> {
  final _formulaire = GlobalKey<FormState>();
  final _sousBonsKey = GlobalKey();
  final _lignes = <_LigneBonModifiable>[];
  late Map<String, dynamic> _commande;
  List<Map<String, dynamic>> _sousBons = [];
  List<Map<String, dynamic>> _lignesParent = [];
  Map<String, Map<String, dynamic>> _fournisseurs = {};
  String? _codeAjout;
  String? _ligneParentAjoutId;
  String? _photoAjout;
  String _rechercheCandidats = '';
  String? _erreur;
  bool _chargement = true;
  bool _enregistrement = false;
  bool _operationSousBon = false;
  int _nombreLignesInitial = 0;

  bool get _formulaireModifie =>
      _lignes.length != _nombreLignesInitial ||
      _lignes.any((ligne) => ligne.id == null || _ligneModifiee(ligne));

  String get _devise => _deviseBon(_commande);
  bool get _estSousBon => _commande['bon_principal_id'] != null;

  List<Map<String, dynamic>> get _candidatsParent => _lignesParent
      .where(
        (ligne) =>
            _quantiteDisponibleParent(ligne) > 0 &&
            (ligne['id']?.toString() == _ligneParentAjoutId ||
                correspondRechercheArticle(
                  '${ligne['produit']} ${ligne['code']}',
                  _rechercheCandidats,
                )),
      )
      .toList();

  int _quantiteProtegee(Map<String, dynamic> ligne) {
    final recue = ligne['qte_recue'] is num
        ? (ligne['qte_recue'] as num).toInt()
        : 0;
    final montant = normaliserDecimal(
      ligne['montant_regle']?.toString() ?? '0',
      positif: false,
    );
    final prix = normaliserDecimal(
      (ligne['prix_devise'] ?? ligne['prix_achat'])?.toString() ?? '',
      positif: false,
    );
    if (montant == null ||
        prix == null ||
        decimalEnMicros(prix) == BigInt.zero ||
        decimalEnMicros(montant) == BigInt.zero) {
      return recue;
    }
    final microsPrix = decimalEnMicros(prix);
    final payee =
        ((decimalEnMicros(montant) + microsPrix - BigInt.one) ~/ microsPrix)
            .toInt();
    return recue > payee ? recue : payee;
  }

  int _quantiteDisponibleParent(
    Map<String, dynamic> ligne, {
    _LigneBonModifiable? sauf,
  }) {
    final id = ligne['id']?.toString();
    final commandee = ligne['qte_commandee'] is num
        ? (ligne['qte_commandee'] as num).toInt()
        : 0;
    var reservee = 0;
    for (final enfant in _lignes) {
      if (identical(enfant, sauf) || enfant.sourceParentLineId != id) continue;
      final quantite = int.tryParse(enfant.quantite.text.trim()) ?? 0;
      final depart = enfant.id == null ? 0 : enfant.quantiteCommandee;
      if (quantite > depart) reservee += quantite - depart;
    }
    final disponible = commandee - _quantiteProtegee(ligne) - reservee;
    return disponible > 0 ? disponible : 0;
  }

  BigInt? get _nouveauTotal {
    var total = BigInt.zero;
    for (final ligne in _lignes) {
      final quantite = int.tryParse(ligne.quantite.text.trim());
      final prix = normaliserDecimal(ligne.prix.text, positif: false);
      if (quantite == null || prix == null) return null;
      total += decimalEnMicros(prix) * BigInt.from(quantite);
    }
    return total;
  }

  @override
  void initState() {
    super.initState();
    _commande = Map.of(widget.commande);
    _sousBons = widget.sousBons.map(Map<String, dynamic>.of).toList();
    if (!widget.justificatifsSeuls) unawaited(_charger());
  }

  @override
  void dispose() {
    for (final ligne in _lignes) {
      ligne.dispose();
    }
    super.dispose();
  }

  _LigneBonModifiable _creerLigneModifiable(Map<String, dynamic> ligne) {
    final prix = ligne['prix_devise'];
    if (ligne['id'] is! String ||
        (ligne['id'] as String).isEmpty ||
        prix is! num ||
        ligne['qte_commandee'] is! num ||
        ligne['qte_recue'] is! num) {
      throw StateError('Les quantités ou prix du bon sont indisponibles.');
    }
    return _LigneBonModifiable(
      id: ligne['id']?.toString(),
      code: ligne['code'].toString(),
      nom: ligne['produit'].toString(),
      recue: (ligne['qte_recue'] as num).toInt(),
      quantiteCommandee: (ligne['qte_commandee'] as num).toInt(),
      photoCommande: ligne['photo_commande_url']?.toString(),
      montantRegle: ligne['montant_regle']?.toString() ?? '0',
      livree: ligne['est_livree'] == true,
      prix: formaterMicros(decimalEnMicros(prix.toString())),
    );
  }

  Future<void> _charger() async {
    final nouvellesLignes = <_LigneBonModifiable>[];
    var adoptees = false;
    try {
      final lignes = await Supa.getLignesCommandeFournisseur(
        _commande['id'].toString(),
      );
      final idParent = _commande['bon_principal_id']?.toString();
      final lignesParent = idParent == null
          ? <Map<String, dynamic>>[]
          : await Supa.getLignesCommandeFournisseur(idParent);
      final fournisseurs = await Supa.getFournisseursArticlesSimulation();
      if (_commande['updated_at'] == null) {
        throw StateError('Le bon ou sa version est indisponible.');
      }
      for (final ligne in lignes) {
        nouvellesLignes.add(_creerLigneModifiable(ligne));
      }
      for (final ligne in lignesParent) {
        if (ligne['id'] is! String ||
            (ligne['id'] as String).isEmpty ||
            ligne['qte_commandee'] is! num ||
            ligne['qte_recue'] is! num ||
            ligne['code'] == null) {
          throw StateError(
            'Les articles disponibles du bon parent sont indisponibles.',
          );
        }
      }
      if (!mounted) return;
      setState(() {
        _lignes.addAll(nouvellesLignes);
        _nombreLignesInitial = _lignes.length;
        _lignesParent = lignesParent.map(Map<String, dynamic>.of).toList();
        adoptees = true;
        _fournisseurs = {for (final f in fournisseurs) f['code'].toString(): f};
        _chargement = false;
        _erreur = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _chargement = false;
        _erreur = texteErreur(error);
      });
    } finally {
      if (!adoptees) {
        for (final ligne in nouvellesLignes) {
          ligne.dispose();
        }
      }
    }
  }

  Future<void> _choisirPhotoLigne(_LigneBonModifiable ligne) async {
    if (_enregistrement) return;
    final chemin = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: ligne.code,
          photoInitiale:
              ligne.photoCommande ??
              Donnees.produits
                  .where((produit) => produit.code == ligne.code)
                  .firstOrNull
                  ?.imageUrl,
          selectionCommande: true,
          utiliserPhotoAffichee: true,
        ),
      ),
    );
    if (!mounted || chemin == null) return;
    setState(() => ligne.photoCommande = chemin);
  }

  String? _validerQuantite(_LigneBonModifiable ligne, String? valeur) {
    final nombre = int.tryParse(valeur?.trim() ?? '');
    final montantRegle = normaliserDecimal(ligne.montantRegle, positif: false);
    final prixInitial = normaliserDecimal(ligne.prixInitial, positif: true);
    final quantitePayee = montantRegle == null || prixInitial == null
        ? 0
        : ((decimalEnMicros(montantRegle) +
                      decimalEnMicros(prixInitial) -
                      BigInt.one) ~/
                  decimalEnMicros(prixInitial))
              .toInt();
    if (_estSousBon && ligne.id != null) {
      final reglee =
          montantRegle != null && decimalEnMicros(montantRegle) > BigInt.zero;
      if (reglee && nombre != ligne.quantiteCommandee) {
        return 'Retournez d’abord le règlement de cet article.';
      }
      if (nombre != null &&
          nombre > ligne.quantiteCommandee &&
          ligne.sourceParentLineId == null) {
        return 'Ajoutez les unités depuis le bon parent.';
      }
    }
    if (_estSousBon && ligne.sourceParentLineId != null) {
      final parent = _lignesParent
          .where((item) => item['id']?.toString() == ligne.sourceParentLineId)
          .firstOrNull;
      final disponible = parent == null
          ? 0
          : _quantiteDisponibleParent(parent, sauf: ligne);
      final maximum =
          (ligne.id == null ? 0 : ligne.quantiteCommandee) + disponible;
      if (nombre != null && nombre > maximum) {
        return 'La quantité dépasse les articles disponibles du bon parent.';
      }
    }
    if (nombre == null ||
        nombre <= 0 ||
        nombre > 2147483647 ||
        nombre < ligne.recue ||
        nombre < quantitePayee ||
        (_commande['statut'] == 'RECUE' && nombre > ligne.quantiteCommandee)) {
      return nombre != null && nombre < quantitePayee
          ? 'Quantité inférieure aux unités déjà payées.'
          : 'Quantité incompatible avec la réception.';
    }
    return null;
  }

  bool _ligneReglee(_LigneBonModifiable ligne) {
    final montant = normaliserDecimal(ligne.montantRegle, positif: false);
    return montant != null && decimalEnMicros(montant) > BigInt.zero;
  }

  bool _ligneEntierementPayee(_LigneBonModifiable ligne) {
    final montant = normaliserDecimal(ligne.montantRegle, positif: false);
    final prix = normaliserDecimal(ligne.prixInitial, positif: true);
    if (montant == null || prix == null) return false;
    return decimalEnMicros(montant) >=
        decimalEnMicros(prix) * BigInt.from(ligne.quantiteCommandee);
  }

  Future<void> _marquerLigneLivree(_LigneBonModifiable ligne) async {
    if (_formulaireModifie) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enregistrez d’abord les modifications.')),
      );
      return;
    }
    final confirme = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmer la livraison ?'),
        content: Text('Marquer ${ligne.nom} comme livré ?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('ANNULER'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('CONFIRMER'),
          ),
        ],
      ),
    );
    if (confirme != true || !mounted || ligne.id == null) return;
    setState(() => _enregistrement = true);
    var confirmee = false;
    try {
      await Supa.marquerLigneFournisseurLivree(ligne.id!);
      confirmee = true;
      if (!mounted) return;
      await _actualiserBons(rechargerLignes: true, propagerErreur: true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Livraison de l’article confirmée.')),
      );
    } catch (error) {
      if (!mounted) return;
      if (confirmee) {
        setState(() {
          _erreur =
              'Livraison confirmée, mais actualisation impossible : ${texteErreur(error)}';
        });
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            confirmee
                ? 'Livraison confirmée, mais actualisation impossible : ${texteErreur(error)}'
                : 'Impossible de confirmer la livraison : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  Future<void> _actualiserBons({
    bool faireDefiler = false,
    bool rechargerLignes = false,
    bool propagerErreur = false,
  }) async {
    final actualiser = widget.actualiserBons;
    if (actualiser == null) {
      if (propagerErreur) {
        throw StateError('Actualisation du bon indisponible.');
      }
      return;
    }
    try {
      final commandes = await actualiser();
      final bonId = _commande['id']?.toString();
      final bonActuel = commandes
          .where((bon) => bon['id']?.toString() == _commande['id']?.toString())
          .firstOrNull;
      final sousBons = commandes
          .where((bon) => bon['bon_principal_id']?.toString() == bonId)
          .map(Map<String, dynamic>.of)
          .toList();
      final lignes = rechargerLignes
          ? await Supa.getLignesCommandeFournisseur(_commande['id'].toString())
          : null;
      final lignesParent = rechargerLignes && _estSousBon
          ? await Supa.getLignesCommandeFournisseur(
              _commande['bon_principal_id'].toString(),
            )
          : null;
      final nouvellesLignes = lignes?.map(_creerLigneModifiable).toList();
      if (!mounted) return;
      setState(() {
        if (bonActuel != null) _commande = Map.of(bonActuel);
        _sousBons = sousBons;
        if (nouvellesLignes != null) {
          for (final ligne in _lignes) {
            ligne.dispose();
          }
          _lignes
            ..clear()
            ..addAll(nouvellesLignes);
          _nombreLignesInitial = _lignes.length;
        }
        if (lignesParent != null) {
          _lignesParent = lignesParent.map(Map<String, dynamic>.of).toList();
        }
      });
      if (faireDefiler) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final context = _sousBonsKey.currentContext;
          if (context != null) {
            unawaited(
              Scrollable.ensureVisible(
                context,
                duration: const Duration(milliseconds: 250),
                alignment: 0.1,
              ),
            );
          }
        });
      }
    } catch (error) {
      if (!mounted) return;
      if (propagerErreur) rethrow;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’actualiser les sous-bons : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _creerSousBon() async {
    if (_operationSousBon || widget.creerSousBon == null) return;
    if (_formulaireModifie) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enregistrez d’abord les modifications du bon parent.'),
        ),
      );
      return;
    }

    setState(() => _operationSousBon = true);
    try {
      if (await widget.creerSousBon!.call()) {
        await _actualiserBons(faireDefiler: true, rechargerLignes: true);
      }
    } finally {
      if (mounted) setState(() => _operationSousBon = false);
    }
  }

  Future<void> _modifierSousBon(Map<String, dynamic> sousBon) async {
    if (_formulaireModifie) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enregistrez d’abord les modifications du bon parent.'),
        ),
      );
      return;
    }

    await widget.modifierSousBon?.call(sousBon);
    if (mounted) await _actualiserBons(rechargerLignes: true);
  }

  Future<void> _receptionnerSousBon(Map<String, dynamic> sousBon) async {
    if (_formulaireModifie) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enregistrez d’abord les modifications du bon parent.'),
        ),
      );
      return;
    }
    await widget.receptionnerSousBon?.call(sousBon);
    if (mounted) await _actualiserBons(rechargerLignes: true);
  }

  Future<void> _ouvrirSousBonDepuisListe(Map<String, dynamic> sousBon) async {
    if (_bonPayeEtLivre(sousBon) && widget.receptionnerSousBon != null) {
      await _receptionnerSousBon(sousBon);
    } else if (_sousBonModifiable(sousBon)) {
      await _modifierSousBon(sousBon);
    } else {
      await widget.ouvrirSousBon?.call(sousBon);
    }
  }

  Future<void> _marquerSousBonLivre(Map<String, dynamic> sousBon) async {
    if (_formulaireModifie) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enregistrez d’abord les modifications du bon parent.'),
        ),
      );
      return;
    }
    await widget.marquerLivre?.call(sousBon);
    if (mounted) await _actualiserBons();
  }

  String? _validerPrix(String? valeur) {
    final prix = normaliserDecimal(valeur ?? '', positif: false);
    if (prix == null || (_devise == 'FCFA' && prix.contains('.'))) {
      return 'Prix $_devise invalide.';
    }
    return null;
  }

  bool _ligneARegler(_LigneBonModifiable ligne) {
    if (widget.reglerLigne == null ||
        ligne.id == null ||
        _ligneModifiee(ligne)) {
      return false;
    }
    final prixInitial = normaliserDecimal(ligne.prixInitial, positif: true);
    final prixActuel = normaliserDecimal(ligne.prix.text, positif: true);
    final montantRegle = normaliserDecimal(ligne.montantRegle, positif: false);
    if (prixInitial == null ||
        prixActuel == null ||
        montantRegle == null ||
        decimalEnMicros(prixInitial) != decimalEnMicros(prixActuel)) {
      return false;
    }
    return decimalEnMicros(prixActuel) * BigInt.from(ligne.quantiteCommandee) >
        decimalEnMicros(montantRegle);
  }

  bool _ligneModifiee(_LigneBonModifiable ligne) =>
      ligne.quantite.text.trim() != ligne.quantiteCommandee.toString() ||
      ligne.photoCommande != ligne.photoCommandeInitiale ||
      normaliserDecimal(ligne.prix.text, positif: true) == null ||
      normaliserDecimal(ligne.prixInitial, positif: true) == null ||
      decimalEnMicros(normaliserDecimal(ligne.prix.text, positif: true)!) !=
          decimalEnMicros(normaliserDecimal(ligne.prixInitial, positif: true)!);

  Future<void> _reglerLigne(_LigneBonModifiable ligne) async {
    final id = ligne.id;
    if (id == null || !_ligneARegler(ligne)) return;
    await widget.reglerLigne?.call(id);
    if (!mounted) return;
    await _actualiserBons();
    if (!mounted) return;
    final lignes = await Supa.getLignesCommandeFournisseur(
      _commande['id'].toString(),
    );
    if (!mounted) return;
    final ligneActualisee = lignes
        .where((item) => item['id']?.toString() == id)
        .firstOrNull;
    if (ligneActualisee != null) {
      setState(() {
        ligne.montantRegle =
            ligneActualisee['montant_regle']?.toString() ?? '0';
      });
    }
  }

  Future<void> _retournerReglementLigne(_LigneBonModifiable ligne) async {
    if (_formulaireModifie) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enregistrez d’abord les modifications du bon parent.'),
        ),
      );
      return;
    }
    try {
      final historique = await Supa.getReglementsFournisseur(
        _commande['id'].toString(),
      );
      if (!mounted) return;
      final paiements = historique.where((reglement) {
        return (reglement['lignes'] as List? ?? const []).whereType<Map>().any(
          (detail) =>
              detail['ligne_id']?.toString() == ligne.id &&
              normaliserDecimal(
                    detail['montant_remboursable']?.toString() ?? '',
                    positif: true,
                  ) !=
                  null,
        );
      }).toList();
      if (paiements.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Aucun règlement retournable pour cet article.'),
          ),
        );
        return;
      }
      final paiement = paiements.length == 1
          ? paiements.single
          : await showDialog<Map<String, dynamic>>(
              context: context,
              builder: (context) => SimpleDialog(
                title: const Text('Choisir le règlement à retourner'),
                children: [
                  for (final reglement in paiements)
                    SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, reglement),
                      child: Text(
                        '${reglement['reference_reglement'] ?? reglement['id']} · '
                        '${reglement['montant']} ${reglement['devise']}',
                      ),
                    ),
                ],
              ),
            );
      if (paiement == null || !mounted) return;
      await widget.retournerReglement?.call(paiement);
      if (mounted) await _actualiserBons(rechargerLignes: true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de charger le règlement : ${texteErreur(error)}',
            ),
          ),
        );
      }
    }
  }

  Future<void> _annulerSousBon(Map<String, dynamic> sousBon) async {
    final annule = await widget.annulerSousBon?.call(sousBon) ?? false;
    if (annule && mounted) Navigator.pop(context, true);
  }

  bool _sousBonPartiellementPaye(Map<String, dynamic> sousBon) {
    if (_bonPayePourReception(sousBon) ||
        sousBon['statut_paiement'] == 'PAYE') {
      return false;
    }
    if (sousBon['statut_paiement'] == 'PARTIEL') return true;
    final montant = normaliserDecimal(
      sousBon['montant_regle']?.toString() ?? '0',
      positif: false,
    );
    return montant != null && decimalEnMicros(montant) > BigInt.zero;
  }

  bool _sousBonSansPaiement(Map<String, dynamic> sousBon) {
    if (_bonPayePourReception(sousBon) ||
        sousBon['statut_paiement'] == 'PAYE' ||
        _sousBonPartiellementPaye(sousBon)) {
      return false;
    }
    if (sousBon['statut_paiement'] == 'NON_PAYE') return true;
    final montant = normaliserDecimal(
      sousBon['montant_regle']?.toString() ?? '0',
      positif: false,
    );
    return montant != null && decimalEnMicros(montant) == BigInt.zero;
  }

  bool _sousBonEntierementPaye(Map<String, dynamic> sousBon) =>
      _bonPayePourReception(sousBon) || sousBon['statut_paiement'] == 'PAYE';

  bool _sousBonModifiable(Map<String, dynamic> sousBon) =>
      widget.modifierSousBon != null &&
      sousBon['archive'] != true &&
      !['ANNULEE', 'RECUE'].contains(sousBon['statut']) &&
      !_sousBonEntierementPaye(sousBon);

  String _prixCatalogue(Produit produit) {
    if (_devise == 'FCFA') return '${produit.prixAchat} FCFA';
    final prixUsd = produit.prixAchatUsd;
    return prixUsd == null
        ? 'Prix USD manquant'
        : '${formaterUsd(prixUsd)} USD';
  }

  void _ajouterArticle() {
    if (_estSousBon) {
      final ligneParent = _candidatsParent
          .where((ligne) => ligne['id']?.toString() == _ligneParentAjoutId)
          .firstOrNull;
      if (ligneParent == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Sélectionnez un article disponible du bon parent.'),
          ),
        );
        return;
      }
      final idParent = ligneParent['id'].toString();
      final identique = _lignes
          .where((ligne) => ligne.code == ligneParent['code'].toString())
          .firstOrNull;
      if (_devise == 'USD' && ligneParent['prix_devise'] == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Prix USD du bon parent indisponible.')),
        );
        return;
      }
      if (identique != null) {
        final quantite = int.tryParse(identique.quantite.text.trim());
        final disponible = _quantiteDisponibleParent(
          ligneParent,
          sauf: identique,
        );
        if (quantite == null || disponible < 1) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Aucune quantité supplémentaire disponible.'),
            ),
          );
          return;
        }
        setState(() {
          identique.sourceParentLineId = idParent;
          identique.quantite.text = '${quantite + 1}';
          _ligneParentAjoutId = null;
          _photoAjout = null;
        });
        return;
      }
      final prix = ligneParent['prix_devise']?.toString();
      if (prix == null || normaliserDecimal(prix, positif: false) == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Prix du bon parent indisponible.')),
        );
        return;
      }
      setState(() {
        _lignes.add(
          _LigneBonModifiable(
            sourceParentLineId: idParent,
            code: ligneParent['code'].toString(),
            nom: ligneParent['produit'].toString(),
            recue: 0,
            quantiteCommandee: 1,
            photoCommande: ligneParent['photo_commande_url']?.toString(),
            prix: formaterMicros(decimalEnMicros(prix)),
          ),
        );
        _ligneParentAjoutId = null;
        _photoAjout = null;
      });
      return;
    }

    final produit = Donnees.produits
        .where((p) => p.code == _codeAjout)
        .firstOrNull;
    if (produit == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Sélectionnez un article.')));
      return;
    }
    final prixUsd = produit.prixAchatUsd;
    if (_devise == 'USD' && prixUsd == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Renseignez le prix USD de cet article avant de l’ajouter.',
          ),
        ),
      );
      return;
    }
    final photo = _photoAjout ?? produit.imageUrl;
    final identique = _lignes
        .where(
          (ligne) =>
              ligne.code == produit.code &&
              (ligne.photoCommande ?? produit.imageUrl) == photo,
        )
        .firstOrNull;
    if (identique != null) {
      final quantite = int.tryParse(identique.quantite.text.trim());
      if (quantite == null || quantite <= 0 || quantite >= 2147483647) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Quantité de la ligne invalide.')),
        );
        return;
      }
      setState(() {
        identique.quantite.text = '${quantite + 1}';
        _codeAjout = null;
        _photoAjout = null;
      });
      return;
    }
    setState(() {
      _lignes.add(
        _LigneBonModifiable(
          code: produit.code,
          nom: produit.nom,
          recue: 0,
          quantiteCommandee: 1,
          photoCommande: photo,
          prix: _devise == 'USD'
              ? formaterUsd(prixUsd!)
              : produit.prixAchat.toString(),
        ),
      );
      _codeAjout = null;
      _photoAjout = null;
    });
  }

  Future<void> _rechercherParPhotoSousBon() async {
    final codes = _candidatsParent.map((ligne) => ligne['code'].toString());
    final catalogue = Donnees.produits
        .where((produit) => codes.contains(produit.code))
        .toList();
    if (catalogue.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Aucun article disponible du bon parent à rechercher.'),
        ),
      );
      return;
    }
    final produit = await rechercherArticleParPhoto(
      context,
      catalogue,
      role: 'PROPRIETAIRE',
      catalogueRestreint: true,
    );
    if (!mounted || produit == null) return;
    final ligne = _candidatsParent
        .where((item) => item['code']?.toString() == produit.code)
        .firstOrNull;
    if (ligne != null) {
      setState(() => _ligneParentAjoutId = ligne['id'].toString());
    }
  }

  Future<void> _choisirPhotoAjout(Produit produit) async {
    final chemin = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: produit.code,
          photoInitiale: _photoAjout ?? produit.imageUrl,
          selectionCommande: true,
          utiliserPhotoAffichee: true,
        ),
      ),
    );
    if (!mounted || chemin == null || _codeAjout != produit.code) return;
    setState(() => _photoAjout = chemin);
  }

  Future<void> _enregistrer() async {
    if (_lignes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Le bon doit contenir au moins un article.'),
        ),
      );
      return;
    }
    final prixSimulation = <String, String>{};
    for (final ligne in _lignes) {
      final erreur =
          _validerQuantite(ligne, ligne.quantite.text) ??
          _validerPrix(ligne.prix.text);
      if (erreur != null) {
        _formulaire.currentState!.validate();
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('${ligne.nom} : $erreur')));
        return;
      }
      if (_commande['simulation_id'] != null) {
        final prix = decimalEnMicros(
          normaliserDecimal(ligne.prix.text, positif: false)!,
        ).toString();
        final precedent = prixSimulation[ligne.code];
        if (precedent != null && precedent != prix) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                '${ligne.nom} : utilisez le même prix sur toutes les lignes de la simulation.',
              ),
            ),
          );
          return;
        }
        prixSimulation[ligne.code] = prix;
      }
    }
    setState(() => _enregistrement = true);
    var enregistre = false;
    try {
      final lignesModifiees = [
        for (final ligne in _lignes)
          {
            if (ligne.id != null) 'id': ligne.id,
            if (ligne.id == null) 'nouvelle_ligne': true,
            if (ligne.sourceParentLineId != null)
              'source_parent_line_id': ligne.sourceParentLineId,
            'code': ligne.code,
            'quantite': int.parse(ligne.quantite.text.trim()),
            'prix_devise': normaliserDecimal(ligne.prix.text, positif: false)!,
            if (ligne.photoCommande != null)
              'photo_commande': ligne.photoCommande,
          },
      ];
      if (_estSousBon) {
        await Supa.modifierSousBonFournisseur(
          sousBonId: _commande['id'].toString(),
          version: _commande['updated_at'].toString(),
          lignes: lignesModifiees,
        );
      } else {
        await Supa.modifierBonFournisseur(
          commandeId: _commande['id'].toString(),
          version: _commande['updated_at'].toString(),
          lignes: lignesModifiees,
        );
      }
      enregistre = true;
      widget.onEnregistre?.call();
      if (!mounted) return;
      final simulationId = _commande['simulation_id']?.toString();
      final simulationNumero = _commande['simulation_numero']?.toString();
      final message = simulationId == null
          ? 'Enregistrement réussi.'
          : 'Enregistrement réussi. La simulation '
                '${simulationNumero == null ? '(identifiant $simulationId)' : 'n° $simulationNumero'} '
                'sera aussi mise à jour.';
      if (_estSousBon) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
        Navigator.pop(context, true);
        return;
      }
      final commandes =
          await (widget.actualiserBons?.call() ??
              Supa.getCommandesFournisseurs());
      final actuel = commandes
          .where((bon) => bon['id']?.toString() == _commande['id']?.toString())
          .firstOrNull;
      if (actuel == null || actuel['updated_at'] == null) {
        throw StateError('La version enregistrée du bon est indisponible.');
      }
      final lignes = await Supa.getLignesCommandeFournisseur(
        _commande['id'].toString(),
      );
      final nouvellesLignes = lignes.map(_creerLigneModifiable).toList();
      if (!mounted) {
        for (final ligne in nouvellesLignes) {
          ligne.dispose();
        }
        return;
      }
      setState(() {
        _commande = Map.of(actuel);
        _sousBons = commandes
            .where(
              (bon) =>
                  bon['bon_principal_id']?.toString() ==
                  _commande['id']?.toString(),
            )
            .map(Map<String, dynamic>.of)
            .toList();
        for (final ligne in _lignes) {
          ligne.dispose();
        }
        _lignes
          ..clear()
          ..addAll(nouvellesLignes);
        _nombreLignesInitial = _lignes.length;
        _enregistrement = false;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _enregistrement = false;
        if (enregistre) {
          _erreur =
              'Bon enregistré, mais actualisation impossible : ${texteErreur(error)}';
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enregistre
                ? 'Bon enregistré. Rouvrez la page pour actualiser les données.'
                : 'Impossible de modifier le bon : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final produitsParCode = {for (final p in Donnees.produits) p.code: p};
    final candidatsParent = _candidatsParent;
    final candidats = Donnees.produits.where(
      (p) =>
          _fournisseurs[p.code]?['fournisseur_id']?.toString() ==
              _commande['fournisseur_id']?.toString() &&
          (p.code == _codeAjout ||
              correspondRechercheArticle(
                '${p.nom} ${p.code}',
                _rechercheCandidats,
              )),
    );
    final ligneParentAjout = candidatsParent
        .where((ligne) => ligne['id']?.toString() == _ligneParentAjoutId)
        .firstOrNull;
    List<Widget> construireAjout() => [
      if (_commande['statut'] != 'RECUE') ...[
        if (_estSousBon && candidatsParent.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text('Aucun article disponible dans le bon parent.'),
          ),
        TextField(
          key: const ValueKey('recherche-ajout-bon-fournisseur'),
          onChanged: (valeur) => setState(() => _rechercheCandidats = valeur),
          decoration: InputDecoration(
            labelText: 'Rechercher un article ou un code-barres',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (scannerCodeBarresDisponible)
                  IconButton(
                    tooltip: 'Scanner un code-barres',
                    onPressed: _enregistrement
                        ? null
                        : () async {
                            final code = await ouvrirScannerCodeBarres(context);
                            if (code != null && mounted) {
                              setState(() => _rechercheCandidats = code.trim());
                            }
                          },
                    icon: const Icon(Icons.qr_code_scanner),
                  ),
                if (_estSousBon)
                  IconButton(
                    tooltip: 'Rechercher par photo',
                    onPressed: _enregistrement
                        ? null
                        : _rechercherParPhotoSousBon,
                    icon: const Icon(Icons.photo_camera_outlined),
                  ),
              ],
            ),
          ),
        ),
        DropdownButtonFormField<String>(
          key: ValueKey(_estSousBon ? _ligneParentAjoutId : _codeAjout),
          initialValue: _estSousBon ? _ligneParentAjoutId : _codeAjout,
          isExpanded: true,
          isDense: false,
          decoration: InputDecoration(
            labelText: _estSousBon
                ? 'Ajouter un article du bon parent'
                : 'Ajouter un article du fournisseur',
          ),
          items: _estSousBon
              ? [
                  for (final ligne in candidatsParent)
                    DropdownMenuItem(
                      value: ligne['id'].toString(),
                      child: Row(
                        children: [
                          IgnorePointer(
                            child: ArticleImage(
                              chemin:
                                  ligne['photo_commande_url']?.toString() ??
                                  produitsParCode[ligne['code']]?.imageUrl,
                              taille: 48,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${ligne['produit']} · ${ligne['code']}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  'Disponible : ${_quantiteDisponibleParent(ligne)} · ${ligne['prix_devise']} $_devise',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                if (produitsParCode[ligne['code']]
                                    case final produit?)
                                  DetailsArticle(
                                    produit: produit,
                                    role: 'PROPRIETAIRE',
                                  ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ]
              : [
                  for (final produit in candidats)
                    DropdownMenuItem(
                      value: produit.code,
                      child: Row(
                        children: [
                          IgnorePointer(
                            child: ArticleImage(
                              chemin: produit.imageUrl,
                              taille: 48,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${produit.nom} · ${produit.code}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                Text(
                                  _prixCatalogue(produit),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                DetailsArticle(
                                  produit: produit,
                                  role: 'PROPRIETAIRE',
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
          onChanged: _enregistrement
              ? null
              : (value) => setState(() {
                  if (_estSousBon) {
                    _ligneParentAjoutId = value;
                  } else {
                    _codeAjout = value;
                  }
                  _photoAjout = null;
                }),
        ),
        if (_estSousBon && ligneParentAjout != null)
          ArticleImage(
            chemin:
                ligneParentAjout['photo_commande_url']?.toString() ??
                produitsParCode[ligneParentAjout['code']]?.imageUrl,
            code: ligneParentAjout['code']?.toString(),
            taille: 64,
          )
        else if (produitsParCode[_codeAjout] case final produit?)
          ArticleImage(
            chemin: _photoAjout ?? produit.imageUrl,
            code: produit.code,
            taille: 64,
            onTap: _enregistrement ? null : () => _choisirPhotoAjout(produit),
          ),
        TextButton.icon(
          onPressed: _enregistrement ? null : _ajouterArticle,
          icon: const Icon(Icons.add),
          label: Text(_estSousBon ? 'AJOUTER AU SOUS-BON' : 'AJOUTER AU BON'),
        ),
      ],
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(
          _estSousBon
              ? 'SOUS BON DE COMMANDE · ${_commande['reference']}'
              : 'Modifier ${_commande['reference']}',
        ),
        actions: [
          if (widget.reglerBon != null && !_bonPayePourReception(_commande))
            IconButton(
              tooltip: 'Enregistrer un règlement pour le bon',
              onPressed: _enregistrement
                  ? null
                  : () async {
                      if (_formulaireModifie) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Enregistrez d’abord les modifications.',
                            ),
                          ),
                        );
                        return;
                      }
                      await widget.reglerBon!.call(_commande);
                      if (mounted) await _actualiserBons(rechargerLignes: true);
                    },
              icon: const Icon(Icons.payments_outlined),
            ),
          if (widget.creerSousBon != null)
            IconButton(
              tooltip: 'Créer un sous-bon',
              onPressed: _enregistrement || _operationSousBon
                  ? null
                  : _creerSousBon,
              icon: const Icon(Icons.call_split),
            ),
        ],
      ),
      body: widget.justificatifsSeuls
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                if (_estSousBon) _BadgePaiementSousBon(bon: _commande),
                const Text(
                  'Les articles de ce bon sont verrouillés. '
                  'Vous pouvez gérer ses justificatifs.',
                ),
                _JustificatifsBon(
                  commandeId: _commande['id'].toString(),
                  modifiable: true,
                ),
                if (_commande['bon_principal_id'] == null &&
                    (_sousBons.isNotEmpty ||
                        _commande['payee'] == true ||
                        _commande['statut_paiement'] == 'PARTIEL') &&
                    widget.rembourserReglement != null &&
                    widget.retournerReglement != null &&
                    widget.ouvrirCibleReglement != null)
                  _HistoriqueReglements(
                    bonId: _commande['id'].toString(),
                    retoursBloques: _familleEntierementPayee(_commande),
                    paiementDirectSansSousBon:
                        _sousBons.isEmpty && _commande['payee'] == true,
                    rembourser: widget.rembourserReglement!,
                    retourner: widget.retournerReglement!,
                    ouvrirCible: widget.ouvrirCibleReglement!,
                    apresAction: _actualiserBons,
                  ),
              ],
            )
          : _chargement
          ? const Center(child: CircularProgressIndicator())
          : _erreur != null
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text('Impossible de charger le bon : $_erreur'),
                _JustificatifsBon(
                  commandeId: _commande['id'].toString(),
                  modifiable: true,
                ),
              ],
            )
          : _estSousBon && _bonPayePourReception(_commande)
          ? ListView(
              padding: const EdgeInsets.all(16),
              children: [
                _BadgePaiementSousBon(bon: _commande),
                const Text(
                  'Ce sous-bon est entièrement payé et ne peut plus être modifié. '
                  'Retournez un règlement pour le rouvrir.',
                ),
                _JustificatifsBon(
                  commandeId: _commande['id'].toString(),
                  modifiable: false,
                ),
              ],
            )
          : Form(
              key: _formulaire,
              child: ListView(
                key: const ValueKey('modifier-bon-commande-list'),
                padding: const EdgeInsets.all(16),
                children: [
                  if (_estSousBon) _BadgePaiementSousBon(bon: _commande),
                  if (_sousBons.isNotEmpty) ...[
                    Padding(
                      key: _sousBonsKey,
                      padding: const EdgeInsets.only(top: 12),
                      child: const Text(
                        'SOUS-BONS ASSOCIÉS',
                        style: TextStyle(fontWeight: FontWeight.w900),
                      ),
                    ),
                    for (final sousBon in _sousBons)
                      Card(
                        child: ListTile(
                          onTap:
                              widget.ouvrirSousBon == null &&
                                  widget.modifierSousBon == null &&
                                  widget.receptionnerSousBon == null
                              ? null
                              : () => _ouvrirSousBonDepuisListe(sousBon),
                          title: Text(
                            sousBon['reference']?.toString() ?? 'Sous-bon',
                          ),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Statut : ${sousBon['statut'] ?? 'indisponible'}',
                              ),
                              _BadgePaiementSousBon(bon: sousBon),
                              if (_sousBonEntierementPaye(sousBon) &&
                                  sousBon['livre'] != true &&
                                  widget.marquerLivre != null &&
                                  sousBon['archive'] != true &&
                                  ![
                                    'ANNULEE',
                                    'RECUE',
                                  ].contains(sousBon['statut']))
                                TextButton.icon(
                                  onPressed: _enregistrement
                                      ? null
                                      : () => _marquerSousBonLivre(sousBon),
                                  icon: const Icon(
                                    Icons.local_shipping_outlined,
                                  ),
                                  label: const Text('MARQUER LIVRÉ'),
                                ),
                            ],
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Consulter le sous-bon',
                                onPressed: widget.ouvrirSousBon == null
                                    ? null
                                    : () => widget.ouvrirSousBon!(sousBon),
                                icon: const Icon(Icons.visibility_outlined),
                              ),
                              if (_sousBonPartiellementPaye(sousBon))
                                Icon(
                                  Icons.check_circle,
                                  color: Colors.orange.shade700,
                                ),
                              if (_sousBonModifiable(sousBon))
                                IconButton(
                                  tooltip: 'Modifier le sous-bon',
                                  onPressed: _enregistrement
                                      ? null
                                      : () => _modifierSousBon(sousBon),
                                  icon: const Icon(Icons.edit_outlined),
                                ),
                              if (_sousBonSansPaiement(sousBon) &&
                                  sousBon['statut'] == 'EN_ATTENTE' &&
                                  widget.annulerSousBon != null)
                                IconButton(
                                  tooltip:
                                      'Annuler le sous-bon et réintégrer les quantités',
                                  onPressed: _enregistrement
                                      ? null
                                      : () => _annulerSousBon(sousBon),
                                  icon: const Icon(Icons.cancel_outlined),
                                ),
                            ],
                          ),
                        ),
                      ),
                  ],
                  if (_commande['payee'] == true)
                    const Text('Ce bon restera payé après modification.'),
                  if (!_estSousBon) ...construireAjout(),
                  if (_commande['simulation_id'] != null)
                    const Text(
                      'Le rapport et l’objectif seront recalculés à partir '
                      'des quantités commandées et du stock enregistré.',
                    ),
                  _ListeArticlesFamille<_LigneBonModifiable>(
                    articles: _lignes,
                    texteRecherche: (ligne) => '${ligne.nom} ${ligne.code}',
                    sousBons: _estSousBon ? const [] : _sousBons,
                    ouvrirSousBon:
                        widget.ouvrirSousBon == null &&
                            widget.modifierSousBon == null &&
                            widget.receptionnerSousBon == null
                        ? null
                        : _ouvrirSousBonDepuisListe,
                    construire: (context, ligne) => Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                ArticleImage(
                                  chemin:
                                      ligne.photoCommande ??
                                      produitsParCode[ligne.code]?.imageUrl,
                                  conserverPhotoHistorique:
                                      ligne.photoCommande != null,
                                  code: ligne.code,
                                  taille: 48,
                                  onTap:
                                      _enregistrement ||
                                          _ligneEntierementPayee(ligne)
                                      ? null
                                      : () => _choisirPhotoLigne(ligne),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text('${ligne.nom} · ${ligne.code}'),
                                ),
                                if (_ligneEntierementPayee(ligne))
                                  Tooltip(
                                    message: 'Article entièrement payé',
                                    child: Icon(
                                      Icons.check_circle,
                                      color: vertC,
                                    ),
                                  ),
                              ],
                            ),
                            if (produitsParCode[ligne.code] case final produit?)
                              DetailsArticle(
                                produit: produit,
                                role: 'PROPRIETAIRE',
                                quantite: int.tryParse(ligne.quantite.text),
                              ),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 6,
                              runSpacing: 4,
                              children: [
                                Text('Déjà reçu : ${ligne.recue}'),
                                if (!_estSousBon &&
                                    ligne.id != null &&
                                    _ligneEntierementPayee(ligne) &&
                                    !ligne.livree)
                                  IconButton(
                                    tooltip: 'Marquer la ligne livrée',
                                    onPressed: _enregistrement
                                        ? null
                                        : () => _marquerLigneLivree(ligne),
                                    icon: const Icon(
                                      Icons.local_shipping_outlined,
                                    ),
                                  ),
                                if (!_estSousBon &&
                                    ligne.livree &&
                                    _ligneEntierementPayee(ligne))
                                  const Text('PAYÉE ET LIVRÉE'),
                                if (widget.reglerLigne != null &&
                                    ligne.id != null)
                                  IconButton(
                                    tooltip: _ligneModifiee(ligne)
                                        ? 'Enregistrez les modifications avant le paiement'
                                        : 'Enregistrer un paiement pour cet article',
                                    onPressed:
                                        _enregistrement || !_ligneARegler(ligne)
                                        ? null
                                        : () => _reglerLigne(ligne),
                                    icon: const Icon(Icons.payments_outlined),
                                  ),
                              ],
                            ),
                            TextFormField(
                              controller: ligne.quantite,
                              enabled:
                                  !_enregistrement &&
                                  !_ligneEntierementPayee(ligne) &&
                                  !(_estSousBon &&
                                      _bonPayePourReception(_commande)),
                              keyboardType: TextInputType.number,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Quantité commandée',
                              ),
                              validator: (value) =>
                                  _validerQuantite(ligne, value),
                            ),
                            TextFormField(
                              controller: ligne.prix,
                              enabled:
                                  !_enregistrement &&
                                  !_estSousBon &&
                                  !_ligneReglee(ligne),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                    decimal: true,
                                  ),
                              onChanged: (_) => setState(() {}),
                              decoration: InputDecoration(
                                labelText: 'Prix d’achat',
                                suffixText: _devise,
                                helperText: _estSousBon
                                    ? 'Le prix reste celui du bon parent.'
                                    : _ligneReglee(ligne)
                                    ? 'Retournez d’abord les règlements de cet article.'
                                    : null,
                              ),
                              validator: _validerPrix,
                            ),
                            TextButton.icon(
                              onPressed: _ligneReglee(ligne)
                                  ? (!_estSousBon &&
                                            !_enregistrement &&
                                            !_familleEntierementPayee(
                                              _commande,
                                            ) &&
                                            widget.retournerReglement != null
                                        ? () => _retournerReglementLigne(ligne)
                                        : null)
                                  : ligne.recue > 0 ||
                                        _enregistrement ||
                                        (_estSousBon &&
                                            _lignes.length == 1 &&
                                            ligne.id != null)
                                  ? null
                                  : () {
                                      setState(() => _lignes.remove(ligne));
                                      ligne.dispose();
                                    },
                              icon: Icon(
                                _ligneReglee(ligne)
                                    ? Icons.undo
                                    : Icons.delete_outline,
                              ),
                              label: Text(
                                _ligneReglee(ligne)
                                    ? 'RETOURNER LE RÈGLEMENT'
                                    : _estSousBon &&
                                          _lignes.length == 1 &&
                                          ligne.id != null
                                    ? 'ANNULEZ LE SOUS-BON POUR TOUT RÉINTÉGRER'
                                    : 'RETIRER',
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Text(
                      'Nouveau montant total : '
                      '${_nouveauTotal == null ? 'indisponible' : formaterMicros(_nouveauTotal!)} $_devise',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                  _JustificatifsBon(
                    commandeId: _commande['id'].toString(),
                    modifiable: true,
                  ),
                  if (_estSousBon) ...construireAjout(),
                  if (_commande['bon_principal_id'] == null &&
                      (_sousBons.isNotEmpty ||
                          _commande['payee'] == true ||
                          _commande['statut_paiement'] == 'PARTIEL') &&
                      widget.rembourserReglement != null &&
                      widget.retournerReglement != null &&
                      widget.ouvrirCibleReglement != null)
                    _HistoriqueReglements(
                      bonId: _commande['id'].toString(),
                      retoursBloques: _familleEntierementPayee(_commande),
                      paiementDirectSansSousBon:
                          _sousBons.isEmpty && _commande['payee'] == true,
                      rembourser: widget.rembourserReglement!,
                      retourner: widget.retournerReglement!,
                      ouvrirCible: widget.ouvrirCibleReglement!,
                      apresAction: _actualiserBons,
                    ),
                  FilledButton(
                    onPressed:
                        _enregistrement ||
                            (_estSousBon && _bonPayePourReception(_commande))
                        ? null
                        : _enregistrer,
                    child: const Text('ENREGISTRER LES MODIFICATIONS'),
                  ),
                ],
              ),
            ),
    );
  }
}

class NouveauBonCommandePage extends StatefulWidget {
  const NouveauBonCommandePage({
    super.key,
    this.initialQuantites = const {},
    this.initialPhotos = const {},
    this.ouvrirScanner,
    this.simulationId,
    this.reconnaissance,
  });

  final Map<String, int> initialQuantites;
  final Map<String, String> initialPhotos;
  final Future<String?> Function(BuildContext context)? ouvrirScanner;
  final String? simulationId;
  final ReconnaissancePhoto? reconnaissance;

  @override
  State<NouveauBonCommandePage> createState() => _NouveauBonCommandePageState();
}

class _NouveauBonCommandePageState extends State<NouveauBonCommandePage> {
  final formulaire = GlobalKey<FormState>();
  final quantiteController = TextEditingController();
  final rechercheSelectionController = TextEditingController();
  final List<_LigneCommande> lignes = [];
  String rechercheArticle = '';
  final Set<String> articlesSelectionnes = {};
  final Map<String, TextEditingController> quantitesSelectionnees = {};
  List<Map<String, dynamic>> fournisseurs = [];
  Map<String, String> fournisseursParArticle = {};
  Map<String, int> nombresPhotos = {};
  String rechercheArticles = '';
  String? fournisseurId;
  List<Map<String, dynamic>> groupes = [];
  String? groupeId;
  String? codeSelectionne;
  String? photoSelectionnee;
  String? taux;
  DateTime datePrevue = heureCameroun(
    DateTime.now(),
  ).add(const Duration(days: 7));
  bool chargement = true;
  bool enregistrement = false;
  bool bonEnregistre = false;
  bool operationPhoto = false;
  _Justificatif? justificatif;
  late final ReconnaissancePhoto _reconnaissance;
  String? erreur;
  String? erreurGroupes;

  Future<void> _chargerGroupes() async {
    try {
      final liste = await Supa.getGroupes();
      final herite = widget.simulationId == null
          ? null
          : await Supa.getGroupeSimulation(widget.simulationId!);
      if (!mounted) return;
      setState(() {
        groupes = liste;
        erreurGroupes = null;
        if (herite != null) groupeId = herite;
      });
    } catch (error) {
      if (mounted) setState(() => erreurGroupes = texteErreur(error));
    }
  }

  String get devise => switch (fournisseurSelectionne?['localisation']) {
    'CAMEROUN' => 'FCFA',
    'ETRANGER' => 'USD',
    _ => 'inconnue',
  };

  BigInt? prixUnitaire(Produit produit) {
    if (fournisseursParArticle[produit.code] != fournisseurId ||
        fournisseurId == null) {
      return null;
    }
    if (devise == 'FCFA') return BigInt.from(produit.prixAchat);
    if (devise != 'USD') return null;
    final prixUsd = produit.prixAchatUsd;
    if (prixUsd == null) return null;
    return decimalEnMicros(formaterUsd(prixUsd));
  }

  String afficherMontant(BigInt montant) =>
      devise == 'USD' ? formaterMicros(montant) : montant.toString();

  BigInt? get total {
    var somme = BigInt.zero;
    for (final ligne in lignes) {
      final prix = prixUnitaire(ligne.produit);
      if (prix == null) return null;
      somme += prix * BigInt.from(ligne.quantite);
    }
    return somme;
  }

  @override
  void initState() {
    super.initState();
    _reconnaissance = widget.reconnaissance ?? ReconnaissancePhoto();
    unawaited(chargerFournisseurs());
    unawaited(_chargerNombresPhotos());
    unawaited(_chargerGroupes());
  }

  @override
  void dispose() {
    quantiteController.dispose();
    rechercheSelectionController.dispose();
    for (final controller in quantitesSelectionnees.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<void> _chargerNombresPhotos() async {
    try {
      final nombres = await Supa.getNombresPhotosArticles();
      if (mounted) setState(() => nombresPhotos = nombres);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Compteurs de photos indisponibles : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> chargerFournisseurs() async {
    try {
      final resultat = await Supa.getFournisseursDetails();
      final tauxActuel = await Supa.getTauxChangeUsd();
      final associations = await Supa.getFournisseursArticlesSimulation();
      if (!mounted) return;
      setState(() {
        fournisseurs = resultat;
        fournisseursParArticle = {
          for (final association in associations)
            if (association['fournisseur_id'] != null)
              association['code'].toString(): association['fournisseur_id']
                  .toString(),
        };
        taux = tauxActuel;
        fournisseurId = fournisseurParDefaut(resultat)?['id']?.toString();
        for (final entree in widget.initialQuantites.entries) {
          final produits = Donnees.produits
              .where((produit) => produit.code == entree.key)
              .toList();
          if (produits.isEmpty || entree.value <= 0) continue;
          final produit = produits.first;
          lignes.add(
            _LigneCommande(
              produit: produit,
              quantite: entree.value,
              photoCommande: widget.initialPhotos[produit.code],
            ),
          );
        }
        chargement = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        erreur = texteErreur(error);
        chargement = false;
      });
    }
  }

  Produit? produitSelectionne() {
    for (final produit in Donnees.produits) {
      if (produit.code == codeSelectionne) return produit;
    }
    return null;
  }

  Map<String, dynamic>? get fournisseurSelectionne {
    for (final fournisseur in fournisseurs) {
      if (fournisseur['id'].toString() == fournisseurId) return fournisseur;
    }
    return null;
  }

  String? _photoPrecedente(Produit produit) => lignes
      .where((ligne) => ligne.produit.code == produit.code)
      .firstOrNull
      ?.photoCommande;

  _LigneCommande? _lignePourPhoto(Produit produit, String? photo) => lignes
      .where(
        (ligne) =>
            ligne.produit.code == produit.code &&
            (ligne.photoCommande ?? produit.imageUrl) ==
                (photo ?? produit.imageUrl),
      )
      .firstOrNull;

  void ajouterLigne() {
    final produit = produitSelectionne();
    if (produit == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Sélectionnez un article.')));
      return;
    }
    _ajouterProduit(produit);
  }

  void _ajouterProduit(Produit produit) {
    final quantite = int.tryParse(quantiteController.text.trim());
    if (quantite == null || quantite <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Sélectionne un article et une quantité valide.'),
        ),
      );
      return;
    }

    if (prixUnitaire(produit) == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            fournisseursParArticle[produit.code] != fournisseurId
                ? 'Cet article n’est pas associé au fournisseur choisi.'
                : 'Renseignez la localisation du fournisseur et le prix dans sa devise.',
          ),
        ),
      );
      return;
    }
    setState(() {
      final photo = photoSelectionnee ?? _photoPrecedente(produit);
      final ligne = _lignePourPhoto(produit, photo);
      if (ligne == null) {
        lignes.add(
          _LigneCommande(
            produit: produit,
            quantite: quantite,
            photoCommande: photo,
          ),
        );
      } else {
        ligne.quantite += quantite;
      }
      quantiteController.clear();
      photoSelectionnee = null;
    });
  }

  Future<void> _choisirPhotoCommande(_LigneCommande ligne) async {
    final chemin = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: ligne.produit.code,
          photoInitiale: ligne.photoCommande ?? ligne.produit.imageUrl,
          selectionCommande: true,
          utiliserPhotoAffichee: true,
        ),
      ),
    );
    if (!mounted || chemin == null || !lignes.contains(ligne)) {
      return;
    }
    setState(() {
      final identique = _lignePourPhoto(ligne.produit, chemin);
      if (identique != null && identique != ligne) {
        identique.quantite += ligne.quantite;
        lignes.remove(ligne);
      } else {
        ligne.photoCommande = chemin;
      }
    });
  }

  void _selectionnerArticle(Produit produit) {
    setState(() {
      if (codeSelectionne != produit.code) photoSelectionnee = null;
      codeSelectionne = produit.code;
      quantiteController.clear();
    });
  }

  Future<void> _choisirPhotoAvantAjout(Produit produit) async {
    final chemin = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => GalerieArticlePage(
          code: produit.code,
          photoInitiale:
              photoSelectionnee ??
              _photoPrecedente(produit) ??
              produit.imageUrl,
          selectionCommande: true,
          utiliserPhotoAffichee: true,
        ),
      ),
    );
    if (!mounted || chemin == null || codeSelectionne != produit.code) return;
    setState(() => photoSelectionnee = chemin);
  }

  String? _ajouterSelection(Map<String, String> photosSelectionnees) {
    if (articlesSelectionnes.isEmpty) {
      return 'Sélectionnez au moins un article.';
    }
    final quantites = <String, int>{};
    for (final code in articlesSelectionnes) {
      final produit = Donnees.produits
          .where((item) => item.code == code)
          .firstOrNull;
      final quantite = int.tryParse(quantitesSelectionnees[code]!.text.trim());
      if (produit == null || quantite == null || quantite <= 0) {
        return 'Quantité invalide pour ${produit?.nom ?? code}.';
      }
      if (prixUnitaire(produit) == null) {
        return fournisseursParArticle[code] != fournisseurId
            ? '${produit.nom} n’est pas associé au fournisseur choisi.'
            : 'Renseignez le prix de ${produit.nom} dans la devise du fournisseur.';
      }
      quantites[code] = quantite;
    }
    setState(() {
      for (final entree in quantites.entries) {
        final produit = Donnees.produits.firstWhere(
          (item) => item.code == entree.key,
        );
        final photo =
            photosSelectionnees[entree.key] ?? _photoPrecedente(produit);
        final ligne = _lignePourPhoto(produit, photo);
        if (ligne == null) {
          lignes.add(
            _LigneCommande(
              produit: produit,
              quantite: entree.value,
              photoCommande: photo,
            ),
          );
        } else {
          ligne.quantite += entree.value;
        }
        quantitesSelectionnees[entree.key]!.text = '1';
      }
      articlesSelectionnes.clear();
    });
    return null;
  }

  Future<void> _choisirArticles() async {
    String? erreurSelection;
    final photosSelectionnees = <String, String>{};
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) => StatefulBuilder(
        builder: (context, actualiser) {
          final articles = filtrerArticles(Donnees.produits, rechercheArticles);
          final clavier = MediaQuery.viewInsetsOf(context).bottom;
          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(bottom: clavier),
              child: SizedBox(
                height: (MediaQuery.sizeOf(context).height - clavier) * 0.85,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Sélectionner plusieurs articles',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      TextField(
                        controller: rechercheSelectionController,
                        onChanged: (valeur) =>
                            actualiser(() => rechercheArticles = valeur),
                        decoration: InputDecoration(
                          labelText: 'Rechercher par nom ou code',
                          prefixIcon: const Icon(Icons.search),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (scannerCodeBarresDisponible)
                                IconButton(
                                  tooltip: 'Scanner un code-barres',
                                  icon: const Icon(Icons.qr_code_scanner),
                                  onPressed: () async {
                                    final code =
                                        await (widget.ouvrirScanner?.call(
                                              sheetContext,
                                            ) ??
                                            ouvrirScannerCodeBarres(
                                              sheetContext,
                                            ));
                                    if (code != null && sheetContext.mounted) {
                                      actualiser(() {
                                        rechercheSelectionController.text = code
                                            .trim();
                                        rechercheArticles = code.trim();
                                      });
                                    }
                                  },
                                ),
                              IconButton(
                                tooltip: 'Rechercher par photo',
                                icon: const Icon(Icons.photo_camera_outlined),
                                onPressed: () async {
                                  final produit =
                                      await rechercherArticleParPhoto(
                                        sheetContext,
                                        Donnees.produits,
                                        role: 'PROPRIETAIRE',
                                        reconnaissance: _reconnaissance,
                                      );
                                  if (produit == null ||
                                      !sheetContext.mounted) {
                                    return;
                                  }
                                  actualiser(() {
                                    rechercheSelectionController.text =
                                        produit.code;
                                    rechercheArticles = produit.code;
                                    articlesSelectionnes.add(produit.code);
                                    quantitesSelectionnees.putIfAbsent(
                                      produit.code,
                                      () => TextEditingController(text: '1'),
                                    );
                                  });
                                },
                              ),
                            ],
                          ),
                        ),
                      ),
                      Expanded(
                        child: articles.isEmpty
                            ? const Center(child: Text('Aucun article trouvé.'))
                            : ListView.builder(
                                itemCount: articles.length,
                                itemBuilder: (context, index) {
                                  final produit = articles[index];
                                  final selectionne = articlesSelectionnes
                                      .contains(produit.code);
                                  return Column(
                                    children: [
                                      Row(
                                        children: [
                                          ArticleImage(
                                            chemin:
                                                photosSelectionnees[produit
                                                    .code] ??
                                                _photoPrecedente(produit) ??
                                                produit.imageUrl,
                                            code: produit.code,
                                            nombrePhotos:
                                                nombresPhotos[produit.code],
                                            onTap: () async {
                                              final photo =
                                                  await Navigator.of(
                                                    sheetContext,
                                                  ).push<String>(
                                                    MaterialPageRoute(
                                                      builder: (_) =>
                                                          GalerieArticlePage(
                                                            code: produit.code,
                                                            photoInitiale:
                                                                photosSelectionnees[produit
                                                                    .code] ??
                                                                _photoPrecedente(
                                                                  produit,
                                                                ) ??
                                                                produit
                                                                    .imageUrl,
                                                            selectionCommande:
                                                                true,
                                                          ),
                                                    ),
                                                  );
                                              if (photo != null &&
                                                  sheetContext.mounted) {
                                                actualiser(
                                                  () =>
                                                      photosSelectionnees[produit
                                                              .code] =
                                                          photo,
                                                );
                                              }
                                            },
                                          ),
                                          Expanded(
                                            child: CheckboxListTile(
                                              value: selectionne,
                                              title: Text(produit.nom),
                                              subtitle: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text('Code ${produit.code}'),
                                                  DetailsArticle(
                                                    produit: produit,
                                                    role: 'PROPRIETAIRE',
                                                  ),
                                                ],
                                              ),
                                              onChanged: (value) => actualiser(
                                                () {
                                                  if (value == true) {
                                                    articlesSelectionnes.add(
                                                      produit.code,
                                                    );
                                                    quantitesSelectionnees
                                                        .putIfAbsent(
                                                          produit.code,
                                                          () =>
                                                              TextEditingController(
                                                                text: '1',
                                                              ),
                                                        );
                                                  } else {
                                                    articlesSelectionnes.remove(
                                                      produit.code,
                                                    );
                                                  }
                                                },
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (selectionne)
                                        TextFormField(
                                          controller:
                                              quantitesSelectionnees[produit
                                                  .code],
                                          keyboardType: TextInputType.number,
                                          decoration: InputDecoration(
                                            labelText:
                                                'Quantité ${produit.nom}',
                                          ),
                                        ),
                                    ],
                                  );
                                },
                              ),
                      ),
                      if (erreurSelection != null)
                        Text(
                          erreurSelection!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: () {
                            final erreur = _ajouterSelection(
                              photosSelectionnees,
                            );
                            if (erreur == null) {
                              Navigator.pop(sheetContext);
                            } else {
                              actualiser(() => erreurSelection = erreur);
                            }
                          },
                          icon: const Icon(Icons.playlist_add),
                          label: const Text(
                            'AJOUTER LES ARTICLES SÉLECTIONNÉS',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _rechercherParPhoto() async {
    if (operationPhoto) return;
    setState(() => operationPhoto = true);
    try {
      final produit = await rechercherArticleParPhoto(
        context,
        Donnees.produits,
        role: 'PROPRIETAIRE',
        reconnaissance: _reconnaissance,
        creerArticle: _creerArticleDepuisPhoto,
      );
      if (produit != null && mounted) {
        _selectionnerArticle(produit);
      }
    } finally {
      if (mounted) setState(() => operationPhoto = false);
    }
  }

  Future<void> _scannerArticle() async {
    final code =
        await (widget.ouvrirScanner?.call(context) ??
            Navigator.push<String>(
              context,
              MaterialPageRoute(builder: (_) => const ScannerPage()),
            ));
    if (code == null || !mounted) return;
    final articles = Donnees.produits.where((item) => item.code == code.trim());
    if (articles.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Article introuvable pour le code $code.')),
      );
      return;
    }
    _selectionnerArticle(articles.first);
  }

  Future<void> _creerArticleDepuisPhoto(Uint8List photo) async {
    if (fournisseurId == null) {
      throw StateError('Choisissez d’abord le fournisseur.');
    }
    if (devise == 'inconnue') {
      throw StateError('Renseignez la localisation du fournisseur.');
    }
    if (taux == null) {
      throw StateError(
        'Renseignez le taux USD global dans Configuration avant de créer un article.',
      );
    }
    final nom = TextEditingController();
    final prixAchat = TextEditingController();
    final prixVente = TextEditingController();
    final form = GlobalKey<FormState>();
    final localisation = fournisseurSelectionne!['localisation'].toString();
    final route = DialogRoute<({String nom, String montant, int vente})>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Créer l’article'),
        content: SingleChildScrollView(
          child: Form(
            key: form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.memory(photo, height: 90),
                Text('Stock initial : 0 · 1 USD = $taux FCFA'),
                TextFormField(
                  controller: nom,
                  decoration: const InputDecoration(
                    labelText: 'Nom de l’article',
                  ),
                  validator: (value) => value == null || value.trim().isEmpty
                      ? 'Le nom est obligatoire.'
                      : null,
                ),
                TextFormField(
                  controller: prixAchat,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Prix d’achat $devise',
                  ),
                  validator: (value) =>
                      validerPrixFournisseur(value, localisation),
                ),
                TextFormField(
                  controller: prixVente,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Prix de vente FCFA',
                  ),
                  validator: (value) {
                    final montant = int.tryParse(value?.trim() ?? '');
                    return montant == null ||
                            montant < 0 ||
                            montant > 2147483647
                        ? 'Prix de vente invalide.'
                        : null;
                  },
                ),
              ],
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
              if (!form.currentState!.validate()) return;
              Navigator.pop(dialogContext, (
                nom: nom.text.trim(),
                montant: normaliserDecimal(prixAchat.text, positif: false)!,
                vente: int.parse(prixVente.text.trim()),
              ));
            },
            child: const Text('CRÉER L’ARTICLE'),
          ),
        ],
      ),
    );
    final valeurs = await Navigator.of(
      context,
      rootNavigator: true,
    ).push(route);
    await route.completed;
    nom.dispose();
    prixAchat.dispose();
    prixVente.dispose();
    if (valeurs == null || !mounted) return;
    final fournisseur = fournisseurId!;
    final tauxUtilise = taux!;
    final image = await compute(preparerPhotoCatalogue, photo);
    final random = math.Random.secure();
    final identifiant = List.generate(
      16,
      (_) => random.nextInt(256),
    ).map((octet) => octet.toRadixString(16).padLeft(2, '0')).join();
    final chemin = 'articles/galerie/$identifiant.jpg';
    await Supa.televerserImageCatalogue(chemin: chemin, contenu: image);
    Produit article;
    try {
      article = await Supa.creerArticlePhotoBon(
        fournisseurId: fournisseur,
        nom: valeurs.nom,
        montant: valeurs.montant,
        prixVente: valeurs.vente,
        taux: tauxUtilise,
        localisation: localisation,
        photo: chemin,
      );
    } catch (error) {
      throw StateError(
        'Création non confirmée : ${texteErreur(error)}. Actualisez le catalogue avant de réessayer.',
      );
    }
    if (!mounted) return;
    setState(() {
      Donnees.produits.insert(0, article);
      fournisseursParArticle[article.code] = fournisseur;
      codeSelectionne = article.code;
      photoSelectionnee = null;
      quantiteController.clear();
    });
    unawaited(_chargerNombresPhotos());
  }

  Future<void> choisirDate() async {
    final date = await showDatePicker(
      context: context,
      initialDate: datePrevue,
      firstDate: heureCameroun(DateTime.now()),
      lastDate: heureCameroun(DateTime.now()).add(const Duration(days: 730)),
    );
    if (date != null && mounted) setState(() => datePrevue = date);
  }

  Future<void> choisirJustificatif() async {
    try {
      final fichier = await choisirJustificatifPaiement();
      if (fichier != null && mounted) setState(() => justificatif = fichier);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Sélection impossible : ${texteErreur(error)}'),
          ),
        );
      }
    }
  }

  Future<void> enregistrer() async {
    if (fournisseurId == null || lignes.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Choisis un fournisseur et ajoute au moins un article.',
          ),
        ),
      );
      return;
    }
    if (total == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Chaque article doit être associé au fournisseur choisi et avoir un prix dans sa devise.',
          ),
        ),
      );
      return;
    }
    if (widget.simulationId == null && groupeId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Veuillez sélectionner un groupe pour cette commande.'),
        ),
      );
      return;
    }
    final fournisseur = fournisseurSelectionne!;
    final dateCommande = datePrevue.toIso8601String().substring(0, 10);
    setState(() => enregistrement = true);
    Map<String, dynamic> commande;
    try {
      commande = await Supa.creerCommandeFournisseur(
        fournisseurId: fournisseurId!,
        datePrevue: datePrevue,
        lignes: lignes
            .map(
              (ligne) => {
                'code': ligne.produit.code,
                'quantite': ligne.quantite,
                'prix_devise': afficherMontant(prixUnitaire(ligne.produit)!),
                if (ligne.photoCommande case final String chemin)
                  'photo_commande': chemin,
              },
            )
            .toList(),
        tauxAttendu: null,
        simulationId: widget.simulationId,
        groupeId: groupeId,
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’enregistrer le bon : ${texteErreur(error)}',
          ),
        ),
      );
      setState(() => enregistrement = false);
      return;
    }
    if (!mounted) return;
    bonEnregistre = true;
    if (justificatif case final fichier?) {
      while (true) {
        try {
          await _televerserJustificatif(commande['id'].toString(), fichier);
          break;
        } catch (error) {
          if (!mounted) return;
          final reessayer = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (dialogContext) => AlertDialog(
              title: const Text('Bon créé, justificatif non importé'),
              content: Text(
                'Le bon ${commande['reference']} existe déjà. '
                'L’import a échoué : ${texteErreur(error)}. '
                'Vous pouvez réessayer ou ajouter le justificatif plus tard.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext, false),
                  child: const Text('PLUS TARD'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(dialogContext, true),
                  child: const Text('RÉESSAYER'),
                ),
              ],
            ),
          );
          if (!mounted) return;
          if (reessayer != true) break;
        }
      }
    }
    if (!mounted) return;
    setState(() => enregistrement = false);

    final reference = commande['reference'].toString();
    final action = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Bon enregistré'),
        content: Text(
          '$reference est prêt. Tu peux générer son PDF ou le partager '
          'avec le fournisseur. La fiche de codes-barres peut être imprimée '
          'maintenant ou retrouvée par le gestionnaire dans les commandes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, 'fermer'),
            child: const Text('FERMER'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, 'pdf'),
            child: const Text('GÉNÉRER LE PDF'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, 'etiquettes'),
            child: const Text('FICHE CODES-BARRES'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, 'partager'),
            child: const Text('ENVOYER VIA WHATSAPP'),
          ),
        ],
      ),
    );
    if (!mounted) return;
    try {
      if (action == 'pdf' || action == 'partager') {
        final afficherPrix = await _choisirAffichagePrix(context);
        if (!mounted) return;
        if (afficherPrix == null) {
          Navigator.pop(context, true);
          return;
        }
        final lignesCommande = await Supa.getLignesCommandeFournisseur(
          commande['id'].toString(),
        );
        final photos = await _chargerPhotosCommandePdf(lignesCommande);
        final justificatifs = await _chargerJustificatifsExport([commande]);
        if (!mounted) return;
        final pdf = await _genererPdfCommande(
          reference: reference,
          fournisseur: fournisseur['nom'].toString(),
          contact: fournisseur['contact']?.toString() ?? '',
          datePrevue: dateCommande,
          articles: _lignesPdf(lignesCommande, _deviseBon(commande)),
          total: commande['total_devise'].toString(),
          devise: _deviseBon(commande),
          afficherPrix: afficherPrix,
          photos: photos,
          justificatifs: justificatifs,
        );
        if (action == 'pdf') {
          await Printing.layoutPdf(
            name: '${_referenceFichierBon(reference)}.pdf',
            onLayout: (_) async => pdf,
          );
        } else {
          await Printing.sharePdf(
            bytes: pdf,
            filename: '${_referenceFichierBon(reference)}.pdf',
          );
        }
      } else if (action == 'etiquettes') {
        final lignesCommande = await Supa.getLignesCommandeFournisseur(
          commande['id'].toString(),
        );
        await _imprimerEtiquettesCommande(reference, lignesCommande);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Le bon est enregistré, mais l’export a échoué : ${texteErreur(error)}',
            ),
          ),
        );
      }
    }
    if (mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    final selection = produitSelectionne();
    final produits = Donnees.produits;
    return Scaffold(
      backgroundColor: fond,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(title: const Text('NOUVEAU BON DE COMMANDE')),
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(
              child: Text(
                'Impossible de charger les fournisseurs : ${texteErreur(erreur)}',
              ),
            )
          : fournisseurs.isEmpty
          ? const Padding(
              padding: EdgeInsets.all(16),
              child: Align(
                alignment: Alignment.topCenter,
                child: CadreListeVide(
                  'Aucun fournisseur actif. Ajoute un fournisseur avant de créer un bon.',
                ),
              ),
            )
          : Form(
              key: formulaire,
              child: ListView(
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                padding: EdgeInsets.fromLTRB(
                  16,
                  16,
                  16,
                  16 + MediaQuery.viewInsetsOf(context).bottom,
                ),
                children: [
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          DropdownButtonFormField<String>(
                            initialValue: fournisseurId,
                            decoration: const InputDecoration(
                              labelText: 'Fournisseur',
                            ),
                            items: fournisseurs
                                .map(
                                  (fournisseur) => DropdownMenuItem(
                                    value: fournisseur['id'].toString(),
                                    child: Text(fournisseur['nom'].toString()),
                                  ),
                                )
                                .toList(),
                            onChanged: enregistrement || operationPhoto
                                ? null
                                : (value) =>
                                      setState(() => fournisseurId = value),
                          ),
                          if (erreurGroupes != null)
                            Text(
                              'Impossible de charger les groupes : $erreurGroupes',
                              style: const TextStyle(color: Colors.red),
                            ),
                          if (groupes.isNotEmpty)
                            DropdownButtonFormField<String?>(
                              key: ValueKey('groupe-$groupeId'),
                              initialValue: groupeId,
                              isExpanded: true,
                              decoration: InputDecoration(
                                labelText: 'Groupe',
                                helperText: widget.simulationId == null
                                    ? null
                                    : 'Hérité de la simulation',
                              ),
                              items: [
                                for (final g in groupes)
                                  DropdownMenuItem<String?>(
                                    value: g['id'].toString(),
                                    child: Text(g['label'].toString()),
                                  ),
                              ],
                              onChanged:
                                  widget.simulationId != null ||
                                      enregistrement ||
                                      operationPhoto
                                  ? null
                                  : (value) => setState(() => groupeId = value),
                            ),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text('Devise du bon : $devise'),
                            subtitle: Text(
                              devise == 'USD' && taux != null
                                  ? 'Fournisseur situé à l’étranger · Taux global : 1 USD = $taux FCFA'
                                  : devise == 'USD'
                                  ? 'Taux global USD/FCFA manquant : renseignez-le dans Configuration'
                                  : devise == 'FCFA'
                                  ? 'Fournisseur situé au Cameroun'
                                  : 'Renseignez la localisation du fournisseur',
                            ),
                          ),
                          if (fournisseurSelectionne?['contact'] != null)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: const Icon(Icons.chat),
                              title: const Text('WhatsApp fournisseur'),
                              subtitle: Text(
                                fournisseurSelectionne!['contact'].toString(),
                              ),
                              trailing:
                                  lienWhatsApp(
                                        fournisseurSelectionne!['contact']
                                            .toString(),
                                      ) ==
                                      null
                                  ? null
                                  : IconButton(
                                      tooltip: 'Écrire sur WhatsApp',
                                      icon: const Icon(Icons.open_in_new),
                                      onPressed: () => ecrireSurWhatsApp(
                                        context,
                                        fournisseurSelectionne!['contact']
                                            .toString(),
                                      ),
                                    ),
                            ),
                          const SizedBox(height: 8),
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text('Date prévue de livraison'),
                            subtitle: Text(
                              '${datePrevue.day.toString().padLeft(2, '0')}/'
                              '${datePrevue.month.toString().padLeft(2, '0')}/'
                              '${datePrevue.year}',
                            ),
                            trailing: const Icon(Icons.calendar_month),
                            onTap: choisirDate,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        children: [
                          TextField(
                            onChanged: (valeur) =>
                                setState(() => rechercheArticle = valeur),
                            decoration: InputDecoration(
                              labelText:
                                  'Rechercher un article ou un code-barres',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (scannerCodeBarresDisponible)
                                    IconButton(
                                      tooltip: 'Scanner un code-barres',
                                      onPressed:
                                          operationPhoto || enregistrement
                                          ? null
                                          : _scannerArticle,
                                      icon: const Icon(Icons.qr_code_scanner),
                                    ),
                                  IconButton(
                                    tooltip: 'Rechercher par photo',
                                    onPressed: operationPhoto || enregistrement
                                        ? null
                                        : _rechercherParPhoto,
                                    icon: const Icon(
                                      Icons.photo_camera_outlined,
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: 'Sélectionner plusieurs articles',
                                    onPressed: operationPhoto || enregistrement
                                        ? null
                                        : _choisirArticles,
                                    icon: const Icon(Icons.checklist),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (produits.isEmpty)
                            const Text('Aucun article enregistré.')
                          else
                            DropdownButtonFormField<String>(
                              key: ValueKey(codeSelectionne),
                              initialValue: codeSelectionne,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                labelText: 'Article',
                              ),
                              items: produits
                                  .where(
                                    (produit) =>
                                        produit.code == codeSelectionne ||
                                        correspondRechercheArticle(
                                          '${produit.nom} ${produit.code}',
                                          rechercheArticle,
                                        ),
                                  )
                                  .map(
                                    (produit) => DropdownMenuItem(
                                      value: produit.code,
                                      child: Row(
                                        children: [
                                          IgnorePointer(
                                            child: ArticleImage(
                                              chemin: produit.imageUrl,
                                              code: produit.code,
                                              taille: 24,
                                              nombrePhotos:
                                                  nombresPhotos[produit.code],
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              '${produit.nom} · ${produit.code}',
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: operationPhoto || enregistrement
                                  ? null
                                  : (code) {
                                      final produit = produits
                                          .where((item) => item.code == code)
                                          .firstOrNull;
                                      if (produit != null) {
                                        _selectionnerArticle(produit);
                                      }
                                    },
                            ),
                          if (selection != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 12),
                              child: Row(
                                children: [
                                  ArticleImage(
                                    chemin:
                                        photoSelectionnee ??
                                        _photoPrecedente(selection) ??
                                        selection.imageUrl,
                                    code: selection.code,
                                    nombrePhotos: nombresPhotos[selection.code],
                                    onTap: operationPhoto || enregistrement
                                        ? null
                                        : () => _choisirPhotoAvantAjout(
                                            selection,
                                          ),
                                  ),
                                  const SizedBox(width: 8),
                                  const Expanded(
                                    child: Text(
                                      'Touchez la photo pour la choisir dans la galerie.',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          Row(
                            children: [
                              Expanded(
                                child: TextFormField(
                                  controller: quantiteController,
                                  enabled: !operationPhoto && !enregistrement,
                                  keyboardType: TextInputType.number,
                                  decoration: const InputDecoration(
                                    labelText: 'Quantité',
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  produitSelectionne() == null ||
                                          prixUnitaire(produitSelectionne()!) ==
                                              null
                                      ? 'Prix indisponible'
                                      : 'Prix unitaire : ${afficherMontant(prixUnitaire(produitSelectionne()!)!)} $devise',
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          SizedBox(
                            width: double.infinity,
                            child: OutlinedButton.icon(
                              onPressed:
                                  produits.isEmpty ||
                                      operationPhoto ||
                                      enregistrement
                                  ? null
                                  : ajouterLigne,
                              icon: const Icon(Icons.add),
                              label: const Text('AJOUTER À LA COMMANDE'),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: enregistrement ? null : choisirJustificatif,
                    icon: const Icon(Icons.upload_file),
                    label: Text(
                      justificatif == null
                          ? 'IMPORTER UN REÇU OU UNE PREUVE DE PAIEMENT'
                          : 'REMPLACER LE JUSTIFICATIF',
                    ),
                  ),
                  if (justificatif != null)
                    TextButton.icon(
                      onPressed: enregistrement
                          ? null
                          : () => setState(() => justificatif = null),
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('RETIRER LE JUSTIFICATIF'),
                    ),
                  if (lignes.isEmpty)
                    const CadreListeVide('Aucun article dans ce bon.'),
                  ListeArticlesFiltrable<_LigneCommande>(
                    articles: lignes,
                    scannerRecherche: true,
                    texteRecherche: (ligne) =>
                        '${ligne.produit.nom} ${ligne.produit.code}',
                    construire: (context, ligne) => Card(
                      child: ListTile(
                        leading: ArticleImage(
                          chemin: ligne.photoCommande ?? ligne.produit.imageUrl,
                          code: ligne.produit.code,
                          conserverPhotoHistorique: ligne.photoCommande != null,
                          nombrePhotos: nombresPhotos[ligne.produit.code],
                          onTap: enregistrement || operationPhoto
                              ? null
                              : () => _choisirPhotoCommande(ligne),
                        ),
                        title: Text(ligne.produit.nom),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Code ${ligne.produit.code} · ${ligne.quantite} × '
                              '${prixUnitaire(ligne.produit) == null ? 'Prix indisponible' : '${afficherMontant(prixUnitaire(ligne.produit)!)} $devise'}',
                            ),
                            DetailsArticle(
                              produit: ligne.produit,
                              role: 'PROPRIETAIRE',
                              quantite: ligne.quantite,
                            ),
                          ],
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              prixUnitaire(ligne.produit) == null
                                  ? '—'
                                  : '${afficherMontant(prixUnitaire(ligne.produit)! * BigInt.from(ligne.quantite))} $devise',
                            ),
                            IconButton(
                              onPressed: () =>
                                  setState(() => lignes.remove(ligne)),
                              icon: const Icon(Icons.delete_outline),
                              tooltip: 'Retirer',
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Text(
                        'TOTAL : ${total == null ? '—' : afficherMontant(total!)} $devise',
                        textAlign: TextAlign.end,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: enregistrement || operationPhoto || bonEnregistre
                        ? null
                        : enregistrer,
                    icon: enregistrement
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.save),
                    label: const Text('ENREGISTRER LE BON'),
                    style: FilledButton.styleFrom(
                      backgroundColor: bleuNuit,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class ReceptionCommandePage extends StatefulWidget {
  const ReceptionCommandePage({
    super.key,
    required this.commande,
    required this.role,
    this.lectureSeule = false,
    this.consultation = false,
    this.sousBons = const [],
    this.ouvrirSousBon,
    this.exporterPdf,
    this.exporterExcel,
    this.marquerLivre,
    this.repousserLivraison,
    this.ouvrirCibleReglement,
    this.suivreReception,
    this.nomFournisseur,
    this.rechercherParPhoto,
  });

  final Map<String, dynamic> commande;
  final String role;
  final bool lectureSeule;
  final bool consultation;
  final List<Map<String, dynamic>> sousBons;
  final Future<void> Function(Map<String, dynamic>)? ouvrirSousBon;
  final Future<void> Function()? exporterPdf;
  final Future<void> Function()? exporterExcel;
  final Future<bool> Function(Map<String, dynamic>)? marquerLivre;
  final Future<DateTime?> Function(Map<String, dynamic>)? repousserLivraison;
  final Future<void> Function(Map<String, dynamic>, Map<String, dynamic>?)?
  ouvrirCibleReglement;
  final Stream<void> Function(String)? suivreReception;
  final String? nomFournisseur;
  final Future<Produit?> Function(BuildContext, List<Produit>)?
  rechercherParPhoto;

  @override
  State<ReceptionCommandePage> createState() => _ReceptionCommandePageState();
}

class _ReceptionCommandePageState extends State<ReceptionCommandePage>
    with SingleTickerProviderStateMixin, RouteAware {
  List<Map<String, dynamic>> lignes = [];
  bool chargement = true;
  bool scanEnCours = false;
  String? erreur;
  String? _ligneAnimee;
  Set<String> _lignesAnimees = {};
  late final AnimationController _animationScan;
  Timer? _verificationPeriodique;
  bool _autorisationReception = false;
  String? _erreurAutorisation;
  int _generationAutorisation = 0;
  int _generationLignes = 0;
  StreamSubscription<void>? _suiviReception;
  String? _erreurSynchronisation;
  late Map<String, dynamic> _commande;
  int _generationCommande = 0;
  bool _etatCommandeDisponible = true;
  bool _actionsLivraisonTerminees = false;
  bool _actionLivraisonEnCours = false;
  bool _recherchePhotoEnCours = false;
  PageRoute<dynamic>? _routeReception;
  bool _modeReception = false;
  bool _scannerReceptionVisible = false;
  bool _reordonnerLigneLocale = false;
  String _filtreReception = 'TOUS';
  PresenceReception? _presenceReception;
  Timer? _actualisationTempsScan;
  final ScrollController _defilementReception = ScrollController();
  final Map<String, GlobalKey> _clesLignesReception = {};
  final TextEditingController _controleurRechercheReception =
      TextEditingController();

  String get commandeId => widget.commande['id'].toString();
  bool get _collaborationVisible =>
      _etatCommandeDisponible &&
      _commande['archive'] != true &&
      _bonPretPourReception(_commande) &&
      ['EN_ATTENTE', 'PARTIELLE'].contains(_commande['statut']);

  Color get _couleurReception => widget.role == 'PROPRIETAIRE'
      ? const Color(0xFF0F172A)
      : const Color(0xFF15803D);

  bool get receptionOuverte =>
      !widget.lectureSeule &&
      _etatCommandeDisponible &&
      _commande['archive'] != true &&
      _bonPretPourReception(_commande) &&
      ['EN_ATTENTE', 'PARTIELLE'].contains(_commande['statut']) &&
      (widget.role == 'PROPRIETAIRE' ||
          (widget.role == 'GESTIONNAIRE' && _autorisationReception));

  @override
  void initState() {
    super.initState();
    _commande = Map.of(widget.commande);
    if (Supa.client.auth.currentUser != null &&
        ['PROPRIETAIRE', 'GESTIONNAIRE'].contains(widget.role)) {
      _presenceReception = PresenceReception(commandeId)..demarrer();
    }
    _animationScan = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 650),
    );
    _actualisationTempsScan = Timer.periodic(const Duration(seconds: 10), (_) {
      if (mounted && lignes.any((ligne) => ligne['dernier_scan_le'] != null)) {
        setState(() {});
      }
    });
    unawaited(chargerLignes());
    if (['PROPRIETAIRE', 'GESTIONNAIRE'].contains(widget.role)) {
      _suiviReception =
          (widget.suivreReception ?? Supa.suivreReceptionFournisseur)(
            commandeId,
          ).listen(
            (_) {
              if (!mounted) return;
              unawaited(_actualiserCommande());
              unawaited(chargerLignes());
            },
            onError: (Object error) {
              if (mounted) {
                _generationCommande++;
                setState(() {
                  _etatCommandeDisponible = false;
                  _modeReception = false;
                  _scannerReceptionVisible = false;
                  _presenceReception?.definirScan(false);
                  _erreurSynchronisation = texteErreur(error);
                });
              }
            },
          );
    }
    if (widget.role == 'GESTIONNAIRE' && !widget.lectureSeule) {
      unawaited(_verifierAutorisation());
      _verificationPeriodique = Timer.periodic(
        const Duration(seconds: 5),
        (_) => unawaited(_verifierAutorisation()),
      );
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<dynamic> && route != _routeReception) {
      if (_routeReception != null) routeObserverReception.unsubscribe(this);
      _routeReception = route;
      routeObserverReception.subscribe(this, route);
    }
  }

  @override
  void didPushNext() => _presenceReception?.definirVisible(false);

  @override
  void didPopNext() => _presenceReception?.definirVisible(true);

  @override
  void dispose() {
    routeObserverReception.unsubscribe(this);
    _verificationPeriodique?.cancel();
    _actualisationTempsScan?.cancel();
    unawaited(_suiviReception?.cancel());
    _presenceReception?.dispose();
    _animationScan.dispose();
    _controleurRechercheReception.dispose();
    _defilementReception.dispose();
    super.dispose();
  }

  Future<bool> _verifierAutorisation() async {
    if (widget.role == 'PROPRIETAIRE') {
      return _etatCommandeDisponible && _bonPretPourReception(_commande);
    }
    if (widget.role != 'GESTIONNAIRE') return false;
    final generation = ++_generationAutorisation;
    try {
      final autorisee = await Supa.verifierAccesReceptionFournisseur(
        commandeId,
      );
      if (!mounted || generation != _generationAutorisation) return false;
      setState(() {
        _autorisationReception = autorisee;
        if (!autorisee) {
          _modeReception = false;
          _scannerReceptionVisible = false;
          _presenceReception?.definirScan(false);
        }
        _erreurAutorisation = null;
      });
      return autorisee;
    } catch (error) {
      if (mounted && generation == _generationAutorisation) {
        setState(() {
          _autorisationReception = false;
          _modeReception = false;
          _scannerReceptionVisible = false;
          _presenceReception?.definirScan(false);
          _erreurAutorisation = texteErreur(error);
        });
      }
      return false;
    }
  }

  Future<void> _actualiserCommande() async {
    final generation = ++_generationCommande;
    try {
      final commande = await Supa.getCommandeFournisseurPourReception(
        commandeId,
      );
      if (!mounted || generation != _generationCommande) return;
      setState(() {
        _commande = commande;
        if (commande['archive'] == true ||
            !_bonPretPourReception(commande) ||
            !['EN_ATTENTE', 'PARTIELLE'].contains(commande['statut'])) {
          _modeReception = false;
          _scannerReceptionVisible = false;
          _presenceReception?.definirScan(false);
        }
        _etatCommandeDisponible = true;
        _erreurSynchronisation = null;
      });
    } catch (error) {
      if (!mounted || generation != _generationCommande) return;
      setState(() {
        _etatCommandeDisponible = false;
        _modeReception = false;
        _scannerReceptionVisible = false;
        _presenceReception?.definirScan(false);
        _erreurSynchronisation = texteErreur(error);
      });
    }
  }

  int _quantiteRecueAffichee(Map<String, dynamic> ligne) {
    return (ligne['qte_recue'] as num?)?.toInt() ?? 0;
  }

  Future<bool> _autoriserAction() async {
    final autorisee = await _verifierAutorisation();
    if (!autorisee && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _erreurAutorisation == null
                ? 'La réception n’est pas autorisée par le propriétaire.'
                : 'Impossible de vérifier l’autorisation : $_erreurAutorisation',
          ),
        ),
      );
    }
    return autorisee && mounted;
  }

  Future<void> _imprimerFiche() async {
    if (!await _autoriserAction()) return;
    try {
      final lignesActuelles = await Supa.getLignesCommandeFournisseur(
        commandeId,
      );
      if (!mounted || !await _autoriserAction()) return;
      await _imprimerEtiquettesCommande(
        widget.commande['reference'].toString(),
        lignesActuelles,
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Impossible de générer la fiche : ${texteErreur(error)}',
            ),
          ),
        );
      }
    }
  }

  Future<void> chargerLignes() async {
    final generation = ++_generationLignes;
    try {
      final resultat = await Supa.getLignesCommandeFournisseur(commandeId);
      if (!mounted || generation != _generationLignes) return;
      final lignesModifiees = <String>{};
      Map<String, dynamic>? dernierScan;
      if (!chargement) {
        final anciennes = {for (final ligne in lignes) ligne['id']: ligne};
        for (final ligne in resultat) {
          final ancienne = anciennes[ligne['id']];
          final date = DateTime.tryParse(
            ligne['dernier_scan_le']?.toString() ?? '',
          );
          final ancienneDate = DateTime.tryParse(
            ancienne?['dernier_scan_le']?.toString() ?? '',
          );
          if (ligne['id'] != null &&
              ancienne != null &&
              ((ligne['qte_recue'] as num? ?? 0) >
                      (ancienne['qte_recue'] as num? ?? 0) ||
                  (date != null &&
                      (ancienneDate == null || date.isAfter(ancienneDate))))) {
            lignesModifiees.add(ligne['id'].toString());
            final dateDernier = DateTime.tryParse(
              dernierScan?['dernier_scan_le']?.toString() ?? '',
            );
            if (dernierScan == null ||
                (date != null &&
                    (dateDernier == null || date.isAfter(dateDernier)))) {
              dernierScan = ligne;
            }
          }
        }
      }
      setState(() {
        lignes = resultat;
        _clesLignesReception.removeWhere(
          (id, _) => !resultat.any((ligne) => ligne['id']?.toString() == id),
        );
        chargement = false;
        erreur = null;
        if (lignesModifiees.isNotEmpty) {
          _lignesAnimees = lignesModifiees;
          _ligneAnimee = dernierScan?['id']?.toString();
          _reordonnerLigneLocale = false;
          if (_modeReception && receptionOuverte && dernierScan != null) {
            _rendreLigneVisibleDansFiltres(dernierScan!);
          }
        }
      });
      if (lignesModifiees.isNotEmpty) {
        _animationScan.forward(from: 0);
        if (_modeReception && receptionOuverte && _ligneAnimee != null) {
          _faireDefilerVersLigne(_ligneAnimee!);
        }
      }
    } catch (error) {
      if (!mounted || generation != _generationLignes) return;
      setState(() {
        erreur = texteErreur(error);
        chargement = false;
      });
    }
  }

  void _rendreLigneVisibleDansFiltres(Map<String, dynamic> ligne) {
    _filtreReception = 'TOUS';
    final recherche = _controleurRechercheReception.text;
    if (!correspondRechercheArticle(
      '${ligne['produit']} ${ligne['code']}',
      recherche,
    )) {
      _controleurRechercheReception.clear();
    }
  }

  void _faireDefilerVersLigne(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_defilementReception.hasClients) return;
      final contexte = _clesLignesReception[id]?.currentContext;
      final zone = _defilementReception.position.context.notificationContext;
      final article = contexte?.findRenderObject();
      final viewport = zone?.findRenderObject();
      if (article is RenderBox && viewport is RenderBox) {
        final limitesArticle =
            article.localToGlobal(Offset.zero) & article.size;
        final limitesViewport =
            viewport.localToGlobal(Offset.zero) & viewport.size;
        final auDessus = limitesArticle.top < limitesViewport.top;
        final enDessous = limitesArticle.bottom > limitesViewport.bottom;
        if (!auDessus && !enDessous) return;
        unawaited(
          Scrollable.ensureVisible(
            contexte!,
            duration: const Duration(milliseconds: 250),
            curve: Curves.easeOut,
            alignmentPolicy: auDessus
                ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
                : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ),
        );
      }
    });
  }

  Future<void> _ouvrirSousBon(Map<String, dynamic> sousBon) async {
    await widget.ouvrirSousBon?.call(sousBon);
  }

  String _dateDernierScan(dynamic valeur) {
    final date = DateTime.tryParse(valeur?.toString() ?? '');
    if (date == null) return '';
    final secondes = DateTime.now().difference(date.toLocal()).inSeconds;
    if (secondes <= 0) return 'à l’instant';
    if (secondes < 60) return 'il y a $secondes s';
    if (secondes < 3600) return 'il y a ${secondes ~/ 60} min';
    if (secondes < 86400) return 'il y a ${secondes ~/ 3600} h';
    return 'il y a ${secondes ~/ 86400} j';
  }

  Future<void> scannerArticle() async {
    if (!await _autoriserAction() || !mounted || !receptionOuverte) return;
    setState(() {
      _controleurRechercheReception.clear();
      _scannerReceptionVisible = true;
      _presenceReception?.definirScan(true);
    });
  }

  Future<void> _rechercherArticleParPhoto() async {
    if (_recherchePhotoEnCours || !receptionOuverte) return;
    setState(() => _recherchePhotoEnCours = true);
    try {
      if (!await _autoriserAction() || !mounted || !receptionOuverte) return;
      final codes = lignes
          .where((ligne) => ligne['receptionnable'] == true)
          .map((ligne) => ligne['code']?.toString())
          .toSet();
      final catalogue = Donnees.produits
          .where((produit) => codes.contains(produit.code))
          .toList();
      if (catalogue.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Aucun article réceptionnable à rechercher par photo.',
            ),
          ),
        );
        return;
      }
      final produit = widget.rechercherParPhoto != null
          ? await widget.rechercherParPhoto!(context, catalogue)
          : await rechercherArticleParPhoto(
              context,
              catalogue,
              role: widget.role,
              catalogueRestreint: true,
            );
      if (!mounted || produit == null) return;
      if (!await _autoriserAction() || !mounted || !receptionOuverte) return;
      _controleurRechercheReception.text = produit.code;
    } finally {
      if (mounted) setState(() => _recherchePhotoEnCours = false);
    }
  }

  Future<void> _recevoirCodeSaisi() async {
    final code = _controleurRechercheReception.text.trim();
    if (scanEnCours || _recherchePhotoEnCours) return;
    if (code.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Saisissez un code-barres à réceptionner.'),
        ),
      );
      return;
    }
    await receptionner(code);
  }

  bool _appliquerReception(
    Map<String, dynamic> resultat, {
    bool animer = true,
  }) {
    _generationLignes++;
    final index = lignes.indexWhere(
      (ligne) => resultat['ligne_id'] != null
          ? ligne['id'].toString() == resultat['ligne_id'].toString()
          : ligne['code'].toString() == resultat['code'].toString(),
    );
    if (index >= 0) {
      lignes[index] = {...lignes[index], 'qte_recue': resultat['qte_recue']};
    }
    var articleEnCatalogue = false;
    for (final produit in Donnees.produits) {
      if (produit.code == resultat['code'].toString()) {
        produit.stock = (resultat['stock'] as num).toInt();
        articleEnCatalogue = true;
        break;
      }
    }
    setState(() {
      if (resultat['statut'] == 'RECUE') {
        _generationCommande++;
        _commande['statut'] = 'RECUE';
        _modeReception = false;
        _scannerReceptionVisible = false;
        _presenceReception?.definirScan(false);
        _controleurRechercheReception.clear();
      }
      _ligneAnimee = index >= 0 ? lignes[index]['id'].toString() : null;
      _lignesAnimees = !animer || _ligneAnimee == null ? {} : {_ligneAnimee!};
      _reordonnerLigneLocale = animer;
      if (animer && index >= 0) _rendreLigneVisibleDansFiltres(lignes[index]);
    });
    if (_scannerReceptionVisible) {
      _controleurRechercheReception.clear();
    }
    if (animer && _ligneAnimee != null) _faireDefilerVersLigne(_ligneAnimee!);
    unawaited(chargerLignes());
    if (animer && index >= 0) _animationScan.forward(from: 0);
    return articleEnCatalogue;
  }

  Future<void> _annulerReception(Map<String, dynamic> ligne) async {
    if (scanEnCours || !receptionOuverte) return;
    setState(() => scanEnCours = true);
    try {
      if (!await _autoriserAction() || !mounted || !receptionOuverte) return;
      final resultat = await Supa.annulerReceptionLigneFournisseur(
        commandeId,
        ligne['id'].toString(),
      );
      if (!mounted) return;
      final articleEnCatalogue = _appliquerReception(resultat, animer: false);
      var message = 'Une unité de ${resultat['produit']} a été annulée.';
      if (!articleEnCatalogue) {
        try {
          final produits = await Supa.getArticles();
          if (mounted) setState(() => Donnees.produits = produits);
        } catch (error) {
          message +=
              '\nAnnulation enregistrée, mais le catalogue n’a pas pu '
              'être rechargé : ${texteErreur(error)}';
        }
      }
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (error) {
      if (mounted) {
        await chargerLignes();
        if (mounted) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(
                content: Text(
                  'Annulation de la réception impossible : ${texteErreur(error)}',
                ),
              ),
            );
        }
      }
    } finally {
      if (mounted) setState(() => scanEnCours = false);
    }
  }

  Future<ResultatScanCaisse> receptionner(
    String code, {
    bool afficherMessage = true,
    String? ligneIdCible,
  }) async {
    if (scanEnCours) {
      return const ResultatScanCaisse(
        'Une réception est déjà en cours.',
        alerte: true,
      );
    }
    if (!receptionOuverte) {
      return const ResultatScanCaisse(
        'Réception non autorisée ou paiement non confirmé.',
        alerte: true,
      );
    }
    setState(() => scanEnCours = true);
    try {
      if (!await _autoriserAction() || !mounted || !receptionOuverte) {
        return const ResultatScanCaisse(
          'Réception non autorisée ou paiement non confirmé.',
          alerte: true,
        );
      }
      final candidates = lignes.where((ligne) {
        return ligne['code']?.toString() == code.trim() &&
            (ligneIdCible == null || ligne['id'].toString() == ligneIdCible) &&
            ligne['receptionnable'] == true &&
            (ligne['qte_recue'] as num) < (ligne['qte_commandee'] as num);
      }).toList();
      if (candidates.isEmpty) {
        final introuvable = !lignes.any(
          (ligne) => ligne['code']?.toString() == code.trim(),
        );
        final message = introuvable
            ? 'Article introuvable dans ce bon : $code.'
            : 'Aucune ligne payée et livrée disponible pour ce code.';
        if (afficherMessage) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(message)));
        }
        return ResultatScanCaisse(
          message,
          alerte: true,
          introuvable: introuvable,
        );
      }
      String? ligneId = ligneIdCible;
      if (candidates.length > 1) {
        ligneId = await choisirLigneScannee(
          context,
          lignes: candidates,
          champPhoto: 'photo_commande_url',
          champTraite: 'qte_recue',
          champQuantite: 'qte_commandee',
          photoParDefaut: Donnees.produits
              .where((produit) => produit.code == code.trim())
              .firstOrNull
              ?.imageUrl,
        );
        if (ligneId == null || !mounted) {
          return const ResultatScanCaisse(
            'Sélection annulée.',
            emettreSignal: false,
          );
        }
        if (!receptionOuverte ||
            !await _autoriserAction() ||
            !mounted ||
            !receptionOuverte) {
          return const ResultatScanCaisse(
            'Réception non autorisée ou paiement non confirmé.',
            alerte: true,
          );
        }
      }
      final resultat = await Supa.receptionnerLigneCommande(
        commandeId,
        code,
        ligneId: ligneId,
      );
      if (!mounted) return const ResultatScanCaisse('');
      final articleEnCatalogue = _appliquerReception(resultat);
      var message =
          '${resultat['produit']} (${resultat['code']}) : '
          '${resultat['qte_recue']}/${resultat['qte_commandee']} reçu(s)';
      if (!articleEnCatalogue) {
        try {
          final produits = await Supa.getArticles();
          if (mounted) setState(() => Donnees.produits = produits);
        } catch (error) {
          message +=
              '\nRéception enregistrée, mais le catalogue n’a pas pu '
              'être rechargé : ${texteErreur(error)}';
        }
      }
      if (mounted && afficherMessage) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(message), backgroundColor: vertC),
          );
      }
      return ResultatScanCaisse(message, succes: true);
    } catch (error) {
      final message =
          'Réception impossible pour le code $code : '
          '${texteErreur(error)}';
      if (mounted) {
        await chargerLignes();
        if (mounted && afficherMessage) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(SnackBar(content: Text(message)));
        }
      }
      return ResultatScanCaisse(message, alerte: true);
    } finally {
      if (mounted) setState(() => scanEnCours = false);
    }
  }

  Future<void> terminerReception() async {
    if (!await _autoriserAction()) return;
    final ecarts = lignes.where((ligne) {
      final recu = (ligne['qte_recue'] as num).toInt();
      final commande = (ligne['qte_commandee'] as num).toInt();
      return recu < commande;
    }).toList();
    if (!lignes.any((ligne) => (ligne['qte_recue'] as num).toInt() > 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Scanne au moins un article reçu.')),
      );
      return;
    }
    var accepterEcart = false;
    if (ecarts.isNotEmpty) {
      final confirmer = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Écarts de réception'),
          content: Text(
            ecarts
                .map(
                  (ligne) =>
                      '${ligne['produit']} : ${ligne['qte_recue']}/'
                      '${ligne['qte_commandee']}',
                )
                .join('\n'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('CONTINUER À SCANNER'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('VALIDER LES ÉCARTS'),
            ),
          ],
        ),
      );
      if (confirmer != true || !mounted) return;
      accepterEcart = true;
    }

    setState(() => scanEnCours = true);
    try {
      await Supa.terminerReceptionCommande(
        commandeId,
        accepterEcart: accepterEcart,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Réception terminée, stock validé.')),
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de terminer la réception : ${texteErreur(error)}',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => scanEnCours = false);
    }
  }

  Future<void> _choisirExport() async {
    final format = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.picture_as_pdf),
              title: const Text('Exporter en PDF'),
              onTap: () => Navigator.pop(context, 'pdf'),
            ),
            ListTile(
              leading: const Icon(Icons.table_view),
              title: const Text('Exporter en Excel'),
              onTap: () => Navigator.pop(context, 'excel'),
            ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (format == 'pdf') await widget.exporterPdf?.call();
    if (format == 'excel') await widget.exporterExcel?.call();
  }

  Future<void> _partagerLien() async {
    try {
      final lien = lienPartage(TypeLienPartage.bonFournisseur, commandeId);
      await SharePlus.instance.share(
        ShareParams(
          title: 'Bon de commande ${_commande['reference']}',
          text: lien.toString(),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible de partager le bon : ${texteErreur(error)}',
          ),
        ),
      );
    }
  }

  Future<void> _marquerCommandeLivree() async {
    final action = widget.marquerLivre;
    if (action == null || _actionLivraisonEnCours) return;
    setState(() => _actionLivraisonEnCours = true);
    try {
      if (await action(_commande) && mounted) {
        setState(() => _actionsLivraisonTerminees = true);
      }
    } finally {
      if (mounted) setState(() => _actionLivraisonEnCours = false);
    }
  }

  Future<void> _repousserCommande() async {
    final action = widget.repousserLivraison;
    if (action == null || _actionLivraisonEnCours) return;
    setState(() => _actionLivraisonEnCours = true);
    try {
      final date = await action(_commande);
      if (date != null && mounted) {
        setState(() => _commande['date_prevue'] = date.toIso8601String());
      }
    } finally {
      if (mounted) setState(() => _actionLivraisonEnCours = false);
    }
  }

  Widget _recapitulatifReception() {
    final total = lignes.fold<int>(
      0,
      (somme, ligne) => somme + (ligne['qte_commandee'] as num).toInt(),
    );
    final recu = lignes.fold<int>(
      0,
      (somme, ligne) => somme + _quantiteRecueAffichee(ligne),
    );
    final pointees = lignes
        .where((ligne) => _quantiteRecueAffichee(ligne) > 0)
        .length;
    final date = DateTime.tryParse(_commande['date_prevue']?.toString() ?? '');
    const mois = [
      'janv.',
      'févr.',
      'mars',
      'avr.',
      'mai',
      'juin',
      'juil.',
      'août',
      'sept.',
      'oct.',
      'nov.',
      'déc.',
    ];
    final livraison = date == null
        ? 'Non définie'
        : '${date.day} ${mois[date.month - 1]} ${date.year}';
    final statut = _commande['statut']?.toString() ?? 'INDISPONIBLE';
    final statutRecue = statut == 'RECUE';
    final progression = total == 0 ? 0.0 : (recu / total).clamp(0.0, 1.0);
    return Card(
      color: Colors.white,
      elevation: 1,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFFE2E8F0)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                LigneCopiable(
                  valeur: _commande['reference']?.toString(),
                  libelle: 'la référence',
                  enfant: Text(
                    'Réception ${_commande['reference']}',
                    style: const TextStyle(
                      fontWeight: FontWeight.w900,
                      fontSize: 18,
                    ),
                  ),
                ),
                Chip(
                  label: Text(
                    statutRecue ? 'REÇUE' : statut.replaceAll('_', ' '),
                  ),
                  backgroundColor: statutRecue
                      ? _couleurReception
                      : Colors.amber.shade100,
                  labelStyle: TextStyle(
                    color: statutRecue ? Colors.white : Colors.amber.shade900,
                    fontWeight: FontWeight.w700,
                  ),
                  visualDensity: VisualDensity.compact,
                ),
                Text('Livraison prévue : $livraison'),
              ],
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, contraintes) {
                final resume = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 20,
                      runSpacing: 8,
                      children: [
                        Text(
                          'TOTAL D’ARTICLES : ${_commande['nombre_articles'] ?? lignes.length} Articles',
                          style: const TextStyle(fontWeight: FontWeight.w800),
                        ),
                        Text('Reçu : $recu / $total'),
                        Text('Articles pointés : $pointees / ${lignes.length}'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: progression,
                        minHeight: 7,
                        color: _couleurReception,
                        backgroundColor: Colors.grey.shade200,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Progression globale : ${(progression * 100).round()}%',
                      style: TextStyle(color: _couleurReception, fontSize: 12),
                    ),
                  ],
                );
                final actions = Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (_bonPretPourReception(_commande) &&
                        [
                          'EN_ATTENTE',
                          'PARTIELLE',
                        ].contains(_commande['statut']))
                      const Chip(
                        avatar: Icon(
                          Icons.check_circle_outline,
                          size: 16,
                          color: Colors.white,
                        ),
                        label: Text('PRÊT POUR RÉCEPTION'),
                        backgroundColor: Color(0xFF1E293B),
                        labelStyle: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    if (!widget.lectureSeule &&
                        (widget.role == 'PROPRIETAIRE' ||
                            (widget.role == 'GESTIONNAIRE' &&
                                _autorisationReception)))
                      OutlinedButton.icon(
                        onPressed: scanEnCours ? null : _imprimerFiche,
                        icon: const Icon(Icons.print),
                        label: const Text('IMPRIMER LA FICHE CODES-BARRES'),
                      ),
                  ],
                );
                if (contraintes.maxWidth < 850) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [resume, const SizedBox(height: 8), actions],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: resume),
                    const SizedBox(width: 20),
                    actions,
                  ],
                );
              },
            ),
            if (widget.role == 'PROPRIETAIRE') ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  Chip(
                    label: Text(
                      'Achat total : ${_commande['total_devise'] ?? '—'} ${_deviseBon(_commande)}',
                    ),
                  ),
                  Chip(
                    label: Text(
                      'Fournisseur : ${widget.nomFournisseur ?? 'indisponible'}',
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final compactToolbar = MediaQuery.sizeOf(context).width < 600;
    final modeReception = receptionOuverte && _modeReception;
    final scannerOuvert = modeReception && _scannerReceptionVisible;
    final lignesFiltrees = lignes.where((ligne) {
      final recu = _quantiteRecueAffichee(ligne);
      final commande = (ligne['qte_commandee'] as num?)?.toInt() ?? 0;
      return switch (_filtreReception) {
        'COMPLETS' => recu >= commande,
        'EN_ATTENTE' => recu < commande,
        _ => true,
      };
    }).toList();
    final lignesCompletes = lignes.where((ligne) {
      final commande = (ligne['qte_commandee'] as num?)?.toInt() ?? 0;
      return _quantiteRecueAffichee(ligne) >= commande;
    }).length;
    final lignesAffichees = lignesFiltrees;
    if (modeReception) {
      final ordreInitial = {
        for (var i = 0; i < lignesAffichees.length; i++) lignesAffichees[i]: i,
      };
      lignesAffichees.sort((a, b) {
        if (identical(a, b)) return 0;
        if (_reordonnerLigneLocale && _ligneAnimee != null) {
          if (a['id'].toString() == _ligneAnimee) return -1;
          if (b['id'].toString() == _ligneAnimee) return 1;
        }
        final dateA = DateTime.tryParse(a['dernier_scan_le']?.toString() ?? '');
        final dateB = DateTime.tryParse(b['dernier_scan_le']?.toString() ?? '');
        if (dateA != null && dateB != null) {
          final comparaison = dateB.compareTo(dateA);
          if (comparaison != 0) return comparaison;
        } else if (dateA != null) {
          return -1;
        } else if (dateB != null) {
          return 1;
        }
        return ordreInitial[a]!.compareTo(ordreInitial[b]!);
      });
    }
    final occupe = scanEnCours || _recherchePhotoEnCours;
    Widget actionBarre(
      String tooltip,
      IconData icone,
      VoidCallback? action, {
      Widget? visuel,
      String? libelle,
    }) {
      final image = visuel ?? Icon(icone, size: 20);
      if (libelle != null) {
        return Semantics(
          label: tooltip,
          button: true,
          enabled: action != null,
          onTap: action,
          child: ExcludeSemantics(
            child: Tooltip(
              message: tooltip,
              child: TextButton.icon(
                onPressed: action,
                icon: image,
                label: Text(libelle, style: const TextStyle(fontSize: 10)),
                style: TextButton.styleFrom(
                  minimumSize: const Size(36, 48),
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  visualDensity: VisualDensity.compact,
                ),
              ),
            ),
          ),
        );
      }
      return IconButton(
        tooltip: tooltip,
        onPressed: action,
        icon: image,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 36, minHeight: 48),
      );
    }

    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        title: compactToolbar
            ? const Text(
                'BON DE RÉCEPTION',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
              )
            : const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'BON DE RÉCEPTION',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                  ),
                  Text(
                    'Pointage de réception',
                    style: TextStyle(fontSize: 12, color: Colors.black54),
                  ),
                ],
              ),
        backgroundColor: Colors.white,
        foregroundColor: bleuNuit,
        actions: [
          ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: math.max(0, MediaQuery.sizeOf(context).width - 72),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_collaborationVisible &&
                      [
                        'PROPRIETAIRE',
                        'GESTIONNAIRE',
                      ].contains(widget.role)) ...[
                    if (_presenceReception != null)
                      AvatarsReception(presence: _presenceReception!),
                  ],
                  if (widget.marquerLivre != null &&
                      !_actionsLivraisonTerminees)
                    Tooltip(
                      message: 'Marquer comme livrée',
                      child: TextButton.icon(
                        onPressed: _actionLivraisonEnCours
                            ? null
                            : _marquerCommandeLivree,
                        icon: const Icon(
                          Icons.local_shipping_outlined,
                          size: 18,
                        ),
                        label: const Text('Livrer'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                  if (widget.repousserLivraison != null &&
                      !_actionsLivraisonTerminees)
                    Tooltip(
                      message: 'Repousser la livraison',
                      child: TextButton.icon(
                        onPressed: _actionLivraisonEnCours
                            ? null
                            : _repousserCommande,
                        icon: const Icon(Icons.event_repeat, size: 18),
                        label: const Text('Reporter'),
                        style: TextButton.styleFrom(
                          minimumSize: const Size(0, 48),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                    ),
                  IconButton(
                    tooltip: 'Partager le bon de commande',
                    icon: const Icon(Icons.share),
                    onPressed: _partagerLien,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      body: chargement
          ? const Center(child: CircularProgressIndicator())
          : erreur != null
          ? Center(
              child: Text(
                'Impossible de charger les lignes : ${texteErreur(erreur)}',
              ),
            )
          : Column(
              children: [
                if (scannerOuvert)
                  Material(
                    color: Colors.white,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 4,
                      ),
                      child: Row(
                        children: [
                          if (_presenceReception != null)
                            AvatarsReception(presence: _presenceReception!),
                          Expanded(
                            child: Text(
                              '${lignes.where((l) => _quantiteRecueAffichee(l) >= ((l['qte_commandee'] as num?)?.toInt() ?? 0)).length}/${lignes.length} complets',
                              textAlign: TextAlign.end,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (scannerOuvert)
                  SizedBox(
                    height: 220,
                    child: ScannerPage(
                      traiterCode: (code) =>
                          receptionner(code, afficherMessage: false),
                      clavierPhysique: true,
                      fileScansClavier: true,
                      cadrageCentral: true,
                      integre: true,
                      delaiEntreScans: const Duration(seconds: 5),
                      fermer: () => setState(() {
                        _scannerReceptionVisible = false;
                        _presenceReception?.definirScan(false);
                      }),
                    ),
                  ),
                Expanded(
                  child: ListView(
                    controller: _defilementReception,
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (!scannerOuvert) ...[
                        _recapitulatifReception(),
                        if (_commande['bon_principal_id'] != null)
                          _BadgePaiementSousBon(bon: _commande),
                        if (_erreurSynchronisation != null)
                          Text(
                            'Synchronisation en temps réel indisponible : '
                            '$_erreurSynchronisation',
                            style: const TextStyle(color: Colors.red),
                          ),
                        if (!widget.lectureSeule &&
                            widget.role == 'GESTIONNAIRE' &&
                            !_autorisationReception)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              _erreurAutorisation == null
                                  ? 'Réception non autorisée.'
                                  : 'Autorisation indisponible : $_erreurAutorisation',
                            ),
                          ),
                        if (_commande['bon_principal_id'] == null &&
                            widget.sousBons.isNotEmpty) ...[
                          const SizedBox(height: 12),
                          Text(
                            'SOUS-BONS ASSOCIÉS (${widget.sousBons.length})',
                            style: const TextStyle(fontWeight: FontWeight.w900),
                          ),
                          for (final sousBon in widget.sousBons)
                            Card(
                              child: ListTile(
                                onTap: widget.ouvrirSousBon == null
                                    ? null
                                    : () => _ouvrirSousBon(sousBon),
                                title: Text(
                                  sousBon['reference']?.toString() ??
                                      'Sous-bon',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Articles : ${sousBon['nombre_articles'] ?? '—'}'
                                      '${widget.role == 'PROPRIETAIRE' && sousBon['total_devise'] != null ? ' · Total : ${sousBon['total_devise']} ${_deviseBon(sousBon)}' : ''}',
                                    ),
                                    if (!_bonPayePourReception(sousBon) &&
                                        sousBon['statut_paiement'] != 'PAYE')
                                      _BadgePaiementSousBon(bon: sousBon),
                                  ],
                                ),
                                trailing:
                                    _bonPayePourReception(sousBon) ||
                                        sousBon['statut_paiement'] == 'PAYE'
                                    ? _BadgePaiementSousBon(bon: sousBon)
                                    : Icon(
                                        Icons.more_horiz,
                                        color: Colors.amber.shade700,
                                      ),
                              ),
                            ),
                        ],
                      ],
                      Card(
                        color: Colors.white,
                        elevation: 1,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                          side: const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 12,
                                runSpacing: 8,
                                children: [
                                  const Text(
                                    'POINTAGE DE LA RÉCEPTION',
                                    style: TextStyle(
                                      fontWeight: FontWeight.w900,
                                    ),
                                  ),
                                  Wrap(
                                    spacing: 8,
                                    children: [
                                      for (final filtre in [
                                        ('TOUS', 'Tous', lignes.length),
                                        (
                                          'EN_ATTENTE',
                                          'À recevoir',
                                          lignes.length - lignesCompletes,
                                        ),
                                        (
                                          'COMPLETS',
                                          'Complets',
                                          lignesCompletes,
                                        ),
                                      ])
                                        ChoiceChip(
                                          label: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(filtre.$2),
                                              Text(' (${filtre.$3})'),
                                            ],
                                          ),
                                          selected:
                                              _filtreReception == filtre.$1,
                                          selectedColor: const Color(
                                            0xFF1E293B,
                                          ),
                                          labelStyle: TextStyle(
                                            color: _filtreReception == filtre.$1
                                                ? Colors.white
                                                : const Color(0xFF334155),
                                          ),
                                          onSelected: (_) => setState(
                                            () => _filtreReception = filtre.$1,
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              _ListeArticlesFamille<Map<String, dynamic>>(
                                articles: lignesAffichees,
                                texteRecherche: (ligne) =>
                                    '${ligne['produit']} ${ligne['code']}',
                                sousBons: widget.sousBons,
                                ouvrirSousBon: widget.ouvrirSousBon,
                                controleurRecherche:
                                    _controleurRechercheReception,
                                libelleRecherche: modeReception
                                    ? 'Réception · code-barres'
                                    : 'Rechercher un article ou un code-barres',
                                iconeRecherche: modeReception
                                    ? Icons.inventory_2_outlined
                                    : Icons.search,
                                aideRecherche: modeReception
                                    ? 'Mode réception : un scan enregistre une unité.'
                                    : null,
                                scannerRecherche: !modeReception && !occupe,
                                actionsRecherche: [
                                  if (modeReception) ...[
                                    actionBarre(
                                      'Réceptionner le code saisi',
                                      Icons.check_circle_outline,
                                      occupe ? null : _recevoirCodeSaisi,
                                    ),
                                    actionBarre(
                                      'Rechercher par photo',
                                      Icons.photo_camera_outlined,
                                      occupe
                                          ? null
                                          : _rechercherArticleParPhoto,
                                    ),
                                    if (scannerCodeBarresDisponible &&
                                        !scannerOuvert)
                                      actionBarre(
                                        'Scanner pour réceptionner',
                                        Icons.qr_code_scanner,
                                        occupe ? null : scannerArticle,
                                      ),
                                    actionBarre(
                                      'Revenir à la recherche',
                                      Icons.search,
                                      occupe
                                          ? null
                                          : () => setState(() {
                                              _modeReception = false;
                                              _scannerReceptionVisible = false;
                                              _presenceReception?.definirScan(
                                                false,
                                              );
                                            }),
                                    ),
                                  ],
                                ],
                                actionsApresScanner: [
                                  if (receptionOuverte && !modeReception)
                                    actionBarre(
                                      'Passer en mode réception',
                                      Icons.inventory_2_outlined,
                                      occupe
                                          ? null
                                          : () => setState(
                                              () => _modeReception = true,
                                            ),
                                      libelle: 'Réception',
                                      visuel: CustomPaint(
                                        key: const ValueKey(
                                          'icone-mode-reception',
                                        ),
                                        size: const Size(22, 22),
                                        painter: _DessinReception(
                                          actif: !occupe,
                                        ),
                                      ),
                                    ),
                                ],
                                construire: (context, ligne) => AnimatedBuilder(
                                  key: ligne['id'] == null
                                      ? null
                                      : _clesLignesReception.putIfAbsent(
                                          ligne['id'].toString(),
                                          GlobalKey.new,
                                        ),
                                  animation: _animationScan,
                                  builder: (context, child) {
                                    final actif =
                                        _lignesAnimees.contains(
                                          ligne['id'].toString(),
                                        ) &&
                                        _animationScan.value < 1;
                                    final progression = _animationScan.value;
                                    final deplacement = actif
                                        ? 6 *
                                              math.sin(
                                                progression * 8 * math.pi,
                                              ) *
                                              (1 - progression)
                                        : 0.0;
                                    final intensite = actif
                                        ? (1 -
                                                  math.cos(
                                                    progression * 4 * math.pi,
                                                  )) /
                                              2
                                        : 0.0;
                                    return Transform.translate(
                                      offset: Offset(deplacement, 0),
                                      child: Card(
                                        color: actif
                                            ? Color.lerp(
                                                const Color(0xFFFAFCF9),
                                                widget.role == 'PROPRIETAIRE'
                                                    ? const Color(0xFFDBEAFE)
                                                    : const Color(0xFFC8E6C9),
                                                intensite,
                                              )
                                            : Colors.white,
                                        margin: EdgeInsets.zero,
                                        elevation: 0,
                                        shape: RoundedRectangleBorder(
                                          borderRadius: BorderRadius.circular(
                                            0,
                                          ),
                                          side: const BorderSide(
                                            color: Color(0xFFE2E8F0),
                                          ),
                                        ),
                                        child: child,
                                      ),
                                    );
                                  },
                                  child: Builder(
                                    builder: (context) {
                                      final produit = Donnees.produits
                                          .where(
                                            (produit) =>
                                                produit.code == ligne['code'],
                                          )
                                          .firstOrNull;
                                      final commande =
                                          (ligne['qte_commandee'] as num)
                                              .toInt();
                                      final recu = _quantiteRecueAffichee(
                                        ligne,
                                      );
                                      final details = Row(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          ArticleImage(
                                            chemin:
                                                ligne['photo_commande_url']
                                                    ?.toString() ??
                                                produit?.imageUrl,
                                            code: ligne['code']?.toString(),
                                            conserverPhotoHistorique:
                                                ligne['photo_commande_url'] !=
                                                null,
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  ligne['produit'].toString(),
                                                  style: const TextStyle(
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                                LigneCopiable(
                                                  valeur: ligne['code']
                                                      ?.toString(),
                                                  libelle: 'le code-barres',
                                                  enfant: Text(
                                                    'Code : ${ligne['code']}',
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                                Text('Quantité : $commande'),
                                                if (produit != null) ...[
                                                  Text(
                                                    'Stock actuel : ${produit.stock}',
                                                  ),
                                                  if (widget.role
                                                      .toUpperCase()
                                                      .startsWith('PROPRI'))
                                                    Text(
                                                      'Achat : ${prixAchatAffiche(produit)}',
                                                    ),
                                                  Text(
                                                    'Vente : ${produit.prixVente} FCFA',
                                                  ),
                                                ],
                                              ],
                                            ),
                                          ),
                                        ],
                                      );
                                      final progression = Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Wrap(
                                            spacing: 12,
                                            children: [
                                              Text(
                                                'Reçu : $recu / $commande',
                                                style: const TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                              Text(
                                                'Restant : ${commande - recu}',
                                              ),
                                            ],
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 3,
                                            ),
                                            decoration: BoxDecoration(
                                              color: recu >= commande
                                                  ? widget.role ==
                                                            'PROPRIETAIRE'
                                                        ? const Color(
                                                            0xFFEFF6FF,
                                                          )
                                                        : const Color(
                                                            0xFFDCFCE7,
                                                          )
                                                  : const Color(0xFFFEF3C7),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                            ),
                                            child: Text(
                                              recu >= commande
                                                  ? '✓ Vérifié / Complet'
                                                  : recu > 0
                                                  ? 'Réception partielle'
                                                  : 'À recevoir',
                                              style: TextStyle(
                                                color: recu >= commande
                                                    ? widget.role ==
                                                              'PROPRIETAIRE'
                                                          ? const Color(
                                                              0xFF1D4ED8,
                                                            )
                                                          : const Color(
                                                              0xFF15803D,
                                                            )
                                                    : const Color(0xFF92400E),
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                          ),
                                          SizedBox(
                                            height: 16,
                                            child:
                                                ligne['dernier_scan_le'] == null
                                                ? null
                                                : Text(
                                                    'Dernier scan : ${ligne['dernier_scan_initiales'] ?? '—'} · '
                                                    '${_dateDernierScan(ligne['dernier_scan_le'])}',
                                                    style: const TextStyle(
                                                      fontSize: 11,
                                                      color: Colors.black54,
                                                    ),
                                                  ),
                                          ),
                                          const SizedBox(height: 8),
                                          Row(
                                            children: [
                                              Expanded(
                                                child: ClipRRect(
                                                  borderRadius:
                                                      BorderRadius.circular(6),
                                                  child:
                                                      LinearProgressIndicator(
                                                        value: commande == 0
                                                            ? 0
                                                            : (recu / commande)
                                                                  .clamp(
                                                                    0.0,
                                                                    1.0,
                                                                  ),
                                                        minHeight: 6,
                                                        color:
                                                            _couleurReception,
                                                        backgroundColor: Colors
                                                            .grey
                                                            .shade200,
                                                      ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              Text(
                                                '${commande == 0 ? 0 : (100 * recu / commande).clamp(0, 100).round()}%',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ],
                                      );
                                      final indicateurs = Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (ligne['est_payee'] == true ||
                                              _bonPayePourReception(_commande))
                                            Tooltip(
                                              message: 'Article payé',
                                              child: Icon(
                                                Icons.check_circle,
                                                color: _couleurReception,
                                              ),
                                            ),
                                          const SizedBox(width: 8),
                                          if (receptionOuverte &&
                                              ligne['receptionnable'] == true)
                                            Container(
                                              decoration: BoxDecoration(
                                                border: Border.all(
                                                  color: const Color(
                                                    0xFFCBD5E1,
                                                  ),
                                                ),
                                                borderRadius:
                                                    BorderRadius.circular(8),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  if (recu > 0)
                                                    IconButton(
                                                      tooltip:
                                                          'Annuler une unité réceptionnée',
                                                      onPressed:
                                                          scanEnCours ||
                                                              _recherchePhotoEnCours
                                                          ? null
                                                          : () =>
                                                                _annulerReception(
                                                                  ligne,
                                                                ),
                                                      constraints:
                                                          const BoxConstraints(
                                                            minWidth: 36,
                                                            minHeight: 48,
                                                          ),
                                                      padding: EdgeInsets.zero,
                                                      icon: const Icon(
                                                        Icons
                                                            .remove_circle_outline,
                                                      ),
                                                    ),
                                                  Text('$recu'),
                                                  if (recu < commande)
                                                    IconButton(
                                                      tooltip:
                                                          'Réceptionner cet article',
                                                      onPressed:
                                                          scanEnCours ||
                                                              _recherchePhotoEnCours
                                                          ? null
                                                          : () => receptionner(
                                                              ligne['code']
                                                                  .toString(),
                                                              ligneIdCible:
                                                                  ligne['id']
                                                                      .toString(),
                                                            ),
                                                      constraints:
                                                          const BoxConstraints(
                                                            minWidth: 36,
                                                            minHeight: 48,
                                                          ),
                                                      padding: EdgeInsets.zero,
                                                      icon: const Icon(
                                                        Icons
                                                            .add_circle_outline,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          Tooltip(
                                            message: recu == commande
                                                ? 'Réception complète'
                                                : 'Réception en attente',
                                            child: Icon(
                                              Icons.info_outline,
                                              color: const Color(0xFF64748B),
                                            ),
                                          ),
                                        ],
                                      );
                                      return Padding(
                                        padding: const EdgeInsets.all(14),
                                        child: LayoutBuilder(
                                          builder: (context, contraintes) {
                                            if (contraintes.maxWidth < 620) {
                                              return Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.stretch,
                                                children: [
                                                  details,
                                                  const SizedBox(height: 12),
                                                  progression,
                                                  Align(
                                                    alignment:
                                                        Alignment.centerRight,
                                                    child: indicateurs,
                                                  ),
                                                ],
                                              );
                                            }
                                            return Row(
                                              children: [
                                                Expanded(
                                                  flex: 5,
                                                  child: details,
                                                ),
                                                const SizedBox(width: 20),
                                                Expanded(
                                                  flex: 3,
                                                  child: progression,
                                                ),
                                                const SizedBox(width: 20),
                                                indicateurs,
                                              ],
                                            );
                                          },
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
                      if (widget.consultation && widget.role == 'PROPRIETAIRE')
                        _JustificatifsBon(commandeId: commandeId),
                      if (widget.consultation &&
                          widget.role == 'PROPRIETAIRE' &&
                          _commande['bon_principal_id'] == null &&
                          (widget.sousBons.isNotEmpty ||
                              _bonPayePourReception(_commande) ||
                              _commande['statut_paiement'] == 'PARTIEL'))
                        _HistoriqueReglements(
                          bonId: commandeId,
                          paiementDirectSansSousBon:
                              widget.sousBons.isEmpty &&
                              _bonPayePourReception(_commande),
                          lectureSeule: true,
                          ouvrirCible: widget.ouvrirCibleReglement!,
                        ),
                      if (receptionOuverte)
                        FilledButton(
                          onPressed:
                              scanEnCours ||
                                  lignes.isEmpty ||
                                  lignes.any(
                                    (ligne) => ligne['receptionnable'] != true,
                                  )
                              ? null
                              : terminerReception,
                          style: FilledButton.styleFrom(
                            backgroundColor: widget.role == 'PROPRIETAIRE'
                                ? const Color(0xFFB91C1C)
                                : const Color(0xFF15803D),
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(vertical: 14),
                          ),
                          child: const Text('TERMINER LA RÉCEPTION'),
                        ),
                      if (widget.consultation &&
                          widget.role == 'PROPRIETAIRE' &&
                          widget.exporterPdf != null &&
                          widget.exporterExcel != null)
                        OutlinedButton.icon(
                          onPressed: _choisirExport,
                          icon: const Icon(Icons.download_outlined),
                          label: const Text('EXPORTER PDF OU EXCEL'),
                        ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _HistoriqueReglements extends StatefulWidget {
  const _HistoriqueReglements({
    required this.bonId,
    required this.ouvrirCible,
    this.rembourser,
    this.retourner,
    this.lectureSeule = false,
    this.apresAction,
    this.paiementDirectSansSousBon = false,
    this.retoursBloques = false,
  });

  final String bonId;
  final Future<void> Function(Map<String, dynamic>)? rembourser;
  final Future<void> Function(Map<String, dynamic>)? retourner;
  final bool lectureSeule;
  final Future<void> Function()? apresAction;
  final bool paiementDirectSansSousBon;
  final bool retoursBloques;
  final Future<void> Function(Map<String, dynamic>, Map<String, dynamic>?)
  ouvrirCible;

  @override
  State<_HistoriqueReglements> createState() => _HistoriqueReglementsState();
}

class _HistoriqueReglementsState extends State<_HistoriqueReglements> {
  late Future<List<Map<String, dynamic>>> _historique;
  String? _filtreReference;
  String? _filtreArticle;

  @override
  void initState() {
    super.initState();
    _historique = Supa.getReglementsFournisseur(widget.bonId);
  }

  void _actualiser() {
    setState(() {
      _historique = Supa.getReglementsFournisseur(widget.bonId);
    });
  }

  @override
  Widget build(
    BuildContext context,
  ) => FutureBuilder<List<Map<String, dynamic>>>(
    future: _historique,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Impossible de charger l’historique : '
              '${texteErreur(snapshot.error!)}',
            ),
            TextButton(onPressed: _actualiser, child: const Text('RÉESSAYER')),
          ],
        );
      }
      if (!snapshot.hasData) {
        return const Padding(
          padding: EdgeInsets.all(20),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      final historique = snapshot.data!;
      if (historique.isEmpty) return const SizedBox.shrink();
      final references = <String>{
        for (final reglement in historique)
          if (reglement['reference'] != null) reglement['reference'].toString(),
      }.toList()..sort();
      final articles = <String>{
        for (final reglement in historique)
          for (final ligne in (reglement['lignes'] as List? ?? const []))
            if (ligne is Map && ligne['code'] != null) ligne['code'].toString(),
      }.toList()..sort();
      final filtres = historique.where((reglement) {
        if (_filtreReference != null &&
            reglement['reference']?.toString() != _filtreReference) {
          return false;
        }
        if (_filtreArticle != null &&
            !(reglement['lignes'] as List? ?? const []).any(
              (ligne) =>
                  ligne is Map && ligne['code']?.toString() == _filtreArticle,
            )) {
          return false;
        }
        return true;
      }).toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(top: 18, bottom: 8),
            child: Text(
              'HISTORIQUE DES RÈGLEMENTS',
              style: TextStyle(fontWeight: FontWeight.w900),
            ),
          ),
          if (historique.isEmpty)
            const Text('Aucun règlement enregistré.')
          else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (references.length > 1)
                  DropdownButton<String?>(
                    key: const ValueKey('filtre-historique-reference'),
                    value: _filtreReference,
                    hint: const Text('Bon ou sous-bon'),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('Tous les bons'),
                      ),
                      for (final reference in references)
                        DropdownMenuItem(
                          value: reference,
                          child: Text(reference),
                        ),
                    ],
                    onChanged: (value) =>
                        setState(() => _filtreReference = value),
                  ),
                if (articles.isNotEmpty)
                  DropdownButton<String?>(
                    key: const ValueKey('filtre-historique-article'),
                    value: _filtreArticle,
                    hint: const Text('Article'),
                    items: [
                      const DropdownMenuItem(
                        value: null,
                        child: Text('Tous les articles'),
                      ),
                      for (final code in articles)
                        DropdownMenuItem(value: code, child: Text(code)),
                    ],
                    onChanged: (value) =>
                        setState(() => _filtreArticle = value),
                  ),
              ],
            ),
            if (filtres.isEmpty) const Text('Aucun règlement pour ce filtre.'),
            if (filtres.isNotEmpty)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: const [
                    DataColumn(label: Text('Réf. règlement')),
                    DataColumn(label: Text('Articles / sous-bon')),
                    DataColumn(label: Text('Qtés')),
                    DataColumn(label: Text('Montant')),
                    DataColumn(label: Text('Date')),
                    DataColumn(label: Text('Origine')),
                    DataColumn(label: Text('Statut')),
                    DataColumn(label: Text('Action')),
                  ],
                  rows: [
                    for (final reglement in filtres) _ligneTableau(reglement),
                  ],
                ),
              ),
          ],
        ],
      );
    },
  );

  DataRow _ligneTableau(Map<String, dynamic> reglement) {
    final paiementDirect = widget.paiementDirectSansSousBon;
    final lignes = (reglement['lignes'] as List? ?? const [])
        .whereType<Map>()
        .map((ligne) => Map<String, dynamic>.from(ligne))
        .toList();
    final peutRetourner =
        !paiementDirect &&
        !widget.retoursBloques &&
        lignes.any(
          (ligne) =>
              normaliserDecimal(
                ligne['montant_remboursable']?.toString() ?? '',
                positif: true,
              ) !=
              null,
        );
    final quantite = lignes.fold<int>(
      0,
      (total, ligne) => total + ((ligne['quantite'] as num?)?.toInt() ?? 0),
    );
    final origine = switch (reglement['origine']) {
      'INTERNE' => 'Interne · ${reglement['compte'] ?? 'compte inconnu'}',
      'EXTERNE' => 'Externe',
      _ => '—',
    };
    final statut = paiementDirect
        ? 'PAYÉ'
        : switch (reglement['statut'] ?? reglement['type']) {
            'PAIEMENT' => 'Enregistré',
            'REMBOURSEMENT' => 'Remboursement',
            'RETOUR_INTEGRAL' => 'Retourné intégralement',
            'HISTORIQUE' => 'Historique importé',
            final valeur => valeur.toString(),
          };
    final date = reglement['created_at']?.toString() ?? '—';
    final reference =
        reglement['reference_reglement']?.toString() ??
        reglement['id']?.toString() ??
        '—';
    final referenceCourte = reference.length > 12
        ? '${reference.substring(0, 8)}…'
        : reference;
    final sousBon = reglement['bon_principal_id'] != null;
    return DataRow(
      onSelectChanged: paiementDirect
          ? null
          : (selected) {
              if (selected == true) {
                unawaited(widget.ouvrirCible(reglement, null));
              }
            },
      cells: [
        DataCell(Tooltip(message: reference, child: Text(referenceCourte))),
        DataCell(
          paiementDirect
              ? const Text('')
              : sousBon
              ? TextButton(
                  onPressed: () =>
                      unawaited(widget.ouvrirCible(reglement, null)),
                  child: Text(reglement['reference']?.toString() ?? 'Sous-bon'),
                )
              : Wrap(
                  spacing: 4,
                  children: [
                    for (final ligne in lignes)
                      TextButton(
                        onPressed: () =>
                            unawaited(widget.ouvrirCible(reglement, ligne)),
                        child: Text(
                          '${ligne['code'] ?? 'Article'} × ${ligne['quantite'] ?? '—'}',
                        ),
                      ),
                  ],
                ),
        ),
        DataCell(
          Text(
            paiementDirect
                ? ''
                : quantite == 0
                ? '—'
                : '$quantite',
          ),
        ),
        DataCell(
          Text('${reglement['montant'] ?? '—'} ${reglement['devise'] ?? ''}'),
        ),
        DataCell(Text(date)),
        DataCell(Text(origine)),
        DataCell(Text(statut)),
        DataCell(
          paiementDirect
              ? const Text('')
              : peutRetourner &&
                    !widget.lectureSeule &&
                    widget.rembourser != null &&
                    widget.retourner != null
              ? PopupMenuButton<String>(
                  tooltip: 'Retourner ce règlement',
                  onSelected: (action) async {
                    if (action == 'partiel') {
                      await widget.rembourser!.call(reglement);
                    } else {
                      await widget.retourner!.call(reglement);
                    }
                    if (mounted) {
                      await widget.apresAction?.call();
                      _actualiser();
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'partiel',
                      child: Text('Remboursement partiel'),
                    ),
                    PopupMenuItem(
                      value: 'complet',
                      child: Text('Retour intégral'),
                    ),
                  ],
                  child: const Icon(Icons.undo),
                )
              : const Text('—'),
        ),
      ],
    );
  }
}

class _LigneCommande {
  _LigneCommande({
    required this.produit,
    required this.quantite,
    this.photoCommande,
  });
  String? photoCommande;

  final Produit produit;
  int quantite;
}

class _StatutCommande extends StatelessWidget {
  const _StatutCommande({required this.statut});

  final String statut;

  @override
  Widget build(BuildContext context) {
    final couleur = switch (statut) {
      'RECUE' => vertC,
      'PARTIELLE' => Colors.orange.shade800,
      'ANNULEE' => Colors.red,
      _ => bleuC,
    };
    return Chip(
      label: Text(statut == 'RECUE' ? 'REÇUE' : statut),
      labelStyle: const TextStyle(color: Colors.white, fontSize: 10),
      backgroundColor: couleur,
      side: BorderSide.none,
    );
  }
}
