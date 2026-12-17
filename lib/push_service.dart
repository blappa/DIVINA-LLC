import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'notification_service.dart';

class PushService {
  static const _cleJeton = 'divina.push.jeton.v1';
  static const _stockage = FlutterSecureStorage();
  static StreamSubscription<String>? _rotation;
  static StreamSubscription<RemoteMessage>? _messages;
  static StreamSubscription<RemoteMessage>? _ouvertures;
  static String? _jeton;
  static Future<void> _file = Future<void>.value();

  static bool get _disponible =>
      const bool.fromEnvironment('ENABLE_PUSH') &&
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      Firebase.apps.isNotEmpty;

  static Future<bool> estCouvert(String evenement, String type) async {
    if (!_disponible) return false;
    final jeton = _jeton ?? await _stockage.read(key: _cleJeton);
    if (jeton == null) return false;
    final resultat = await Supabase.instance.client.rpc(
      'notification_couverte_par_push',
      params: {'p_jeton': jeton, 'p_evenement': evenement, 'p_type': type},
    );
    if (resultat is! bool) {
      throw const FormatException('État de notification push invalide.');
    }
    return resultat;
  }

  static Future<void> _serialiser(Future<void> Function() action) {
    final operation = _file.then((_) => action());
    _file = operation.catchError((Object error, StackTrace stack) {
      debugPrint('Erreur de notifications push : $error');
    });
    return operation;
  }

  static String? _payload(RemoteMessage message) {
    final id = message.data['envoi_id'];
    if (id is! String || id.isEmpty) return null;
    return jsonEncode({'type': 'push', 'id': id});
  }

  @visibleForTesting
  static Future<void> enregistrerJeton(String jeton) async {
    final precedent = _jeton ?? await _stockage.read(key: _cleJeton);
    if (precedent != null && precedent != jeton) {
      await Supabase.instance.client.rpc(
        'retirer_appareil_push',
        params: {'p_jeton': precedent},
      );
    }
    await _stockage.write(key: _cleJeton, value: jeton);
    _jeton = jeton;
    await Supabase.instance.client.rpc(
      'enregistrer_appareil_push',
      params: {'p_jeton': jeton},
    );
  }

  @visibleForTesting
  static void oublierJetonEnMemoire() => _jeton = null;

  static Future<void> activer(void Function(Object) signalerErreur) {
    if (!_disponible) return Future<void>.value();
    return _serialiser(() async {
      if (Supabase.instance.client.auth.currentUser == null) return;
      final messaging = FirebaseMessaging.instance;
      final permission = await messaging.requestPermission();
      if (permission.authorizationStatus == AuthorizationStatus.denied) {
        throw StateError(
          'Les notifications sont désactivées sur ce téléphone.',
        );
      }
      // The server currently targets FCM's co-supported registration tokens.
      final jeton = await messaging.getToken();
      if (jeton == null || jeton.isEmpty) {
        throw StateError('Le téléphone n’a pas reçu de jeton de notification.');
      }
      await enregistrerJeton(jeton);
      _rotation ??= messaging.onTokenRefresh.listen((nouveau) {
        unawaited(
          _serialiser(() async {
            if (Supabase.instance.client.auth.currentUser == null) return;
            await enregistrerJeton(nouveau);
          }).catchError((Object error) => signalerErreur(error)),
        );
      }, onError: (Object error) => signalerErreur(error));
      _messages ??= FirebaseMessaging.onMessage.listen((message) {
        final payload = _payload(message);
        final evenement = message.data['evenement_id'];
        if (payload == null || evenement is! String || evenement.isEmpty) {
          signalerErreur(const FormatException('Notification push invalide.'));
          return;
        }
        unawaited(
          NotificationService.afficher(
            id: evenement.hashCode,
            tag: evenement,
            titre: message.notification?.title ?? 'DIVINA LLC',
            message:
                message.notification?.body ??
                'Une nouvelle notification vous attend.',
            payload: payload,
          ).catchError((Object error) => signalerErreur(error)),
        );
      }, onError: (Object error) => signalerErreur(error));
      _ouvertures ??= FirebaseMessaging.onMessageOpenedApp.listen((message) {
        final payload = _payload(message);
        if (payload == null) {
          signalerErreur(const FormatException('Notification push invalide.'));
        } else {
          NotificationService.ouvrirDepuisNotification(payload);
        }
      }, onError: (Object error) => signalerErreur(error));
      final initial = await messaging.getInitialMessage();
      if (initial != null) {
        final payload = _payload(initial);
        if (payload == null) {
          signalerErreur(const FormatException('Notification push invalide.'));
        } else {
          NotificationService.ouvrirDepuisNotification(payload);
        }
      }
    });
  }

  static Future<void> desactiver() {
    if (!_disponible) return Future<void>.value();
    return _serialiser(() async {
      final jeton =
          _jeton ??
          await _stockage.read(key: _cleJeton) ??
          await FirebaseMessaging.instance.getToken();
      if (jeton != null && Supabase.instance.client.auth.currentUser != null) {
        await Supabase.instance.client.rpc(
          'retirer_appareil_push',
          params: {'p_jeton': jeton},
        );
      }
      if (jeton != null && Supabase.instance.client.auth.currentUser == null) {
        throw StateError(
          'Impossible de désassocier les notifications sans session active.',
        );
      }
      await _stockage.delete(key: _cleJeton);
      await _rotation?.cancel();
      await _messages?.cancel();
      await _ouvertures?.cancel();
      _rotation = null;
      _messages = null;
      _ouvertures = null;
      _jeton = null;
    });
  }
}
