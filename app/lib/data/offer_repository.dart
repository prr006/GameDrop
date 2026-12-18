import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/format.dart';
import 'api/direct_store_api.dart';
import 'api/supabase_api.dart';
import 'local/local_store.dart';
import 'models/game_offer.dart';
import 'services/local_notification_service.dart';
import 'services/notification_engine.dart';

/// Outcome of a refresh cycle.
class RefreshResult {
  const RefreshResult({
    required this.offers,
    required this.sourceLabel,
    this.cloudAvailable = false,
    this.errors = const [],
    this.fromCache = false,
    this.anySourceOk = false,
    this.sourceStatus = const {},
    this.notificationsSent = 0,
  });

  final List<GameOffer> offers;
  final String sourceLabel;
  final bool cloudAvailable;
  final List<String> errors;
  final bool fromCache;

  /// True when at least one live source answered — i.e. the stores were
  /// actually checked, as opposed to every request failing.
  final bool anySourceOk;

  /// Per-source health for the source-status panel:
  /// name -> "ok (N qualifying)" or the failure detail.
  final Map<String, String> sourceStatus;

  /// How many local notifications were delivered this refresh.
  final int notificationsSent;
}

/// Merges the GameDrop cloud feed, direct public store scans and
/// aggregator/RSS sources into one feed with cross-source de-duplication,
/// and keeps a local cache for offline startup.
///
/// Also evaluates notification events (new / revealed / expiring /
/// claimable) after every successful merge and delivers them through the
/// [LocalNotificationService], recording history and persistent seen-keys
/// so the same offer never notifies twice.
class OfferRepository extends ChangeNotifier {
  OfferRepository({
    required this.local,
    SupabaseOfferApi? cloudApi,
    DirectStoreApi? directApi,
    List<OfferScanner> scanners = const [],
    NotificationEngine engine = const NotificationEngine(),
    LocalNotificationService? notifications,
  })  : _cloudApi = cloudApi,
        _directApi = directApi ?? DirectStoreApi(),
        _scanners = scanners,
        _engine = engine,
        _notifications =
            notifications ?? DisabledLocalNotificationService('disabled');

  final LocalStore local;
  final SupabaseOfferApi? _cloudApi;
  final DirectStoreApi _directApi;
  final List<OfferScanner> _scanners;
  final NotificationEngine _engine;
  final LocalNotificationService _notifications;

  List<GameOffer> _offers = [];
  List<String> _lastErrors = [];
  String _sourceLabel = 'Local cache';
  bool _fromCache = true;
  Map<String, String> _sourceStatus = const {};

  List<GameOffer> get offers => List.unmodifiable(_offers);
  List<String> get lastErrors => List.unmodifiable(_lastErrors);
  String get sourceLabel => _sourceLabel;
  bool get fromCache => _fromCache;
  Map<String, String> get sourceStatus => Map.unmodifiable(_sourceStatus);
  DateTime? get lastRefresh => local.offersCachedAt;
  DateTime? get lastSuccessfulScan => local.lastSuccessfulScan;
  LocalNotificationService get notifications => _notifications;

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
    final previous = List<GameOffer>.of(_offers);
    final merged = <String, GameOffer>{};
    for (final offer in _offers) {
      _mergeInto(merged, offer);
    }
    final errors = <String>[];
    final sourceStatus = <String, String>{};
    var cloudAvailable = false;
    var directOk = false;
    var anyScanOk = false;

    final cloud = _cloudApi;
    if (cloud != null) {
      try {
        final cloudOffers = await cloud.fetchOffers();
        cloudAvailable = true;
        anyScanOk = true;
        for (final offer in cloudOffers) {
          _mergeInto(merged, offer);
        }
        sourceStatus['GameDrop cloud'] = 'ok (${cloudOffers.length} offers)';
      } catch (e) {
        errors.add('GameDrop cloud feed: $e');
        sourceStatus['GameDrop cloud'] = '$e';
      }
    }

    void consume(DirectScanResult scan) {
      anyScanOk = anyScanOk || scan.anySourceOk;
      for (final offer in scan.offers) {
        _mergeInto(merged, offer);
      }
      for (final report in scan.reports) {
        if (report.state == SourceState.failed) {
          errors.add('${report.name}: ${report.detail}');
          sourceStatus[report.name] = report.detail;
        } else {
          sourceStatus[report.name] = 'ok (${report.offerCount} qualifying)';
        }
      }
    }

    try {
      final direct = await _directApi.fetchOffers();
      directOk = direct.anySourceOk;
      consume(direct);
    } catch (e) {
      errors.add('direct store scan: $e');
    }

    for (final scanner in _scanners) {
      try {
        consume(await scanner.fetchOffers());
      } catch (e) {
        errors.add('scanner: $e');
      }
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
    _sourceStatus = sourceStatus;
    _sourceLabel = cloudAvailable && directOk && errors.isEmpty
        ? 'GameDrop cloud + direct stores'
        : cloudAvailable
            ? 'GameDrop cloud'
            : directOk
                ? 'Direct store scan'
                : anyScanOk
                    ? 'Aggregator sources'
                    : 'Offline';
    notifyListeners();

    if (offers.isNotEmpty) {
      await local.saveOffers(offers);
    }
    if (anyScanOk) {
      await local.markScanSucceeded(DateTime.now().toUtc());
    }

    final sent = await _deliverNotifications(previous, offers);

    return RefreshResult(
      offers: offers,
      sourceLabel: _sourceLabel,
      cloudAvailable: cloudAvailable,
      errors: errors,
      anySourceOk: cloudAvailable || anyScanOk,
      sourceStatus: sourceStatus,
      notificationsSent: sent,
    );
  }

  Future<int> _deliverNotifications(
    List<GameOffer> previous,
    List<GameOffer> offers,
  ) async {
    final events = _engine.compute(
      previous: previous,
      offers: offers,
      notifiedKeys: local.loadNotifiedEvents(),
      prefs: local,
      now: DateTime.now().toUtc(),
    );
    var sent = 0;
    for (final event in events) {
      await _notifications.show(event, payload: event.offer.fingerprint);
      await local.addNotification(NotificationEntry(
        fingerprint: '${event.kind}|${event.offer.fingerprint}',
        title: event.title,
        body: event.body,
        store: event.offer.store,
        claimUrl: event.offer.claimUrl,
        receivedAt: DateTime.now().toUtc(),
      ));
      await local.markEventNotified(event.seenKey);
      sent++;
    }
    return sent;
  }

  void _mergeInto(Map<String, GameOffer> merged, GameOffer offer) {
    if (offer.title.isEmpty || offer.claimUrl.isEmpty) return;
    if (offer.verification == VerificationStatus.failed) return;
    final key = '${offer.store.id}:${offer.title.toLowerCase()}';
    final urlKey = offer.claimUrl
        .split('?')
        .first
        .split('#')
        .first
        .replaceAll(RegExp(r'/+$'), '')
        .toLowerCase();
    var existing = merged[key];
    if (existing == null) {
      for (final candidate in merged.values) {
        final candidateUrl = candidate.claimUrl
            .split('?')
            .first
            .split('#')
            .first
            .replaceAll(RegExp(r'/+$'), '')
            .toLowerCase();
        // Aggregator records for the same store product page (mystery
        // placeholders or missing ids) collapse into one entry.
        if (candidate.store == offer.store &&
            candidateUrl == urlKey &&
            (candidate.mystery || offer.mystery)) {
          existing = candidate;
          break;
        }
      }
    }
    if (existing == null) {
      merged[key] = offer;
      return;
    }

    final mergedSources = <String>{
      ...existing.discoverySources,
      ...offer.discoverySources,
    }.toList();

    // A revealed real title beats a mystery placeholder.
    var title = existing.title;
    var mystery = existing.mystery;
    if (existing.mystery && !offer.mystery) {
      title = offer.title;
      mystery = false;
    }

    // Prefer verified records, then the one with a known end date.
    GameOffer winner;
    if (!existing.isVerified && offer.isVerified) {
      winner = offer;
    } else if (existing.isVerified == offer.isVerified &&
        existing.endsAt == null &&
        offer.endsAt != null) {
      winner = offer;
    } else {
      winner = existing;
    }

    final resolved = winner.copyWith(
      title: title,
      mystery: mystery,
      discoverySources: mergedSources,
      lastCheckedAt: DateTime.now().toUtc(),
    );
    // Drop the other key so the merged record is not listed twice.
    merged.removeWhere((_, value) => identical(value, existing));
    merged[key] = resolved;
  }

  /// Live countdown tick so countdown labels stay fresh.
  static DateTime now() => AppClock.now();
}
