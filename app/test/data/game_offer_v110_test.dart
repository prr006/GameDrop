import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/models/game_offer.dart';

void main() {
  test('v1.1.0 fields round-trip through JSON', () {
    final offer = GameOffer(
      fingerprint: 'epic:drift-city',
      store: GameStore.epic,
      title: 'Neon Drift City',
      claimUrl: 'https://store.epicgames.com/p/drift-city',
      source: OfferOrigin.itad,
      discoveredAt: DateTime.utc(2026, 12, 17),
      sourceUrl: 'https://isthereanydeal.com/giveaways/42/',
      discoverySources: const ['isthereanydeal', 'epic'],
      lastCheckedAt: DateTime.utc(2026, 12, 17, 18),
      mystery: true,
    );
    final decoded = GameOffer.fromJson(offer.toJson());
    expect(decoded.sourceUrl, offer.sourceUrl);
    expect(decoded.discoverySources, offer.discoverySources);
    expect(decoded.lastCheckedAt, offer.lastCheckedAt);
    expect(decoded.mystery, isTrue);
    expect(decoded.displayTitle, 'Undisclosed — Mystery Giveaway');
  });

  test('older cached payloads without v1.1.0 fields still load', () {
    final decoded = GameOffer.fromJson({
      'fingerprint': 'steam:old',
      'store': 'steam',
      'title': 'Old Cached Game',
      'claim_url': 'https://store.steampowered.com/app/1',
      'source': 'steam',
      'discovered_at': '2026-12-01T10:00:00Z',
    });
    expect(decoded.mystery, isFalse);
    expect(decoded.discoverySources, isEmpty);
    expect(decoded.sourceUrl, isNull);
    expect(decoded.displayTitle, 'Old Cached Game');
  });

  test('copyWith merges provenance and reveal state', () {
    final mystery = GameOffer(
      fingerprint: 'epic:x',
      store: GameStore.epic,
      title: 'Mystery Game 3',
      claimUrl: 'https://store.epicgames.com/p/x',
      source: OfferOrigin.itad,
      discoveredAt: DateTime.utc(2026, 12, 17),
      mystery: true,
      discoverySources: const ['isthereanydeal'],
    );
    final revealed = mystery.copyWith(
      title: 'Neon Drift City',
      mystery: false,
      discoverySources: const ['isthereanydeal', 'epic'],
      lastCheckedAt: DateTime.utc(2026, 12, 18),
    );
    expect(revealed.title, 'Neon Drift City');
    expect(revealed.mystery, isFalse);
    expect(revealed.displayTitle, 'Neon Drift City');
    expect(revealed.discoverySources, containsAll(['isthereanydeal', 'epic']));
    expect(revealed.lastCheckedAt, DateTime.utc(2026, 12, 18));
  });

  test('new stores parse and label', () {
    expect(GameStore.parse('humble'), GameStore.humble);
    expect(GameStore.itch.label, 'itch.io');
    expect(OfferOrigin.parse('store-news-rss'), OfferOrigin.rss);
    expect(OfferOrigin.itad.id, 'isthereanydeal');
  });
}
