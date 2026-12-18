import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/format.dart';
import '../../data/models/game_offer.dart';
import '../../data/services/push_service.dart';
import '../app_scope.dart';

/// Notifications: history of received alerts, per-store preferences and
/// Android permission handling.
class NotificationsScreen extends StatefulWidget {
  const NotificationsScreen({super.key});

  @override
  State<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends State<NotificationsScreen> {
  bool _permissionGranted = false;
  bool _permissionKnown = false;
  StreamSubscription<PushMessage>? _subscription;
  bool _subscribed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // AppScope.of is an inherited lookup — legal here, not in initState.
    if (_subscribed) return;
    _subscribed = true;
    final push = AppScope.of(context).push;
    push.permissionGranted.then((granted) {
      if (mounted) {
        setState(() {
          _permissionGranted = granted;
          _permissionKnown = true;
        });
      }
    });
    _subscription = push.onForegroundMessage.listen((message) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  Future<void> _requestPermission() async {
    final push = AppScope.of(context).push;
    final granted = await push.requestPermission();
    if (!mounted) return;
    setState(() {
      _permissionGranted = granted;
      _permissionKnown = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          granted
              ? 'Notifications enabled.'
              : push.isConfigured
                  ? 'Notification permission was not granted.'
                  : 'Push is not configured in this build — see Settings.',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final push = AppScope.of(context).push;
    final history =
        AppScope.of(context).repository.local.loadNotificationHistory();

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
            const Text(
              'Notifications',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 16),
            _PermissionCard(
              configured: push.isConfigured,
              granted: _permissionKnown ? _permissionGranted : null,
              onRequest: _requestPermission,
            ),
            const SizedBox(height: 20),
            const Text(
              'Stores to notify',
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 4),
            const Text(
              'Alerts are only sent for newly discovered, verified free-to-keep offers.',
              style: TextStyle(color: AppTheme.textSecondary, fontSize: 12),
            ),
            const SizedBox(height: 10),
            for (final store in GameStore.values)
              _StorePrefTile(
                store: store,
                onChanged: (enabled) => setState(() {}),
              ),
            const SizedBox(height: 20),
            Row(
              children: [
                const Text(
                  'Notification history',
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
                ),
                const Spacer(),
                Text(
                  '${history.length} entries',
                  style: const TextStyle(
                    color: AppTheme.textSecondary,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (history.isEmpty)
              const _EmptyNotifications()
            else
              for (final entry in history)
                Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    leading: Icon(
                      entry.opened
                          ? Icons.notifications_none
                          : Icons.notifications_active_outlined,
                      color:
                          entry.opened ? AppTheme.textSecondary : AppTheme.accent,
                    ),
                    title: Text(
                      entry.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: Text(
                      '${entry.body}\n${Format.relative(entry.receivedAt)}',
                      style: const TextStyle(
                        color: AppTheme.textSecondary,
                        fontSize: 11.5,
                        height: 1.4,
                      ),
                    ),
                    isThreeLine: true,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PermissionCard extends StatelessWidget {
  const _PermissionCard({
    required this.configured,
    required this.granted,
    required this.onRequest,
  });

  final bool configured;
  final bool? granted;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final (icon, color, title, body) = switch ((configured, granted)) {
      (false, _) => (
          Icons.cloud_off_outlined,
          AppTheme.textSecondary,
          'Push notifications not configured',
          'This build has no Firebase configuration. The app still tracks giveaways and records notification history locally. See Settings → Build configuration.',
        ),
      (true, true) => (
          Icons.notifications_active_outlined,
          AppTheme.accent,
          'Notifications enabled',
          'You will be alerted when a new verified free-to-keep offer appears.',
        ),
      (true, false) => (
          Icons.notifications_off_outlined,
          AppTheme.warning,
          'Notifications blocked',
          'Android permission is not granted. Enable it to receive giveaway alerts.',
        ),
      (true, null) => (
          Icons.notifications_none,
          AppTheme.textSecondary,
          'Checking permission…',
          'Reading Android notification permission state.',
        ),
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 26),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    body,
                    style: const TextStyle(
                      color: AppTheme.textSecondary,
                      fontSize: 12,
                      height: 1.5,
                    ),
                  ),
                  if (configured && granted != true) ...[
                    const SizedBox(height: 12),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppTheme.accent,
                        foregroundColor: const Color(0xFF0E1014),
                        textStyle: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                        ),
                      ),
                      onPressed: onRequest,
                      child: const Text('Enable notifications'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StorePrefTile extends StatefulWidget {
  const _StorePrefTile({required this.store, required this.onChanged});

  final GameStore store;
  final ValueChanged<bool> onChanged;

  @override
  State<_StorePrefTile> createState() => _StorePrefTileState();
}

class _StorePrefTileState extends State<_StorePrefTile> {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final local = AppScope.of(context).repository.local;
      if (mounted) {
        setState(() => _enabled = local.isStoreEnabled(widget.store));
      }
    });
  }

  Future<void> _toggle(bool value) async {
    final scope = AppScope.of(context);
    await scope.repository.local.setStoreEnabled(widget.store, value);
    await scope.push.setStoreEnabled(widget.store.id, value);
    if (!mounted) return;
    setState(() => _enabled = value);
    widget.onChanged(value);
  }

  @override
  Widget build(BuildContext context) {
    final enabled = _enabled ?? true;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: SwitchListTile(
        value: enabled,
        onChanged: _toggle,
        activeThumbColor: AppTheme.accent,
        title: Text(
          widget.store.label,
          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
        ),
        subtitle: Text(
          enabled ? 'Alerts on' : 'Alerts off',
          style: const TextStyle(
            color: AppTheme.textSecondary,
            fontSize: 11.5,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      ),
    );
  }
}

class _EmptyNotifications extends StatelessWidget {
  const _EmptyNotifications();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 32),
      child: Column(
        children: [
          Icon(Icons.notifications_none,
              size: 42, color: AppTheme.textSecondary),
          SizedBox(height: 12),
          Text(
            'No notifications yet',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
          ),
          SizedBox(height: 6),
          Text(
            'Alerts about new free-to-keep games will show up here.',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 12,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
