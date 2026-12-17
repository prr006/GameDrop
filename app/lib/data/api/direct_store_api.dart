import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/game_offer.dart';

/// Direct discovery from public store APIs — no backend required.
///
/// This is live data from the official stores (Epic free-games promotions
/// and the GOG store filter), mirrored by the Python backend adapters.
/// Steam and GG.deals candidates come from the GameDrop cloud feed only.
class DirectStoreApi {
  DirectStoreApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static final Uri _epicPromotions = Uri.parse(
    'https://store-site-backend-static-ipv4.ak.epicgames.com/freeGamesPromotions?locale=en-US&country=US',
  );
  static final Uri _gogFree = Uri.parse(
    'https://www.gog.com/games/ajax/filtered?mediaType=game&sort=popularity&page=1&price=free',
  );

  static const Map<String, String> _headers = {
    'User-Agent': 'GameDropApp/1.0',
    'Accept': 'application/json',
  };

  /// Fetches live giveaways straight from the stores. Individual source
  /// failures are tolerated: the other source still contributes.
  Future<List<GameOffer>> fetchOffers() async {
    final offers = <GameOffer>[];
    try {
      offers.addAll(await _fetchEpic());
    } catch (_) {
      // Epic unavailable — direct source degrades to GOG only.
    }
    try {
      offers.addAll(await _fetchGog());
    } catch (_) {
      // GOG unavailable — direct source degrades to Epic only.
    }
    return offers;
  }

  Future<List<GameOffer>> _fetchEpic() async {
    final response = await _client
        .get(_epicPromotions, headers: _headers)
        .timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('Epic promotions HTTP ${response.statusCode}');
    }
    final payload = jsonDecode(response.body) as Map<String, dynamic>;
    final elements = (((payload['data'] as Map<String, dynamic>?)
            ?['Catalog'] as Map<String, dynamic>?)?['searchStore']
        as Map<String, dynamic>?)?['elements'] as List<dynamic>? ??
        [];
    final offers = <GameOffer>[];
    for (final raw in elements) {
      final offer = _mapEpic(raw as Map<String, dynamic>);
      if (offer != null) offers.add(offer);
    }
    return offers;
  }

  GameOffer? _mapEpic(Map<String, dynamic> element) {
    final title = (element['title'] as String? ?? '').trim();
    if (title.isEmpty) return null;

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

    final price = element['price'] as Map<String, dynamic>?;
    final total = price?['totalPrice'] as Map<String, dynamic>?;
    final originalMinor = total?['originalPrice'] as num?;
    if (originalMinor != null && originalMinor <= 0) return null; // F2P

    final slug = ((element['productSlug'] ?? element['urlSlug']) as String? ?? '')
        .replaceAll(RegExp(r'/home$'), '');
    final claimUrl =
        slug.isEmpty ? '' : 'https://store.epicgames.com/p/$slug';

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
      endsAt: _parseDate(promo['endDate']),
      status: upcoming ? OfferStatus.upcoming : OfferStatus.active,
      // The promotions payload is Epic's official store data.
      verification: VerificationStatus.verified,
      verificationSource: 'epic freeGamesPromotions',
      verificationDetail: 'official promotion record with 100% discount',
      qualificationSummary: 'full_game; paid_now_free; official_window',
      discoveredAt: DateTime.now().toUtc(),
    );
  }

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
      discoveredAt: DateTime.now().toUtc(),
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
