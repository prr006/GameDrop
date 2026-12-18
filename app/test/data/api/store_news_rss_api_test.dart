import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/api/direct_store_api.dart';
import 'package:gamedrop/data/api/store_news_rss_api.dart';
import 'package:gamedrop/data/models/game_offer.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

String feed(String items) =>
    '<?xml version="1.0"?><rss version="2.0"><channel>$items</channel></rss>';

String item({
  required String title,
  String link = 'https://store.epicgames.com/news/free-games-update',
  String description = '',
  String pubDate = 'Thu, 17 Dec 2026 12:00:00 GMT',
}) =>
    '<item><title>$title</title><link>$link</link>'
    '<description><![CDATA[$description]]></description>'
    '<pubDate>$pubDate</pubDate></item>';

void main() {
  test('parseItems extracts fields and keeps raw markup for attributes', () {
    final items = RssHintApi.parseItems(feed(item(
      title: 'Free game this week',
      description: 'Get it at <a href="https://store.epicgames.com/p/abc">the store</a>',
    )));
    expect(items, hasLength(1), reason: 'parsed items: $items');
    expect(items.single['title'], 'Free game this week',
        reason: 'parsed items: $items');
    expect(items.single['_xml'], contains('href="https://store.epicgames.com/p/abc"'),
        reason: 'parsed items: $items');
  });

  group('hint extraction', () {
    RssHintApi apiWith(String body, DateTime now) => RssHintApi(
          client: MockClient((_) async => http.Response(body, 200)),
          clock: () => now,
          feeds: [RssHintApi.defaultFeeds.first],
        );

    test('free-to-keep announcement with a product URL becomes a hint',
        () async {
      final api = apiWith(
        feed(item(
          title: 'Claim your free game this week',
          description:
              'This week <a href="https://store.epicgames.com/p/celestial">Celestial</a> is free to keep.',
        )),
        DateTime.utc(2026, 12, 17, 18),
      );
      final result = await api.fetchOffers();
      expect(result.reports.single.state, SourceState.ok);
      final offer = result.offers.single;
      expect(offer.claimUrl, 'https://store.epicgames.com/p/celestial');
      expect(offer.sourceUrl, 'https://store.epicgames.com/news/free-games-update');
      expect(offer.discoverySources, ['store-news-rss']);
      expect(offer.verification, VerificationStatus.unverified);
      expect(offer.verificationDetail, contains('news feed'));
    });

    test('non-giveaway posts and stale posts are ignored', () async {
      final api = apiWith(
        feed([
          item(title: 'Season update is live'),
          item(
              title: 'Free to keep forever',
              pubDate: 'Mon, 01 Dec 2026 12:00:00 GMT'),
        ].join()),
        DateTime.utc(2026, 12, 17, 18),
      );
      final result = await api.fetchOffers();
      expect(result.offers, isEmpty);
      expect(result.reports.single.state, SourceState.ok);
    });

    test('mobile-only promotions are ignored', () async {
      final api = apiWith(
        feed(item(title: 'Free to keep on mobile this week')),
        DateTime.utc(2026, 12, 17, 18),
      );
      final result = await api.fetchOffers();
      expect(result.offers, isEmpty);
    });

    test('giveaway text without a product URL is not actionable', () async {
      final api = apiWith(
        feed(item(title: 'Big giveaway announced', description: 'is free now')),
        DateTime.utc(2026, 12, 17, 18),
      );
      final result = await api.fetchOffers();
      expect(result.offers, isEmpty);
    });

    test('a broken feed surfaces as a labelled error, never silent', () async {
      final api = RssHintApi(
        client: MockClient((_) async => http.Response('nope', 500)),
        clock: () => DateTime.utc(2026, 12, 17, 18),
      );
      final result = await api.fetchOffers();
      expect(result.offers, isEmpty);
      expect(result.reports, hasLength(RssHintApi.defaultFeeds.length));
      for (final report in result.reports) {
        expect(report.state, SourceState.failed);
        expect(report.detail, contains('HTTP 500'));
      }
    });
  });
}
