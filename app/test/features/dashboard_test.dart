import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/app.dart';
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
  setUpAll(() {
    HttpOverrides.global = FakeImageHttpOverrides(const {});
  });

  tearDownAll(() {
    HttpOverrides.global = null;
  });
}

/// Scrolls [finder] into view (cards sit below the fold on the default
/// 800x600 test surface) and taps it.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<OfferRepository> buildRepo(List<GameOffer> offers) async {
  SharedPreferences.setMockInitialValues({});
  final local = await LocalStore.load();
  final repo = OfferRepository(
    local: local,
    directApi: FakeDirectStoreApi(offers),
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
    expect(find.text('Upcoming offers'), findsOneWidget);
    expect(find.text('Starfall Tactics'), findsWidgets);
    // Countdown is live.
    expect(find.textContaining('left'), findsWidgets);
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
    await tester.pumpAndSettle();

    expect(find.text('Claim on Epic Games Store'), findsOneWidget);
    expect(find.text('Verification'), findsOneWidget);

    await tapVisible(tester, find.text('Claim on Epic Games Store'));
    await tester.pumpAndSettle();
    expect(launcher.opened.single, celestia.claimUrl);
  });

  testWidgets('empty state appears when no offers exist', (tester) async {
    final repo = await buildRepo([]);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    expect(find.textContaining('No giveaways found'), findsOneWidget);
    expect(find.text('Retry'), findsOneWidget);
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
