import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/api/direct_store_api.dart';
import 'package:gamedrop/data/api/isthereanydeal_api.dart';
import 'package:gamedrop/data/local/local_store.dart';
import 'package:gamedrop/data/models/game_offer.dart';
import 'package:gamedrop/data/offer_repository.dart';
import 'package:gamedrop/data/services/local_notification_service.dart';
import 'package:gamedrop/data/services/notification_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/fakes.dart';

/// A discovery-source scanner returning a fixed set of offers, or throwing.
class FakeScanner implements OfferScanner {
  FakeScanner(this.name, this.offers, {this.error});
  final String name;
  final List<GameOffer> offers;
  final String? error;

  @override
  Future<DirectScanResult> fetchOffers() async {
    if (error != null) throw Exception(error);
    return DirectScanResult(offers: offers, reports: [
      SourceReport(name, state: SourceState.ok, offerCount: offers.length),
    ]);
  }
}

class RecordingNotifications implements LocalNotificationService {
  final List<AppNotificationEvent> shown = [];
  bool enabled = true;

  @override
  bool get isEnabled => enabled;

  @override
  String get statusLabel => enabled ? 'system notifications enabled' : 'off';

  @override
  Future<bool> initialize() async => enabled;

  @override
  Future<bool> requestPermission() async => enabled;

  @override
  Future<void> show(AppNotificationEvent event, {String? payload}) async {
    shown.add(event);
  }

  @override
  Future<String?> launchedPayload() async => null;
}

GameOffer verifiedOffer({
  String fingerprint = 'epic:celestial',
  String title = 'Celestial',
  String claimUrl = 'https://store.epicgames.com/p/celestial',
  GameStore store = GameStore.epic,
  List<String> discoverySources = const ['epic'],
  OfferOrigin source = OfferOrigin.epic,
}) =>
    GameOffer(
      fingerprint: fingerprint,
      store: store,
      title: title,
      claimUrl: claimUrl,
      source: source,
      discoveredAt: DateTime.utc(2026, 12, 17),
      verification: VerificationStatus.verified,
      discoverySources: discoverySources,
    );

GameOffer hintOffer({
  String fingerprint = 'gog:celestial',
  String title = 'Celestial',
  String claimUrl = 'https://www.gog.com/game/celestial',
  bool mystery = false,
  GameStore store = GameStore.gog,
  List<String> discoverySources = const ['isthereanydeal'],
}) =>
    GameOffer(
      fingerprint: fingerprint,
      store: store,
      title: title,
      claimUrl: claimUrl,
      source: OfferOrigin.itad,
      discoveredAt: DateTime.utc(2026, 12, 17),
      verification: VerificationStatus.unverified,
      discoverySources: discoverySources,
      mystery: mystery,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LocalStore local;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    local = await LocalStore.load();
  });

  test('aggregator and store records merge with combined attribution',
      () async {
    final repo = OfferRepository(
      local: local,
      directApi: FakeDirectStoreApi([
        verifiedOffer(
          title: 'Celestial',
          claimUrl: 'https://www.gog.com/game/celestial',
          store: GameStore.gog,
          discoverySources: const ['gog'],
          source: OfferOrigin.gog,
        ),
      ]),
      scanners: [FakeScanner('IsThereAnyDeal', [hintOffer()])],
    );
    final result = await repo.refresh();
    expect(result.offers, hasLength(1));
    final merged = result.offers.single;
    expect(merged.isVerified, isTrue);
    expect(merged.discoverySources,
        containsAll(['gog', 'isthereanydeal']));
    expect(result.sourceStatus['IsThereAnyDeal'], contains('ok'));
  });

  test('mystery placeholders merge into the revealed record', () async {
    // Run 1: only the aggregator knows of a mystery giveaway.
    final first = OfferRepository(
      local: local,
      directApi: FakeDirectStoreApi(const []),
      scanners: [
        FakeScanner('IsThereAnyDeal', [
          hintOffer(
            fingerprint: 'epic:mystery-three',
            title: 'Mystery Game 3',
            claimUrl: 'https://store.epicgames.com/p/mystery-three',
            store: GameStore.epic,
            mystery: true,
          ),
        ]),
      ],
    );
    await first.refresh();
    expect(first.offers.single.mystery, isTrue);
    expect(first.offers.single.displayTitle, 'Undisclosed — Mystery Giveaway');

    // Run 2: the store reveals the real title at the same product URL.
    final second = OfferRepository(
      local: local,
      directApi: FakeDirectStoreApi([
        verifiedOffer(
          fingerprint: 'epic:mystery-three',
          title: 'Neon Drift City',
          claimUrl: 'https://store.epicgames.com/p/mystery-three',
          discoverySources: const ['epic'],
        ),
      ]),
    );
    second.loadFromCache();
    final result = await second.refresh();
    expect(result.offers, hasLength(1));
    final merged = result.offers.single;
    expect(merged.title, 'Neon Drift City');
    expect(merged.mystery, isFalse);
    expect(merged.discoverySources, containsAll(['epic', 'isthereanydeal']));
  });

  test('a failing scanner is labelled and never empties the feed', () async {
    final repo = OfferRepository(
      local: local,
      directApi: FakeDirectStoreApi([verifiedOffer()]),
      scanners: [FakeScanner('IsThereAnyDeal', const [], error: 'timeout')],
    );
    final result = await repo.refresh();
    expect(result.offers, hasLength(1));
    expect(result.errors.single, contains('scanner:'));
    expect(result.anySourceOk, isTrue);
  });

  test('notifications fire once per offer and land in history', () async {
    final notifications = RecordingNotifications();
    final repo = OfferRepository(
      local: local,
      directApi: FakeDirectStoreApi([verifiedOffer()]),
      scanners: const [],
      notifications: notifications,
    );
    final first = await repo.refresh();
    expect(first.notificationsSent, 1);
    expect(notifications.shown.single.kind, NotificationCategories.newGiveaways);
    expect(local.loadNotificationHistory(), hasLength(1));

    final second = await repo.refresh();
    expect(second.notificationsSent, 0);
    expect(notifications.shown, hasLength(1));
  });

  test('aggregator-only records never notify until verified', () async {
    final notifications = RecordingNotifications();
    final repo = OfferRepository(
      local: local,
      directApi: FakeDirectStoreApi(const []),
      scanners: [FakeScanner('IsThereAnyDeal', [hintOffer()])],
      notifications: notifications,
    );
    final result = await repo.refresh();
    expect(result.offers, hasLength(1));
    expect(result.notificationsSent, 0);
    expect(notifications.shown, isEmpty);
  });

  test('last successful scan timestamp updates', () async {
    final repo = OfferRepository(
      local: local,
      directApi: FakeDirectStoreApi([verifiedOffer()]),
    );
    expect(local.lastSuccessfulScan, isNull);
    await repo.refresh();
    expect(repo.lastSuccessfulScan, isNotNull);
  });

  test('affiliate claim URLs decode to official store pages before display',
      () {
    expect(
      ItadApi.officialTarget(
          'https://dpbolvw.net/click?url=https%3A%2F%2Fstore.steampowered.com%2Fapp%2F42'),
      'https://store.steampowered.com/app/42',
    );
    expect(ItadApi.hostMatches('https://www.humblebundle.com/x', GameStore.humble),
        isTrue);
  });
}
