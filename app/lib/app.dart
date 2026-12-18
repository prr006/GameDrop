import 'dart:async';
import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:material_ui/material_ui.dart';

import 'core/app_theme.dart';
import 'data/models/game_offer.dart';
import 'data/offer_repository.dart';
import 'data/services/local_notification_service.dart';
import 'data/services/push_service.dart';
import 'data/services/store_link_launcher.dart';
import 'features/app_scope.dart';
import 'features/details/game_details_screen.dart';
import 'features/home_shell.dart';

/// Root application widget: wires services, handles push deep-links and
/// applies the dark theme.
class GameDropApp extends StatefulWidget {
  const GameDropApp({
    super.key,
    required this.repository,
    required this.push,
    required this.launcher,
    this.localNotifications,
  });

  final OfferRepository repository;
  final PushService push;
  final StoreLinkLauncher launcher;
  final LocalNotificationService? localNotifications;

  @override
  State<GameDropApp> createState() => _GameDropAppState();
}

class _GameDropAppState extends State<GameDropApp> {
  /// App-level navigator: deep links and notification taps originate from
  /// this state (above MaterialApp), so navigation must go through a key.
  final GlobalKey<NavigatorState> _navKey = GlobalKey<NavigatorState>();
  StreamSubscription<PushMessage>? _openedSub;
  StreamSubscription<PushMessage>? _foregroundSub;
  StreamSubscription<Uri>? _linkSub;

  @override
  void initState() {
    super.initState();
    // Tapping a notification opens the offer *details* inside the app;
    // the details screen's Claim button then opens the official store
    // page — the only place GameDrop sends users to a store.
    widget.push.getInitialMessage().then(_openFromPush);
    _openedSub = widget.push.onMessageOpened.listen(_openFromPush);
    _foregroundSub = widget.push.onForegroundMessage.listen(_recordLocal);
    _openLocalLaunchPayload();
    _watchDeepLinks();
  }

  /// `gamedrop://offer/<fingerprint>` — used by FCM notification taps and
  /// any external deep link (see AndroidManifest intent-filter). Fully
  /// exception-safe: without the platform plugin (tests, unsupported
  /// platforms) deep links are simply unavailable and notification taps
  /// still work through the push/local payload paths.
  void _watchDeepLinks() {
    // Platform plugin channels do not exist under `flutter test`; probing
    // them would surface framework exceptions. Notification taps still
    // route through the push/local payload paths there.
    if (Platform.environment['FLUTTER_TEST'] == 'true') return;
    try {
      final appLinks = AppLinks();
      appLinks.getInitialLink().then(_openFromUri).catchError((Object _) {});
      _linkSub = appLinks.uriLinkStream.listen(
        _openFromUri,
        onError: (Object _) {},
        cancelOnError: false,
      );
    } catch (_) {
      // Deep link channel unavailable — nothing to watch.
    }
  }

  Future<void> _openFromUri(Uri? uri) async {
    if (uri == null) return;
    if (uri.scheme != 'gamedrop' || uri.host != 'offer') return;
    final fingerprint = uri.pathSegments.isNotEmpty ? uri.pathSegments.first : '';
    if (fingerprint.isNotEmpty) {
      await _openOfferDetails(fingerprint);
    }
  }

  Future<void> _openLocalLaunchPayload() async {
    final service = widget.localNotifications;
    if (service == null) return;
    final payload = await service.launchedPayload();
    if (payload != null && payload.isNotEmpty) {
      await _openOfferDetails(payload);
    }
  }

  Future<void> _openFromPush(PushMessage? message) async {
    if (message == null) return;
    await _recordLocal(message);
    if (message.fingerprint.isNotEmpty) {
      await _openOfferDetails(message.fingerprint);
    } else if (message.claimUrl.isNotEmpty) {
      await widget.launcher.open(message.claimUrl);
    }
  }

  Future<void> _openOfferDetails(String fingerprint) async {
    await Future<void>.delayed(Duration.zero);
    if (!mounted) return;
    final matches =
        widget.repository.offers.where((o) => o.fingerprint == fingerprint);
    if (matches.isNotEmpty) {
      await _navKey.currentState?.push(
        MaterialPageRoute<void>(
          builder: (_) => GameDetailsScreen(offer: matches.first),
        ),
      );
      return;
    }
    // Offer not in cache (yet) — fall back to the store page recorded
    // with the notification so the tap is never dead.
    final url = _claimUrlFor(fingerprint);
    if (url.isNotEmpty) {
      await widget.launcher.open(url);
    }
  }

  /// Claim URL recorded with a notification payload fingerprint, if any.
  String _claimUrlFor(String fingerprint) {
    for (final entry in widget.repository.local.loadNotificationHistory()) {
      if (entry.fingerprint.endsWith(fingerprint)) return entry.claimUrl;
    }
    return '';
  }

  Future<void> _recordLocal(PushMessage message) async {
    final local = widget.repository.local;
    // Duplicate suppression: the same offer fingerprint is recorded once.
    if (local.wasNotificationSeen(message.fingerprint) &&
        message.fingerprint.isNotEmpty) {
      return;
    }
    await local.markNotificationSeen(message.fingerprint);
    await local.addNotification(
      NotificationEntry(
        fingerprint: message.fingerprint,
        title: message.title,
        body: message.body,
        store: GameStore.parse(message.storeId) ?? GameStore.epic,
        claimUrl: message.claimUrl,
        receivedAt: DateTime.now().toUtc(),
      ),
    );
  }

  @override
  void dispose() {
    try {
      _linkSub?.cancel().catchError((Object _) {});
    } catch (_) {
      // Channel already gone.
    }
    _openedSub?.cancel();
    _foregroundSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AppScope(
      repository: widget.repository,
      push: widget.push,
      launcher: widget.launcher,
      child: MaterialApp(
        title: 'GameDrop',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.dark(),
        navigatorKey: _navKey,
        home: const HomeShell(),
      ),
    );
  }
}
