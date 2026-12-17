/// Runtime configuration injected at build time with --dart-define.
///
/// Nothing here is a secret: the anon key and FCM client config are the
/// public identifiers of your Firebase/Supabase projects. The service-role
/// key and FCM service-account key stay on the backend only.
class AppConfig {
  AppConfig._();

  // Supabase (GameDrop cloud feed). When unset, the app falls back to
  // direct public store APIs and clearly labels the data source.
  static const String supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String supabaseAnonKey =
      String.fromEnvironment('SUPABASE_ANON_KEY');

  // Firebase Cloud Messaging web/client configuration.
  static const String fcmProjectId = String.fromEnvironment('FCM_PROJECT_ID');
  static const String fcmApiKey = String.fromEnvironment('FCM_API_KEY');
  static const String fcmAppId = String.fromEnvironment('FCM_APP_ID');
  static const String fcmSenderId = String.fromEnvironment('FCM_SENDER_ID');
  static const String fcmMessagingSenderId =
      String.fromEnvironment('FCM_MESSAGING_SENDER_ID');

  static bool get hasSupabase =>
      supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  static bool get hasFcm =>
      fcmProjectId.isNotEmpty && fcmApiKey.isNotEmpty && fcmAppId.isNotEmpty;

  static String get dataSourceLabel {
    if (hasSupabase && hasFcm) return 'GameDrop cloud';
    if (hasSupabase) return 'GameDrop cloud (no push)';
    return 'Direct store scan';
  }
}
