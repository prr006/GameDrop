/// System notification delivery (Android) with an honest fallback.
///
/// `SystemLocalNotificationService` wraps `flutter_local_notifications`:
/// creates the channel, requests the Android 13+ POST_NOTIFICATIONS
/// permission and shows notifications whose tap opens the offer details
/// (the details screen's Claim button then opens the official store page).
///
/// `DisabledLocalNotificationService` is used when the plugin is
/// unavailable, permission is denied, or the platform is unsupported —
/// the in-app notification history still records everything, and the
/// Settings screen shows the real configuration status. No code path
/// ever claims delivery that did not happen.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import 'notification_engine.dart';

abstract class LocalNotificationService {
  /// Prepare the plugin/channel. Returns true when system notifications
  /// can actually be shown.
  Future<bool> initialize();

  /// Ask the OS for permission (Android 13+). Returns the granted state.
  Future<bool> requestPermission();

  bool get isEnabled;

  /// Human-readable delivery status for the Settings screen.
  String get statusLabel;

  Future<void> show(AppNotificationEvent event, {String? payload});

  /// Payload of the notification that launched the app, if any.
  Future<String?> launchedPayload();
}

class DisabledLocalNotificationService implements LocalNotificationService {
  DisabledLocalNotificationService(this.statusLabel);

  @override
  final String statusLabel;

  @override
  bool get isEnabled => false;

  @override
  Future<bool> initialize() async => false;

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<void> show(AppNotificationEvent event, {String? payload}) async {}

  @override
  Future<String?> launchedPayload() async => null;
}

class SystemLocalNotificationService implements LocalNotificationService {
  SystemLocalNotificationService({
    FlutterLocalNotificationsPlugin? plugin,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  final FlutterLocalNotificationsPlugin _plugin;
  bool _enabled = false;
  String _status = 'not initialized';
  String? _launchedPayload;

  static const _channel = AndroidNotificationDetails(
    'gamedrop-offers',
    'GameDrop giveaways',
    channelDescription:
        'Free-to-keep giveaway alerts: new games, mystery reveals, '
        'ending soon and newly claimable offers.',
    importance: Importance.high,
    priority: Priority.high,
  );

  @override
  bool get isEnabled => _enabled;

  @override
  String get statusLabel => _status;

  @override
  Future<bool> initialize() async {
    try {
      final launchDetails = await _plugin.getNotificationAppLaunchDetails();
      _launchedPayload =
          launchDetails?.notificationResponse?.payload;
      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        ),
        onDidReceiveNotificationResponse: (response) {
          _launchedPayload = response.payload;
        },
      );
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final granted = await android?.areNotificationsEnabled() ?? false;
      _enabled = granted;
      _status = granted
          ? 'system notifications enabled'
          : 'permission not granted — tap to enable';
      return granted;
    } catch (e) {
      if (kDebugMode) {
        // ignore: avoid_print
        print('local notifications unavailable: $e');
      }
      _enabled = false;
      _status = 'unavailable on this device';
      return false;
    }
  }

  @override
  Future<bool> requestPermission() async {
    try {
      final android = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final granted = await android?.requestNotificationsPermission() ?? false;
      _enabled = granted;
      _status = granted
          ? 'system notifications enabled'
          : 'permission denied — Android blocks app notifications';
      return granted;
    } catch (_) {
      _enabled = false;
      _status = 'permission request unavailable';
      return false;
    }
  }

  @override
  Future<void> show(AppNotificationEvent event, {String? payload}) async {
    if (!_enabled) return;
    try {
      await _plugin.show(
        event.offer.fingerprint.hashCode & 0x7fffffff,
        event.title,
        event.body,
        const NotificationDetails(android: _channel),
        payload: payload ?? event.offer.fingerprint,
      );
    } catch (e) {
      if (kDebugMode) {
        // ignore: avoid_print
        print('local notification failed: $e');
      }
    }
  }

  @override
  Future<String?> launchedPayload() async => _launchedPayload;
}
