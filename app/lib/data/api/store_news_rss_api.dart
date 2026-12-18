/// Official store news RSS hint scanner (on-device).
///
/// Watches the two official, publicly syndicated feeds:
/// * Epic Games Store News — `https://store.epicgames.com/news/rss?lang=en-US`
/// * GOG.com News — `https://www.gog.com/frontpage/rss`
///
/// Editorial feeds are not structured giveaway APIs, so entries only ever
/// become **hints**: recent posts about free-to-keep promotions produce a
/// candidate anchored to the official product URL found in the post. The
/// offer is marked unverified with attribution to the feed and never
/// generates notifications unless a structured store scan confirms the
/// same giveaway (the repository merge then credits both sources).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/game_offer.dart';
import 'direct_store_api.dart';

class RssHintApi implements OfferScanner {
  RssHintApi({
    http.Client? client,
    DateTime Function()? clock,
    this.feeds = defaultFeeds,
  })  : _client = client ?? http.Client(),
        _clock = clock;

  final http.Client _client;
  final DateTime Function()? _clock;

  /// (feed name, store, URL) triples.
  final List<RssFeedSpec> feeds;

  static const List<RssFeedSpec> defaultFeeds = [
    RssFeedSpec('epic-news-rss', GameStore.epic,
        'https://store.epicgames.com/news/rss?lang=en-US'),
    RssFeedSpec('gog-news-rss', GameStore.gog,
        'https://www.gog.com/frontpage/rss'),
  ];

  static final _freeHint = RegExp(
    r'\b(free\s+to\s+keep|free\s+now|free\s+this\s+week|is\s+free|'
    r'giveaway|giving\s+away|freebie|on\s+the\s+house|claim\s+for\s+free)\b',
    caseSensitive: false,
  );
  static final _mobileOnly = RegExp(
    r'\b(for|on)\s+(mobile|android|ios|iphone|ipad)\b',
    caseSensitive: false,
  );
  static final _productUrls = <GameStore, RegExp>{
    GameStore.epic: RegExp(
        r'https?://(?:www\.)?store\.epicgames\.com/[a-z-]+/p/([\w-]+)',
        caseSensitive: false),
    GameStore.gog: RegExp(
        r'https?://(?:www\.)?gog\.com/(?:[a-z]{2}/)?game/([\w-]+)',
        caseSensitive: false),
  };

  DateTime _now() => _clock?.call() ?? DateTime.now().toUtc();

  @override
  Future<DirectScanResult> fetchOffers() async {
    final offers = <GameOffer>[];
    final reports = <SourceReport>[];
    for (final feed in feeds) {
      try {
        final response = await _client.get(
          Uri.parse(feed.url),
          headers: const {'Accept': 'application/rss+xml, application/xml'},
        ).timeout(const Duration(seconds: 20));
        if (response.statusCode != 200) {
          reports.add(SourceReport(feed.name,
              state: SourceState.failed,
              detail: 'store unavailable (HTTP ${response.statusCode})'));
          continue;
        }
        final items = parseItems(response.body);
        var found = 0;
        for (final item in items) {
          final offer = _itemToOffer(feed, item);
          if (offer != null) {
            offers.add(offer);
            found++;
          }
        }
        reports.add(SourceReport(feed.name,
            state: SourceState.ok, offerCount: found));
      } catch (e) {
        reports.add(SourceReport(feed.name,
            state: SourceState.failed,
            detail: DirectStoreApi.describeSourceError(e)));
      }
    }
    return DirectScanResult(offers: offers, reports: reports);
  }

  /// Minimal RSS 2.0 item extraction (no XML package dependency):
  /// `<item>…</item>` blocks with title/link/description/pubDate fields.
  static List<Map<String, String>> parseItems(String text) {
    final items = <Map<String, String>>[];
    final itemRe =
        RegExp(r'<item\b[^>]*>([\s\S]*?)</item>', caseSensitive: false);
    String stripTags(String value) =>
        value.replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ');
    for (final match in itemRe.allMatches(text)) {
      final body = match.group(1) ?? '';
      String field(String name) {
        final re = RegExp('<$name\b[^>]*>([\s\S]*?)</$name>',
            caseSensitive: false);
        return stripTags(re.firstMatch(body)?.group(1) ?? '').trim();
      }

      items.add({
        'title': field('title'),
        'link': field('link'),
        'description': field('description'),
        'pubDate': field('pubDate'),
        // Raw markup keeps URLs that live in attributes (<a href=…>).
        '_xml': body,
      });
    }
    return items;
  }

  GameOffer? _itemToOffer(RssFeedSpec feed, Map<String, String> item) {
    final title = item['title'] ?? '';
    final description = item['description'] ?? '';
    final link = item['link'] ?? '';
    final blob = '$title ${item['_xml'] ?? ''}';
    if (!_freeHint.hasMatch(blob)) return null;
    if (_mobileOnly.hasMatch(title)) return null;
    if (_olderThan(item['pubDate'])) return null;

    final pattern = _productUrls[feed.store];
    if (pattern == null) return null;
    final match = pattern.firstMatch(blob) ??
        (link.isEmpty ? null : pattern.firstMatch(link));
    if (match == null) return null; // no official product URL — not actionable
    final claimUrl = match.group(0)!;
    final offerTitle = _slugToTitle(match.group(1) ?? '');
    final now = _now();

    return GameOffer(
      fingerprint: '${feed.store.id}:${(match.group(1) ?? '').toLowerCase()}',
      store: feed.store,
      title: offerTitle.isEmpty ? title : offerTitle,
      claimUrl: claimUrl,
      source: OfferOrigin.rss,
      externalId: claimUrl,
      status: OfferStatus.active,
      verification: VerificationStatus.unverified,
      verificationSource: feed.name,
      verificationDetail:
          'announced via ${feed.label}; not confirmed against structured store data',
      qualificationSummary: 'rss_announcement_hint',
      discoveredAt: now,
      sourceUrl: link.isEmpty ? claimUrl : link,
      discoverySources: const ['store-news-rss'],
      lastCheckedAt: now,
    );
  }

  bool _olderThan(String? pubDate) {
    if (pubDate == null || pubDate.isEmpty) return true;
    final parsed = DateTime.tryParse(pubDate) ?? _tryRfc822(pubDate);
    if (parsed == null) return true;
    return parsed.toUtc().isBefore(_now().subtract(const Duration(days: 7)));
  }

  static DateTime? _tryRfc822(String value) {
    // e.g. "Wed, 16 Dec 2026 12:00:00 GMT" — parse the common subset.
    final re = RegExp(
        r'(\d{1,2})\s+([A-Za-z]{3})\s+(\d{4})\s+(\d{2}):(\d{2}):(\d{2})');
    final m = re.firstMatch(value);
    if (m == null) return null;
    const months = {
      'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
      'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
    };
    final month = months[m.group(2)!.toLowerCase()];
    if (month == null) return null;
    return DateTime.utc(int.parse(m.group(3)!), month, int.parse(m.group(1)!),
        int.parse(m.group(4)!), int.parse(m.group(5)!), int.parse(m.group(6)!));
  }

  static String _slugToTitle(String slug) => slug
      .split(RegExp(r'[-_]+'))
      .where((w) => w.isNotEmpty)
      .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}

class RssFeedSpec {
  const RssFeedSpec(this.name, this.store, this.url);
  final String name;
  final GameStore store;
  final String url;

  String get label => switch (name) {
        'epic-news-rss' => 'the Epic Games Store news feed',
        'gog-news-rss' => 'the GOG.com news feed',
        _ => name,
      };
}
