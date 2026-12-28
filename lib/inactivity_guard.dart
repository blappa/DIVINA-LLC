import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'supabase_service.dart';

class InactivityGuard extends StatefulWidget {
  const InactivityGuard({
    required this.child,
    required this.onTimeout,
    super.key,
  });

  final Widget child;
  final VoidCallback onTimeout;

  @override
  State<InactivityGuard> createState() => _InactivityGuardState();
}

class _InactivityGuardState extends State<InactivityGuard>
    with WidgetsBindingObserver {
  static const _delaiInactivite = Duration(minutes: 30);

  StreamSubscription<AuthState>? _authSubscription;
  Timer? _timer;
  String? _role;
  String? _chargementProfilPourUtilisateur;
  String? _utilisateurActuel;
  DateTime _derniereActivite = DateTime.now();
  bool _deconnexionEnCours = false;

  bool get _estVendeur => _role?.toUpperCase() == 'VENDEUR';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _authSubscription = Supa.client.auth.onAuthStateChange.listen((state) {
      final userId = state.session?.user.id;
      if (userId == null) {
        _utilisateurActuel = null;
        _timer?.cancel();
        if (mounted) setState(() => _role = null);
      } else {
        if (_utilisateurActuel != userId) {
          _utilisateurActuel = userId;
          _derniereActivite = DateTime.now();
          // Keep the timeout active while the profile role is being resolved.
          if (mounted) setState(() => _role = '');
          _programmerDeconnexion();
        }
        unawaited(_chargerRole(userId));
      }
    });
    final userId = Supa.client.auth.currentUser?.id;
    if (userId != null) {
      _utilisateurActuel = userId;
      _programmerDeconnexion();
      unawaited(_chargerRole(userId));
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _authSubscription?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> _chargerRole(String userId) async {
    if (Supa.client.auth.currentUser?.id != userId ||
        _chargementProfilPourUtilisateur == userId) {
      return;
    }
    _chargementProfilPourUtilisateur = userId;
    try {
      final employe = await Supa.getEmployeConnecte();
      if (!mounted || Supa.client.auth.currentUser?.id != userId) return;
      setState(() => _role = employe?.role);
      if (!_estVendeur) _programmerDeconnexion();
    } catch (_) {
      if (!mounted || Supa.client.auth.currentUser?.id != userId) return;
      // A temporary profile lookup failure must not disable the inactivity lock.
      setState(() => _role = '');
      _programmerDeconnexion();
    } finally {
      if (_chargementProfilPourUtilisateur == userId) {
        _chargementProfilPourUtilisateur = null;
      }
    }
  }

  void _enregistrerActivite([Object? _]) {
    if (Supa.client.auth.currentUser == null || _estVendeur) return;
    _derniereActivite = DateTime.now();
    _programmerDeconnexion();
  }

  void _programmerDeconnexion() {
    _timer?.cancel();
    if (Supa.client.auth.currentUser == null || _estVendeur) return;
    final restant =
        _delaiInactivite - DateTime.now().difference(_derniereActivite);
    _timer = Timer(
      restant.isNegative ? Duration.zero : restant,
      _verifierInactivite,
    );
  }

  Future<void> _verifierInactivite() async {
    if (Supa.client.auth.currentUser == null || _estVendeur) return;
    if (DateTime.now().difference(_derniereActivite) < _delaiInactivite) {
      _programmerDeconnexion();
      return;
    }
    if (_deconnexionEnCours) return;
    _deconnexionEnCours = true;
    try {
      try {
        await Supa.deconnecter();
      } catch (error) {
        // A push-token cleanup failure must not leave an inactive session open.
        debugPrint('Échec du nettoyage avant déconnexion automatique : $error');
        await Supa.client.auth.signOut();
      }
      if (Supa.client.auth.currentUser == null && mounted) {
        widget.onTimeout();
      }
    } catch (error) {
      debugPrint('Échec de la déconnexion automatique : $error');
      if (mounted && Supa.client.auth.currentUser != null) {
        _programmerDeconnexion();
      }
    } finally {
      _deconnexionEnCours = false;
      if (mounted && Supa.client.auth.currentUser == null) {
        setState(() => _role = null);
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed ||
        Supa.client.auth.currentUser == null ||
        _estVendeur) {
      return;
    }
    if (DateTime.now().difference(_derniereActivite) >= _delaiInactivite) {
      unawaited(_verifierInactivite());
    } else {
      _programmerDeconnexion();
    }
  }

  @override
  Widget build(BuildContext context) => Listener(
    behavior: HitTestBehavior.translucent,
    onPointerDown: _enregistrerActivite,
    onPointerMove: _enregistrerActivite,
    onPointerSignal: _enregistrerActivite,
    child: Focus(
      onKeyEvent: (node, event) {
        _enregistrerActivite();
        return KeyEventResult.ignored;
      },
      child: widget.child,
    ),
  );
}
