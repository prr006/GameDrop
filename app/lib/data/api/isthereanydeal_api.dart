/// IsThereAnyDeal Giveaways API scanner (on-device).
///
/// Official docs: https://docs.isthereanydeal.com/ — endpoint
/// `giveaways/v1`, API key via the `key` query parameter (register at
/// https://isthereanydeal.com/apps/my/). The key is optional: users add
/// their own in Settings → Sources; the CI/backend uses the GitHub
/// Actions secret `ITAD_API_KEY`. Without a key the source reports
/// "api key not configured" — it never pretends to have scanned.
///
/// Attribution: offers discovered here carry `sourceUrl` pointing at the
/// IsThereAnyDeal giveaway page and `discoverySources` containing
/// `isthereanydeal`. Claim URLs are always the official store URL —
/// ITAD affiliate wrappers are decoded to their official destination and
/// only accepted when the host matches the store's domain (we enrich
/// from our own sources; we never send users through unofficial
/// redirects).
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/game_offer.dart';
import 'direct_store_api.dart';

class ItadApi implements OfferScanner {
  ItadApi({
    http.Client? client,
    DateTime Function()? clock,
    this.apiKey = '',
  })  : _client = client ?? http.Client(),
        _clock = clock;

  final String apiKey;
  final http.Client _client;
  final DateTime Function()? _clock;

  DateTime _now() => _clock?.call() ?? DateTime.now().toUtc();

  static final Uri _giveaways = Uri.parse(
    'https://api.isthereanydeal.com/giveaways/v1',
  );

  static const Map<GameStore, List<String>> _storeHosts = {
    GameStore.epic: ['epicgames.com'],
    GameStore.steam: ['steampowered.com', 'steam.com'],
    GameStore.gog: ['gog.com'],
    GameStore.humble: ['humblebundle.com'],
    GameStore.fanatical: ['fanatical.com'],
    GameStore.itch: ['itch.io'],
    GameStore.indiegala: ['indiegala.com'],
    GameStore.ubisoft: ['ubisoft.com'],
    GameStore.ea: ['ea.com', 'origin.com'],
  };

  static const _mysteryHints = [
    'mystery',
    'undisclosed',
    'unknown game',
    'hidden game',
  ];

  /// The official store URL embedded in an ITAD (affiliate) link.
  static String? officialTarget(String? url) {
    if (url == null || url.isEmpty) return null;
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    for (final key in const ['url', 'dest', 'destination', 'target']) {
      final value = uri.queryParameters[key];
      if (value != null && value.startsWith('http')) return value;
    }
    return url;
  }

  static bool hostMatches(String target, GameStore store) {
    final uri = Uri.tryParse(target);
    final host = (uri?.host ?? '').toLowerCase();
    if (host.isEmpty) return false;
    return (_storeHosts[store] ?? const []).any(
      (allowed) => host == allowed || host.endsWith('.$allowed'),
    );
  }

  @override
  Future<DirectScanResult> fetchOffers() async {
    if (apiKey.trim().isEmpty) {
      return DirectScanResult(offers: const [], reports: const [
        SourceReport('IsThereAnyDeal',
            state: SourceState.failed,
            detail: 'api key not configured (Settings → Sources)'),
      ]);
    }

    final offers = <GameOffer>[];
    try {
      final response = await _client.get(
        _giveaways.replace(queryParameters: {
          'key': apiKey.trim(),
          'offset': '0',
          'limit': '50',
          'expired': 'false',
          'mature': 'false',
          'sort': '-publish',
        }),
        headers: const {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 20));
      if (response.statusCode == 401) {
        return DirectScanResult(offers: const [], reports: const [
          SourceReport('IsThereAnyDeal',
              state: SourceState.failed, detail: 'api key rejected (HTTP 401)'),
        ]);
      }
      if (response.statusCode != 200) {
        return DirectScanResult(offers: const [], reports: [
          SourceReport('IsThereAnyDeal',
              state: SourceState.failed,
              detail: 'store unavailable (HTTP ${response.statusCode})'),
        ]);
      }
      final List<dynamic> entries;
      try {
        entries = jsonDecode(response.body) as List<dynamic>;
      } catch (_) {
        return DirectScanResult(offers: const [], reports: const [
          SourceReport('IsThereAnyDeal',
              state: SourceState.failed, detail: 'response could not be parsed'),
        ]);
      }

      for (final entry in entries) {
        if (entry is! Map<String, dynamic>) continue;
        offers.addAll(_entryToOffers(entry));
      }
    } catch (e) {
      return DirectScanResult(offers: const [], reports: [
        SourceReport('IsThereAnyDeal',
            state: SourceState.failed,
            detail: DirectStoreApi.describeSourceError(e)),
      ]);
    }

    return DirectScanResult(offers: offers, reports: [
      SourceReport('IsThereAnyDeal',
          state: SourceState.ok, offerCount: offers.length),
    ]);
  }

  /// ITAD reports shop *display names* ("Epic Games Store", "GOG.com",
  /// "Humble Bundle", …) — normalise them to our store ids.
  static GameStore? storeForShop(String name) {
    final key = name.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    if (key.isEmpty) return null;
    const aliases = {
      'epic': GameStore.epic,
      'epicgames': GameStore.epic,
      'epicgamesstore': GameStore.epic,
      'steam': GameStore.steam,
      'steampowered': GameStore.steam,
      'gog': GameStore.gog,
      'gogcom': GameStore.gog,
      'humble': GameStore.humble,
      'humblebundle': GameStore.humble,
      'fanatical': GameStore.fanatical,
      'itch': GameStore.itch,
      'itchio': GameStore.itch,
      'indiegala': GameStore.indiegala,
      'ubisoft': GameStore.ubisoft,
      'ubisoftconnect': GameStore.ubisoft,
      'uplay': GameStore.ubisoft,
      'ea': GameStore.ea,
      'eaapp': GameStore.ea,
      'origin': GameStore.ea,
    };
    return aliases[key] ?? GameStore.parse(key);
  }

  List<GameOffer> _entryToOffers(Map<String, dynamic> entry) {
    final shop = (entry['shop'] as Map<String, dynamic>?) ?? const {};
    final store = storeForShop('${shop['name'] ?? ''}');
    final details = '${entry['details'] ?? ''}';
    final target = officialTarget('${entry['url'] ?? ''}');
    final publish = _parseDate(entry['publish']);
    final expiry = _parseDate(entry['expiry']);
    final now = _now();
    final result = <GameOffer>[];

    final games = (entry['games'] as List<dynamic>?) ?? const [];
    for (final game in games) {
      if (game is! Map<String, dynamic>) continue;
      if ('${game['type'] ?? ''}'.toLowerCase().trim() != 'game') continue;
      final title = '${game['title'] ?? ''}'.trim();
      if (title.isEmpty) continue;

      // PC platforms only.
      final platforms = [
        ...(game['platforms'] as List<dynamic>? ?? const [])
            .map((p) => '${(p as Map)['name'] ?? ''}'.toLowerCase()),
      ];
      if (platforms.isNotEmpty &&
          !platforms.any((p) =>
              p.contains('windows') || p.contains('mac') || p.contains('linux'))) {
        continue;
      }

      if (store == null || target == null || !hostMatches(target, store)) {
        // Never invent a claim destination and never send users to
        // unofficial redirects.
        continue;
      }

      final mystery = _mysteryHints.any(title.toLowerCase().contains);
      final assets = (game['assets'] as Map<String, dynamic>?) ?? const {};
      final cover = '${assets['banner300'] ?? assets['boxart'] ?? ''}';
      final slug = '${game['slug'] ?? ''}';
      final status = expiry != null && !expiry.isAfter(now)
          ? OfferStatus.expired
          : (publish != null && publish.isAfter(now)
              ? OfferStatus.upcoming
              : OfferStatus.active);
      result.add(GameOffer(
        fingerprint: '${store.id}:${slug.isNotEmpty ? slug : _titleSlug(title)}',
        store: store,
        title: title,
        claimUrl: target,
        source: OfferOrigin.itad,
        externalId: '${game['id'] ?? entry['id'] ?? ''}',
        coverUrl: cover.isEmpty ? null : cover,
        description: '${entry['note'] ?? ''}'.isEmpty ? null : '${entry['note']}',
        startsAt: publish,
        endsAt: expiry,
        status: status,
        verification: VerificationStatus.unverified,
        verificationSource: 'isthereanydeal',
        verificationDetail:
            'discovered via IsThereAnyDeal; confirm on the store page',
        qualificationSummary: 'full_game; aggregator_discovery',
        discoveredAt: now,
        sourceUrl: details.isEmpty ? null : details,
        discoverySources: const ['isthereanydeal'],
        lastCheckedAt: now,
        mystery: mystery,
      ));
    }
    return result;
  }

  static String _titleSlug(String title) =>
      title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');

  /// Timestamps come straight from the payload; nothing is invented.
  static DateTime? _parseDate(dynamic value) {
    if (value is! String || value.isEmpty) return null;
    return DateTime.tryParse(value)?.toUtc();
  }
}
