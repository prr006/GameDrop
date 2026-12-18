import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/local/local_store.dart';
import 'package:gamedrop/data/models/game_offer.dart';
import 'package:gamedrop/data/services/notification_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

GameOffer offer({
  String fingerprint = 'epic:celestial',
  String title = 'Celestial',
  OfferStatus status = OfferStatus.active,
  VerificationStatus verification = VerificationStatus.verified,
  DateTime? endsAt,
  bool mystery = false,
  GameStore store = GameStore.epic,
}) =>
    GameOffer(
      fingerprint: fingerprint,
      store: store,
      title: title,
      claimUrl: 'https://store.epicgames.com/p/celestial',
      source: OfferOrigin.epic,
      discoveredAt: DateTime.utc(2026, 12, 17),
      endsAt: endsAt,
      status: status,
      verification: verification,
      mystery: mystery,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late LocalStore prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await LocalStore.load();
  });

  const engine = NotificationEngine();

  test('verified active offers notify as new', () {
    final events = engine.compute(
      previous: const [],
      offers: [offer()],
      notifiedKeys: const {},
      prefs: prefs,
      now: DateTime.utc(2026, 12, 17, 18),
    );
    expect(events.single.kind, NotificationCategories.newGiveaways);
    expect(events.single.seenKey, 'new|epic:celestial');
    expect(events.single.title, contains('Celestial'));
  });

  test('previously upcoming offers notify as claimable, not new', () {
    final events = engine.compute(
      previous: [offer(status: OfferStatus.upcoming)],
      offers: [offer()],
      notifiedKeys: const {},
      prefs: prefs,
      now: DateTime.utc(2026, 12, 17, 18),
    );
    expect(events.map((e) => e.kind), ['claimable']);
  });

  test('mystery reveals notify with the real title', () {
    final events = engine.compute(
      previous: [offer(mystery: true, title: 'Mystery Game 3')],
      offers: [offer()],
      notifiedKeys: {'new|epic:celestial'},
      prefs: prefs,
      now: DateTime.utc(2026, 12, 17, 18),
    );
    expect(events.map((e) => e.kind), ['revealed']);
    expect(events.single.body, contains('Celestial'));
  });

  test('expiring only fires with a confirmed end date inside 24h', () {
    List<String> eventsFor(DateTime? endsAt) => engine
        .compute(
          previous: const [],
          offers: [offer(endsAt: endsAt)],
          notifiedKeys: const {},
          prefs: prefs,
          now: DateTime.utc(2026, 12, 17, 18),
        )
        .map((e) => e.kind)
        .toList();
    expect(eventsFor(DateTime.utc(2026, 12, 18, 6)), ['new', 'expiring']);
    expect(eventsFor(DateTime.utc(2026, 12, 25)), ['new']);
    expect(eventsFor(null), ['new']);
  });

  test('the same offer never notifies twice for the same category', () {
    final events = engine.compute(
      previous: const [],
      offers: [offer()],
      notifiedKeys: {'new|epic:celestial'},
      prefs: prefs,
      now: DateTime.utc(2026, 12, 17, 18),
    );
    expect(events, isEmpty);
  });

  test('unverified offers never notify', () {
    final events = engine.compute(
      previous: const [],
      offers: [offer(verification: VerificationStatus.unverified)],
      notifiedKeys: const {},
      prefs: prefs,
      now: DateTime.utc(2026, 12, 17, 18),
    );
    expect(events, isEmpty);
  });

  test('category and store switches are respected', () async {
    await prefs.setCategoryEnabled(NotificationCategories.newGiveaways, false);
    expect(
      engine.compute(
        previous: const [],
        offers: [offer()],
        notifiedKeys: const {},
        prefs: prefs,
        now: DateTime.utc(2026, 12, 17, 18),
      ),
      isEmpty,
    );
    await prefs.setCategoryEnabled(NotificationCategories.newGiveaways, true);
    await prefs.setStoreEnabled(GameStore.epic, false);
    expect(
      engine.compute(
        previous: const [],
        offers: [offer()],
        notifiedKeys: const {},
        prefs: prefs,
        now: DateTime.utc(2026, 12, 17, 18),
      ),
      isEmpty,
    );
  });
}
