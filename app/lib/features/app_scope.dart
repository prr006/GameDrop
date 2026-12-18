import 'package:flutter/widgets.dart';

import '../data/offer_repository.dart';
import '../data/services/push_service.dart';
import '../data/services/store_link_launcher.dart';

/// Simple dependency injection for the app tree.
class AppScope extends InheritedWidget {
  const AppScope({
    super.key,
    required this.repository,
    required this.push,
    required this.launcher,
    required super.child,
  });

  final OfferRepository repository;
  final PushService push;
  final StoreLinkLauncher launcher;

  static AppScope of(BuildContext context) {
    final scope = context.dependOnInheritedWidgetOfExactType<AppScope>();
    assert(scope != null, 'AppScope is missing above this context');
    return scope!;
  }

  @override
  bool updateShouldNotify(AppScope oldWidget) =>
      repository != oldWidget.repository ||
      push != oldWidget.push ||
      launcher != oldWidget.launcher;
}
