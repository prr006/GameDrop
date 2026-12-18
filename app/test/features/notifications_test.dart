import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/services/push_service.dart';
import 'package:gamedrop/features/details/game_details_screen.dart';

import '../helpers/fakes.dart';
import '../helpers/fixtures.dart';
import 'dashboard_test.dart' show appWith, buildRepo, installFakeImageHttp;

void main() {
  installFakeImageHttp();
  testWidgets('foreground push messages are recorded in history', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    final push = FakePushService();
    await tester.pumpWidget(appWith(repo, push: push));
    await tester.pumpAndSettle();

    push.foreground.add(const PushMessage(
      fingerprint: 'steam:777001',
      title: 'Free to keep: Driftland: The Magic Revival',
      body: 'Free to keep on Steam. Tap to claim.',
      claimUrl: 'https://store.steampowered.com/app/777001/',
      storeId: 'steam',
    ));
    await tester.pumpAndSettle();

    final history = repo.local.loadNotificationHistory();
    expect(history, hasLength(1));
    expect(history.first.title, 'Free to keep: Driftland: The Magic Revival');
  });

  testWidgets('duplicate notifications for the same offer are suppressed',
      (tester) async {
    final repo = await buildRepo(fixtureOffers);
    final push = FakePushService();
    await tester.pumpWidget(appWith(repo, push: push));
    await tester.pumpAndSettle();

    const message = PushMessage(
      fingerprint: 'steam:777001',
      title: 'Free to keep: Driftland: The Magic Revival',
      body: 'Free to keep on Steam. Tap to claim.',
      claimUrl: 'https://store.steampowered.com/app/777001/',
      storeId: 'steam',
    );
    push.foreground.add(message);
    await tester.pumpAndSettle();
    push.foreground.add(message);
    await tester.pumpAndSettle();

    final history = repo.local.loadNotificationHistory();
    expect(history.where((h) => h.fingerprint == 'steam:777001'), hasLength(1));
  });

  testWidgets(
      'opening a notification opens the offer details; claim opens the store',
      (tester) async {
    final repo = await buildRepo(fixtureOffers);
    final push = FakePushService();
    final launcher = FakeStoreLinkLauncher();
    await tester.pumpWidget(appWith(repo, push: push, launcher: launcher));
    await tester.pumpAndSettle();

    push.opened.add(const PushMessage(
      fingerprint: 'gog:1207658691',
      title: 'Free to keep: Echoes of the Deep',
      body: 'Free to keep on GOG. Tap to claim.',
      claimUrl: 'https://www.gog.com/game/echoes_of_the_deep',
      storeId: 'gog',
    ));
    await tester.pumpAndSettle();

    // Tap opens the offer *details* in-app (the store page opens only
    // from the explicit Claim button).
    expect(find.byType(GameDetailsScreen), findsOneWidget);
    expect(launcher.opened, isEmpty);
    final history = repo.local.loadNotificationHistory();
    expect(history.where((h) => h.fingerprint == 'gog:1207658691'),
        hasLength(1));

    await tester.tap(find.text('Claim on GOG'));
    await tester.pumpAndSettle();
    expect(launcher.opened, ['https://www.gog.com/game/echoes_of_the_deep']);
  });

  testWidgets('permission button reflects grant/denial honestly',
      (tester) async {
    final repo = await buildRepo(fixtureOffers);
    final push = FakePushService()..granted = false;
    await tester.pumpWidget(appWith(repo, push: push));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();

    expect(find.text('Notifications blocked'), findsOneWidget);
    await tester.tap(find.text('Enable notifications'));
    await tester.pumpAndSettle();

    expect(push.permissionRequests, ['request']);
    expect(find.text('Notification permission was not granted.'), findsOneWidget);
  });
}
