import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

enum StatutPresenceCatalogue { connexion, enLigne, indisponible, expire }

class EtatPresenceCatalogue {
  const EtatPresenceCatalogue({
    this.statut = StatutPresenceCatalogue.connexion,
    this.participants = const [],
    this.message,
  });

  final StatutPresenceCatalogue statut;
  final List<String> participants;
  final String? message;
}

/// Une présence anonyme par session, limitée au salon du catalogue ouvert.
class PresenceCatalogue extends ValueNotifier<EtatPresenceCatalogue>
    with WidgetsBindingObserver {
  PresenceCatalogue({
    required this.client,
    required this.canal,
    String? sessionId,
  }) : sessionId = sessionId ?? const Uuid().v4(),
       super(const EtatPresenceCatalogue());

  final SupabaseClient client;
  final String canal;
  final String sessionId;
  RealtimeChannel? _canal;
  Timer? _timerMessage;
  bool _ferme = false;
  bool _demarre = false;
  bool _actif = true;
  bool _expire = false;
  bool _synchronise = false;

  void demarrer() {
    if (_ferme || _demarre) return;
    _demarre = true;
    WidgetsBinding.instance.addObserver(this);
    final cycle = WidgetsBinding.instance.lifecycleState;
    _actif =
        cycle == null ||
        cycle == AppLifecycleState.resumed ||
        cycle == AppLifecycleState.inactive;
    if (_actif) _connecter();
  }

  void _connecter() {
    if (_ferme || _expire || !_actif || _canal != null) return;
    _synchronise = false;
    value = const EtatPresenceCatalogue();
    try {
      final channel = client.channel(
        canal,
        opts: RealtimeChannelConfig(key: sessionId),
      );
      _canal = channel;
      channel.onPresenceSync((_) => _synchroniser(channel)).subscribe((
        statut,
        erreur,
      ) {
        if (_ferme || !identical(_canal, channel)) return;
        if (statut == RealtimeSubscribeStatus.subscribed) {
          unawaited(_publier(channel));
        } else if (statut == RealtimeSubscribeStatus.channelError ||
            statut == RealtimeSubscribeStatus.timedOut ||
            statut == RealtimeSubscribeStatus.closed) {
          _synchronise = false;
          _timerMessage?.cancel();
          value = const EtatPresenceCatalogue(
            statut: StatutPresenceCatalogue.indisponible,
          );
        }
      });
    } catch (_) {
      value = const EtatPresenceCatalogue(
        statut: StatutPresenceCatalogue.indisponible,
      );
    }
  }

  Future<void> _publier(RealtimeChannel channel) async {
    try {
      final reponse = await channel.track({'session_id': sessionId});
      if (_ferme || !identical(_canal, channel)) return;
      if (reponse != ChannelResponse.ok) {
        value = const EtatPresenceCatalogue(
          statut: StatutPresenceCatalogue.indisponible,
        );
      }
    } catch (_) {
      if (_ferme || !identical(_canal, channel)) return;
      value = const EtatPresenceCatalogue(
        statut: StatutPresenceCatalogue.indisponible,
      );
    }
  }

  void _synchroniser(RealtimeChannel channel) {
    if (_ferme || !identical(_canal, channel)) return;
    final ids = <String>{};
    for (final etat in channel.presenceState()) {
      for (final presence in etat.presences) {
        final id = presence.payload['session_id'];
        if (id is String && Uuid.isValidUUID(fromString: id)) ids.add(id);
      }
    }
    // Ne jamais annoncer une personne seule avant sa propre synchronisation.
    if (!ids.contains(sessionId)) return;
    final autres = ids.where((id) => id != sessionId).toList()..sort();
    final nouveaux = ids.difference(value.participants.toSet())
      ..remove(sessionId);
    final precedent = value.participants.length;
    String? message = value.message;
    if (_synchronise && nouveaux.isNotEmpty) {
      message = nouveaux.length == 1
          ? 'Une personne vient de rejoindre le catalogue.'
          : '${nouveaux.length} personnes viennent de rejoindre le catalogue.';
    } else if (_synchronise && precedent > 1 && ids.length == 1) {
      message = 'Vous êtes de nouveau seul(e) sur ce catalogue.';
    }
    final messageChange = message != value.message;
    _synchronise = true;
    value = EtatPresenceCatalogue(
      statut: StatutPresenceCatalogue.enLigne,
      participants: List.unmodifiable([sessionId, ...autres]),
      message: message,
    );
    if (messageChange) {
      _timerMessage?.cancel();
      _timerMessage = Timer(const Duration(seconds: 5), () {
        if (_ferme) return;
        value = EtatPresenceCatalogue(
          statut: value.statut,
          participants: value.participants,
        );
      });
    }
  }

  void reessayer() {
    if (_ferme || _expire) return;
    _deconnecter();
    _connecter();
  }

  void definirExpire(bool expire) {
    if (_ferme || _expire == expire) return;
    _expire = expire;
    if (expire) {
      _deconnecter();
      value = const EtatPresenceCatalogue(
        statut: StatutPresenceCatalogue.expire,
      );
    } else {
      _connecter();
    }
  }

  void _deconnecter() {
    _timerMessage?.cancel();
    _synchronise = false;
    final channel = _canal;
    _canal = null;
    if (channel != null) {
      unawaited(_retirerCanal(channel));
    }
  }

  Future<void> _retirerCanal(RealtimeChannel channel) async {
    try {
      await client.removeChannel(channel);
    } catch (_) {
      // Une connexion interrompue sera également retirée par le serveur.
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Une boîte de dialogue native ne doit pas simuler un départ.
    if (state == AppLifecycleState.inactive) return;
    final actif = state == AppLifecycleState.resumed;
    if (_actif == actif || _ferme) return;
    _actif = actif;
    if (actif) {
      _connecter();
    } else {
      _deconnecter();
      if (!_expire) value = const EtatPresenceCatalogue();
    }
  }

  @override
  void dispose() {
    _ferme = true;
    if (_demarre) WidgetsBinding.instance.removeObserver(this);
    _deconnecter();
    super.dispose();
  }
}

class CartePresenceCatalogue extends StatelessWidget {
  const CartePresenceCatalogue({
    super.key,
    required this.etat,
    required this.sessionId,
    this.onReessayer,
  });

  final EtatPresenceCatalogue etat;
  final String sessionId;
  final VoidCallback? onReessayer;

  @override
  Widget build(BuildContext context) {
    const vert = Color(0xFF16824A);
    final enLigne =
        etat.statut == StatutPresenceCatalogue.enLigne &&
        etat.participants.contains(sessionId);
    final nombre = etat.participants.length;
    final seul = enLigne && nombre == 1;
    final indisponible = etat.statut == StatutPresenceCatalogue.indisponible;
    final titre = enLigne
        ? seul
              ? 'Vous êtes seul(e) sur ce catalogue'
              : '$nombre personnes en ligne sur ce catalogue'
        : switch (etat.statut) {
            StatutPresenceCatalogue.indisponible =>
              'Présence momentanément indisponible',
            StatutPresenceCatalogue.expire => 'Session du catalogue expirée',
            _ => 'Connexion à la présence en direct…',
          };
    return Container(
      key: const ValueKey('presence-catalogue'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: enLigne
              ? const [Color(0xFFF0FAF4), Color(0xFFFFFFFF)]
              : const [Color(0xFFF4F5F8), Color(0xFFFFFFFF)],
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: enLigne ? const Color(0xFFC9E9D6) : const Color(0xFFE1E5EC),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0616824A),
            blurRadius: 14,
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (enLigne) ...[
                _AvatarsCatalogue(
                  participants: etat.participants,
                  sessionId: sessionId,
                ),
                const SizedBox(width: 12),
              ] else ...[
                const CircleAvatar(
                  radius: 21,
                  backgroundColor: Color(0xFFE8EBF1),
                  child: Icon(Icons.groups_outlined, color: Color(0xFF697386)),
                ),
                const SizedBox(width: 12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          enLigne ? '$nombre en ligne' : 'Présence en direct',
                          style: TextStyle(
                            color: enLigne ? vert : const Color(0xFF697386),
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.3,
                          ),
                        ),
                        if (enLigne)
                          const Icon(Icons.circle, size: 7, color: vert),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        titre,
                        style: const TextStyle(
                          color: Color(0xFF202637),
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (enLigne) ...[
                      const SizedBox(height: 4),
                      Text(
                        seul
                            ? 'Merci pour votre aide. Les autres participants apparaîtront ici.'
                            : 'Vous contribuez ensemble à la mise à jour des articles.',
                        style: const TextStyle(
                          color: Color(0xFF697386),
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (indisponible && onReessayer != null)
                IconButton(
                  tooltip: 'Actualiser la présence',
                  onPressed: onReessayer,
                  icon: const Icon(Icons.refresh, color: vert),
                ),
            ],
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 220),
            alignment: Alignment.topLeft,
            child: etat.message == null || !enLigne
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Semantics(
                      liveRegion: true,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFFE1F3E8),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.person_add_alt_1,
                              size: 17,
                              color: vert,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                etat.message!,
                                style: const TextStyle(
                                  color: vert,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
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

class _AvatarsCatalogue extends StatelessWidget {
  const _AvatarsCatalogue({
    required this.participants,
    required this.sessionId,
  });

  final List<String> participants;
  final String sessionId;

  @override
  Widget build(BuildContext context) {
    // Deux avatars sur petit écran, quatre sur ordinateur, puis un compteur.
    final limite = MediaQuery.sizeOf(context).width < 600 ? 2 : 4;
    final visibles = participants.take(limite).toList();
    final surplus = participants.length - visibles.length;
    final nombre = visibles.length + (surplus > 0 ? 1 : 0);
    return SizedBox(
      width: 44 + (nombre - 1) * 25,
      height: 49,
      child: Stack(
        children: [
          for (var i = nombre - 1; i >= 0; i--)
            Positioned(
              left: i * 25,
              top: 0,
              child: i < visibles.length
                  ? _AvatarCatalogue(
                      id: visibles[i],
                      estMoi: visibles[i] == sessionId,
                      seul: participants.length == 1,
                    )
                  : Tooltip(
                      message: '$surplus autre(s) participant(s)',
                      child: Container(
                        width: 44,
                        height: 44,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xFF16824A),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: Text(
                          '+$surplus',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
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

class _AvatarCatalogue extends StatelessWidget {
  const _AvatarCatalogue({
    required this.id,
    required this.estMoi,
    required this.seul,
  });

  final String id;
  final bool estMoi;
  final bool seul;

  @override
  Widget build(BuildContext context) {
    const couleurs = [
      Color(0xFFDCF2E5),
      Color(0xFFECE4FA),
      Color(0xFFFFEDD4),
      Color(0xFFDDECFB),
      Color(0xFFF8E1E8),
      Color(0xFFDFF3F0),
    ];
    const visages = [
      Icons.face_rounded,
      Icons.face_2_rounded,
      Icons.face_3_rounded,
      Icons.face_4_rounded,
      Icons.face_5_rounded,
      Icons.face_6_rounded,
    ];
    // Stable pour tous les participants, sans photo personnelle ni serveur d'images.
    final variante = id.codeUnits.fold(0, (n, c) => (n * 31 + c) % 100000);
    final libelle = estMoi
        ? seul
              ? 'Vous · seul(e) sur ce catalogue'
              : 'Vous · en ligne'
        : 'Participant anonyme · en ligne';
    return Tooltip(
      message: libelle,
      child: Semantics(
        label: libelle,
        image: true,
        child: SizedBox(
          width: 44,
          height: 49,
          child: Stack(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: couleurs[variante % couleurs.length],
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: Icon(
                  visages[(variante ~/ 7) % visages.length],
                  size: 30,
                  color: const Color(0xFF37435A),
                ),
              ),
              Positioned(
                bottom: 0,
                left: estMoi ? 5 : null,
                right: estMoi ? 5 : 1,
                child: Container(
                  padding: estMoi
                      ? const EdgeInsets.symmetric(horizontal: 5, vertical: 1)
                      : const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF16824A),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.white, width: 1.5),
                  ),
                  child: estMoi
                      ? const Text(
                          'Vous',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        )
                      : null,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
