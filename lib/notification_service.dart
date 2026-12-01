import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class NotificationService {
  static final _plugin = FlutterLocalNotificationsPlugin();
  static bool _initialisee = false;
  static bool _permissionDemandee = false;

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
    );
    if (success != true) {
      throw StateError('Impossible d’initialiser les notifications.');
    }
    _initialisee = true;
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
  }) async {
    if (!_mobile) return;
    await initialize();
    await _demanderPermission();
    await _plugin.show(
      id: id & 0x7fffffff,
      title: titre,
      body: message,
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'divina_suivi',
          'Suivi Divina',
          channelDescription: 'Commandes, objectifs et validations de dépenses',
          importance: Importance.high,
          priority: Priority.high,
          playSound: true,
          enableVibration: true,
        ),
        iOS: DarwinNotificationDetails(presentSound: true),
      ),
    );
  }
}
