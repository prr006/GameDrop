import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/config.dart';
import 'data/api/isthereanydeal_api.dart';
import 'data/api/store_news_rss_api.dart';
import 'data/api/supabase_api.dart';
import 'data/local/local_store.dart';
import 'data/offer_repository.dart';
import 'data/services/fcm_push_service.dart';
import 'data/services/local_notification_service.dart';
import 'data/services/push_service.dart';
import 'data/services/store_link_launcher.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final local = await LocalStore.load();

  // Local notification fallback (and primary on-device alert channel).
  // Without permission or plugin support it reports itself honestly as
  // disabled — nothing is ever faked.
  final localNotifications = SystemLocalNotificationService();
  await localNotifications.initialize();
  if (!localNotifications.isEnabled) {
    await localNotifications.requestPermission();
  }

  final repository = OfferRepository(
    local: local,
    cloudApi: AppConfig.hasSupabase
        ? SupabaseOfferApi(
            baseUrl: AppConfig.supabaseUrl,
            anonKey: AppConfig.supabaseAnonKey,
          )
        : null,
    scanners: [
      // Optional aggregator: users add their own IsThereAnyDeal key in
      // Settings → Sources (the CI/backend uses the ITAD_API_KEY secret).
      ItadApi(apiKey: local.itadApiKey),
      // Official store news RSS feeds (hint candidates, unverified).
      RssHintApi(),
    ],
    notifications: localNotifications,
  );
  // Offline-first: show cached offers immediately, then refresh.
  repository.loadFromCache();

  PushService push;
  if (AppConfig.hasFcm) {
    final fcm = FcmPushService();
    try {
      await fcm.initialize();
      push = fcm;
    } catch (_) {
      // Firebase failed to initialize (bad config) — never fake push.
      push = const DisabledPushService();
    }
  } else {
    push = const DisabledPushService();
  }

  runApp(GameDropApp(
    repository: repository,
    push: push,
    launcher: const UrlLauncherStoreLinkLauncher(),
    localNotifications: localNotifications,
  ));
}
