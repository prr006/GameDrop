import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/api/direct_store_api.dart';
import 'package:gamedrop/data/api/isthereanydeal_api.dart';
import 'package:gamedrop/data/models/game_offer.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('officialTarget', () {
    test('decodes the official store URL from an affiliate wrapper', () {
      const affiliate =
          'https://dpbolvw.net/click-abc?url=https%3A%2F%2Fwww.gog.com%2Fgame%2Fcelestial';
      expect(
        ItadApi.officialTarget(affiliate),
        'https://www.gog.com/game/celestial',
      );
    });

    test('understands dest/destination/target parameters too', () {
      expect(
        ItadApi.officialTarget(
            'https://x.example/click?dest=https%3A%2F%2Fstore.epicgames.com%2Fp%2Fx'),
        'https://store.epicgames.com/p/x',
      );
      expect(
        ItadApi.officialTarget(
            'https://x.example/c?target=https%3A%2F%2Fstore.steampowered.com%2Fapp%2F1'),
        'https://store.steampowered.com/app/1',
      );
    });

    test('passes plain URLs through and never invents one', () {
      expect(ItadApi.officialTarget('https://store.epicgames.com/p/game'),
          'https://store.epicgames.com/p/game');
      expect(ItadApi.officialTarget(''), isNull);
      expect(ItadApi.officialTarget(null), isNull);
    });
  });

  group('hostMatches', () {
    test('accepts official store domains only', () {
      expect(
          ItadApi.hostMatches('https://www.gog.com/game/x', GameStore.gog),
          isTrue);
      expect(
          ItadApi.hostMatches(
              'https://store.epicgames.com/p/x', GameStore.epic),
          isTrue);
      expect(
          ItadApi.hostMatches('https://steamcommunity.com/x', GameStore.steam),
          isFalse);
      expect(ItadApi.hostMatches('https://keyshop.example.com/x', GameStore.gog),
          isFalse);
    });
  });

  group('fetchOffers', () {
    test('without a key reports the real state instead of scanning',
        () async {
      final api = ItadApi(apiKey: '');
      final result = await api.fetchOffers();
      expect(result.offers, isEmpty);
      expect(result.reports.single.state, SourceState.failed);
      expect(result.reports.single.detail, contains('api key not configured'));
    });

    test('parses qualifying entries and drops unsafe ones', () async {
      final body = '''
[
  {
    "id": 1,
    "title": "Giveaway",
    "shop": {"id": 1, "name": "GOG"},
    "url": "https://dpbolvw.net/click?url=https%3A%2F%2Fwww.gog.com%2Fgame%2Fcelestial",
    "details": "https://isthereanydeal.com/giveaways/1/",
    "publish": "2026-12-16T10:00:00Z",
    "expiry": "2027-01-01T10:00:00Z",
    "games": [
      {"id": "uuid-1", "slug": "celestial", "title": "Celestial", "type": "game",
       "platforms": [{"id": "windows", "name": "Windows"}],
       "assets": {"banner300": "https://img.example/c.jpg"}}
    ]
  },
  {
    "id": 2,
    "title": "DLC giveaway",
    "shop": {"id": 1, "name": "GOG"},
    "url": "https://www.gog.com/game/dlc",
    "details": "https://isthereanydeal.com/giveaways/2/",
    "games": [
      {"id": "uuid-2", "slug": "dlc-pack", "title": "DLC Pack", "type": "dlc"}
    ]
  },
  {
    "id": 3,
    "title": "Mystery",
    "shop": {"id": 2, "name": "Epic Games Store"},
    "url": "https://store.epicgames.com/p/mystery-three",
    "details": "https://isthereanydeal.com/giveaways/3/",
    "games": [
      {"id": "uuid-3", "slug": "mystery-three", "title": "Mystery Game 3", "type": "game"}
    ]
  },
  {
    "id": 4,
    "title": "Unknown shop",
    "shop": {"id": 3, "name": "KeySpot"},
    "url": "https://keyspot.example.com/free",
    "details": "https://isthereanydeal.com/giveaways/4/",
    "games": [
      {"id": "uuid-4", "slug": "sneaky", "title": "Sneaky Keys", "type": "game"}
    ]
  }
]
''';
      final api = ItadApi(
        apiKey: 'k',
        client: MockClient((request) async {
          expect(request.url.queryParameters['key'], 'k');
          expect(request.url.queryParameters['expired'], 'false');
          return http.Response(body, 200);
        }),
        clock: () => DateTime.utc(2026, 12, 17, 18),
      );
      final result = await api.fetchOffers();
      expect(result.reports.single.state, SourceState.ok);
      expect(result.offers, hasLength(2));

      final celestial = result.offers.first;
      expect(celestial.claimUrl, 'https://www.gog.com/game/celestial');
      expect(celestial.sourceUrl, 'https://isthereanydeal.com/giveaways/1/');
      expect(celestial.discoverySources, ['isthereanydeal']);
      expect(celestial.mystery, isFalse);
      expect(celestial.verification, VerificationStatus.unverified);

      final mystery = result.offers.last;
      expect(mystery.mystery, isTrue);
      expect(mystery.displayTitle, 'Undisclosed — Mystery Giveaway');
    });

    test('HTTP 401 is reported as a key problem', () async {
      final api = ItadApi(
        apiKey: 'bad',
        client: MockClient((_) async => http.Response('nope', 401)),
      );
      final result = await api.fetchOffers();
      expect(result.reports.single.detail, contains('HTTP 401'));
    });

    test('malformed payloads are labelled, not swallowed', () async {
      final api = ItadApi(
        apiKey: 'k',
        client: MockClient((_) async => http.Response('{oops', 200)),
      );
      final result = await api.fetchOffers();
      expect(
          result.reports.single.detail, contains('response could not be parsed'));
    });
  });
}
