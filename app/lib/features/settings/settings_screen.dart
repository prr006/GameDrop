import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/config.dart';
import '../../core/format.dart';
import '../app_scope.dart';

/// Settings: data sources + scan health, notification configuration
/// (honest status — nothing is faked), optional IsThereAnyDeal key,
/// qualification rules and about info.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _fcmToken;
  final TextEditingController _itadKey = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadToken();
      _itadKey.text = AppScope.of(context).repository.local.itadApiKey;
    });
  }

  @override
  void dispose() {
    _itadKey.dispose();
    super.dispose();
  }

  Future<void> _loadToken() async {
    final push = AppScope.of(context).push;
    final token = await push.getToken();
    if (mounted) setState(() => _fcmToken = token);
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final push = scope.push;
    final repo = scope.repository;
    final local = repo.local;
    final notifications = repo.notifications;

    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            const Text(
              'Settings',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 18),
            const _GroupTitle('Data sources & scan health'),
            const SizedBox(height: 8),
            _StatusCard(
              icon: AppConfig.hasSupabase
                  ? Icons.cloud_done_outlined
                  : Icons.public,
              color: AppConfig.hasSupabase ? AppTheme.accent : AppTheme.info,
              title: AppConfig.dataSourceLabel,
              body: AppConfig.hasSupabase
                  ? 'Live feed from your GameDrop Supabase project, merged with direct official store scans and discovery sources.'
                  : 'No Supabase project configured. The app scans official store APIs directly (Epic, Steam, GOG), plus the configured discovery sources.',
            ),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      repo.lastSuccessfulScan == null
                          ? 'No successful scan yet'
                          : 'Last successful scan: ${Format.relative(repo.lastSuccessfulScan, now: OfferRepository.now())}',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textSecondary,
                      ),
                    ),
                    if (repo.sourceStatus.isEmpty)
                      const Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                          'No sources scanned yet — pull to refresh on the dashboard.',
                          style: TextStyle(
                              fontSize: 12, color: AppTheme.textSecondary),
                        ),
                      ),
                    for (final entry in repo.sourceStatus.entries) ...[
                      const Divider(height: 18),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            entry.value.startsWith('ok')
                                ? Icons.check_circle_outline
                                : Icons.error_outline,
                            size: 16,
                            color: entry.value.startsWith('ok')
                                ? AppTheme.accent
                                : AppTheme.danger,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${Format.sourceName(entry.key)} — ${entry.value}',
                              style: const TextStyle(fontSize: 12, height: 1.4),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            const _StatusCard(
              icon: Icons.travel_explore_outlined,
              color: AppTheme.info,
              title: 'Discovery sources',
              body:
                  'IsThereAnyDeal giveaways API (primary aggregator, attribution shown on every offer), official Epic and GOG news RSS (announcement hints only — never notified until a store scan confirms them), and direct Epic/Steam/GOG store scans for verification and fallback.\n\n'
                  'GG.deals is not integrated: its documented API has no giveaway endpoint and its terms require linking to GG.deals rather than official store pages. GamerPower is not used: its published guidelines exclude permanent free-to-keep games.',
            ),
            const SizedBox(height: 18),
            const _GroupTitle('IsThereAnyDeal API key (optional)'),
            const SizedBox(height: 8),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Register at isthereanydeal.com/apps/my/ and paste your key to enable aggregator discovery on this device. Leave empty to keep it off — the source then reports "api key not configured" instead of pretending to scan.',
                      style: TextStyle(
                          fontSize: 12,
                          height: 1.5,
                          color: AppTheme.textSecondary),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: _itadKey,
                      obscureText: true,
                      decoration: const InputDecoration(
                        labelText: 'ITAD API key',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    FilledButton.icon(
                      onPressed: () async {
                        await local.setItadApiKey(_itadKey.text);
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'IsThereAnyDeal key saved. It is used on the next refresh.'),
                            duration: Duration(seconds: 3),
                          ),
                        );
                      },
                      icon: const Icon(Icons.save_outlined, size: 18),
                      label: const Text('Save key'),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 18),
            const _GroupTitle('Notifications'),
            const SizedBox(height: 8),
            _StatusCard(
              icon: notifications.isEnabled
                  ? Icons.notifications_active_outlined
                  : Icons.notifications_off_outlined,
              color: notifications.isEnabled ? AppTheme.accent : AppTheme.warning,
              title: notifications.isEnabled
                  ? 'System notifications enabled'
                  : 'System notifications: ${notifications.statusLabel}',
              body: notifications.isEnabled
                  ? 'Alerts appear as Android notifications and in the in-app history. Tapping one opens the offer details.'
                  : 'Enable the permission to get alerts when the app is closed. Without it, alerts are still recorded in the in-app notification history. Note: without Firebase configured, background *push* is unavailable and checks only run while the app is open.',
            ),
            if (!notifications.isEnabled) ...[
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () async {
                  await notifications.initialize();
                  await notifications.requestPermission();
                  if (mounted) setState(() {});
                },
                icon: const Icon(Icons.notifications_outlined, size: 18),
                label: const Text('Enable system notifications'),
              ),
            ],
            const SizedBox(height: 12),
            Card(
              child: Column(
                children: [
                  for (final category in const [
                    'new',
                    'revealed',
                    'expiring',
                    'claimable',
                  ])
                    SwitchListTile(
                      dense: true,
                      title: Text(
                        [
                          'New giveaways',
                          'Mystery game reveals',
                          'Ending soon',
                          'Now claimable',
                        ][const ['new', 'revealed', 'expiring', 'claimable']
                            .indexOf(category)],
                        style: const TextStyle(fontSize: 13.5),
                      ),
                      value: local.isCategoryEnabled(category),
                      onChanged: (value) async {
                        await local.setCategoryEnabled(category, value);
                        if (mounted) setState(() {});
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            _StatusCard(
              icon: push.isConfigured
                  ? Icons.notifications_active_outlined
                  : Icons.notifications_off_outlined,
              color: push.isConfigured ? AppTheme.accent : AppTheme.warning,
              title: push.isConfigured
                  ? 'Firebase Cloud Messaging configured'
                  : 'Firebase Cloud Messaging not configured',
              body: push.isConfigured
                  ? 'Project: ${AppConfig.fcmProjectId}'
                  : 'Build with --dart-define=FCM_PROJECT_ID, FCM_API_KEY, FCM_APP_ID and FCM_SENDER_ID (see README) to enable server push. Nothing is faked without it.',
            ),
            if (_fcmToken != null) ...[
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Device FCM token',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _fcmToken!,
                        style: const TextStyle(
                          fontSize: 10.5,
                          height: 1.5,
                          fontFamily: 'monospace',
                          color: AppTheme.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 18),
            const _GroupTitle('Qualification rules'),
            const SizedBox(height: 8),
            const _StatusCard(
              icon: Icons.rule_outlined,
              color: AppTheme.info,
              title: 'Free-to-keep only',
              body:
                  'Full games you can permanently keep. Free-to-play titles, demos, trials, playtests, free weekends, ordinary discounts, subscription-only games, DLC, in-game loot, sweepstakes and expired offers are excluded. Mystery giveaways appear as "Undisclosed — Mystery Giveaway" until the official store reveals the game. Deadlines are only shown when a source confirms them.',
            ),
            const SizedBox(height: 18),
            const _GroupTitle('About'),
            const SizedBox(height: 8),
            const _StatusCard(
              icon: Icons.info_outline,
              color: AppTheme.textSecondary,
              title: 'GameDrop 1.1.0 (build 3)',
              body:
                  'A cloud-powered free-to-keep PC game giveaway tracker. Claiming always happens on the official store — GameDrop never accesses your accounts.',
            ),
          ],
        ),
      ),
    );
  }
}

class _GroupTitle extends StatelessWidget {
  const _GroupTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.8,
        color: AppTheme.textSecondary,
      ),
    );
  }
}

class _StatusCard extends StatelessWidget {
  const _StatusCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    body,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.5,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
