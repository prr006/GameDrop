import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../models/game_offer.dart';

/// A source the repository can scan for offers (direct store API,
/// aggregator API, RSS hints, …). Implementations report per-source
/// failures instead of silently returning empty lists.
abstract class OfferScanner {
  Future<DirectScanResult> fetchOffers();
}

/// Carries an already-classified failure message up to the report.
class _SourceException implements Exception {
  _SourceException(this.detail);
  final String detail;
  @override
  String toString() => detail;
}

/// Where a direct scan succeeded or failed, per store.
enum SourceState { ok, failed }

/// One store's outcome inside a [DirectScanResult].
class SourceReport {
  const SourceReport(
    this.name, {
    required this.state,
    this.detail = '',
    this.offerCount = 0,
  });

  final String name;
  final SourceState state;
  final String detail;
  final int offerCount;

  @override
  String toString() => state == SourceState.ok
      ? '$name: ok ($offerCount qualifying)'
      : '$name: $detail';
}

/// Result of a direct scan: offers plus a per-source report so failures
/// are never silently converted into an empty list.
class DirectScanResult {
  const DirectScanResult({required this.offers, required this.reports});

  final List<GameOffer> offers;
  final List<SourceReport> reports;

  /// True when at least one store answered successfully (even when it
  /// reported no qualifying giveaways).
  bool get anySourceOk =>
      reports.any((r) => r.state == SourceState.ok);
}

/// Direct discovery from public store APIs — no backend, login or
/// credentials required.
///
/// Sources (official store endpoints only):
/// * Epic Games Store — `freeGamesPromotions` (official promotion record).
/// * Steam — search + featured specials, verified per title against the
///   official `appdetails` API before being accepted.
/// * GOG — the store's own free-games filter with price evidence.
///
/// GG.deals is deliberately not queried: it offers no public API and its
/// terms restrict automated access, so it is only used by the optional
/// Python backend (default off) where the operator opts in.
class DirectStoreApi implements OfferScanner {
  DirectStoreApi({http.Client? client, DateTime Function()? clock})
      : _client = client ?? http.Client(),
        _clock = clock;

  final http.Client _client;

  /// Injectable clock for deterministic tests (defaults to real time).
  final DateTime Function()? _clock;

  DateTime _now() => _clock?.call() ?? DateTime.now().toUtc();

  static final Uri _epicPromotions = Uri.parse(
    'https://store-site-backend-static-ipv4.ak.epicgames.com/freeGamesPromotions?locale=en-US&country=US',
  );
  static final Uri _gogFree = Uri.parse(
    'https://www.gog.com/games/ajax/filtered?mediaType=game&sort=popularity&page=1&price=free',
  );
  static final Uri _steamSearch = Uri.parse(
    'https://store.steampowered.com/search/results/'
    '?query=&start=0&count=50&maxprice=free&specials=1&cc=us&l=en&json=1',
  );
  static final Uri _steamFeatured = Uri.parse(
    'https://store.steampowered.com/api/featuredcategories?cc=us&l=en',
  );

  static const Map<String, String> _headers = {
    'User-Agent': 'GameDropApp/1.1 (+https://github.com/prr006/GameDrop)',
    'Accept': 'application/json',
  };

  static const List<String> _nameHints = [
    'demo',
    'trial',
    'free weekend',
    'free week',
    'playtest',
    'beta',
  ];

  /// Fetches live giveaways straight from the stores. Individual source
  /// failures are reported, not swallowed: the other sources still
  /// contribute and the caller can tell exactly what went wrong.
  @override
  Future<DirectScanResult> fetchOffers() async {
    final offers = <GameOffer>[];
    final reports = <SourceReport>[];

    final epic = await _runSource('Epic Games Store', _fetchEpic, offers);
    reports.add(epic);
    final steam = await _runSource('Steam', _fetchSteam, offers);
    reports.add(steam);
    final gog = await _runSource('GOG', _fetchGog, offers);
    reports.add(gog);

    return DirectScanResult(offers: offers, reports: reports);
  }

  Future<SourceReport> _runSource(
    String name,
    Future<List<GameOffer>> Function() fetcher,
    List<GameOffer> into,
  ) async {
    try {
      final found = await fetcher();
      into.addAll(found);
      return SourceReport(name,
          state: SourceState.ok, offerCount: found.length);
    } catch (e) {
      // Catches Errors too: a payload shape change (TypeError/CastError)
      // must surface as a parse failure, never as a crash or silence.
      return SourceReport(name, state: SourceState.failed, detail: _describe(e));
    }
  }

  /// Human-readable failure category for any source. Never leaks stack traces.
  static String describeSourceError(Object error) => _describe(error);

  /// Human-readable failure category. Never leaks stack traces.
  static String _describe(Object error) {
    if (error is _SourceException) return error.detail;
    if (error is SocketException) return 'network unreachable';
    if (error is TimeoutException) return 'timed out';
    if (error is FormatException) return 'response could not be parsed';
    if (error is TypeError) return 'response could not be parsed';
    final text = error.toString();
    final http = RegExp(r'HTTP (\d+)').firstMatch(text);
    if (http != null) {
      return 'store unavailable (HTTP ${http.group(1)})';
    }
    return 'request failed';
  }

  static bool _blockedByName(String title) {
    final lower = title.toLowerCase();
    return _nameHints.any(lower.contains);
  }

  // ------------------------------------------------------------------
  // Epic Games Store
  // ------------------------------------------------------------------

  Future<List<GameOffer>> _fetchEpic() async {
    final response = await _client
        .get(_epicPromotions, headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('Epic promotions HTTP ${response.statusCode}');
    }
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final elements = (((payload['data'] as Map<String, dynamic>?)?['Catalog']
            as Map<String, dynamic>?)?['searchStore'] as Map<String, dynamic>?)?['elements'] as List<dynamic>? ??
        [];
    final offers = <GameOffer>[];
    for (final raw in elements) {
      final offer = _mapEpic(raw as Map<String, dynamic>);
      if (offer != null) offers.add(offer);
    }
    return offers;
  }

  /// The claim slug can live in several places in the payload; recent
  /// responses leave `productSlug`/`urlSlug` null and only fill
  /// `offerMappings` / `catalogNs.mappings`.
  static String _epicSlug(Map<String, dynamic> element) {
    String clean(dynamic value) {
      // Live payloads carry `productSlug: []` rather than null sometimes;
      // only real strings can be slugs.
      if (value is! String) return '';
      var slug = value.trim();
      if (slug.endsWith('/home')) {
        slug = slug.substring(0, slug.length - '/home'.length);
      }
      return slug.replaceAll(RegExp(r'/+$'), '');
    }

    final direct = clean(element['productSlug']);
    if (direct.isNotEmpty) return direct;
    final urlSlug = clean(element['urlSlug']);
    if (urlSlug.isNotEmpty) return urlSlug;

    List<dynamic> mappings(String key) {
      final value = element[key];
      if (value is List) return value;
      if (value is Map<String, dynamic>) {
        final inner = value['mappings'];
        if (inner is List) return inner;
      }
      return const [];
    }

    for (final source in [mappings('offerMappings'), mappings('catalogNs')]) {
      for (final entry in source) {
        if (entry is Map<String, dynamic>) {
          final slug = clean(entry['pageSlug']);
          if (slug.isNotEmpty) return slug;
        }
      }
    }
    return '';
  }

  GameOffer? _mapEpic(Map<String, dynamic> element) {
    final title = (element['title'] as String? ?? '').trim();
    if (title.isEmpty || _blockedByName(title)) return null;

    final categories = ((element['categories'] as List<dynamic>?) ?? [])
        .map((c) => ((c as Map<String, dynamic>)['path'] ?? '').toString())
        .toSet();
    final offerType = (element['offerType'] as String? ?? '').toUpperCase();
    if (categories.contains('addons') || offerType == 'DLC') return null;

    final promotions = element['promotions'] as Map<String, dynamic>?;
    if (promotions == null) return null;

    Map<String, dynamic>? promo;
    var upcoming = false;
    final activeGroups = promotions['promotionalOffers'] as List<dynamic>? ?? [];
    final upcomingGroups =
        promotions['upcomingPromotionalOffers'] as List<dynamic>? ?? [];
    promo = _firstFreePromo(activeGroups);
    if (promo == null) {
      promo = _firstFreePromo(upcomingGroups);
      upcoming = promo != null;
    }
    if (promo == null) return null;

    // Drop promotions whose window already closed; never show expired.
    final endsAt = _parseDate(promo['endDate']);
    if (!upcoming && endsAt != null && endsAt.isBefore(_now())) {
      return null;
    }

    // NOTE: live payloads zero `price.totalPrice.originalPrice` while the
    // promo window is open (verified by the CI live probe — e.g. "My Time
    // at Sandrock", 2026-12-17), so price fields cannot separate F2P here.
    // F2P titles do not appear in freeGamesPromotions (promo-only
    // endpoint); the name hints and the DLC rules above provide strictness.

    final slug = _epicSlug(element);
    final claimUrl = slug.isEmpty ? '' : 'https://store.epicgames.com/p/$slug';

    String? cover;
    for (final image in (element['keyImages'] as List<dynamic>? ?? [])) {
      final map = image as Map<String, dynamic>;
      if (map['type'] == 'OfferImageWide' || map['type'] == 'Thumbnail') {
        cover = map['url'] as String?;
        break;
      }
    }

    return GameOffer(
      fingerprint: 'epic:${element['id'] ?? slug}',
      store: GameStore.epic,
      title: title,
      claimUrl: claimUrl,
      source: OfferOrigin.epic,
      externalId: (element['id'] ?? '') as String,
      coverUrl: cover,
      description: element['description'] as String?,
      startsAt: _parseDate(promo['startDate']),
      endsAt: endsAt,
      status: upcoming ? OfferStatus.upcoming : OfferStatus.active,
      // The promotions payload is Epic's official store data.
      verification: VerificationStatus.verified,
      verificationSource: 'epic freeGamesPromotions',
      verificationDetail: 'official promotion record with 100% discount',
      qualificationSummary: 'full_game; paid_now_free; official_window',
      discoveredAt: _now(),
    );
  }

  // ------------------------------------------------------------------
  // Steam
  // ------------------------------------------------------------------

  /// Steam publishes no giveaway schedule, so this mirrors the backend:
  /// collect candidates from search specials + featured specials, then
  /// verify each one against the official `appdetails` endpoint. Only
  /// titles that show a 100% discount on a normally paid, full game are
  /// accepted; deadlines are never invented (`endsAt` stays null).
  Future<List<GameOffer>> _fetchSteam() async {
    final candidates = <String, String>{}; // appid -> title
    final failures = <String>[];

    try {
      final response = await _client
          .get(_steamSearch, headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw Exception('Steam search HTTP ${response.statusCode}');
      }
      final payload = jsonDecode(response.body) as Map<String, dynamic>;
      // Current vintage: {"desc": …, "items": [{name, logo}]} — the appid
      // is only present inside the logo CDN URL (/apps/{id}/…).
      final items = payload['items'];
      if (items is List) {
        for (final item in items) {
          final map = item as Map<String, dynamic>;
          var id = '${map['id'] ?? ''}'.trim();
          if (id.isEmpty) {
            id = RegExp(r'/apps/(\d+)/')
                    .firstMatch('${map['logo'] ?? ''}')
                    ?.group(1) ??
                '';
          }
          if (id.isEmpty) continue;
          candidates.putIfAbsent(id, () => '${map['name'] ?? ''}'.trim());
        }
      }
      // Legacy vintage: results_html carrying data-ds-appid + title.
      final html = payload['results_html'] as String? ?? '';
      final ids = RegExp(r'data-ds-appid="(\d+)"').allMatches(html).toList();
      final titles =
          RegExp(r'<span class="title">([^<]+)</span>').allMatches(html).toList();
      for (var i = 0; i < ids.length; i++) {
        final id = ids[i].group(1)!;
        final title = i < titles.length ? titles[i].group(1)! : '';
        candidates.putIfAbsent(id, () => title);
      }
    } on Exception catch (e) {
      failures.add('steam search: ${_describe(e)}');
    }

    try {
      final response = await _client
          .get(_steamFeatured, headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) {
        throw Exception('Steam featured HTTP ${response.statusCode}');
      }
      final payload = jsonDecode(response.body) as Map<String, dynamic>;
      final specials =
          ((payload['specials'] as Map<String, dynamic>?)?['items'] ?? [])
              as List<dynamic>;
      for (final item in specials) {
        final map = item as Map<String, dynamic>;
        if (map['discount_percent'] != 100) continue;
        final id = '${map['id'] ?? ''}'.trim();
        if (id.isNotEmpty) {
          candidates.putIfAbsent(id, () => '${map['name'] ?? ''}');
        }
      }
    } on Exception catch (e) {
      failures.add('steam featured: ${_describe(e)}');
    }

    final offers = <GameOffer>[];
    for (final entry in candidates.entries) {
      final offer = await _verifySteamApp(entry.key, entry.value);
      if (offer != null) offers.add(offer);
    }
    if (failures.length >= 2) {
      // Both discovery endpoints failed — the source is unavailable.
      throw _SourceException(failures.join('; '));
    }
    return offers;
  }

  Future<GameOffer?> _verifySteamApp(String appid, String title) async {
    final uri = Uri.parse(
      'https://store.steampowered.com/api/appdetails?appids=$appid&cc=us&l=en',
    );
    Map<String, dynamic> data;
    try {
      final response = await _client
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 20));
      if (response.statusCode != 200) return null;
      final payload = jsonDecode(response.body) as Map<String, dynamic>;
      final entry = payload[appid] as Map<String, dynamic>?;
      if (entry == null || entry['success'] != true) return null;
      data = entry['data'] as Map<String, dynamic>;
    } on Exception {
      return null; // one unverifiable title must not kill the scan
    }

    final name = (data['name'] as String? ?? title).trim();
    if (name.isEmpty || _blockedByName(name)) return null;
    if ((data['type'] as String? ?? 'game') != 'game') return null;
    if (data['is_free'] == true) return null; // free-to-play

    final price = data['price_overview'] as Map<String, dynamic>?;
    final discount = price?['discount_percent'];
    final original = price?['initial'] as num?;
    if (discount != 100) return null;
    if (original == null || original <= 0) return null;

    return GameOffer(
      fingerprint: 'steam:$appid',
      store: GameStore.steam,
      title: name,
      claimUrl: 'https://store.steampowered.com/app/$appid/',
      source: OfferOrigin.steam,
      externalId: appid,
      coverUrl: data['header_image'] as String?,
      description: data['short_description'] as String?,
      startsAt: null,
      // Steam does not expose promotion end dates — never invented.
      endsAt: null,
      status: OfferStatus.active,
      verification: VerificationStatus.verified,
      verificationSource: 'steam appdetails',
      verificationDetail:
          '100% off on official Steam appdetails, base game, non-zero original price',
      qualificationSummary: 'full_game; paid_now_free; active_end_unknown',
      discoveredAt: _now(),
    );
  }

  // ------------------------------------------------------------------
  // GOG
  // ------------------------------------------------------------------

  Future<List<GameOffer>> _fetchGog() async {
    final response = await _client
        .get(_gogFree, headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('GOG filter HTTP ${response.statusCode}');
    }
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final products = payload['products'] as List<dynamic>? ?? [];
    final offers = <GameOffer>[];
    for (final raw in products) {
      final offer = _mapGog(raw as Map<String, dynamic>);
      if (offer != null) offers.add(offer);
    }
    return offers;
  }

  GameOffer? _mapGog(Map<String, dynamic> product) {
    final title = (product['title'] as String? ?? '').trim();
    final productType = (product['productType'] as String? ?? 'game').toLowerCase();
    if (title.isEmpty || productType != 'game') return null;
    if (_blockedByName(title)) return null;

    final price = product['price'] as Map<String, dynamic>? ?? {};
    final base = double.tryParse('${price['baseAmount']}') ?? 0;
    final finalAmount = double.tryParse('${price['finalAmount']}') ?? 0;
    final isFree = price['isFree'] == true || finalAmount == 0;
    if (!isFree) return null;
    if (base <= 0) return null; // always-free title

    final url = (product['url'] as String? ?? '');
    final slug = (product['slug'] as String? ?? '');
    String claimUrl;
    if (url.isNotEmpty) {
      claimUrl = url.startsWith('/') ? 'https://www.gog.com$url' : url;
    } else if (slug.isNotEmpty) {
      claimUrl = 'https://www.gog.com/game/$slug';
    } else {
      claimUrl = '';
    }

    String? cover;
    final image = product['image'];
    if (image is String && image.isNotEmpty) {
      cover = image.startsWith('//') ? 'https:$image' : image;
    }

    return GameOffer(
      fingerprint: 'gog:${product['id'] ?? slug}',
      store: GameStore.gog,
      title: title,
      claimUrl: claimUrl,
      source: OfferOrigin.gog,
      externalId: '${product['id'] ?? ''}',
      coverUrl: cover,
      // GOG's own store filter is official data, and the price proves a
      // paid game is temporarily free. End dates are not exposed, so they
      // stay unknown — never invented.
      verification: VerificationStatus.verified,
      verificationSource: 'gog games ajax',
      verificationDetail: 'paid game priced at zero on official GOG data',
      qualificationSummary: 'full_game; paid_now_free; active_end_unknown',
      discoveredAt: _now(),
    );
  }

  static DateTime? _parseDate(dynamic value) {
    if (value is! String || value.isEmpty) return null;
    return DateTime.tryParse(value)?.toUtc();
  }

  /// First 100%-discount promotion inside a promotionalOffers bucket.
  static Map<String, dynamic>? _firstFreePromo(List<dynamic> groups) {
    for (final group in groups) {
      final promos =
          (group as Map<String, dynamic>)['promotionalOffers'] as List<dynamic>? ??
              [];
      for (final p in promos) {
        final map = p as Map<String, dynamic>;
        final settings = map['discountSetting'] as Map<String, dynamic>?;
        if (settings != null && settings['discountPercentage'] == 0) {
          return map;
        }
      }
    }
    return null;
  }
}
