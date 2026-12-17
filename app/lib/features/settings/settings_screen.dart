import 'package:material_ui/material_ui.dart';

import '../../core/app_theme.dart';
import '../../core/config.dart';
import '../app_scope.dart';

/// Settings: data source and build configuration (transparent about what
/// is live and what is not configured), push status and about info.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  String? _fcmToken;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadToken());
  }

  Future<void> _loadToken() async {
    final push = AppScope.of(context).push;
    final token = await push.getToken();
    if (mounted) setState(() => _fcmToken = token);
  }

  @override
  Widget build(BuildContext context) {
    final push = AppScope.of(context).push;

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
            const _GroupTitle('Data source'),
            const SizedBox(height: 8),
            _StatusCard(
              icon: AppConfig.hasSupabase
                  ? Icons.cloud_done_outlined
                  : Icons.public,
              color: AppConfig.hasSupabase ? AppTheme.accent : AppTheme.info,
              title: AppConfig.dataSourceLabel,
              body: AppConfig.hasSupabase
                  ? 'Live feed from your GameDrop Supabase project, merged with direct official store scans.'
                  : 'No Supabase project configured. The app scans official store APIs directly (Epic free-game promotions and GOG free titles).',
            ),
            const SizedBox(height: 18),
            const _GroupTitle('Push notifications'),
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
                  : 'Build with --dart-define=FCM_PROJECT_ID, FCM_API_KEY, FCM_APP_ID and FCM_SENDER_ID (see README) to enable push. Nothing is faked without it.',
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
                  'Full games you can permanently keep. Free-to-play titles, demos, trials, free weekends, ordinary discounts, subscription-only games, DLC and expired offers are excluded. Offers are verified against official store data before they appear as active.',
            ),
            const SizedBox(height: 18),
            const _GroupTitle('About'),
            const SizedBox(height: 8),
            const _StatusCard(
              icon: Icons.info_outline,
              color: AppTheme.textSecondary,
              title: 'GameDrop 1.0.0 (build 1)',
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
  const _GroupTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800),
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
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color, size: 24),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 13.5,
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
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
