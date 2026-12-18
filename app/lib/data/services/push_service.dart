import 'dart:async';

/// A push notification delivered by the messaging backend.
class PushMessage {
  const PushMessage({
    required this.fingerprint,
    required this.title,
    required this.body,
    required this.claimUrl,
    required this.storeId,
  });

  final String fingerprint;
  final String title;
  final String body;
  final String claimUrl;
  final String storeId;

  factory PushMessage.fromData(Map<String, dynamic> data, {String? title, String? body}) {
    return PushMessage(
      fingerprint: data['fingerprint'] as String? ?? '',
      title: title ?? data['title'] as String? ?? 'Free game available',
      body: body ?? data['body'] as String? ?? '',
      claimUrl: data['claim_url'] as String? ?? '',
      storeId: data['store'] as String? ?? 'epic',
    );
  }
}

/// Abstraction over Firebase Cloud Messaging so the app can run (and be
/// tested) without Firebase configuration.
abstract class PushService {
  /// Whether real push infrastructure is available in this build.
  bool get isConfigured;

  Future<void> initialize();

  Future<bool> requestPermission();

  Future<bool> get permissionGranted;

  Future<String?> getToken();

  /// Subscribe/unsubscribe from `offers-<store>` topics to honour
  /// per-store notification preferences.
  Future<void> setStoreEnabled(String storeId, bool enabled);

  Stream<PushMessage> get onForegroundMessage;

  Stream<PushMessage> get onMessageOpened;

  Future<PushMessage?> getInitialMessage();
}

/// Used when the build has no Firebase configuration. Never pretends to
/// have a token or permission state that does not exist.
class DisabledPushService implements PushService {
  const DisabledPushService();

  static final StreamController<PushMessage> _none =
      StreamController<PushMessage>.broadcast()..close();

  @override
  bool get isConfigured => false;

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> requestPermission() async => false;

  @override
  Future<bool> get permissionGranted async => false;

  @override
  Future<String?> getToken() async => null;

  @override
  Future<void> setStoreEnabled(String storeId, bool enabled) async {}

  @override
  Stream<PushMessage> get onForegroundMessage => _none.stream;

  @override
  Stream<PushMessage> get onMessageOpened => _none.stream;

  @override
  Future<PushMessage?> getInitialMessage() async => null;
}
