import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/api/direct_store_api.dart';
import 'package:gamedrop/data/local/local_store.dart';
import 'package:gamedrop/data/models/game_offer.dart';
import 'package:gamedrop/data/offer_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fakes.dart';
import '../screenshots/screenshot_support.dart';
import 'dashboard_test.dart' show appWith, tapVisible;

GameOffer offer({
  String fingerprint = 'epic:celestial',
  String title = 'Celestial',
  GameStore store = GameStore.epic,
  OfferStatus status = OfferStatus.active,
  DateTime? endsAt,
  DateTime? discoveredAt,
  List<String> discoverySources = const ['epic'],
  OfferOrigin source = OfferOrigin.epic,
}) =>
    GameOffer(
      fingerprint: fingerprint,
      store: store,
      title: title,
      claimUrl: 'https://store.epicgames.com/p/${fingerprint.split(':').last}',
      source: source,
      discoveredAt: discoveredAt ?? DateTime.utc(2026, 12, 17),
      endsAt: endsAt,
      status: status,
      verification: VerificationStatus.verified,
      discoverySources: discoverySources,
    );

Future<OfferRepository> repoWith(List<GameOffer> offers) async {
  SharedPreferences.setMockInitialValues({});
  final local = await LocalStore.load();
  final repo = OfferRepository(
    local: local,
    directApi: FakeDirectStoreApi(offers),
  );
  await local.saveOffers(offers);
  repo.loadFromCache();
  return repo;
}

void main() {
  setUpAll(() async {
    HttpOverrides.global = FakeImageHttpOverrides({});
  });

  tearDownAll(() {
    HttpOverrides.global = null;
  });

  testWidgets('discovery-source filter narrows the feed', (tester) async {
    final repo = await repoWith([
      offer(),
      offer(
        fingerprint: 'gog:driftland',
        title: 'Driftland',
        store: GameStore.gog,
        discoverySources: const ['isthereanydeal'],
        source: OfferOrigin.itad,
      ),
    ]);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    expect(find.text('Celestial'), findsWidgets);
    expect(find.text('Driftland'), findsWidgets);

    await tapVisible(tester, find.text('IsThereAnyDeal'));
    expect(find.text('Celestial'), findsNothing);
    expect(find.text('Driftland'), findsWidgets);

    await tapVisible(tester, find.text('All sources'));
    expect(find.text('Celestial'), findsWidgets);
  });

  testWidgets('recently expired offers get their own section',
      (tester) async {
    final repo = await repoWith([
      offer(),
      offer(
        fingerprint: 'steam:old-one',
        title: 'Old One',
        store: GameStore.steam,
        status: OfferStatus.expired,
        endsAt: DateTime.utc(2026, 12, 16),
      ),
    ]);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();

    expect(find.text('Active giveaways'), findsOneWidget);
    await tapVisible(tester, find.text('Recently expired'));
    expect(find.text('Old One'), findsWidgets);
  });

  testWidgets('last successful scan is shown in the header', (tester) async {
    final repo = await repoWith([offer()]);
    // The dashboard refreshes once on load; a successful scan stamps the
    // timestamp shown in the header.
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();
    expect(find.textContaining('Last successful scan'), findsOneWidget);
    expect(find.textContaining('No successful scan yet'), findsNothing);
    expect(repo.lastSuccessfulScan, isNotNull);
  });

  testWidgets('details show discovery attribution and the source link',
      (tester) async {
    final attributed = offer(
      discoverySources: const ['isthereanydeal'],
      source: OfferOrigin.itad,
    ).copyWith();
    final repo = await repoWith([
      GameOffer(
        fingerprint: attributed.fingerprint,
        store: attributed.store,
        title: attributed.title,
        claimUrl: attributed.claimUrl,
        source: OfferOrigin.itad,
        discoveredAt: attributed.discoveredAt,
        verification: VerificationStatus.verified,
        discoverySources: const ['isthereanydeal'],
        sourceUrl: 'https://isthereanydeal.com/giveaways/42/',
      ),
    ]);
    await tester.pumpWidget(appWith(repo));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.text('Celestial').first);
    expect(find.text('Discovered through'), findsOneWidget);
    expect(find.text('IsThereAnyDeal'), findsWidgets);
    expect(find.text('https://isthereanydeal.com/giveaways/42/'), findsOneWidget);
    expect(find.text('Claim on Epic Games Store'), findsOneWidget);
  });
}
