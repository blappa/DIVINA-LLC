import 'package:flutter/material.dart';

import 'article_image.dart';
import 'commandes_vente.dart';
import 'messages_erreur.dart';
import 'supabase_service.dart';

class NotificationsDemandesPublicitairesPage extends StatefulWidget {
  const NotificationsDemandesPublicitairesPage({super.key, this.publiciteId});

  final String? publiciteId;

  @override
  State<NotificationsDemandesPublicitairesPage> createState() =>
      _NotificationsDemandesPublicitairesPageState();
}

class _NotificationsDemandesPublicitairesPageState
    extends State<NotificationsDemandesPublicitairesPage> {
  late Future<List<Map<String, dynamic>>> _notifications;
  bool _operation = false;

  @override
  void initState() {
    super.initState();
    _actualiser();
  }

  void _actualiser() {
    _notifications = Supa.listerNotificationsDemandesPublicitaires();
  }

  /// Marque la notification lue puis la renvoie à l'appelant, qui ouvre la
  /// publicité concernée.
  Future<void> _ouvrir(Map<String, dynamic> notification) async {
    setState(() => _operation = true);
    try {
      await Supa.lireNotificationDemandePublicitaire(
        notification['id'].toString(),
      );
      if (mounted) Navigator.of(context).pop(notification);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Notification indisponible : ${texteErreur(error)}'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _operation = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Notifications des demandes clients')),
    body: FutureBuilder<List<Map<String, dynamic>>>(
      future: _notifications,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Notifications indisponibles : ${texteErreur(snapshot.error!)}',
                ),
                TextButton(
                  onPressed: () => setState(_actualiser),
                  child: const Text('RÉESSAYER'),
                ),
              ],
            ),
          );
        }
        final notifications = snapshot.data!
            .where(
              (notification) =>
                  widget.publiciteId == null ||
                  notification['publicite_id']?.toString() ==
                      widget.publiciteId,
            )
            .toList();
        if (notifications.isEmpty) {
          return const Center(child: Text('Aucune notification.'));
        }
        return RefreshIndicator(
          onRefresh: () async {
            setState(_actualiser);
            await _notifications;
          },
          child: ListView.builder(
            itemCount: notifications.length,
            itemBuilder: (context, index) {
              final notification = notifications[index];
              final nonLue = notification['lue_le'] == null;
              return ListTile(
                tileColor: nonLue ? const Color(0xFFFFFBEB) : Colors.white,
                leading: Icon(
                  nonLue
                      ? Icons.notifications_active_outlined
                      : Icons.notifications_none,
                ),
                title: Text(
                  notification['message'].toString(),
                  style: TextStyle(
                    fontWeight: nonLue ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                subtitle: Text(
                  '${notification['publicite_nom'] ?? 'Publicité'} · '
                  '${notification['reference']}',
                ),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: nonLue
                        ? const Color(0xFFFEF3C7)
                        : const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    nonLue ? '● Non lu' : 'Lu',
                    style: TextStyle(
                      color: nonLue
                          ? const Color(0xFFB45309)
                          : const Color(0xFF6B7280),
                      fontWeight: nonLue ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
                ),
                onTap: _operation ? null : () => _ouvrir(notification),
              );
            },
          ),
        );
      },
    ),
  );
}

class DemandesPublicitairesPage extends StatefulWidget {
  const DemandesPublicitairesPage({super.key, required this.publiciteId});

  final String publiciteId;

  @override
  State<DemandesPublicitairesPage> createState() =>
      _DemandesPublicitairesPageState();
}

class _DemandesPublicitairesPageState extends State<DemandesPublicitairesPage> {
  late Future<List<Map<String, dynamic>>> _demandes;

  @override
  void initState() {
    super.initState();
    _actualiser();
  }

  void _actualiser() {
    _demandes = Supa.listerDemandesPublicite(widget.publiciteId);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Demandes clients')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _demandes,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Demandes indisponibles : ${texteErreur(snapshot.error!)}',
                  ),
                  TextButton(
                    onPressed: () => setState(_actualiser),
                    child: const Text('RÉESSAYER'),
                  ),
                ],
              ),
            );
          }
          final demandes = snapshot.data!;
          if (demandes.isEmpty) {
            return const Center(child: Text('Aucune demande client.'));
          }
          return RefreshIndicator(
            onRefresh: () async {
              setState(_actualiser);
              await _demandes;
            },
            child: ListView.builder(
              itemCount: demandes.length,
              itemBuilder: (context, index) {
                final demande = demandes[index];
                return ListTile(
                  title: Text('${demande['reference']}'),
                  subtitle: Text(
                    '${_statut(demande['statut'])} · '
                    '${demande['nombre_articles']} article(s)',
                  ),
                  trailing: Text('${demande['total']} FCFA'),
                  onTap: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute(
                        builder: (_) => DemandePublicitairePage(
                          demandeId: demande['id'].toString(),
                        ),
                      ),
                    );
                    if (mounted) setState(_actualiser);
                  },
                );
              },
            ),
          );
        },
      ),
    );
  }
}

String _statut(Object? statut) => switch (statut) {
  'NOUVELLE' || 'EN_COURS' => 'Brouillon',
  'CONVERTIE' => 'Convertie',
  'ANNULEE' => 'Annulée',
  'REMPLACEE' => 'Remplacée',
  _ => 'Statut inconnu : $statut',
};

/// Ouvre la création de la commande de vente à partir d'un brouillon client.
Future<void> ouvrirConversionDemande(
  BuildContext context,
  String demandeId,
) async {
  try {
    final demande = await Supa.getDemandePublicitaire(demandeId);
    if (!context.mounted) return;
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => _ConversionDemandePage(demande: demande),
      ),
    );
  } catch (error) {
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Commande impossible : ${texteErreur(error)}')),
    );
  }
}

class DemandePublicitairePage extends StatefulWidget {
  const DemandePublicitairePage({super.key, required this.demandeId});

  final String demandeId;

  @override
  State<DemandePublicitairePage> createState() =>
      _DemandePublicitairePageState();
}

class _DemandePublicitairePageState extends State<DemandePublicitairePage> {
  late Future<Map<String, dynamic>> _demande;
  bool _operation = false;

  @override
  void initState() {
    super.initState();
    _actualiser();
  }

  void _actualiser() {
    _demande = Supa.getDemandePublicitaire(widget.demandeId);
  }

  Future<void> _changerStatut(String statut) async {
    if (statut == 'ANNULEE') {
      final confirme = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Annuler cette demande ?'),
          content: const Text(
            'Cette action termine le traitement de la demande.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('RETOUR'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('ANNULER LA DEMANDE'),
            ),
          ],
        ),
      );
      if (confirme != true || !mounted) return;
    }
    setState(() => _operation = true);
    try {
      await Supa.modifierStatutDemandePublicitaire(widget.demandeId, statut);
      if (mounted) setState(_actualiser);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Action impossible : ${texteErreur(error)}')),
        );
      }
    } finally {
      if (mounted) setState(() => _operation = false);
    }
  }

  Future<void> _ouvrirCommande(String id) async {
    try {
      final employe = await Supa.getEmployeConnecte();
      if (employe == null || !employe.actif) {
        throw StateError('Aucun employé actif associé à la session.');
      }
      final commande = await Supa.getCommandeVente(id);
      if (!mounted) return;
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => DetailCommandeVentePage(
            commande: commande,
            role: employe.role.trim().toUpperCase(),
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Commande inaccessible : ${texteErreur(error)}'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Demande client')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _demande,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    'Demande indisponible : ${texteErreur(snapshot.error!)}',
                  ),
                  TextButton(
                    onPressed: () => setState(_actualiser),
                    child: const Text('RÉESSAYER'),
                  ),
                ],
              ),
            );
          }
          final demande = snapshot.data!;
          final lignes = demande['lignes'] as List;
          final statut = demande['statut'];
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                '${demande['reference']} · ${_statut(statut)}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (demande['commande_origine_reference'] != null) ...[
                Text(
                  'Commande d’origine : ${demande['commande_origine_reference']}',
                ),
                Container(
                  margin: const EdgeInsets.only(top: 8),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFFFBEB),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFFDE68A)),
                  ),
                  child: const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, color: Color(0xFFB45309)),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Cette demande est un nouveau brouillon distinct. '
                          'Contactez le client pour confirmer son choix avant '
                          'de créer une autre commande de vente.',
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              Text('Publicité : ${demande['publicite_id']}'),
              Text('Client : ${demande['client']}'),
              if (demande['note'] != null) Text('Note : ${demande['note']}'),
              if (demande['telephone'] != null)
                Text('Téléphone : ${demande['telephone']}'),
              const Divider(),
              for (final valeur in lignes)
                if (valeur is Map)
                  ListTile(
                    leading: ArticleImage(
                      chemin: valeur['photo_chemin'] as String?,
                      code: valeur['code'] as String?,
                      conserverPhotoHistorique: true,
                    ),
                    title: Text('${valeur['nom']}'),
                    subtitle: Text(
                      '${valeur['taille'] == null ? '' : 'Taille ${valeur['taille']} · '}'
                      '${valeur['quantite']} × ${valeur['prix_unitaire']} FCFA'
                      ' · Stock actuel : ${valeur['stock_actuel']}'
                      '${valeur['actif'] == true ? '' : ' · Article inactif'}',
                    ),
                    trailing: Text('${valeur['total']} FCFA'),
                  ),
              const Divider(),
              Text('Total estimé : ${demande['total']} FCFA'),
              Text('Soumise le : ${demande['cree_le']}'),
              if (demande['commande_creee_id'] != null)
                TextButton.icon(
                  onPressed: () =>
                      _ouvrirCommande(demande['commande_creee_id'].toString()),
                  icon: const Icon(Icons.receipt_long_outlined),
                  label: Text(
                    'Commande ${demande['commande_creee_reference'] ?? ''}',
                  ),
                ),
              if (statut == 'NOUVELLE' || statut == 'EN_COURS')
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _operation
                          ? null
                          : () async {
                              await Navigator.of(context).push<bool>(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      _ConversionDemandePage(demande: demande),
                                ),
                              );
                              if (mounted) setState(_actualiser);
                            },
                      icon: const Icon(Icons.add_shopping_cart),
                      label: const Text('CRÉER LA COMMANDE DE VENTE'),
                    ),
                    if (statut == 'NOUVELLE')
                      FilledButton(
                        onPressed: _operation
                            ? null
                            : () => _changerStatut('EN_COURS'),
                        child: const Text('PRENDRE EN CHARGE'),
                      ),
                    TextButton(
                      onPressed: _operation
                          ? null
                          : () => _changerStatut('ANNULEE'),
                      child: const Text('ANNULER LA DEMANDE'),
                    ),
                  ],
                ),
            ],
          );
        },
      ),
    );
  }
}

class _ConversionDemandePage extends StatefulWidget {
  const _ConversionDemandePage({required this.demande});

  final Map<String, dynamic> demande;

  @override
  State<_ConversionDemandePage> createState() => _ConversionDemandePageState();
}

class _ConversionDemandePageState extends State<_ConversionDemandePage> {
  late final List<Map<String, dynamic>> _lignes;
  late final List<TextEditingController> _quantites;
  late final TextEditingController _adresse;
  final _frais = TextEditingController(text: '0');
  bool _operation = false;

  int _prixActuel(Map<String, dynamic> ligne) {
    final prix = (ligne['prix_actuel'] as num).toDouble();
    final remise = (ligne['remise_actuelle'] as num).toDouble();
    return (prix * (100 - remise) / 100).round();
  }

  @override
  void initState() {
    super.initState();
    _lignes = (widget.demande['lignes'] as List)
        .map((ligne) => Map<String, dynamic>.from(ligne as Map))
        .toList();
    _quantites = _lignes
        .map((ligne) => TextEditingController(text: '${ligne['quantite']}'))
        .toList();
    _adresse = TextEditingController(
      text: widget.demande['adresse_livraison']?.toString() ?? '',
    );
  }

  @override
  void dispose() {
    for (final quantite in _quantites) {
      quantite.dispose();
    }
    _adresse.dispose();
    _frais.dispose();
    super.dispose();
  }

  Future<void> _convertir() async {
    if (_operation) return;
    final frais = int.tryParse(_frais.text.trim());
    final quantites = _quantites
        .map((c) => int.tryParse(c.text.trim()))
        .toList();
    if (_adresse.text.trim().isEmpty ||
        frais == null ||
        frais < 0 ||
        quantites.any((q) => q == null || q < 0 || q > 100) ||
        !quantites.any((q) => q != null && q > 0)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vérifiez l’adresse, les frais et les quantités.'),
        ),
      );
      return;
    }
    setState(() => _operation = true);
    try {
      final commande = await Supa.convertirDemandePublicitaire(
        demandeId: widget.demande['id'].toString(),
        adresse: _adresse.text.trim(),
        frais: frais,
        lignes: [
          for (var i = 0; i < _lignes.length; i++)
            if (quantites[i]! > 0)
              {
                'id': _lignes[i]['id'],
                'quantite': quantites[i],
                'prix_attendu': _prixActuel(_lignes[i]),
              },
        ],
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Commande ${commande['reference']} créée et à valider.',
          ),
        ),
      );
      Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Conversion impossible : ${texteErreur(error)}'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _operation = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final totauxParArticle = <String, int>{};
    for (var i = 0; i < _lignes.length; i++) {
      final id = _lignes[i]['article_id'].toString();
      final quantite = int.tryParse(_quantites[i].text) ?? 0;
      totauxParArticle[id] = (totauxParArticle[id] ?? 0) + quantite;
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Créer la commande de vente')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Vérifiez les prix et les quantités. Saisissez 0 pour retirer une ligne.',
          ),
          for (var i = 0; i < _lignes.length; i++)
            Builder(
              builder: (context) {
                final ligne = _lignes[i];
                final remise = (ligne['remise_actuelle'] as num).toDouble();
                final prixActuel = _prixActuel(ligne);
                final stock = (ligne['stock_actuel'] as num).toInt();
                final insuffisant =
                    ligne['actif'] != true ||
                    (totauxParArticle[ligne['article_id'].toString()] ?? 0) >
                        stock;
                return Card(
                  child: ListTile(
                    leading: ArticleImage(
                      chemin: ligne['photo_chemin'] as String?,
                      code: ligne['code'] as String?,
                      conserverPhotoHistorique: true,
                    ),
                    title: Text(
                      ligne['taille'] == null
                          ? ligne['nom'].toString()
                          : '${ligne['nom']} · Taille ${ligne['taille']}',
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Prix actuel : $prixActuel FCFA · Remise : $remise %',
                        ),
                        if (prixActuel != ligne['prix_unitaire'] ||
                            remise !=
                                (ligne['remise_pourcentage'] as num).toDouble())
                          const Text(
                            'Prix ou promotion modifié depuis la demande.',
                          ),
                        if (insuffisant)
                          Text(
                            'Stock insuffisant ou article indisponible ($stock).',
                            style: TextStyle(
                              color: Theme.of(context).colorScheme.error,
                            ),
                          ),
                      ],
                    ),
                    trailing: SizedBox(
                      width: 70,
                      child: TextField(
                        controller: _quantites[i],
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Quantité',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                  ),
                );
              },
            ),
          TextField(
            controller: _adresse,
            decoration: const InputDecoration(
              labelText: 'Adresse de livraison',
            ),
          ),
          TextField(
            controller: _frais,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(
              labelText: 'Frais de livraison (FCFA)',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _operation ? null : _convertir,
            child: const Text('CRÉER LA COMMANDE À VALIDER'),
          ),
        ],
      ),
    );
  }
}
