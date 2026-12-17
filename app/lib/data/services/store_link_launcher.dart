import 'package:url_launcher/url_launcher.dart' as launcher;

/// Opens official store claim pages. Injected so widget tests never touch
/// the platform channel.
abstract class StoreLinkLauncher {
  Future<bool> open(String url);
}

class UrlLauncherStoreLinkLauncher implements StoreLinkLauncher {
  const UrlLauncherStoreLinkLauncher();

  @override
  Future<bool> open(String url) async {
    if (url.isEmpty) return false;
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    try {
      return await launcher.launchUrl(
        uri,
        mode: launcher.LaunchMode.externalApplication,
      );
    } catch (_) {
      return false;
    }
  }
}
