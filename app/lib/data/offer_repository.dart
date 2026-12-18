import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/format.dart';
import 'api/direct_store_api.dart';
import 'api/supabase_api.dart';
import 'local/local_store.dart';
import 'models/game_offer.dart';

/// Outcome of a refresh cycle.
class RefreshResult {
  const RefreshResult({
    required this.offers,
    required this.sourceLabel,
    this.cloudAvailable = false,
    this.errors = const [],
    this.fromCache = false,
    this.anySourceOk = false,
  });

  final List<GameOffer> offers;
  final String sourceLabel;
  final bool cloudAvailable;
  final List<String> errors;
  final bool fromCache;

  /// True when at least one live source answered — i.e. the stores were
  /// actually checked, as opposed to every request failing.
  final bool anySourceOk;
}

/// Merges the GameDrop cloud feed with direct public store scans and
/// keeps a local cache for offline startup.
class OfferRepository extends ChangeNotifier {
  OfferRepository({
    required this.local,
    SupabaseOfferApi? cloudApi,
    DirectStoreApi? directApi,
  })  : _cloudApi = cloudApi,
        _directApi = directApi ?? DirectStoreApi();

  final LocalStore local;
  final SupabaseOfferApi? _cloudApi;
  final DirectStoreApi _directApi;

  List<GameOffer> _offers = [];
  List<String> _lastErrors = [];
  String _sourceLabel = 'Local cache';
  bool _fromCache = true;

  List<GameOffer> get offers => List.unmodifiable(_offers);
  List<String> get lastErrors => List.unmodifiable(_lastErrors);
  String get sourceLabel => _sourceLabel;
  bool get fromCache => _fromCache;
  DateTime? get lastRefresh => local.offersCachedAt;

  /// Loads the cached offers (offline-first startup).
  void loadFromCache() {
    _offers = local.loadOffers();
    _fromCache = true;
    _sourceLabel = 'Local cache';
    notifyListeners();
  }

  /// Refreshes from every configured live source, de-duplicates and caches.
  ///
  /// Cached offers are merged in first so that a failing source never
  /// empties the feed: partial outages keep the last known data on screen.
  Future<RefreshResult> refresh() async {
    final merged = <String, GameOffer>{};
    for (final offer in _offers) {
      _mergeInto(merged, offer);
    }
    final errors = <String>[];
    var cloudAvailable = false;
    var directOk = false;

    final cloud = _cloudApi;
    if (cloud != null) {
      try {
        final cloudOffers = await cloud.fetchOffers();
        cloudAvailable = true;
        for (final offer in cloudOffers) {
          _mergeInto(merged, offer);
        }
      } catch (e) {
        errors.add('GameDrop cloud feed: $e');
      }
    }

    try {
      final direct = await _directApi.fetchOffers();
      directOk = direct.anySourceOk;
      for (final offer in direct.offers) {
        _mergeInto(merged, offer);
      }
      for (final report in direct.reports) {
        if (report.state == SourceState.failed) {
          errors.add('${report.name}: ${report.detail}');
        }
      }
    } catch (e) {
      errors.add('direct store scan: $e');
    }

    final offers = merged.values.toList()
      ..sort((a, b) {
        final aUp = a.status == OfferStatus.upcoming ? 1 : 0;
        final bUp = b.status == OfferStatus.upcoming ? 1 : 0;
        if (aUp != bUp) return aUp - bUp;
        final aEnd = a.endsAt?.millisecondsSinceEpoch ?? 1 << 62;
        final bEnd = b.endsAt?.millisecondsSinceEpoch ?? 1 << 62;
        return aEnd.compareTo(bEnd);
      });

    _offers = offers;
    _lastErrors = errors;
    _fromCache = false;
    _sourceLabel = cloudAvailable && directOk && errors.isEmpty
        ? 'GameDrop cloud + direct stores'
        : cloudAvailable
            ? 'GameDrop cloud'
            : directOk
                ? 'Direct store scan'
                : 'Offline';
    notifyListeners();

    if (offers.isNotEmpty) {
      await local.saveOffers(offers);
    }

    return RefreshResult(
      offers: offers,
      sourceLabel: _sourceLabel,
      cloudAvailable: cloudAvailable,
      errors: errors,
      anySourceOk: cloudAvailable || directOk,
    );
  }

  void _mergeInto(Map<String, GameOffer> merged, GameOffer offer) {
    if (offer.title.isEmpty || offer.claimUrl.isEmpty) return;
    if (offer.verification == VerificationStatus.failed) return;
    final key = '${offer.store.id}:${offer.title.toLowerCase()}';
    final existing = merged[key];
    if (existing == null) {
      merged[key] = offer;
      return;
    }
    // Prefer verified records, then the one with a known end date.
    if (!existing.isVerified && offer.isVerified) {
      merged[key] = offer;
    } else if (existing.isVerified == offer.isVerified &&
        existing.endsAt == null &&
        offer.endsAt != null) {
      merged[key] = offer;
    }
  }

  /// Live countdown tick so countdown labels stay fresh.
  static DateTime now() => AppClock.now();
}
