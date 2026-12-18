// Live verification probe — runs the production DirectStoreApi parsers
// against the real store endpoints and reports exactly what happened.
//
// Only runs when LIVE_PROBE=1 is set (CI does this), so the regular test
// suite never touches the network:
//
//   LIVE_PROBE=1 flutter test test/live_probe_test.dart
//
// Results land in live_probe_results.txt (one fact per line), which CI
// turns into `::notice::` annotations. Exit/expectation: at least one
// store must answer — the whole point is to verify, with real traffic,
// that the app can retrieve giveaways on its own.
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:gamedrop/data/api/direct_store_api.dart';
import 'package:gamedrop/data/api/isthereanydeal_api.dart';
import 'package:gamedrop/data/api/store_news_rss_api.dart';
import 'package:http/http.dart' as http;

void main() {
  final live = Platform.environment['LIVE_PROBE'] == '1';

  test('live store probe: real requests, production parsers', () async {
    final out = <String>[];
    void note(String message) {
      final line = message.replaceAll('\n', ' | ');
      out.add(line);
      // ignore: avoid_print
      print(line);
    }

    final client = http.Client();

    Future<void> raw(String name, Uri url,
        void Function(int status, String body) inspect) async {
      try {
        final response = await client.get(url, headers: {
          'User-Agent': 'GameDropApp/1.1 (+https://github.com/prr006/GameDrop)',
          'Accept': 'application/json',
        }).timeout(const Duration(seconds: 25));
        inspect(response.statusCode, response.body);
      } catch (e) {
        note('RAW $name: REQUEST FAILED — $e');
      }
    }

    await raw(
      'epic',
      Uri.parse('https://store-site-backend-static-ipv4.ak.epicgames.com/'
          'freeGamesPromotions?locale=en-US&country=US'),
      (status, body) {
        if (status != 200) {
          note('RAW epic: HTTP $status');
          return;
        }
        final payload = jsonDecode(body) as Map<String, dynamic>;
        final elements =
            ((((payload['data'] as Map<String, dynamic>?)?['Catalog']
                        as Map<String, dynamic>?)?['searchStore']
                    as Map<String, dynamic>?)?['elements'] as List<dynamic>? ??
                []);
        note('RAW epic: HTTP 200, ${elements.length} elements');
        for (final item in elements.take(6)) {
          final e = item as Map<String, dynamic>;
          String slug = '${e['productSlug'] ?? ''}';
          if (slug.isEmpty) slug = '${e['urlSlug'] ?? ''}';
          if (slug.isEmpty) {
            final om = e['offerMappings'];
            if (om is List && om.isNotEmpty) {
              slug = '${(om.first as Map)['pageSlug'] ?? ''}';
            }
          }
          final price = ((e['price'] as Map<String, dynamic>?)?['totalPrice']
                  as Map<String, dynamic>?)?['originalPrice'] ??
              'none';
          String windows = '';
          final promo = e['promotions'];
          if (promo is Map) {
            void walk(Object? buckets, String kind) {
              for (final bucket in (buckets as List<dynamic>? ?? [])) {
                for (final p2 in ((bucket as Map)['promotionalOffers']
                        as List<dynamic>? ??
                    [])) {
                  final m = p2 as Map<String, dynamic>;
                  windows += ' [$kind ${m['startDate']}..${m['endDate']} '
                      'disc=${m['discountSetting']?['discountPercentage']}]';
                }
              }
            }

            walk(promo['promotionalOffers'], 'active');
            walk(promo['upcomingPromotionalOffers'], 'upcoming');
          }
          note('RAW epic element: "${e['title']}" resolvedSlug="$slug" '
              'productSlug=${e['productSlug']} promo=${e['promotions'] != null} '
              'originalPrice=$price windows=$windows');
        }
      },
    );

    await raw(
      'steam-search',
      Uri.parse('https://store.steampowered.com/search/results/'
          '?query=&start=0&count=50&maxprice=free&specials=1&cc=us&l=en&json=1'),
      (status, body) {
        if (status != 200) {
          note('RAW steam-search: HTTP $status');
          return;
        }
        final payload = jsonDecode(body) as Map<String, dynamic>;
        final html = '${payload['results_html'] ?? ''}';
        final ids = RegExp(r'data-ds-appid="(\d+)"').allMatches(html).length;
        final items = payload['items'] as List<dynamic>? ?? [];
        String sample = '';
        if (items.isNotEmpty) {
          final first = items.first as Map<String, dynamic>;
          sample = ' first=[${first.keys.join(', ')}]';
        }
        note('RAW steam-search: HTTP 200, results_html ${html.length} chars, '
            '$ids appids, ${items.length} items$sample, '
            'keys=[${payload.keys.join(', ')}]');
      },
    );

    await raw(
      'steam-featured',
      Uri.parse(
          'https://store.steampowered.com/api/featuredcategories?cc=us&l=en'),
      (status, body) {
        if (status != 200) {
          note('RAW steam-featured: HTTP $status');
          return;
        }
        final payload = jsonDecode(body) as Map<String, dynamic>;
        final items =
            ((payload['specials'] as Map<String, dynamic>?)?['items'] ?? [])
                as List<dynamic>;
        final full = items
            .where((i) =>
                (i as Map<String, dynamic>)['discount_percent'] == 100)
            .length;
        note('RAW steam-featured: HTTP 200, ${items.length} specials, '
            '$full at 100%');
      },
    );

    await raw(
      'gog-free',
      Uri.parse('https://www.gog.com/games/ajax/filtered'
          '?mediaType=game&sort=popularity&page=1&price=free'),
      (status, body) {
        if (status != 200) {
          note('RAW gog-free: HTTP $status');
          return;
        }
        final payload = jsonDecode(body) as Map<String, dynamic>;
        final products = payload['products'] as List<dynamic>? ?? [];
        note('RAW gog-free: HTTP 200, ${products.length} products, '
            'body ${body.length} chars, keys=[${payload.keys.join(', ')}]');
        for (final item in products.take(6)) {
          final p = item as Map<String, dynamic>;
          final price = p['price'] as Map<String, dynamic>? ?? {};
          note('RAW gog product: "${p['title']}" type=${p['productType']} '
              'base=${price['baseAmount']} final=${price['finalAmount']}');
        }
      },
    );

    // Production parsers — the exact code path the app ships.
    final api = DirectStoreApi(client: client);
    final result = await api.fetchOffers();

    for (final report in result.reports) {
      final ok = report.state == SourceState.ok;
      note('SCAN ${report.name}: ${ok ? 'OK' : 'FAILED'}'
          '${ok ? ' (${report.offerCount} qualifying)' : ' — ${report.detail}'}');
    }
    if (result.offers.isEmpty) {
      note(result.anySourceOk
          ? 'SCAN RESULT: stores answered, zero qualifying giveaways right now'
          : 'SCAN RESULT: every store failed — the app shows the offline state');
    } else {
      note('SCAN RESULT: ${result.offers.length} qualifying giveaway(s)');
    }
    for (final offer in result.offers) {
      note('OFFER ${offer.store.id}: "${offer.title}" -> ${offer.claimUrl} '
          '(ends ${offer.endsAt?.toIso8601String() ?? 'unknown'}, '
          'verified ${offer.verification.name})');
    }

    client.close();
    File('live_probe_results.txt').writeAsStringSync(out.join('\n'));

    expect(result.anySourceOk, isTrue,
        reason: 'every store failed: ${result.reports.join(' | ')}');
  }, skip: live ? false : 'set LIVE_PROBE=1 to run the network probe');

  test('live discovery probe: IsThereAnyDeal + official news RSS', () async {
    final out = <String>[];
    void note(String message) {
      final line = message.replaceAll('\n', ' | ');
      out.add(line);
      // ignore: avoid_print
      print(line);
    }

    // Without a key the source must report its real state — never a fake
    // empty scan.
    final noKey = ItadApi(apiKey: '');
    final noKeyResult = await noKey.fetchOffers();
    note('ITAD no-key: ${noKeyResult.reports.single.state.name} '
        '— ${noKeyResult.reports.single.detail}');

    final key = Platform.environment['ITAD_API_KEY'] ?? '';
    if (key.isEmpty) {
      note('ITAD live probe: ITAD_API_KEY not set in CI — aggregator '
          'discovery NOT live-verified (documented, not claimed)');
    } else {
      final itad = ItadApi(apiKey: key, client: http.Client());
      final result = await itad.fetchOffers();
      final report = result.reports.single;
      note('ITAD live: ${report.state.name} — ${report.detail}');
      for (final offer in result.offers.take(6)) {
        note('ITAD OFFER ${offer.store.id}: "${offer.displayTitle}" '
            '-> ${offer.claimUrl} (src ${offer.sourceUrl ?? 'none'}, '
            'mystery=${offer.mystery})');
      }
      expect(report.state, SourceState.ok,
          reason: 'ITAD API key configured but the live probe failed: '
              '${report.detail}');
    }

    final rss = RssHintApi(client: http.Client());
    final rssResult = await rss.fetchOffers();
    for (final report in rssResult.reports) {
      final ok = report.state == SourceState.ok;
      note('RSS ${report.name}: ${ok ? 'OK' : 'FAILED'}'
          '${ok ? ' (${report.offerCount} hint(s))' : ' — ${report.detail}'}');
    }
    for (final offer in rssResult.offers) {
      note('RSS HINT ${offer.store.id}: "${offer.title}" -> ${offer.claimUrl} '
          '(post ${offer.sourceUrl ?? 'none'})');
    }
    expect(rssResult.anySourceOk, isTrue,
        reason: 'both official news feeds failed: '
            '${rssResult.reports.join(' | ')}');

    File('live_probe_results.txt')
        .writeAsStringSync(out.join('\n'), mode: FileMode.append);
  }, skip: live ? false : 'set LIVE_PROBE=1 to run the network probe');
}
