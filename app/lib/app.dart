import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'core/app_theme.dart';
import 'data/models/game_offer.dart';
import 'data/offer_repository.dart';
import 'data/services/push_service.dart';
import 'data/services/store_link_launcher.dart';
import 'features/app_scope.dart';
import 'features/home_shell.dart';

/// Root application widget: wires services, handles push deep-links and
/// applies the dark theme.
class GameDropApp extends StatefulWidget {
  const GameDropApp({
    super.key,
    required this.repository,
    required this.push,
    required this.launcher,
  });

  final OfferRepository repository;
  final PushService push;
  final StoreLinkLauncher launcher;

  @override
  State<GameDropApp> createState() => _GameDropAppState();
}

class _GameDropAppState extends State<GameDropApp> {
  StreamSubscription<PushMessage>? _openedSub;
  StreamSubscription<PushMessage>? _foregroundSub;

  @override
  void initState() {
    super.initState();
    // Tapping a notification (or resuming from one) opens the official
    // store page — the only "claim" action GameDrop ever performs.
    widget.push.getInitialMessage().then(_openFromPush);
    _openedSub = widget.push.onMessageOpened.listen(_openFromPush);
    _foregroundSub = widget.push.onForegroundMessage.listen(_recordLocal);
  }

  Future<void> _openFromPush(PushMessage? message) async {
    if (message == null) return;
    await _recordLocal(message);
    if (message.claimUrl.isNotEmpty) {
      await widget.launcher.open(message.claimUrl);
    }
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
        home: const HomeShell(),
      ),
    );
  }
}
