// Live verification probe — runs the production DirectStoreApi parsers
// against the real store endpoints and reports exactly what happened.
//
// Run from the app/ directory:  dart run bin/live_probe.dart
//
// Used by CI to verify, with real network traffic, that the app's direct
// store scanning actually retrieves and parses giveaways. Emits GitHub
// Actions `::notice::` annotations so results are visible in the checks
// UI. Exit code 0 = at least one store answered; 1 = every source failed.
import 'dart:convert';
import 'dart:io';

import 'package:gamedrop/data/api/direct_store_api.dart';
import 'package:http/http.dart' as http;

Future<void> main() async {
  final client = http.Client();
  var failures = 0;

  void note(String message) {
    // Annotation-safe single line.
    stdout.writeln('::notice::${message.replaceAll('\n', ' | ')}');
    stdout.writeln(message);
  }

  // ----------------------------------------------------------------
  // 1. Raw endpoint diagnostics (shapes, status codes, key fields)
  // ----------------------------------------------------------------
  Future<void> raw(String name, Uri url,
      void Function(int status, String body) inspect) async {
    try {
      final response = await client.get(url, headers: {
        'User-Agent': 'GameDropApp/1.1 (+https://github.com/prr006/GameDrop)',
        'Accept': 'application/json',
      }).timeout(const Duration(seconds: 25));
      inspect(response.statusCode, response.body);
    } catch (e) {
      failures++;
      note('RAW $name: REQUEST FAILED — $e');
    }
  }

  await raw(
    'epic',
    Uri.parse('https://store-site-backend-static-ipv4.ak.epicgames.com/'
        'freeGamesPromotions?locale=en-US&country=US'),
    (status, body) {
      if (status != 200) {
        failures++;
        note('RAW epic: HTTP $status');
        return;
      }
      final payload = jsonDecode(body) as Map<String, dynamic>;
      final elements = ((((payload['data'] as Map<String, dynamic>?)?['Catalog']
              as Map<String, dynamic>?)?['searchStore']
          as Map<String, dynamic>?)?['elements'] as List<dynamic>? ?? []);
      note('RAW epic: HTTP 200, ${elements.length} elements');
      for (final raw in elements.take(6)) {
        final e = raw as Map<String, dynamic>;
        final promo = e['promotions'];
        final hasPromo = promo != null;
        // Slug diagnosis — the v1.0.0 bug hinged on these being null.
        String slug = '${e['productSlug'] ?? ''}';
        if (slug.isEmpty) slug = '${e['urlSlug'] ?? ''}';
        if (slug.isEmpty) {
          final om = e['offerMappings'];
          if (om is List && om.isNotEmpty) {
            slug = '${(om.first as Map)['pageSlug'] ?? ''}';
          }
        }
        note('RAW epic element: "${e['title']}" slug="$slug" '
            'productSlug=${e['productSlug']} promo=$hasPromo');
      }
    },
  );

  await raw(
    'steam-search',
    Uri.parse('https://store.steampowered.com/search/results/'
        '?query=&start=0&count=50&maxprice=free&specials=1&cc=us&l=en&json=1'),
    (status, body) {
      if (status != 200) {
        failures++;
        note('RAW steam-search: HTTP $status');
        return;
      }
      final payload = jsonDecode(body) as Map<String, dynamic>;
      final html = '${payload['results_html'] ?? ''}';
      final ids = RegExp(r'data-ds-appid="(\d+)"').allMatches(html).length;
      note('RAW steam-search: HTTP 200, results_html ${html.length} chars, '
          '$ids appids');
    },
  );

  await raw(
    'steam-featured',
    Uri.parse('https://store.steampowered.com/api/featuredcategories?cc=us&l=en'),
    (status, body) {
      if (status != 200) {
        failures++;
        note('RAW steam-featured: HTTP $status');
        return;
      }
      final payload = jsonDecode(body) as Map<String, dynamic>;
      final items =
          ((payload['specials'] as Map<String, dynamic>?)?['items'] ?? [])
              as List<dynamic>;
      final full = items
          .where((i) => (i as Map<String, dynamic>)['discount_percent'] == 100)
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
        failures++;
        note('RAW gog-free: HTTP $status');
        return;
      }
      final payload = jsonDecode(body) as Map<String, dynamic>;
      final products = payload['products'] as List<dynamic>? ?? [];
      note('RAW gog-free: HTTP 200, ${products.length} products');
      for (final raw in products.take(6)) {
        final p = raw as Map<String, dynamic>;
        final price = p['price'] as Map<String, dynamic>? ?? {};
        note('RAW gog product: "${p['title']}" type=${p['productType']} '
            'base=${price['baseAmount']} final=${price['finalAmount']}');
      }
    },
  );

  // ----------------------------------------------------------------
  // 2. Production parsers (the exact code the app ships)
  // ----------------------------------------------------------------
  final api = DirectStoreApi(client: client);
  final result = await api.fetchOffers();

  for (final report in result.reports) {
    note('SCAN ${report.name}: ${report.state == SourceState.ok ? "OK" : "FAILED"}'
        '${report.state == SourceState.ok ? ' (${report.offerCount} qualifying)' : ' — ${report.detail}'}');
    if (report.state == SourceState.failed) failures++;
  }
  if (result.reports.every((r) => r.state == SourceState.failed)) {
    failures++;
    note('SCAN RESULT: every store failed — the app would show the offline state');
  } else if (result.offers.isEmpty) {
    note('SCAN RESULT: stores answered, zero qualifying giveaways right now');
  } else {
    note('SCAN RESULT: ${result.offers.length} qualifying giveaway(s)');
  }
  for (final offer in result.offers) {
    note('OFFER ${offer.store.id}: "${offer.title}" -> ${offer.claimUrl} '
        '(ends ${offer.endsAt?.toIso8601String() ?? 'unknown'}, '
        'verified ${offer.verification.name})');
  }

  client.close();
  exit(result.anySourceOk ? 0 : 1);
}
