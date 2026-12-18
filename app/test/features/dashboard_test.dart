import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/app.dart';
import 'package:gamedrop/features/details/game_details_screen.dart';
import 'package:gamedrop/data/api/direct_store_api.dart';
import 'package:gamedrop/data/local/local_store.dart';
import 'package:gamedrop/data/models/game_offer.dart';
import 'package:gamedrop/data/offer_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fakes.dart';
import '../helpers/fixtures.dart';
import '../screenshots/screenshot_support.dart';

/// Serves cover images from the fake HTTP client so tests never touch the
/// network and never leave image loads pending.
void installFakeImageHttp() {
  setUpAll(() async {
    final celestiaJpg = await File('test/covers/celestia.jpg').readAsBytes();
    final driftlandJpg = await File('test/covers/driftland.jpg').readAsBytes();
    final echoesJpg = await File('test/covers/echoes.jpg').readAsBytes();
    final starfallJpg = await File('test/covers/starfall.jpg').readAsBytes();
    HttpOverrides.global = FakeImageHttpOverrides({
      'https://covers.gamedrop.test/celestia.jpg': celestiaJpg,
      'https://covers.gamedrop.test/driftland.jpg': driftlandJpg,
      'https://covers.gamedrop.test/echoes.jpg': echoesJpg,
      'https://covers.gamedrop.test/starfall.jpg': starfallJpg,
    });
  });

  tearDownAll(() {
    HttpOverrides.global = null;
  });
}

/// Scrolls [finder] into view (lazy lists build children on demand and
/// cards sit below the fold on the default 800x600 test surface) and taps it.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    await tester.dragUntilVisible(
      finder,
      find.byType(Scrollable).first,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  final target = finder.hitTestable();
  expect(target, findsOneWidget, reason: 'tap target is not hit-testable');
  await tester.tap(target);
  await tester.pumpAndSettle();
}

/// Opens [offer] through a direct route push: the claim-button behaviour
/// under test does not depend on card tapping.
Future<void> openDetailsDirect(
  WidgetTester tester,
  OfferRepository repo,
  GameOffer offer, {
  FakeStoreLinkLauncher? launcher,
}) async {
  await tester.pumpWidget(appWith(repo, launcher: launcher));
  await tester.pumpAndSettle();
  tester.state<NavigatorState>(find.byType(Navigator).first).push(
        MaterialPageRoute<void>(
          builder: (_) => GameDetailsScreen(offer: offer),
        ),
      );
  await tester.pumpAndSettle();
}

Future<OfferRepository> buildRepo(
  List<GameOffer> offers, {
  DirectStoreApi? direct,
}) async {
  SharedPreferences.setMockInitialValues({});
  final local = await LocalStore.load();
  final repo = OfferRepository(
    local: local,
    directApi: direct ?? FakeDirectStoreApi(offers),
  );
  repo.loadFromCache();
  await local.saveOffers(offers);
  repo.loadFromCache();
  return repo;
}

Widget appWith(OfferRepository repo, {FakePushService? push, FakeStoreLinkLauncher? launcher}) {
  return GameDropApp(
    repository: repo,
    push: push ?? FakePushService(),
    launcher: launcher ?? FakeStoreLinkLauncher(),
  );
}

void main() {
  installFakeImageHttp();

  testWidgets('renders active giveaways, upcoming and newly discovered',
      (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await tester.pumpWidget(appWith(repo));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();

    expect(find.text('GameDrop'), findsOneWidget);
    expect(find.text('Active giveaways'), findsOneWidget);
    expect(find.text('Celestia: Void Runners'), findsWidgets);
    // Countdown is live.
    expect(find.textContaining('left'), findsWidgets);
    // The upcoming section sits below the fold of the default test
    // surface and is built lazily: scroll it into existence first.
    await tester.dragUntilVisible(
      find.text('Upcoming offers'),
      find.byType(Scrollable).first,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Upcoming offers'), findsOneWidget,
        reason:
            'repo offers: ${repo.offers.map((o) => '${o.title}:${o.status.name}').toList()}');
    expect(find.text('Starfall Tactics'), findsWidgets);
  });

  testWidgets('store filter narrows the dashboard', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Steam'));
    await tester.pumpAndSettle();

    expect(find.text('Celestia: Void Runners'), findsNothing);
    expect(find.text('Driftland: The Magic Revival'), findsWidgets);
  });

  testWidgets('search filters by title', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'echoes');
    await tester.pumpAndSettle();

    expect(find.text('Echoes of the Deep'), findsWidgets);
    expect(find.text('Celestia: Void Runners'), findsNothing);
  });

  testWidgets('tapping a card opens details with Claim button',
      (tester) async {
    final repo = await buildRepo(fixtureOffers);
    final launcher = FakeStoreLinkLauncher();
    await tester.pumpWidget(appWith(repo, launcher: launcher));
    await tester.pumpAndSettle();

    await tapVisible(tester, find.text('Celestia: Void Runners').first);
    if (find.byType(GameDetailsScreen).evaluate().isEmpty) {
      // Retry once: a tap can land while cover images are still settling.
      await tapVisible(tester, find.text('Celestia: Void Runners').first);
    }
    expect(find.byType(GameDetailsScreen), findsOneWidget,
        reason: 'the details route should open after tapping the card');

    await tester.dragUntilVisible(
      find.text('Claim on Epic Games Store'),
      find.byType(Scrollable).first,
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(find.text('Claim on Epic Games Store'), findsOneWidget);
    expect(find.text('Verification'), findsOneWidget);

    await tapVisible(tester, find.text('Claim on Epic Games Store'));
    await tester.pumpAndSettle();
    expect(launcher.opened.single, celestia.claimUrl);
  });

  testWidgets('empty state distinguishes checked-empty from failures',
      (tester) async {
    // Checked OK, nothing qualifying: no scary error copy.
    final repo = await buildRepo([]);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    expect(
        find.textContaining('No qualifying giveaways'), findsOneWidget);
    expect(find.textContaining('checked successfully'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('offline empty state names the failing sources', (tester) async {
    final repo = await buildRepo([], direct: FailingDirectStoreApi());
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    expect(find.textContaining('Stores could not be reached'), findsOneWidget);
    expect(find.textContaining('network unreachable'), findsWidgets);
    expect(find.text('Retry'), findsOneWidget);
  });

  testWidgets('search with no matches shows a filter-specific empty state',
      (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'zzz-no-such-game');
    await tester.pumpAndSettle();
    expect(find.textContaining('No matching giveaways'), findsOneWidget);
  });

  testWidgets('manual Refresh button triggers a new scan and shows offers',
      (tester) async {
    final direct = FakeDirectStoreApi([]);
    final repo = await buildRepo([], direct: direct);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();
    expect(find.textContaining('No qualifying giveaways'), findsOneWidget);
    final scansAfterLaunch = direct.calls;

    // The store now has a giveaway; the manual button picks it up.
    direct.offers.add(celestia);
    await tapVisible(tester, find.byTooltip('Refresh giveaways'));
    await tester.pumpAndSettle();

    expect(direct.calls, greaterThan(scansAfterLaunch));
    expect(find.text('Celestia: Void Runners'), findsWidgets);
  });

  testWidgets('partial source failure shows a labelled banner with retry',
      (tester) async {
    final direct = FakeDirectStoreApi(
      [celestia],
      failures: {'Steam': 'network unreachable'},
    );
    final repo = await buildRepo([celestia], direct: direct);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    expect(find.text('Celestia: Void Runners'), findsWidgets);
    expect(find.textContaining('Steam: network unreachable'), findsOneWidget);
    expect(find.text('Retry'), findsWidgets); // banner retry + empty retry
  });

  testWidgets('bottom navigation switches tabs', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();
    expect(find.text('History'), findsWidgets);
    expect(find.textContaining('games discovered'), findsOneWidget);

    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();
    expect(find.text('Notification history'), findsOneWidget);

    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Direct store scan'), findsOneWidget);
  });

  testWidgets('history lists expired offers', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    await tester.tap(find.text('History'));
    await tester.pumpAndSettle();

    expect(find.text('Expired giveaways'), findsOneWidget);
    expect(find.text('Neon Drift City'), findsWidgets);
  });

  testWidgets('notification preferences toggle and persist', (tester) async {
    final repo = await buildRepo(fixtureOffers);
    final push = FakePushService();
    await tester.pumpWidget(appWith(repo, push: push));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Alerts'));
    await tester.pumpAndSettle();

    expect(find.text('Stores to notify'), findsOneWidget);
    final epicSwitch = find.byType(Switch).first;
    await tapVisible(tester, epicSwitch);
    await tester.pumpAndSettle();

    expect(push.topics['epic'], isFalse);
    expect(repo.local.isStoreEnabled(GameStore.epic), isFalse);
  });
}
