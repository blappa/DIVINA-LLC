import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class NotificationService {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialisee = false;
  static bool _permissionDemandee = false;
  static const _stockage = FlutterSecureStorage();
  static Future<void> _file = Future<void>.value();
  static void Function(String)? _gestionnaire;
  static final _enAttente = <String>[];

  static void definirGestionnaire(void Function(String) gestionnaire) {
    _gestionnaire = gestionnaire;
    while (_enAttente.isNotEmpty) {
      gestionnaire(_enAttente.removeAt(0));
    }
  }

  static void retirerGestionnaire(void Function(String) gestionnaire) {
    if (_gestionnaire == gestionnaire) _gestionnaire = null;
  }

  static void ouvrirDepuisNotification(String? payload) {
    final valeur = payload ?? '';
    final gestionnaire = _gestionnaire;
    if (gestionnaire == null) {
      _enAttente.add(valeur);
    } else {
      gestionnaire(valeur);
    }
  }

  static bool get _mobile =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static Future<void> initialize() async {
    if (_initialisee || !_mobile) return;
    final success = await _plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(),
      ),
      onDidReceiveNotificationResponse: (response) =>
          ouvrirDepuisNotification(response.payload),
    );
    if (success != true) {
      throw StateError('Impossible d’initialiser les notifications.');
    }
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.createNotificationChannel(
            const AndroidNotificationChannel(
              'divina_suivi',
              'Suivi Divina',
              description: 'Commandes, objectifs et validations de dépenses',
              importance: Importance.high,
              playSound: true,
              enableVibration: true,
            ),
          );
    }
    _initialisee = true;
    final lancement = await _plugin.getNotificationAppLaunchDetails();
    if (lancement?.didNotificationLaunchApp == true) {
      ouvrirDepuisNotification(lancement?.notificationResponse?.payload);
    }
  }

  static Future<void> _demanderPermission() async {
    if (_permissionDemandee || !_mobile) return;
    _permissionDemandee = true;
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _plugin
          .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin
          >()
          ?.requestNotificationsPermission();
    } else {
      await _plugin
          .resolvePlatformSpecificImplementation<
            IOSFlutterLocalNotificationsPlugin
          >()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }
  }

  static Future<void> afficher({
    required int id,
    required String titre,
    required String message,
    String? payload,
    String? tag,
  }) async {
    if (!_mobile) return;
    await initialize();
    await _demanderPermission();
    final utilisateur = Supabase.instance.client.auth.currentUser?.id;
    if (tag != null && utilisateur == null) {
      throw StateError('Impossible de notifier sans utilisateur connecté.');
    }
    Future<void> afficherNotification() => _plugin.show(
      id: tag != null && defaultTargetPlatform == TargetPlatform.android
          ? 0
          : id & 0x7fffffff,
      title: titre,
      body: message,
      payload: payload,
      notificationDetails: NotificationDetails(
        android: AndroidNotificationDetails(
          'divina_suivi',
          'Suivi Divina',
          channelDescription: 'Commandes, objectifs et validations de dépenses',
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          enableVibration: true,
          tag: tag,
          onlyAlertOnce: true,
        ),
        iOS: const DarwinNotificationDetails(presentSound: true),
      ),
    );
    if (tag == null) {
      await afficherNotification();
    } else {
      await afficherUneFois(utilisateur!, tag, afficherNotification);
    }
  }

  @visibleForTesting
  static Future<void> afficherUneFois(
    String utilisateur,
    String evenement,
    Future<void> Function() afficher,
  ) {
    final cle =
        'divina.notification.v1.${base64Url.encode(utf8.encode(jsonEncode([utilisateur, evenement])))}';
    final operation = _file.then((_) async {
      if (await _stockage.read(key: cle) != null) return;
      await afficher();
      await _stockage.write(key: cle, value: '1');
    });
    _file = operation.catchError((Object error, StackTrace stack) {
      debugPrint('Échec de déduplication des notifications : $error');
    });
    return operation;
  }
}
