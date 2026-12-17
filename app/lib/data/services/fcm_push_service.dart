import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

import '../../core/config.dart';
import 'push_service.dart';

/// Real Firebase Cloud Messaging integration.
///
/// Firebase is initialized with build-time `--dart-define` values (no
/// google-services.json needed). When those values are placeholders the
/// SDK will not obtain a working token — the UI reports that push is not
/// configured instead of pretending it works.
class FcmPushService implements PushService {
  FcmPushService();

  final StreamController<PushMessage> _foreground =
      StreamController<PushMessage>.broadcast();
  final StreamController<PushMessage> _opened =
      StreamController<PushMessage>.broadcast();

  FirebaseMessaging? _messaging;
  bool _initialized = false;

  static FirebaseOptions get firebaseOptions => FirebaseOptions(
        apiKey: AppConfig.fcmApiKey,
        appId: AppConfig.fcmAppId,
        messagingSenderId: AppConfig.fcmSenderId.isNotEmpty
            ? AppConfig.fcmSenderId
            : AppConfig.fcmMessagingSenderId,
        projectId: AppConfig.fcmProjectId,
      );

  @override
  bool get isConfigured => AppConfig.hasFcm;

  @override
  Future<void> initialize() async {
    if (_initialized || !isConfigured) return;
    await Firebase.initializeApp(options: firebaseOptions);
    _messaging = FirebaseMessaging.instance;

    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      _foreground.add(_toPushMessage(message));
    });
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      _opened.add(_toPushMessage(message));
    });
    _initialized = true;
  }

  PushMessage _toPushMessage(RemoteMessage message) {
    final data = Map<String, dynamic>.from(message.data);
    return PushMessage.fromData(
      data,
      title: message.notification?.title,
      body: message.notification?.body,
    );
  }

  @override
  Future<bool> requestPermission() async {
    final messaging = _messaging;
    if (messaging == null) return false;
    final settings = await messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<bool> get permissionGranted async {
    final messaging = _messaging;
    if (messaging == null) return false;
    final settings = await messaging.getNotificationSettings();
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> getToken() async {
    final messaging = _messaging;
    if (messaging == null) return null;
    try {
      return await messaging.getToken();
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> setStoreEnabled(String storeId, bool enabled) async {
    final messaging = _messaging;
    if (messaging == null) return;
    final topic = 'offers-$storeId';
    try {
      if (enabled) {
        await messaging.subscribeToTopic(topic);
      } else {
        await messaging.unsubscribeFromTopic(topic);
      }
    } catch (_) {
      // Topic management requires a valid FCM project; ignored when
      // unconfigured (surfaced through getToken() == null instead).
    }
  }

  @override
  Stream<PushMessage> get onForegroundMessage => _foreground.stream;

  @override
  Stream<PushMessage> get onMessageOpened => _opened.stream;

  @override
  Future<PushMessage?> getInitialMessage() async {
    final messaging = _messaging;
    if (messaging == null) return null;
    final message = await messaging.getInitialMessage();
    return message == null ? null : _toPushMessage(message);
  }
}
