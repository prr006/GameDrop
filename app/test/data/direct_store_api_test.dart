import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/api/direct_store_api.dart';
import 'package:gamedrop/data/models/game_offer.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Direct store scanning against realistic API payload shapes.
///
/// The fixtures mirror the documented response formats of the official
/// endpoints (Epic `freeGamesPromotions`, Steam `search/results` +
/// `featuredcategories` + `appdetails`, GOG `games/ajax/filtered`) and are
/// regression-locked against live probing (see `app/bin/live_probe.dart`).
void main() {
  // Fixed scan time: fixture promo windows are relative to this instant.
  DirectStoreApi apiWith(MockClient client) => DirectStoreApi(
        client: client,
        clock: () => DateTime.utc(2026, 12, 17, 18),
      );

  group('Epic freeGamesPromotions', () {
    test(
        'REGRESSION: offers whose slug only appears in offerMappings '
        '(productSlug null) still get a claim URL', () async {
      // This is the v1.0.0 root cause: productSlug/urlSlug are null in
      // modern payloads, the claim URL came out empty and every Epic
      // offer was silently dropped.
      final api = apiWith(MockClient((request) async {
        expect(request.url.host, contains('epicgames.com'));
        return http.Response(_epicPayload, 200);
      }));
      final result = await api.fetchOffers();
      final epic = result.offers.where((o) => o.store == GameStore.epic).toList();

      expect(result.reports
          .firstWhere((r) => r.name == 'Epic Games Store')
          .state, SourceState.ok);
      expect(epic.length, 3,
          reason: 'active + upcoming + zero-price promo game; DLC/none filtered');
      // REGRESSION (live-verified 2026-12-17): the payload zeroes
      // originalPrice while the promo window is open, so a zero price
      // must NOT disqualify an otherwise valid free-to-keep promo.
      final zeroPrice = epic.firstWhere((o) => o.title == 'Forever Free Shooter');
      expect(zeroPrice.status, OfferStatus.active);
      final voidRunners = epic.firstWhere((o) => o.title == 'Void Runners');
      expect(voidRunners.claimUrl, 'https://store.epicgames.com/p/void-runners');
      expect(voidRunners.status, OfferStatus.active);
      expect(voidRunners.verification, VerificationStatus.verified);
      expect(voidRunners.endsAt, isNotNull);

      final upcoming = epic.firstWhere((o) => o.title == 'Starfall Tactics');
      expect(upcoming.status, OfferStatus.upcoming);
      expect(upcoming.claimUrl, 'https://store.epicgames.com/p/starfall-tactics');

      expect(epic.any((o) => o.title == 'Some DLC Pack'), isFalse);
      expect(epic.any((o) => o.title == 'No Promotion Game'), isFalse);
    });

    test('expired promotion windows are not offered', () async {
      final api = apiWith(MockClient((request) async {
        return http.Response(_epicExpiredPayload, 200);
      }));
      final result = await api.fetchOffers();
      expect(result.offers, isEmpty);
    });

    test('HTTP failure is reported as store unavailable, not empty silence',
        () async {
      final api = apiWith(MockClient((request) async => http.Response('no', 503)));
      final result = await api.fetchOffers();
      final report =
          result.reports.firstWhere((r) => r.name == 'Epic Games Store');
      expect(report.state, SourceState.failed);
      expect(report.detail, contains('HTTP 503'));
      expect(result.anySourceOk, isFalse);
    });

    test('malformed JSON is reported as a parse failure', () async {
      final api = apiWith(
          MockClient((request) async => http.Response('<html>gateway</html>', 200)));
      final result = await api.fetchOffers();
      final report =
          result.reports.firstWhere((r) => r.name == 'Epic Games Store');
      expect(report.state, SourceState.failed);
      expect(report.detail, 'response could not be parsed');
    });

    test('network errors are reported as unreachable', () async {
      final api = apiWith(MockClient((request) async {
        throw const SocketException('no route to host');
      }));
      final result = await api.fetchOffers();
      final report =
          result.reports.firstWhere((r) => r.name == 'Epic Games Store');
      expect(report.detail, 'network unreachable');
    });
  });

  group('GOG free filter', () {
    test('paid-now-free games qualify; always-free and DLC are excluded',
        () async {
      final api = apiWith(MockClient((request) async {
        expect(request.url.host, contains('gog.com'));
        return http.Response(_gogPayload, 200);
      }));
      final result = await api.fetchOffers();
      final gog = result.offers.where((o) => o.store == GameStore.gog).toList();

      expect(gog.length, 1);
      final offer = gog.single;
      expect(offer.title, 'Neon Drift City');
      // GOG's own `url` field is authoritative (underscores, not dashes).
      expect(offer.claimUrl, 'https://www.gog.com/game/neon_drift_city');
      expect(offer.coverUrl, startsWith('https://'));
      // GOG exposes no promotion end date — it must stay unknown.
      expect(offer.endsAt, isNull);
      expect(offer.verification, VerificationStatus.verified);

      expect(gog.any((o) => o.title == 'Always Free RPG'), isFalse);
      expect(gog.any((o) => o.title == 'Soundtrack Pack'), isFalse);
    });
  });

  group('Steam specials + appdetails verification', () {
    test('only 100%-off full games pass verification; demos and F2P fail',
        () async {
      final api = apiWith(MockClient((request) async {
        final path = request.url.path;
        if (path.contains('search')) {
          return http.Response(_steamSearchPayload, 200);
        }
        if (path.contains('featuredcategories')) {
          return http.Response(_steamFeaturedPayload, 200);
        }
        if (path.contains('appdetails')) {
          final id = request.url.queryParameters['appids'];
          return http.Response(_steamAppdetails[id]!, 200);
        }
        return http.Response('not found', 404);
      }));
      final result = await api.fetchOffers();
      final steam =
          result.offers.where((o) => o.store == GameStore.steam).toList();

      expect(steam.length, 1, reason: 'only Driftland passes appdetails rules');
      final offer = steam.single;
      expect(offer.title, 'Driftland: The Magic Revival');
      expect(offer.claimUrl, 'https://store.steampowered.com/app/777001/');
      expect(offer.endsAt, isNull, reason: 'deadlines are never invented');
      expect(offer.verificationSource, 'steam appdetails');

      expect(steam.any((o) => o.title.contains('Weekender')), isFalse,
          reason: 'free-weekend style names are excluded');
      expect(steam.any((o) => o.externalId == '777003'), isFalse,
          reason: 'free-to-play title (is_free) excluded');
      expect(steam.any((o) => o.externalId == '777004'), isFalse,
          reason: 'ordinary 80% discount excluded');
    });

    test('REGRESSION: current search vintage returns items, not results_html',
        () async {
      final api = apiWith(MockClient((request) async {
        final path = request.url.path;
        if (path.contains('search')) {
          return http.Response(_steamSearchItemsPayload, 200);
        }
        if (path.contains('featuredcategories')) {
          return http.Response('{"specials": {"items": []}}', 200);
        }
        if (path.contains('appdetails')) {
          return http.Response(_steamAppdetails['777001']!, 200);
        }
        return http.Response('not found', 404);
      }));
      final result = await api.fetchOffers();
      final steam =
          result.offers.where((o) => o.store == GameStore.steam).toList();
      expect(steam.length, 1);
      expect(steam.single.title, 'Driftland: The Magic Revival');
    });

    test('a failed appdetails lookup drops only that candidate', () async {
      final api = apiWith(MockClient((request) async {
        final path = request.url.path;
        if (path.contains('search')) {
          return http.Response(_steamSearchPayload, 200);
        }
        if (path.contains('featuredcategories')) {
          return http.Response(_steamFeaturedPayload, 200);
        }
        return http.Response('gone', 500);
      }));
      final result = await api.fetchOffers();
      expect(result.offers.where((o) => o.store == GameStore.steam), isEmpty);
      // The source as a whole still answered discovery successfully.
      final report = result.reports.firstWhere((r) => r.name == 'Steam');
      expect(report.state, SourceState.ok);
    });
  });

  group('multi-source behaviour', () {
    test('one dead source does not kill the scan; failures are labelled',
        () async {
      final api = apiWith(MockClient((request) async {
        final host = request.url.host;
        if (host.contains('epicgames')) {
          throw const SocketException('network unreachable');
        }
        if (host.contains('steampowered')) {
          return http.Response('bad gateway', 502);
        }
        return http.Response(_gogPayload, 200);
      }));
      final result = await api.fetchOffers();
      expect(result.anySourceOk, isTrue);
      expect(result.offers.length, 1);

      final epic = result.reports.firstWhere((r) => r.name == 'Epic Games Store');
      expect(epic.state, SourceState.failed);
      expect(epic.detail, 'network unreachable');
      final steam = result.reports.firstWhere((r) => r.name == 'Steam');
      expect(steam.state, SourceState.failed);
      expect(steam.detail, contains('502'));
      final gog = result.reports.firstWhere((r) => r.name == 'GOG');
      expect(gog.state, SourceState.ok);
    });

    test('all sources down yields explicit failures and no offers', () async {
      final api = apiWith(MockClient((request) async {
        throw const SocketException('down');
      }));
      final result = await api.fetchOffers();
      expect(result.offers, isEmpty);
      expect(result.anySourceOk, isFalse);
      expect(result.reports.length, 3);
      expect(result.reports.every((r) => r.state == SourceState.failed), isTrue);
    });
  });
}

// ----------------------------------------------------------------------
// Realistic response fixtures (shapes documented by the public endpoints)
// ----------------------------------------------------------------------

const _epicPayload = '''
{
  "data": {
    "Catalog": {
      "searchStore": {
        "elements": [
          {
            "title": "Void Runners",
            "id": "prod-1001",
            "productSlug": null,
            "urlSlug": null,
            "offerMappings": [{"pageSlug": "void-runners", "pageType": "productHome"}],
            "catalogNs": {"mappings": [{"pageSlug": "void-runners/home", "pageType": "productHome"}]},
            "offerType": "BASE_GAME",
            "categories": [{"path": "games"}],
            "description": "A roguelite shooter.",
            "keyImages": [{"type": "OfferImageWide", "url": "https://cdn1.epicgames.com/void-wide.jpg"}],
            "price": {"totalPrice": {"originalPrice": 1999, "discountPrice": 0}},
            "promotions": {
              "promotionalOffers": [
                {"promotionalOffers": [
                  {"startDate": "2026-12-17T16:00:00.000Z", "endDate": "2026-12-22T16:00:00.000Z",
                   "discountSetting": {"discountType": "PERCENTAGE", "discountPercentage": 0}}
                ]}
              ],
              "upcomingPromotionalOffers": []
            }
          },
          {
            "title": "Starfall Tactics",
            "id": "prod-1004",
            "productSlug": "starfall-tactics/home",
            "offerType": "BASE_GAME",
            "categories": [{"path": "games"}],
            "price": {"totalPrice": {"originalPrice": 2499, "discountPrice": 2499}},
            "promotions": {
              "promotionalOffers": [],
              "upcomingPromotionalOffers": [
                {"promotionalOffers": [
                  {"startDate": "2026-12-22T16:00:00.000Z", "endDate": "2026-12-29T16:00:00.000Z",
                   "discountSetting": {"discountType": "PERCENTAGE", "discountPercentage": 0}}
                ]}
              ]
            }
          },
          {
            "title": "Some DLC Pack",
            "id": "prod-2002",
            "productSlug": "some-dlc-pack/home",
            "offerType": "DLC",
            "categories": [{"path": "addons"}],
            "price": {"totalPrice": {"originalPrice": 999, "discountPrice": 0}},
            "promotions": {
              "promotionalOffers": [
                {"promotionalOffers": [
                  {"startDate": "2026-12-17T16:00:00.000Z", "endDate": "2026-12-22T16:00:00.000Z",
                   "discountSetting": {"discountType": "PERCENTAGE", "discountPercentage": 0}}
                ]}
              ],
              "upcomingPromotionalOffers": []
            }
          },
          {
            "title": "Forever Free Shooter",
            "id": "prod-3003",
            "productSlug": "forever-free-shooter/home",
            "offerType": "BASE_GAME",
            "categories": [{"path": "games"}],
            "price": {"totalPrice": {"originalPrice": 0, "discountPrice": 0}},
            "promotions": {
              "promotionalOffers": [
                {"promotionalOffers": [
                  {"startDate": "2026-12-17T16:00:00.000Z", "endDate": "2026-12-22T16:00:00.000Z",
                   "discountSetting": {"discountType": "PERCENTAGE", "discountPercentage": 0}}
                ]}
              ],
              "upcomingPromotionalOffers": []
            }
          },
          {
            "title": "No Promotion Game",
            "id": "prod-4004",
            "productSlug": "no-promotion-game/home",
            "offerType": "BASE_GAME",
            "categories": [{"path": "games"}],
            "price": {"totalPrice": {"originalPrice": 1999, "discountPrice": 1999}},
            "promotions": null
          }
        ]
      }
    }
  }
}
''';

const _epicExpiredPayload = '''
{
  "data": {
    "Catalog": {
      "searchStore": {
        "elements": [
          {
            "title": "Expired Giveaway",
            "id": "prod-9009",
            "productSlug": "expired-giveaway/home",
            "offerType": "BASE_GAME",
            "categories": [{"path": "games"}],
            "price": {"totalPrice": {"originalPrice": 1999, "discountPrice": 0}},
            "promotions": {
              "promotionalOffers": [
                {"promotionalOffers": [
                  {"startDate": "2026-12-01T16:00:00.000Z", "endDate": "2026-12-08T16:00:00.000Z",
                   "discountSetting": {"discountType": "PERCENTAGE", "discountPercentage": 0}}
                ]}
              ],
              "upcomingPromotionalOffers": []
            }
          }
        ]
      }
    }
  }
}
''';

const _gogPayload = '''
{
  "products": [
    {
      "id": 1207658691,
      "title": "Neon Drift City",
      "productType": "game",
      "slug": "neon-drift-city",
      "url": "/game/neon_drift_city",
      "image": "//images.gog.com/39e756b62d1be1b4d11a19c1d968e471.jpg",
      "price": {"amount": "5.99", "baseAmount": "5.99", "finalAmount": "0.00", "isFree": false, "discountPercentage": 100}
    },
    {
      "id": 2207658692,
      "title": "Always Free RPG",
      "productType": "game",
      "slug": "always-free-rpg",
      "url": "/game/always_free_rpg",
      "image": "//images.gog.com/aaa.jpg",
      "price": {"amount": "0.00", "baseAmount": "0.00", "finalAmount": "0.00", "isFree": true, "discountPercentage": 0}
    },
    {
      "id": 3207658693,
      "title": "Soundtrack Pack",
      "productType": "dlc",
      "slug": "soundtrack-pack",
      "url": "/game/soundtrack_pack",
      "price": {"amount": "2.99", "baseAmount": "2.99", "finalAmount": "0.00", "isFree": false, "discountPercentage": 100}
    }
  ]
}
''';

const _steamSearchPayload = r'''
{
  "success": 1,
  "results_html": "<a class=\"search_result_row\" data-ds-appid=\"777001\"><span class=\"title\">Driftland: The Magic Revival</span></a>\n<a class=\"search_result_row\" data-ds-appid=\"777002\"><span class=\"title\">Free Weekender Demo</span></a>"
}
''';

const _steamSearchItemsPayload = '''
{
  "desc": "1 items match your search",
  "items": [
    {"name": "Driftland: The Magic Revival",
     "logo": "https://cdn.akamai.steamstatic.com/steam/apps/777001/header.jpg"}
  ]
}
''';

const _steamFeaturedPayload = '''
{
  "specials": {
    "items": [
      {"id": 777001, "name": "Driftland: The Magic Revival", "discount_percent": 100},
      {"id": 888001, "name": "Small Discount Game", "discount_percent": 50}
    ]
  }
}
''';

const Map<String, String> _steamAppdetails = {
  '777001': '''
{"777001": {"success": true, "data": {
  "type": "game",
  "name": "Driftland: The Magic Revival",
  "is_free": false,
  "short_description": "Build your floating island empire.",
  "header_image": "https://cdn.akamai.steamstatic.com/steam/apps/777001/header.jpg",
  "price_overview": {"discount_percent": 100, "initial": 1499, "final": 0}
}}}''',
  '777002': '''
{"777002": {"success": true, "data": {
  "type": "game",
  "name": "Free Weekender Demo",
  "is_free": false,
  "price_overview": {"discount_percent": 100, "initial": 999, "final": 0}
}}}''',
  '777003': '''
{"777003": {"success": true, "data": {
  "type": "game",
  "name": "Always Online Shooter",
  "is_free": true
}}}''',
  '777004': '''
{"777004": {"success": true, "data": {
  "type": "game",
  "name": "Ordinary Discount Game",
  "is_free": false,
  "price_overview": {"discount_percent": 80, "initial": 1999, "final": 399}
}}}''',
};
