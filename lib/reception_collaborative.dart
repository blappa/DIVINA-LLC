import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

final routeObserverReception = RouteObserver<PageRoute<dynamic>>();

class ParticipantReception {
  const ParticipantReception({
    required this.id,
    required this.nom,
    required this.role,
    required this.scan,
  });

  final String id;
  final String nom;
  final String role;
  final bool scan;

  String get initiales {
    final mots = nom
        .trim()
        .split(RegExp(r'\s+'))
        .where((mot) => mot.isNotEmpty);
    final lettres = mots.take(2).map((mot) => mot.characters.first).join();
    return lettres.isEmpty ? '?' : lettres.toUpperCase();
  }
}

class PresenceReception extends ChangeNotifier with WidgetsBindingObserver {
  PresenceReception(this.commandeId);

  final String commandeId;
  RealtimeChannel? _canal;
  Map<String, dynamic>? _identite;
  bool _connecte = false;
  bool _actif = true;
  bool _visible = true;
  bool _scan = false;
  bool _ferme = false;
  Future<void> _publication = Future.value();
  String? erreur;
  List<ParticipantReception> participants = [];

  Future<void> demarrer() async {
    WidgetsBinding.instance.addObserver(this);
    try {
      final employe = await Supa.getEmployeConnecte();
      if (_ferme) return;
      if (employe == null || !employe.actif) {
        throw StateError('Profil employé indisponible.');
      }
      _identite = {
        'id': employe.id,
        'nom': '${employe.prenom} ${employe.nom}'.trim(),
        'role': employe.role,
      };
      _connecter();
    } catch (cause) {
      if (_ferme) return;
      erreur = 'Présence en direct indisponible : $cause';
      notifyListeners();
    }
  }

  void _connecter() {
    if (_ferme || !_visible || _identite == null || _canal != null) return;
    final canal = Supa.client.channel(
      'reception-presence-$commandeId',
      opts: const RealtimeChannelConfig(private: true),
    );
    _canal = canal;
    canal
        .onPresenceSync((_) {
          if (_ferme || !identical(_canal, canal)) return;
          final personnes = <String, ParticipantReception>{};
          for (final etat in canal.presenceState()) {
            for (final presence in etat.presences) {
              final valeurs = presence.payload;
              final id = valeurs['id']?.toString() ?? '';
              final nom = valeurs['nom']?.toString() ?? '';
              if (id.isEmpty || nom.isEmpty) continue;
              final existant = personnes[id];
              personnes[id] = ParticipantReception(
                id: id,
                nom: nom,
                role: valeurs['role']?.toString() ?? '',
                scan: valeurs['scan'] == true || (existant?.scan ?? false),
              );
            }
          }
          participants = personnes.values.toList()
            ..sort((a, b) => a.nom.compareTo(b.nom));
          notifyListeners();
        })
        .subscribe((statut, cause) {
          if (_ferme || !identical(_canal, canal)) return;
          if (statut == RealtimeSubscribeStatus.subscribed) {
            _connecte = true;
            erreur = null;
            notifyListeners();
            _planifierPublication();
          } else if (statut == RealtimeSubscribeStatus.channelError ||
              statut == RealtimeSubscribeStatus.timedOut ||
              statut == RealtimeSubscribeStatus.closed) {
            _connecte = false;
            participants = [];
            erreur =
                'Présence en direct indisponible${cause == null ? '' : ' : $cause'}';
            notifyListeners();
          }
        });
  }

  void _planifierPublication() {
    _publication = _publication.then((_) => _publier());
  }

  Future<void> _publier() async {
    final canal = _canal;
    final identite = _identite;
    if (_ferme || !_connecte || canal == null || identite == null) return;
    try {
      final resultat = _actif && _visible
          ? await canal.track({...identite, 'scan': _scan})
          : await canal.untrack();
      if (_ferme || !identical(_canal, canal)) return;
      if (resultat != ChannelResponse.ok) {
        throw StateError('État de présence non transmis ($resultat).');
      }
      erreur = null;
      notifyListeners();
    } catch (cause) {
      if (_ferme || !identical(_canal, canal)) return;
      erreur = 'Présence en direct indisponible : $cause';
      notifyListeners();
    }
  }

  void definirScan(bool actif) {
    if (_scan == actif) return;
    _scan = actif;
    _planifierPublication();
  }

  void definirVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    if (visible) {
      _connecter();
    } else {
      final canal = _canal;
      _canal = null;
      _connecte = false;
      participants = [];
      erreur = null;
      if (canal != null) unawaited(Supa.client.removeChannel(canal));
      notifyListeners();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final actif = state == AppLifecycleState.resumed;
    if (_actif == actif) return;
    _actif = actif;
    _planifierPublication();
  }

  @override
  void dispose() {
    _ferme = true;
    WidgetsBinding.instance.removeObserver(this);
    final canal = _canal;
    if (canal != null) unawaited(Supa.client.removeChannel(canal));
    super.dispose();
  }
}

class AvatarsReception extends StatelessWidget {
  const AvatarsReception({super.key, required this.presence});

  final PresenceReception presence;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: presence,
      builder: (context, _) {
        final personnes = presence.participants;
        if (personnes.isEmpty && presence.erreur == null) {
          return const SizedBox.shrink();
        }
        return Tooltip(
          message: presence.erreur ?? 'Personnes présentes',
          child: InkWell(
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Personnes présentes'),
                content: SizedBox(
                  width: 320,
                  child: personnes.isEmpty
                      ? Text(presence.erreur ?? 'Aucune personne présente.')
                      : SingleChildScrollView(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (var i = 0; i < personnes.length; i++)
                                ListTile(
                                  leading: _avatar(personnes[i], i),
                                  title: Text(personnes[i].nom),
                                  subtitle: Text(
                                    '${personnes[i].role == 'PROPRIETAIRE' ? 'Propriétaire' : 'Gestionnaire'} · '
                                    '${personnes[i].scan ? 'Scanne en direct' : 'Visualise la commande'}',
                                  ),
                                ),
                              if (presence.erreur != null)
                                Text(presence.erreur!),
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
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: personnes.isEmpty
                  ? const Icon(Icons.cloud_off_outlined, size: 20)
                  : SizedBox(
                      width: 32 + (personnes.length.clamp(1, 4) - 1) * 22,
                      height: 36,
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          for (var i = 0; i < personnes.length && i < 4; i++)
                            Positioned(
                              left: i * 22,
                              child: _avatar(personnes[i], i),
                            ),
                        ],
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }

  Widget _avatar(ParticipantReception personne, int index) {
    const couleurs = [
      Color(0xFF315C9B),
      Color(0xFF8557A3),
      Color(0xFF167763),
      Color(0xFFA14E50),
      Color(0xFF86600B),
    ];
    final couleur = couleurs[index % couleurs.length];
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 32,
          height: 32,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: couleur,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: Text(
            personne.initiales,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
        Positioned(
          right: 0,
          bottom: 0,
          child: Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              color: Colors.green,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white),
            ),
          ),
        ),
        if (personne.scan)
          const Positioned(
            top: -3,
            right: -3,
            child: Icon(Icons.qr_code_scanner, size: 13, color: Colors.black87),
          ),
      ],
    );
  }
}
