import 'package:material_ui/material_ui.dart';

import 'app.dart';
import 'core/config.dart';
import 'data/api/supabase_api.dart';
import 'data/local/local_store.dart';
import 'data/offer_repository.dart';
import 'data/services/fcm_push_service.dart';
import 'data/services/push_service.dart';
import 'data/services/store_link_launcher.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final local = await LocalStore.load();
  final repository = OfferRepository(
    local: local,
    cloudApi: AppConfig.hasSupabase
        ? SupabaseOfferApi(
            baseUrl: AppConfig.supabaseUrl,
            anonKey: AppConfig.supabaseAnonKey,
          )
        : null,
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
  ));
}
